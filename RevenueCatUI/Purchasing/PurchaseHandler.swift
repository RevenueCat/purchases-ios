//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchaseHandler.swift
//
//  Created by Nacho Soto on 7/13/23.

import Combine
import Foundation
@_spi(Internal) import RevenueCat
import StoreKit
import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// swiftlint:disable file_length

private struct TerminalOfferingWorkflowError: Error {}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PurchaseHandler: ObservableObject {

    typealias ResolveBranch = @Sendable (WorkflowBranch, String?, [String: CheckpointValue]) async -> WorkflowStepID

    enum ActionType {

        /// This is a pre-purchase or redeem code step where consuming applications can perform work
        case pendingPurchaseContinuation
        /// This is a pre-restore step where consuming applications can perform work
        case pendingRestoreContinuation
        case purchase
        case restore

        /// What Apple requires before the customer leaves the app to pay on the web.
        case externalPurchasePreparation

    }

    var appUserID: String { self.purchases.appUserID }

    private var cancellables: Set<AnyCancellable> = Set()

    private let purchases: PaywallPurchasesType
    private let customerCenterPreviewContext: (@Sendable () -> (appUserID: String, isSandbox: Bool))?
    private let customerCenterPreviewURLHandler: (@Sendable (URL) async throws -> Void)?
    let resolveBranch: ResolveBranch
    private let paywallEventTracker: PaywallEventTracker
    private var flowEventNotifier = FlowEventNotifier()
    @MainActor
    var checkpointFlowEventHandler: (@MainActor (FlowEvent) -> Void)?
    private let keyWindowFocusResigner: KeyWindowFocusResigning
    private let onNativeCheckoutCancelled: @MainActor (Date, String, PresentationContext?, Bool) -> Void

    #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
    private let presentationWindowStore = PresentationWindowStore()
    #endif

    /// Side-by-side paywalls should use separate `PurchaseHandler` instances so each keeps its own session.
    private var activePaywallSessionID: PaywallEvent.SessionID?

    #if os(iOS) && canImport(WebKit)
    /// The checkout this paywall's customer was last given and has not settled. Released with the paywall
    /// session, so a customer who comes back later starts afresh.
    var keptHostedCheckout: HostedCheckout.KeptCheckout?

    /// What the paywall is telling the customer about a hosted checkout, until they acknowledge it.
    @Published
    fileprivate(set) var hostedCheckoutResolutionToShow: HostedCheckout.Resolution?
    #endif

    /// Where responsibility for completing purchases lies
    var purchasesAreCompletedBy: PurchasesAreCompletedBy {
        purchases.purchasesAreCompletedBy
    }

    var subscriptionHistoryTracker: SubscriptionHistoryTracker {
        purchases.subscriptionHistoryTracker
    }

    /// `false` if this `PurchaseHandler` is not backend by a configured `Purchases`instance.
    let isConfigured: Bool

    var preferredLocales: [Locale] {
        return purchases.preferredLocales.map(Locale.init)
    }

    /// Whether the SDK is running in UI preview mode.
    var isUIPreviewMode: Bool {
        return purchases.isUIPreviewMode
    }

    /// Only the injected Customer Center provider enables isolated mobile-app preview behavior.
    var isCustomerCenterPreview: Bool {
        return customerCenterPreviewContext != nil
    }

    /// Resolves checkout URL parameters from the isolated preview provider when one is supplied.
    var webCheckoutContext: (appUserID: String, isSandbox: Bool) {
        if let customerCenterPreviewContext {
            return customerCenterPreviewContext()
        }
        guard Purchases.isConfigured else { return ("", false) }
        return (Purchases.shared.appUserID, Purchases.shared.isSandbox)
    }

    /// Whether remote config (and, with it, paywall workflows) is enabled. The single gate for both:
    /// they ship together, so there's no separate workflows switch.
    var remoteConfigEnabled: Bool {
        return purchases.remoteConfigEnabled
    }

    /// Whether a purchase is currently in progress
    @Published
    var packageBeingPurchased: Package?

    /// Whether a purchase or restore is currently in progress
    @Published
    var actionTypeInProgress: ActionType?

    /// Whether a purchase or restore is currently in progress
    var actionInProgress: Bool {
        return actionTypeInProgress != nil
    }

    var configuredStoreEnvironment: ConfiguredStoreEnvironment {
        return purchases.configuredStoreEnvironment
    }

    /// The result of a purchase completed in the current session.
    /// This is reset when a new paywall session starts, allowing us to track
    /// whether a purchase happened during this specific paywall presentation.
    /// More extensible than a boolean - gives access to full result data for
    /// potential future exit offer triggers (e.g., based on specific products).
    @Published
    fileprivate(set) var sessionPurchaseResult: PaywallPurchaseResult? {
        willSet {
            if haveBothBeenCanceled(lhs: newValue, rhs: sessionPurchaseResult) {
                self.consecutiveCancellationRequestID = UUID()
            }
        }
    }

    /// Unique identifier for the latest `consecutiveCancellationRequestID`.
    /// This allows SwiftUI preference listeners to receive consecutive identical results.
    @Published
    fileprivate(set) var consecutiveCancellationRequestID: UUID?

    private let webCheckoutOpenedSubject = PassthroughSubject<Void, Never>()
    private let urlOpenedSubject = PassthroughSubject<URL, Never>()

    /// One-time events, deliberately not replayed when another paywall reuses this handler.
    var webCheckoutOpenedPublisher: AnyPublisher<Void, Never> {
        self.webCheckoutOpenedSubject.eraseToAnyPublisher()
    }

    var urlOpenedPublisher: AnyPublisher<URL, Never> {
        self.urlOpenedSubject.eraseToAnyPublisher()
    }

    /// Whether a purchase was successfully completed in the current session.
    /// Convenience property for checking if we should skip exit offers.
    var hasPurchasedInSession: Bool {
        guard case .purchased = sessionPurchaseResult else { return false }
        return true
    }

    @MainActor private var didCompletePaywallInSession = false

    @MainActor
    var hasCompletedPaywallInSession: Bool {
        self.hasPurchasedInSession || self.didCompletePaywallInSession
    }

    /// Records that the presenter decided to close the paywall after completion.
    @MainActor
    func markPaywallCompleted() {
        self.didCompletePaywallInSession = true
    }

    /// When a purchase completes, this will include the `CustomerInfo`
    /// associated to it IF RevenueCat is making the purchase.
    @Published
    fileprivate(set) var purchaseResult: PaywallPurchaseResult?

    /// When `purchasesAreCompletedBy` is `.myApp`, this is the app-defined
    /// callback method that performs the purchase
    @Published
    private(set) var performPurchaseWithContext: PerformPurchaseWithContext?

    /// When `purchasesAreCompletedBy` is `.myApp`, this is the app-defined
    /// callback method that performs the restore
    @Published
    private(set) var performRestore: PerformRestore?

    /// Whether a restore is currently in progress
    @Published
    fileprivate(set) var restoreInProgress: Bool = false

    /// Set manually by `setRestored(:_)` once the user is notified that restoring was successful..
    @Published
    fileprivate(set) var restoredCustomerInfo: RestoreResult?

    /// Error produced during a purchase.
    @Published
    fileprivate(set) var purchaseError: Error?

    /// Error produced during restoring..
    @Published
    fileprivate(set) var restoreError: Error?

