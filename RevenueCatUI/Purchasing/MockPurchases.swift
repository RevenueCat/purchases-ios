//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockPurchasesType.swift
//
//  Created by Nacho Soto on 9/12/23.

@_spi(Internal) import RevenueCat

#if DEBUG

/// An implementation of `PaywallPurchasesType` that allows creating custom blocks.
/// `Sendable` is unchecked: DEBUG-only mock with mutable test state; used from tests / main actor.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class MockPurchases: PaywallPurchasesType, @unchecked Sendable {

    typealias CustomerInfoBlock = @Sendable () async throws -> CustomerInfo
    typealias PurchaseBlock = @Sendable (Package, PromotionalOffer?, PaywallEvent?) async throws -> PurchaseResultData
    typealias ContextAwarePurchaseBlock = @Sendable (
        Package,
        PromotionalOffer?,
        PaywallEvent?,
        PresentationContext?,
        (@MainActor @Sendable () -> Void)?
    ) async throws -> PurchaseResultData
    typealias RestoreBlock = @Sendable () async throws -> CustomerInfo
    typealias TrackEventBlock = @Sendable (PaywallEvent) async -> Void

    private let customerInfoBlock: CustomerInfoBlock
    private let purchaseBlock: ContextAwarePurchaseBlock
    private let restoreBlock: RestoreBlock
    private let trackEventBlock: TrackEventBlock
    private let _purchasesAreCompletedBy: PurchasesAreCompletedBy
    let preferredLocales: [String]
    let preferredLocaleOverride: String?
    var appUserID: String { self.appUserIDProvider() }
    var appUserIDProvider: @Sendable () -> String = { "" }
    var isUIPreviewMode = false
    var remoteConfigEnabled = false

    let configuredStoreEnvironment = ConfiguredStoreEnvironment(
        apiKey: "test_",
        storeFrontCountryCode: nil
    )

    var purchasesAreCompletedBy: PurchasesAreCompletedBy {
        get { return _purchasesAreCompletedBy }
        set { _ = newValue }
    }

    var cachedOfferings: Offerings?

#if !os(tvOS)
    var workflowIDBlock: ((String) async throws -> String)?
    var workflowBlock: ((String) async throws -> WorkflowDataResult)?
    var cachedWorkflowBlock: ((String) -> WorkflowDataResult?)?

    func workflowIDForPresentation(offeringID: String) async throws -> String {
        guard let block = self.workflowIDBlock else { throw ErrorCode.configurationError }
        return try await block(offeringID)
    }

    func workflow(forWorkflowIdentifier workflowID: String) async throws -> WorkflowDataResult {
        guard let block = self.workflowBlock else { throw ErrorCode.configurationError }
        return try await block(workflowID)
    }

    func cachedWorkflow(forOfferingIdentifier offeringID: String) -> WorkflowDataResult? {
        return self.cachedWorkflowBlock?(offeringID)
    }
