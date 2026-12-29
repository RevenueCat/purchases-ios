//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  View+PresentPaywall.swift
//
//  Created by Nacho Soto on 7/24/23.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS)

/// Presentation options to use with the [presentPaywallIfNeeded](x-source-tag://presentPaywallIfNeeded) View modifiers.
///
/// ### Related Articles
/// [Documentation](https://rev.cat/paywalls)
public enum PaywallPresentationMode {

    /// Paywall presented using SwiftUI's `.sheet`.
    case sheet

    /// Paywall presented using SwiftUI's `.fullScreenCover`. `.fullScreenCover` is unavailable on macOS.
    @available(macOS, unavailable)
    case fullScreen

}

extension PaywallPresentationMode {

    // swiftlint:disable:next missing_docs
    public static let `default`: Self = .sheet

}

/// Contains the purchase and restore callbacks that are executed when
/// ``Purchases/purchasesAreCompletedBy`` is ``PurchasesAreCompletedBy/myApp``.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct MyAppPurchaseLogic {

    /// When ``Purchases/purchasesAreCompletedBy`` is ``PurchasesAreCompletedBy/myApp``, this is the app-defined
    /// callback method that performs the purchase. Calling this package-only callback directly does not
    /// provide a promotional offer; paywalls use ``performPurchaseWithContext`` instead.
    public let performPurchase: PerformPurchase

    /// The app-defined purchase callback, including the offer selected by the paywall.
    public let performPurchaseWithContext: PerformPurchaseWithContext

    /// When  ``Purchases/purchasesAreCompletedBy`` is ``PurchasesAreCompletedBy/myApp``, this is the app-defined
    /// callback method that performs the restore.
    public let performRestore: PerformRestore

    /// Initializes the struct with blocks that are executed when
    /// ``Purchases/purchasesAreCompletedBy`` is ``PurchasesAreCompletedBy/myApp``.
    @available(*, deprecated, message: "Use the initializer with performPurchaseWithContext instead.")
    public init(performPurchase: @escaping PerformPurchase, performRestore: @escaping PerformRestore) {
        self.performPurchase = performPurchase
        self.performPurchaseWithContext = { context in await performPurchase(context.package) }
        self.performRestore = performRestore
    }

    /// Creates custom purchase logic that receives the package and selected promotional offer.
    /// - Parameters:
    ///   - performPurchaseWithContext: The callback responsible for applying the selected offer.
    ///   - performRestore: The callback that restores purchases.
    @_disfavoredOverload // Keep existing trailing-closure calls bound to the legacy initializer.
    public init(performPurchaseWithContext: @escaping PerformPurchaseWithContext,
                performRestore: @escaping PerformRestore) {
        self.performPurchaseWithContext = performPurchaseWithContext
        self.performPurchase = { package in
            await performPurchaseWithContext(.init(package: package, promotionalOffer: nil))
        }
        self.performRestore = performRestore
    }
}

// swiftlint:disable file_length
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable, message: "RevenueCatUI does not support tvOS yet")
extension View {

    typealias CustomerInfoFetcher = @Sendable () async throws -> CustomerInfo

