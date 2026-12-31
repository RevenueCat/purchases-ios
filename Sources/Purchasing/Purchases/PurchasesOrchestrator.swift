//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesOrchestrator.swift
//
//  Created by Andrés Boedo on 10/8/21.

import Foundation
import StoreKit

@objc protocol PurchasesOrchestratorDelegate {

    func readyForPromotedProduct(_ product: StoreProduct,
                                 purchase startPurchase: @escaping StartPurchaseBlock)

    @available(iOS 13.4, macCatalyst 13.4, *)
    @available(macOS, unavailable)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    var shouldShowPriceConsent: Bool { get }

}

// swiftlint:disable file_length type_body_length function_body_length
final class PurchasesOrchestrator {

    typealias StoreKit2CancellationHandler = @MainActor @Sendable () -> Void

    var finishTransactions: Bool { self.systemInfo.finishTransactions }
    var observerMode: Bool { self.systemInfo.observerMode }

    var allowSharingAppStoreAccount: Bool {
        get { self._allowSharingAppStoreAccount.value ?? self.currentUserProvider.currentUserIsAnonymous }
        set { self._allowSharingAppStoreAccount.set(newValue) }
    }

    /// - Note: this is not thread-safe
    @objc weak var delegate: PurchasesOrchestratorDelegate?

    private let _allowSharingAppStoreAccount: Atomic<Bool?> = nil
    private let cachedPurchaseContextByProductID: Atomic<[String: CachedPurchaseContext]> = .init([:])
    private let purchaseCompleteCallbacksByProductID: Atomic<[String: PurchaseCompletedBlock]> = .init([:])
    private let inFlightPurchasesByProductID: Atomic<[String: DeferredTask<PurchaseResultData>]> = .init([:])
    private let isSyncingCachedTransactionMetadata: Atomic<Bool> = .init(false)

    private var appUserID: String { self.currentUserProvider.currentAppUserID }
    /// Refreshes the cached ATT consent status and returns all unsynced subscriber attributes.
    private func refreshATTStatusAndGetUnsyncedAttributes() -> SubscriberAttribute.Dictionary {
        let appUserID = self.appUserID
        self.attribution.setATTConsentStatus(forAppUserID: appUserID)
        return self.attribution.unsyncedAttributesByKey(appUserID: appUserID)
    }

    private let productsManager: ProductsManagerType
    private let paymentQueueWrapper: EitherPaymentQueueWrapper
    private let simulatedStorePurchaseHandler: SimulatedStorePurchaseHandlerType
    private let systemInfo: SystemInfo
    private let attribution: Attribution
    private let operationDispatcher: OperationDispatcher
    private let receiptFetcher: ReceiptFetcher
    private let receiptParser: PurchasesReceiptParser
    private let transactionFetcher: StoreKit2TransactionFetcherType
    private let customerInfoManager: CustomerInfoManager
    private let backend: Backend
    private let transactionPoster: TransactionPosterType
    private let currentUserProvider: CurrentUserProvider
    private let transactionsManager: TransactionsManager
    private let deviceCache: DeviceCache
    private let offeringsManager: OfferingsManager
    private let manageSubscriptionsHelper: ManageSubscriptionsHelper
    private let beginRefundRequestHelper: BeginRefundRequestHelper
    private let storeMessagesHelper: StoreMessagesHelperType?
    private let winBackOfferEligibilityCalculator: WinBackOfferEligibilityCalculatorType?
    private let eventsManager: EventsManagerType?
    private let webPurchaseRedemptionHelper: WebPurchaseRedemptionHelperType
    private let dateProvider: DateProvider
    private let checkpointsManager = Atomic<AnyObject?>(nil)
    let checkpointResolver: CheckpointWorkflowResolver
    private let storeKit2ProductPurchaser: StoreKit2ProductPurchaserType
    private let purchaseParamsValidator: PurchaseParamsValidator

    let notificationCenter: NotificationCenter

    // Can't have these properties with `@available`.
    // swiftlint:disable identifier_name
    var _storeKit2TransactionListener: Closable?
    var _storeKit2PurchaseIntentListener: Closable?
    var _storeKit2StorefrontListener: Closable?
    var _diagnosticsSynchronizer: Any?
    var _diagnosticsTracker: Any?
    var _storeKit2ObserverModePurchaseDetector: Any?
    // swiftlint:enable identifier_name

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    var storeKit2TransactionListener: StoreKit2TransactionListenerType {
        // swiftlint:disable:next force_cast force_unwrapping
        return self._storeKit2TransactionListener! as! StoreKit2TransactionListenerType
    }

