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

    private let isApplicationActive: @MainActor () -> Bool
    private let presentationContext: @MainActor () -> PresentationContext?
    private let sleep: @MainActor (UInt64) async throws -> Void
    private let onForeground: @MainActor (PresentationContext) async -> Void
    private var didFireInForeground = false
    private var pendingCheck: Task<Void, Never>?

    init(notificationCenter: NotificationCenter = .default,
         isApplicationActive: @escaping @MainActor () -> Bool = {
             UIApplication.extensionSafeApplication?.applicationState == .active
         },
         presentationContext: @escaping @MainActor () -> PresentationContext? = { activePresentationContext() },
         sleep: @escaping @MainActor (UInt64) async throws -> Void = { nanoseconds in
             try await Task.sleep(nanoseconds: nanoseconds)
         },
         onForeground: @escaping @MainActor (PresentationContext) async -> Void) {
        self.isApplicationActive = isApplicationActive
        self.presentationContext = presentationContext
        self.sleep = sleep
        self.onForeground = onForeground
        super.init()

        for notification in [UIApplication.didBecomeActiveNotification, UIScene.didActivateNotification,
                             UIWindow.didBecomeKeyNotification, UIWindow.didBecomeVisibleNotification] {
            notificationCenter.addObserver(self, selector: #selector(self.checkForeground),
                                           name: notification, object: nil)
        }
        notificationCenter.addObserver(self, selector: #selector(self.didEnterBackground),
                                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        self.checkForeground()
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
    }

    @objc private func checkForeground() {
        guard !self.didFireInForeground else { return }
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
                    await self.onForeground(context)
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