    // swiftlint:disable line_length
    /// Presents a ``PaywallView`` if the given entitlement identifier is not active
    /// in the current environment for the current `CustomerInfo`.
    /// ```swift
    /// var body: some View {
    ///    YourApp()
    ///      .presentPaywallIfNeeded(requiredEntitlementIdentifier: "pro")
    /// }
    /// ```
    /// - Note: If loading the `CustomerInfo` fails (for example, if Internet is offline),
    /// the paywall won't be displayed.
    ///
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// If `nil` (the default), `Offerings.current` will be used. Note that specifying this parameter means
    /// that it will ignore the offering configured in an active experiment.
    /// - Parameter fonts: An optional ``PaywallFontProvider``.
    /// - Parameter presentationMode: The desired presentation mode of the paywall. Defaults to `.sheet`.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    ///
    /// - Tag: presentPaywallIfNeeded
    @available(iOS, deprecated: 1, renamed: "presentPaywallIfNeeded(requiredEntitlementIdentifier:offering:fonts:presentationMode:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(tvOS, deprecated: 1, renamed: "presentPaywallIfNeeded(requiredEntitlementIdentifier:offering:fonts:presentationMode:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(watchOS, deprecated: 1, renamed: "presentPaywallIfNeeded(requiredEntitlementIdentifier:offering:fonts:presentationMode:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(macOS, deprecated: 1, renamed: "presentPaywallIfNeeded(requiredEntitlementIdentifier:offering:fonts:presentationMode:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(macCatalyst, deprecated: 1, renamed: "presentPaywallIfNeeded(requiredEntitlementIdentifier:offering:fonts:presentationMode:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    // swiftlint:enable line_length
    public func presentPaywallIfNeeded(
        requiredEntitlementIdentifier: String,
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        purchaseStarted: @escaping PurchaseStartedHandler,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            requiredEntitlementIdentifier: requiredEntitlementIdentifier,
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            purchaseStarted: { _ in
                purchaseStarted()
            },
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: nil,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onDismiss: onDismiss
        )
    }

    /// Presents a ``PaywallView`` if the given entitlement identifier is not active
    /// in the current environment for the current `CustomerInfo`.
    /// ```swift
    /// var body: some View {
    ///    YourApp()
    ///      .presentPaywallIfNeeded(requiredEntitlementIdentifier: "pro")
    /// }
    /// ```
    /// - Note: If loading the `CustomerInfo` fails (for example, if Internet is offline),
    /// the paywall won't be displayed.
    ///
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// If `nil` (the default), `Offerings.current` will be used. Note that specifying this parameter means
    /// that it will ignore the offering configured in an active experiment.
    /// - Parameter fonts: An optional ``PaywallFontProvider``.
    /// - Parameter presentationMode: The desired presentation mode of the paywall. Defaults to `.sheet`.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    ///
    /// - Tag: presentPaywallIfNeeded
    public func presentPaywallIfNeeded(
        requiredEntitlementIdentifier: String,
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            requiredEntitlementIdentifier: requiredEntitlementIdentifier,
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: nil,
            onDismiss: onDismiss
        )
    }

    /// Presents a paywall when the required entitlement is inactive and reports Flow events.
    ///
    /// If customer information cannot be loaded, the paywall is not presented.
    ///
    /// ```swift
    /// content.presentPaywallIfNeeded(requiredEntitlementIdentifier: "pro", onFlowEvent: { event in
    ///     print(event.rawProperties)
    /// })
    /// ```
    ///
    /// - Parameters:
    ///   - requiredEntitlementIdentifier: The entitlement that must be inactive to present the paywall.
    ///   - offering: The offering to present. If `nil`, the current offering is used.
    ///     An explicit offering takes precedence over the offering configured in an active experiment.
    ///   - fonts: The font provider used to render the paywall.
    ///   - presentationMode: How the paywall is displayed. Defaults to `.sheet`.
    ///   - myAppPurchaseLogic: The app’s purchase and restore handlers when the app completes purchases.
    ///   - purchaseStarted: Called with the selected package when a purchase starts.
    ///   - purchaseCompleted: Called with the updated customer information after a successful purchase.
    ///   - purchaseCancelled: Called when the customer cancels a purchase.
    ///   - restoreStarted: Called when a restore starts.
    ///   - restoreCompleted: Called with the updated customer information after a successful restore.
    ///   - purchaseFailure: Called with the error when a purchase fails.
    ///   - restoreFailure: Called with the error when a restore fails.
    ///   - webCheckoutOpened: Called when the paywall opens an external web checkout.
    ///   - urlOpened: Called with the URL after the paywall successfully opens it.
    ///   - onInteraction: Called when the customer interacts with a paywall control.
    ///     See ``PaywallInteractionEvent``.
    ///   - onFlowEvent: Called on the main actor for Flow step, paywall lifecycle and interaction events.
    ///     Pass `nil` to omit a handler for this presentation. See ``FlowEvent``.
    ///   - onDismiss: Called when the paywall and any exit offer have been fully dismissed.
    /// - Returns: A view that presents the paywall and delivers the supplied callbacks.
    public func presentPaywallIfNeeded(
        requiredEntitlementIdentifier: String,
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onFlowEvent: FlowEventHandler?,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            shouldDisplay: { info in
                !info.entitlements
                    .activeInCurrentEnvironment
                    .keys
                    .contains(requiredEntitlementIdentifier)
            },
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: onFlowEvent,
            onDismiss: onDismiss
        )
    }

    // swiftlint:disable line_length
    /// Presents a ``PaywallView`` based a given condition.
    /// Example:
    /// ```swift
    /// var body: some View {
    ///    YourApp()
    ///      .presentPaywallIfNeeded {
    ///         !$0.entitlements.active.keys.contains("entitlement_identifier")
    ///     } purchaseStarted: {
    ///         print("Purchase started")
    ///     } purchaseCompleted: { customerInfo in
    ///         print("Customer info unlocked entitlement: \(customerInfo.entitlements)")
    ///     } purchaseCancelled: {
    ///         print("Purchase was cancelled")
    ///     } restoreCompleted: { customerInfo in
    ///         // If `entitlement_identifier` is active, paywall will dismiss automatically.
    ///         print("Purchases restored")
    ///     } purchaseFailure: { error in
    ///         print("Error purchasing: \(error)")
    ///     } restoreFailure: { error in
    ///         print("Error restoring purchases: \(error)")
    ///     } onDismiss: {
    ///         print("Paywall was dismissed either manually or automatically after a purchase.")
    ///     }
    /// }
    /// ```
    /// - Note: If loading the `CustomerInfo` fails (for example, if Internet is offline),
    /// the paywall won't be displayed.
    ///
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// If `nil` (the default), `Offerings.current` will be used. Note that specifying this parameter means
    /// that it will ignore the offering configured in an active experiment.
    /// - Parameter fonts: An optional ``PaywallFontProvider``.
    /// - Parameter presentationMode: The desired presentation mode of the paywall. Defaults to `.sheet`.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    @available(iOS, deprecated: 1, renamed: "presentPaywallIfNeeded(offering:fonts:presentationMode:shouldDisplay:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(tvOS, deprecated: 1, renamed: "presentPaywallIfNeeded(offering:fonts:presentationMode:shouldDisplay:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(watchOS, deprecated: 1, renamed: "presentPaywallIfNeeded(offering:fonts:presentationMode:shouldDisplay:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(macOS, deprecated: 1, renamed: "presentPaywallIfNeeded(offering:fonts:presentationMode:shouldDisplay:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    @available(macCatalyst, deprecated: 1, renamed: "presentPaywallIfNeeded(offering:fonts:presentationMode:shouldDisplay:purchaseStarted:purchaseCompleted:purchaseCancelled:restoreStarted:restoreCompleted:purchaseFailure:restoreFailure:onDismiss:)")
    // swiftlint:enable line_length
    public func presentPaywallIfNeeded(
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        shouldDisplay: @escaping @Sendable (CustomerInfo) -> Bool,
        purchaseStarted: @escaping PurchaseStartedHandler,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            shouldDisplay: shouldDisplay,
            purchaseStarted: { _ in
                purchaseStarted()
            },
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: nil,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onDismiss: onDismiss,
            customerInfoFetcher: {
                guard Purchases.isConfigured else {
                    throw PaywallError.purchasesNotConfigured
                }

                return try await Purchases.shared.customerInfo()
            }
        )
    }

    /// Presents a ``PaywallView`` based a given condition.
    /// Example:
    /// ```swift
    /// var body: some View {
    ///    YourApp()
    ///      .presentPaywallIfNeeded {
    ///         !$0.entitlements.active.keys.contains("entitlement_identifier")
    ///     } purchaseStarted: { package in
    ///         print("Purchase started \(package)")
    ///     } purchaseCompleted: { customerInfo in
    ///         print("Customer info unlocked entitlement: \(customerInfo.entitlements)")
    ///     } purchaseCancelled: {
    ///         print("Purchase was cancelled")
    ///     } restoreStarted: {
    ///         print("Restore started")
    ///     } restoreCompleted: { customerInfo in
    ///         // If `entitlement_identifier` is active, paywall will dismiss automatically.
    ///         print("Purchases restored")
    ///     } purchaseFailure: { error in
    ///         print("Error purchasing: \(error)")
    ///     } restoreFailure: { error in
    ///         print("Error restoring purchases: \(error)")
    ///     } onDismiss: {
    ///         print("Paywall was dismissed either manually or automatically after a purchase.")
    ///     }
    /// }
    /// ```
    /// - Note: If loading the `CustomerInfo` fails (for example, if Internet is offline),
    /// the paywall won't be displayed.
    ///
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// If `nil` (the default), `Offerings.current` will be used. Note that specifying this parameter means
    /// that it will ignore the offering configured in an active experiment.
    /// - Parameter fonts: An optional ``PaywallFontProvider``.
    /// - Parameter presentationMode: The desired presentation mode of the paywall. Defaults to `.sheet`.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func presentPaywallIfNeeded(
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        shouldDisplay: @escaping @Sendable (CustomerInfo) -> Bool,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            shouldDisplay: shouldDisplay,
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: nil,
            onDismiss: onDismiss
        )
    }

    /// Presents a paywall based on the supplied condition and reports Flow events.
    ///
    /// If customer information cannot be loaded, the paywall is not presented.
    ///
    /// ```swift
    /// content.presentPaywallIfNeeded(
    ///     shouldDisplay: { $0.entitlements["pro"]?.isActive != true },
    ///     onFlowEvent: { event in print(event.rawProperties) }
    /// )
    /// ```
    ///
    /// - Parameters:
    ///   - offering: The offering to present. If `nil`, the current offering is used.
    ///     An explicit offering takes precedence over the offering configured in an active experiment.
    ///   - fonts: The font provider used to render the paywall.
    ///   - presentationMode: How the paywall is displayed. Defaults to `.sheet`.
    ///   - myAppPurchaseLogic: The app’s purchase and restore handlers when the app completes purchases.
    ///   - shouldDisplay: A predicate that receives the current customer information.
    ///     Return `true` to present the paywall.
    ///   - purchaseStarted: Called with the selected package when a purchase starts.
    ///   - purchaseCompleted: Called with the updated customer information after a successful purchase.
    ///   - purchaseCancelled: Called when the customer cancels a purchase.
    ///   - restoreStarted: Called when a restore starts.
    ///   - restoreCompleted: Called with the updated customer information after a successful restore.
    ///   - purchaseFailure: Called with the error when a purchase fails.
    ///   - restoreFailure: Called with the error when a restore fails.
    ///   - webCheckoutOpened: Called when the paywall opens an external web checkout.
    ///   - urlOpened: Called with the URL after the paywall successfully opens it.
    ///   - onInteraction: Called when the customer interacts with a paywall control.
    ///     See ``PaywallInteractionEvent``.
    ///   - onFlowEvent: Called on the main actor for Flow step, paywall lifecycle and interaction events.
    ///     Pass `nil` to omit a handler for this presentation. See ``FlowEvent``.
    ///   - onDismiss: Called when the paywall and any exit offer have been fully dismissed.
    /// - Returns: A view that presents the paywall and delivers the supplied callbacks.
    public func presentPaywallIfNeeded(
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        shouldDisplay: @escaping @Sendable (CustomerInfo) -> Bool,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onFlowEvent: FlowEventHandler?,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywallIfNeeded(
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            shouldDisplay: shouldDisplay,
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: onFlowEvent,
            onDismiss: onDismiss,
            customerInfoFetcher: {
                guard Purchases.isConfigured else {
                    throw PaywallError.purchasesNotConfigured
                }

                return try await Purchases.shared.customerInfo()
            }
        )
    }

    // Visible overload for tests
    func presentPaywallIfNeeded(
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        purchaseHandler: PurchaseHandler? = nil,
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        shouldDisplay: @escaping @Sendable (CustomerInfo) -> Bool,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onFlowEvent: FlowEventHandler? = nil,
        onDismiss: (() -> Void)? = nil,
        customerInfoFetcher: @escaping CustomerInfoFetcher
    ) -> some View {
        return self
            .modifier(PresentingPaywallModifier(
                shouldDisplay: shouldDisplay,
                myAppPurchaseLogic: myAppPurchaseLogic,
                presentationMode: presentationMode,
                purchaseStarted: purchaseStarted,
                purchaseCompleted: purchaseCompleted,
                purchaseCancelled: purchaseCancelled,
                restoreCompleted: restoreCompleted,
                purchaseFailure: purchaseFailure,
                restoreStarted: restoreStarted,
                restoreFailure: restoreFailure,
                onDismiss: onDismiss,
                webCheckoutOpened: webCheckoutOpened,
                urlOpened: urlOpened,
                onInteraction: onInteraction,
                onFlowEvent: onFlowEvent,
                content: .optionalOffering(offering),
                fontProvider: fonts,
                customerInfoFetcher: customerInfoFetcher,
                introEligibility: introEligibility,
                purchaseHandler: purchaseHandler
            ))
    }

    // MARK: - Present Paywall (Binding-based)

    /// Presents a ``PaywallView`` when the provided offering binding is non-nil.
    ///
    /// This modifier is designed for on-demand paywall presentation, where you control
    /// when the paywall appears by setting the offering binding.
    ///
    /// Example:
    /// ```swift
    /// @State private var offeringToPresent: Offering?
    ///
    /// var body: some View {
    ///     Button("Show Paywall") {
    ///         offeringToPresent = myOffering
    ///     }
    ///     .presentPaywall(
    ///         offering: $offeringToPresent,
    ///         onDismiss: {
    ///             print("Paywall dismissed")
    ///         }
    ///     )
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - offering: A binding to the offering to display. When non-nil, the paywall is presented.
    ///     The binding is set to `nil` when the paywall (and any exit offer) is dismissed.
    ///   - fonts: An optional ``PaywallFontProvider``.
    ///   - presentationMode: The desired presentation mode of the paywall. Defaults to `.sheet`.
    ///   - purchaseStarted: Called when a purchase is initiated.
    ///   - purchaseCompleted: Called when a purchase completes successfully.
    ///   - purchaseCancelled: Called when a purchase is cancelled.
    ///   - restoreStarted: Called when a restore is initiated.
    ///   - restoreCompleted: Called when a restore completes successfully.
    ///   - purchaseFailure: Called when a purchase fails.
    ///   - restoreFailure: Called when a restore fails.
    ///   - webCheckoutOpened: Called when the user taps a web checkout CTA and leaves the app to
    ///     complete payment externally.
    ///   - urlOpened: Called when the paywall successfully opened a URL.
    ///   - onInteraction: Called when the user interacts with a paywall control. See ``PaywallInteractionEvent``.
    ///   - onDismiss: Called when the paywall (and any exit offer) is fully dismissed.
    ///
    /// ### Related Articles
    /// [Documentation](https://rev.cat/paywalls)
    public func presentPaywall(
        offering: Binding<Offering?>,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.presentPaywall(
            offering: offering,
            fonts: fonts,
            presentationMode: presentationMode,
            myAppPurchaseLogic: myAppPurchaseLogic,
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: nil,
            onDismiss: onDismiss
        )
    }

    /// Presents a paywall when the offering binding is non-nil and reports Flow events.
    ///
    /// Set the binding to an offering when the paywall should appear.
    /// The modifier clears the binding when the paywall and any exit offer have been dismissed.
    ///
    /// ```swift
    /// content.presentPaywall(offering: $offeringToPresent, onFlowEvent: { event in
    ///     print(event.rawProperties)
    /// })
    /// ```
    ///
    /// - Parameters:
    ///   - offering: A binding to the offering to present. A `nil` value leaves the paywall hidden.
    ///   - fonts: The font provider used to render the paywall.
    ///   - presentationMode: How the paywall is displayed. Defaults to `.sheet`.
    ///   - myAppPurchaseLogic: The app’s purchase and restore handlers when the app completes purchases.
    ///   - purchaseStarted: Called with the selected package when a purchase starts.
    ///   - purchaseCompleted: Called with the updated customer information after a successful purchase.
    ///   - purchaseCancelled: Called when the customer cancels a purchase.
    ///   - restoreStarted: Called when a restore starts.
    ///   - restoreCompleted: Called with the updated customer information after a successful restore.
    ///   - purchaseFailure: Called with the error when a purchase fails.
    ///   - restoreFailure: Called with the error when a restore fails.
    ///   - webCheckoutOpened: Called when the paywall opens an external web checkout.
    ///   - urlOpened: Called with the URL after the paywall successfully opens it.
    ///   - onInteraction: Called when the customer interacts with a paywall control.
    ///     See ``PaywallInteractionEvent``.
    ///   - onFlowEvent: Called on the main actor for Flow step, paywall lifecycle and interaction events.
    ///     Pass `nil` to omit a handler for this presentation. See ``FlowEvent``.
    ///   - onDismiss: Called when the paywall and any exit offer have been fully dismissed.
    /// - Returns: A view that presents the paywall and delivers the supplied callbacks.
    public func presentPaywall(
        offering: Binding<Offering?>,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        presentationMode: PaywallPresentationMode = .default,
        myAppPurchaseLogic: MyAppPurchaseLogic? = nil,
        purchaseStarted: PurchaseOfPackageStartedHandler? = nil,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseCancelled: PurchaseCancelledHandler? = nil,
        restoreStarted: RestoreStartedHandler? = nil,
        restoreCompleted: PurchaseOrRestoreCompletedHandler? = nil,
        purchaseFailure: PurchaseFailureHandler? = nil,
        restoreFailure: PurchaseFailureHandler? = nil,
        webCheckoutOpened: WebCheckoutOpenedHandler? = nil,
        urlOpened: URLOpenedHandler? = nil,
        onInteraction: PaywallInteractionHandler? = nil,
        onFlowEvent: FlowEventHandler?,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        return self.modifier(PresentingPaywallBindingModifier(
            offering: offering,
            myAppPurchaseLogic: myAppPurchaseLogic,
            presentationMode: presentationMode,
            fontProvider: fonts,
            purchaseStarted: purchaseStarted,
            purchaseCompleted: purchaseCompleted,
            purchaseCancelled: purchaseCancelled,
            restoreStarted: restoreStarted,
            restoreCompleted: restoreCompleted,
            purchaseFailure: purchaseFailure,
            restoreFailure: restoreFailure,
            onDismiss: onDismiss,
            webCheckoutOpened: webCheckoutOpened,
            urlOpened: urlOpened,
            onInteraction: onInteraction,
            onFlowEvent: onFlowEvent
        ))
    }

}