    @available(iOS 16.4, macOS 14.4, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    var storeKit2PurchaseIntentListener: StoreKit2PurchaseIntentListenerType {
        // swiftlint:disable:next force_cast force_unwrapping
        return self._storeKit2PurchaseIntentListener! as! StoreKit2PurchaseIntentListenerType
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    var storeKit2StorefrontListener: StoreKit2StorefrontListener {
        // swiftlint:disable:next force_cast force_unwrapping
        return self._storeKit2StorefrontListener! as! StoreKit2StorefrontListener
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    var diagnosticsSynchronizer: DiagnosticsSynchronizerType? {
        return self._diagnosticsSynchronizer as? DiagnosticsSynchronizerType
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    var diagnosticsTracker: DiagnosticsTrackerType? {
        return self._diagnosticsTracker as? DiagnosticsTrackerType
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    var storeKit2ObserverModePurchaseDetector: StoreKit2ObserverModePurchaseDetectorType? {
        return self._storeKit2ObserverModePurchaseDetector as? StoreKit2ObserverModePurchaseDetectorType
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    // swiftlint:disable:next function_body_length
    convenience init(productsManager: ProductsManagerType,
                     paymentQueueWrapper: EitherPaymentQueueWrapper,
                     simulatedStorePurchaseHandler: SimulatedStorePurchaseHandlerType,
                     systemInfo: SystemInfo,
                     subscriberAttributes: Attribution,
                     operationDispatcher: OperationDispatcher,
                     receiptFetcher: ReceiptFetcher,
                     receiptParser: PurchasesReceiptParser,
                     transactionFetcher: StoreKit2TransactionFetcherType,
                     customerInfoManager: CustomerInfoManager,
                     backend: Backend,
                     transactionPoster: TransactionPoster,
                     currentUserProvider: CurrentUserProvider,
                     transactionsManager: TransactionsManager,
                     deviceCache: DeviceCache,
                     offeringsManager: OfferingsManager,
                     manageSubscriptionsHelper: ManageSubscriptionsHelper,
                     beginRefundRequestHelper: BeginRefundRequestHelper,
                     storeKit2TransactionListener: StoreKit2TransactionListenerType,
                     storeKit2StorefrontListener: StoreKit2StorefrontListener,
                     storeKit2ObserverModePurchaseDetector: StoreKit2ObserverModePurchaseDetectorType,
                     storeKit2ProductPurchaser: StoreKit2ProductPurchaserType,
                     storeMessagesHelper: StoreMessagesHelperType?,
                     diagnosticsSynchronizer: DiagnosticsSynchronizerType?,
                     diagnosticsTracker: DiagnosticsTrackerType?,
                     winBackOfferEligibilityCalculator: WinBackOfferEligibilityCalculatorType?,
                     eventsManager: EventsManagerType?,
                     webPurchaseRedemptionHelper: WebPurchaseRedemptionHelperType,
                     checkpointResolver: CheckpointWorkflowResolver = DisabledCheckpointWorkflowResolver(),
                     purchaseParamsValidator: PurchaseParamsValidator? = nil,
                     dateProvider: DateProvider = DateProvider(),
                     notificationCenter: NotificationCenter = .default
    ) {
        self.init(
            productsManager: productsManager,
            paymentQueueWrapper: paymentQueueWrapper,
            simulatedStorePurchaseHandler: simulatedStorePurchaseHandler,
            systemInfo: systemInfo,
            subscriberAttributes: subscriberAttributes,
            operationDispatcher: operationDispatcher,
            receiptFetcher: receiptFetcher,
            receiptParser: receiptParser,
            transactionFetcher: transactionFetcher,
            customerInfoManager: customerInfoManager,
            backend: backend,
            transactionPoster: transactionPoster,
            currentUserProvider: currentUserProvider,
            transactionsManager: transactionsManager,
            deviceCache: deviceCache,
            offeringsManager: offeringsManager,
            manageSubscriptionsHelper: manageSubscriptionsHelper,
            beginRefundRequestHelper: beginRefundRequestHelper,
            storeMessagesHelper: storeMessagesHelper,
            diagnosticsTracker: diagnosticsTracker,
            winBackOfferEligibilityCalculator: winBackOfferEligibilityCalculator,
            eventsManager: eventsManager,
            storeKit2ProductPurchaser: storeKit2ProductPurchaser,
            webPurchaseRedemptionHelper: webPurchaseRedemptionHelper,
            checkpointResolver: checkpointResolver,
            purchaseParamsValidator: purchaseParamsValidator,
            dateProvider: dateProvider,
            notificationCenter: notificationCenter
        )

        self._diagnosticsSynchronizer = diagnosticsSynchronizer

        self._storeKit2TransactionListener = storeKit2TransactionListener
        self._storeKit2StorefrontListener = storeKit2StorefrontListener
        self._storeKit2ObserverModePurchaseDetector = storeKit2ObserverModePurchaseDetector

        storeKit2StorefrontListener.delegate = self
        if systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable {
            storeKit2StorefrontListener.listenForStorefrontChanges()
        }

        #if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS
        if #available(iOS 16.0, *), let helper = storeMessagesHelper {
            Task {
                do {
                    try await helper.deferMessagesIfNeeded()
                } catch {
                    Logger.error(Strings.storeKit.could_not_defer_store_messages(error))
                }
            }
        }
        #endif

        Task {
            await setSK2DelegateAndStartListening()
        }

        Task {
            await syncDiagnosticsIfNeeded()
        }
    }

    init(productsManager: ProductsManagerType,
         paymentQueueWrapper: EitherPaymentQueueWrapper,
         simulatedStorePurchaseHandler: SimulatedStorePurchaseHandlerType,
         systemInfo: SystemInfo,
         subscriberAttributes: Attribution,
         operationDispatcher: OperationDispatcher,
         receiptFetcher: ReceiptFetcher,
         receiptParser: PurchasesReceiptParser,
         transactionFetcher: StoreKit2TransactionFetcherType,
         customerInfoManager: CustomerInfoManager,
         backend: Backend,
         transactionPoster: TransactionPoster,
         currentUserProvider: CurrentUserProvider,
         transactionsManager: TransactionsManager,
         deviceCache: DeviceCache,
         offeringsManager: OfferingsManager,
         manageSubscriptionsHelper: ManageSubscriptionsHelper,
         beginRefundRequestHelper: BeginRefundRequestHelper,
         storeMessagesHelper: StoreMessagesHelperType?,
         diagnosticsTracker: DiagnosticsTrackerType?,
         winBackOfferEligibilityCalculator: WinBackOfferEligibilityCalculatorType?,
         eventsManager: EventsManagerType?,
         storeKit2ProductPurchaser: StoreKit2ProductPurchaserType,
         webPurchaseRedemptionHelper: WebPurchaseRedemptionHelperType,
         checkpointResolver: CheckpointWorkflowResolver = DisabledCheckpointWorkflowResolver(),
         purchaseParamsValidator: PurchaseParamsValidator? = nil,
         dateProvider: DateProvider = DateProvider(),
         notificationCenter: NotificationCenter = .default
    ) {
        self.productsManager = productsManager
        self.paymentQueueWrapper = paymentQueueWrapper
        self.simulatedStorePurchaseHandler = simulatedStorePurchaseHandler
        self.systemInfo = systemInfo
        self.attribution = subscriberAttributes
        self.operationDispatcher = operationDispatcher
        self.receiptFetcher = receiptFetcher
        self.receiptParser = receiptParser
        self.transactionFetcher = transactionFetcher
        self.customerInfoManager = customerInfoManager
        self.backend = backend
        self.transactionPoster = transactionPoster
        self.currentUserProvider = currentUserProvider
        self.transactionsManager = transactionsManager
        self.deviceCache = deviceCache
        self.offeringsManager = offeringsManager
        self.manageSubscriptionsHelper = manageSubscriptionsHelper
        self.beginRefundRequestHelper = beginRefundRequestHelper
        self.storeMessagesHelper = storeMessagesHelper
        self._diagnosticsTracker = diagnosticsTracker
        self.winBackOfferEligibilityCalculator = winBackOfferEligibilityCalculator
        self.eventsManager = eventsManager
        self.storeKit2ProductPurchaser = storeKit2ProductPurchaser
        self.webPurchaseRedemptionHelper = webPurchaseRedemptionHelper
        self.checkpointResolver = checkpointResolver
        self.purchaseParamsValidator = purchaseParamsValidator ?? PurchaseParamsValidator(systemInfo: systemInfo)
        self.dateProvider = dateProvider
        self.notificationCenter = notificationCenter

        Logger.verbose(Strings.purchase.purchases_orchestrator_init(self))
    }

    func getOrCreateCheckpointsManager<Manager: AnyObject>(
        _ create: () -> Manager
    ) -> Manager {
        return self.checkpointsManager.modify { storedManager in
            if let existingManager = storedManager as? Manager {
                return existingManager
            }

            let newManager = create()
            storedManager = newManager
            return newManager
        }
    }

    func resolveCheckpoint(
        identifier: String,
        params: CheckpointParams,
        traceID: String
    ) async throws -> CheckpointResolution {
        // Use the time of the triggering action when supplied. Track after resolving so the hit carries the outcome.
        let date = params.triggerDate ?? self.dateProvider.now()
        let identifier = identifier.lowercased()
        guard StandardCheckpointIdentifier.isValid(identifier, type: params.checkpointType) else {
            throw ErrorUtils.configurationError(message: "Invalid checkpoint identifier for its checkpoint type.")
        }
        let expectedAppUserID = params.expectedAppUserID ?? (params.checkpointType == .standard ? self.appUserID : nil)

        let resolved = try await self.checkpointResolver.resolve(
            identifier: identifier,
            params: params,
            traceID: traceID
        )

        await self.trackCheckpointHit(
            identifier: identifier,
            date: date,
            resolved: resolved,
            checkpointType: params.checkpointType,
            expectedAppUserID: expectedAppUserID
        )

        return resolved.resolution
    }

    private func trackCheckpointHit(
        identifier: String,
        date: Date,
        resolved: ResolvedCheckpoint,
        checkpointType: CheckpointType,
        expectedAppUserID: String?
    ) async {
        guard #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *),
              let manager = self.eventsManager else { return }

        await manager.track(
            featureEvent: CheckpointEvent.hit(
                .init(identifier: identifier, date: date, resolved: resolved, checkpointType: checkpointType)
            ),
            expectedAppUserID: expectedAppUserID
        )
    }

    deinit {
        Logger.verbose(Strings.purchase.purchases_orchestrator_deinit(self))
    }

    func close() {
        self._storeKit2TransactionListener?.close()
        self._storeKit2StorefrontListener?.close()
        self._storeKit2PurchaseIntentListener?.close()
        self.checkpointResolver.close()
    }

    func redeemWebPurchase(_ webPurchaseRedemption: WebPurchaseRedemption) async -> WebPurchaseRedemptionResult {
        return await self.webPurchaseRedemptionHelper.handleRedeemWebPurchase(
            redemptionToken: webPurchaseRedemption.redemptionToken
        )
    }

    func redeemWebPurchase(
        webPurchaseRedemption: WebPurchaseRedemption,
        completion: @escaping (CustomerInfo?, PublicError?) -> Void
    ) {
        Task {
            let result = await self.redeemWebPurchase(webPurchaseRedemption)
            switch result {

            case let .success(customerInfo):
                completion(customerInfo, nil)
            case let .error(error):
                completion(nil, error)
            case .invalidToken:
                let userInfo: [String: Any] = [:]
                let error = PurchasesError(error: .invalidWebPurchaseToken, userInfo: userInfo)
                completion(nil, error.asPublicError)
            case .purchaseBelongsToOtherUser:
                let userInfo: [String: Any] = [:]
                let error = PurchasesError(error: .purchaseBelongsToOtherUser, userInfo: userInfo)
                completion(nil, error.asPublicError)
            case let .expired(obfuscatedEmail):
                let userInfo: [NSError.UserInfoKey: Any] = [
                    .obfuscatedEmail: obfuscatedEmail
                ]
                let error = PurchasesError(error: .expiredWebPurchaseToken, userInfo: userInfo)
                completion(nil, error.asPublicError)
            }
        }
    }

    func restorePurchases(completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)?) {
        if self.systemInfo.isSimulatedStoreAPIKey {
            Logger.debug(Strings.purchase.restore_purchases_simulated_store)
            self.customerInfoManager.customerInfo(appUserID: self.appUserID, fetchPolicy: .default) { result in
                completion?(result.mapError({ $0.asPurchasesError }))
            }
            return
        }

        self.syncPurchases(receiptRefreshPolicy: .always,
                           isRestore: true,
                           initiationSource: .restore,
                           completion: completion)
    }

    func syncPurchases(completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)? = nil) {
        if self.systemInfo.isSimulatedStoreAPIKey {
            Logger.debug(Strings.purchase.sync_purchases_simulated_store)
            self.customerInfoManager.customerInfo(appUserID: self.appUserID, fetchPolicy: .default) { result in
                completion?(result.mapError({ $0.asPurchasesError }))
            }
            return
        }

        self.syncPurchases(receiptRefreshPolicy: .never,
                           isRestore: allowSharingAppStoreAccount,
                           initiationSource: .restore,
                           completion: completion)
    }

    func products(withIdentifiers identifiers: [String], completion: @escaping ([StoreProduct]) -> Void) {
        let productIdentifiersSet = Set(identifiers)
        self.trackProductsStartedIfNeeded(requestedProductIds: productIdentifiersSet)
        let startTime = self.dateProvider.now()
        guard !productIdentifiersSet.isEmpty else {
            operationDispatcher.dispatchOnMainThread { completion([]) }
            return
        }

        self.productsManager.products(withIdentifiers: productIdentifiersSet) { products in
            let notFoundProductIds = productIdentifiersSet.subtracting(
                products.map { $0.map(\.productIdentifier) }.value.map { Set($0) } ?? []
            )
            let error = products.error
            self.trackProductsResultIfNeeded(requestedProductIds: productIdentifiersSet,
                                             notFoundProductIds: notFoundProductIds,
                                             error: error,
                                             startTime: startTime)
            self.operationDispatcher.dispatchOnMainThread {
                completion(Array(products.value ?? []))
            }
        }
    }

    func productsFromOptimalStoreKitVersion(withIdentifiers identifiers: [String],
                                            completion: @escaping ([StoreProduct]) -> Void) {
        let productIdentifiersSet = Set(identifiers)
        guard !productIdentifiersSet.isEmpty else {
            operationDispatcher.dispatchOnMainThread { completion([]) }
            return
        }

        productsManager.products(withIdentifiers: productIdentifiersSet) { products in
            self.operationDispatcher.dispatchOnMainThread {
                completion(Array(products.value ?? []))
            }
        }
    }

    func promotionalOffer(forProductDiscount productDiscount: StoreProductDiscountType,
                          product: StoreProductType,
                          completion: @escaping @Sendable (Result<PromotionalOffer, PurchasesError>) -> Void) {
        guard let discountIdentifier = productDiscount.offerIdentifier else {
            self.operationDispatcher.dispatchOnMainActor {
                completion(.failure(ErrorUtils.productDiscountMissingIdentifierError()))
            }
            return
        }

        guard let subscriptionGroupIdentifier = product.subscriptionGroupIdentifier else {
            self.operationDispatcher.dispatchOnMainActor {
                completion(.failure(ErrorUtils.productDiscountMissingSubscriptionGroupIdentifierError()))
            }
            return
        }

        if self.systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable,
            #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *) {
            self.sk2PromotionalOffer(forProductDiscount: productDiscount,
                                     discountIdentifier: discountIdentifier,
                                     product: product,
                                     subscriptionGroupIdentifier: subscriptionGroupIdentifier) { result in
                self.operationDispatcher.dispatchOnMainActor {
                    completion(result)
                }
            }
        } else {
                self.sk1PromotionalOffer(forProductDiscount: productDiscount,
                                         discountIdentifier: discountIdentifier,
                                         product: product,
                                         subscriptionGroupIdentifier: subscriptionGroupIdentifier) { result in
                    self.operationDispatcher.dispatchOnMainActor {
                        completion(result)
                    }
                }

        }
    }

    func purchase(params: PurchaseParams, trackDiagnostics: Bool, completion: @escaping PurchaseCompletedBlock) {
        do {
            try self.purchaseParamsValidator.validate(purchaseParams: params)
        } catch {
            let publicError = ErrorUtils.purchasesError(withUntypedError: error).asPublicError
            self.operationDispatcher.dispatchOnMainActor {
                completion(nil, nil, publicError, false)
            }
            return
        }

        var product = params.product
        if product == nil {
            product = params.package?.storeProduct
        }
        guard let product = product else {
            // Should never happen since PurchaseParams.Builder initializer requires a product or a package
            fatalError("Missing product in PurchaseParams")
        }

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        let winBackOffer = params.winBackOffer
        let metadata = params.metadata

        #else

        let winBackOffer: WinBackOffer? = nil
        let metadata: [String: String]? = nil

        #endif

        let introductoryOfferEligibilityJWS = params.introductoryOfferEligibilityJWS

        #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        let promotionalOfferOptions = params.promotionalOfferOptions

        #else

        let promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions? = nil

        #endif

        purchase(product: product,
                 package: params.package,
                 promotionalOffer: params.promotionalOffer?.signedData,
                 winBackOffer: winBackOffer,
                 introductoryOfferEligibilityJWS: introductoryOfferEligibilityJWS,
                 promotionalOfferOptions: promotionalOfferOptions,
                 presentationContext: params.presentationContext,
                 metadata: metadata,
                 quantity: params.quantity,
                 seats: params.seats,
                 suppressStoreMultiSeatInvitationSheet: params.suppressStoreMultiSeatInvitationSheet,
                 trackDiagnostics: trackDiagnostics,
                 completion: completion)
    }

    // swiftlint:disable:next function_body_length
    func purchase(product: StoreProduct,
                  package: Package?,
                  promotionalOffer: PromotionalOffer.SignedData? = nil,
                  winBackOffer: WinBackOffer? = nil,
                  introductoryOfferEligibilityJWS: String? = nil,
                  promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions? = nil,
                  presentationContext: PresentationContext? = nil,
                  metadata: [String: String]? = nil,
                  paywallEvent: PaywallEvent? = nil,
                  quantity: Int? = nil,
                  seats: Int? = nil,
                  suppressStoreMultiSeatInvitationSheet: Bool? = nil,
                  trackDiagnostics: Bool,
                  onStoreKit2UserCancelled: StoreKit2CancellationHandler? = nil,
                  completion: @escaping PurchaseCompletedBlock) {
        Self.logPurchase(product: product, package: package, offer: promotionalOffer)

        self.trackPurchaseStartedIfNeeded(trackDiagnostics: trackDiagnostics,
                                          productId: product.productIdentifier,
                                          productType: product.productType)
        let startTime = self.dateProvider.now()

        let completionWithTracking: PurchaseCompletedBlock =
        { [weak self] transaction, customerInfo, error, userCancelled in
            self?.trackPurchaseResultIfNeeded(trackDiagnostics: trackDiagnostics,
                                              productId: product.productIdentifier,
                                              productType: product.productType,
                                              verificationResult: customerInfo?.entitlements.verification,
                                              error: error,
                                              startTime: startTime)
            completion(transaction, customerInfo, error, userCancelled)
        }

        if let sk1Product = product.sk1Product {
            guard let storeKit1Wrapper = self.storeKit1Wrapper(orFailWith: completionWithTracking) else { return }
            let payment = storeKit1Wrapper.payment(with: sk1Product, discount: promotionalOffer?.sk1PromotionalOffer)
            self.purchase(sk1Product: sk1Product,
                          payment: payment,
                          package: package,
                          paywallEvent: paywallEvent,
                          quantity: quantity,
                          wrapper: storeKit1Wrapper,
                          completion: completionWithTracking)
        } else if #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *),
                  let sk2Product = product.sk2Product {

            let billingPlanType: BillingPlanType?
            if #available(iOS 26.4, macOS 26.4, tvOS 26.4, watchOS 26.4, visionOS 26.4, *) {
                billingPlanType = product.installmentsInfo?.billingPlanType
            } else {
                billingPlanType = nil
            }

            self.purchase(sk2Product: sk2Product,
                          package: package,
                          promotionalOffer: promotionalOffer,
                          winBackOffer: winBackOffer,
                          introductoryOfferEligibilityJWS: introductoryOfferEligibilityJWS,
                          billingPlanType: billingPlanType,
                          promotionalOfferOptions: promotionalOfferOptions,
                          presentationContext: presentationContext,
                          metadata: metadata,
                          paywallEvent: paywallEvent,
                          quantity: quantity,
                          seats: seats,
                          suppressStoreMultiSeatInvitationSheet: suppressStoreMultiSeatInvitationSheet,
                          onStoreKit2UserCancelled: onStoreKit2UserCancelled,
                          completion: completionWithTracking)
        } else if let simulatedStoreProduct = product.testStoreProduct {
            let context = SimulatedStorePurchaseContext(
                presentedOfferingContext: package?.presentedOfferingContext,
                paywallEvent: paywallEvent,
                metadata: metadata,
                presentationContext: presentationContext
            )
            self.handlePurchase(
                simulatedStoreProduct: simulatedStoreProduct,
                context: context,
                completion: completionWithTracking
            )
        } else {
            fatalError("Unrecognized product: \(product)")
        }
    }

    func purchase(sk1Product: SK1Product,
                  promotionalOffer: PromotionalOffer.SignedData,
                  package: Package?,
                  quantity: Int? = nil,
                  wrapper: StoreKit1Wrapper,
                  completion: @escaping PurchaseCompletedBlock) {
        let discount = promotionalOffer.sk1PromotionalOffer
        let payment = wrapper.payment(with: sk1Product, discount: discount)
        self.purchase(sk1Product: sk1Product,
                      payment: payment,
                      package: package,
                      quantity: quantity,
                      wrapper: wrapper,
                      completion: completion)
    }

    // swiftlint:disable function_body_length
    func purchase(sk1Product: SK1Product,
                  payment: SKMutablePayment,
                  package: Package?,
                  paywallEvent: PaywallEvent? = nil,
                  quantity: Int? = nil,
                  wrapper: StoreKit1Wrapper,
                  completion: @escaping PurchaseCompletedBlock) {
        /**
         * Note: this only extracts the product identifier from `SKPayment`, ignoring the `SK1Product.identifier`
         * because `storeKit1Wrapper(_:, updatedTransaction:)` only has a transaction and not the product.
         * If the transaction is mising a product id, then we wouldn't be able to find the callback
         * in `purchaseCompleteCallbacksByProductID`, and therefore
         * we wouldn't be able to notify of the purchase result.
         */

        guard let productIdentifier = payment.extractProductIdentifier() else {
            self.operationDispatcher.dispatchOnMainActor {
                completion(nil,
                           nil,
                           ErrorUtils.storeProblemError(
                            withMessage: Strings.purchase.could_not_purchase_product_id_not_found.description
                           ).asPublicError,
                           false)
            }
            return
        }

        if !self.finishTransactions {
            Logger.warn(Strings.purchase.purchasing_with_observer_mode_and_finish_transactions_false_warning)
        }

        payment.applicationUsername = self.appUserID
        if let quantity = quantity {
            payment.quantity = quantity
        }

        self.cachePurchaseData(
            presentedOfferingContext: package?.presentedOfferingContext,
            paywallEvent: paywallEvent,
            productIdentifier: productIdentifier
        )

        self.productsManager.cache(StoreProduct(sk1Product: sk1Product))

        let startTime = self.dateProvider.now()
        let promotionalOfferID = payment.paymentDiscount?.identifier

        let addPayment: Bool = self.addPurchaseCompletedCallback(
            productIdentifier: productIdentifier,
            completion: { [weak self] transaction, customerInfo, error, cancelled in
                defer { completion(transaction, customerInfo, error, cancelled) }
                guard let self = self else { return }

                self.trackPurchaseAttemptEventIfNeeded(startTime,
                                                       successful: !cancelled && error == nil,
                                                       productId: productIdentifier,
                                                       promotionalOfferId: promotionalOfferID,
                                                       winBackOfferApplied: false, // SK2 only
                                                       storeKitVersion: .storeKit1,
                                                       purchaseResult: nil, // SK2 only
                                                       error: error,
                                                       purchaseRetryReason: nil)
                if cancelled || error != nil {
                    self.clearCachedPurchaseData(productIdentifier: productIdentifier)
                }

                if !cancelled {
                    if let error = error {
                        Logger.rcPurchaseError(Strings.purchase.product_purchase_failed(
                            productIdentifier: productIdentifier,
                            error: error
                        ))
                    } else {
                        Logger.rcPurchaseSuccess(Strings.purchase.purchased_product(
                            productIdentifier: productIdentifier
                        ))

                        self.postFeatureEventsIfNeeded()
                    }
                }
            }
        )

        if addPayment {
            wrapper.add(payment)
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    // swiftlint:disable:next function_parameter_count
    func purchase(sk2Product product: SK2Product,
                  package: Package?,
                  promotionalOffer: PromotionalOffer.SignedData?,
                  winBackOffer: WinBackOffer?,
                  introductoryOfferEligibilityJWS: String?,
                  billingPlanType: BillingPlanType?,
                  promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions?,
                  presentationContext: PresentationContext?,
                  metadata: [String: String]? = nil,
                  paywallEvent: PaywallEvent? = nil,
                  quantity: Int? = nil,
                  seats: Int? = nil,
                  suppressStoreMultiSeatInvitationSheet: Bool? = nil,
                  onStoreKit2UserCancelled: StoreKit2CancellationHandler? = nil,
                  completion: @escaping PurchaseCompletedBlock) {
        _ = Task<Void, Never> {
            do {
                let result: PurchaseResultData = try await self.purchase(
                    sk2Product: product,
                    package: package,
                    promotionalOffer: promotionalOffer,
                    winBackOffer: winBackOffer?.discount.sk2Discount,
                    introductoryOfferEligibilityJWS: introductoryOfferEligibilityJWS,
                    billingPlanType: billingPlanType,
                    promotionalOfferOptions: promotionalOfferOptions,
                    metadata: metadata,
                    paywallEvent: paywallEvent,
                    quantity: quantity,
                    seats: seats,
                    suppressStoreMultiSeatInvitationSheet: suppressStoreMultiSeatInvitationSheet,
                    presentationContext: presentationContext,
                    onStoreKit2UserCancelled: onStoreKit2UserCancelled
                )

                if !result.userCancelled {
                    Logger.rcPurchaseSuccess(Strings.purchase.purchased_product(
                        productIdentifier: product.id
                    ))
                }

                DispatchQueue.main.async {
                    completion(result.transaction,
                               result.customerInfo,
                               // Forward an error if purchase was cancelled to match SK1 behavior.
                               result.userCancelled ? ErrorUtils.purchaseCancelledError().asPublicError : nil,
                               result.userCancelled)
                }
            } catch let error {
                Logger.rcPurchaseError(Strings.purchase.product_purchase_failed(
                    productIdentifier: product.id,
                    error: error
                ))
                let publicError = ErrorUtils.purchasesError(withUntypedError: error).asPublicError
                let userCancelled = publicError.isCancelledError

                DispatchQueue.main.async {
                    completion(nil, nil, publicError, userCancelled)
                }
            }
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func purchase(sk2Product: SK2Product,
                  package: Package?,
                  promotionalOffer: PromotionalOffer.SignedData? = nil,
                  winBackOffer: Product.SubscriptionOffer? = nil,
                  introductoryOfferEligibilityJWS: String?,
                  billingPlanType: BillingPlanType?,
                  promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions?,
                  metadata: [String: String]? = nil,
                  paywallEvent: PaywallEvent? = nil,
                  quantity: Int? = nil,
                  seats: Int? = nil,
                  suppressStoreMultiSeatInvitationSheet: Bool? = nil,
                  presentationContext: PresentationContext? = nil,
                  onStoreKit2UserCancelled: StoreKit2CancellationHandler? = nil) async throws -> PurchaseResultData {
        // Run the purchase + receipt post as a task that a concurrent queue-initiated receipt post for
        // the same product can await, so the attributed purchase post reaches the backend first. The
        // task only starts once registered, so a transaction reaching `Transaction.updates`
        // mid-purchase always finds it.
        let purchaseTask = DeferredTask {
            try await self.performSK2Purchase(
                sk2Product: sk2Product,
                package: package,
                promotionalOffer: promotionalOffer,
                winBackOffer: winBackOffer,
                introductoryOfferEligibilityJWS: introductoryOfferEligibilityJWS,
                billingPlanType: billingPlanType,
                promotionalOfferOptions: promotionalOfferOptions,
                metadata: metadata,
                paywallEvent: paywallEvent,
                quantity: quantity,
                seats: seats,
                suppressStoreMultiSeatInvitationSheet: suppressStoreMultiSeatInvitationSheet,
                presentationContext: presentationContext,
                onStoreKit2UserCancelled: onStoreKit2UserCancelled
            )
        }

        self.inFlightPurchasesByProductID.modify { $0[sk2Product.id] = purchaseTask }
        defer {
            self.inFlightPurchasesByProductID.modify { tasks in
                // Only remove if it's still ours, so a newer concurrent purchase isn't evicted.
                if tasks[sk2Product.id] === purchaseTask {
                    tasks.removeValue(forKey: sk2Product.id)
                }
            }
        }

        purchaseTask.start()

        return try await withTaskCancellationHandler {
            try await purchaseTask.value
        } onCancel: {
            // The receipt post doesn't observe cancellation, so it still completes.
            purchaseTask.cancel()
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    // swiftlint:disable:next function_body_length function_parameter_count cyclomatic_complexity
    private func performSK2Purchase(
        sk2Product: SK2Product,
        package: Package?,
        promotionalOffer: PromotionalOffer.SignedData? = nil,
        winBackOffer: Product.SubscriptionOffer? = nil,
        introductoryOfferEligibilityJWS: String?,
        billingPlanType: BillingPlanType?,
        promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions?,
        metadata: [String: String]? = nil,
        paywallEvent: PaywallEvent? = nil,
        quantity: Int? = nil,
        seats: Int? = nil,
        suppressStoreMultiSeatInvitationSheet: Bool? = nil,
        presentationContext: PresentationContext?,
        onStoreKit2UserCancelled: StoreKit2CancellationHandler?
    ) async throws -> PurchaseResultData {
        let result: Product.PurchaseResult
        var options: Set<Product.PurchaseOption> = [.simulatesAskToBuyInSandbox(Purchases.simulatesAskToBuyInSandbox)]

        if let uuid = UUID(uuidString: self.appUserID) {
            Logger.debug(Strings.storeKit.sk2_purchasing_added_uuid_option(uuid))
            options.insert(.appAccountToken(uuid))
        }

        if let quantity = quantity {
            options.insert(.quantity(quantity))
        }

        let startTime = self.dateProvider.now()
        var winBackOfferApplied: Bool = false
        var purchaseRetryReason: DiagnosticsEvent.PurchaseRetryReason?

        do {
            if let signedData = promotionalOffer {
                Logger.debug(Strings.storeKit.sk2_purchasing_added_promotional_offer_option(signedData.identifier))
                options.insert(try signedData.sk2PurchaseOption)
            }

            if let winBackOffer, #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
                // Win-back offers weren't introduced until iOS 18 and Xcode 16, which shipped with
                // version 6.0 of the Swift compiler. The win-back symbols won't be found if compiled on
                // Xcode < 16.0, so we need to ensure that the Swift compiler 6.0 or higher is available.
#if compiler(>=6.0)
                Logger.debug(
                    Strings.storeKit.sk2_purchasing_added_winback_offer_option(winBackOffer.id ?? "unknown ID")
                )
                options.insert(.winBackOffer(winBackOffer))
                winBackOfferApplied = true
#endif
            }

            if let introductoryOfferEligibilityJWS,
                // We omit the iOS version availability check here because it's value is the same as this function's
                // availability requirement. Including it here generates a warning that we'd like to avoid.
                #available(macOS 15.4, tvOS 18.4, watchOS 11.4, visionOS 2.4, *) {

                // introductoryOfferEligibility wasn't introduced until iOS 18.4 and Xcode 16.3, which shipped with
                // version 6.1 of the Swift compiler.
                #if compiler(>=6.1)
                Logger.debug(
                    Strings.storeKit.sk2_purchasing_added_custom_introductory_offer_eligibility_jws
                )
                options.insert(.introductoryOfferEligibility(compactJWS: introductoryOfferEligibilityJWS))
                #endif
            }

            // .seats() was introduced with Xcode 27.3, which shipped with version 6.4.4
            // of the Swift compiler. PurchaseParamsValidator rejects seats on earlier compilers.
            #if compiler(>=6.4.4)
            if let seats {
                Logger.debug(
                    Strings.storeKit.sk2_purchasing_added_seats(seats)
                )
                options.insert(.seats(seats))
            }

            if let suppressStoreMultiSeatInvitationSheet {
                Logger.debug(
                    Strings.storeKit.sk2_purchasing_suppress_store_multi_seat_invitation_sheet(
                        suppressStoreMultiSeatInvitationSheet
                    )
                )
                options.insert(.multiSeatInvitationSheetSuppressed(suppressStoreMultiSeatInvitationSheet))
            }
            #endif

            if let promotionalOfferOptions {
                // iOS, tvOS, watchOS, visionOS, & macOS version availability
                // checks are made by this function's availability requirement
                // promotionalOffer wasn't introduced until iOS 26.0 and Xcode 26.0, which shipped with
                // version 6.2 of the Swift compiler.
                #if compiler(>=6.2)
                Logger.debug(
                    Strings.storeKit.sk2_purchasing_added_custom_promotional_offer_jws(
                        offerID: promotionalOfferOptions.offerID
                    )
                )

                // We use formUnion since Product.PurchaseOption.promotionalOffer returns an array of purchase options
                options.formUnion(
                    Product.PurchaseOption.promotionalOffer(
                        promotionalOfferOptions.offerID,
                        compactJWS: promotionalOfferOptions.compactJWS
                    )
                )
                #endif
            }
            #if compiler(>=6.3.2)
            if #available(iOS 26.4, macOS 26.4, tvOS 26.4, watchOS 26.4, visionOS 26.4, *),
               let subscriptionInfo = sk2Product.subscription, // Don't apply billing plans to OTPs
               let billingPlanType,
               let sk2BillingPlanType = billingPlanType.skBillingPlanType {
                let eligibleBillingPlanTypes = Set(subscriptionInfo.pricingTerms.map({ $0.billingPlanType }))

                if eligibleBillingPlanTypes.contains(sk2BillingPlanType) {
                    Logger.debug(
                        StoreKitStrings.sk2_applying_billing_plan(billingPlanType: billingPlanType.rawValue)
                    )
                    options.insert(.billingPlanType(sk2BillingPlanType))
                } else {
                    Logger.error(
                        StoreKitStrings.sk2_user_not_eligible_for_billing_plan_at_purchase_time(
                            billingPlanType: billingPlanType.rawValue
                        )
                    )
                    throw ErrorUtils.productNotAvailableForPurchaseError()
                }
            }
            #endif

            let presentedOfferingContext = package?.presentedOfferingContext
            do {
                result = try await self.storeKit2ProductPurchaser.purchase(
                    product: sk2Product,
                    options: options,
                    presentationContext: presentationContext
                )
            } catch {
                #if compiler(>=6.4) && !os(watchOS)
                if #available(iOS 27.0,
                              iOSApplicationExtension 27.0,
                              macOS 27.0,
                              macCatalyst 27.0,
                              tvOS 27.0,
                              visionOS 27.0,
                              *),
                   let storeKitError = error as? StoreKitError,
                   case .invalidPresentationContext = storeKitError,
                   presentationContext?.allowsDefaultPresentationFallback == true {
                    // If the context derived from previously presented SDK UI is invalid for any reason,
                    // defensively retry without an explicit context and let StoreKit discover one automatically.
                    Logger.warn(StoreKitStrings.sk2_invalid_presentation_context_retrying_without_context)
                    purchaseRetryReason = .presentationContextFallback
                    result = try await self.storeKit2ProductPurchaser.purchase(
                        product: sk2Product,
                        options: options,
                        presentationContext: nil
                    )
                } else {
                    throw error
                }
                #else
                throw error
                #endif
            }

            // The `purchase(sk2Product)` call can throw a `StoreKitError.userCancelled` error.
            // This detects if `Product.PurchaseResult.userCancelled` is true.
            let handleResult = try await self.storeKit2TransactionListener
                .handle(purchaseResult: result, fromTransactionUpdate: false)

            let transaction: StoreTransaction?
            let userCancelled: Bool

            switch handleResult {
            case .userCancelled:
                await onStoreKit2UserCancelled?()
                userCancelled = true
                transaction = nil
                if self.systemInfo.dangerousSettings.customEntitlementComputation {
                    throw ErrorUtils.purchaseCancelledError()
                }
            case let .successfulVerifiedTransaction(verifiedTransaction):
                userCancelled = false
                transaction = verifiedTransaction
            }

            let customerInfo: CustomerInfo

            if let transaction = transaction {

                if let expirationDate = transaction.sk2Transaction?.expirationDate,
                   expirationDate < self.dateProvider.now() {
                    Logger.appleWarning(
                        StoreKitStrings.sk2_purchase_did_not_error_but_expiration_date_is_in_past(
                            expirationDate: expirationDate
                        )
                    )
                }

                customerInfo = try await self.handlePurchasedTransaction(
                    transaction,
                    .purchase,
                    metadata,
                    presentedOfferingContext: presentedOfferingContext,
                    presentedPaywall: paywallEvent
                )
                self.postFeatureEventsIfNeeded()
            } else {
                // `transaction` would be `nil` for `Product.PurchaseResult.pending` and
                // `Product.PurchaseResult.userCancelled`.
                customerInfo = try await self.customerInfoManager.customerInfo(appUserID: self.appUserID,
                                                                               fetchPolicy: .cachedOrFetched)
            }

            self.trackPurchaseAttemptEventIfNeeded(startTime,
                                                   successful: !userCancelled,
                                                   productId: sk2Product.id,
                                                   promotionalOfferId: promotionalOffer?.identifier,
                                                   winBackOfferApplied: winBackOfferApplied,
                                                   storeKitVersion: .storeKit2,
                                                   purchaseResult: .init(purchaseResult: result),
                                                   error: nil,
                                                   purchaseRetryReason: purchaseRetryReason)
            return (transaction, customerInfo, userCancelled)
        } catch {
            return try await self.handleSK2ProductPurchaseError(error,
                                                                startTime: startTime,
                                                                productId: sk2Product.id,
                                                                promotionalOfferId: promotionalOffer?.identifier,
                                                                winBackOfferApplied: winBackOfferApplied,
                                                                purchaseRetryReason: purchaseRetryReason,
                                                                onStoreKit2UserCancelled: onStoreKit2UserCancelled)
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    // swiftlint:disable:next function_parameter_count
    private func handleSK2ProductPurchaseError(
        _ error: Error,
        startTime: Date,
        productId: String,
        promotionalOfferId: String?,
        winBackOfferApplied: Bool,
        purchaseRetryReason: DiagnosticsEvent.PurchaseRetryReason?,
        onStoreKit2UserCancelled: StoreKit2CancellationHandler?
    ) async throws -> PurchaseResultData {
        if case StoreKitError.userCancelled = error {
            await onStoreKit2UserCancelled?()
            guard !self.systemInfo.dangerousSettings.customEntitlementComputation else {
                throw ErrorUtils.purchaseCancelledError()
            }

            self.trackPurchaseAttemptEventIfNeeded(startTime,
                                                   successful: false,
                                                   productId: productId,
                                                   promotionalOfferId: promotionalOfferId,
                                                   winBackOfferApplied: winBackOfferApplied,
                                                   storeKitVersion: .storeKit2,
                                                   purchaseResult: .userCancelled,
                                                   error: StoreKitError.userCancelled.asPublicError,
                                                   purchaseRetryReason: purchaseRetryReason)

            let customerInfo = try await self.customerInfoManager.customerInfo(appUserID: self.appUserID,
                                                                               fetchPolicy: .cachedOrFetched)
            return (transaction: nil, customerInfo: customerInfo, userCancelled: true)
        } else {
            guard !self.systemInfo.dangerousSettings.customEntitlementComputation else {
                throw error
            }

            let purchasesError: PurchasesError
            switch error {
            case let pError as PurchasesError:
                purchasesError = pError
            case let signedDataError as PromotionalOffer.SignedData.Error:
                purchasesError = ErrorUtils.invalidPromotionalOfferError(error: signedDataError,
                                                                         message: signedDataError.localizedDescription)
            case let backendError as BackendError:
                purchasesError = backendError.asPurchasesError
            default:
                purchasesError = ErrorUtils.purchasesError(withStoreKitError: error)
            }

            self.trackPurchaseAttemptEventIfNeeded(startTime,
                                                   successful: false,
                                                   productId: productId,
                                                   promotionalOfferId: promotionalOfferId,
                                                   winBackOfferApplied: winBackOfferApplied,
                                                   storeKitVersion: .storeKit2,
                                                   purchaseResult: nil,
                                                   error: purchasesError.asPublicError,
                                                   purchaseRetryReason: purchaseRetryReason)

            throw purchasesError
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func promotionalOffer(
        forProductDiscount discount: StoreProductDiscountType,
        product: StoreProductType
    ) async throws -> PromotionalOffer {
        return try await Async.call { completion in
            self.promotionalOffer(forProductDiscount: discount,
                                  product: product,
                                  completion: completion)
        }
    }

    /// Caches purchase context (offering + optional paywall event) for a product.
    /// Both the `.myApp` external purchase path and `PaywallExtensions` call this through
    /// the `@_spi(Internal)` API. The SK1 purchase path also calls this internally.
    func cachePurchaseData(
        presentedOfferingContext: PresentedOfferingContext?,
        paywallEvent: PaywallEvent?,
        productIdentifier: String
    ) {
        guard presentedOfferingContext != nil || paywallEvent != nil else { return }

        if let offeringContext = presentedOfferingContext {
            Logger.debug(Strings.purchase.caching_presented_offering_identifier(
                offeringID: offeringContext.offeringIdentifier,
                productID: productIdentifier
            ))
        }
        if paywallEvent != nil {
            Logger.verbose(Strings.paywalls.caching_purchase_initiated_paywall)
        }

        let cached = CachedPurchaseContext(
            offeringContext: presentedOfferingContext,
            paywallEvent: paywallEvent,
            cacheDate: self.dateProvider.now()
        )
        self.cachedPurchaseContextByProductID.modify { $0[productIdentifier] = cached }
    }

    func clearCachedPurchaseData(productIdentifier: String) {
        self.cachedPurchaseContextByProductID.modify { $0.removeValue(forKey: productIdentifier) }
    }

    /// Waits for an in-flight `purchase()`-initiated receipt post for the given product to finish, if any.
    /// Used to order a queue-initiated receipt post after the attributed purchase post for the same product.
    private func awaitInFlightPurchaseReceiptPostIfNeeded(productIdentifier: String) async {
        guard let purchaseTask = self.inFlightPurchasesByProductID.value[productIdentifier] else {
            return
        }

        Logger.debug(Strings.purchase.sk2_queue_receipt_post_waiting_for_purchase(productID: productIdentifier))
        _ = await purchaseTask.result
    }

    func postEventsIfNeeded(delayed: Bool = false) {
        guard #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *),
              let manager = self.eventsManager else { return }

        if delayed {
            self.operationDispatcher.dispatchOnWorkerThread(jitterableDelay: .long) {
                manager.flushAllEventsWithBackgroundTask(batchSize: EventsManager.defaultEventBatchSize)
            }
        } else {
            // When backgrounding, the app only has about 5 seconds to perform work
            manager.flushAllEventsWithBackgroundTask(batchSize: EventsManager.defaultEventBatchSize)
        }
    }

    func postFeatureEventsIfNeeded(delayed: Bool = false) {
        guard #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *),
              let manager = self.eventsManager else { return }

        if delayed {
            self.operationDispatcher.dispatchOnWorkerThread(jitterableDelay: .long) {
                manager.flushFeatureEventsWithBackgroundTask(batchSize: EventsManager.defaultEventBatchSize)
            }
        } else {
            // When backgrounding, the app only has about 5 seconds to perform work
            manager.flushFeatureEventsWithBackgroundTask(batchSize: EventsManager.defaultEventBatchSize)
        }
    }

#if os(iOS) || os(macOS) || VISION_OS

    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    func showManageSubscription(completion: @escaping (PurchasesError?) -> Void) {
        self.manageSubscriptionsHelper.showManageSubscriptions { result in
            switch result {
            case .failure(let error):
                completion(error)
            case .success:
                completion(nil)
            }
        }
    }
#endif

#if os(iOS) || VISION_OS

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    func beginRefundRequest(forProduct productID: String) async throws -> RefundRequestStatus {
        return try await beginRefundRequestHelper.beginRefundRequest(forProduct: productID)
    }

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    func beginRefundRequestForActiveEntitlement() async throws -> RefundRequestStatus {
        return try await beginRefundRequestHelper.beginRefundRequestForActiveEntitlement()
    }

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    func beginRefundRequest(forEntitlement entitlementID: String) async throws -> RefundRequestStatus {
        return try await beginRefundRequestHelper.beginRefundRequest(forEntitlement: entitlementID)
    }

#endif

    @available(iOS 16.4, macOS 14.4, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    internal func setSK2PurchaseIntentListener(
        _ storeKit2PurchaseIntentListener: StoreKit2PurchaseIntentListenerType
    ) {
        // We can't inject StoreKit2PurchaseIntentListener in the constructor since
        // it has different availability requirements than the constructor.
        guard !self.systemInfo.isSimulatedStoreAPIKey else { return }

        if systemInfo.storeKitVersion == .storeKit2 {
            self._storeKit2PurchaseIntentListener = storeKit2PurchaseIntentListener
            Task {
                await self.storeKit2PurchaseIntentListener.set(delegate: self)
                await self.storeKit2PurchaseIntentListener.listenForPurchaseIntents()
            }
        }
    }

}

// MARK: - Private

extension PurchasesOrchestrator {

    /// - Returns: `StoreKit1Wrapper` if it's set, otherwise forwards an error to `completion` and returns `nil`
    private func storeKit1Wrapper(orFailWith completion: @escaping PurchaseCompletedBlock) -> StoreKit1Wrapper? {
        guard let storeKit1Wrapper = self.paymentQueueWrapper.sk1Wrapper else {
            self.operationDispatcher.dispatchOnMainActor {
                completion(nil,
                           nil,
                           ErrorUtils.configurationError(
                            message: Strings.storeKit.sk1_product_with_sk2_enabled.description
                           ).asPublicError,
                           false)
            }
            return nil
        }

        return storeKit1Wrapper
    }

}

// MARK: - StoreKit1WrapperDelegate

extension PurchasesOrchestrator: StoreKit1WrapperDelegate {

    func storeKit1Wrapper(_ storeKit1Wrapper: StoreKit1Wrapper, updatedTransaction transaction: SKPaymentTransaction) {
        // `SKPaymentTransaction` is mutable and can change between reads, so snapshot the state once.
        let state = transaction.transactionState

        switch state {
        // For observer mode. Should only come from calls to `restoreCompletedTransactions`,
        // which the SDK does not currently use.
        case .restored:
            self.handleSK1PurchasedTransaction(StoreTransaction(sk1Transaction: transaction),
                                               storefront: storeKit1Wrapper.currentStorefront,
                                               restored: true)
        case .purchased:
            self.handleSK1PurchasedTransaction(StoreTransaction(sk1Transaction: transaction),
                                               storefront: storeKit1Wrapper.currentStorefront,
                                               restored: false)
        case .purchasing:
            break
        case .failed:
            self.handleFailedTransaction(transaction)
        case .deferred:
            self.handleDeferredTransaction(transaction)
        @unknown default:
            Logger.appleWarning(Strings.storeKit.sk1_unknown_transaction_state(state))
        }
    }

    func storeKit1Wrapper(_ storeKit1Wrapper: StoreKit1Wrapper,
                          removedTransaction transaction: SKPaymentTransaction) {
        // unused for now
    }

    func storeKit1Wrapper(_ storeKit1Wrapper: StoreKit1Wrapper,
                          shouldAddStorePayment payment: SKPayment,
                          for product: SK1Product) -> Bool {
        self.productsManager.cache(StoreProduct(sk1Product: product))
        guard let delegate = self.delegate else { return false }

        guard let productIdentifier = payment.extractProductIdentifier() else {
            return false
        }

        let storeProduct = StoreProduct(sk1Product: product)
        delegate.readyForPromotedProduct(storeProduct) { completion in
            let addPayment = self.addPurchaseCompletedCallback(
                productIdentifier: productIdentifier,
                completion: completion
            )
            if addPayment {
                storeKit1Wrapper.add(payment)
            }
        }

        // See `SKPaymentTransactionObserver.paymentQueue(_:shouldAddStorePayment:for:)`
        // Returns `false` to indicate that the app will defer the purchase and be handled
        // when the user calls the purchase callback.
        return false
    }

    func storeKit1Wrapper(_ storeKit1Wrapper: StoreKit1Wrapper,
                          didRevokeEntitlementsForProductIdentifiers productIdentifiers: [String]) {
        Logger.debug(Strings.purchase.entitlements_revoked_syncing_purchases(productIdentifiers: productIdentifiers))
        syncPurchases { @Sendable _ in
            Logger.debug(Strings.purchase.purchases_synced)
        }
    }

    @available(iOS 13.4, macCatalyst 13.4, *)
    @available(macOS, unavailable)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    var storeKit1WrapperShouldShowPriceConsent: Bool {
        return self.delegate?.shouldShowPriceConsent ?? true
    }

    func storeKit1WrapperDidChangeStorefront(_ storeKit1Wrapper: StoreKit1Wrapper) {
        handleStorefrontChange()
    }

}

extension PurchasesOrchestrator: PaymentQueueWrapperDelegate {

    #if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS
    @available(iOS 13.4, macCatalyst 13.4, *)
    var paymentQueueWrapperShouldShowPriceConsent: Bool {
        return self.storeKit1WrapperShouldShowPriceConsent
    }
    #endif

    func paymentQueueWrapper(
        _ wrapper: PaymentQueueWrapper,
        shouldAddStorePayment payment: SKPayment,
        for product: SK1Product
    ) -> Bool {
        // `PurchasesOrchestrator` becomes `PaymentQueueWrapperDelegate` only
        // when `StoreKit1Wrapper` is not initialized, which means that promoted purchases
        // need to be handled as a SK2 purchase.
        // This method converts the `SKPayment` into an SK2 purchase by fetching the product again.
        if self.paymentQueueWrapper.sk1Wrapper != nil {
            Logger.warn(Strings.purchase.payment_queue_wrapper_delegate_call_sk1_enabled)
            assertionFailure(Strings.purchase.payment_queue_wrapper_delegate_call_sk1_enabled.description)
        }

        guard let delegate = self.delegate else { return false }

        let productIdentifier = product.productIdentifier

        self.productsManager.products(withIdentifiers: [productIdentifier]) { result in
            guard let product = result.value?.first(where: { $0.productIdentifier == productIdentifier }) else {
                Logger.warn(Strings.purchase.promo_purchase_product_not_found(productIdentifier: productIdentifier))
                return
            }

            let startPurchase: StartPurchaseBlock

            if let discount = payment.paymentDiscount.map(PromotionalOffer.SignedData.init) {
                startPurchase = { completion in
                    self.purchase(product: product,
                                  package: nil,
                                  promotionalOffer: discount,
                                  metadata: nil,
                                  trackDiagnostics: false) { transaction, customerInfo, error, cancelled in
                        completion(transaction, customerInfo, error, cancelled)
                    }
                }
            } else {
                startPurchase = { completion in
                    self.purchase(product: product,
                                  package: nil,
                                  promotionalOffer: nil,
                                  metadata: nil,
                                  trackDiagnostics: false) { transaction, customerInfo, error, cancelled in
                        completion(transaction, customerInfo, error, cancelled)
                    }
                }
            }

            delegate.readyForPromotedProduct(product, purchase: startPurchase)
        }

        // See `SKPaymentTransactionObserver.paymentQueue(_:shouldAddStorePayment:for:)`
        // Returns `false` to indicate that the app will defer the purchase and be handled
        // when the user calls the purchase callback.
        return false
    }

}

// @unchecked because:
// - It has a mutable `delegate` because it needs to be, as `weak`.
// - It has mutable `_storeKit2TransactionListener` and `_storeKit2StorefrontListener`, which are necessary
// due to the availability annotations
extension PurchasesOrchestrator: @unchecked Sendable {}

// MARK: Transaction state updates.

private extension PurchasesOrchestrator {

    func handleFailedTransaction(_ transaction: SKPaymentTransaction) {
        let storeTransaction = StoreTransaction(sk1Transaction: transaction)
        self.clearCachedPurchaseData(productIdentifier: storeTransaction.productIdentifier)

        if let error = transaction.error,
           let completion = self.getAndRemovePurchaseCompletedCallback(forTransaction: storeTransaction) {
            let purchasesError = ErrorUtils.purchasesError(withSKError: error)

            let isCancelled = purchasesError.isCancelledError

            if isCancelled {
                if self.systemInfo.dangerousSettings.customEntitlementComputation {
                    self.operationDispatcher.dispatchOnMainActor {
                        completion(storeTransaction,
                                   nil,
                                   purchasesError.asPublicError,
                                   true)
                    }
                } else {
                    self.customerInfoManager.customerInfo(appUserID: self.appUserID,
                                                          fetchPolicy: .cachedOrFetched) { @Sendable customerInfo in
                        self.operationDispatcher.dispatchOnMainActor {
                            completion(storeTransaction,
                                       customerInfo.value,
                                       purchasesError.asPublicError,
                                       true)
                        }
                    }
                }
            } else {
                self.operationDispatcher.dispatchOnMainActor {
                    completion(storeTransaction,
                               nil,
                               purchasesError.asPublicError,
                               false)
                }
            }
        }

        self.transactionPoster.finishTransactionIfNeeded(storeTransaction, completion: {})
    }

    func handleDeferredTransaction(_ transaction: SKPaymentTransaction) {
        let userCancelled = transaction.error?.isCancelledError ?? false
        let storeTransaction = StoreTransaction(sk1Transaction: transaction)

        guard let completion = self.getAndRemovePurchaseCompletedCallback(forTransaction: storeTransaction) else {
            return
        }

        self.operationDispatcher.dispatchOnMainActor {
            completion(
                storeTransaction,
                nil,
                ErrorUtils.paymentDeferredError().asPublicError,
                userCancelled
            )
        }
    }

    // swiftlint:disable:next function_parameter_count
    func trackPurchaseAttemptEventIfNeeded(_ startTime: Date,
                                           successful: Bool,
                                           productId: String,
                                           promotionalOfferId: String?,
                                           winBackOfferApplied: Bool,
                                           storeKitVersion: StoreKitVersion,
                                           purchaseResult: DiagnosticsEvent.PurchaseResult?,
                                           error: PublicError?,
                                           purchaseRetryReason: DiagnosticsEvent.PurchaseRetryReason?) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
        let diagnosticsTracker = self.diagnosticsTracker {
            let responseTime = self.dateProvider.now().timeIntervalSince(startTime)
            let errorMessage = (error?.userInfo[NSUnderlyingErrorKey] as? Error)?.localizedDescription
                ?? error?.localizedDescription
            let errorCode = error?.code
            let storeKitErrorDescription = StoreKitErrorUtils.extractStoreKitErrorDescription(from: error)
            diagnosticsTracker.trackPurchaseAttempt(wasSuccessful: successful,
                                                    storeKitVersion: storeKitVersion,
                                                    errorMessage: errorMessage,
                                                    errorCode: errorCode,
                                                    storeKitErrorDescription: storeKitErrorDescription,
                                                    storefront: self.systemInfo.storefront?.countryCode,
                                                    productId: productId,
                                                    promotionalOfferId: promotionalOfferId,
                                                    winBackOfferApplied: winBackOfferApplied,
                                                    purchaseResult: purchaseResult,
                                                    purchaseRetryReason: purchaseRetryReason,
                                                    responseTime: responseTime)
        }
    }

    func trackPurchaseStartedIfNeeded(trackDiagnostics: Bool,
                                      productId: String,
                                      productType: StoreProduct.ProductType) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *), trackDiagnostics {
            self.diagnosticsTracker?.trackPurchaseStarted(productId: productId, productType: productType)
        }
    }

    // swiftlint:disable:next function_parameter_count
    func trackPurchaseResultIfNeeded(trackDiagnostics: Bool,
                                     productId: String,
                                     productType: StoreProduct.ProductType,
                                     verificationResult: VerificationResult?,
                                     error: PublicError?,
                                     startTime: Date) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *), trackDiagnostics,
           let diagnosticsTracker = self.diagnosticsTracker {
            let responseTime = self.dateProvider.now().timeIntervalSince(startTime)
            diagnosticsTracker.trackPurchaseResult(productId: productId,
                                                   productType: productType,
                                                   verificationResult: verificationResult,
                                                   errorMessage: error?.localizedDescription,
                                                   errorCode: error?.asErrorCode?.rawValue,
                                                   responseTime: responseTime)
        }
    }

    func trackProductsStartedIfNeeded(requestedProductIds: Set<String>) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
           let diagnosticsTracker = self.diagnosticsTracker {
            diagnosticsTracker.trackProductsStarted(requestedProductIds: requestedProductIds)
        }
    }

    func trackProductsResultIfNeeded(requestedProductIds: Set<String>,
                                     notFoundProductIds: Set<String>?,
                                     error: PurchasesError?,
                                     startTime: Date) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
           let diagnosticsTracker = self.diagnosticsTracker {
            let responseTime = self.dateProvider.now().timeIntervalSince(startTime)
            diagnosticsTracker.trackProductsResult(requestedProductIds: requestedProductIds,
                                                   notFoundProductIds: notFoundProductIds,
                                                   errorMessage: error?.localizedDescription,
                                                   errorCode: error?.errorCode,
                                                   responseTime: responseTime)
        }
    }

    func trackSyncOrRestorePurchasesStartedIfNeeded(_ receiptRefreshPolicy: ReceiptRefreshPolicy) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
           let diagnosticsTracker = self.diagnosticsTracker {
            let isRestore = receiptRefreshPolicy == .always
            if isRestore {
                diagnosticsTracker.trackRestorePurchasesStarted()
            } else {
                diagnosticsTracker.trackSyncPurchasesStarted()
            }
        }
    }

    func trackSyncOrRestorePurchasesResultIfNeeded(_ receiptRefreshPolicy: ReceiptRefreshPolicy,
                                                   startTime: Date,
                                                   error: PurchasesError?) {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
           let diagnosticsTracker = self.diagnosticsTracker {
            let responseTime = self.dateProvider.now().timeIntervalSince(startTime)
            let isRestore = receiptRefreshPolicy == .always
            if isRestore {
                diagnosticsTracker.trackRestorePurchasesResult(errorMessage: error?.localizedDescription,
                                                               errorCode: error?.errorCode,
                                                               responseTime: responseTime)
            } else {
                diagnosticsTracker.trackSyncPurchasesResult(errorMessage: error?.localizedDescription,
                                                            errorCode: error?.errorCode,
                                                            responseTime: responseTime)
            }
        }
    }

    #if compiler(>=5.10) && !os(tvOS) && !os(watchOS) && !os(visionOS)

    @available(iOS 16.4, macOS 14.4, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    func trackApplePurchaseIntentReceivedIfNeeded(purchaseIntent: any StoreKit2PurchaseIntentType) {
        var offerId: String?
        var offerType: String?

        #if compiler(>=6.0)
        if #available(iOS 18.0, macOS 15.0, *) {
            offerId = purchaseIntent.offer?.id
            offerType = purchaseIntent.offer?.type.rawValue
        }
        #endif

        self.diagnosticsTracker?.trackPurchaseIntentReceived(productId: purchaseIntent.product.id,
                                                             offerId: offerId,
                                                             offerType: offerType)
    }

    #endif

    /// - Parameter restored: whether the transaction state was `.restored` instead of `.purchased`.
    private func purchaseSource(
        for productIdentifier: String,
        restored: Bool
    ) -> PostReceiptSource {
        let initiationSource: PostReceiptSource.InitiationSource = {
            // Having a purchase completed callback implies that the transation comes from an explicit call
            // to `purchase()` instead of a StoreKit transaction notification.
            let hasPurchaseCallback = self.purchaseCompleteCallbacksByProductID.value.keys.contains(productIdentifier)

            switch (hasPurchaseCallback, restored) {
            case (true, false): return .purchase
                // Note that restores initiated through the SDK with `restorePurchases`
                // won't use this method since those set the initiation source explicitly.
            case (true, true): return .restore
            case (false, _): return .queue
            }
        }()

        return .init(isRestore: self.allowSharingAppStoreAccount,
                     initiationSource: initiationSource)
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension PurchasesOrchestrator: StoreKit2TransactionListenerDelegate {

    func storeKit2TransactionListener(
        _ listener: StoreKit2TransactionListenerType,
        updatedTransaction transaction: StoreTransactionType
    ) async throws {
        // Only attribute offering context and paywall data for transactions that are not known
        // to be renewals. When the reason is `nil` (i.e. iOS < 17), we still attempt
        // attribution because the product-ID and date matching in `getAndRemoveCachedPurchaseContext`
        // will safely return nil for non-matching transactions, making the misattribution case
        // extremely unlikely.
        let isKnownRenewal = transaction.reason == .renewal

        // There's nothing to order a renewal behind, since it's never attributed.
        if !isKnownRenewal {
            await self.awaitInFlightPurchaseReceiptPostIfNeeded(productIdentifier: transaction.productIdentifier)
        }

        let cached = isKnownRenewal ? nil : self.getAndRemoveCachedPurchaseContext(for: transaction)
        let offeringContext = cached?.offeringContext
        let paywall = cached?.paywallEvent

        let storefront = await self.storefront(from: transaction)
        let subscriberAttributes = self.refreshATTStatusAndGetUnsyncedAttributes()
        let adServicesToken = await self.attribution.unsyncedAdServicesToken
        let transactionData: PurchasedTransactionData = .init(
            presentedOfferingContext: offeringContext,
            presentedPaywall: paywall,
            unsyncedAttributes: subscriberAttributes,
            aadAttributionToken: adServicesToken,
            storeCountry: storefront?.countryCode
        )
        let purchaseSource: PostReceiptSource = .init(
            isRestore: self.allowSharingAppStoreAccount,
            initiationSource: .queue
        )

        let transaction = StoreTransaction.from(transaction: transaction)
        let appUserID = self.appUserID
        let result: Result<CustomerInfo, BackendError> = await self.transactionPoster.handlePurchasedTransaction(
            transaction,
            data: transactionData,
            postReceiptSource: purchaseSource,
            currentUserID: appUserID
        )

        if case let .success(customerInfo) = result {
            let purchaseData = PurchaseResultData(transaction, customerInfo, false)
            self.notificationCenter.post(name: .purchaseCompleted, object: purchaseData)
        }

        self.handlePostReceiptResult(result, transactionData: transactionData, appUserID: appUserID)

        if let error = result.error {
            throw error
        }
    }

    private func storefront(from transaction: StoreTransactionType) async -> StorefrontType? {
        return await transaction.storefrontOrCurrent
        // If we couldn't determine storefront from SK2, try SK1:
        ?? self.paymentQueueWrapper.sk1Wrapper?.currentStorefront
    }

}

@available(iOS 16.4, macOS 14.4, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
extension PurchasesOrchestrator: StoreKit2PurchaseIntentListenerDelegate {

    // swiftlint:disable:next function_body_length
    func storeKit2PurchaseIntentListener(
        _ listener: any StoreKit2PurchaseIntentListenerType,
        purchaseIntent: StorePurchaseIntent
    ) async {
        // Making the extension unavailable on tvOS & watchOS doesn't
        // stop the compiler from checking availability in the functions.
        // We also need to ensure that we're on Xcode >= 15.3, since that is when
        // PurchaseIntents were first made available on macOS.
        #if compiler(>=5.10) && !os(tvOS) && !os(watchOS) && !os(visionOS)

        guard let purchaseIntent = purchaseIntent.purchaseIntent else { return }
        let storeProduct = StoreProduct(sk2Product: purchaseIntent.product)

        self.trackApplePurchaseIntentReceivedIfNeeded(purchaseIntent: purchaseIntent)

        delegate?.readyForPromotedProduct(storeProduct) { completion in

            var attemptedToPurchaseWithASubscriptionOffer = false

            if #available(iOS 18.0, macOS 15.0, *) {
                #if compiler(>=6.0)
                if let offer = purchaseIntent.offer {
                    switch offer.type {

                    // The `OfferType.winBack` case was added in iOS 18.0, but
                    // it's not recognized by Xcode versions <16.0
                    case .winBack:
                        Task {
                            do {
                                attemptedToPurchaseWithASubscriptionOffer = true

                                let result = try await self.purchase(
                                    sk2Product: purchaseIntent.product,
                                    package: nil,
                                    promotionalOffer: nil,
                                    winBackOffer: offer,
                                    introductoryOfferEligibilityJWS: nil,
                                    billingPlanType: nil,
                                    promotionalOfferOptions: nil
                                )

                                self.operationDispatcher.dispatchOnMainActor {
                                    completion(result.transaction, result.customerInfo, nil, result.userCancelled)
                                }
                            } catch {
                                self.operationDispatcher.dispatchOnMainActor {
                                    completion(
                                        nil,
                                        nil,
                                        ErrorUtils.purchasesError(withUntypedError: error).asPublicError,
                                        false
                                    )
                                }
                            }
                        }
                    default:
                        // PurchaseIntents are only supported for promoted purchases on the App Store
                        // and win-back offers, so we don't want to handle any other offers here.
                        break
                    }
                }
                #endif
            }

            if !attemptedToPurchaseWithASubscriptionOffer {
                self.purchase(
                    product: storeProduct,
                    package: nil,
                    trackDiagnostics: false
                ) { transaction, customerInfo, publicError, userCancelled in
                    self.operationDispatcher.dispatchOnMainActor {
                        completion(transaction, customerInfo, publicError, userCancelled)
                    }
                }
            }
        }

        #endif
    }
}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension PurchasesOrchestrator: StoreKit2StorefrontListenerDelegate {

    func storefrontValuesUpdated(with storefront: StorefrontType) {
        self.handleStorefrontChange()
    }

}

// MARK: Private funcs

private extension PurchasesOrchestrator {

    /// - Returns: whether the callback was added
    @discardableResult
    func addPurchaseCompletedCallback(
        productIdentifier: String,
        completion: @escaping PurchaseCompletedBlock
    ) -> Bool {
        guard !productIdentifier.trimmingWhitespacesAndNewLines.isEmpty else {
            self.operationDispatcher.dispatchOnMainActor {
                completion(
                    nil,
                    nil,
                    ErrorUtils.storeProblemError(
                        withMessage: Strings.purchase.could_not_purchase_product_id_not_found.description
                    ).asPublicError,
                    false
                )
            }
            return false
        }

        return self.purchaseCompleteCallbacksByProductID.modify { callbacks in
            guard callbacks[productIdentifier] == nil else {
                self.operationDispatcher.dispatchOnMainActor {
                    completion(nil, nil, ErrorUtils.operationAlreadyInProgressError().asPublicError, false)
                }
                return false
            }

            callbacks[productIdentifier] = completion
            return true
        }
    }

    func getAndRemovePurchaseCompletedCallback(
        forTransaction transaction: StoreTransaction
    ) -> PurchaseCompletedBlock? {
        return self.purchaseCompleteCallbacksByProductID.modify {
            return $0.removeValue(forKey: transaction.productIdentifier)
        }
    }

    private func syncPurchases(receiptRefreshPolicy: ReceiptRefreshPolicy,
                               isRestore: Bool,
                               initiationSource: PostReceiptSource.InitiationSource,
                               completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)?) {
        self.trackSyncOrRestorePurchasesStartedIfNeeded(receiptRefreshPolicy)
        let startTime = self.dateProvider.now()
        // Don't log anything unless the flag was explicitly set.
        let allowSharingAppStoreAccountSet = self._allowSharingAppStoreAccount.value != nil
        if allowSharingAppStoreAccountSet, !self.allowSharingAppStoreAccount {
            Logger.warn(Strings.purchase.restorepurchases_called_with_allow_sharing_appstore_account_false)
        }

        let completionWithTracking: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void) = { [weak self] result in
            self?.trackSyncOrRestorePurchasesResultIfNeeded(receiptRefreshPolicy,
                                                            startTime: startTime,
                                                            error: result.error)
            completion?(result)
        }

        if self.systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable,
           #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *) {
            self.syncPurchasesSK2(isRestore: isRestore,
                                  initiationSource: initiationSource,
                                  completion: completionWithTracking)
        } else {
            self.syncPurchasesSK1(receiptRefreshPolicy: receiptRefreshPolicy,
                                  isRestore: isRestore,
                                  initiationSource: initiationSource,
                                  completion: completionWithTracking)
        }
    }