    convenience init(purchases: Purchases = .shared,
                     performPurchase: PerformPurchase? = nil,
                     performRestore: PerformRestore? = nil,
                     performPurchaseWithContext: PerformPurchaseWithContext? = nil,
                     purchaseResultPublisher: AnyPublisher<PurchaseResultData, Never> = NotificationCenter
                         .default
                         .purchaseCompletedPublisher(),
                     eventTracker: PaywallEventTracker = .shared,
                     keyWindowFocusResigner: KeyWindowFocusResigning = KeyWindowFocusResigner()
    ) {
        self.init(isConfigured: true,
                  purchases: purchases,
                  resolveBranch: { [purchases] branch, checkpoint, variables in
                      await purchases.resolveBranch(
                          branch, entryCheckpointIdentifier: checkpoint, customVariables: variables
                      )
                  },
                  performPurchase: performPurchase,
                  performRestore: performRestore,
                  performPurchaseWithContext: performPurchaseWithContext,
                  purchaseResultPublisher: purchaseResultPublisher,
                  eventTracker: eventTracker,
                  keyWindowFocusResigner: keyWindowFocusResigner,
                  onNativeCheckoutCancelled: { [weak purchases] date, appUserID, context, isPaywallVisible in
                      #if os(iOS) && !targetEnvironment(macCatalyst)
                      guard let purchases else { return }
                      let trigger = StandardCheckpointTrigger.checkoutCancelled(
                          date: date,
                          appUserID: appUserID,
                          presentationContext: context,
                          isPaywallVisible: isPaywallVisible
                      )
                      _ = Task<Void, Never> { @MainActor in
                          await purchases.reachStandardCheckpoint(trigger)
                      }
                      #endif
                  }
        )
    }

    init(
        isConfigured: Bool = true,
        purchases: PaywallPurchasesType,
        resolveBranch: @escaping ResolveBranch = { branch, _, _ in
            branch.fallbackStepId
        },
        customerCenterPreviewContext: (@Sendable () -> (appUserID: String, isSandbox: Bool))? = nil,
        customerCenterPreviewURLHandler: (@Sendable (URL) async throws -> Void)? = nil,
        performPurchase: PerformPurchase? = nil,
        performRestore: PerformRestore? = nil,
        performPurchaseWithContext: PerformPurchaseWithContext? = nil,
        purchaseResultPublisher: AnyPublisher<PurchaseResultData, Never> = NotificationCenter
            .default
            .purchaseCompletedPublisher(),
        eventTracker: PaywallEventTracker,
        keyWindowFocusResigner: KeyWindowFocusResigning = KeyWindowFocusResigner(),
        onNativeCheckoutCancelled: @escaping @MainActor (Date, String, PresentationContext?, Bool) -> Void
    ) {
        self.isConfigured = isConfigured
        self.purchases = purchases
        self.customerCenterPreviewContext = customerCenterPreviewContext
        self.customerCenterPreviewURLHandler = customerCenterPreviewURLHandler
        self.resolveBranch = resolveBranch
        self.paywallEventTracker = eventTracker
        self.keyWindowFocusResigner = keyWindowFocusResigner
        self.onNativeCheckoutCancelled = onNativeCheckoutCancelled
        self.performPurchaseWithContext = performPurchaseWithContext
            ?? performPurchase.map { legacyPurchase -> PerformPurchaseWithContext in
                { context in await legacyPurchase(context.package) }
            }
        self.performRestore = performRestore

        purchaseResultPublisher
            .map(PaywallPurchaseResult.init)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] result in
                self?.setResult(result)
            }
            .store(in: &cancellables)
    }

#if os(iOS)
    /// Keeps Customer Center previews independent of the configured Purchases instance and its events.
    static func customerCenterPreview(
        provider: CustomerCenterPreviewProvider,
        performPurchase: @escaping PerformPurchase,
        performRestore: @escaping PerformRestore
    ) -> PurchaseHandler {
        let purchases = NotConfiguredPurchases(
            purchasesAreCompletedBy: .myApp,
            customerInfoProvider: { try await provider.customerInfo() },
            isUIPreviewMode: true,
            storeFrontCountryCode: provider.storeFrontCountryCode
        )
        return .init(
            purchases: purchases,
            customerCenterPreviewContext: { (provider.appUserID, provider.isSandbox) },
            customerCenterPreviewURLHandler: { try await provider.handlePreviewAction(.openURL($0)) },
            performPurchase: performPurchase,
            performRestore: performRestore,
            purchaseResultPublisher: Empty().eraseToAnyPublisher(),
            eventTracker: .init(purchases: purchases),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }
#endif

    /// Sends the checkout URL to the preview provider.
    /// Returns `true` when checkout completed, so the caller can dismiss.
    @MainActor
    func performCustomerCenterPreviewCheckout(url: URL) async throws -> Bool {
        guard let customerCenterPreviewURLHandler, !actionInProgress, !Task.isCancelled else { return false }
        startAction(.externalPurchasePreparation)
        defer { actionTypeInProgress = nil }

        do {
            try await customerCenterPreviewURLHandler(url)
            try Task.checkCancellation()
            signalWebCheckoutOpened()
            return true
        } catch is CancellationError {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            throw error
        }
    }

    private func setResult(_ result: PaywallPurchaseResult) {
        guard result != self.purchaseResult else {
            return
        }
        self.purchaseResult = result
    }

    deinit {
        cancellables.removeAll()
    }

}