// swiftlint:disable type_body_length
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
private struct PresentingPaywallModifier: ViewModifier {

    @Environment(\.scenePhase) var scenePhase
    @Environment(\.customPaywallVariables) private var customPaywallVariables

    var shouldDisplay: @Sendable (CustomerInfo) -> Bool
    var presentationMode: PaywallPresentationMode
    var purchaseStarted: PurchaseOfPackageStartedHandler?
    var purchaseCompleted: PurchaseOrRestoreCompletedHandler?
    var purchaseCancelled: PurchaseCancelledHandler?
    var restoreCompleted: PurchaseOrRestoreCompletedHandler?
    var purchaseFailure: PurchaseFailureHandler?
    var restoreStarted: RestoreStartedHandler?
    var restoreFailure: PurchaseFailureHandler?
    var onDismiss: (() -> Void)?
    var webCheckoutOpened: WebCheckoutOpenedHandler?
    var urlOpened: URLOpenedHandler?
    var onInteraction: PaywallInteractionHandler?
    var onFlowEvent: FlowEventHandler?

    var content: PaywallViewConfiguration.Content
    var fontProvider: PaywallFontProvider

    var customerInfoFetcher: View.CustomerInfoFetcher
    var introEligibility: TrialOrIntroEligibilityChecker?

