//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallEventTracker.swift
//
//  Created by RevenueCat on 4/6/26.
//

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PaywallEventTracker: @unchecked Sendable {
    typealias EventDispatcher = @Sendable (@Sendable @escaping () async -> Void) -> Void
    typealias SessionID = PaywallEvent.SessionID

    static let shared = PaywallEventTracker()

    @Sendable static func dispatcher() -> EventDispatcher {
        return { function in
            Task.detached(priority: .background, operation: function)
        }
    }

    private let purchases: PaywallPurchasesType
    private let eventDispatcher: EventDispatcher

    private let stateLock = NSLock()
    private var sessions: [SessionID: SessionState] = [:]

    init(
        purchases: PaywallPurchasesType = Purchases.shared,
        eventDispatcher: @escaping EventDispatcher = PaywallEventTracker.dispatcher()
    ) {
        self.purchases = purchases
        self.eventDispatcher = eventDispatcher
    }

    /// Returns a new tracker that forwards to `purchases` using the same event dispatcher.
    /// Session state is not copied; used when `PurchaseHandler` replaces its `PaywallPurchasesType`
    /// (e.g. DEBUG `PurchaseHandler.map` wrappers) so events reach the outer mock.
    func withPurchases(_ purchases: PaywallPurchasesType) -> PaywallEventTracker {
        return PaywallEventTracker(purchases: purchases, eventDispatcher: self.eventDispatcher)
    }

    func trackPaywallImpression(
        _ eventData: PaywallEvent.Data,
        flowEventNotifier: FlowEventNotifier = .init(),
        flowEventNames: FlowEvent.PaywallNames? = nil,
        onAcceptedEvent: ((FlowEvent) -> Void)? = nil
    ) {
        var acceptedEvents: [FlowEvent]? = onAcceptedEvent == nil ? nil : []
        let sessionID = eventData.sessionIdentifier
        self.stateLock.withLock {
            self.removeSessionsWhere { $0.hasTrackedClose }

            if let existing = self.sessions[sessionID],
               existing.eventData != nil,
               !existing.hasTrackedClose {
                _ = self.trackPaywallCloseWhileLocked(
                    sessionID: sessionID,
                    flowEventNotifier: flowEventNotifier,
                    acceptedEvents: &acceptedEvents
                )
            }

            self.sessions[sessionID] = SessionState(eventData: eventData, flowEventNames: flowEventNames)
            self.track(.impression(.init(), eventData),
                       flowEventNotifier: flowEventNotifier,
                       flowEventNames: flowEventNames,
                       acceptedEvents: &acceptedEvents)
        }
        // A repeated impression can track a close first. Deliver both in order outside the lock.
        if let onAcceptedEvent { acceptedEvents?.forEach(onAcceptedEvent) }
    }

    /// - Returns: whether the event was tracked
    @discardableResult
    func trackPaywallClose(
        sessionID: SessionID,
        flowEventNotifier: FlowEventNotifier = .init(),
        onAcceptedEvent: ((FlowEvent) -> Void)? = nil
    ) -> Bool {
        var acceptedEvents: [FlowEvent]? = onAcceptedEvent == nil ? nil : []
        let tracked = self.stateLock.withLock {
            return self.trackPaywallCloseWhileLocked(
                sessionID: sessionID,
                flowEventNotifier: flowEventNotifier,
                acceptedEvents: &acceptedEvents
            )
        }
        if let onAcceptedEvent { acceptedEvents?.forEach(onAcceptedEvent) }
        return tracked
    }

    /// - Returns: whether the event was tracked
    @discardableResult
    func trackCancelledPurchase(package: Package, sessionID: SessionID) -> Bool {
        guard let data = self.stateLock.withLock({ self.sessions[sessionID]?.eventData }) else {
            Logger.warning(Strings.attempted_to_track_event_with_missing_data)
            return false
        }

        let cancelData = data.withPurchaseInfo(
            packageId: package.identifier,
            productId: package.storeProduct.productIdentifier,
            errorCode: nil,
            errorMessage: nil
        )
        self.track(.cancel(.init(), cancelData))
        return true
    }

    /// Creates a purchase-initiated paywall event for the given package.
    /// - Returns: the event, or `nil` if event data is unavailable.
    func createPurchaseInitiatedEvent(package: Package, sessionID: SessionID) -> PaywallEvent? {
        guard let data = self.stateLock.withLock({ self.sessions[sessionID]?.eventData }) else {
            Logger.warning(Strings.attempted_to_track_event_with_missing_data)
            return nil
        }

        let purchaseData = data.withPurchaseInfo(
            packageId: package.identifier,
            productId: package.storeProduct.productIdentifier,
            errorCode: nil,
            errorMessage: nil
        )
        return PaywallEvent.purchaseInitiated(.init(), purchaseData)
    }

    /// Tracks a purchase error event.
    /// - Parameters:
    ///   - package: The package that was being purchased
    ///   - error: The error that occurred
    /// - Returns: whether the event was tracked
    @discardableResult
    func trackPurchaseError(package: Package, error: Error, sessionID: SessionID) -> Bool {
        guard let data = self.stateLock.withLock({ self.sessions[sessionID]?.eventData }) else {
            Logger.warning(Strings.attempted_to_track_event_with_missing_data)
            return false
        }

        let nsError = error as NSError
        let purchaseData = data.withPurchaseInfo(
            packageId: package.identifier,
            productId: package.storeProduct.productIdentifier,
            errorCode: nsError.code,
            errorMessage: error.localizedDescription
        )
        self.track(.purchaseError(.init(), purchaseData))
        return true
    }

    /// Tracks an exit offer event. Session state is kept until `trackPaywallClose` runs so the paywall
    /// can still emit a close event when dismissed.
    /// - Parameters:
    ///   - exitOfferType: The type of exit offer
    ///   - exitOfferingIdentifier: The offering identifier of the exit offer
    /// - Returns: whether the event was tracked
    @discardableResult
    func trackExitOffer(
        exitOfferType: ExitOfferType,
        exitOfferingIdentifier: String,
        sessionID: SessionID
    ) -> Bool {
        guard let data = self.stateLock.withLock({ self.sessions[sessionID]?.eventData }) else {
            Logger.warning(Strings.attempted_to_track_event_with_missing_data)
            return false
        }

        let exitOfferData = PaywallEvent.ExitOfferData(
            exitOfferType: exitOfferType,
            exitOfferingIdentifier: exitOfferingIdentifier
        )
        self.track(.exitOffer(.init(), data, exitOfferData))
        return true
    }

    /// Drops stored paywall state for `sessionID` (e.g. when the host resets purchase session state).
    func discardSession(sessionID: SessionID) {
        _ = self.stateLock.withLock {
            self.sessions.removeValue(forKey: sessionID)
        }
    }

    @discardableResult
    func trackComponentInteraction(
        _ interactionData: PaywallEvent.ComponentInteractionData,
        sessionID: SessionID,
        creationData: PaywallEvent.CreationData = .init()
    ) -> PaywallEvent? {
        guard let event = self.componentInteractionEvent(
            interactionData, sessionID: sessionID, creationData: creationData
        ) else { return nil }

        self.track(event)
        return event
    }

    private func componentInteractionEvent(
        _ interactionData: PaywallEvent.ComponentInteractionData,
        sessionID: SessionID,
        creationData: PaywallEvent.CreationData
    ) -> PaywallEvent? {
        guard let entry = self.stateLock.withLock({ self.sessions[sessionID] }),
              let data = entry.eventData,
              !entry.hasTrackedClose else {
            Logger.warning(Strings.attempted_to_track_event_with_missing_data)
            return nil
        }

        return .componentInteraction(creationData, data, interactionData)
    }

    func track(
        _ event: PaywallEvent,
        flowEventNotifier: FlowEventNotifier = .init(),
        flowEventNames: FlowEvent.PaywallNames? = nil
    ) {
        var acceptedEvents: [FlowEvent]?
        self.track(event,
                   flowEventNotifier: flowEventNotifier,
                   flowEventNames: flowEventNames,
                   acceptedEvents: &acceptedEvents)
    }

    private func track(
        _ event: PaywallEvent,
        flowEventNotifier: FlowEventNotifier,
        flowEventNames: FlowEvent.PaywallNames?,
        acceptedEvents: inout [FlowEvent]?
    ) {
        self.eventDispatcher { [purchases = self.purchases] in
            await purchases.track(paywallEvent: event)
        }
        if flowEventNotifier.handler != nil || acceptedEvents != nil,
           let flowEvent = FlowEvent(event, names: flowEventNames) {
            flowEventNotifier(flowEvent)
            acceptedEvents?.append(flowEvent)
        }
    }

    func track(_ event: WorkflowEvent, flowEventNotifier: FlowEventNotifier = .init()) {
        self.eventDispatcher { [purchases = self.purchases] in
            await purchases.track(workflowEvent: event)
        }
        Self.notify(flowEventNotifier) { FlowEvent(event) }
    }

    private static func notify(_ notifier: FlowEventNotifier, _ makeEvent: () -> FlowEvent?) {
        guard notifier.handler != nil,
              let event = makeEvent() else { return }
        notifier(event)
    }

    func componentInteractionLogger(
        sessionID: SessionID?,
        onInteraction: PaywallInteractionNotifier = .init(),
        onAnyInteraction: ((
            PaywallEvent.ComponentInteractionData, PaywallEvent.CreationData, PaywallEvent?
        ) -> Void)? = nil
    ) -> ComponentInteractionLogger {
        let send: (PaywallEvent.ComponentInteractionData, Bool) -> Bool = { [weak self] interactionData, flowOnly in
            let creationData = PaywallEvent.CreationData()
            let event = sessionID.flatMap {
                flowOnly
                    ? self?.componentInteractionEvent(interactionData, sessionID: $0, creationData: creationData)
                    : self?.trackComponentInteraction(interactionData, sessionID: $0, creationData: creationData)
            }
            guard sessionID == nil || event != nil else { return false }
            if let event, !flowOnly, onInteraction.handler != nil {
                onInteraction(PaywallInteractionEvent(event))
            }
            onAnyInteraction?(interactionData, creationData, event)
            return event != nil && !flowOnly
        }
        return .init(action: { send($0, false) }, flowOnlyAction: { _ = send($0, true) })
    }

    private func removeSessionsWhere(_ shouldRemove: (SessionState) -> Bool) {
        self.sessions = self.sessions.filter { !shouldRemove($0.value) }
    }

    private func trackPaywallCloseWhileLocked(
        sessionID: SessionID,
        flowEventNotifier: FlowEventNotifier,
        acceptedEvents: inout [FlowEvent]?
    ) -> Bool {
        guard var entry = self.sessions[sessionID],
              let data = entry.eventData,
              !entry.hasTrackedClose else {
            if self.sessions[sessionID]?.eventData == nil {
                Logger.debug("Attempted to track paywall close but eventData is nil for session \(sessionID)")
            } else if self.sessions[sessionID]?.hasTrackedClose == true {
                Logger.debug("Attempted to track paywall close but close was already tracked for session \(sessionID)")
            }
            return false
        }

        self.track(.close(.init(), data),
                   flowEventNotifier: flowEventNotifier,
                   flowEventNames: entry.flowEventNames,
                   acceptedEvents: &acceptedEvents)
        entry.hasTrackedClose = true
        self.sessions[sessionID] = entry
        return true
    }

    private struct SessionState {
        var eventData: PaywallEvent.Data?
        let flowEventNames: FlowEvent.PaywallNames?
        var hasTrackedClose: Bool = false
    }

}