    func syncPurchasesSK1(receiptRefreshPolicy: ReceiptRefreshPolicy,
                          isRestore: Bool,
                          initiationSource: PostReceiptSource.InitiationSource,
                          completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)?) {
        let currentAppUserID = self.appUserID
        let unsyncedAttributes = self.refreshATTStatusAndGetUnsyncedAttributes()

        // Refresh the receipt and post to backend, this will allow the transactions to be transferred.
        // https://rev.cat/apple-restoring-purchased-products
        self.receiptFetcher.receiptData(refreshPolicy: receiptRefreshPolicy) { receiptData, receiptURL in
            guard let receiptData = receiptData, !receiptData.isEmpty else {
                if self.systemInfo.isSandbox {
                    Logger.appleWarning(Strings.receipt.no_sandbox_receipt_restore)
                }

                if let completion = completion {
                    self.operationDispatcher.dispatchOnMainThread {
                        completion(.failure(ErrorUtils.missingReceiptFileError(receiptURL)))
                    }
                }
                return
            }

            self.operationDispatcher.dispatchOnWorkerThread {
                let hasTransactions = self.transactionsManager.customerHasTransactions(receiptData: receiptData)
                let cachedCustomerInfo = try? self.customerInfoManager.cachedCustomerInfo(appUserID: currentAppUserID)

                if !hasTransactions,
                    let customerInfo = cachedCustomerInfo,
                    customerInfo.originalPurchaseDate != nil {
                    if let completion = completion {
                        self.operationDispatcher.dispatchOnMainThread {
                            completion(.success(customerInfo))
                        }
                    }

                    return
                }

                self.createProductRequestData(with: receiptData) { productRequestData in
                    let transactionData = PurchasedTransactionData(presentedOfferingContext: nil,
                                                                   unsyncedAttributes: unsyncedAttributes,
                                                                   storeCountry: productRequestData?.storeCountry)

                    self.backend.post(
                        receipt: .receipt(receiptData),
                        productData: productRequestData,
                        transactionData: transactionData,
                        postReceiptSource: .init(isRestore: isRestore, initiationSource: initiationSource),
                        observerMode: self.observerMode,
                        originalPurchaseCompletedBy: nil,
                        sdkOriginated: false,
                        appUserID: currentAppUserID,
                        containsAttributionData: false
                    ) { result in
                        self.handlePostReceiptResult(result,
                                                     transactionData: transactionData,
                                                     appUserID: currentAppUserID,
                                                     completion: completion)
                    }
                }
            }
        }
    }

    // swiftlint:disable function_body_length
    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    private func syncPurchasesSK2(isRestore: Bool,
                                  initiationSource: PostReceiptSource.InitiationSource,
                                  completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)?) {
        let currentAppUserID = self.appUserID
        let unsyncedAttributes = self.refreshATTStatusAndGetUnsyncedAttributes()

        _ = Task<Void, Never> {
            let transaction = await self.transactionFetcher.firstVerifiedTransaction
            let appTransactionJWS = await self.transactionFetcher.appTransactionJWS

            guard let transaction = transaction, let jwsRepresentation = transaction.jwsRepresentation else {
                // No transactions are present. If we have the originalPurchaseDate and originalApplicationVersion
                // in the cached CustomerInfo, return it. Otherwise, post the AppTransaction.
                let cachedCustomerInfo = try? self.customerInfoManager.cachedCustomerInfo(appUserID: currentAppUserID)

                if let cachedCustomerInfo,
                   cachedCustomerInfo.originalPurchaseDate != nil,
                   cachedCustomerInfo.originalApplicationVersion != nil {
                    self.operationDispatcher.dispatchOnMainActor {
                        completion?(.success(cachedCustomerInfo))
                    }
                    return
                }

                guard let appTransactionJWS else {
                    // The AppTransaction is not present, and the cached CustomerInfo is either nil
                    // or is missing the originalPurchaseDate and/or originalApplicationVersion.
                    //
                    // In this scenario, we don't want to POST a receipt to the backend since we are missing
                    // both a receipt and an AppTransaction.
                    Logger.warn(Strings.storeKit.sk2_sync_purchases_no_transaction_or_apptransaction_found)

                    if let cachedCustomerInfo {
                        // If we have a cached CustomerInfo, it's unlikely that the backend has received
                        // originalPurchaseDate or originalApplicationVersion since the cache was last
                        // updated, so return the cached copy.
                        self.operationDispatcher.dispatchOnMainActor {
                            completion?(.success(cachedCustomerInfo))
                        }
                        return
                    } else {
                        self.customerInfoManager.customerInfo(
                            appUserID: currentAppUserID,
                            fetchPolicy: .fetchCurrent
                        ) { result in
                            switch result {
                            case .success(let customerInfo):
                                completion?(.success(customerInfo))
                                return
                            case .failure(let backendError):
                                completion?(.failure(backendError.asPurchasesError))
                                return
                            }
                        }
                        return
                    }
                }

                let transactionData: PurchasedTransactionData = .init(
                    presentedOfferingContext: nil,
                    unsyncedAttributes: unsyncedAttributes
                )
                let purchaseSource: PostReceiptSource = .init(
                    isRestore: isRestore,
                    initiationSource: initiationSource
                )

                self.backend.post(receipt: .empty,
                                  productData: nil,
                                  transactionData: transactionData,
                                  postReceiptSource: purchaseSource,
                                  observerMode: self.observerMode,
                                  originalPurchaseCompletedBy: nil,
                                  appTransaction: appTransactionJWS,
                                  sdkOriginated: false,
                                  appUserID: currentAppUserID,
                                  containsAttributionData: false) { result in

                    self.handlePostReceiptResult(result,
                                                 transactionData: transactionData,
                                                 appUserID: currentAppUserID,
                                                 completion: completion)
                }
                return
            }

            let transactionData: PurchasedTransactionData = .init(
                presentedOfferingContext: nil,
                unsyncedAttributes: unsyncedAttributes,
                storeCountry: transaction.storefront?.countryCode
            )
            let purchaseSource: PostReceiptSource = .init(isRestore: isRestore, initiationSource: initiationSource)

            let receipt = await self.encodedReceipt(transaction: transaction, jwsRepresentation: jwsRepresentation)

            self.transactionPoster.postReceiptFromSyncedSK2Transaction(
                transaction,
                data: transactionData,
                receipt: receipt,
                postReceiptSource: purchaseSource,
                appTransactionJWS: appTransactionJWS,
                currentUserID: currentAppUserID
            ) { result in
                self.handlePostReceiptResult(result,
                                             transactionData: transactionData,
                                             appUserID: currentAppUserID,
                                             completion: completion)
            }
        }
    }

    /// - Parameter appUserID: the app user ID the receipt was posted for. This must be captured before
    /// the post starts, since the current user might have changed (e.g. `logIn`) by the time it completes.
    func handlePostReceiptResult(
        _ result: Result<CustomerInfo, BackendError>,
        transactionData: PurchasedTransactionData?,
        appUserID: String,
        completion: (@Sendable (Result<CustomerInfo, PurchasesError>) -> Void)? = nil
    ) {
        if let customerInfo = try? result.get() {
            self.customerInfoManager.cache(customerInfo: customerInfo, appUserID: appUserID)
        }

        self.attribution.markSyncedIfNeeded(
            subscriberAttributes: transactionData?.unsyncedAttributes,
            adServicesToken: transactionData?.aadAttributionToken,
            appUserID: appUserID,
            error: result.error
        )

        if let completion = completion {
            self.operationDispatcher.dispatchOnMainThread {
                completion(result.mapError { $0.asPurchasesError })
            }
        }
    }

    func handleSK1PurchasedTransaction(_ purchasedTransaction: StoreTransaction,
                                       storefront: StorefrontType?,
                                       restored: Bool) {
        // Don't attribute offering context or paywall data for restored transactions
        let cached = restored ? nil : self.getAndRemoveCachedPurchaseContext(for: purchasedTransaction)
        let offeringContext = cached?.offeringContext
        let paywall = cached?.paywallEvent
        let unsyncedAttributes = self.refreshATTStatusAndGetUnsyncedAttributes()
        self.attribution.unsyncedAdServicesToken { adServicesToken in
            let transactionData: PurchasedTransactionData = .init(
                presentedOfferingContext: offeringContext,
                presentedPaywall: paywall,
                unsyncedAttributes: unsyncedAttributes,
                aadAttributionToken: adServicesToken,
                storeCountry: storefront?.countryCode
            )
            let purchaseSource = self.purchaseSource(for: purchasedTransaction.productIdentifier,
                                                     restored: restored)
            let appUserID = self.appUserID

            self.transactionPoster.handlePurchasedTransaction(
                purchasedTransaction,
                data: transactionData,
                postReceiptSource: purchaseSource,
                currentUserID: appUserID
            ) { result in

                self.handlePostReceiptResult(result, transactionData: transactionData, appUserID: appUserID)

                if let completion = self.getAndRemovePurchaseCompletedCallback(forTransaction: purchasedTransaction) {
                    self.operationDispatcher.dispatchOnMainActor {
                        completion(purchasedTransaction,
                                   result.value,
                                   result.error?.asPublicError,
                                   result.error?.isCancelledError ?? false
                        )
                    }
                }
            }
        }
    }

    func purchase(
        sk1Product: SK1Product,
        package: Package,
        wrapper: StoreKit1Wrapper,
        completion: @escaping PurchaseCompletedBlock
    ) {
        let payment = wrapper.payment(with: sk1Product)
        purchase(sk1Product: sk1Product,
                 payment: payment,
                 package: package,
                 wrapper: wrapper,
                 completion: completion)
    }

    func handleStorefrontChange() {
        self.productsManager.clearCache()
        self.offeringsManager.invalidateAndReFetchCachedOfferingsIfAppropiate(appUserID: self.appUserID)
    }

    /// Cached purchase context containing both offering and optional paywall event data,
    /// keyed by product identifier. The `cacheDate` is used to verify that the cached
    /// context corresponds to a specific transaction (not an older/newer one).
    struct CachedPurchaseContext {
        let offeringContext: PresentedOfferingContext?
        let paywallEvent: PaywallEvent?
        let cacheDate: Date
    }

    /// Atomically retrieves and removes the cached purchase context for a transaction.
    /// Returns `nil` if no cached context exists for the product, or if the cache date
    /// is after the transaction's purchase date (meaning the cache is for a later purchase).
    func getAndRemoveCachedPurchaseContext(
        for transaction: StoreTransactionType
    ) -> CachedPurchaseContext? {
        return self.cachedPurchaseContextByProductID.modify { cache in
            guard let cached = cache[transaction.productIdentifier] else {
                return nil
            }

            guard cached.cacheDate <= transaction.purchaseDate else {
                return nil
            }

            cache.removeValue(forKey: transaction.productIdentifier)
            return cached
        }
    }

    /// Computes a `ProductRequestData` for an active subscription found in the receipt,
    /// or `nil` if there is any issue fetching it.
    func createProductRequestData(
        with receiptData: Data,
        completion: @escaping (ProductRequestData?) -> Void
    ) {
        guard let receipt = try? self.receiptParser.parse(from: receiptData),
        let productIdentifier = receipt.mostRecentActiveSubscription?.productId else {
            completion(nil)
            return
        }

        self.createProductRequestData(with: productIdentifier, completion: completion)
    }

    func createProductRequestData(
        with productIdentifier: String,
        completion: @escaping (ProductRequestData?) -> Void
    ) {
        self.productsManager.products(withIdentifiers: [productIdentifier]) { products in
            let result = products.value?.first.map {
                ProductRequestData(with: $0, storeCountry: self.systemInfo.storefront?.countryCode)
            }

            completion(result)
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func sk2PromotionalOffer(forProductDiscount productDiscount: StoreProductDiscountType,
                             discountIdentifier: String,
                             product: StoreProductType,
                             subscriptionGroupIdentifier: String,
                             completion: @escaping @Sendable (Result<PromotionalOffer, PurchasesError>) -> Void) {

        _ = Task<Void, Never> {
            let transaction = await self.transactionFetcher.firstVerifiedAutoRenewableTransaction
            guard let transaction = transaction, let jwsRepresentation = transaction.jwsRepresentation  else {
                // Promotional offers require an existing or expired subscription to redeem a promotional offer.
                // Fail early if there are no transactions.
                completion(.failure(ErrorUtils.ineligibleError()))
                return
            }

            let receipt = await self.encodedReceipt(transaction: transaction, jwsRepresentation: jwsRepresentation)

            self.handlePromotionalOffer(forProductDiscount: productDiscount,
                                        discountIdentifier: discountIdentifier,
                                        product: product,
                                        subscriptionGroupIdentifier: subscriptionGroupIdentifier,
                                        receipt: receipt) { result in
                completion(result)
            }
        }
    }

    func sk1PromotionalOffer(forProductDiscount productDiscount: StoreProductDiscountType,
                             discountIdentifier: String,
                             product: StoreProductType,
                             subscriptionGroupIdentifier: String,
                             completion: @escaping @Sendable (Result<PromotionalOffer, PurchasesError>) -> Void) {
        self.receiptFetcher.receiptData(refreshPolicy: .onlyIfEmpty) { receiptData, receiptURL in
            guard let receiptData = receiptData, !receiptData.isEmpty else {
                let underlyingError = ErrorUtils.missingReceiptFileError(receiptURL)

                // Promotional offers require existing purchases.
                // If no receipt is found, this is most likely in sandbox with no purchases,
                // so producing an "ineligible" error is better.
                completion(.failure(ErrorUtils.ineligibleError(error: underlyingError)))

                return
            }

            self.operationDispatcher.dispatchOnWorkerThread {
                if !self.receiptParser.receiptHasTransactions(receiptData: receiptData) {
                    // Promotional offers require existing purchases.
                    // Fail early if receipt has no transactions.
                    completion(.failure(ErrorUtils.ineligibleError()))
                    return
                }
                self.handlePromotionalOffer(forProductDiscount: productDiscount,
                                            discountIdentifier: discountIdentifier,
                                            product: product,
                                            subscriptionGroupIdentifier: subscriptionGroupIdentifier,
                                            receipt: .receipt(receiptData)) { result in
                    completion(result)
                }
            }
        }
    }

    // swiftlint:disable:next function_parameter_count
    func handlePromotionalOffer(forProductDiscount productDiscount: StoreProductDiscountType,
                                discountIdentifier: String,
                                product: StoreProductType,
                                subscriptionGroupIdentifier: String,
                                receipt: EncodedAppleReceipt,
                                completion: @escaping @Sendable (Result<PromotionalOffer, PurchasesError>) -> Void) {
        self.backend.offerings.post(offerIdForSigning: discountIdentifier,
                                    productIdentifier: product.productIdentifier,
                                    subscriptionGroup: subscriptionGroupIdentifier,
                                    receipt: receipt,
                                    appUserID: self.appUserID) { result in
            let result: Result<PromotionalOffer, PurchasesError> = result
                .map { data in
                    let signedData = PromotionalOffer.SignedData(identifier: discountIdentifier,
                                                                 keyIdentifier: data.keyIdentifier,
                                                                 nonce: data.nonce,
                                                                 signature: data.signature,
                                                                 timestamp: data.timestamp)

                    return .init(discount: productDiscount, signedData: signedData)
                }
                .mapError { $0.asPurchasesError }

            completion(result)
        }
    }

}

// MARK: - Simulated Store Purchases

private struct SimulatedStorePurchaseContext {

    let presentedOfferingContext: PresentedOfferingContext?
    let paywallEvent: PaywallEvent?
    let metadata: [String: String]?
    let presentationContext: PresentationContext?

}

private extension PurchasesOrchestrator {

    func handlePurchase(
        simulatedStoreProduct: SimulatedStoreProduct,
        context: SimulatedStorePurchaseContext,
        completion: @escaping PurchaseCompletedBlock
    ) {
        if self.systemInfo.isSimulatedStoreAPIKey {
            self.purchase(
                simulatedStoreProduct: simulatedStoreProduct,
                context: context,
                completion: completion
            )
        } else {
            self.handleTestProductNotAvailableForPurchase(completion)
        }
    }

    private func purchase(
        simulatedStoreProduct: SimulatedStoreProduct,
        context: SimulatedStorePurchaseContext,
        completion: @escaping PurchaseCompletedBlock
    ) {
        Task {
            let result = await self.simulatedStorePurchaseHandler.purchase(
                product: simulatedStoreProduct,
                presentationContext: context.presentationContext
            )
            switch result {
            case .cancel:
                let customerInfo = try? await self.customerInfoManager.customerInfo(appUserID: self.appUserID,
                                                                                    fetchPolicy: .cachedOrFetched)
                await completion(nil, customerInfo, ErrorUtils.purchaseCancelledError().asPublicError, true)
            case .failure(let purchasesError):
                await completion(nil, nil, purchasesError.asPublicError, false)
            case .success(let transaction):
                do {
                    let customerInfo = try await self.handlePurchasedTransaction(
                        transaction, .purchase, context.metadata,
                        presentedOfferingContext: context.presentedOfferingContext,
                        presentedPaywall: context.paywallEvent
                    )
                    await completion(transaction, customerInfo, nil, false)
                } catch {
                    let purchasesError = ErrorUtils.purchasesError(withUntypedError: error)
                    await completion(nil, nil, purchasesError.asPublicError, false)
                }
            }
        }
    }

    private func handleTestProductNotAvailableForPurchase(_ completion: @escaping PurchaseCompletedBlock) {
        self.operationDispatcher.dispatchOnMainActor {
            completion(
                nil,
                nil,
                ErrorUtils.productNotAvailableForPurchaseError().asPublicError,
                false
            )
        }
    }

}

private extension PurchasesOrchestrator {

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func encodedReceipt(transaction: StoreTransactionType, jwsRepresentation: String) async -> EncodedAppleReceipt {
        if transaction.environment == .xcode {
            return .sk2receipt(await self.transactionFetcher.fetchReceipt(containing: transaction))
        } else {
            return .jws(jwsRepresentation)
        }
    }

    static func logPurchase(product: StoreProduct,
                            package: Package?,
                            offer: PromotionalOffer.SignedData? = nil,
                            metadata: [String: String]? = nil) {
        let string: PurchaseStrings = .purchasing_product(product, package, offer, metadata)
        Logger.purchase(string)
    }

}

// MARK: - Record Purchase (Observer Mode SK2)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchasesOrchestrator {

    /// Handles a purchase result from `recordPurchase` API for observer mode with SK2.
    /// - Parameter purchaseResult: The `Product.PurchaseResult` from the developer's StoreKit 2 purchase
    /// - Returns: The `StoreTransaction` if the purchase was successful, `nil` if cancelled or pending
    func handleRecordPurchase(
        _ purchaseResult: StoreKit.Product.PurchaseResult
    ) async throws -> StoreTransaction? {
        guard self.systemInfo.observerMode else {
            throw ErrorUtils.configurationError(
                message: Strings.configure.record_purchase_requires_purchases_made_by_my_app.description
            )
        }
        guard self.systemInfo.storeKitVersion == .storeKit2 else {
            throw ErrorUtils.configurationError(
                message: Strings.configure.sk2_required.description
            )
        }

        let handleResult = try await self.storeKit2TransactionListener.handle(
            purchaseResult: purchaseResult,
            fromTransactionUpdate: false
        )

        switch handleResult {
        case .userCancelled:
            return nil
        case let .successfulVerifiedTransaction(transaction):
            // Using .queue initiation source since this is an externally-initiated purchase recorded by the developer
            _ = try await self.handlePurchasedTransaction(transaction, .queue, nil)
            return transaction
        }
    }

}