    init(
        shouldDisplay: @escaping @Sendable (CustomerInfo) -> Bool,
        myAppPurchaseLogic: MyAppPurchaseLogic?,
        presentationMode: PaywallPresentationMode,
        purchaseStarted: PurchaseOfPackageStartedHandler?,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler?,
        purchaseCancelled: PurchaseCancelledHandler?,
        restoreCompleted: PurchaseOrRestoreCompletedHandler?,
        purchaseFailure: PurchaseFailureHandler?,
        restoreStarted: RestoreStartedHandler?,
        restoreFailure: PurchaseFailureHandler?,
        onDismiss: (() -> Void)?,
        webCheckoutOpened: WebCheckoutOpenedHandler?,
        urlOpened: URLOpenedHandler?,
        onInteraction: PaywallInteractionHandler?,
        onFlowEvent: FlowEventHandler?,
        content: PaywallViewConfiguration.Content,
        fontProvider: PaywallFontProvider,
        customerInfoFetcher: @escaping View.CustomerInfoFetcher,
        introEligibility: TrialOrIntroEligibilityChecker?,
        purchaseHandler: PurchaseHandler?
    ) {
        self.shouldDisplay = shouldDisplay
        self.presentationMode = presentationMode
        self.purchaseStarted = purchaseStarted
        self.purchaseCompleted = purchaseCompleted
        self.purchaseCancelled = purchaseCancelled
        self.restoreStarted = restoreStarted
        self.restoreCompleted = restoreCompleted
        self.purchaseFailure = purchaseFailure
        self.restoreFailure = restoreFailure
        self.onDismiss = onDismiss
        self.webCheckoutOpened = webCheckoutOpened
        self.urlOpened = urlOpened
        self.onInteraction = onInteraction
        self.onFlowEvent = onFlowEvent
        self.content = content
        self.fontProvider = fontProvider
        self.customerInfoFetcher = customerInfoFetcher
        self.introEligibility = introEligibility
        let handler = purchaseHandler ??
            PurchaseHandler.default(myAppPurchaseLogic: myAppPurchaseLogic)
        self._purchaseHandler = .init(wrappedValue: handler)
        self._exitOfferPresenter = .init(wrappedValue: ExitOfferPresenter(purchaseHandler: handler))
        self._promoOfferCacheOwner = .init(wrappedValue:
            PromoOfferCacheOwner(
                cache: PaywallPromoOfferCache(
                    subscriptionHistoryTracker: handler.subscriptionHistoryTracker
                )
            )
        )
    }

