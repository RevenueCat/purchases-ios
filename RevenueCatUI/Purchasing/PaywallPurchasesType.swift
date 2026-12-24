//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallPurchasesType.swift
//
//  Created by Nacho Soto on 9/12/23.

@_spi(Internal) import RevenueCat

/// A simplified protocol for the subset of `PurchasesType` needed for `RevenueCatUI`.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
protocol PaywallPurchasesType: Sendable {

    var appUserID: String { get }

    var purchasesAreCompletedBy: PurchasesAreCompletedBy { get }

    /// Returns the preferred locales, including the locale override if set.
    var preferredLocales: [String] { get }

    /// Whether the SDK is running in UI preview mode.
    var isUIPreviewMode: Bool { get }

    /// `preferredLocales` will always include the preferred locale override if set, so this
    /// property is only useful for reading the override value.
    var preferredLocaleOverride: String? { get }

    /// Whether remote config (and, with it, paywall workflows) is enabled.
    var remoteConfigEnabled: Bool { get }

    /// Returns a tracker of user's subscription history
    var subscriptionHistoryTracker: SubscriptionHistoryTracker { get }

    @Sendable
    func offerings() async throws -> Offerings

    var cachedOfferings: Offerings? { get }

    var configuredStoreEnvironment: ConfiguredStoreEnvironment { get }

#if !os(tvOS)
    @Sendable
    func workflowIDForPresentation(offeringID: String) async throws -> String

    @Sendable
    func workflow(forWorkflowIdentifier workflowID: String) async throws -> WorkflowDataResult

    func cachedWorkflow(forOfferingIdentifier offeringID: String) -> WorkflowDataResult?
#endif

    @Sendable
    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?
    ) async throws -> PurchaseResultData

    @Sendable
    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?,
        onStoreKit2UserCancelled: (@MainActor @Sendable () -> Void)?
    ) async throws -> PurchaseResultData

    /// Only to be called when the customer has deliberately asked to buy: Apple's disclosure notice is shown
    /// and an external purchase token may be minted, which Apple expects a report for.
    @Sendable
    func startHostedCheckout(package: Package,
                             paywallEvent: PaywallEvent?,
                             previousSession: HostedCheckoutSession?) async -> HostedCheckoutStartResult

    /// Whether web purchase links opened in the browser go through Apple's external purchase flow first.
    var useExternalPurchaseCustomLinks: Bool { get }

    /// Only to be called when the customer has deliberately asked to buy: Apple's disclosure notice is shown
    /// and an external purchase token may be minted, which Apple expects a report for.
    @Sendable
    func prepareExternalPurchaseLink() async -> ExternalPurchaseLinkResult

    @Sendable
    func pollHostedCheckout(sessionID: HostedCheckoutSessionID) async -> (result: HostedCheckoutPollResult,
                                                                          customerInfo: CustomerInfo?)

    @Sendable
    func restorePurchases() async throws -> CustomerInfo

    @Sendable
    func customerInfo() async throws -> CustomerInfo

    @Sendable
    func track(paywallEvent: PaywallEvent) async

    @Sendable
    func track(workflowEvent: WorkflowEvent) async

    @Sendable
    func cachePurchaseData(
        presentedOfferingContext: PresentedOfferingContext,
        paywallEvent: PaywallEvent?,
        productIdentifier: String
    )

    @Sendable
    func clearCachedPurchaseData(productIdentifier: String)

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func invalidateCustomerInfoCache()
#endif

#if !os(tvOS)

    @Sendable
    func failedToLoadFontWithConfig(_ fontConfig: UIConfig.FontsConfig)

#endif

}

extension Purchases: PaywallPurchasesType {}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallPurchasesType {

    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?,
        onStoreKit2UserCancelled: (@MainActor @Sendable () -> Void)?
    ) async throws -> PurchaseResultData {
        return try await self.purchase(
            package: package,
            promotionalOffer: promotionalOffer,
            paywallEvent: paywallEvent,
            presentationContext: presentationContext
        )
    }

}
