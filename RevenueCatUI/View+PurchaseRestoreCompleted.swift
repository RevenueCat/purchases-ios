//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  View+PurchaseRestoreCompleted.swift
//  
//  Created by Nacho Soto on 7/31/23.

import Foundation
import RevenueCat
import StoreKit
import SwiftUI

// swiftlint:disable file_length

/// A closure used for notifying of purchase or restore completion.
public typealias PurchaseOrRestoreCompletedHandler = @MainActor @Sendable (CustomerInfo) -> Void

/// A closure used for notifying of purchase completion.
public typealias PurchaseCompletedHandler = @MainActor @Sendable (_ transaction: StoreTransaction?,
                                                                  _ customerInfo: CustomerInfo) -> Void

/// A closure used for notifying of purchase initiation.
@available(iOS, deprecated: 1, renamed: "PurchaseOfPackageStartedHandler")
@available(tvOS, deprecated: 1, renamed: "PurchaseOfPackageStartedHandler")
@available(watchOS, deprecated: 1, renamed: "PurchaseOfPackageStartedHandler")
@available(macOS, deprecated: 1, renamed: "PurchaseOfPackageStartedHandler")
@available(macCatalyst, deprecated: 1, renamed: "PurchaseOfPackageStartedHandler")
public typealias PurchaseStartedHandler = @MainActor @Sendable () -> Void

/// A closure used for notifying of purchase of a package initiation.
public typealias PurchaseOfPackageStartedHandler = @MainActor @Sendable (_ package: Package) -> Void

/// A closure used for notifying of purchase cancellation.
public typealias PurchaseCancelledHandler = @MainActor @Sendable () -> Void

/// A closure invoked when the user taps a web checkout CTA and leaves the app to complete payment
/// externally.
public typealias WebCheckoutOpenedHandler = @MainActor @Sendable () -> Void

/// A closure invoked when the paywall successfully opened a URL.
public typealias URLOpenedHandler = @MainActor @Sendable (_ url: URL) -> Void

/// A closure used to perform custom purchase logic implemented by your app.
/// To receive the paywall's selected promotional offer, use ``PerformPurchaseWithContext``.
/// - Parameters:
///   - package: The package to be purchased.
/// - Returns: A tuple indicating whether the user cancelled the operation and
/// any error encountered during the purchase process.
///   - userCancelled: `true` if the user cancelled the purchase; otherwise, `false`.
///   - error: An optional error that occurred during the purchase process, or `nil` if no error occurred.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public typealias PerformPurchase = @MainActor @Sendable (
    _ packageToPurchase: Package
) async -> (userCancelled: Bool, error: Error?)

/// The package and selected promotional offer for a custom paywall purchase.
/// Pass ``promotionalOffer`` to your purchase implementation to apply the discount displayed by the paywall.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@objc(RCPaywallPurchaseContext)
public final class PaywallPurchaseContext: NSObject, Sendable {

    /// The package selected for purchase.
    @objc public let package: Package

    /// The signed promotional offer selected by the paywall, or `nil` when no offer applies.
    @objc public let promotionalOffer: PromotionalOffer?

    init(package: Package, promotionalOffer: PromotionalOffer?) {
        self.package = package
        self.promotionalOffer = promotionalOffer
        super.init()
    }

}

/// A closure that performs a custom purchase using the package and offer selected by the paywall.
/// Used when ``Purchases/purchasesAreCompletedBy`` is ``PurchasesAreCompletedBy/myApp``.
/// - Parameter context: The package and optional signed promotional offer to purchase.
/// - Returns: Whether the user cancelled and any error encountered, matching ``PerformPurchase``.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public typealias PerformPurchaseWithContext = @MainActor @Sendable (
    _ context: PaywallPurchaseContext
) async -> (userCancelled: Bool, error: Error?)