    @StateObject
    private var purchaseHandler: PurchaseHandler

    @StateObject
    private var promoOfferCacheOwner: PromoOfferCacheOwner

    @State
    private var isPresented = false

    /// Owns the exit-offer lifecycle (sourcing + presentation state + transitions).
    @StateObject
    private var exitOfferPresenter: ExitOfferPresenter

    /// Set when a workflow completes through purchase or restore-driven dismissal.
    /// Regular paywalls ignore this environment value; only `WorkflowPaywallView` consumes it.
    @State
    private var workflowCompletedInSession = false

    func body(content: Content) -> some View {
        let presentationID = self.exitOfferPresenter.workflowPresentationID
        let onMainDismiss = { self.handleMainPaywallDismiss(presentationID: presentationID) }
        return Group {
            switch presentationMode {
            case .sheet:
                content
                    .sheet(isPresented: self.$isPresented, onDismiss: onMainDismiss) {
                        self.paywallView()
                        // The default height given to sheets on Mac Catalyst is too small, and looks terrible.
                        // So we need to give it a more reasonable default size. This is the height of an
                        // iPhone 6/7/8 screen. This aligns with our documentation that we will show a paywall
                        // in a modal that is "roughly iPhone sized", and if you want to customize further you
                        // can use PaywallView.
                        // https://www.revenuecat.com/docs/tools/paywalls/displaying-paywalls
                        #if targetEnvironment(macCatalyst) || os(macOS)
                            .frame(height: 667)
                        #endif
                    }
            #if !os(macOS)
            case .fullScreen:
                content
                    .fullScreenCover(isPresented: self.$isPresented,
                                     onDismiss: onMainDismiss) {
                        self.paywallView()
                    }
            #endif
            }
        }
        .exitOfferSheet(
            presenter: self.exitOfferPresenter,
            presentationMode: self.presentationMode,
            onDismiss: self.onDismiss
        ) { offering in
            self.exitOfferPaywallView(for: offering)
        }
        .task {
            await self.updateCustomerInfo()
        }
        .onChangeOfWithChange(self.scenePhase) { value in
            // Used when Offer Code Redemption sheet dismisses
            switch value {
            case .new(let newPhase):
                if newPhase == .active {
                    Task {
                        await self.updateCustomerInfo()
                    }
                }
            case .changed(old: let oldPhase, new: let newPhase):
                // Used when Offer Code Redemption sheet dismisses
                if newPhase == .active && oldPhase == .inactive {
                    Task {
                        await self.updateCustomerInfo()
                    }
                }
            }
        }
    }

    private func updateCustomerInfo() async {
        guard let info = try? await self.customerInfoFetcher() else { return }

        Logger.debug(Strings.determining_whether_to_display_paywall)

        if self.shouldDisplay(info) {
            Logger.debug(Strings.displaying_paywall)

            if !self.isPresented {
                self.workflowCompletedInSession = false
                self.exitOfferPresenter.beginMainPaywallPresentation()
            }
            self.isPresented = true
        } else {
            Logger.debug(Strings.not_displaying_paywall)
            self.isPresented = false
        }
    }