#if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {

    @MainActor
    var presentationWindow: PurchasePresentationWindow? {
        return self.presentationWindowStore.window
    }

    @MainActor
    func updatePresentationWindow(_ window: PurchasePresentationWindow?, reportedBy owner: AnyObject) {
        self.presentationWindowStore.update(window, reportedBy: owner)
    }

}
#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {

    func customerInfo() async throws -> CustomerInfo {
        return try await self.purchases.customerInfo()
    }

    var preferredLocaleOverride: Locale? {
        return purchases.preferredLocaleOverride.map(Locale.init)
    }

    /// The override as set, since `Locale(identifier:)` can drop BCP 47 extensions such as `-u-nu-arab`.
    var preferredLocaleOverrideIdentifier: String? {
        return purchases.preferredLocaleOverride
    }

    /// Resets purchase state for a new paywall session.
    ///
    /// This is called when a paywall appears to ensure we track purchases for the current session only.
    /// The presenting modifier reuses this handler across presentations. Reset the purchase and restore
    /// results and the presenter's completion decision so they only affect the current paywall session.
    @MainActor
    func resetForNewSession() {
        if let sessionID = self.activePaywallSessionID {
            self.paywallEventTracker.discardSession(sessionID: sessionID)
        }
        self.sessionPurchaseResult = nil
        self.consecutiveCancellationRequestID = nil
        self.purchaseResult = nil
        self.restoredCustomerInfo = nil
        self.didCompletePaywallInSession = false
        self.activePaywallSessionID = nil
        #if os(iOS) && canImport(WebKit)
        self.keptHostedCheckout = nil
        self.hostedCheckoutResolutionToShow = nil
        #endif
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {
    func withPendingPurchaseContinuation<T>(_ continuation: () async throws -> T) async rethrows -> T {
        return try await self.withPendingContinuation(.pendingPurchaseContinuation, continuation)
    }

    func withPendingRestoreContinuation<T>(_ continuation: () async throws -> T) async rethrows -> T {
        return try await self.withPendingContinuation(.pendingRestoreContinuation, continuation)
    }

    private func withPendingContinuation<T>(
        _ actionType: ActionType,
        _ continuation: () async throws -> T
    ) async rethrows -> T {
        await MainActor.run {
            self.startAction(actionType)
        }
        do {
            let result = try await continuation()
            await MainActor.run {
                if self.actionTypeInProgress == actionType {
                    self.actionTypeInProgress = nil
                }
            }
            return result
        } catch {
            await MainActor.run {
                if self.actionTypeInProgress == actionType {
                    self.actionTypeInProgress = nil
                }
            }
            throw error
        }
    }

    /// Asks the app's purchase interceptor, if it set one, whether the purchase of `package` may go ahead.
    func shouldProceed(withPurchaseOf package: Package, interceptor: PurchaseInitiatedAction?) async -> Bool {
        guard let interceptor else {
            return true
        }

        return await self.withPendingPurchaseContinuation {
            await withCheckedContinuation { continuation in
                interceptor(package, resume: ResumeAction { shouldProceed in
                    continuation.resume(returning: shouldProceed)
                })
            }
        }
    }

    /// Runs `preparation` with the paywall marked as busy, so the button the customer tapped cannot start a
    /// second trip out of the app while Apple's flow is under way.
    ///
    /// A call that finds the paywall already busy leaves the mark alone, so it cannot free the paywall while
    /// the flow that set it is still running.
    func withExternalPurchasePreparation<T>(_ preparation: () async throws -> T) async rethrows -> T {
        let marked = await MainActor.run { () -> Bool in
            guard actionTypeInProgress == nil else {
                return false
            }

            startAction(.externalPurchasePreparation)
            return true
        }

        let result = try await preparation()

        if marked {
            await MainActor.run {
                if actionTypeInProgress == .externalPurchasePreparation {
                    self.actionTypeInProgress = nil
                }
            }
        }

        return result
    }

    /// Asks for a checkout the customer completes without leaving the app, with the paywall marked as busy
    /// throughout so the button they tapped cannot start a second one.
    ///
    /// `package` is the package being purchased meanwhile, which is what reports the purchase as started.
    ///
    /// - Parameter previousSession: The checkout this paywall gave the customer before, for the backend to
    /// hand back if they can still carry on with it.
    @MainActor
    func startHostedCheckout(package: Package,
                             previousSession: HostedCheckoutSession?) async -> HostedCheckoutStartResult {
        self.packageBeingPurchased = package
        defer { self.packageBeingPurchased = nil }

        // Carried so that the purchase the customer makes on the page is attributed to the paywall that sent
        // them there.
        let paywallEvent = self.createPurchaseInitiatedEvent(package: package)
        if let paywallEvent { self.track(paywallEvent) }

        return await self.withExternalPurchasePreparation {
            await self.purchases.startHostedCheckout(package: package,
                                                     paywallEvent: paywallEvent,
                                                     previousSession: previousSession)
        }
    }

    /// Runs `confirmation` with the paywall showing a purchase under way, for a checkout the backend still has
    /// to confirm.
    ///
    /// A checkout confirmed while the customer is busy with something else, as when its page returned after they
    /// closed it, is confirmed without showing it: that would end what they are doing.
    @MainActor
    func whileConfirmingHostedCheckout<T>(_ confirmation: () async -> T) async -> T {
        guard !self.actionInProgress else {
            return await confirmation()
        }

        self.purchaseError = nil
        self.startAction(.purchase)
        defer { self.actionTypeInProgress = nil }

        return await confirmation()
    }

    func pollHostedCheckout(sessionID: HostedCheckoutSessionID) async -> (result: HostedCheckoutPollResult,
                                                                          customerInfo: CustomerInfo?) {
        return await self.purchases.pollHostedCheckout(sessionID: sessionID)
    }

    /// Whether web purchase links opened in the browser go through Apple's external purchase flow first.
    var useExternalPurchaseCustomLinks: Bool {
        return self.purchases.useExternalPurchaseCustomLinks
    }

    /// Runs what Apple requires before a web purchase link takes the customer out of the app, with the paywall
    /// marked as busy throughout so the button they tapped cannot start a second one.
    func prepareExternalPurchaseLink() async -> ExternalPurchaseLinkResult {
        return await self.withExternalPurchasePreparation {
            await self.purchases.prepareExternalPurchaseLink()
        }
    }

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func invalidateCustomerInfoCache() {
        self.purchases.invalidateCustomerInfoCache()
    }
#endif

#if !os(tvOS)
    func failedToLoadFont(_ fontConfig: UIConfig.FontsConfig) {
        self.purchases.failedToLoadFontWithConfig(fontConfig)
    }
#endif

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {

#if !os(tvOS)
    struct ResolvedPaywallViewData {
        let offering: Offering
        let workflowContext: WorkflowContext?
        let workflowError: Error?
    }
#endif

    func cachedInitialOffering(for content: PaywallViewConfiguration.Content) -> Offering? {
#if !os(tvOS)
        let remoteConfigEnabled = self.remoteConfigEnabled
#else
        // The workflows endpoint isn't available on tvOS, so always fall through to the cached switch.
        let remoteConfigEnabled = false
#endif

        return self.cachedInitialOffering(for: content, remoteConfigEnabled: remoteConfigEnabled)
    }

#if !os(tvOS)
    func cachedInitialPaywallViewData(
        for content: PaywallViewConfiguration.Content
    ) -> ResolvedPaywallViewData? {
        return self.cachedInitialPaywallViewData(
            for: content,
            remoteConfigEnabled: self.remoteConfigEnabled
        )
    }

    func cachedInitialPaywallViewData(
        for content: PaywallViewConfiguration.Content,
        remoteConfigEnabled: Bool
    ) -> ResolvedPaywallViewData? {
        if !remoteConfigEnabled {
            guard let offering = self.cachedInitialOffering(
                for: content,
                remoteConfigEnabled: remoteConfigEnabled
            ) else {
                return nil
            }

            return .init(offering: offering, workflowContext: nil, workflowError: nil)
        }

        if case let .offering(offering) = content,
           offering.internalPaywallComponents != nil {
            return .init(offering: offering, workflowContext: nil, workflowError: nil)
        }

        guard let cachedOfferings = self.purchases.cachedOfferings,
              let offering = self.initialOffering(
                content: content,
                from: cachedOfferings
              ) else {
            return nil
        }

        guard offering.paywall == nil else {
            return .init(offering: offering, workflowContext: nil, workflowError: nil)
        }

        guard let fetchResult = self.purchases.cachedWorkflow(forOfferingIdentifier: offering.identifier),
              let context = try? Self.makeWorkflowContext(
                workflow: fetchResult.workflow,
                uiConfig: fetchResult.uiConfig,
                allOfferings: cachedOfferings,
                presentedOfferingContext: offering.presentedOfferingContext,
                developerProvidedOffering: content.passedOffering,
                workflowBlobRef: fetchResult.workflowBlobRef,
                traceId: offering.presentedOfferingContext?.traceID
              ) else {
            return nil
        }

        return .init(offering: context.initialOffering, workflowContext: context, workflowError: nil)
    }
#endif

    // Exposes the gate so tests can cover both states deterministically, without having to configure
    // the SDK in custom entitlement computation mode.
    func cachedInitialOffering(
        for content: PaywallViewConfiguration.Content,
        remoteConfigEnabled: Bool
    ) -> Offering? {
        // The passed/cached offering alone can't drive a workflow paywall: under workflows the
        // rendered offering is the workflow screen's offering with its workflow-mapped components,
        // and it needs a WorkflowContext the offering doesn't carry.
        if remoteConfigEnabled {
#if !os(tvOS)
            return self.cachedInitialPaywallViewData(
                for: content,
                remoteConfigEnabled: remoteConfigEnabled
            )?.offering
#else
            return nil
#endif
        }

        return self.initialOffering(
            content: content,
            from: self.purchases.cachedOfferings
        )
    }

    private func initialOffering(
        content: PaywallViewConfiguration.Content,
        from cachedOfferings: Offerings?
    ) -> Offering? {
        switch content {
        case let .offering(offering):
            return offering
        case .defaultOffering:
            return cachedOfferings?.current
        case let .offeringIdentifier(identifier, presentedOfferingContext):
            let offering = cachedOfferings?.offering(identifier: identifier)
            if let presentedOfferingContext {
                return offering?.withPresentedOfferingContext(presentedOfferingContext)
            }
            return offering
        }
    }

    func resolveOffering(for content: PaywallViewConfiguration.Content) async -> Offering? {
        if case let .offering(offering) = content {
            return offering
        }

        do {
            return try await self.resolveOfferingOrThrow(for: content)
        } catch {
            Logger.error(Strings.errorFetchingOfferings(error))
            return nil
        }
    }

    func resolveOfferingOrThrow(for content: PaywallViewConfiguration.Content) async throws -> Offering {
#if !os(tvOS)
        return try await self.resolvePaywallViewData(for: content).offering
#else
        switch content {
        case let .offering(offering):
            return offering
        case .defaultOffering:
            return try await self.purchases.offerings().current.orThrow(PaywallError.noCurrentOffering)
        case let .offeringIdentifier(identifier, presentedOfferingContext):
            return try await self.resolveOfferingIdentifier(
                identifier: identifier,
                presentedOfferingContext: presentedOfferingContext
            )
        }
#endif
    }

    private func resolveOfferingIdentifier(
        identifier: String,
        presentedOfferingContext: PresentedOfferingContext?
    ) async throws -> Offering {
        let offering = try await self.purchases.offerings()
            .offering(identifier: identifier)
            .orThrow(PaywallError.offeringNotFound(identifier: identifier))

        if let presentedOfferingContext {
            return offering.withPresentedOfferingContext(presentedOfferingContext)
        }

        return offering
    }

#if !os(tvOS)
    func resolvePaywallViewData(
        for content: PaywallViewConfiguration.Content
    ) async throws -> ResolvedPaywallViewData {
        return try await self.resolvePaywallViewData(
            for: content,
            remoteConfigEnabled: self.remoteConfigEnabled
        )
    }

    func resolvePaywallViewData(
        for content: PaywallViewConfiguration.Content,
        remoteConfigEnabled: Bool
    ) async throws -> ResolvedPaywallViewData {
        switch content {
        case let .offering(offering):
            // resolveWorkflowContext fetches offerings itself when the workflow path is taken.
            return try await self.resolvePaywallViewData(
                for: offering,
                offerings: nil,
                remoteConfigEnabled: remoteConfigEnabled,
                developerProvidedOffering: offering
            )
        case .defaultOffering:
            let offerings = try await self.purchases.offerings()
            let offering = try offerings.current.orThrow(PaywallError.noCurrentOffering)
            return try await self.resolvePaywallViewData(
                for: offering,
                offerings: offerings,
                remoteConfigEnabled: remoteConfigEnabled,
                developerProvidedOffering: nil
            )
        case let .offeringIdentifier(identifier, presentedOfferingContext):
            let offerings = try await self.purchases.offerings()
            let offering = try offerings
                .offering(identifier: identifier)
                .orThrow(PaywallError.offeringNotFound(identifier: identifier))

            let resolvedOffering: Offering
            if let presentedOfferingContext {
                resolvedOffering = offering.withPresentedOfferingContext(presentedOfferingContext)
            } else {
                resolvedOffering = offering
            }

            return try await self.resolvePaywallViewData(
                for: resolvedOffering,
                offerings: offerings,
                remoteConfigEnabled: remoteConfigEnabled,
                developerProvidedOffering: nil
            )
        }
    }
#endif

#if !os(tvOS)
    /// Returns `provided`, or fetches offerings.
    private func resolveOfferings(_ provided: Offerings?) async throws -> Offerings {
        if let provided { return provided }
        return try await self.purchases.offerings()
    }

    /// Routes a resolved offering to its attached paywall or the workflows endpoint. Offerings
    /// decoded from the backend retain only `hasPaywallComponents`, so an actual components payload
    /// identifies a render-ready offering supplied by a preview client.
    /// `developerProvidedOffering` is the developer-supplied instance; it replaces the fetched offering
    /// for workflow steps that reference the same identifier.
    private func resolvePaywallViewData(
        for offering: Offering,
        offerings: Offerings?,
        remoteConfigEnabled: Bool,
        developerProvidedOffering: Offering?
    ) async throws -> ResolvedPaywallViewData {
        guard remoteConfigEnabled,
              offering.paywall == nil,
              offering.internalPaywallComponents == nil else {
            return .init(offering: offering, workflowContext: nil, workflowError: nil)
        }

        do {
            let context = try await self.resolveWorkflowContext(
                offering: offering,
                offerings: offerings,
                developerProvidedOffering: developerProvidedOffering
            )

            return .init(offering: context.initialOffering, workflowContext: context, workflowError: nil)
        } catch is TerminalOfferingWorkflowError {
            return .init(offering: offering, workflowContext: nil, workflowError: nil)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else {
                throw error
            }

            if error.isOfferingWithoutWorkflowError {
                Logger.warning(
                    Strings.offering_has_no_workflow_falling_back_to_default_paywall(
                        offeringIdentifier: offering.identifier
                    )
                )
                return .init(offering: offering, workflowContext: nil, workflowError: nil)
            } else {
                Logger.error(
                    Strings.workflow_failed_to_load_falling_back_to_default_paywall(
                        offeringIdentifier: offering.identifier,
                        error: error
                    )
                )
                return .init(offering: offering, workflowContext: nil, workflowError: error)
            }
        }
    }

    // Callers gate on remoteConfigEnabled before reaching this point, so this assumes
    // workflows are enabled and always resolves against the workflow endpoint.
    func resolveWorkflowContext(
        offering: Offering,
        offerings: Offerings?,
        developerProvidedOffering: Offering?
    ) async throws -> WorkflowContext {
        do {
            let presentedOfferingContext = offering.presentedOfferingContext
            // A missing mapping can fall back without waiting for offerings to finish their first config sync.
            let workflowID = try await self.purchases.workflowIDForPresentation(offeringID: offering.identifier)
            async let workflow = self.purchases.workflow(forWorkflowIdentifier: workflowID)
            let allOfferings = try await self.resolveOfferings(offerings)
            let fetchResult = try await workflow

            return try Self.makeWorkflowContext(
                workflow: fetchResult.workflow,
                uiConfig: fetchResult.uiConfig,
                allOfferings: allOfferings,
                presentedOfferingContext: presentedOfferingContext,
                developerProvidedOffering: developerProvidedOffering,
                workflowBlobRef: fetchResult.workflowBlobRef,
                traceId: presentedOfferingContext?.traceID
            )
        } catch WorkflowError.uiConfigUnavailable(let workflowId) {
            throw PaywallError.workflowUiConfigUnavailable(workflowId: workflowId)
        }
    }

    /// Builds a ``WorkflowContext`` from already-resolved `workflow` + `allOfferings`. The context's
    /// `initialOffering` carries the workflow screen's offering with its mapped paywall components
    /// applied, so callers can read `context.initialOffering` instead of receiving it separately.
    /// Shared by the async resolve path and the synchronous cache seed: the async path lets the thrown
    /// error propagate, while the seed treats any throw as a miss (via `try?`).
    /// Throws a specific ``PaywallError`` when the initial step or its screen cannot be rendered. An absent
    /// offering, whether the initial screen declares one or not, is
    /// rendered as content-only so the workflow UI can surface its configuration error.
    /// `developerProvidedOffering` is the developer-supplied instance (e.g. `PaywallView(offering:)`); it is used
    /// as the base offering instead of the `allOfferings` entry when the initial step references its identifier.
    static func makeWorkflowContext(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig,
        allOfferings: Offerings,
        presentedOfferingContext: PresentedOfferingContext?,
        developerProvidedOffering: Offering?,
        workflowBlobRef: String? = nil,
        traceId: String? = nil,
        checkpointIdentifier: String? = nil
    ) throws -> WorkflowContext {
        guard let step = workflow.steps[workflow.initialStepId] else {
            throw PaywallError.workflowInitialStepNotFound(
                stepId: workflow.initialStepId,
                workflowId: workflow.id
            )
        }
        guard !step.isOfferingStep else {
            throw TerminalOfferingWorkflowError()
        }
        guard let screenID = step.screenId else {
            throw PaywallError.workflowInitialStepMissingScreenIdentifier(
                stepId: step.id,
                workflowId: workflow.id
            )
        }
        guard let screen = workflow.screens[screenID] else {
            throw PaywallError.workflowInitialScreenNotFound(
                screenId: screenID,
                workflowId: workflow.id
            )
        }

        let paywallComponents = WorkflowScreenMapper.toPaywallComponents(
            screen: screen,
            uiConfig: uiConfig,
            paywallId: screenID
        )

        let offerings = WorkflowOfferings(
            offerings: allOfferings,
            developerProvidedOffering: developerProvidedOffering
        )
        let baseOffering = workflow.offeringIdentifier(for: step).flatMap(offerings.offering(identifier:))
        let initialOffering = WorkflowContext.renderingOffering(
            baseOffering: baseOffering,
            paywallComponents: paywallComponents
        )

        let offering = presentedOfferingContext.map(initialOffering.withPresentedOfferingContext) ?? initialOffering

        return WorkflowContext(
            workflow: workflow,
            uiConfig: uiConfig,
            offerings: offerings,
            initialOffering: offering,
            presentedOfferingContext: presentedOfferingContext,
            workflowBlobRef: workflowBlobRef,
            traceId: traceId,
            checkpointIdentifier: checkpointIdentifier
        )
    }

    #endif

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {

    /// Returns a new instance of `PurchaseHandler` using `Purchases.shared` if `Purchases`
    /// has been configured, and using a PurchaseHandler that cannot be used for purchases otherwise.
    static func `default`(performPurchase: PerformPurchase? = nil,
                          performRestore: PerformRestore? = nil,
                          performPurchaseWithContext: PerformPurchaseWithContext? = nil) -> Self {
        return Purchases.isConfigured ? .init(performPurchase: performPurchase,
                                              performRestore: performRestore,
                                              performPurchaseWithContext: performPurchaseWithContext) :
                                        Self.notConfigured(performPurchase: performPurchase,
                                                           performRestore: performRestore,
                                                           performPurchaseWithContext: performPurchaseWithContext)
    }

    static func `default`(performPurchase: PerformPurchase? = nil,
                          performRestore: PerformRestore? = nil,
                          performPurchaseWithContext: PerformPurchaseWithContext? = nil,
                          customerInfo: CustomerInfo,
                          purchasesAreCompletedBy: PurchasesAreCompletedBy) -> Self {
        return Purchases.isConfigured ? .init(performPurchase: performPurchase,
                                              performRestore: performRestore,
                                              performPurchaseWithContext: performPurchaseWithContext) :
                                        Self.notConfigured(performPurchase: performPurchase,
                                                           performRestore: performRestore,
                                                           performPurchaseWithContext: performPurchaseWithContext,
                                                           customerInfo: customerInfo,
                                                           purchasesAreCompletedBy: purchasesAreCompletedBy)
    }

    #if !os(tvOS)
    static func `default`(myAppPurchaseLogic: MyAppPurchaseLogic?) -> Self {
        return .default(performRestore: myAppPurchaseLogic?.performRestore,
                        performPurchaseWithContext: myAppPurchaseLogic?.performPurchaseWithContext)
    }
    #endif

    // MARK: - Purchase

    @MainActor
    func purchase(package: Package) async throws {
        try await purchase(package: package, promotionalOffer: nil)
    }

    @MainActor
    func purchase(package: Package, promotionalOffer: PromotionalOffer?) async throws {
        switch self.purchases.purchasesAreCompletedBy {
        case .revenueCat:
            try await performPurchase(package: package, promotionalOffer: promotionalOffer)
        case .myApp:
            try await performExternalPurchaseLogic(package: package, promotionalOffer: promotionalOffer)
        }
    }

    @MainActor
    func performPurchase(package: Package, promotionalOffer: PromotionalOffer?) async throws {
        Logger.debug(Strings.executing_purchase_logic)
        self.packageBeingPurchased = package
        self.purchaseResult = nil
        self.purchaseError = nil

        defer {
            self.packageBeingPurchased = nil
            self.actionTypeInProgress = nil
        }

        self.startAction(.purchase)
        let paywallEvent = self.createPurchaseInitiatedEvent(package: package)
        if let paywallEvent { self.track(paywallEvent) }

        let presentationContext = self.presentationContext
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let appUserID = self.appUserID
        let originatingSessionID = self.activePaywallSessionID
        var storeKit2UserCancelled = false
        let onStoreKit2UserCancelled: @MainActor @Sendable () -> Void = { storeKit2UserCancelled = true }

        func notifyNativeCheckoutCancelled() {
            // The window reader detaches when the paywall leaves its view hierarchy.
            let isOriginatingPaywallVisible = self.presentationWindow?.isHidden == false
                && self.activePaywallSessionID == originatingSessionID
            self.onNativeCheckoutCancelled(Date(), appUserID, presentationContext, isOriginatingPaywallVisible)
        }
        #else
        let onStoreKit2UserCancelled: (@MainActor @Sendable () -> Void)? = nil
        #endif

        do {
            let result = PaywallPurchaseResult(try await self.purchases.purchase(
                package: package,
                promotionalOffer: promotionalOffer,
                paywallEvent: paywallEvent,
                presentationContext: presentationContext,
                onStoreKit2UserCancelled: onStoreKit2UserCancelled
            ))

            if result == .cancelled {
                self.trackCancelledPurchase(package: package)
                #if os(iOS) && !targetEnvironment(macCatalyst)
                notifyNativeCheckoutCancelled()
                #endif
            }

            self.reportPurchaseOutcome(result)

        } catch {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            if storeKit2UserCancelled || (error as NSError).isPurchaseCancellation {
                notifyNativeCheckoutCancelled()
            }
            #endif
            self.trackPurchaseError(package: package, error: error)
            self.purchaseError = error
            throw error
        }
    }

    @MainActor
    func performExternalPurchaseLogic(package: Package, promotionalOffer: PromotionalOffer?) async throws {
        Logger.debug(Strings.executing_external_purchase_logic)

        guard let externalPurchaseMethod = self.performPurchaseWithContext else {
            throw PaywallError.performPurchaseAndRestoreHandlersNotDefined(
                missingBlocks: "performPurchaseWithContext is"
            )
        }

        self.packageBeingPurchased = package
        self.purchaseResult = nil
        self.purchaseError = nil

        defer {
            self.packageBeingPurchased = nil
            self.actionTypeInProgress = nil
        }

        self.startAction(.purchase)
        let paywallEvent = self.createPurchaseInitiatedEvent(package: package)
        if let paywallEvent { self.track(paywallEvent) }
        let productIdentifier = package.storeProduct.productIdentifier
        self.purchases.cachePurchaseData(
            presentedOfferingContext: package.presentedOfferingContext,
            paywallEvent: paywallEvent,
            productIdentifier: productIdentifier
        )

        let result = await externalPurchaseMethod(.init(package: package, promotionalOffer: promotionalOffer))

        if result.userCancelled {
            self.trackCancelledPurchase(package: package)
            self.purchases.clearCachedPurchaseData(productIdentifier: productIdentifier)
        }

        if let error = result.error {
            self.trackPurchaseError(package: package, error: error)
            self.purchases.clearCachedPurchaseData(productIdentifier: productIdentifier)
            self.purchaseError = error
            throw error
        }

        let resultInfo: PaywallPurchaseResult
        if result.userCancelled {
            resultInfo = .cancelled
        } else {
            resultInfo = .purchased(transaction: nil, customerInfo: try await self.purchases.customerInfo())
        }

        self.reportPurchaseOutcome(resultInfo)

    }

    @MainActor
    private func reportPurchaseOutcome(_ result: PaywallPurchaseResult) {
        // Set the session result first so the dismissal handler sees it when the sheet closes.
        withAnimation(Constants.defaultAnimation) {
            self.sessionPurchaseResult = result
        }

        self.setResult(result)
    }

    // MARK: - Hosted checkout

    #if os(iOS) && canImport(WebKit)
    /// Has the paywall tell the customer how a hosted checkout settled, or why it did not open.
    @MainActor
    func showHostedCheckoutResolution(_ resolution: HostedCheckout.Resolution) {
        self.hostedCheckoutResolutionToShow = resolution
    }

    /// Called once the customer has acknowledged what the paywall told them about a hosted checkout. A purchase
    /// is only reported now, since reporting it can close the paywall.
    @MainActor
    func acknowledgeHostedCheckoutResolution() {
        let resolution = self.hostedCheckoutResolutionToShow
        self.hostedCheckoutResolutionToShow = nil

        if case let .purchased(transaction, customerInfo) = resolution {
            self.handleHostedCheckoutPurchase(transaction: transaction, customerInfo: customerInfo)
        }
    }
    #endif

    /// Reports a checkout the backend confirmed the customer completed on a page presented inside the app, once
    /// the customer has been told the purchase went through.
    ///
    /// - Parameter transaction: The transaction the checkout made, absent where the backend gave no detail of it.
    /// - Parameter customerInfo: The `CustomerInfo` fetched when confirming the purchase.
    @MainActor
    private func handleHostedCheckoutPurchase(transaction: StoreTransaction?, customerInfo: CustomerInfo) {
        self.reportPurchaseOutcome(.purchased(transaction: transaction, customerInfo: customerInfo))
    }

    /// Reports a checkout that failed, as opposed to one the customer walked away from.
    ///
    /// - Parameter package: The package the checkout was started for, when it is still known. Only used to
    /// track the failure.
    @MainActor
    func handleHostedCheckoutFailure(_ error: Error, package: Package?) {
        if let package {
            self.trackPurchaseError(package: package, error: error)
        }

        self.purchaseError = error
    }

    /// Reports a checkout the customer walked away from, by declining Apple's notice or by closing the page presented
    /// inside the app before it returned.
    ///
    /// Closing the page does not mean the customer cancelled the checkout: they may have paid moments before. The
    /// paywall still reports a cancelled purchase, as it has no other way to say that no purchase is known. A payment
    /// that did go through is confirmed and reported as a purchase once the page reaches its success URL, or the
    /// customer taps buy again.
    ///
    /// - Parameter package: The package the checkout was started for, when it is still known. Only used to
    /// track the cancellation.
    @MainActor
    func handleHostedCheckoutDismissal(package: Package?) {
        if let package {
            self.trackCancelledPurchase(package: package)
        }

        self.reportPurchaseOutcome(.cancelled)
    }

    // MARK: - Restore

    func restorePurchases() async throws -> (info: CustomerInfo, success: Bool) {
        switch self.purchases.purchasesAreCompletedBy {
        case .revenueCat:
            return try await performRestorePurchases()
        case .myApp:
            return try await performExternalRestoreLogic()
        }
    }

    /// - Returns: `success` is `true` only when the resulting `CustomerInfo`
    /// had any transactions
    /// - Note: `restoredCustomerInfo` will be not be set after this method,
    /// instead `setRestored(_:)` must be manually called afterwards.
    /// This allows the UI to display an alert before dismissing the paywall.
    @MainActor
    func performRestorePurchases() async throws -> (info: CustomerInfo, success: Bool) {
        Logger.debug(Strings.executing_restore_logic)
        self.restoreInProgress = true
        self.restoredCustomerInfo = nil
        self.restoreError = nil

        self.startAction(.restore)
        defer {
            self.restoreInProgress = false
            self.actionTypeInProgress = nil
        }

        do {
            let customerInfo = try await self.purchases.restorePurchases()

            return (info: customerInfo,
                    success: customerInfo.hasActiveSubscriptionsOrNonSubscriptions)
        } catch {
            self.restoreError = error
            throw error
        }
    }

    @MainActor
    func performExternalRestoreLogic() async throws -> (info: CustomerInfo, success: Bool) {
        Logger.debug(Strings.executing_external_restore_logic)

        guard let externalRestoreMethod = self.performRestore else {
            throw PaywallError.performPurchaseAndRestoreHandlersNotDefined(missingBlocks: "performRestore is")
        }

        defer {
            self.restoreInProgress = false
            self.actionTypeInProgress = nil
        }

        self.restoreInProgress = true
        self.restoredCustomerInfo = nil
        self.restoreError = nil

        self.startAction(.restore)

        let result = await externalRestoreMethod()

        if let error = result.error {
            self.restoreError = error
            throw error
        }

        let customerInfo = try await self.purchases.customerInfo()

        // This is done by `RestorePurchasesButton` when using RevenueCat logic.
        self.setRestored(customerInfo, success: result.success)

        return (info: customerInfo, result.success)
    }

    @MainActor
    func setRestored(_ customerInfo: CustomerInfo, success: Bool) {
        self.restoredCustomerInfo = .init(customerInfo: customerInfo, success: success)
    }

    /// Delivers a web checkout event before any subsequent session reset.
    @MainActor
    func signalWebCheckoutOpened() {
        self.webCheckoutOpenedSubject.send(())
    }

    /// Delivers every URL opening, including consecutive openings of the same URL.
    @MainActor
    func signalURLOpened(_ url: URL) {
        self.urlOpenedSubject.send(url)
    }

    @MainActor
    func trackPaywallImpression(
        _ eventData: PaywallEvent.Data,
        flowEventNames: FlowEvent.PaywallNames? = nil
    ) {
        self.activePaywallSessionID = eventData.sessionIdentifier
        self.paywallEventTracker.trackPaywallImpression(
            eventData,
            flowEventNotifier: self.flowEventNotifier,
            flowEventNames: flowEventNames,
            onAcceptedEvent: self.checkpointFlowEventHandler
        )
    }

    /// Clears the active paywall session (without discarding its tracked events) so subsequent purchase
    /// events are unattributed until the next impression. Used when a non-paywall workflow step becomes
    /// current: it reports no impression, and a purchase there must not attribute to the prior step.
    func clearActivePaywallSession() {
        self.activePaywallSessionID = nil
    }

    func componentInteractionLogger(
        sessionID: PaywallEvent.SessionID?,
        flowStep: FlowEvent.Step?,
        onInteraction: PaywallInteractionNotifier = .init()
    ) -> ComponentInteractionLogger {
        return self.paywallEventTracker.componentInteractionLogger(
            sessionID: sessionID,
            onInteraction: onInteraction,
            onAnyInteraction: { [weak self] interaction, creationData, paywallEvent in
                MainActor.assumeIsolated {
                    self?.notifyFlowInteraction(
                        interaction,
                        creationData: creationData,
                        paywallEvent: paywallEvent,
                        flowStep: flowStep
                    )
                }
            }
        )
    }

    @MainActor
    private func notifyFlowInteraction(
        _ interaction: PaywallEvent.ComponentInteractionData,
        creationData: PaywallEvent.CreationData,
        paywallEvent: PaywallEvent?,
        flowStep: FlowEvent.Step?
    ) {
        guard self.flowEventNotifier.handler != nil || self.checkpointFlowEventHandler != nil else { return }
        let event = FlowEvent(interaction, creationData: creationData, paywallEvent: paywallEvent, step: flowStep)
        self.flowEventNotifier(event)
        self.checkpointFlowEventHandler?(event)
    }

    /// - Returns: whether the event was tracked
    @discardableResult
    @MainActor
    func trackPaywallClose() -> Bool {
        guard let sessionID = self.activePaywallSessionID else {
            return false
        }
        // Keep `activePaywallSessionID` set after close so `trackExitOffer` can still resolve paywall data.
        return self.trackPaywallClose(sessionID: sessionID)
    }

    /// Tracks a paywall close for a specific session, regardless of which session is currently active.
    /// A workflow keeps several paywall pages alive at once, so each page must close its own session
    /// rather than whichever one happened to be impressed last (which `trackPaywallClose()` uses).
    /// `activePaywallSessionID` is intentionally left untouched so exit-offer resolution still works.
    /// - Returns: whether the event was tracked
    @discardableResult
    @MainActor
    func trackPaywallClose(sessionID: PaywallEvent.SessionID) -> Bool {
        return self.paywallEventTracker.trackPaywallClose(
            sessionID: sessionID,
            flowEventNotifier: self.flowEventNotifier,
            onAcceptedEvent: self.checkpointFlowEventHandler
        )
    }

    /// - Returns: whether the event was tracked
    @discardableResult
    fileprivate func trackCancelledPurchase(package: Package) -> Bool {
        guard let sessionID = self.activePaywallSessionID else {
            return false
        }
        return self.paywallEventTracker.trackCancelledPurchase(package: package, sessionID: sessionID)
    }

    /// Creates a purchase-initiated paywall event for the given package.
    /// - Returns: the event, or `nil` if event data is unavailable.
    func createPurchaseInitiatedEvent(package: Package) -> PaywallEvent? {
        guard let sessionID = self.activePaywallSessionID else {
            return nil
        }
        return self.paywallEventTracker.createPurchaseInitiatedEvent(package: package, sessionID: sessionID)
    }

    func setFlowEventNotifier(_ notifier: FlowEventNotifier) {
        self.flowEventNotifier = notifier
    }

    /// Tracks a workflow step lifecycle event. Dispatched on the same background path as paywall events.
    @MainActor
    func track(_ event: WorkflowEvent) {
        self.paywallEventTracker.track(event, flowEventNotifier: self.flowEventNotifier)
        // Report to the checkpoint before dismissal or a presentation error can end the invocation.
        self.checkpointFlowEventHandler?(FlowEvent(event))
    }

    /// Tracks a purchase error event.
    /// - Parameters:
    ///   - package: The package that was being purchased
    ///   - error: The error that occurred
    /// - Returns: whether the event was tracked
    @discardableResult
    func trackPurchaseError(package: Package, error: Error) -> Bool {
        guard let sessionID = self.activePaywallSessionID else {
            return false
        }
        return self.paywallEventTracker.trackPurchaseError(package: package, error: error, sessionID: sessionID)
    }

    /// Tracks an exit offer event.
    /// - Parameters:
    ///   - exitOfferType: The type of exit offer
    ///   - exitOfferingIdentifier: The offering identifier of the exit offer
    /// - Returns: whether the event was tracked
    @discardableResult
    func trackExitOffer(exitOfferType: ExitOfferType, exitOfferingIdentifier: String) -> Bool {
        guard let sessionID = self.activePaywallSessionID else {
            return false
        }
        return self.paywallEventTracker.trackExitOffer(
            exitOfferType: exitOfferType,
            exitOfferingIdentifier: exitOfferingIdentifier,
            sessionID: sessionID
        )
    }

    @MainActor
    private func startAction(_ type: PurchaseHandler.ActionType) {
        self.keyWindowFocusResigner.resignFirstResponder()

        withAnimation(Constants.fastAnimation) {
            self.actionTypeInProgress = type
        }
    }

    struct RestoreResult: Equatable {
        let customerInfo: CustomerInfo
        let success: Bool

        static func == (lhs: RestoreResult, rhs: RestoreResult) -> Bool {
            return lhs.success == rhs.success && lhs.customerInfo === rhs.customerInfo
        }
    }

}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchaseHandler {

    /// Creates a copy of this `PurchaseHandler` wrapping the purchase and restore blocks.
    func map(
        purchase: @escaping (@escaping MockPurchases.PurchaseBlock) -> MockPurchases.PurchaseBlock,
        restore: @escaping (@escaping MockPurchases.RestoreBlock) -> MockPurchases.RestoreBlock
    ) -> Self {
        let purchases = self.purchases.map(purchase: purchase, restore: restore)
        return .init(
            isConfigured: self.isConfigured,
            purchases: purchases,
            eventTracker: self.paywallEventTracker.withPurchases(purchases),
            onNativeCheckoutCancelled: self.onNativeCheckoutCancelled
        )
    }

    func map(
        trackEvent: @escaping (@escaping MockPurchases.TrackEventBlock) -> MockPurchases.TrackEventBlock
    ) -> Self {
        let purchases = self.purchases.map(trackEvent: trackEvent)
        return .init(
            isConfigured: self.isConfigured,
            purchases: purchases,
            eventTracker: self.paywallEventTracker.withPurchases(purchases),
            onNativeCheckoutCancelled: self.onNativeCheckoutCancelled
        )
    }

}

#endif

#if os(iOS) && !targetEnvironment(macCatalyst)
@available(iOS 15.0, *)
extension PurchaseHandler {

    @MainActor
    func makeFlowDismissalHandler(
        presentationContext: PresentationContext?,
        source: StandardCheckpointTrigger.FlowDismissalSource
    ) -> (@MainActor (Bool) -> Void)? {
        guard let purchases = self.purchases as? Purchases else { return nil }
        let date = Date()
        let appUserID = self.appUserID
        return { [weak purchases] allowsPresentation in
            let trigger = StandardCheckpointTrigger.dismissed(
                date: date,
                appUserID: appUserID,
                presentationContext: presentationContext,
                source: source,
                allowsPresentation: allowsPresentation
            )
            _ = Task<Void, Never> { @MainActor in
                await purchases?.reachStandardCheckpoint(trigger)
            }
        }
    }

}
#endif

// MARK: - Private

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension PurchaseHandler {

    static func notConfigured(
        performPurchase: PerformPurchase?,
        performRestore: PerformRestore?,
        performPurchaseWithContext: PerformPurchaseWithContext?,
        customerInfo: CustomerInfo? = nil,
        purchasesAreCompletedBy: PurchasesAreCompletedBy = .revenueCat
    ) -> Self {
        let purchases = NotConfiguredPurchases(
            customerInfo: customerInfo,
            purchasesAreCompletedBy: purchasesAreCompletedBy
        )

        return .init(
            isConfigured: false,
            purchases: purchases,
            performPurchase: performPurchase,
            performRestore: performRestore,
            performPurchaseWithContext: performPurchaseWithContext,
            eventTracker: .init(purchases: purchases),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }

    @MainActor
    var presentationContext: PresentationContext? {
        #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
        return self.presentationWindowStore.presentationContext
        #else
        return nil
        #endif
    }

    func haveBothBeenCanceled(lhs: PaywallPurchaseResult?, rhs: PaywallPurchaseResult?) -> Bool {
        return lhs == .cancelled && rhs == .cancelled
    }

    func track(_ event: PaywallEvent) {
        self.paywallEventTracker.track(event, flowEventNotifier: self.flowEventNotifier)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class NotConfiguredPurchases: PaywallPurchasesType {

    let appUserID = ""

    let purchasesAreCompletedBy: PurchasesAreCompletedBy

    let customerInfo: CustomerInfo?

    var preferredLocales: [String] { Locale.preferredLanguages }

    var preferredLocaleOverride: String? { nil }

    let isUIPreviewMode: Bool
    private let customerInfoProvider: (@Sendable () async throws -> CustomerInfo)?

    var remoteConfigEnabled: Bool { false }

    var subscriptionHistoryTracker: RevenueCat.SubscriptionHistoryTracker {
        SubscriptionHistoryTracker()
    }

    init(
        customerInfo: CustomerInfo? = nil,
        purchasesAreCompletedBy: PurchasesAreCompletedBy,
        customerInfoProvider: (@Sendable () async throws -> CustomerInfo)? = nil,
        isUIPreviewMode: Bool = false,
        storeFrontCountryCode: @autoclosure @escaping @Sendable () -> String? = nil
    ) {
        self.customerInfo = customerInfo
        self.purchasesAreCompletedBy = purchasesAreCompletedBy
        self.customerInfoProvider = customerInfoProvider
        self.isUIPreviewMode = isUIPreviewMode
        self.configuredStoreEnvironment = ConfiguredStoreEnvironment(
            apiKey: "test_",
            storeFrontCountryCode: storeFrontCountryCode()
        )
    }

    func offerings() async throws -> Offerings { throw ErrorCode.configurationError }

    var cachedOfferings: Offerings? { nil }

    let configuredStoreEnvironment: ConfiguredStoreEnvironment

#if !os(tvOS)
    func workflowIDForPresentation(offeringID: String) async throws -> String {
        throw ErrorCode.configurationError
    }

    func workflow(forWorkflowIdentifier workflowID: String) async throws -> WorkflowDataResult {
        throw ErrorCode.configurationError
    }

    func cachedWorkflow(forOfferingIdentifier offeringID: String) -> WorkflowDataResult? {
        return nil
    }
#endif

    func customerInfo() async throws -> RevenueCat.CustomerInfo {
        if let customerInfoProvider { return try await customerInfoProvider() }
        guard let info = customerInfo else { throw ErrorCode.configurationError }
        return info
    }

    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?
    ) async throws -> PurchaseResultData {
        throw ErrorCode.configurationError
    }

    func startHostedCheckout(package: Package,
                             paywallEvent: PaywallEvent?,
                             previousSession: HostedCheckoutSession?) async -> HostedCheckoutStartResult {
        return .failed
    }

    func pollHostedCheckout(sessionID: HostedCheckoutSessionID) async -> (result: HostedCheckoutPollResult,
                                                                          customerInfo: CustomerInfo?) {
        return (.undetermined, nil)
    }

    var useExternalPurchaseCustomLinks: Bool { false }

    func prepareExternalPurchaseLink() async -> ExternalPurchaseLinkResult {
        return .proceed(externalPurchaseTokenID: nil)
    }

    func restorePurchases() async throws -> CustomerInfo {
        throw ErrorCode.configurationError
    }

    func track(paywallEvent: PaywallEvent) async {}

    func track(workflowEvent: WorkflowEvent) async {}

    func cachePurchaseData(presentedOfferingContext: PresentedOfferingContext,
                           paywallEvent: PaywallEvent?,
                           productIdentifier: String) {}

    func clearCachedPurchaseData(productIdentifier: String) {}

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func invalidateCustomerInfoCache() {}
#endif

#if !os(tvOS)

    func failedToLoadFontWithConfig(_ fontConfig: UIConfig.FontsConfig) {}

#endif

}

// MARK: - Preference Keys

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PurchaseInProgressPreferenceKey: PreferenceKey {

    static var defaultValue: Package?

    static func reduce(value: inout Package?, nextValue: () -> Package?) {
        value = nextValue()
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RestoreInProgressPreferenceKey: PreferenceKey {

    static var defaultValue: Bool = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue()
    }

}

/// What a purchase started from the paywall ended in, as reported to the app.
///
/// A cancellation carries no `CustomerInfo`, so reporting one never has to fetch it.
enum PaywallPurchaseResult: Equatable {

    case purchased(transaction: StoreTransaction?, customerInfo: CustomerInfo)
    case cancelled

    init(_ data: PurchaseResultData) {
        self = data.userCancelled
            ? .cancelled
            : .purchased(transaction: data.transaction, customerInfo: data.customerInfo)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PurchasedResultPreferenceKey: PreferenceKey {

    struct PurchaseResult: Equatable {
        private var diffKey: String?
        var result: PaywallPurchaseResult

        init(data: PaywallPurchaseResult, diffKey: UUID? = nil) {
            switch data {
            case let .purchased(transaction, _):
                self.diffKey = diffKey?.uuidString ?? transaction?.id
            case .cancelled:
                self.diffKey = diffKey?.uuidString
            }
            self.result = data
        }

        init?(data: PaywallPurchaseResult?, diffKey: UUID? = nil) {
            guard let data else { return nil }
            self.init(data: data, diffKey: diffKey)
        }
    }

    static var defaultValue: PurchaseResult?

    static func reduce(value: inout PurchaseResult?, nextValue: () -> PurchaseResult?) {
        value = nextValue()
    }

}

struct WorkflowExitOfferContext: Equatable {

    let exitOfferOffering: Offering

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.exitOfferOffering.identifier == rhs.exitOfferOffering.identifier
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowExitOfferPreferenceKey: PreferenceKey {

    static var defaultValue: WorkflowExitOfferContext?

    static func reduce(value: inout WorkflowExitOfferContext?, nextValue: () -> WorkflowExitOfferContext?) {
        value = nextValue()
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RestoredCustomerInfoPreferenceKey: PreferenceKey {

    static var defaultValue: PurchaseHandler.RestoreResult?

    static func reduce(value: inout PurchaseHandler.RestoreResult?, nextValue: () -> PurchaseHandler.RestoreResult?) {
        value = nextValue()
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PurchaseErrorPreferenceKey: PreferenceKey {

    static var defaultValue: NSError?

    static func reduce(value: inout NSError?, nextValue: () -> NSError?) {
        value = nextValue()
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RestoreErrorPreferenceKey: PreferenceKey {

    static var defaultValue: NSError?

    static func reduce(value: inout NSError?, nextValue: () -> NSError?) {
        value = nextValue()
    }

}

// MARK: Environment keys

/// `EnvironmentKey` for storing closure triggered when paywall should be dismissed.
struct RequestedDismissalKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var onRequestedDismissal: (() -> Void)? {
        get { self[RequestedDismissalKey.self] }
        set { self[RequestedDismissalKey.self] = newValue }
    }
}

/// Lightweight wrapper so views can report paywall events without depending on the full `PurchaseHandler`.
struct EventNotifier<Event: Sendable>: Sendable {

    let handler: (@MainActor @Sendable (Event) -> Void)?

    init(_ handler: (@MainActor @Sendable (Event) -> Void)? = nil) {
        self.handler = handler
    }

    func callAsFunction(_ event: Event) {
        guard let handler = self.handler else { return }
        DispatchQueue.main.async {
            handler(event)
        }
    }

}

typealias PaywallInteractionNotifier = EventNotifier<PaywallInteractionEvent>
typealias FlowEventNotifier = EventNotifier<FlowEvent>

/// `EnvironmentKey` for storing the notifier for paywall interactions.
struct PaywallInteractionNotifierKey: EnvironmentKey {
    static let defaultValue: PaywallInteractionNotifier = .init()
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var paywallInteractionNotifier: PaywallInteractionNotifier {
        get { self[PaywallInteractionNotifierKey.self] }
        set { self[PaywallInteractionNotifierKey.self] = newValue }
    }
}

struct FlowEventNotifierKey: EnvironmentKey {
    static let defaultValue: FlowEventNotifier = .init()
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var flowEventNotifier: FlowEventNotifier {
        get { self[FlowEventNotifierKey.self] }
        set { self[FlowEventNotifierKey.self] = newValue }
    }
}

/// `EnvironmentKey` for storing the purchase initiated interceptor action.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PurchaseInitiatedActionKey: EnvironmentKey {
    static let defaultValue: PurchaseInitiatedAction? = nil
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var purchaseInitiatedAction: PurchaseInitiatedAction? {
        get { self[PurchaseInitiatedActionKey.self] }
        set { self[PurchaseInitiatedActionKey.self] = newValue }
    }
}

/// `EnvironmentKey` for storing the restore initiated interceptor action.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RestoreInitiatedActionKey: EnvironmentKey {
    static let defaultValue: RestoreInitiatedAction? = nil
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var restoreInitiatedAction: RestoreInitiatedAction? {
        get { self[RestoreInitiatedActionKey.self] }
        set { self[RestoreInitiatedActionKey.self] = newValue }
    }
}

/// `EnvironmentKey` for storing the offer code redemption initiated interceptor action.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct OfferCodeRedemptionInitiatedActionKey: EnvironmentKey {
    static let defaultValue: OfferCodeRedemptionInitiatedAction? = nil
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var offerCodeRedemptionInitiatedAction: OfferCodeRedemptionInitiatedAction? {
        get { self[OfferCodeRedemptionInitiatedActionKey.self] }
        set { self[OfferCodeRedemptionInitiatedActionKey.self] = newValue }
    }
}

/// Lightweight wrapper so views can report opened URLs without depending on the full `PurchaseHandler`.
struct URLOpenedNotifier: Sendable {

    private let action: @MainActor @Sendable (URL) -> Void

    init(action: @escaping @MainActor @Sendable (URL) -> Void = { _ in }) {
        self.action = action
    }

    func callAsFunction(_ url: URL) {
        let action = self.action
        Task { @MainActor in
            action(url)
        }
    }

}

/// `EnvironmentKey` for storing the notifier for URLs opened from the paywall.
struct URLOpenedNotifierKey: EnvironmentKey {
    static let defaultValue: URLOpenedNotifier = .init()
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension EnvironmentValues {
    var urlOpenedNotifier: URLOpenedNotifier {
        get { self[URLOpenedNotifierKey.self] }
        set { self[URLOpenedNotifierKey.self] = newValue }
    }
}

// MARK: -

private extension CustomerInfo {

    var hasActiveSubscriptionsOrNonSubscriptions: Bool {
        return !self.activeSubscriptions.isEmpty || !self.nonSubscriptions.isEmpty
    }

}