// MARK: - isPurchaseAllowedByRestoreBehavior
extension PurchasesOrchestrator {
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func isPurchaseAllowedByRestoreBehavior() async throws -> Bool {
        guard self.systemInfo.storeKitVersion == .storeKit2 else {
            throw ErrorUtils.featureNotSupportedWithStoreKit1Error()
        }

        guard let transaction = await self.transactionFetcher.oldestVerifiedTransaction,
              let jwsRepresentation = transaction.jwsRepresentation else {
            // If the user has never made a purchase, then the receipt can't be tied to another
            // RevenueCat subscriber, and thus the purchase will be allowed
            return true
        }

        let response = try await Async.call { completion in
            self.backend.isPurchaseAllowedByRestoreBehavior(
                appUserID: self.appUserID,
                transactionJWS: jwsRepresentation,
                isAppBackgrounded: self.systemInfo.isAppBackgroundedState,
                completion: completion
            )
        }

        return response.isPurchaseAllowedByRestoreBehavior
    }
}

// MARK: - Async extensions

extension PurchasesOrchestrator {

    private func handlePurchasedTransaction(
        _ transaction: StoreTransaction,
        _ initiationSource: PostReceiptSource.InitiationSource,
        _ metadata: [String: String]?,
        presentedOfferingContext: PresentedOfferingContext? = nil,
        presentedPaywall: PaywallEvent? = nil
    ) async throws -> CustomerInfo {
        let cached = self.getAndRemoveCachedPurchaseContext(for: transaction)
        let offeringContext = presentedOfferingContext ?? cached?.offeringContext
        let paywall = presentedPaywall ?? cached?.paywallEvent
        let unsyncedAttributes = self.refreshATTStatusAndGetUnsyncedAttributes()
        let adServicesToken = await self.attribution.unsyncedAdServicesToken
        let transactionData: PurchasedTransactionData = .init(
            presentedOfferingContext: offeringContext,
            presentedPaywall: paywall,
            unsyncedAttributes: unsyncedAttributes,
            metadata: metadata,
            aadAttributionToken: adServicesToken,
            storeCountry: transaction.storefront?.countryCode
        )
        let purchaseSource: PostReceiptSource = .init(isRestore: self.allowSharingAppStoreAccount,
                                                      initiationSource: initiationSource)
        let appUserID = self.appUserID

        let result = await self.transactionPoster.handlePurchasedTransaction(
            transaction,
            data: transactionData,
            postReceiptSource: purchaseSource,
            currentUserID: appUserID
        )

        self.handlePostReceiptResult(result, transactionData: transactionData, appUserID: appUserID)

        return try result
            .mapError(\.asPurchasesError)
            .get()
    }