#endif

    var offeringsBlock: (() async throws -> Offerings)?

    func offerings() async throws -> Offerings {
        guard let block = offeringsBlock else { throw ErrorCode.configurationError }
        return try await block()
    }

    let subscriptionHistoryTracker = SubscriptionHistoryTracker()

    convenience init(
        purchasesAreCompletedBy: PurchasesAreCompletedBy = .revenueCat,
        preferredLocales: [String] = ["en_US"],
        preferredLocaleOverride: String? = nil,
        purchase: @escaping PurchaseBlock,
        restorePurchases: @escaping RestoreBlock,
        trackEvent: @escaping TrackEventBlock,
        customerInfo: @escaping CustomerInfoBlock
    ) {
        self.init(
            purchasesAreCompletedBy: purchasesAreCompletedBy,
            preferredLocales: preferredLocales,
            preferredLocaleOverride: preferredLocaleOverride,
            purchaseWithContext: { package, promotionalOffer, paywallEvent, _, _ in
                try await purchase(package, promotionalOffer, paywallEvent)
            },
            restorePurchases: restorePurchases,
            trackEvent: trackEvent,
            customerInfo: customerInfo
        )
    }

    init(
        purchasesAreCompletedBy: PurchasesAreCompletedBy,
        preferredLocales: [String],
        preferredLocaleOverride: String?,
        purchaseWithContext: @escaping ContextAwarePurchaseBlock,
        restorePurchases: @escaping RestoreBlock,
        trackEvent: @escaping TrackEventBlock,
        customerInfo: @escaping CustomerInfoBlock
    ) {
        self.purchaseBlock = purchaseWithContext
        self.restoreBlock = restorePurchases
        self.trackEventBlock = trackEvent
        self.customerInfoBlock = customerInfo
        self._purchasesAreCompletedBy = purchasesAreCompletedBy
        self.preferredLocales = preferredLocales
        self.preferredLocaleOverride = preferredLocaleOverride
    }

    func customerInfo() async throws -> RevenueCat.CustomerInfo {
        return try await self.customerInfoBlock()
    }

    private(set) var lastPurchasePaywallEvent: PaywallEvent?
    private(set) var lastPresentationContext: PresentationContext?

    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?
    ) async throws -> PurchaseResultData {
        return try await self.purchase(
            package: package,
            promotionalOffer: promotionalOffer,
            paywallEvent: paywallEvent,
            presentationContext: presentationContext,
            onStoreKit2UserCancelled: nil
        )
    }

    func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?,
        onStoreKit2UserCancelled: (@MainActor @Sendable () -> Void)?
    ) async throws -> PurchaseResultData {
        self.lastPurchasePaywallEvent = paywallEvent
        self.lastPresentationContext = presentationContext
        return try await self.purchaseBlock(
            package, promotionalOffer, paywallEvent, presentationContext, onStoreKit2UserCancelled
        )
    }

    var hostedCheckoutBlock: (
        @Sendable (Package, PaywallEvent?, HostedCheckoutSession?) async -> HostedCheckoutStartResult
    )?
    private(set) var lastHostedCheckoutPaywallEvent: PaywallEvent?

    func startHostedCheckout(package: Package,
                             paywallEvent: PaywallEvent?,
                             previousSession: HostedCheckoutSession?) async -> HostedCheckoutStartResult {
        self.lastHostedCheckoutPaywallEvent = paywallEvent

        guard let block = self.hostedCheckoutBlock else { return .failed }

        return await block(package, paywallEvent, previousSession)
    }

    var hostedCheckoutPollBlock: (@Sendable (HostedCheckoutSessionID) async -> HostedCheckoutPollResult)?

    /// Like the SDK, returns the `CustomerInfo` only for a product the customer owns, and none when it cannot be
    /// fetched.
    func pollHostedCheckout(sessionID: HostedCheckoutSessionID) async -> (result: HostedCheckoutPollResult,
                                                                          customerInfo: CustomerInfo?) {
        guard let block = self.hostedCheckoutPollBlock else { return (.undetermined, nil) }

        let result = await block(sessionID)
        switch result {
        case .succeeded, .alreadyPurchased:
            return (result, try? await self.customerInfo())
        case .failed, .undetermined:
            return (result, nil)
        }
    }

    var useExternalPurchaseCustomLinks = false
    var externalPurchaseLinkBlock: (@Sendable () async -> ExternalPurchaseLinkResult)?

    func prepareExternalPurchaseLink() async -> ExternalPurchaseLinkResult {
        guard let block = self.externalPurchaseLinkBlock else { return .proceed(externalPurchaseTokenID: nil) }

        return await block()
    }

    func restorePurchases() async throws -> CustomerInfo {
        return try await self.restoreBlock()
    }

    func track(paywallEvent: PaywallEvent) async {
        await self.trackEventBlock(paywallEvent)
    }

    var trackWorkflowEventBlock: (@Sendable (WorkflowEvent) async -> Void)?

    func track(workflowEvent: WorkflowEvent) async {
        await self.trackWorkflowEventBlock?(workflowEvent)
    }

    struct CachedPurchaseData {
        let presentedOfferingContext: PresentedOfferingContext
        let paywallEvent: PaywallEvent?
    }

    private(set) var cachedPurchaseDataByProductID: [String: CachedPurchaseData] = [:]
    private(set) var clearedProductIDs: [String] = []

    func cachePurchaseData(
        presentedOfferingContext: PresentedOfferingContext,
        paywallEvent: PaywallEvent?,
        productIdentifier: String
    ) {
        self.cachedPurchaseDataByProductID[productIdentifier] = CachedPurchaseData(
            presentedOfferingContext: presentedOfferingContext,
            paywallEvent: paywallEvent
        )
    }

    func clearCachedPurchaseData(productIdentifier: String) {
        self.cachedPurchaseDataByProductID.removeValue(forKey: productIdentifier)
        self.clearedProductIDs.append(productIdentifier)
    }

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func invalidateCustomerInfoCache() {
        // No-op, this is a mock implementation.
    }
#endif

#if !os(tvOS)

    func failedToLoadFontWithConfig(_ fontConfig: UIConfig.FontsConfig) {
        // No-op, this is a mock implementation.
    }