    private func paywallView() -> some View {
        self.exitOfferPresenter.paywallView(isExitOffer: false, configuration: .init(
            content: self.content,
            fonts: self.fontProvider,
            displayCloseButton: true,
            introEligibility: self.introEligibility,
            purchaseHandler: self.purchaseHandler,
            promoOfferCache: self.promoOfferCacheOwner.cache
        ))
        #if !os(tvOS)
        .environment(\.nativePaywallNavigationContext, .standalone)
        #endif
        .environment(\.workflowCompletedInSessionBinding, self.$workflowCompletedInSession)
        .onPurchaseStarted {
            self.purchaseStarted?($0)
        }
        .onPurchaseCompleted { customerInfo in
            self.markWorkflowCompletedInSession()
            self.purchaseCompleted?(customerInfo)
            // Always close on successful purchase - shouldDisplay drives when to show, not when to close
            self.close()
        }
        .onPurchaseCancelled {
            self.purchaseCancelled?()
        }
        .onRestoreStarted {
            self.restoreStarted?()
        }
        .onRestoreCompleted { customerInfo in
            self.restoreCompleted?(customerInfo)
        }
        .onPreferenceChange(RestoredCustomerInfoPreferenceKey.self, perform: self.handleMainPaywallRestoreResult)
        .onPurchaseFailure {
            self.purchaseFailure?($0)
        }
        .onRestoreFailure {
            self.restoreFailure?($0)
        }
        .onWebCheckoutOpened {
            self.webCheckoutOpened?()
        }
        .onURLOpened { url in
            self.urlOpened?(url)
        }
        .paywallEventHandlers(interaction: self.onInteraction, flowEvent: self.onFlowEvent)
        .interactiveDismissDisabled(self.purchaseHandler.actionInProgress)
        .workflowExitOfferSource(presenter: self.exitOfferPresenter) {
            await self.purchaseHandler.resolveOffering(for: self.content)
        }
    }

    private func close() {
        Logger.debug(Strings.dismissing_paywall)

        self.isPresented = false
    }

    private func markWorkflowCompletedInSession() {
        self.workflowCompletedInSession = true
        self.purchaseHandler.markPaywallCompleted()
    }

    private func handleMainPaywallRestoreResult(_ result: PurchaseHandler.RestoreResult?) {
        guard let result else { return }

        // For restore, check shouldDisplay since restore might succeed without granting the expected entitlement.
        if result.success && !self.shouldDisplay(result.customerInfo) {
            self.markWorkflowCompletedInSession()
            self.close()
        }
    }

    private func handleExitOfferRestoreResult(_ result: PurchaseHandler.RestoreResult?) {
        guard let result else { return }

        // For restore, check shouldDisplay since restore might succeed without granting the expected entitlement.
        if result.success && !self.shouldDisplay(result.customerInfo) {
            self.markWorkflowCompletedInSession()
            self.exitOfferPresenter.dismissPresentedExitOffer()
        }
    }

    /// Handles dismissal of the main paywall, checking for exit offers.
    ///
    /// We check `purchaseHandler.sessionPurchaseResult` to determine if exit offer should be shown:
    /// - If a purchase happened in this session, we use `shouldDisplay` with the result's `CustomerInfo`
    /// - This ensures consistent behavior with how the first paywall decides to show/close
    private func handleMainPaywallDismiss(presentationID: UUID) {
        guard presentationID == self.exitOfferPresenter.workflowPresentationID else { return }
        // Prevent double processing
        guard !self.exitOfferPresenter.isPresentingExitOffer else { return }

        guard !purchaseHandler.hasPurchasedInSession else {
            self.purchaseHandler.trackPaywallClose()
            self.exitOfferPresenter.finishPaywallPresentation(for: presentationID)
            self.onDismiss?()
            return
        }

        // Check shouldDisplay with the purchase result if available
        if case let .purchased(_, customerInfo)? = self.purchaseHandler.sessionPurchaseResult,
           !self.shouldDisplay(customerInfo) {
            self.purchaseHandler.trackPaywallClose()
            self.exitOfferPresenter.finishPaywallPresentation(for: presentationID)
            self.onDismiss?()
            return
        }

        self.purchaseHandler.trackPaywallClose()

        // Present the exit offer if one is available; otherwise dismiss normally.
        if !self.exitOfferPresenter.presentIfAvailable() {
            self.exitOfferPresenter.finishPaywallPresentation(for: presentationID)
            self.onDismiss?()
        }
    }

    private func exitOfferPaywallView(for offering: Offering) -> some View {
        self.exitOfferPresenter.paywallView(isExitOffer: true, configuration: .init(
            content: .offering(offering),
            fonts: self.fontProvider,
            displayCloseButton: true,
            introEligibility: self.introEligibility,
            purchaseHandler: self.purchaseHandler,
            promoOfferCache: self.promoOfferCacheOwner.cache
        ))
        .customPaywallVariables(self.customPaywallVariables)
        #if !os(tvOS)
        .environment(\.nativePaywallNavigationContext, .standalone)
        #endif
        .environment(\.workflowCompletedInSessionBinding, self.$workflowCompletedInSession)
        .onPurchaseStarted {
            self.purchaseStarted?($0)
        }
        .onPurchaseCompleted { customerInfo in
            self.markWorkflowCompletedInSession()
            self.purchaseCompleted?(customerInfo)
            // Always close on successful purchase - shouldDisplay drives when to show, not when to close
            self.exitOfferPresenter.dismissPresentedExitOffer()
        }
        .onPurchaseCancelled {
            self.purchaseCancelled?()
        }
        .onRestoreStarted {
            self.restoreStarted?()
        }
        .onRestoreCompleted { customerInfo in
            self.restoreCompleted?(customerInfo)
        }
        .onPreferenceChange(RestoredCustomerInfoPreferenceKey.self, perform: self.handleExitOfferRestoreResult)
        .onPurchaseFailure {
            self.purchaseFailure?($0)
        }
        .onRestoreFailure {
            self.restoreFailure?($0)
        }
        .onWebCheckoutOpened {
            self.webCheckoutOpened?()
        }
        .onURLOpened { url in
            self.urlOpened?(url)
        }
        .paywallEventHandlers(interaction: self.onInteraction, flowEvent: self.onFlowEvent)
        .interactiveDismissDisabled(self.purchaseHandler.actionInProgress)
    }

}
// swiftlint:enable type_body_length