    // Do not use this method from outside this class, use `syncPurchases` instead.
    // This method is only intended to be used from unit tests.
    func syncPurchases(receiptRefreshPolicy: ReceiptRefreshPolicy,
                       isRestore: Bool,
                       initiationSource: PostReceiptSource.InitiationSource) async throws -> CustomerInfo {
        return try await Async.call { completion in
            self.syncPurchases(receiptRefreshPolicy: receiptRefreshPolicy,
                               isRestore: isRestore,
                               initiationSource: initiationSource,
                               completion: completion)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchasesOrchestrator {

    private func syncDiagnosticsIfNeeded() async {
        do {
            try await diagnosticsSynchronizer?.syncDiagnosticsIfNeeded()
        } catch {
            Logger.error(Strings.diagnostics.could_not_synchronize_diagnostics(error: error))
        }
    }

    private func setSK2DelegateAndStartListening() async {
        // The Simulated Store ("Test Store") never produces StoreKit transactions, so there's no
        // delegate to notify and no point observing `StoreKit.Transaction.updates`.
        guard !self.systemInfo.isSimulatedStoreAPIKey else { return }

        await storeKit2TransactionListener.set(delegate: self)

        if systemInfo.storeKitVersion == .storeKit2 {
            await storeKit2TransactionListener.listenForTransactions()
        }
    }

    @available(iOS 16.4, macOS 14.4, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    private func setSK2PurchaseIntentDelegateAndStartListening() async {
        await storeKit2TransactionListener.set(delegate: self)
        if systemInfo.storeKitVersion == .storeKit2 {
            await storeKit2TransactionListener.listenForTransactions()
        }
    }
}

// MARK: - Win-Back Offer Fetching
@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
extension PurchasesOrchestrator {
    func eligibleWinBackOffers(
        forProduct product: StoreProduct
    ) async throws -> [WinBackOffer] {

        // winBackOfferEligibilityCalculator is only nil when running in SK1 mode
        guard let winBackOfferEligibilityCalculator = self.winBackOfferEligibilityCalculator,
                self.systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable
        else {
            throw ErrorUtils.featureNotSupportedWithStoreKit1Error()
        }

        return try await winBackOfferEligibilityCalculator.eligibleWinBackOffers(forProduct: product)
    }
}

// MARK: - Application Lifecycle
extension PurchasesOrchestrator {
    func handleApplicationDidBecomeActive() {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *),
           self.observerMode && self.systemInfo.storeKitVersion == .storeKit2 {
            Task(priority: .utility) {
                await self.storeKit2ObserverModePurchaseDetector?.detectUnobservedTransactions(delegate: self)
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PurchasesOrchestrator: StoreKit2ObserverModePurchaseDetectorDelegate {

    func handleSK2ObserverModeTransaction(verifiedTransaction: StoreKit.Transaction,
                                          jwsRepresentation: String) async throws {
        try await self.storeKit2TransactionListener.handleSK2ObserverModeTransaction(
            verifiedTransaction: verifiedTransaction,
            jwsRepresentation: jwsRepresentation
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, visionOS 1.0, *)
fileprivate extension DiagnosticsEvent.PurchaseResult {

    init?(purchaseResult: Product.PurchaseResult) {
        switch purchaseResult {
        case .success(.verified):
            self = .verified
        case .success(.unverified):
            self = .unverified
        case .userCancelled:
            self = .userCancelled
        case .pending:
            self = .pending
        @unknown default:
            Logger.appleWarning(Strings.storeKit.skunknown_purchase_result(String(describing: purchaseResult)))
            return nil
        }
    }

}