/// Lightweight wrapper so views can emit control interaction events without depending on the full `PurchaseHandler`.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ComponentInteractionLogger {

    private let action: (PaywallEvent.ComponentInteractionData) -> Bool
    private let flowOnlyAction: (PaywallEvent.ComponentInteractionData) -> Void

    init(action: @escaping (PaywallEvent.ComponentInteractionData) -> Bool = { _ in false }) {
        self.init(action: action, flowOnlyAction: { _ in })
    }

    init(
        action: @escaping (PaywallEvent.ComponentInteractionData) -> Bool,
        flowOnlyAction: @escaping (PaywallEvent.ComponentInteractionData) -> Void
    ) {
        self.action = action
        self.flowOnlyAction = flowOnlyAction
    }

    @discardableResult
    func callAsFunction(_ interactionData: PaywallEvent.ComponentInteractionData) -> Bool {
        return self.action(interactionData)
    }

    func sendFlowEventOnly(_ interactionData: PaywallEvent.ComponentInteractionData) {
        self.flowOnlyAction(interactionData)
    }

}

/// `EnvironmentKey` for storing the paywall control interaction logger.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ComponentInteractionLoggerKey: EnvironmentKey {
    static let defaultValue: ComponentInteractionLogger = .init()
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var componentInteractionLogger: ComponentInteractionLogger {
        get { self[ComponentInteractionLoggerKey.self] }
        set { self[ComponentInteractionLoggerKey.self] = newValue }
    }
}