#endif

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallPurchasesType {

    /// Creates a copy of this `PaywallPurchasesType` wrapping `purchase` and `restore`.
    func map(
        purchase: @escaping (@escaping MockPurchases.PurchaseBlock) -> MockPurchases.PurchaseBlock,
        restore: @escaping (@escaping MockPurchases.RestoreBlock) -> MockPurchases.RestoreBlock
    ) -> PaywallPurchasesType {
        let mapped = MockPurchases(
            purchasesAreCompletedBy: self.purchasesAreCompletedBy,
            preferredLocales: self.preferredLocales,
            preferredLocaleOverride: self.preferredLocaleOverride,
            purchaseWithContext: { package, promotionalOffer, paywallEvent, context, onStoreKit2UserCancelled in
                try await purchase({ pkg, offer, event in
                    try await self.purchase(
                        package: pkg,
                        promotionalOffer: offer,
                        paywallEvent: event,
                        presentationContext: context,
                        onStoreKit2UserCancelled: onStoreKit2UserCancelled
                    )
                })(package, promotionalOffer, paywallEvent)
            },
            restorePurchases: { try await restore(self.restorePurchases)() },
            trackEvent: { event in await self.track(paywallEvent: event) },
            customerInfo: { try await self.customerInfo() }
        )

        mapped.appUserIDProvider = { self.appUserID }
        mapped.cachedOfferings = self.cachedOfferings
        mapped.offeringsBlock = { try await self.offerings() }
        mapped.isUIPreviewMode = self.isUIPreviewMode
        mapped.remoteConfigEnabled = self.remoteConfigEnabled
        mapped.hostedCheckoutBlock = {
            await self.startHostedCheckout(package: $0, paywallEvent: $1, previousSession: $2)
        }
        mapped.hostedCheckoutPollBlock = { await self.pollHostedCheckout(sessionID: $0).result }
        mapped.useExternalPurchaseCustomLinks = self.useExternalPurchaseCustomLinks
        mapped.externalPurchaseLinkBlock = { await self.prepareExternalPurchaseLink() }
        #if !os(tvOS)
        mapped.workflowIDBlock = { try await self.workflowIDForPresentation(offeringID: $0) }
        mapped.workflowBlock = { try await self.workflow(forWorkflowIdentifier: $0) }
        mapped.cachedWorkflowBlock = { self.cachedWorkflow(forOfferingIdentifier: $0) }
        mapped.trackWorkflowEventBlock = { await self.track(workflowEvent: $0) }
        #endif

        return mapped
    }

    /// Creates a copy of this `PaywallPurchasesType` wrapping `trackEvent`.
    func map(
        trackEvent: @escaping (@escaping MockPurchases.TrackEventBlock) -> MockPurchases.TrackEventBlock
    ) -> PaywallPurchasesType {
        let mapped = MockPurchases(
            purchasesAreCompletedBy: self.purchasesAreCompletedBy,
            preferredLocales: self.preferredLocales,
            preferredLocaleOverride: self.preferredLocaleOverride,
            purchaseWithContext: { package, promotionalOffer, paywallEvent, context, onStoreKit2UserCancelled in
                try await self.purchase(
                    package: package,
                    promotionalOffer: promotionalOffer,
                    paywallEvent: paywallEvent,
                    presentationContext: context,
                    onStoreKit2UserCancelled: onStoreKit2UserCancelled
                )
            },
            restorePurchases: { try await self.restorePurchases() },
            trackEvent: { event in await trackEvent(self.track(paywallEvent:))(event) },
            customerInfo: { try await self.customerInfo() }
        )

        mapped.appUserIDProvider = { self.appUserID }
        mapped.cachedOfferings = self.cachedOfferings
        mapped.offeringsBlock = { try await self.offerings() }
        mapped.isUIPreviewMode = self.isUIPreviewMode
        mapped.remoteConfigEnabled = self.remoteConfigEnabled
        mapped.hostedCheckoutBlock = {
            await self.startHostedCheckout(package: $0, paywallEvent: $1, previousSession: $2)
        }
        mapped.hostedCheckoutPollBlock = { await self.pollHostedCheckout(sessionID: $0).result }
        mapped.useExternalPurchaseCustomLinks = self.useExternalPurchaseCustomLinks
        mapped.externalPurchaseLinkBlock = { await self.prepareExternalPurchaseLink() }
        #if !os(tvOS)
        mapped.workflowIDBlock = { try await self.workflowIDForPresentation(offeringID: $0) }
        mapped.workflowBlock = { try await self.workflow(forWorkflowIdentifier: $0) }
        mapped.cachedWorkflowBlock = { self.cachedWorkflow(forOfferingIdentifier: $0) }
        mapped.trackWorkflowEventBlock = { await self.track(workflowEvent: $0) }
        #endif

        return mapped
    }

}

#endif
