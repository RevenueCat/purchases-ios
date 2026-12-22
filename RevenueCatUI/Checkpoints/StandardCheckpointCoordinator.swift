//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

#if os(iOS) && !targetEnvironment(macCatalyst)
@_spi(Internal) import RevenueCat
import UIKit

@available(iOS 15.0, *)
@MainActor
final class StandardCheckpointCoordinator: NSObject {

    struct Foreground {

        let date: Date
        let startsSession: Bool

    }

    struct CheckoutCancellation {

        let date: Date
        let appUserID: String
        let presentationContext: PresentationContext?
        let isOriginatingPaywallVisible: Bool

    }

    enum FlowDismissalSource {

        case flow(fromPaywall: Bool)
        case standalonePaywall

    }

    struct FlowDismissal {

        let date: Date
        let appUserID: String
        let presentationContext: PresentationContext?
        let source: FlowDismissalSource
        let allowsPresentation: Bool

        var checkpointIdentifiers: [StandardCheckpointIdentifier] {
            switch self.source {
            case .flow(fromPaywall: true): return [.flowClosed, .paywallClosed]
            case .flow(fromPaywall: false): return [.flowClosed]
            case .standalonePaywall: return [.paywallClosed]
            }
        }

    }

    typealias FlowDismissalHandler = @MainActor (FlowDismissal, @escaping @MainActor () -> Bool) async -> Void

    typealias CheckoutCancellationHandler =
        @MainActor (CheckoutCancellation, @escaping @MainActor () -> Bool) async -> Void

    private static let sessionTimeout: TimeInterval = 30 * 60

    private let isApplicationActive: @MainActor () -> Bool
    private let presentationContext: @MainActor () -> PresentationContext?
    private let sleep: @MainActor (UInt64) async throws -> Void
    private let now: @MainActor () -> Date
    private let loadBackgroundDate: @MainActor () -> Date?
    private let saveBackgroundDate: @MainActor (Date) -> Void
    private let onCheckoutCancelled: CheckoutCancellationHandler
    private let onFlowDismissed: FlowDismissalHandler
    private let onForeground: @MainActor (Foreground, PresentationContext) async -> Void
    private var foreground: Foreground?
    private var didFireInForeground = false
    private var pendingCheck: Task<Void, Never>?

    init(
        loadBackgroundDate: @escaping @MainActor () -> Date?,
        saveBackgroundDate: @escaping @MainActor (Date) -> Void,
        notificationCenter: NotificationCenter = .default,
        isInBackground: Bool? = nil,
        isApplicationActive: @escaping @MainActor () -> Bool = {
            UIApplication.extensionSafeApplication?.applicationState == .active
        },
        now: @escaping @MainActor () -> Date = { Date() },
        presentationContext: @escaping @MainActor () -> PresentationContext? = { activePresentationContext() },
        sleep: @escaping @MainActor (UInt64) async throws -> Void = { nanoseconds in
            try await Task.sleep(nanoseconds: nanoseconds)
        },
        onCheckoutCancelled: @escaping CheckoutCancellationHandler = { _, _ in },
        onFlowDismissed: @escaping FlowDismissalHandler = { _, _ in },
        onForeground: @escaping @MainActor (Foreground, PresentationContext) async -> Void
    ) {
        let isInBackground = isInBackground ?? (UIApplication.extensionSafeApplication?.applicationState == .background)
        self.isApplicationActive = isApplicationActive
        self.presentationContext = presentationContext
        self.sleep = sleep
        self.now = now
        self.loadBackgroundDate = loadBackgroundDate
        self.saveBackgroundDate = saveBackgroundDate
        self.onCheckoutCancelled = onCheckoutCancelled
        self.onFlowDismissed = onFlowDismissed
        self.onForeground = onForeground
        super.init()

        for notification in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            notificationCenter.addObserver(self, selector: #selector(self.beginForeground),
                                           name: notification, object: nil)
        }
        for notification in [UIScene.didActivateNotification, UIWindow.didBecomeKeyNotification,
                             UIWindow.didBecomeVisibleNotification] {
            notificationCenter.addObserver(self, selector: #selector(self.checkForeground),
                                           name: notification, object: nil)
        }
        notificationCenter.addObserver(self, selector: #selector(self.didEnterBackground),
                                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        if !isInBackground {
            self.beginForeground()
        }
    }

    func checkoutCancelled(
        _ cancellation: CheckoutCancellation,
        isPurchasesCurrent: @escaping @MainActor () -> Bool
    ) async {
        await self.onCheckoutCancelled(cancellation, isPurchasesCurrent)
    }

    func flowDismissed(_ dismissal: FlowDismissal, isPurchasesCurrent: @escaping @MainActor () -> Bool) async {
        await self.onFlowDismissed(dismissal, isPurchasesCurrent)
    }

    static func canPresent(in context: PresentationContext) -> Bool {
        guard let scene = context.windowScene,
              scene.activationState == .foregroundActive,
              UIApplication.extensionSafeApplication?.connectedScenes.contains(scene) == true,
              let window = scene.keyWindow,
              !window.isHidden else { return false }
        return context.presentationViewController != nil
    }

    @objc private func didEnterBackground() {
        self.pendingCheck?.cancel()
        self.pendingCheck = nil
        self.didFireInForeground = false
        self.foreground = nil

        self.saveBackgroundDate(self.now())
    }

    @objc private func beginForeground() {
        if self.foreground == nil {
            let date = self.now()
            let startsSession = self.loadBackgroundDate().map {
                date.timeIntervalSince($0) >= Self.sessionTimeout
            } ?? true
            self.foreground = Foreground(date: date, startsSession: startsSession)
        }
        self.checkForeground()
    }

    @objc private func checkForeground() {
        guard let foreground = self.foreground,
              !self.didFireInForeground else { return }
        self.pendingCheck?.cancel()

        // Let UIKit finish activating the scene and installing its window first.
        self.pendingCheck = Task<Void, Never> { @MainActor [weak self, sleep = self.sleep] in
            defer {
                if !Task.isCancelled {
                    self?.pendingCheck = nil
                }
            }

            var retryDelay: UInt64 = 250_000_000
            while !Task.isCancelled, self?.isApplicationActive() == true {
                if let self,
                   let context = self.presentationContext() {
                    self.didFireInForeground = true
                    await self.onForeground(foreground, context)
                    return
                }

                // Installing a root view controller may leave the window's key and visibility state unchanged.
                try? await sleep(retryDelay)
                retryDelay = min(retryDelay * 2, 2_000_000_000)
            }
        }
    }

}

@available(iOS 15.0, *)
@MainActor
private func activePresentationContext() -> PresentationContext? {
    guard let application = UIApplication.extensionSafeApplication else { return nil }

    for case let scene as UIWindowScene in application.connectedScenes {
        let context = PresentationContext(scene: scene)
        if StandardCheckpointCoordinator.canPresent(in: context) {
            return context
        }
    }
    return nil
}

#endif