// MARK: - PresentingPaywallBindingModifier

/// A ViewModifier that presents a paywall based on a binding to an Offering.
/// Supports exit offers on dismissal.
///
/// Unlike `PresentingPaywallModifier`, this modifier does not have a `shouldDisplay` function.
/// The caller controls presentation via the binding and is responsible for dismissing when appropriate.
/// If `shouldDisplay` logic were added, it would be used:
/// 1. Before presenting the exit offer (skip if user already has entitlement)
/// 2. After restore in both paywalls (dismiss if entitlement was granted)
/// 3. After purchase in both paywalls (dismiss if entitlement was granted)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
private struct PresentingPaywallBindingModifier: ViewModifier {

    @Environment(\.customPaywallVariables) private var customPaywallVariables

    @Binding var offering: Offering?

    var presentationMode: PaywallPresentationMode
    var fontProvider: PaywallFontProvider

    var purchaseStarted: PurchaseOfPackageStartedHandler?
    var purchaseCompleted: PurchaseOrRestoreCompletedHandler?
    var purchaseCancelled: PurchaseCancelledHandler?
    var restoreStarted: RestoreStartedHandler?
    var restoreCompleted: PurchaseOrRestoreCompletedHandler?
    var purchaseFailure: PurchaseFailureHandler?
    var restoreFailure: PurchaseFailureHandler?
    var onDismiss: (() -> Void)?
    var webCheckoutOpened: WebCheckoutOpenedHandler?
    var urlOpened: URLOpenedHandler?
    var onInteraction: PaywallInteractionHandler?
    var onFlowEvent: FlowEventHandler?

    /// Owns the exit-offer lifecycle (sourcing + presentation state + transitions).
    @StateObject
    private var exitOfferPresenter: ExitOfferPresenter

    /// Set when a workflow completes through purchase or restore-driven dismissal.
    /// Regular paywalls ignore this environment value; only `WorkflowPaywallView` consumes it.
    @State
    private var workflowCompletedInSession = false

    @StateObject
    private var purchaseHandler: PurchaseHandler

    @State
    private var promoOfferCacheOwner: PromoOfferCacheOwner

    init(
        offering: Binding<Offering?>,
        myAppPurchaseLogic: MyAppPurchaseLogic?,
        presentationMode: PaywallPresentationMode,
        fontProvider: PaywallFontProvider,
        purchaseStarted: PurchaseOfPackageStartedHandler?,
        purchaseCompleted: PurchaseOrRestoreCompletedHandler?,
        purchaseCancelled: PurchaseCancelledHandler?,
        restoreStarted: RestoreStartedHandler?,
        restoreCompleted: PurchaseOrRestoreCompletedHandler?,
        purchaseFailure: PurchaseFailureHandler?,
        restoreFailure: PurchaseFailureHandler?,
        onDismiss: (() -> Void)?,
        webCheckoutOpened: WebCheckoutOpenedHandler?,
        urlOpened: URLOpenedHandler?,
        onInteraction: PaywallInteractionHandler?,
        onFlowEvent: FlowEventHandler?
    ) {
        self._offering = offering
        self.presentationMode = presentationMode
        self.fontProvider = fontProvider
        self.purchaseStarted = purchaseStarted
        self.purchaseCompleted = purchaseCompleted
        self.purchaseCancelled = purchaseCancelled
        self.restoreStarted = restoreStarted
        self.restoreCompleted = restoreCompleted
        self.purchaseFailure = purchaseFailure
        self.restoreFailure = restoreFailure
        self.onDismiss = onDismiss
        self.webCheckoutOpened = webCheckoutOpened
        self.urlOpened = urlOpened
        self.onInteraction = onInteraction
        self.onFlowEvent = onFlowEvent
        let handler = PurchaseHandler.default(myAppPurchaseLogic: myAppPurchaseLogic)
        self._purchaseHandler = .init(wrappedValue: handler)
        self._exitOfferPresenter = .init(wrappedValue: ExitOfferPresenter(purchaseHandler: handler))
        self._promoOfferCacheOwner = .init(wrappedValue:
            PromoOfferCacheOwner(
                cache: PaywallPromoOfferCache(
                    subscriptionHistoryTracker: handler.subscriptionHistoryTracker
                )
            )
        )
    }

    func body(content: Content) -> some View {
        Group {
            switch presentationMode {
            case .sheet:
                content
                    .sheet(item: self.$offering, onDismiss: self.handleMainPaywallDismiss) { offering in
                        self.paywallView(for: offering)
                        #if targetEnvironment(macCatalyst) || os(macOS)
                            .frame(minHeight: 667)
                        #endif
                    }
            #if !os(macOS)
            case .fullScreen:
                content
                    .fullScreenCover(item: self.$offering, onDismiss: self.handleMainPaywallDismiss) { offering in
                        self.paywallView(for: offering)
                    }
            #endif
            }
        }
        .exitOfferSheet(
            presenter: self.exitOfferPresenter,
            presentationMode: self.presentationMode,
            onDismiss: self.onDismiss
        ) { exitOffering in
            self.exitOfferPaywallView(for: exitOffering)
        }
    }