/// A closure used to perform custom restore logic implemented by your app.
/// - Returns: A tuple indicating whether the restore operation was successful and
/// any error encountered during the process.
///   - success: `true` if the restore operation succeeded; otherwise, `false`.
///   - error: An optional error that occurred during the restore process, or `nil` if no error occurred.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public typealias PerformRestore = @MainActor @Sendable (
) async -> (success: Bool, error: Error?)

/// A closure used for notifying of failures during purchases or restores.
public typealias PurchaseFailureHandler = @MainActor @Sendable (NSError) -> Void

/// A closure used for notifying of restore initiation.
public typealias RestoreStartedHandler = @MainActor @Sendable () -> Void

/// A wrapper for the purchase initiated callback action.
/// This allows intercepting and gating purchase flows before they proceed.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct PurchaseInitiatedAction: Sendable {

    private let action: @Sendable (RevenueCat.Package, ResumeAction) -> Void

    /// Creates a new purchase initiated action.
    /// - Parameter action: The closure to invoke when a purchase is initiated.
    ///   The closure receives the package and a resume callback that must be called to proceed.
    public init(_ action: @escaping @Sendable (RevenueCat.Package, ResumeAction) -> Void) {
        self.action = action
    }

    /// Invokes the action with the given product identifier and resume callback.
    func callAsFunction(_ package: RevenueCat.Package, resume: ResumeAction) {
        action(package, resume)
    }
}

/// A wrapper for the restore initiated callback action.
/// This allows intercepting and gating restore flows before they proceed.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct RestoreInitiatedAction: Sendable {
    private let action: @Sendable (ResumeAction) -> Void

    /// Creates a new restore initiated action.
    /// - Parameter action: The closure to invoke when restore is initiated.
    ///   The closure receives a resume callback that must be called to proceed.
    public init(_ action: @escaping @Sendable (ResumeAction) -> Void) {
        self.action = action
    }

    /// Invokes the action with the resume callback.
    func callAsFunction(resume: ResumeAction) {
        action(resume)
    }
}

/// A wrapper for the offer code redemption initiated callback action.
/// This allows intercepting and gating offer code redemption before it proceeds.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct OfferCodeRedemptionInitiatedAction: Sendable {
    private let action: @Sendable (ResumeAction) -> Void

    /// Creates a new offer code redemption initiated action.
    /// - Parameter action: The closure to invoke when offer code redemption is initiated.
    ///   The closure receives a resume callback that must be called to proceed.
    public init(_ action: @escaping @Sendable (ResumeAction) -> Void) {
        self.action = action
    }

    /// Invokes the action with the resume callback.
    @MainActor
    func callAsFunction(resume: ResumeAction) {
        action(resume)
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

    /// Invokes the given closure when a purchase begins.
    /// Example:
    /// ```swift
    ///  @State
    ///  var body: some View {
    ///     PaywallView()
    ///         .onPurchaseStarted {
    ///             print("Purchase started")
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    @available(iOS, deprecated: 1, renamed: "onPurchaseStarted(handler:)")
    @available(tvOS, deprecated: 1, renamed: "onPurchaseStarted(handler:)")
    @available(watchOS, deprecated: 1, renamed: "onPurchaseStarted(handler:)")
    @available(macOS, deprecated: 1, renamed: "onPurchaseStarted(handler:)")
    @available(macCatalyst, deprecated: 1, renamed: "onPurchaseStarted(handler:)")
    public func onPurchaseStarted(
        _ handler: @escaping PurchaseStartedHandler
    ) -> some View {
        return self.modifier(OnPurchaseStartedModifier(handler: { _ in
            handler()
        }))
    }

    /// Invokes the given closure when a purchase of a package begins.
    /// Example:
    /// ```swift
    ///  @State
    ///  var body: some View {
    ///     PaywallView()
    ///         .onPurchaseStarted { package in
    ///             print("Purchase started for package: \(package)")
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onPurchaseStarted(
        _ handler: @escaping PurchaseOfPackageStartedHandler
    ) -> some View {
        return self.modifier(OnPurchaseStartedModifier(handler: handler))
    }

    /// Invokes the given closure when a purchase is completed.
    /// The closure includes the `CustomerInfo` with unlocked entitlements.
    /// Example:
    /// ```swift
    ///  @State
    ///  private var displayPaywall: Bool = true
    ///
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onPurchaseCompleted { customerInfo in
    ///                     print("Purchase completed: \(customerInfo.entitlements)")
    ///                     self.displayPaywall = false
    ///                 }
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onPurchaseCompleted(
        _ handler: @escaping PurchaseOrRestoreCompletedHandler
    ) -> some View {
        return self.modifier(OnPurchaseCompletedModifier(handler: handler))
    }

    /// Invokes the given closure when a purchase is completed.
    /// The closure includes the `CustomerInfo` with unlocked entitlements.
    /// Example:
    /// ```swift
    ///  @State
    ///  private var displayPaywall: Bool = true
    ///
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onPurchaseCompleted { transaction, customerInfo in
    ///                     print("Purchase completed: \(customerInfo.entitlements)")
    ///                     self.displayPaywall = false
    ///                 }
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onPurchaseCompleted(
        _ handler: @escaping PurchaseCompletedHandler
    ) -> some View {
        return self.modifier(OnPurchaseCompletedModifier(handler: handler))
    }

    /// Invokes the given closure when a purchase is cancelled.
    ///
    /// Example:
    /// ```swift
    ///  PaywallView()
    ///     .onPurchaseCancelled {
    ///         print("Purchase was cancelled")
    ///     }
    /// ```
    public func onPurchaseCancelled(
        _ handler: @escaping PurchaseCancelledHandler
    ) -> some View {
        return self.modifier(OnPurchaseCancelledModifier(handler: handler))
    }

    /// Invokes the given closure when the user taps a web checkout CTA and leaves the app to complete
    /// payment externally. Distinct from ``onPurchaseCancelled(_:)``: the user has not cancelled.
    ///
    /// Example:
    /// ```swift
    ///  PaywallView()
    ///     .onWebCheckoutOpened {
    ///         print("User left to complete web checkout")
    ///     }
    /// ```
    public func onWebCheckoutOpened(
        _ handler: @escaping WebCheckoutOpenedHandler
    ) -> some View {
        return self.modifier(OnWebCheckoutOpenedModifier(handler: handler))
    }

    /// Invokes the given closure after the paywall successfully opened a URL, either from a button with a URL
    /// destination or from a link inside a text component. Called for all opening methods: in-app browser,
    /// external browser and deep link.
    ///
    /// Not called for web checkout URLs. Use ``onWebCheckoutOpened(_:)`` for those.
    ///
    /// Example:
    /// ```swift
    ///  PaywallView()
    ///     .onURLOpened { url in
    ///         print("Opened URL: \(url)")
    ///     }
    /// ```
    public func onURLOpened(
        _ handler: @escaping URLOpenedHandler
    ) -> some View {
        return self.modifier(OnURLOpenedModifier(handler: handler))
    }

    /// Invokes the given closure when a restore begins.
    /// Example:
    /// ```swift
    ///  @State
    ///  var body: some View {
    ///     PaywallView()
    ///         .onRestoreStarted {
    ///             print("Restore started")
    ///         }
    ///  }
    /// ```
    ///
    /// - Note: This callback is invoked after restore has started.
    ///   If you need to intercept restore before it begins (for example, to require authentication
    ///   or conditionally cancel the flow), use ``onRestoreInitiated(_:)`` instead.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onRestoreStarted(
        _ handler: @escaping RestoreStartedHandler
    ) -> some View {
        return self.modifier(OnRestoreStartedModifier(handler: handler))
    }

    /// Invokes the given closure when restore purchases is completed.
    /// The closure includes the `CustomerInfo` after the process is completed.
    /// Example:
    /// ```swift
    ///  @State
    ///  private var displayPaywall: Bool = true
    ///
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onRestoreCompleted { customerInfo in
    ///                     if !customerInfo.entitlements.active.isEmpty {
    ///                         self.displayPaywall = false
    ///                     }
    ///                 }
    ///         }
    ///  }
    /// ```
    ///
    /// - Warning: Receiving a ``CustomerInfo``does not imply that the user has any entitlements,
    /// simply that the process was successful. You must verify the ``CustomerInfo/entitlements``
    /// to confirm that they are active.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onRestoreCompleted(
        _ handler: @escaping PurchaseOrRestoreCompletedHandler
    ) -> some View {
        return self.modifier(OnRestoreCompletedModifier(handler: handler))
    }

    /// Invokes the given closure when an error is produced during a purchase.
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onPurchaseFailure { error in
    ///                     print("Error purchasing: \(error)")
    ///                 }
    ///         }
    ///  }
    /// ```
    public func onPurchaseFailure(
        _ handler: @escaping PurchaseFailureHandler
    ) -> some View {
        return self.modifier(PurchaseFailureModifier(handler: handler))
    }

    /// Invokes the given closure when an error is produced during restore purchases.
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onRestoreFailure { error in
    ///                     print("Error restoring purchases: \(error)")
    ///                 }
    ///         }
    ///  }
    /// ```
    public func onRestoreFailure(
        _ handler: @escaping PurchaseFailureHandler
    ) -> some View {
        return self.modifier(RestoreFailureModifier(handler: handler))
    }

    /// Invokes the given closure when a purchase is about to be initiated,
    /// allowing you to intercept and gate the purchase (e.g., for authentication).
    /// The purchase will not proceed until the `resume` callback is invoked.
    ///
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     PaywallView()
    ///         .onPurchaseInitiated { package, resume in
    ///             print("Intercepting purchase for package: \(package)")
    ///             // Perform authentication or other pre-purchase logic
    ///             authenticateUser { success in
    ///                 if success {
    ///                     resume()
    ///                     print("Auth complete. Purchase Sheet presented)")
    ///                 } else {
    ///                     resume(shouldProceed: false)
    ///                     print("Auth failed, purchase flow canceled)")
    ///                 }
    ///             }
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onPurchaseInitiated(
        _ action: @escaping @Sendable (RevenueCat.Package, ResumeAction) -> Void
    ) -> some View {
        self.environment(\.purchaseInitiatedAction, PurchaseInitiatedAction(action))
    }

    /// Invokes the given closure when restore is about to be initiated,
    /// allowing you to intercept and gate the restore (e.g., for authentication).
    /// The restore will not proceed until the `resume` callback is invoked.
    ///
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     PaywallView()
    ///         .onRestoreInitiated { resume in
    ///             print("Intercepting restore")
    ///             // Perform authentication or other pre-restore logic
    ///             authenticateUser { success in
    ///                 if success {
    ///                     resume()
    ///                     print("Auth complete. Restore started")
    ///                 } else {
    ///                     resume(shouldProceed: false)
    ///                     print("Auth failed, restore flow canceled")
    ///                 }
    ///             }
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onRestoreInitiated(
        _ action: @escaping @Sendable (ResumeAction) -> Void
    ) -> some View {
        self.environment(\.restoreInitiatedAction, RestoreInitiatedAction(action))
    }

    /// Invokes the given closure when offer code redemption is about to be initiated,
    /// allowing you to intercept and gate the redemption (e.g., for authentication).
    /// The offer code redemption will not proceed until the `resume` callback is invoked.
    ///
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     PaywallView()
    ///         .onOfferCodeRedemptionInitiated { resume in
    ///             print("Intercepting offer code redemption")
    ///             // Perform pre-redemption logic
    ///             authenticateUser { success in
    ///                 if success {
    ///                     resume()
    ///                     print("Auth complete. Offer Code Sheet presented)")
    ///                 } else {
    ///                     resume(shouldProceed: false)
    ///                     print("Auth failed, offer code flow canceled)")
    ///                 }
    ///             }
    ///         }
    ///  }
    /// ```
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func onOfferCodeRedemptionInitiated(
        _ action: @escaping @Sendable (ResumeAction) -> Void
    ) -> some View {
        self.environment(\.offerCodeRedemptionInitiatedAction, OfferCodeRedemptionInitiatedAction(action))
    }

    /// Invokes the given closure when the paywall is meant to be dismissed. This closure will be called:
    /// - When a purchase is completed.
    /// - Whenever the close button is pressed.
    /// Example:
    /// ```swift
    ///  var body: some View {
    ///     ContentView()
    ///         .sheet(isPresented: self.$displayPaywall) {
    ///             PaywallView()
    ///                 .onRequestedDismissal {
    ///                     self.dismiss()
    ///                 }
    ///         }
    ///  }
    /// ```
    public func onRequestedDismissal(_ action: @escaping (() -> Void)) -> some View {
        self.environment(\.onRequestedDismissal, action)
    }

    /// Invokes the given closure when the user interacts with a paywall control.
    ///
    /// Example:
    /// ```swift
    ///  PaywallView()
    ///     .onPaywallInteraction { event in
    ///         analytics.track("paywall_component_interacted", properties: event.rawProperties)
    ///     }
    /// ```
    public func onPaywallInteraction(_ handler: @escaping PaywallInteractionHandler) -> some View {
        self.environment(\.paywallInteractionNotifier, .init(handler))
    }

    /// Invokes the given closure when the user starts or completes a flow step, closes the flow,
    /// a paywall step is shown or closed, or the user interacts with a control on any step.
    ///
    /// Example:
    /// ```swift
    ///  PaywallView()
    ///     .onFlowEvent { event in
    ///         if let type = event.property(for: FlowEvent.Keys.eventType) {
    ///             analytics.track(type, properties: event.rawProperties)
    ///         }
    ///     }
    /// ```
    public func onFlowEvent(_ handler: @escaping FlowEventHandler) -> some View {
        self.environment(\.flowEventNotifier, .init(handler))
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
internal extension View {

    func onPaywallInteraction(ifSet handler: PaywallInteractionHandler?) -> some View {
        self.transformEnvironment(\.paywallInteractionNotifier) { current in
            if let handler {
                current = .init(handler)
            }
        }
    }

    func onFlowEvent(ifSet handler: FlowEventHandler?) -> some View {
        self.transformEnvironment(\.flowEventNotifier) { current in
            if let handler {
                current = .init(handler)
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnPurchaseStartedModifier: ViewModifier {

    let handler: PurchaseOfPackageStartedHandler

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PurchaseInProgressPreferenceKey.self) { package in
                if let package {
                    self.handler(package)
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnPurchaseCompletedModifier: ViewModifier {

    let handler: PurchaseCompletedHandler

    init(handler: @escaping PurchaseOrRestoreCompletedHandler) {
        self.handler = { _, customerInfo in handler(customerInfo) }
    }

    init(handler: @escaping PurchaseCompletedHandler) {
        self.handler = handler
    }

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PurchasedResultPreferenceKey.self) { result in
                if case let .purchased(transaction, customerInfo)? = result?.result {
                    self.handler(transaction, customerInfo)
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnPurchaseCancelledModifier: ViewModifier {

    let handler: PurchaseCancelledHandler

    init(handler: @escaping PurchaseCancelledHandler) {
        self.handler = handler
    }

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PurchasedResultPreferenceKey.self) { result in
                if result?.result == .cancelled {
                    self.handler()
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnWebCheckoutOpenedModifier: ViewModifier {

    let handler: WebCheckoutOpenedHandler

    func body(content: Content) -> some View {
        content.transformEnvironment(\.webCheckoutOpenedHandlers) { handlers in
            handlers.append { @MainActor @Sendable [handler = self.handler] in
                handler()
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnURLOpenedModifier: ViewModifier {

    let handler: URLOpenedHandler

    func body(content: Content) -> some View {
        content.transformEnvironment(\.urlOpenedHandlers) { handlers in
            handlers.append { @MainActor @Sendable [handler = self.handler] url in
                handler(url)
            }
        }
    }

}

/// Owns URL event delivery for a paywall, above any retained workflow pages. Standalone V2 views
/// also install this modifier, but inherit the owner when embedded inside a PaywallView.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
struct PaywallURLEventsModifier: ViewModifier {

    let purchaseHandler: PurchaseHandler

    @Environment(\.urlEventOwner) private var owner
    @Environment(\.urlOpenedHandlers) private var urlOpenedHandlers
    @Environment(\.webCheckoutOpenedHandlers) private var webCheckoutOpenedHandlers

    // A hosting controller can retain its SwiftUI graph after dismissal. Its subscription must
    // not forward events when another presentation starts using the same purchase handler.
    @State private var isVisible = false

    func body(content: Content) -> some View {
        if self.owner == ObjectIdentifier(self.purchaseHandler) {
            content
        } else {
            content
                .environment(\.urlEventOwner, ObjectIdentifier(self.purchaseHandler))
                .onAppear { self.isVisible = true }
                .onDisappear { self.isVisible = false }
                .onReceive(self.purchaseHandler.urlOpenedPublisher) { url in
                    guard self.isVisible else { return }
                    for handler in self.urlOpenedHandlers {
                        handler(url)
                    }
                }
                .onReceive(self.purchaseHandler.webCheckoutOpenedPublisher) {
                    guard self.isVisible else { return }
                    for handler in self.webCheckoutOpenedHandlers {
                        handler()
                    }
                }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
struct PaywallFlowEventsModifier: ViewModifier {

    let purchaseHandler: PurchaseHandler

    @Environment(\.flowEventNotifier) private var flowEventNotifier

    func body(content: Content) -> some View {
        self.purchaseHandler.setFlowEventNotifier(self.flowEventNotifier)
        // SwiftUI never calls `body` for a modifier that returns `content` unchanged.
        return content.environment(\.flowEventNotifier, self.flowEventNotifier)
    }

}

private struct URLOpenedHandlersKey: EnvironmentKey {
    static let defaultValue: [URLOpenedHandler] = []
}

private struct WebCheckoutOpenedHandlersKey: EnvironmentKey {
    static let defaultValue: [WebCheckoutOpenedHandler] = []
}

private struct URLEventOwnerKey: EnvironmentKey {
    static let defaultValue: ObjectIdentifier? = nil
}

private extension EnvironmentValues {

    var urlOpenedHandlers: [URLOpenedHandler] {
        get { self[URLOpenedHandlersKey.self] }
        set { self[URLOpenedHandlersKey.self] = newValue }
    }

    var webCheckoutOpenedHandlers: [WebCheckoutOpenedHandler] {
        get { self[WebCheckoutOpenedHandlersKey.self] }
        set { self[WebCheckoutOpenedHandlersKey.self] = newValue }
    }

    var urlEventOwner: ObjectIdentifier? {
        get { self[URLEventOwnerKey.self] }
        set { self[URLEventOwnerKey.self] = newValue }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnRestoreStartedModifier: ViewModifier {

    let handler: RestoreStartedHandler

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(RestoreInProgressPreferenceKey.self) { inProgress in
                if inProgress {
                    self.handler()
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OnRestoreCompletedModifier: ViewModifier {

    let handler: PurchaseOrRestoreCompletedHandler

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(RestoredCustomerInfoPreferenceKey.self) { result in
                if let result {
                    self.handler(result.customerInfo)
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PurchaseFailureModifier: ViewModifier {

    let handler: PurchaseFailureHandler

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PurchaseErrorPreferenceKey.self) { error in
                if let error {
                    self.handler(error)
                }
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct RestoreFailureModifier: ViewModifier {

    let handler: PurchaseFailureHandler

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(RestoreErrorPreferenceKey.self) { error in
                if let error {
                    self.handler(error)
                }
            }
    }

}