    private func paywallView(for offering: Offering) -> some View {
        self.exitOfferPresenter.paywallView(isExitOffer: false, configuration: .init(
            content: .offering(offering),
            fonts: self.fontProvider,
            displayCloseButton: true,
            purchaseHandler: self.purchaseHandler,
            promoOfferCache: self.promoOfferCacheOwner.cache
        ))
        #if !os(tvOS)
        .environment(\.nativePaywallNavigationContext, .standalone)
        #endif
        .environment(\.workflowCompletedInSessionBinding, self.$workflowCompletedInSession)
        .onAppear(perform: self.resetWorkflowCompletedInSession)
        .onPurchaseStarted {
            self.purchaseStarted?($0)
        }
        .onPurchaseCompleted { customerInfo in
            self.markWorkflowCompletedInSession()
            self.purchaseCompleted?(customerInfo)
            // Always close on successful purchase
            self.offering = nil
        }
        .onPurchaseCancelled {
            self.purchaseCancelled?()
        }
        .onRestoreStarted {
            self.restoreStarted?()
        }
        .onRestoreCompleted { customerInfo in
            self.restoreCompleted?(customerInfo)
        }
        .onPreferenceChange(RestoredCustomerInfoPreferenceKey.self, perform: self.handleMainPaywallRestoreResult)
        .onPurchaseFailure {
            self.purchaseFailure?($0)
        }
        .onRestoreFailure {
            self.restoreFailure?($0)
        }
        .onWebCheckoutOpened {
            self.webCheckoutOpened?()
        }
        .onURLOpened { url in
            self.urlOpened?(url)
        }
        .paywallEventHandlers(interaction: self.onInteraction, flowEvent: self.onFlowEvent)
        .interactiveDismissDisabled(self.purchaseHandler.actionInProgress)
        .workflowExitOfferSource(presenter: self.exitOfferPresenter) {
            offering
        }
    }

    private func exitOfferPaywallView(for offering: Offering) -> some View {
        self.exitOfferPresenter.paywallView(isExitOffer: true, configuration: .init(
            content: .offering(offering),
            fonts: self.fontProvider,
            displayCloseButton: true,
            purchaseHandler: self.purchaseHandler,
            promoOfferCache: self.promoOfferCacheOwner.cache
        ))
        .customPaywallVariables(self.customPaywallVariables)
        #if !os(tvOS)
        .environment(\.nativePaywallNavigationContext, .standalone)
        #endif
        .environment(\.workflowCompletedInSessionBinding, self.$workflowCompletedInSession)
        .onPurchaseStarted {
            self.purchaseStarted?($0)
        }
        .onPurchaseCompleted { customerInfo in
            self.markWorkflowCompletedInSession()
            self.purchaseCompleted?(customerInfo)
            // Always close on successful purchase
            self.exitOfferPresenter.dismissPresentedExitOffer()
        }
        .onPurchaseCancelled {
            self.purchaseCancelled?()
        }
        .onRestoreStarted {
            self.restoreStarted?()
        }
        .onRestoreCompleted { customerInfo in
            self.restoreCompleted?(customerInfo)
        }
        .onPreferenceChange(RestoredCustomerInfoPreferenceKey.self, perform: self.handleExitOfferRestoreResult)
        .onPurchaseFailure {
            self.purchaseFailure?($0)
        }
        .onRestoreFailure {
            self.restoreFailure?($0)
        }
        .onWebCheckoutOpened {
            self.webCheckoutOpened?()
        }
        .onURLOpened { url in
            self.urlOpened?(url)
        }
        .paywallEventHandlers(interaction: self.onInteraction, flowEvent: self.onFlowEvent)
        .interactiveDismissDisabled(self.purchaseHandler.actionInProgress)
    }

    private func resetWorkflowCompletedInSession() {
        self.workflowCompletedInSession = false
        self.exitOfferPresenter.beginMainPaywallPresentation()
    }

    private func markWorkflowCompletedInSession() {
        self.workflowCompletedInSession = true
        self.purchaseHandler.markPaywallCompleted()
    }

    private func handleMainPaywallRestoreResult(_ result: PurchaseHandler.RestoreResult?) {
        guard let result, result.success else { return }

        // Close on successful restore.
        self.markWorkflowCompletedInSession()
        self.offering = nil
    }

    private func handleExitOfferRestoreResult(_ result: PurchaseHandler.RestoreResult?) {
        guard let result, result.success else { return }

        // Close on successful restore.
        self.markWorkflowCompletedInSession()
        self.exitOfferPresenter.dismissPresentedExitOffer()
    }

    /// Handles dismissal of the main paywall, checking for exit offers.
    ///
    /// We check `purchaseHandler.hasPurchasedInSession` instead of fetching `CustomerInfo` because:
    /// - `sessionPurchaseResult` is set immediately when purchase completes, with no timing issues
    /// - Fetching `CustomerInfo` may return cached data that hasn't been updated yet
    private func handleMainPaywallDismiss() {
        // Read the ID here instead of capturing it in `body`: SwiftUI calls the `onDismiss` it received when it
        // presented the paywall, and `onAppear` renews the ID after that.
        let presentationID = self.exitOfferPresenter.workflowPresentationID
        // Prevent double processing
        guard !self.exitOfferPresenter.isPresentingExitOffer else { return }

        guard !self.purchaseHandler.hasPurchasedInSession else {
            self.purchaseHandler.trackPaywallClose()
            self.exitOfferPresenter.finishPaywallPresentation(for: presentationID)
            self.onDismiss?()
            return
        }

        // Don't show exit offer if main paywall is still showing
        guard self.offering == nil else {
            self.onDismiss?()
            return
        }

        self.purchaseHandler.trackPaywallClose()

        // Present the exit offer if one is available; otherwise dismiss normally.
        if !self.exitOfferPresenter.presentIfAvailable() {
            self.exitOfferPresenter.finishPaywallPresentation(for: presentationID)
            self.onDismiss?()
        }
    }

}

/// A stateful wrapper around the offer cache that has no published properties
/// so that we can initialize the offer cache once as a StateObject
/// without notifying the PresentPaywallViewModifier — therefore preventing an entire paywall redraw.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
/// Holds a `PaywallPromoOfferCache` with a stable, create-once lifetime when stored as a
/// `@StateObject`, while exposing it as a plain `let` and publishing nothing of its own.
/// This lets an owning view keep a single shared cache alive without re-rendering on the
/// cache's `@Published` changes (the view only forwards the cache to its children).
internal final class PromoOfferCacheOwner: ObservableObject {
    let cache: PaywallPromoOfferCache
    init(cache: PaywallPromoOfferCache) {
        self.cache = cache
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension View {

    func paywallEventHandlers(
        interaction: PaywallInteractionHandler?,
        flowEvent: FlowEventHandler?
    ) -> some View {
        self
            .onPaywallInteraction(ifSet: interaction)
            .onFlowEvent(ifSet: flowEvent)
    }

}

#endif
