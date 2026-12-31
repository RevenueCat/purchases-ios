//
//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Purchases.swift
//
//  Created by Joshua Liebowitz on 8/18/21.
//

// swiftlint:disable file_length type_body_length

// Docs are inherited from `PurchasesType` and `PurchasesSwiftType`:
// swiftlint:disable missing_docs

import Foundation
import StoreKit

// MARK: Block definitions

/**
 Result for ``Purchases/purchase(product:)``.
 Counterpart of `PurchaseCompletedBlock` for `async` APIs.
 Note that `transaction` will be `nil` when ``Purchases/purchasesAreCompletedBy``
 is ``PurchasesAreCompletedBy/myApp``
 */
public typealias PurchaseResultData = (transaction: StoreTransaction?,
                                       customerInfo: CustomerInfo,
                                       userCancelled: Bool)

/**
 Completion block for ``Purchases/purchase(product:completion:)``
 */
public typealias PurchaseCompletedBlock = @MainActor @Sendable (StoreTransaction?,
                                                                CustomerInfo?,
                                                                PublicError?,
                                                                Bool) -> Void

/**
 Completion block for ``Purchases/getStorefront(completion:)``
 */
public typealias GetStorefrontBlock = @MainActor @Sendable (Storefront?) -> Void

/**
 Block for starting purchases in ``PurchasesDelegate/purchases(_:readyForPromotedProduct:purchase:)``
 */
public typealias StartPurchaseBlock = (@escaping PurchaseCompletedBlock) -> Void

/**
 * ``Purchases`` is the entry point for RevenueCat.framework. It should be instantiated as soon as your app has a unique
 * user id for your user. This can be when a user logs in if you have accounts or on launch if you can generate a random
 * user identifier.
 *  - Warning: Only one instance of Purchases should be instantiated at a time! Use a configure method to let the
 *  framework handle the singleton instance for you.
 */
@objc(RCPurchases) public final class Purchases: NSObject, PurchasesType, PurchasesSwiftType {

    /// Returns the already configured instance of ``Purchases``.
    /// - Warning: this method will crash with `fatalError` if ``Purchases`` has not been initialized through
    /// ``Purchases/configure(withAPIKey:)`` or one of its overloads.
    /// If there's a chance that may have not happened yet, you can use ``isConfigured`` to check if it's safe to call.
    ///
    /// ### Related symbols
    /// - ``isConfigured``
    @objc(sharedPurchases)
    public static var shared: Purchases {
        guard let purchases = Self.purchases.value else {
            fatalError(Strings.purchase.purchases_nil.description)
        }

        return purchases
    }

    private static let purchases: Atomic<Purchases?> = nil

    /// Returns `true` if RevenueCat has already been initialized through ``Purchases/configure(withAPIKey:)``
    /// or one of is overloads.
    @objc public static var isConfigured: Bool { Self.purchases.value != nil }

    /// Whether this instance is the currently configured SDK.
    @_spi(Internal) public var isCurrentInstance: Bool { Self.purchases.value === self }

    /**
     * The delegate for ``Purchases`` responsible for handling updating your app's state in response to updated
     * customer info or promotional product purchases.
     *
     * - Warning: The delegate is not retained by ``Purchases``, so your app must retain a reference to the delegate
     * to prevent it from being unintentionally deallocated.
     */
    @objc public var delegate: PurchasesDelegate? {
        get { self.privateDelegate }
        set {
            guard newValue !== self.privateDelegate else {
                Logger.warn(Strings.purchase.purchases_delegate_set_multiple_times)
                return
            }

            if newValue == nil {
                Logger.info(Strings.purchase.purchases_delegate_set_to_nil)
            }

            self.privateDelegate = newValue

            if newValue != nil {
                Logger.debug(Strings.configure.delegate_set)
            }

            if !self.systemInfo.dangerousSettings.customEntitlementComputation {
                // Sends cached customer info (if exists) to delegate as latest
                // customer info may have already been observed and sent by the monitor
                self.sendCachedCustomerInfoToDelegateIfExists()
            }
        }
    }

    private weak var privateDelegate: PurchasesDelegate?

    /// Listener for receiving tracked feature events as dictionaries.
    /// Set this to monitor events tracked by RevenueCatUI features (paywalls, customer center).
    @_spi(Internal) public var eventsListener: EventsListener? {
        get { self.eventsManager?.eventsListener }
        set { self.eventsManager?.eventsListener = newValue }
    }

    /// Returns the existing per-instance checkpoints manager, or creates and stores one.
    @_spi(Internal)
    public func getOrCreateCheckpointsManager<Manager: AnyObject>(
        _ create: () -> Manager
    ) -> Manager {
        return self.purchasesOrchestrator.getOrCreateCheckpointsManager(create)
    }

    private let operationDispatcher: OperationDispatcher

    /**
     * Used to set the log level. Useful for debugging issues with the lovely team @RevenueCat.
     *
     * #### Related Symbols
     * - ``logHandler``
     * - ``verboseLogHandler``
     */
    @objc public static var logLevel: LogLevel {
        get { Logger.logLevel }
        set { Logger.logLevel = newValue }
    }

    /**
     * Set this property to your proxy URL before configuring ``Purchases`` *only* if you've received a proxy key value
     * from your RevenueCat contact.
     */
    @objc public static var proxyURL: URL? {
        get { SystemInfo.proxyURL }
        set { SystemInfo.proxyURL = newValue }
    }

    /**
     * Set this property to true *only* if you're transitioning an existing Mac app from the Legacy
     * Mac App Store into the Universal Store, and you've configured your RevenueCat app accordingly.
     * Contact RevenueCat support before using this.
     */
    @objc public static var forceUniversalAppStore: Bool {
        get { SystemInfo.forceUniversalAppStore }
        set { SystemInfo.forceUniversalAppStore = newValue }
    }

    /**
     * Set this property to true *only* when testing the ask-to-buy / SCA purchases flow.
     * More information [available here](https://rev.cat/ask-to-buy).
     * #### Related Articles
     * -  [Approve what kids buy with Ask to Buy](https://rev.cat/approve-kids-purchases-apple)
     */
    @available(iOS 8.0, macOS 10.14, watchOS 6.2, macCatalyst 13.0, *)
    @objc public static var simulatesAskToBuyInSandbox: Bool {
        get { StoreKit1Wrapper.simulatesAskToBuyInSandbox }
        set { StoreKit1Wrapper.simulatesAskToBuyInSandbox = newValue }
    }

    /**
     * Indicates whether the user is allowed to make payments.
     * [More information on when this might be `false` here](https://rev.cat/can-make-payments-apple)
     */
    @objc public static func canMakePayments() -> Bool { PaymentAuthorizationProvider.storeKit.canMakePayments() }

    /**
     * Set a custom log handler for redirecting logs to your own logging system.
     *
     * By default, this sends ``LogLevel/info``, ``LogLevel/warn``, and ``LogLevel/error`` messages.
     * If you wish to receive Debug level messages, set the log level to ``LogLevel/debug``.
     *
     * - Note:``verboseLogHandler`` provides additional information.
     *
     * #### Related Symbols
     * - ``verboseLogHandler``
     * - ``logLevel``
     */
    @objc public static var logHandler: LogHandler {
        get {
            return { level, message in
                self.verboseLogHandler(level, message, nil, nil, 0)
            }
        }

        set {
            self.verboseLogHandler = { level, message, _, _, _ in
                newValue(level, message)
            }
        }
    }

    /**
     * Set a custom log handler for redirecting logs to your own logging system.
     *
     * By default, this sends ``LogLevel/info``, ``LogLevel/warn``, and ``LogLevel/error`` messages.
     * If you wish to receive Debug level messages, set the log level to ``LogLevel/debug``.
     *
     * - Note: you can use ``logHandler`` if you don't need filename information.
     *
     * #### Related Symbols
     * - ``logHandler``
     * - ``logLevel``
     */
    @objc public static var verboseLogHandler: VerboseLogHandler {
        get {
            return { level, message, file, function, line in
                Logger.internalLogHandler(level, message, "", file, function, line)
            }
        }

        set {
            Logger.internalLogHandler = { level, message, _, file, function, line in
                newValue(level, message, file, function, line)
            }
        }
    }

    /// Useful for tests that override the log handler.
    internal static func restoreLogHandler() {
        Logger.internalLogHandler = Logger.defaultLogHandler
    }

    /**
     * Setting this to `true` adds additional information to the default log handler:
     *  Filename, line, and method data.
     * You can also access that information for your own logging system by using ``verboseLogHandler``.
     *
     * #### Related Symbols
     * - ``verboseLogHandler``
     * - ``logLevel``
     */
    @objc public static var verboseLogs: Bool {
        get { return Logger.verbose }
        set { Logger.verbose = newValue }
    }

    /// Current version of the ``Purchases`` framework.
    @objc public static var frameworkVersion: String { SystemInfo.frameworkVersion }

    @objc public let attribution: Attribution

    @objc public var purchasesAreCompletedBy: PurchasesAreCompletedBy {
        get { self.systemInfo.finishTransactions ? .revenueCat : .myApp }
        set { self.systemInfo.finishTransactions = newValue.finishTransactions }
    }

    @objc public var storeFrontCountryCode: String? {
        systemInfo.storefront?.countryCode
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    @_spi(Experimental) @objc public var storeFrontLocale: Locale? {
        systemInfo.storefront.map { storefront in
            Locale(components: .init(
                languageCode: nil,
                script: nil,
                languageRegion: .init(storefront.countryCode)
            ))
        }
    }

    private let attributionFetcher: AttributionFetcher
    private let attributionPoster: AttributionPoster
    private let _authentication: Authentication
    private let externalPurchaseManager: ExternalPurchaseManager
    private let backend: Backend
    private let deviceCache: DeviceCache
    private let paywallCache: PaywallCacheWarmingType?
    private let identityManager: IdentityManager
    private let tokenManager: TokenManager
    private let userDefaults: UserDefaults
    private let notificationCenter: NotificationCenter
    private let offeringsFactory: OfferingsFactory
    private let offeringsManager: OfferingsManager
    private let workflowManager: WorkflowManager
    private let branchResolver: BranchResolver
    private let offlineEntitlementsManager: OfflineEntitlementsManager
    private let productsManager: ProductsManagerType
    private let customerInfoManager: CustomerInfoManager
    private let eventsManager: EventsManagerType?
    private let remoteConfigManager: RemoteConfigManagerType
    private let configuredAdRewardsProvider: ConfiguredAdRewardsProvider
    private let checkpointsConfigProvider: CheckpointsConfigProviderType
    private let sdkSettingsConfigProvider: SDKSettingsConfigProviderType
    private let subscriberDimensionsConfigProvider: SubscriberDimensionsConfigProviderType

    private let _adTracker: Atomic<Any?> = .init(nil)

    /// The ad tracker for reporting ad impressions, clicks, and revenue to RevenueCat.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public var adTracker: AdTracker {
        self._adTracker.modify { cachedTracker in
            if let tracker = cachedTracker as? AdTracker {
                return tracker
            }
            let tracker = AdTracker(eventsManager: self.eventsManager,
                                    enabled: self.currentConfiguration?.adTrackingEnabled ?? true,
                                    operationDispatcher: self.operationDispatcher)
            cachedTracker = tracker
            return tracker
        }
    }

    private let trialOrIntroPriceEligibilityChecker: CachingTrialOrIntroPriceEligibilityChecker
    private let purchasedProductsFetcher: PurchasedProductsFetcherType?
    private let purchasesOrchestrator: PurchasesOrchestrator

    #if DEBUG
    private(set) var trackedDependencies: [WeakBox<AnyObject>] = []
    #endif

    private let transactionMetadataSyncHelper: TransactionMetadataSyncHelper
    private let receiptFetcher: ReceiptFetcher
    private let requestFetcher: StoreKitRequestFetcher
    private let paymentQueueWrapper: EitherPaymentQueueWrapper
    fileprivate let systemInfo: SystemInfo
    private let storeMessagesHelper: StoreMessagesHelperType?
    private var customerInfoObservationDisposable: (() -> Void)?
    private let healthManager: SDKHealthManager

    private let syncAttributesAndOfferingsIfNeededRateLimiter = RateLimiter(maxCalls: 5, period: 60)
    private let overridePreferredUILocaleRateLimiter = RateLimiter(maxCalls: 2, period: 60)
    private let diagnosticsTracker: DiagnosticsTrackerType?
    private let virtualCurrencyManager: VirtualCurrencyManagerType
    private let hostedCheckoutManager: HostedCheckoutManager
    private let multiSeatSheetsHelper: MultiSeatSheetsHelperType

    private let webBundleEventBus: WebBundleEventBus

    /// The ``Configuration`` used to configure this instance, if it was created via
    /// ``Purchases/configure(with:)-3wmd0`` (or one of its overloads). Used by
    /// ``Purchases/setDefaultInstance(_:dedupingAgainst:)`` to deduplicate subsequent
    /// `configure` calls that pass an equal ``Configuration``.
    ///
    /// `nil` when the instance is created via test paths that build `Purchases` directly with
    /// mocks instead of going through a ``Configuration``; those paths opt out of deduplication.
    internal let currentConfiguration: Configuration?

    @_spi(Internal) public let subscriptionHistoryTracker = SubscriptionHistoryTracker()

    @_spi(Internal) public let configuredStoreEnvironment: ConfiguredStoreEnvironment

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    convenience init(apiKey: String,
                     appUserID: String?,
                     userDefaults: UserDefaults? = nil,
                     applicationSupportDirectory: URL? = nil,
                     observerMode: Bool = false,
                     platformInfo: PlatformInfo? = Purchases.platformInfo,
                     responseVerificationMode: Signing.ResponseVerificationMode,
                     storeKitVersion: StoreKitVersion = .default,
                     storeKitTimeout: TimeInterval = Configuration.storeKitRequestTimeoutDefault,
                     networkTimeout: NetworkTimeout = .default,
                     dangerousSettings: DangerousSettings? = nil,
                     useExternalPurchaseCustomLinks: Bool = false,
                     enableExternalPurchasesInSimulator: Bool = true,
                     showStoreMessagesAutomatically: Bool,
                     diagnosticsEnabled: Bool = false,
                     preferredLocale: String?,
                     deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode,
                     authConfiguration: IAMConfiguration? = nil,
                     tokenStorage: (any SecureItemStorage)? = nil,
                     operationDispatcher: OperationDispatcher = .default,
                     currentConfiguration: Configuration?,
                     webBundleEventBus: WebBundleEventBus = .shared
    ) {
        if userDefaults != nil {
            Logger.debug(Strings.configure.using_custom_user_defaults)
        }

        let receiptRefreshRequestFactory = ReceiptRefreshRequestFactory()
        let fetcher = StoreKitRequestFetcher(requestFactory: receiptRefreshRequestFactory,
                                             operationDispatcher: operationDispatcher)

        let apiKeyValidationResult = Configuration.validateAndLog(apiKey: apiKey)

        let systemInfo = SystemInfo(
            platformInfo: platformInfo,
            finishTransactions: !observerMode,
            operationDispatcher: operationDispatcher,
            storeKitVersion: storeKitVersion,
            apiKey: apiKey,
            apiKeyValidationResult: apiKeyValidationResult,
            responseVerificationMode: responseVerificationMode,
            dangerousSettings: dangerousSettings,
            useExternalPurchaseCustomLinks: useExternalPurchaseCustomLinks,
            enableExternalPurchasesInSimulator: enableExternalPurchasesInSimulator,
            deviceIdentifierCollectionMode: deviceIdentifierCollectionMode,
            preferredLocalesProvider: PreferredLocalesProvider(preferredLocaleOverride: preferredLocale)
        )

        apiKeyValidationResult.checkForSimulatedStoreAPIKeyInRelease(systemInfo: systemInfo, apiKey: apiKey)

        let receiptFetcher = ReceiptFetcher(requestFetcher: fetcher, systemInfo: systemInfo)
        let eTagManager = ETagManager()
        let accessGroup = authConfiguration?.keychainAccessGroup.map {
            Keychain.AccessGroup(accessGroup: $0, appIdentifier: apiKey)
        }
        let tokenManager = TokenManager(enabled: authConfiguration != nil,
                                        storage: tokenStorage ?? Keychain(access: accessGroup))
        let attributionTypeFactory = AttributionTypeFactory()
        let attributionFetcher = AttributionFetcher(attributionFactory: attributionTypeFactory, systemInfo: systemInfo)
        let userDefaults = userDefaults ?? UserDefaults.computeDefault()
        let deviceCache = DeviceCache(systemInfo: systemInfo, userDefaults: userDefaults)
        let subscriberDimensionsStore = SubscriberDimensionsStore(deviceCache: deviceCache)

        let diagnosticsFileHandler: DiagnosticsFileHandlerType? = {
            guard dangerousSettings?.uiPreviewMode != true,
                  #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) else { return nil }
            return DiagnosticsFileHandler()
        }()

        let diagnosticsTracker: DiagnosticsTrackerType? = {
            if let handler = diagnosticsFileHandler, #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
                return DiagnosticsTracker(
                    diagnosticsFileHandler: handler,
                    collectionDecision: initialDiagnosticsCollectionDecision(
                        remoteConfigEnabled: systemInfo.remoteConfigEnabled
                    )
                )
            } else {
                if diagnosticsEnabled {
                    Logger.error(Strings.diagnostics.could_not_create_diagnostics_tracker)
                }
            }
            return nil
        }()

        let purchasedProductsFetcher = OfflineCustomerInfoCreator.createPurchasedProductsFetcherIfAvailable(
            diagnosticsTracker: diagnosticsTracker
        )
        let transactionFetcher: StoreKit2TransactionFetcherType = systemInfo.isSimulatedStoreAPIKey
            ? SimulatedStoreTransactionFetcher()
            : StoreKit2TransactionFetcher(diagnosticsTracker: diagnosticsTracker)

        let remoteConfigDiskCache = systemInfo.remoteConfigEnabled ? RemoteConfigDiskCache() : nil
        let apiSourceProvider = RemoteConfigSourceProvider(topicStore: remoteConfigDiskCache)

        // One instance for every request kind that consults the per-host fail-fast memory: both backend
        // HTTPClients and the blob downloader.
        let requestTimeoutManager = HTTPRequestTimeoutManager(networkTimeout: networkTimeout)

        let offlineEntitlementsManager = OfflineEntitlementsManager(
            deviceCache: deviceCache,
            systemInfo: systemInfo
        )
        let offlineCustomerInfoCreator = OfflineCustomerInfoCreator.createIfAvailable(
            with: purchasedProductsFetcher,
            productEntitlementMappingFetcher: offlineEntitlementsManager,
            tracker: diagnosticsTracker,
            observerMode: observerMode,
            customEntitlementComputation: systemInfo.dangerousSettings.customEntitlementComputation
        )
        let backend = Backend(
            systemInfo: systemInfo,
            httpClientTimeout: networkTimeout,
            eTagManager: eTagManager,
            tokenManager: tokenManager,
            operationDispatcher: operationDispatcher,
            attributionFetcher: attributionFetcher,
            offlineCustomerInfoCreator: offlineCustomerInfoCreator,
            diagnosticsTracker: diagnosticsTracker,
            apiSourceProvider: apiSourceProvider,
            timeoutManager: requestTimeoutManager,
            subscriberDimensionsStore: subscriberDimensionsStore
        )

        let paymentQueueWrapper: EitherPaymentQueueWrapper = systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable
            ? .right(.init())
            : .left(.init(
                operationDispatcher: operationDispatcher,
                observerMode: observerMode,
                sandboxEnvironmentDetector: systemInfo,
                diagnosticsTracker: diagnosticsTracker
            ))

        let simulatedStorePurchaseHandler = SimulatedStorePurchaseHandler(systemInfo: systemInfo)

        let offeringsFactory = OfferingsFactory(systemInfo: systemInfo)
        let receiptParser = PurchasesReceiptParser.default
        let transactionsManager = TransactionsManager(receiptParser: receiptParser)

        let productsManager = CachingProductsManager(
            manager: ProductsManagerFactory.createManager(apiKeyValidationResult: apiKeyValidationResult,
                                                          diagnosticsTracker: diagnosticsTracker,
                                                          systemInfo: systemInfo,
                                                          backend: backend,
                                                          deviceCache: deviceCache,
                                                          requestTimeout: storeKitTimeout)
        )

        let localTransactionMetadataStore = LocalTransactionMetadataStore(
            apiKey: apiKey,
            applicationSupportDirectory: applicationSupportDirectory
        )
        let transactionPoster = TransactionPoster(
            productsManager: productsManager,
            receiptFetcher: receiptFetcher,
            transactionFetcher: transactionFetcher,
            backend: backend,
            paymentQueueWrapper: paymentQueueWrapper,
            systemInfo: systemInfo,
            operationDispatcher: operationDispatcher,
            localTransactionMetadataStore: localTransactionMetadataStore
        )

        let customerInfoManager: CustomerInfoManager
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            customerInfoManager = CustomerInfoManager(offlineEntitlementsManager: offlineEntitlementsManager,
                                                      operationDispatcher: operationDispatcher,
                                                      deviceCache: deviceCache,
                                                      backend: backend,
                                                      transactionFetcher: transactionFetcher,
                                                      transactionPoster: transactionPoster,
                                                      systemInfo: systemInfo,
                                                      diagnosticsTracker: diagnosticsTracker)
        } else {
            customerInfoManager = CustomerInfoManager(offlineEntitlementsManager: offlineEntitlementsManager,
                                                      operationDispatcher: operationDispatcher,
                                                      deviceCache: deviceCache,
                                                      backend: backend,
                                                      transactionFetcher: transactionFetcher,
                                                      transactionPoster: transactionPoster,
                                                      systemInfo: systemInfo)
        }

        let attributionDataMigrator = AttributionDataMigrator()
        let subscriberAttributesManager = SubscriberAttributesManager(
            backend: backend,
            deviceCache: deviceCache,
            operationDispatcher: operationDispatcher,
            attributionFetcher: attributionFetcher,
            attributionDataMigrator: attributionDataMigrator,
            deviceIdentifierCollectionMode: deviceIdentifierCollectionMode)
        let identityManager = IdentityManager(deviceCache: deviceCache,
                                              systemInfo: systemInfo,
                                              backend: backend,
                                              customerInfoManager: customerInfoManager,
                                              tokenManager: tokenManager,
                                              attributeSyncing: subscriberAttributesManager,
                                              appUserID: appUserID
        )
        customerInfoManager.currentUserProvider = identityManager
        let remoteConfigManager: RemoteConfigManagerType = {
            guard let remoteConfigDiskCache else { return NoOpRemoteConfigManager() }

            let blobStore = RemoteConfigBlobStore()
            let blobFetcher = RemoteConfigBlobFetcher(
                blobStore: blobStore,
                sourceProvider: apiSourceProvider,
                downloader: URLSessionRemoteConfigBlobDownloader(timeoutManager: requestTimeoutManager)
            )

            return RemoteConfigManager(
                remoteConfigAPI: backend.remoteConfigAPI,
                diskCache: remoteConfigDiskCache,
                blobStore: blobStore,
                blobFetcher: blobFetcher,
                // Workflow prewarming can outlive Purchases. Avoid retaining IdentityManager and its dependencies.
                currentUserProvider: deviceCache,
                cacheDurationInSeconds: { isAppBackgrounded in
                    deviceCache.cacheDurationInSeconds(isAppBackgrounded: isAppBackgrounded)
                }
            )
        }()
        identityManager.remoteConfigManager = remoteConfigManager
        // Use the cache so IAM token lookup doesn't depend on retaining IdentityManager.
        tokenManager.currentUserProvider = deviceCache

        let authentication = Authentication(backend: backend,
                                            identityManager: identityManager,
                                            tokenManager: tokenManager,
                                            operationDispatcher: operationDispatcher,
                                            systemInfo: systemInfo)
        authentication.delegate = authConfiguration?.delegate

        let eventsManager: EventsManagerType?
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *),
           let featureEventStore = FeatureEventStore.createDefault(
            persistenceDirectory: applicationSupportDirectory
           ) {
            eventsManager = EventsManager(
                internalAPI: backend.internalAPI,
                // Use the cache so delayed flushes don't retain IdentityManager and its dependencies.
                userProvider: deviceCache,
                store: featureEventStore,
                systemInfo: systemInfo,
                adEventStore: AdEventStore.createDefault(
                    persistenceDirectory: applicationSupportDirectory
                )
            )
            Logger.verbose(Strings.paywalls.event_manager_initialized)
        } else {
            Logger.verbose(Strings.paywalls.event_manager_not_initialized_not_available)
            eventsManager = nil
        }

        let attributionPoster = AttributionPoster(deviceCache: deviceCache,
                                                  currentUserProvider: identityManager,
                                                  backend: backend,
                                                  attributionFetcher: attributionFetcher,
                                                  subscriberAttributesManager: subscriberAttributesManager,
                                                  systemInfo: systemInfo)
        let subscriberAttributes = Attribution(subscriberAttributesManager: subscriberAttributesManager,
                                               currentUserProvider: identityManager,
                                               attributionPoster: attributionPoster,
                                               systemInfo: systemInfo)
        let introCalculator = IntroEligibilityCalculator(productsManager: productsManager, receiptParser: receiptParser)

        let trialOrIntroPriceChecker = CachingTrialOrIntroPriceEligibilityChecker(
            checker: TrialOrIntroPriceEligibilityChecker(systemInfo: systemInfo,
                                                         receiptFetcher: receiptFetcher,
                                                         introEligibilityCalculator: introCalculator,
                                                         backend: backend,
                                                         currentUserProvider: deviceCache,
                                                         operationDispatcher: operationDispatcher,
                                                         productsManager: productsManager,
                                                         diagnosticsTracker: diagnosticsTracker,
                                                         groupEligibilityCache: .init())
        )

        let paywallCache: PaywallCacheWarmingType?

        if #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *) {
            paywallCache = PaywallCacheWarming(
                introEligibiltyChecker: trialOrIntroPriceChecker,
                preferredLocalesProvider: { systemInfo.preferredLocales }
            )
        } else {
            paywallCache = nil
        }

        let uiConfigProvider = UiConfigProvider(manager: remoteConfigManager)
        let workflowsConfigProvider = WorkflowsConfigProvider(
            manager: remoteConfigManager,
            uiConfigProvider: uiConfigProvider
        )
        let checkpointsConfigProvider = CheckpointsConfigProvider(manager: remoteConfigManager)
        let audiencesConfigProvider = AudiencesConfigProvider(manager: remoteConfigManager)
        let sdkSettingsConfigProvider = SDKSettingsConfigProvider(manager: remoteConfigManager)
        let subscriberDimensionsConfigProvider = SubscriberDimensionsConfigProvider(manager: remoteConfigManager)

        let workflowManager = WorkflowManager(
            workflowsConfigProvider: workflowsConfigProvider,
            paywallCache: paywallCache,
            operationDispatcher: operationDispatcher
        )

        let offeringsManager = OfferingsManager(deviceCache: deviceCache,
                                                operationDispatcher: operationDispatcher,
                                                systemInfo: systemInfo,
                                                backend: backend,
                                                offeringsFactory: offeringsFactory,
                                                productsManager: productsManager,
                                                diagnosticsTracker: diagnosticsTracker,
                                                remoteConfigManager: systemInfo.remoteConfigEnabled
                                                ? remoteConfigManager
                                                : nil,
                                                uiConfigProvider: systemInfo.remoteConfigEnabled
                                                ? uiConfigProvider
                                                : nil,
                                                sdkSettingsConfigProvider: sdkSettingsConfigProvider,
                                                workflowAssetPrewarmer: systemInfo.remoteConfigEnabled
                                                ? workflowManager
                                                : nil)
        let manageSubsHelper = ManageSubscriptionsHelper(systemInfo: systemInfo,
                                                         customerInfoManager: customerInfoManager,
                                                         currentUserProvider: identityManager)

        let multiSeatSheetsHelper = MultiSeatSheetsHelper(systemInfo: systemInfo,
                                                          transactionFetcher: transactionFetcher)

        let beginRefundRequestHelper = BeginRefundRequestHelper(systemInfo: systemInfo,
                                                                customerInfoManager: customerInfoManager,
                                                                currentUserProvider: identityManager)

        let storeMessagesHelper: StoreMessagesHelperType?

        #if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS
        if #available(iOS 16.0, *) {
            storeMessagesHelper = StoreMessagesHelper(systemInfo: systemInfo,
                                                      showStoreMessagesAutomatically: showStoreMessagesAutomatically)
        } else {
            storeMessagesHelper = nil
        }
        #else
        storeMessagesHelper = nil
        #endif

        let winBackOfferEligibilityCalculator: WinBackOfferEligibilityCalculatorType?
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            winBackOfferEligibilityCalculator = WinBackOfferEligibilityCalculator(systemInfo: systemInfo)
        } else {
            winBackOfferEligibilityCalculator = nil
        }

        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: systemInfo)

        let notificationCenter: NotificationCenter = .default
        let checkpointResolver: CheckpointWorkflowResolver
        let branchResolver: BranchResolver
        if systemInfo.remoteConfigEnabled {
            remoteConfigManager.addConfigLifecycleObservers([
                checkpointsConfigProvider,
                audiencesConfigProvider,
                sdkSettingsConfigProvider,
                subscriberDimensionsConfigProvider
            ])
            RulesEngine.setLogger(RulesEngineLoggerBridge())
            let localRulesEvaluator = LocalRulesEvaluator(
                dimensionProviders: [
                    DeviceDimensionProvider(systemInfo: systemInfo),
                    StoreDimensionProvider(),
                    CustomerInfoDimensionProvider(
                        currentAppUserIDProvider: { identityManager.currentAppUserID },
                        customerInfoProvider: { appUserID in
                            try await withCheckedThrowingContinuation { continuation in
                                customerInfoManager.customerInfo(
                                    appUserID: appUserID,
                                    fetchPolicy: .default,
                                    trackDiagnostics: false,
                                    completion: { result in continuation.resume(with: result) }
                                )
                            }
                        }
                    ),
                    SubscriberAttributesDimensionProvider(
                        deviceCache: deviceCache,
                        currentUserProvider: identityManager
                    ),
                    SubscriberDimensionsProvider(
                        store: subscriberDimensionsStore,
                        currentUserProvider: identityManager,
                        configProvider: subscriberDimensionsConfigProvider
                    )
                ],
                currentAppUserIDProvider: { identityManager.currentAppUserID }
            )
            #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
            checkpointResolver = DisabledCheckpointWorkflowResolver()
            #else
            let deliveryHistory = CheckpointDeliveryHistory(
                apiKey: apiKey, persistenceDirectory: applicationSupportDirectory, deviceCache: deviceCache
            )
            checkpointResolver = DefaultCheckpointWorkflowResolver(
                checkpointsConfigProvider: checkpointsConfigProvider,
                audiencesConfigProvider: audiencesConfigProvider,
                localRulesEvaluator: localRulesEvaluator,
                workflowManager: workflowManager,
                offeringsProvider: {
                    try await withCheckedThrowingContinuation { continuation in
                        offeringsManager.offerings(
                            appUserID: identityManager.currentAppUserID,
                            trackDiagnostics: false,
                            completion: { result in continuation.resume(with: result) }
                        )
                    }
                },
                deliveryHistory: deliveryHistory,
                trackWorkflowEvent: { event in
                    if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
                        await eventsManager?.track(featureEvent: event)
                    }
                }
            )
            #endif
            branchResolver = DefaultBranchResolver(
                audiencesConfigProvider: audiencesConfigProvider,
                localRulesEvaluator: localRulesEvaluator
            )
        } else {
            checkpointResolver = DisabledCheckpointWorkflowResolver()
            branchResolver = DisabledBranchResolver()
        }
        let purchasesOrchestrator: PurchasesOrchestrator = {
            if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
                let diagnosticsSynchronizer: DiagnosticsSynchronizer?
                if let diagnosticsFileHandler = diagnosticsFileHandler {
                    let synchronizedUserDefaults = SynchronizedUserDefaults(userDefaults: userDefaults)
                    diagnosticsSynchronizer = DiagnosticsSynchronizer(
                        internalAPI: backend.internalAPI,
                        handler: diagnosticsFileHandler,
                        tracker: diagnosticsTracker,
                        userDefaults: synchronizedUserDefaults,
                        collectionDecision: initialDiagnosticsCollectionDecision(
                            remoteConfigEnabled: systemInfo.remoteConfigEnabled
                        )
                    )
                    Task {
                        await diagnosticsFileHandler.updateDelegate(diagnosticsSynchronizer)
                    }
                } else {
                    if diagnosticsEnabled {
                        Logger.error(Strings.diagnostics.could_not_create_diagnostics_tracker)
                    }
                    diagnosticsSynchronizer = nil
                }
                let storeKit2ObserverModePurchaseDetector = StoreKit2ObserverModePurchaseDetector(
                    deviceCache: deviceCache,
                    allTransactionsProvider: SK2AllTransactionsProvider()
                )

                return .init(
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
                    currentUserProvider: identityManager,
                    transactionsManager: transactionsManager,
                    deviceCache: deviceCache,
                    offeringsManager: offeringsManager,
                    manageSubscriptionsHelper: manageSubsHelper,
                    beginRefundRequestHelper: beginRefundRequestHelper,
                    storeKit2TransactionListener: StoreKit2TransactionListener(delegate: nil,
                                                                               diagnosticsTracker: diagnosticsTracker),
                    storeKit2StorefrontListener: StoreKit2StorefrontListener(
                        delegate: nil,
                        userDefaults: userDefaults
                    ),
                    storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                    storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                    storeMessagesHelper: storeMessagesHelper,
                    diagnosticsSynchronizer: diagnosticsSynchronizer,
                    diagnosticsTracker: diagnosticsTracker,
                    winBackOfferEligibilityCalculator: winBackOfferEligibilityCalculator,
                    eventsManager: eventsManager,
                    webPurchaseRedemptionHelper: WebPurchaseRedemptionHelper(backend: backend,
                                                                             identityManager: identityManager,
                                                                             customerInfoManager: customerInfoManager),
                    checkpointResolver: checkpointResolver
                )
            } else {
                return .init(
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
                    currentUserProvider: identityManager,
                    transactionsManager: transactionsManager,
                    deviceCache: deviceCache,
                    offeringsManager: offeringsManager,
                    manageSubscriptionsHelper: manageSubsHelper,
                    beginRefundRequestHelper: beginRefundRequestHelper,
                    storeMessagesHelper: storeMessagesHelper,
                    diagnosticsTracker: diagnosticsTracker,
                    winBackOfferEligibilityCalculator: winBackOfferEligibilityCalculator,
                    eventsManager: eventsManager,
                    storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                    webPurchaseRedemptionHelper: WebPurchaseRedemptionHelper(backend: backend,
                                                                             identityManager: identityManager,
                                                                             customerInfoManager: customerInfoManager),
                    checkpointResolver: checkpointResolver
                )
            }
        }()

        let virtualCurrencyManager = VirtualCurrencyManager(
            identityManager: identityManager,
            deviceCache: deviceCache,
            backend: backend,
            systemInfo: systemInfo
        )
        let healthManager = SDKHealthManager(backend: backend, identityManager: identityManager)

        let transactionMetadataSyncHelper = TransactionMetadataSyncHelper(
            customerInfoManager: customerInfoManager,
            attribution: subscriberAttributes,
            currentUserProvider: identityManager,
            operationDispatcher: operationDispatcher,
            transactionPoster: transactionPoster
        )

        self.init(appUserID: appUserID,
                  requestFetcher: fetcher,
                  receiptFetcher: receiptFetcher,
                  attributionFetcher: attributionFetcher,
                  attributionPoster: attributionPoster,
                  backend: backend,
                  paymentQueueWrapper: paymentQueueWrapper,
                  userDefaults: userDefaults,
                  notificationCenter: notificationCenter,
                  systemInfo: systemInfo,
                  offeringsFactory: offeringsFactory,
                  deviceCache: deviceCache,
                  paywallCache: paywallCache,
                  identityManager: identityManager,
                  tokenManager: tokenManager,
                  authentication: authentication,
                  subscriberAttributes: subscriberAttributes,
                  operationDispatcher: operationDispatcher,
                  customerInfoManager: customerInfoManager,
                  eventsManager: eventsManager,
                  productsManager: productsManager,
                  offeringsManager: offeringsManager,
                  workflowManager: workflowManager,
                  branchResolver: branchResolver,
                  remoteConfigManager: remoteConfigManager,
                  checkpointsConfigProvider: checkpointsConfigProvider,
                  sdkSettingsConfigProvider: sdkSettingsConfigProvider,
                  subscriberDimensionsConfigProvider: subscriberDimensionsConfigProvider,
                  offlineEntitlementsManager: offlineEntitlementsManager,
                  purchasesOrchestrator: purchasesOrchestrator,
                  purchasedProductsFetcher: purchasedProductsFetcher,
                  trialOrIntroPriceEligibilityChecker: trialOrIntroPriceChecker,
                  storeMessagesHelper: storeMessagesHelper,
                  diagnosticsTracker: diagnosticsTracker,
                  virtualCurrencyManager: virtualCurrencyManager,
                  healthManager: healthManager,
                  transactionMetadataSyncHelper: transactionMetadataSyncHelper,
                  currentConfiguration: currentConfiguration,
                  webBundleEventBus: webBundleEventBus,
                  multiSeatSheetsHelper: multiSeatSheetsHelper
        )

        #if DEBUG
        if ProcessInfo.isRunningIntegrationTests {
            // CustomerInfoManager can post unfinished transactions after the orchestrator deallocates.
            self.trackedDependencies = [WeakBox(purchasesOrchestrator), WeakBox(transactionPoster)]
        }
        #endif
    }

    // swiftlint:disable:next function_body_length
    init(appUserID: String?,
         requestFetcher: StoreKitRequestFetcher,
         receiptFetcher: ReceiptFetcher,
         attributionFetcher: AttributionFetcher,
         attributionPoster: AttributionPoster,
         backend: Backend,
         paymentQueueWrapper: EitherPaymentQueueWrapper,
         userDefaults: UserDefaults,
         notificationCenter: NotificationCenter,
         systemInfo: SystemInfo,
         offeringsFactory: OfferingsFactory,
         deviceCache: DeviceCache,
         paywallCache: PaywallCacheWarmingType?,
         identityManager: IdentityManager,
         tokenManager: TokenManager,
         authentication: Authentication,
         subscriberAttributes: Attribution,
         operationDispatcher: OperationDispatcher,
         customerInfoManager: CustomerInfoManager,
         eventsManager: EventsManagerType?,
         productsManager: ProductsManagerType,
         offeringsManager: OfferingsManager,
         workflowManager: WorkflowManager,
         branchResolver: BranchResolver = DisabledBranchResolver(),
         remoteConfigManager: RemoteConfigManagerType,
         checkpointsConfigProvider: CheckpointsConfigProviderType,
         sdkSettingsConfigProvider: SDKSettingsConfigProviderType,
         subscriberDimensionsConfigProvider: SubscriberDimensionsConfigProviderType,
         offlineEntitlementsManager: OfflineEntitlementsManager,
         purchasesOrchestrator: PurchasesOrchestrator,
         purchasedProductsFetcher: PurchasedProductsFetcherType?,
         trialOrIntroPriceEligibilityChecker: CachingTrialOrIntroPriceEligibilityChecker,
         storeMessagesHelper: StoreMessagesHelperType?,
         diagnosticsTracker: DiagnosticsTrackerType?,
         virtualCurrencyManager: VirtualCurrencyManagerType,
         healthManager: SDKHealthManager,
         transactionMetadataSyncHelper: TransactionMetadataSyncHelper,
         currentConfiguration: Configuration?,
         webBundleEventBus: WebBundleEventBus,
         multiSeatSheetsHelper: MultiSeatSheetsHelperType
    ) {
        self.webBundleEventBus = webBundleEventBus

        self.configuredStoreEnvironment = .init(systemInfo: systemInfo)

        if systemInfo.dangerousSettings.customEntitlementComputation {
            Logger.info(Strings.configure.custom_entitlements_computation_enabled)
        }

        if systemInfo.dangerousSettings.customEntitlementComputation
            && appUserID == nil && identityManager.currentUserIsAnonymous {
            fatalError(Strings.configure.custom_entitlements_computation_enabled_but_no_app_user_id.description)
        }

        Logger.debug(Strings.configure.debug_enabled)
        if systemInfo.observerMode {
            Logger.debug(Strings.configure.observer_mode_enabled)
        }
        Logger.debug(Strings.configure.sdk_version(Self.frameworkVersion))
        Logger.debug(Strings.configure.bundle_id(SystemInfo.bundleIdentifier))
        Logger.debug(Strings.configure.system_version(SystemInfo.systemVersion))
        Logger.debug(Strings.configure.is_simulator(SystemInfo.isRunningInSimulator,
                                                    apiKeyValidationResult: systemInfo.apiKeyValidationResult))
        Logger.user(Strings.configure.initial_app_user_id(isSet: appUserID != nil))
        Logger.debug(Strings.configure.response_verification_mode(systemInfo.responseVerificationMode))
        Logger.debug(Strings.configure.storekit_version(systemInfo.storeKitVersion))

        self.requestFetcher = requestFetcher
        self.receiptFetcher = receiptFetcher
        self.attributionFetcher = attributionFetcher
        self.attributionPoster = attributionPoster
        self.backend = backend
        self.paymentQueueWrapper = paymentQueueWrapper
        self.offeringsFactory = offeringsFactory
        self.deviceCache = deviceCache
        self.paywallCache = paywallCache
        self.identityManager = identityManager
        self.tokenManager = tokenManager
        self.userDefaults = userDefaults
        self.notificationCenter = notificationCenter
        self.systemInfo = systemInfo
        self.attribution = subscriberAttributes
        self.operationDispatcher = operationDispatcher
        self.customerInfoManager = customerInfoManager
        self.eventsManager = eventsManager
        self.productsManager = productsManager
        self.offeringsManager = offeringsManager
        self.workflowManager = workflowManager
        self.branchResolver = branchResolver
        self.remoteConfigManager = systemInfo.remoteConfigEnabled
            ? remoteConfigManager
            : NoOpRemoteConfigManager()
        self.configuredAdRewardsProvider = ConfiguredAdRewardsProvider(manager: self.remoteConfigManager)
        self.checkpointsConfigProvider = checkpointsConfigProvider
        self.sdkSettingsConfigProvider = sdkSettingsConfigProvider
        self.subscriberDimensionsConfigProvider = subscriberDimensionsConfigProvider
        self.offlineEntitlementsManager = offlineEntitlementsManager
        self.purchasesOrchestrator = purchasesOrchestrator
        self.purchasedProductsFetcher = purchasedProductsFetcher
        self.trialOrIntroPriceEligibilityChecker = trialOrIntroPriceEligibilityChecker
        self.storeMessagesHelper = storeMessagesHelper
        self.diagnosticsTracker = diagnosticsTracker
        self.virtualCurrencyManager = virtualCurrencyManager
        self.healthManager = healthManager
        self.transactionMetadataSyncHelper = transactionMetadataSyncHelper
        self.currentConfiguration = currentConfiguration
        self._authentication = authentication
        let externalPurchaseManager = ExternalPurchaseManager(
            customLink: StoreKitExternalPurchaseCustomLink(),
            externalPurchaseTokenAPI: backend.externalPurchaseTokenAPI,
            currentUserProvider: identityManager,
            settingsProvider: self.sdkSettingsConfigProvider,
            systemInfo: systemInfo
        )
        self.externalPurchaseManager = externalPurchaseManager
        self.hostedCheckoutManager = HostedCheckoutManager(
            externalPurchaseManager: externalPurchaseManager,
            webBillingAPI: backend.webBilling,
            currentUserProvider: identityManager,
            poller: HostedCheckoutPoller.makeDefault(webBillingAPI: backend.webBilling)
        )
        self.multiSeatSheetsHelper = multiSeatSheetsHelper

        super.init()
        self._authentication.internalDelegate = self

        self.identityManager.remoteConfigManager = self.remoteConfigManager
        if self.systemInfo.remoteConfigEnabled {
            self.offlineEntitlementsManager.setProductEntitlementMappingTopicProvider(
                ProductEntitlementMappingTopicProvider(manager: self.remoteConfigManager)
            )
        }

        Logger.verbose(Strings.configure.purchases_init(self, paymentQueueWrapper))

        #if os(iOS) || targetEnvironment(macCatalyst) || os(macOS)
        if #available(iOS 16.4, macOS 14.4, *), systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable {
            purchasesOrchestrator.setSK2PurchaseIntentListener(StoreKit2PurchaseIntentListener())
        }
        #endif

        self.purchasesOrchestrator.delegate = self
        self.sdkSettingsConfigProvider.delegate = self
        if !self.systemInfo.remoteConfigEnabled {
            self.setDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: nil)
        }
        #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.attribution.syncAttributesAndOfferingsIfNeededHandler = { completion in
            completion(nil, NewErrorUtils.featureNotAvailableInCustomEntitlementsComputationModeError().asPublicError)
        }
        #else
        self.attribution.syncAttributesAndOfferingsIfNeededHandler = { [weak self] completion in
            guard let self else {
                completion(nil, nil)
                return
            }
            self.syncAttributesAndOfferingsIfNeeded(completion: completion)
        }
        #endif

        // Don't update caches or run health checks in the background to avoid too many users
        // hitting the backend concurrently when launched through a notification at the same time.
        self.performInitialForegroundSetup()

        if self.systemInfo.dangerousSettings.autoSyncPurchases {
            self.paymentQueueWrapper.sk1Wrapper?.delegate = purchasesOrchestrator
        } else {
            Logger.warn(Strings.configure.autoSyncPurchasesDisabled)
        }

        /// If SK1 is not enabled, `PaymentQueueWrapper` needs to handle transactions
        /// for promotional offers to work.
        self.paymentQueueWrapper.sk2Wrapper?.delegate = purchasesOrchestrator

        self.subscribeToAppStateNotifications()

        self.attributionPoster.postPostponedAttributionDataIfNeeded()

        self.customerInfoObservationDisposable = customerInfoManager.monitorChanges { [weak self] old, new in
            guard let self = self else { return }
            self.handleCustomerInfoChanged(from: old, to: new)
        }

        self.transactionMetadataSyncHelper.syncIfNeeded(
            allowSharingAppStoreAccount: purchasesOrchestrator.allowSharingAppStoreAccount
        )
    }

    deinit {
        Logger.verbose(Strings.configure.purchases_deinit(self))

        self.notificationCenter.removeObserver(self)
        self.paymentQueueWrapper.sk1Wrapper?.delegate = nil
        self.paymentQueueWrapper.sk2Wrapper?.delegate = nil
        self.purchasesOrchestrator.close()
        self.offlineEntitlementsManager.close()
        self.remoteConfigManager.close()
        self.customerInfoObservationDisposable?()
        self.privateDelegate = nil
    }

    static func clearSingleton() {
        self.purchases.modify { purchases in
            purchases?.purchasesOrchestrator.close()
            purchases?.delegate = nil
            purchases = nil
        }
    }

    /// - Parameter purchases: this is an `@autoclosure` to be able to clear the previous instance
    /// from memory before creating the new one. It is also not evaluated when ``dedupingAgainst``
    /// matches the current instance's configuration, avoiding an unnecessary allocation.
    /// - Parameter configuration: when non-`nil`, and the current instance was configured with an
    /// equal ``Configuration``, the existing instance is returned and ``purchases`` is not invoked.
    /// Test paths that install a pre-built `Purchases` directly leave this `nil` and the historical
    /// "replace and warn" behavior is preserved.
    @discardableResult
    static func setDefaultInstance(
        _ purchases: @autoclosure () -> Purchases,
        dedupingAgainst configuration: Configuration? = nil
    ) -> Purchases {
        let (newInstance, didConfigure): (Purchases, Bool) = self.purchases.modify { currentInstance in
            if let configuration,
               let existingInstance = currentInstance,
               existingInstance.currentConfiguration == configuration {
                Logger.info(Strings.configure.instance_already_exists_with_same_config)
                return (existingInstance, false)
            }

            if currentInstance != nil {
                #if DEBUG
                if ProcessInfo.isRunningRevenueCatTests {
                    preconditionFailure(Strings.configure.purchase_instance_already_set.description)
                }
                #endif
                Logger.info(Strings.configure.purchase_instance_already_set)

                // Clear existing instance to avoid multiple concurrent instances in memory.
                currentInstance?.purchasesOrchestrator.close()
                currentInstance = nil
            }

            let newInstance = purchases()
            currentInstance = newInstance
            return (newInstance, true)
        }

        // Outside the singleton lock so RevenueCatUI can safely use ``Purchases/shared``.
        if didConfigure {
            PurchasesConfiguredNotifier.notify()
        }

        return newInstance
    }

}

// MARK: Attribution

extension Purchases {

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    private func post(attributionData data: [String: Any],
                      fromNetwork network: AttributionNetwork,
                      forNetworkUserId networkUserId: String?) {
        attributionPoster.post(attributionData: data, fromNetwork: network, networkUserId: networkUserId)
    }
    #endif
}

// MARK: Identity

public extension Purchases {

    /// Parses a deep link URL to verify it's a RevenueCat web purchase redemption link
    /// - Seealso: ``Purchases/redeemWebPurchase(_:)``
    @objc static func parseAsWebPurchaseRedemption(_ url: URL) -> WebPurchaseRedemption? {
        return DeepLinkParser.parseAsWebPurchaseRedemption(url)
    }

    @objc var appUserID: String { self.identityManager.currentAppUserID }

    @objc var isAnonymous: Bool { self.identityManager.currentUserIsAnonymous }

    @objc var isSandbox: Bool { return self.systemInfo.isSandbox }

    @objc func getOfferings(completion: @escaping (Offerings?, PublicError?) -> Void) {
        self.getOfferings(fetchPolicy: .default, completion: completion)
    }

    internal func getOfferings(
        fetchPolicy: OfferingsManager.FetchPolicy,
        fetchCurrent: Bool = false,
        completion: @escaping (Offerings?, PublicError?) -> Void
    ) {
        self.offeringsManager.offerings(appUserID: self.appUserID,
                                        fetchPolicy: fetchPolicy,
                                        fetchCurrent: fetchCurrent) { [weak self] result in
            if #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *),
               let offerings = result.value {
                self?.scheduleCachePrewarming(offerings: offerings)
            }
            completion(result.value, result.error?.asPublicError)
        }
    }

    func offerings() async throws -> Offerings {
        return try await self.offerings(fetchPolicy: .default)
    }

    var cachedOfferings: Offerings? {
        return self.offeringsManager.cachedOfferings
    }

    @_spi(Internal)
    func workflow(forOfferingIdentifier offeringID: String) async throws -> WorkflowDataResult {
        return try await self.workflowManager.getWorkflow(forOfferingId: offeringID)
    }

    /// Waits for an in-flight refresh on a presentation miss without downloading the workflow body.
    @_spi(Internal)
    func workflowIDForPresentation(offeringID: String) async throws -> String {
        return try await self.workflowManager.resolveWorkflowID(forOfferingId: offeringID, retryOnMiss: true)
    }

    @_spi(Internal)
    func workflowPreview(
        workflowID: String,
        token: String,
        selection: [String: String]
    ) async throws -> WorkflowDataResult {
        let workflow = try await self.backend.workflowPreview(appUserID: self.appUserID,
                                                              workflowID: workflowID,
                                                              token: token,
                                                              selection: selection)
        guard let config = await UiConfigProvider(manager: self.remoteConfigManager).getUiConfig() else {
            throw WorkflowError.uiConfigUnavailable(workflowId: workflowID)
        }
        return WorkflowDataResult(workflow: workflow, uiConfig: config, enrolledVariants: nil)
    }

    /// Loads a workflow directly by its resolved identifier.
    @_spi(Internal)
    func workflow(forWorkflowIdentifier workflowID: String) async throws -> WorkflowDataResult {
        return try await self.workflowManager.getWorkflow(workflowId: workflowID)
    }

    @_spi(Internal)
    func cachedWorkflow(forOfferingIdentifier offeringID: String) -> WorkflowDataResult? {
        return self.workflowManager.cachedWorkflow(forOfferingId: offeringID)
    }

    @_spi(Internal)
    func resolveBranch(
        _ branch: WorkflowBranch,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CheckpointValue]
    ) async -> WorkflowStepID {
        return await self.branchResolver.resolve(
            branch,
            entryCheckpointIdentifier: entryCheckpointIdentifier,
            customVariables: customVariables
        )
    }

    /// Resolves a checkpoint with the trace ID allocated by its caller.
    @_spi(Internal)
    func resolveCheckpoint(
        identifier: String,
        params: CheckpointParams,
        traceID: String
    ) async throws -> CheckpointResolution {
        return try await self.purchasesOrchestrator.resolveCheckpoint(
            identifier: identifier,
            params: params,
            traceID: traceID
        )
    }

    /// App-scoped background timestamp used by the Standard Checkpoints lifecycle.
    @_spi(Internal)
    var lastStandardCheckpointBackgroundDate: Date? {
        get { return self.deviceCache.lastStandardCheckpointBackgroundDate }
        set { self.deviceCache.lastStandardCheckpointBackgroundDate = newValue }
    }

    internal func offerings(fetchPolicy: OfferingsManager.FetchPolicy) async throws -> Offerings {
        return try await self.offeringsAsync(fetchPolicy: fetchPolicy)
    }

    fileprivate func logInIfNeeded() {
        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.authentication.logInIfNeeded()
        #endif
    }

}

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

public extension Purchases {

    @_spi(Internal)
    @objc
    var authentication: Authentication { _authentication }

    @available(*, deprecated, message: """
    The appUserID passed to logIn is a constant string known at compile time.
    This is likely a programmer error. This ID is used to identify the current user.
    See https://docs.revenuecat.com/docs/user-ids for more information.
    """)
    func logIn(_ appUserID: StaticString, completion: @escaping (CustomerInfo?, Bool, PublicError?) -> Void) {
        _authentication.identifyCurrentUser(as: appUserID, completion: completion)
    }

    // Favor `StaticString` overload (`String` is not convertible to `StaticString`).
    // This allows us to provide a compile-time warning to developers who accidentally
    // call logIn with hardcoded user ids in their app
    @_disfavoredOverload
    @objc(logIn:completion:)
    func logIn(_ appUserID: String, completion: @escaping (CustomerInfo?, Bool, PublicError?) -> Void) {
        _authentication.identifyCurrentUser(as: appUserID, completion: completion)
    }

    @available(*, deprecated, message: """
    The appUserID passed to logIn is a constant string known at compile time.
    This is likely a programmer error. This ID is used to identify the current user.
    See https://docs.revenuecat.com/docs/user-ids for more information.
    """)
    func logIn(_ appUserID: StaticString) async throws -> (customerInfo: CustomerInfo, created: Bool) {
        try await _authentication.identifyCurrentUser(as: appUserID)
    }

    // Favor `StaticString` overload (`String` is not convertible to `StaticString`).
    // This allows us to provide a compile-time warning to developers who accidentally
    // call logIn with hardcoded user ids in their app
    @_disfavoredOverload
    func logIn(_ appUserID: String) async throws -> (customerInfo: CustomerInfo, created: Bool) {
        try await _authentication.identifyCurrentUser(as: appUserID)
    }

    @objc func logOut(completion: ((CustomerInfo?, PublicError?) -> Void)?) {
        _authentication.logOut(completion: completion)
    }

    func logOut() async throws -> CustomerInfo {
        return try await _authentication.logOut()
    }

    @objc func syncAttributesAndOfferingsIfNeeded(completion: @escaping (Offerings?, PublicError?) -> Void) {
        guard syncAttributesAndOfferingsIfNeededRateLimiter.shouldProceed() else {
            Logger.warn(
                Strings.identity.sync_attributes_and_offerings_rate_limit_reached(
                    maxCalls: syncAttributesAndOfferingsIfNeededRateLimiter.maxCalls,
                    period: Int(syncAttributesAndOfferingsIfNeededRateLimiter.period)
                )
            )
            self.getOfferings(fetchPolicy: .default, completion: completion)
            return
        }

        let firstBlockingError: Atomic<PublicError?> = nil
        /// Returns whether an attribute sync error should prevent offerings from being fetched.
        let shouldBlockOfferingsFetch: @Sendable (PublicError) -> Bool = { error in
            guard
                error.userInfo[NSError.UserInfoKey.backendErrorCode as String] as? Int
                    == BackendErrorCode.invalidSubscriberAttributes.rawValue,
                let attributeErrors = error.subscriberAttributesErrors,
                !attributeErrors.isEmpty
            else {
                return true
            }

            // Only `$`-prefixed errors are non-blocking: they identify reserved attributes,
            // some of which cannot be overwritten. Non-`$` keys are custom attributes,
            // so a failure means their intended values were not synced.
            return attributeErrors.keys.contains { !$0.hasPrefix("$") }
        }

        self.syncSubscriberAttributes(syncedAttribute: { error in
            // Reserved-only errors are non-blocking because those attributes cannot always be updated.
            if let error, shouldBlockOfferingsFetch(error) {
                firstBlockingError.modify {
                    $0 = $0 ?? error
                }
            }
        }, completion: {
            if let error = firstBlockingError.value {
                self.operationDispatcher.dispatchOnMainActor {
                    completion(nil, error)
                }
                return
            }

            self.systemInfo.isApplicationBackgrounded { isAppBackgrounded in
                self.remoteConfigManager.refreshRemoteConfig(
                    fetchContext: .read,
                    isAppBackgrounded: isAppBackgrounded
                )
                self.getOfferings(fetchPolicy: .default, fetchCurrent: true, completion: completion)
            }
        })
    }

    @available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.2, *)
    func syncAttributesAndOfferingsIfNeeded() async throws -> Offerings? {
        return try await syncAttributesAndOfferingsIfNeededAsync()
    }

    @objc func getStorefront(completion: @escaping GetStorefrontBlock) {
        Task {
            let storefront = await Storefront.currentStorefront
            self.operationDispatcher.dispatchOnMainActor {
                completion(storefront)
            }
        }
    }

    func getStorefront() async -> Storefront? {
        return await getStorefrontAsync()
    }

}

#endif

extension Purchases: InternalAuthenticatorDelegate {

    func authenticatorDidChangeIdentity(reason: IdentityChangeReason,
                                        didHandle: @escaping (Result<CustomerInfo, PublicError>?) -> Void) {
        switch reason {
        case .logIn:
            self.systemInfo.isApplicationBackgrounded { isAppBackgrounded in
                self.updateOfferingsCache(isAppBackgrounded: isAppBackgrounded)
                self.remoteConfigManager.refreshRemoteConfig(
                    fetchContext: .identityChange,
                    isAppBackgrounded: isAppBackgrounded
                )
                didHandle(nil)
            }

        case .logOut:
            // The web view cache retains the cache on login to support multipage paywalls and workflows,
            // and clears the cache when the current user "logs out"
            Task { await self.webBundleEventBus.clearCache() }

            // .logOut and .identified are both considered "identity changes"
            self.updateAllCaches(fetchContext: .identityChange, completion: didHandle)

        case .identified:
            // .logOut and .identified are both considered "identity changes"
            self.updateAllCaches(fetchContext: .identityChange, completion: didHandle)
        }
    }

}

// - MARK: - Custom entitlement computation API

extension Purchases {

#if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    ///
    /// Updates the current appUserID to a new one, without associating the two.
    /// - Important: This method is **only available** in Custom Entitlements Computation mode.
    /// Receipts posted by the SDK to the RevenueCat backend after calling this method will be sent
    /// with the newAppUserID.
    ///
    @objc(switchUserToNewAppUserID:)
    public func switchUser(to newAppUserID: String) {
        self.internalSwitchUser(to: newAppUserID)
    }

    /// Queries whether a purchase made by the current appUserId is allowed by the app's restore behavior.
    ///
    /// For more information, see https://www.revenuecat.com/docs/projects/restore-behavior
    ///
    /// - Parameter completion: Completion containing whether or not a purchase will be allowed and an optional error.
    ///   If the error is non-nil, the result will be `nil`.
    ///
    /// Only supported for StoreKit 2.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func isPurchaseAllowedByRestoreBehavior(
        completion: @escaping (Bool?, PublicError?) -> Void
    ) {
        Async.call(
            with: { result in
                OperationDispatcher.dispatchOnMainActor {
                    completion(result.value, result.error?.asPublicError)
                }
            },
            asyncMethod: {
                try await self.isPurchaseAllowedByRestoreBehavior()
            }
        )
    }

    /// Queries whether a purchase made by the current appUserId is allowed by the app's restore behavior.
    ///
    /// For more information, see https://www.revenuecat.com/docs/projects/restore-behavior
    ///
    /// Only supported for StoreKit 2.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func isPurchaseAllowedByRestoreBehavior() async throws -> Bool {
        try await purchasesOrchestrator.isPurchaseAllowedByRestoreBehavior()
    }

#endif

    internal func internalSwitchUser(to newAppUserID: String) {
        guard self.identityManager.currentAppUserID != newAppUserID else {
            Logger.warn(Strings.identity.switching_user_same_app_user_id(newUserID: newAppUserID))
            return
        }

        self.identityManager.switchUser(to: newAppUserID)
        Task { await self.webBundleEventBus.clearCache() }

        self.systemInfo.isApplicationBackgrounded { isBackgrounded in
            self.updateOfferingsCache(isAppBackgrounded: isBackgrounded)
            self.remoteConfigManager.refreshRemoteConfig(
                fetchContext: .identityChange,
                isAppBackgrounded: isBackgrounded
            )
        }
    }

}

// MARK: Purchasing

public extension Purchases {

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    @objc func getCustomerInfo(completion: @escaping (CustomerInfo?, PublicError?) -> Void) {
        self.getCustomerInfo(fetchPolicy: .default, completion: completion)
    }

    @objc func getCustomerInfo(
        fetchPolicy: CacheFetchPolicy,
        completion: @escaping (CustomerInfo?, PublicError?) -> Void
    ) {
        self.customerInfoManager.customerInfo(appUserID: self.appUserID,
                                              fetchPolicy: fetchPolicy,
                                              trackDiagnostics: true) { @Sendable result in
            completion(result.value, result.error?.asPublicError)
        }
    }

    func customerInfo() async throws -> CustomerInfo {
        return try await self.customerInfo(fetchPolicy: .default)
    }

    func customerInfo(fetchPolicy: CacheFetchPolicy) async throws -> CustomerInfo {
        return try await self.customerInfoAsync(fetchPolicy: fetchPolicy)
    }

    /// The cached product-to-entitlement mapping. Reading this does not initiate a fetch.
    @_spi(Internal) var cachedProductEntitlementMapping: [String: [String]]? {
        return self.deviceCache.cachedProductEntitlementMapping?.entitlementsByProduct
    }

    var cachedCustomerInfo: CustomerInfo? {
        return try? self.customerInfoManager.cachedCustomerInfo(appUserID: self.appUserID)
    }

    #endif

    var customerInfoStream: AsyncStream<CustomerInfo> {
        return self.customerInfoManager.customerInfoStream
    }

    @objc(getProductsWithIdentifiers:completion:)
    func getProducts(_ productIdentifiers: [String], completion: @escaping ([StoreProduct]) -> Void) {
        purchasesOrchestrator.products(withIdentifiers: productIdentifiers, completion: completion)
    }

    func products(_ productIdentifiers: [String]) async -> [StoreProduct] {
        return await productsAsync(productIdentifiers)
    }

    @objc(purchaseProduct:withCompletion:)
    func purchase(product: StoreProduct, completion: @escaping PurchaseCompletedBlock) {
        purchasesOrchestrator.purchase(product: product,
                                       package: nil,
                                       promotionalOffer: nil,
                                       metadata: nil,
                                       trackDiagnostics: true,
                                       completion: completion)
    }

    func purchase(product: StoreProduct) async throws -> PurchaseResultData {
        return try await purchaseAsync(product: product)
    }

    @objc(purchasePackage:withCompletion:)
    func purchase(package: Package, completion: @escaping PurchaseCompletedBlock) {
        purchasesOrchestrator.purchase(product: package.storeProduct,
                                       package: package,
                                       promotionalOffer: nil,
                                       metadata: nil,
                                       trackDiagnostics: true,
                                       completion: completion)
    }

    func purchase(package: Package) async throws -> PurchaseResultData {
        return try await purchaseAsync(package: package)
    }

    @objc func restorePurchases(completion: ((CustomerInfo?, PublicError?) -> Void)? = nil) {
        self.purchasesOrchestrator.restorePurchases { @Sendable in
            completion?($0.value, $0.error?.asPublicError)
        }
    }

    func restorePurchases() async throws -> CustomerInfo {
        return try await self.restorePurchasesAsync()
    }

    @objc(purchaseWithParams:completion:)
    func purchase(_ params: PurchaseParams, completion: @escaping PurchaseCompletedBlock) {
        purchasesOrchestrator.purchase(params: params, trackDiagnostics: true, completion: completion)
    }

    func purchase(_ params: PurchaseParams) async throws -> PurchaseResultData {
        return try await purchaseAsync(params)
    }

    @objc(purchaseProduct:withPromotionalOffer:completion:)
    func purchase(product: StoreProduct,
                  promotionalOffer: PromotionalOffer,
                  completion: @escaping PurchaseCompletedBlock) {
        purchasesOrchestrator.purchase(product: product,
                                       package: nil,
                                       promotionalOffer: promotionalOffer.signedData,
                                       metadata: nil,
                                       trackDiagnostics: true,
                                       completion: completion)
    }

    func purchase(product: StoreProduct, promotionalOffer: PromotionalOffer) async throws -> PurchaseResultData {
        return try await purchaseAsync(product: product, promotionalOffer: promotionalOffer)
    }

    @objc(purchasePackage:withPromotionalOffer:completion:)
    func purchase(package: Package, promotionalOffer: PromotionalOffer, completion: @escaping PurchaseCompletedBlock) {
        purchasesOrchestrator.purchase(product: package.storeProduct,
                                       package: package,
                                       promotionalOffer: promotionalOffer.signedData,
                                       metadata: nil,
                                       trackDiagnostics: true,
                                       completion: completion)
    }

    func purchase(package: Package, promotionalOffer: PromotionalOffer) async throws -> PurchaseResultData {
        return try await purchaseAsync(package: package, promotionalOffer: promotionalOffer)
    }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    @objc func invalidateCustomerInfoCache() {
        self.customerInfoManager.clearCustomerInfoCache(forAppUserID: appUserID)
    }

    @objc func syncPurchases(completion: ((CustomerInfo?, PublicError?) -> Void)?) {
        self.purchasesOrchestrator.syncPurchases { @Sendable in
            completion?($0.value, $0.error?.asPublicError)
        }
    }

    func syncPurchases() async throws -> CustomerInfo {
        return try await syncPurchasesAsync()
    }

    #endif

    @objc(checkTrialOrIntroDiscountEligibility:completion:)
    func checkTrialOrIntroDiscountEligibility(productIdentifiers: [String],
                                              completion: @escaping ([String: IntroEligibility]) -> Void) {
        self.trialOrIntroPriceEligibilityChecker.checkEligibility(productIdentifiers: Set(productIdentifiers),
                                                                  completion: completion)
    }

    func checkTrialOrIntroDiscountEligibility(productIdentifiers: [String]) async -> [String: IntroEligibility] {
        return await self.trialOrIntroPriceEligibilityChecker.checkEligibility(
            productIdentifiers: Set(productIdentifiers)
        )
    }

    func checkTrialOrIntroDiscountEligibility(packages: [Package]) async -> [Package: IntroEligibility] {
        let result = await self.checkTrialOrIntroDiscountEligibility(
            productIdentifiers: packages.map(\.storeProduct.id)
        )

        return Set(packages)
            .dictionaryWithValues { (package: Package) in
                result[package.storeProduct.id] ?? .init(eligibilityStatus: .unknown)
            }
    }

    @objc(checkTrialOrIntroDiscountEligibilityForProduct:completion:)
    func checkTrialOrIntroDiscountEligibility(product: StoreProduct,
                                              completion: @escaping (IntroEligibilityStatus) -> Void) {
        trialOrIntroPriceEligibilityChecker.checkEligibility(product: product, completion: completion)
    }

    func checkTrialOrIntroDiscountEligibility(product: StoreProduct) async -> IntroEligibilityStatus {
        let result = await self.checkTrialOrIntroDiscountEligibility(productIdentifiers: [product.id])
        return result[product.id]?.status ?? .unknown
    }

#if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS
    @available(iOS 13.4, macCatalyst 13.4, *)
    @objc func showPriceConsentIfNeeded() {
        self.paymentQueueWrapper.paymentQueueWrapperType.showPriceConsentIfNeeded()
    }
#endif

#if os(iOS) || VISION_OS

    @available(iOS 14.0, *)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(macOS, unavailable)
    @available(macCatalyst, unavailable)
    @objc func presentCodeRedemptionSheet() {
        if #available(iOS 15.0, *) {
            self.diagnosticsTracker?.trackApplePresentCodeRedemptionSheetRequest()
        }
        self.paymentQueueWrapper.paymentQueueWrapperType.presentCodeRedemptionSheet()
    }
#endif

    @objc(getPromotionalOfferForProductDiscount:withProduct:withCompletion:)
    func getPromotionalOffer(forProductDiscount discount: StoreProductDiscount,
                             product: StoreProduct,
                             completion: @escaping (PromotionalOffer?, PublicError?) -> Void) {
        self.purchasesOrchestrator.promotionalOffer(forProductDiscount: discount,
                                                    product: product) { result in
            completion(result.value, result.error?.asPublicError)
        }
    }

    func promotionalOffer(forProductDiscount discount: StoreProductDiscount,
                          product: StoreProduct) async throws -> PromotionalOffer {
        return try await promotionalOfferAsync(forProductDiscount: discount, product: product)
    }

    func eligiblePromotionalOffers(forProduct product: StoreProduct) async -> [PromotionalOffer] {
        return await eligiblePromotionalOffersAsync(forProduct: product)
    }

#if os(iOS) || os(macOS) || VISION_OS

    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(iOS 13.0, macOS 10.15, *)
    @objc func showManageSubscriptions(completion: @escaping (PublicError?) -> Void) {
        self.purchasesOrchestrator.showManageSubscription { error in
            completion(error?.asPublicError)
        }
    }

    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(iOS 13.0, macOS 10.15, *)
    func showManageSubscriptions() async throws {
        return try await self.showManageSubscriptionsAsync()
    }

#endif

#if os(iOS) || VISION_OS

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @objc(beginRefundRequestForProduct:completion:)
    func beginRefundRequest(forProduct productID: String) async throws -> RefundRequestStatus {
        return try await purchasesOrchestrator.beginRefundRequest(forProduct: productID)
    }

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @objc(beginRefundRequestForEntitlement:completion:)
    func beginRefundRequest(forEntitlement entitlementID: String) async throws -> RefundRequestStatus {
        return try await purchasesOrchestrator.beginRefundRequest(forEntitlement: entitlementID)
    }

    @available(iOS 15.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @objc(beginRefundRequestForActiveEntitlementWithCompletion:)
    func beginRefundRequestForActiveEntitlement() async throws -> RefundRequestStatus {
        return try await purchasesOrchestrator.beginRefundRequestForActiveEntitlement()
    }

#endif

#if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS

    @available(iOS 16.0, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    func showStoreMessages(for types: Set<StoreMessageType> = Set(StoreMessageType.allCases)) async {
        await self.storeMessagesHelper?.showStoreMessages(types: types)
    }

#endif

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    func recordPurchase(
        _ purchaseResult: StoreKit.Product.PurchaseResult
    ) async throws -> StoreTransaction? {
        do {
            return try await self.purchasesOrchestrator.handleRecordPurchase(purchaseResult)
        } catch {
            throw NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
        }
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    @objc(recordPurchaseForProductID:completion:)
    func recordPurchase(
        productID: String,
        completion: @escaping (StoreTransaction?, PublicError?) -> Void
    ) {
        let completion = SendableRecordPurchaseCompletion(run: completion)
        Task {
            let result = await StoreKit.Transaction.latest(for: productID)

            guard let result = result else {
                OperationDispatcher.dispatchOnMainActor {
                    completion.run(nil, NewErrorUtils.storeProblemError(
                        withMessage: "No transaction found for product ID: \(productID)"
                    ).asPublicError)
                }
                return
            }

            do {
                let transaction = try await self.recordPurchase(.success(result))
                OperationDispatcher.dispatchOnMainActor {
                    completion.run(transaction, nil)
                }
            } catch {
                let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
                OperationDispatcher.dispatchOnMainActor {
                    completion.run(nil, publicError)
                }
            }
        }
    }

    func redeemWebPurchase(
        webPurchaseRedemption: WebPurchaseRedemption,
        completion: @escaping (CustomerInfo?, PublicError?) -> Void
    ) {
        self.purchasesOrchestrator.redeemWebPurchase(webPurchaseRedemption: webPurchaseRedemption,
                                                     completion: completion)
    }

    func redeemWebPurchase(_ webPurchaseRedemption: WebPurchaseRedemption) async -> WebPurchaseRedemptionResult {
        return await self.purchasesOrchestrator.redeemWebPurchase(webPurchaseRedemption)
    }
}

// MARK: - Virtual Currencies
#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
public extension Purchases {

    @objc func getVirtualCurrencies(
        completion: @escaping @Sendable (VirtualCurrencies?, PublicError?) -> Void
    ) {
        Task {
            do {
                let virtualCurrencies = try await self.virtualCurrencies()
                OperationDispatcher.dispatchOnMainActor {
                    completion(virtualCurrencies, nil)
                }
            } catch {
                let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
                OperationDispatcher.dispatchOnMainActor {
                    completion(nil, publicError)
                }
            }
        }
    }

    @objc var cachedVirtualCurrencies: VirtualCurrencies? {
        return self.virtualCurrencyManager.cachedVirtualCurrencies()
    }

    func virtualCurrencies() async throws -> VirtualCurrencies {
        do {
            return try await self.virtualCurrencyManager.virtualCurrencies()
        } catch {
            let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
            throw publicError
        }
    }

    @objc func invalidateVirtualCurrenciesCache() {
        self.virtualCurrencyManager.invalidateVirtualCurrenciesCache()
    }

    /// Spend virtual currency
    ///
    /// Spending virtual currency is only allowed when the SDK is configured using
    /// ``Configuration.Builder.with(authenticationConfiguration:)``. Attempting to spend virtual currency
    /// without enabling IAM will result in a thrown error.
    ///
    /// - Parameters:
    ///   - amounts: A dictionary containing the amounts of each currency to spend.
    ///   The key is virtual currency's `code`, and the value is how much of that currency to spend.
    ///   All values should be greater than zero. Values less than or equal to zero are ignored.
    ///
    ///   If the dictionary is empty or all values are less than or equal to zero, then no currencies
    ///   will be spent, and this will return the result of invoking ``virtualCurrencies()``.
    ///
    ///   You may specify multiple currencies to spend in a single transaction.
    ///   - reference: An optional app-specific reference string that refers to this transaction.
    /// - Returns: The latest ``VirtualCurrencies`` for the user after the transaction has processed
    @_spi(Internal)
    func spendVirtualCurrencies(amounts: [String: Int], reference: String? = nil) async throws -> VirtualCurrencies {
        guard self.tokenManager.enabled else {
            let message = "Spending virtual currencies requires " +
                          "configuring the SDK .with(authenticationConfiguration: ...)"
            let error = NewErrorUtils.unsupportedError(message: message)
            throw error
        }

        do {
            return try await self.virtualCurrencyManager.spendVirtualCurrencies(amounts: amounts,
                                                                                reference: reference)
        } catch {
            let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
            throw publicError
        }
    }

    /// Spend virtual currency
    ///
    /// - SeeAlso: ``spendVirtualCurrencies(amounts:reference:)``
    @_spi(Internal)
    func spendVirtualCurrency(code: String, amount: Int, reference: String? = nil) async throws -> VirtualCurrencies {
        return try await spendVirtualCurrencies(amounts: [code: amount], reference: reference)
    }

    @_spi(Internal)
    @objc
    func spendVirtualCurrencies(amounts: [String: Int],
                                reference: String?,
                                completion: @escaping (VirtualCurrencies?, PublicError?) -> Void) {
        Task {
            do {
                let virtualCurrencies = try await self.spendVirtualCurrencies(amounts: amounts, reference: reference)
                OperationDispatcher.dispatchOnMainActor {
                    completion(virtualCurrencies, nil)
                }
            } catch {
                let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
                OperationDispatcher.dispatchOnMainActor {
                    completion(nil, publicError)
                }
            }
        }
    }
}
#endif

// swiftlint:enable missing_docs

extension Purchases {

    /// Returns the CDN URLs configured for `url`, in the order to try them, using cached config.
    static func paywallAssetDownloadURLs(_ url: URL) async -> [URL] {
        guard let manager = Self.purchases.value?.remoteConfigManager else { return [url] }
        return await PaywallAssetURLResolver.resolve(url, manager: manager)
    }

}

// MARK: - Paywalls & Customer Center

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
public extension Purchases {

    /// Used by `RevenueCatUI` to keep track of ``PaywallEvent``s.
    @_spi(Internal)
    func track(paywallEvent: PaywallEvent) async {
        await self.eventsManager?.track(featureEvent: paywallEvent)
    }

    /// Used by `RevenueCatUI` to keep track of ``WorkflowEvent``s.
    @_spi(Internal)
    func track(workflowEvent: WorkflowEvent) async {
        await self.eventsManager?.track(featureEvent: workflowEvent)
    }

    /// Used by `RevenueCatUI` to keep track of ``CustomerCenterEvent``s.
    @_spi(Internal) func track(customerCenterEvent: any CustomerCenterEventType) {
        operationDispatcher.dispatchOnWorkerThread {
            // If we make CustomerCenterEventType implement FeatureEvent, we have to make FeatureEvent public
            guard let event = customerCenterEvent as? FeatureEvent else { return }
            await self.eventsManager?.track(featureEvent: event)
        }
    }

    /// Used by `RevenueCatUI` to download Customer Center data
    @_spi(Internal) func loadCustomerCenter() async throws -> CustomerCenterConfigData {
        let response = try await Async.call { completion in
            self.backend.customerCenterConfig.getCustomerCenterConfig(appUserID: self.appUserID,
                                                                      isAppBackgrounded: false) { result in
                completion(result.mapError(\.asPublicError))
            }
        }

        return CustomerCenterConfigData(from: response)
    }

    /// Used by `RevenueCatUI` to start a checkout the customer completes without leaving the app.
    ///
    /// Only to be called when the customer has deliberately asked to buy: it shows Apple's disclosure notice
    /// and mints an external purchase token, which Apple expects a report for.
    ///
    /// - Parameter previousSession: A session given before that has not been settled, even if it was created for
    /// someone other than whoever is logged in now. The backend decides whether the customer carries on with it,
    /// so that they cannot pay for it twice. `nil` when there is none: no session was given yet, or the last one
    /// was settled.
    @_spi(Internal) func startHostedCheckout(
        package: Package,
        paywallEvent: PaywallEvent?,
        previousSession: HostedCheckoutSession?
    ) async -> HostedCheckoutStartResult {
        return await self.hostedCheckoutManager.startCheckout(package: package,
                                                              paywall: paywallEvent?.data,
                                                              previousSession: previousSession)
    }

    /// Used by `RevenueCatUI` to determine the final outcome of a checkout the customer completed in the app,
    /// before settling the paywall on it.
    ///
    /// When the backend says the customer owns the product, having just bought it or not, fetches the customer's
    /// `CustomerInfo` and returns it, so the paywall reports the purchase with it, and callers that read it next
    /// find the entitlement instead of a cached state from before. A fetch that fails returns no `CustomerInfo`,
    /// and clears that cached state, so the next read fetches instead of serving it. Both are for the customer the
    /// session was created for, even if another one has logged in since.
    ///
    /// Paywalls, the only caller, do not run with custom entitlement computation. This still compiles in that
    /// mode, but without the `CustomerInfo` refresh, which the mode does not offer, so it never returns one.
    @_spi(Internal) func pollHostedCheckout(
        sessionID: HostedCheckoutSessionID
    ) async -> (result: HostedCheckoutPollResult, customerInfo: CustomerInfo?) {
        let operationSessionID = sessionID.operationSessionID
        let appUserID = sessionID.appUserID
        let result = await self.hostedCheckoutManager.pollCheckout(operationSessionID: operationSessionID,
                                                                   appUserID: appUserID)

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        switch result {
        case .succeeded, .alreadyPurchased:
            Logger.verbose(Strings.hostedCheckout.poll_fetching_customer_info(operationSessionID))

            let customerInfo = await self.fetchCustomerInfoRetryingTransientErrors(appUserID: appUserID)
            if customerInfo == nil {
                Logger.warn(Strings.hostedCheckout.poll_customer_info_refresh_failed(operationSessionID))
                self.customerInfoManager.clearCustomerInfoCache(forAppUserID: appUserID)
            }

            return (result, customerInfo)
        case .failed, .undetermined:
            return (result, nil)
        }
        #else
        return (result, nil)
        #endif
    }

    /// Used by `RevenueCatUI` to create a support ticket
    @_spi(Internal) func createTicket(customerEmail: String, ticketDescription: String) async throws -> Bool {
        let response = try await Async.call { completion in
            self.backend.customerCenterConfig.postCreateTicket(appUserID: self.appUserID,
                                                               customerEmail: customerEmail,
                                                               ticketDescription: ticketDescription) { result in
                completion(result.mapError(\.asPublicError))
            }
        }

        return response.sent
    }

#if !os(tvOS)

    /// Used by `RevenueCatUI` to notify `RevenueCat` when a font in a paywall fails to load.
    @_spi(Internal) func failedToLoadFontWithConfig(_ fontConfig: UIConfig.FontsConfig) {
        self.operationDispatcher.dispatchOnWorkerThread {
            await self.paywallCache?.triggerFontDownloadIfNeeded(fontsConfig: fontConfig)
        }
    }

#endif

    /// Used by `RevenueCatUI` before it sends the customer out of the app to pay on the web: it runs what
    /// Apple requires around an external purchase and hands back the token id the checkout page needs.
    ///
    /// Only to be called when the customer has deliberately asked to buy: it shows Apple's disclosure notice,
    /// and every token minted is one Apple expects a report for.
    ///
    /// Does nothing while `useExternalPurchaseCustomLinks` is disabled, see
    /// ``Configuration/Builder/with(useExternalPurchaseCustomLinks:enableExternalPurchasesInSimulator:)``: the
    /// caller is told to proceed with no token id to hand over, so the link keeps opening as it did before.
    @_spi(Internal) func prepareExternalPurchaseLink() async -> ExternalPurchaseLinkResult {
        return .init(preparationResult: await self.externalPurchaseManager.prepareExternalPurchase(flow: .linkOut))
    }

    /// ``Configuration/Builder/with(useExternalPurchaseCustomLinks:enableExternalPurchasesInSimulator:)``, so that
    /// `RevenueCatUI` only tells the customer something is under way when ``prepareExternalPurchaseLink()`` has
    /// work to do.
    @_spi(Internal) var useExternalPurchaseCustomLinks: Bool {
        return self.systemInfo.useExternalPurchaseCustomLinks
    }

    /// Used by `RevenueCatUI` to download and cache paywall images.
    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    static let paywallImageDownloadSession: URLSession = PaywallCacheWarming.downloadSession

}

// MARK: - Reward Configuration

extension Purchases {

    /// Returns the rewards configured for a rewarded ad unit, loading remote configuration when needed.
    ///
    /// This returns immediately when configuration is already cached. Otherwise, it joins any remote-config refresh
    /// already in progress or starts one when cached configuration is missing or stale. Returns `nil` when
    /// configuration is still unavailable after that work finishes. Returns
    /// ``ConfiguredAdRewards/noConfiguredReward`` when configuration is available but no rewards are configured for
    /// the ad unit.
    ///
    /// - Parameter adUnitId: The ad network's rewarded ad unit identifier.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func adRewards(
        forAdUnitId adUnitId: String
    ) async -> ConfiguredAdRewards? {
        return await self.configuredAdRewardsProvider.rewards(forAdUnitId: adUnitId)
    }

}

// MARK: - Reward Verification

extension Purchases {

    /// Generates a reward verification token for a loaded rewarded ad.
    ///
    /// Call after the ad has loaded. Pass `customData` and `appUserID` to your ad network's
    /// server-side verification options, then stash `clientTransactionID` for use with
    /// ``pollRewardVerification(clientTransactionID:trackingMetadata:)`` when the reward callback fires.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func generateRewardVerificationToken(
        impressionId: String
    ) -> RewardVerificationToken {
        let clientTransactionID = UUID().uuidString
        let payload: [String: Any] = [
            "api_key": self.apiKey,
            "client_transaction_id": clientTransactionID,
            "impression_id": impressionId,
            "is_sandbox": self.systemInfo.isSandboxForAPIRequests,
            "is_debug": self.systemInfo.isDebugBuild
        ]
        let customData: String
        do {
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            customData = String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            let message = AdsStrings.reward_verification_token_encoding_failed(error: error)
            Logger.error(message)
            assertionFailure(message.description)
            customData = "{}"
        }
        return RewardVerificationToken(
            customData: customData,
            clientTransactionID: clientTransactionID,
            appUserID: self.appUserID
        )
    }

    /// Polls the backend until reward verification completes or the attempt budget is exhausted.
    ///
    /// Call when your ad network's reward callback fires, passing the `clientTransactionID` returned by
    /// ``generateRewardVerificationToken(impressionId:)``. Pass `trackingMetadata` to have the SDK
    /// automatically track the reward events as verification progresses
    ///
    /// Updates local reward state from the verification response before returning verified rewards.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    public func pollRewardVerification(
        clientTransactionID: String,
        trackingMetadata: RewardedAdTrackingMetadata? = nil
    ) async -> RewardVerificationResult {
        await self.pollRewardVerification(
            clientTransactionID: clientTransactionID,
            trackingMetadata: trackingMetadata,
            captureMethod: .manual,
            poller: RewardVerification.Poller.makeDefault(adUnitID: trackingMetadata?.adUnitId)
        )
    }

    /// Adapter entry point: identical to the public overload, but lets an official RevenueCat
    /// ad-network adapter stamp `captureMethod: .iosAdMobAdapter` on the tracked events instead of `.manual`.
    @_spi(Internal) public func pollRewardVerification(
        clientTransactionID: String,
        trackingMetadata: RewardedAdTrackingMetadata?,
        captureMethod: AdEventCaptureMethod
    ) async -> RewardVerificationResult {
        await self.pollRewardVerification(
            clientTransactionID: clientTransactionID,
            trackingMetadata: trackingMetadata,
            captureMethod: captureMethod,
            poller: RewardVerification.Poller.makeDefault(adUnitID: trackingMetadata?.adUnitId)
        )
    }

    internal func pollRewardVerification(
        clientTransactionID: String,
        trackingMetadata: RewardedAdTrackingMetadata? = nil,
        captureMethod: AdEventCaptureMethod = .manual,
        poller: RewardVerification.Poller
    ) async -> RewardVerificationResult {
        self.trackRewardEarnedUnverified(
            trackingMetadata: trackingMetadata,
            captureMethod: captureMethod
        )

        // Captured once so the poll requests and the cached `CustomerInfo` always refer to the same
        // user, even if `logIn` lands mid-poll.
        let appUserID = self.appUserID
        let outcome = await poller.run(clientTransactionID: clientTransactionID, appUserID: appUserID)
        self.trackRewardOutcome(
            outcome,
            trackingMetadata: trackingMetadata,
            captureMethod: captureMethod
        )

        let result = self.rewardVerificationResult(
            for: outcome,
            clientTransactionID: clientTransactionID,
            appUserID: appUserID
        )
        Logger.info(AdsStrings.reward_verification_completed(
            result: result,
            transactionID: clientTransactionID
        ))
        return result
    }

    /// Tracks the "earned, not yet verified" moment.
    private func trackRewardEarnedUnverified(
        trackingMetadata: RewardedAdTrackingMetadata?,
        captureMethod: AdEventCaptureMethod
    ) {
        guard let trackingMetadata,
              #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) else { return }
        let data = AdRewardEarnedUnverified(
            networkName: trackingMetadata.networkName,
            mediatorName: trackingMetadata.mediatorName,
            adFormat: trackingMetadata.adFormat,
            placement: trackingMetadata.placement,
            adUnitId: trackingMetadata.adUnitId,
            impressionId: trackingMetadata.impressionId,
            rewardVerificationEnabled: true
        )
        self.adTracker.trackAdRewardEarnedUnverified(data, captureMethod: captureMethod)
    }

    /// Tracks the terminal verification outcome: one verified/failed-to-verify event, plus one granted
    /// event per non-empty reward.
    private func trackRewardOutcome(
        _ outcome: RewardVerification.Outcome,
        trackingMetadata: RewardedAdTrackingMetadata?,
        captureMethod: AdEventCaptureMethod
    ) {
        guard let trackingMetadata,
              #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) else { return }

        switch outcome {
        case let .verified(reward, moreRewards, _):
            let verified = AdRewardVerified(
                networkName: trackingMetadata.networkName,
                mediatorName: trackingMetadata.mediatorName,
                adFormat: trackingMetadata.adFormat,
                placement: trackingMetadata.placement,
                adUnitId: trackingMetadata.adUnitId,
                impressionId: trackingMetadata.impressionId
            )
            self.adTracker.trackAdRewardVerified(verified, captureMethod: captureMethod)

            for grant in ([reward] + moreRewards) where grant != .noReward {
                let granted = AdRewardGranted(
                    networkName: trackingMetadata.networkName,
                    mediatorName: trackingMetadata.mediatorName,
                    adFormat: trackingMetadata.adFormat,
                    placement: trackingMetadata.placement,
                    adUnitId: trackingMetadata.adUnitId,
                    impressionId: trackingMetadata.impressionId,
                    reward: grant
                )
                self.adTracker.trackAdRewardGranted(granted, captureMethod: captureMethod)
            }
        case let .failed(reason):
            let failed = AdRewardFailedToVerify(
                networkName: trackingMetadata.networkName,
                mediatorName: trackingMetadata.mediatorName,
                adFormat: trackingMetadata.adFormat,
                placement: trackingMetadata.placement,
                adUnitId: trackingMetadata.adUnitId,
                impressionId: trackingMetadata.impressionId,
                failureReason: reason.trackingFailureReason
            )
            self.adTracker.trackAdRewardFailedToVerify(failed, captureMethod: captureMethod)
        }
    }

    /// Applies local side effects before building the result delivered to the caller.
    private func rewardVerificationResult(
        for outcome: RewardVerification.Outcome,
        clientTransactionID: String,
        appUserID: String
    ) -> RewardVerificationResult {
        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        if case let .verified(reward, moreRewards, customerInfo) = outcome {
            let rewards = [reward] + moreRewards
            if rewards.contains(where: { $0.virtualCurrency != nil }) {
                Logger.debug(AdsStrings.reward_verification_virtual_currency_invalidating_cache(
                    transactionID: clientTransactionID
                ))
                self.invalidateVirtualCurrenciesCache()
            }
            if rewards.contains(where: { $0.entitlement != nil }) {
                if let customerInfo {
                    Logger.debug(AdsStrings.reward_verification_entitlement_caching_customer_info(
                        transactionID: clientTransactionID
                    ))
                    self.customerInfoManager.cache(customerInfo: customerInfo, appUserID: appUserID)
                }
            }
        }
        #endif
        switch outcome {
        case let .verified(reward, moreRewards, _):
            return .verified(reward, moreRewards: moreRewards)
        case .failed:
            return .failed
        }
    }

}

// MARK: - Reward Verification

extension Purchases {

    /// Fetches reward-verification status preserving the structured ``BackendError`` so the poller
    /// can reuse the SDK's retry classification (``BackendError/isTransient``).
    ///
    /// Cancelling the calling `Task` does not cancel the in-flight HTTP request.
    ///
    /// - Throws: `BackendError`
    internal func fetchRewardVerificationStatus(
        clientTransactionID: String,
        adUnitID: String?,
        appUserID: String
    ) async throws -> RewardVerificationPollStatus {
        let response = try await Async.call { completion in
            self.backend.adsAPI.getRewardVerificationStatus(
                appUserID: appUserID,
                clientTransactionID: clientTransactionID,
                adUnitID: adUnitID,
                completion: completion
            )
        }

        switch response.status {
        case let .verified(reward, moreRewards):
            return .verified(reward: reward, moreRewards: moreRewards, customerInfo: response.customerInfo)
        case .pending:
            return .pending
        case let .failed(failure):
            return .failed(reason: failure.reason, message: failure.message)
        case .unknown:
            return .unknown
        }
    }

}

// MARK: - Preferred locale

extension Purchases {
    /// Overrides the preferred locale for RevenueCatUI components.
    /// - Parameter locale: A locale string in the format "language_region" (e.g., "en_US").
    /// Use `nil` to remove the override and use the default user locale determined by the system.
    ///
    /// Setting this will affect the display of RevenueCat UI components, such as the Paywalls.
    /// - Important: This method only takes effect after `Purchases` has been configured.
    @objc public func overridePreferredUILocale(_ locale: String?) {
        guard locale != self.systemInfo.preferredLocaleOverride else {
            return
        }

        self.systemInfo.overridePreferredLocale(locale)

        if self.overridePreferredUILocaleRateLimiter.shouldProceed() {
            // Refetches new offerings with preferred locale
            self.offeringsManager.clearInMemoryOfferingsCache()
            self.getOfferings(fetchPolicy: .default) { _, _ in
                // No-op
            }
        } else {
            Logger.debug(Strings.offering.override_preferred_locale_rate_limited(
                maxCalls: self.overridePreferredUILocaleRateLimiter.maxCalls,
                periodSeconds: Int(self.overridePreferredUILocaleRateLimiter.period)
            ))
        }
    }
}

// MARK: Configuring Purchases

public extension Purchases {

    /**
     * Configures an instance of the Purchases SDK with a specified ``Configuration``.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``
     *
     * - Parameter configuration: The ``Configuration`` object you wish to use to configure ``Purchases``
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     *
     * - Important: See ``Configuration/Builder`` for more information about configurable properties.
     *
     * ### Example
     *
     * ```swift
     *  Purchases.configure(
     *      with: Configuration.Builder(withAPIKey: Constants.apiKey)
     *               .with(purchasesAreCompletedBy: .revenueCat)
     *               .with(appUserID: "<app_user_id>")
     *               .build()
     *      )
     * ```
     *
     */
    @objc(configureWithConfiguration:)
    @discardableResult static func configure(with configuration: Configuration) -> Purchases {
        return self.setDefaultInstance(
            .init(
                apiKey: configuration.apiKey,
                appUserID: configuration.appUserID,
                userDefaults: configuration.userDefaults,
                observerMode: configuration.observerMode,
                platformInfo: configuration.platformInfo,
                responseVerificationMode: configuration.responseVerificationMode,
                storeKitVersion: configuration.storeKitVersion,
                storeKitTimeout: configuration.storeKit1Timeout,
                networkTimeout: configuration.networkTimeout,
                dangerousSettings: configuration.dangerousSettings,
                useExternalPurchaseCustomLinks: configuration.useExternalPurchaseCustomLinks,
                enableExternalPurchasesInSimulator: configuration.enableExternalPurchasesInSimulator,
                showStoreMessagesAutomatically: configuration.showStoreMessagesAutomatically,
                diagnosticsEnabled: configuration.diagnosticsEnabled,
                preferredLocale: configuration.preferredLocale,
                deviceIdentifierCollectionMode: configuration.deviceIdentifierCollectionMode,
                authConfiguration: configuration.authConfiguration,
                currentConfiguration: configuration
            ),
            dedupingAgainst: configuration
        )
    }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    /**
     * Configures an instance of the Purchases SDK with a specified ``Configuration/Builder``.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``
     *
     * - Parameter builder: The ``Configuration/Builder`` object you wish to use to configure ``Purchases``
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     *
     * - Important: See ``Configuration/Builder`` for more information about configurable properties.
     *
     * ### Example
     *
     * ```swift
     *  Purchases.configure(
     *      with: .init(withAPIKey: Constants.apiKey)
     *               .with(purchasesAreCompletedBy: .revenueCat)
     *               .with(appUserID: "<app_user_id>")
     *      )
     * ```
     *
     */
    @objc(configureWithConfigurationBuilder:)
    @discardableResult static func configure(with builder: Configuration.Builder) -> Purchases {
        return Self.configure(with: builder.build())
    }

    /**
     * Configures an instance of the Purchases SDK with a specified API key.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``
     *
     * - Note: Use this initializer if your app does not have an account system.
     * ``Purchases`` will generate a unique identifier for the current device and persist it to `NSUserDefaults`.
     * This also affects the behavior of ``Purchases/restorePurchases(completion:)``.
     *
     * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     */
    @objc(configureWithAPIKey:)
    @discardableResult static func configure(withAPIKey apiKey: String) -> Purchases {
        Self.configure(withAPIKey: apiKey, appUserID: nil)
    }

    /**
     * Configures an instance of the Purchases SDK with a specified API key and app user ID.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``
     *
     * - Note: Best practice is to use a salted hash of your unique app user ids.
     *
     * - Warning: Use this initializer if you have your own user identifiers that you manage.
     *
     * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
     *
     * - Parameter appUserID: The unique app user id for this user. This user id will allow users to share their
     * purchases and subscriptions across devices. Pass `nil` or an empty string if you want ``Purchases``
     * to generate this for you.
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     */
    @_disfavoredOverload
    @objc(configureWithAPIKey:appUserID:)
    @discardableResult static func configure(withAPIKey apiKey: String, appUserID: String?) -> Purchases {
        Self.configure(withAPIKey: apiKey,
                       appUserID: appUserID,
                       purchasesAreCompletedBy: .revenueCat,
                       storeKitVersion: .default)
    }

    @available(*, deprecated, message: """
    The appUserID passed to logIn is a constant string known at compile time.
    This is likely a programmer error. This ID is used to identify the current user.
    See https://docs.revenuecat.com/docs/user-ids for more information.
    """)
    // swiftlint:disable:next missing_docs
    @discardableResult static func configure(withAPIKey apiKey: String, appUserID: StaticString) -> Purchases {
        Logger.warn(Strings.identity.logging_in_with_static_string)
        return Self.configure(withAPIKey: apiKey,
                              appUserID: "\(appUserID)",
                              purchasesAreCompletedBy: .revenueCat,
                              storeKitVersion: .default)
    }

    /**
     * Configures an instance of the Purchases SDK with a specified API key, app user ID, purchasesAreCompletedBy
     * setting, and StoreKit version.
     *
     * Use this constructor if you want to set purchasesAreCompletedBy. The instance of the Purchases SDK
     * will be set as a singleton. You should access the singleton instance using ``Purchases/shared``.
     *
     * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
     *
     * - Parameter appUserID: The unique app user id for this user. This user id will allow users to share their
     * purchases and subscriptions across devices. Pass `nil` or an empty string if you want ``Purchases``
     * to generate this for you.
     *
     * - Parameter purchasesAreCompletedBy: Set this to ``PurchasesAreCompletedBy/myApp``
     *  if you have your own IAP implementation and want to use only RevenueCat's backend.
     *  Default is ``PurchasesAreCompletedBy/revenueCat``.
     *
     * - Parameter storeKitVersion: The StoreKit version Purchases will use to process your purchases.
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     *
     * - Warning: If purchasesAreCompletedBy is ``PurchasesAreCompletedBy/myApp``
     * and storeKitVersion is ``StoreKitVersion/storeKit2``, ensure that you're
     * calling ``Purchases/recordPurchase(_:)`` after making a purchase.
     */
    @_disfavoredOverload
    @objc(configureWithAPIKey:appUserID:purchasesAreCompletedBy:storeKitVersion:)
    @discardableResult static func configure(withAPIKey apiKey: String,
                                             appUserID: String?,
                                             purchasesAreCompletedBy: PurchasesAreCompletedBy,
                                             storeKitVersion: StoreKitVersion) -> Purchases {
        return Self.configure(
            with: Configuration
                .builder(withAPIKey: apiKey)
                .with(appUserID: appUserID)
                .with(purchasesAreCompletedBy: purchasesAreCompletedBy, storeKitVersion: storeKitVersion)
                .build()
        )
    }

    @available(*, deprecated, message: """
    The appUserID passed to logIn is a constant string known at compile time.
    This is likely a programmer error. This ID is used to identify the current user.
    See https://docs.revenuecat.com/docs/user-ids for more information.
    """)
    // swiftlint:disable:next missing_docs
    @discardableResult static func configure(withAPIKey apiKey: String,
                                             appUserID: StaticString,
                                             purchasesAreCompletedBy: PurchasesAreCompletedBy,
                                             storeKitVersion: StoreKitVersion) -> Purchases {
        Logger.warn(Strings.identity.logging_in_with_static_string)

        return Self.configure(
            with: Configuration
                .builder(withAPIKey: apiKey)
                .with(appUserID: "\(appUserID)")
                .with(purchasesAreCompletedBy: purchasesAreCompletedBy, storeKitVersion: storeKitVersion)
                .build()
        )
    }

    #else

    /**
     * Configures an instance of the Purchases SDK with a specified API key and
     * app user ID in Custom Entitlements Computation mode.

     * - Warning: Configuring in Custom Entitlements Computation mode should only be enabled after
     * being instructed to do so by the RevenueCat team.
     * Apps configured in this mode will not have anonymous IDs, will not be able to use logOut methods,
     * and will not have their CustomerInfo cache refreshed automatically.
     *
     * ## Custom Entitlements Computation mode
     * This mode is intended for apps that will use RevenueCat to manage payment flows,
     * but **will not** use RevenueCat's SDK to compute entitlements.
     * Apps using this mode will instead rely on webhooks to get notified when purchases go through
     * and to merge information between RevenueCat's servers
     * and their own.
     *
     * In this mode, the RevenueCat SDK will never generate anonymous IDs. Instead, it can only be configured
     * with a known appUserID, and the logOut methods
     * will return an error if called. To change users, call ``logIn(_:)-arja``.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``.
     *
     * - Note: Best practice is to use a salted hash of your unique app user ids.
     *
     * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
     *
     * - Parameter appUserID: The unique app user id for this user. This user id will allow users to share their
     * purchases and subscriptions across devices. Pass `nil` or an empty string if you want ``Purchases``
     * to generate this for you.
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     */
    @objc(configureInCustomEntitlementsModeWithApiKey:appUserID:)
    @discardableResult static func configureInCustomEntitlementsComputationMode(apiKey: String,
                                                                                appUserID: String) -> Purchases {
        Self.configureInCustomEntitlementsComputationMode(
            apiKey: apiKey,
            appUserID: appUserID,
            showStoreMessagesAutomatically: true
        )
    }

    /**
     * Configures an instance of the Purchases SDK with a specified API key and
     * app user ID in Custom Entitlements Computation mode.

     * - Warning: Configuring in Custom Entitlements Computation mode should only be enabled after
     * being instructed to do so by the RevenueCat team.
     * Apps configured in this mode will not have anonymous IDs, will not be able to use logOut methods,
     * and will not have their CustomerInfo cache refreshed automatically.
     *
     * ## Custom Entitlements Computation mode
     * This mode is intended for apps that will use RevenueCat to manage payment flows,
     * but **will not** use RevenueCat's SDK to compute entitlements.
     * Apps using this mode will instead rely on webhooks to get notified when purchases go through
     * and to merge information between RevenueCat's servers
     * and their own.
     *
     * In this mode, the RevenueCat SDK will never generate anonymous IDs. Instead, it can only be configured
     * with a known appUserID, and the logOut methods
     * will return an error if called. To change users, call ``logIn(_:)-arja``.
     *
     * The instance will be set as a singleton.
     * You should access the singleton instance using ``Purchases/shared``.
     *
     * - Note: Best practice is to use a salted hash of your unique app user ids.
     *
     * - Parameter apiKey: The API Key generated for your app from https://app.revenuecat.com/
     *
     * - Parameter appUserID: The unique app user id for this user. This user id will allow users to share their
     * purchases and subscriptions across devices. Pass `nil` or an empty string if you want ``Purchases``
     * to generate this for you.
     *
     * - Parameter showStoreMessagesAutomatically: Enabled by default. If enabled, if the user has
     * billing issues, has yet to accept a price increase consent or there are other messages from StoreKit, they will
     * be displayed automatically when the app is initialized.
     *
     * - Returns: An instantiated ``Purchases`` object that has been set as a singleton.
     */
    @objc(configureInCustomEntitlementsModeWithApiKey:appUserID:showStoreMessagesAutomatically:)
    @discardableResult static func configureInCustomEntitlementsComputationMode(
        apiKey: String,
        appUserID: String,
        showStoreMessagesAutomatically: Bool = true
    ) -> Purchases {
        Self.configure(
            with: Configuration.Builder(withAPIKey: apiKey, appUserID: appUserID)
                .with(showStoreMessagesAutomatically: showStoreMessagesAutomatically)
                .build()
        )
    }

    #endif

    // swiftlint:disable:next function_parameter_count
    @discardableResult internal static func configure(
        withAPIKey apiKey: String,
        appUserID: String?,
        observerMode: Bool,
        userDefaults: UserDefaults?,
        applicationSupportDirectory: URL? = nil,
        platformInfo: PlatformInfo?,
        responseVerificationMode: Signing.ResponseVerificationMode,
        storeKitVersion: StoreKitVersion,
        storeKitTimeout: TimeInterval,
        networkTimeout: NetworkTimeout,
        dangerousSettings: DangerousSettings?,
        showStoreMessagesAutomatically: Bool,
        diagnosticsEnabled: Bool,
        preferredLocale: String?,
        deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode,
        authConfiguration: IAMConfiguration? = nil
    ) -> Purchases {
        return self.setDefaultInstance(
            .init(apiKey: apiKey,
                  appUserID: appUserID,
                  userDefaults: userDefaults,
                  applicationSupportDirectory: applicationSupportDirectory,
                  observerMode: observerMode,
                  platformInfo: platformInfo,
                  responseVerificationMode: responseVerificationMode,
                  storeKitVersion: storeKitVersion,
                  storeKitTimeout: storeKitTimeout,
                  networkTimeout: networkTimeout,
                  dangerousSettings: dangerousSettings,
                  showStoreMessagesAutomatically: showStoreMessagesAutomatically,
                  diagnosticsEnabled: diagnosticsEnabled,
                  preferredLocale: preferredLocale,
                  deviceIdentifierCollectionMode: deviceIdentifierCollectionMode,
                  authConfiguration: authConfiguration,
                  currentConfiguration: nil)
        )
    }

}

// MARK: Delegate implementation

extension Purchases: PurchasesOrchestratorDelegate {

    /**
     * Called when a user initiates a promoted in-app purchase from the App Store.
     *
     * If your app is able to handle a purchase at the current time, run the `startPurchase` block.
     *
     * If the app is not in a state to make a purchase: cache the `startPurchase` block, then call it
     * when the app is ready to make the promoted purchase.
     *
     * If the purchase should never be made, you don't need to ever call the `startPurchase` block
     * and ``Purchases`` will not proceed with promoted purchases.
     *
     * - Parameter product: ``StoreProduct`` the product that was selected from the app store.
     * - Parameter startPurchase: Method that begins the purchase flow for the promoted purchase.
     * If the app is ready to start the purchase flow when this delegate method is called, then this method
     * should be called right away. Otherwise, the method should be stored as a property in memory, and then called
     * once the app is ready to start the purchase flow.
     * When the purchase completes, the result will be part of the callback parameters.
     */
    func readyForPromotedProduct(_ product: StoreProduct,
                                 purchase startPurchase: @escaping StartPurchaseBlock) {

        switch self.systemInfo.storeKitVersion.effectiveVersion {
        case .storeKit1:
            // Calling the delegate method on the main actor causes test failures on iOS 14-16, so instead
            // we dispatch to the main thread, which doesn't cause the failures.
            OperationDispatcher.default.dispatchOnMainThread {
                self.delegate?.purchases?(self, readyForPromotedProduct: product, purchase: startPurchase)
            }
        case .storeKit2:
            // Ensure that the delegate method is called on the main actor for StoreKit 2.
            OperationDispatcher.default.dispatchOnMainActor {
                self.delegate?.purchases?(self, readyForPromotedProduct: product, purchase: startPurchase)
            }
        }

    }

#if os(iOS) || targetEnvironment(macCatalyst) || VISION_OS
    @available(iOS 13.4, macCatalyst 13.4, *)
    var shouldShowPriceConsent: Bool {
        self.delegate?.shouldShowPriceConsent ?? true
    }
#endif

}

// MARK: Deprecated

public extension Purchases {

    /**
     * Enable debug logging. Useful for debugging issues with the lovely team @RevenueCat.
     */
    @available(*, deprecated, message: "use Purchases.logLevel instead")
    @objc static var debugLogsEnabled: Bool {
        get { logLevel == .debug }
        set { logLevel = newValue ? .debug : .info }
    }

    /**
     * Deprecated
     */
    @available(*, deprecated, message: """
    Configure behavior through the RevenueCat dashboard instead. If you have configured the \"Legacy\" restore
    behavior in the [RevenueCat Dashboard](app.revenuecat.com) and are currently setting this to `true`, keep
    this setting active.
    """
    )
    @objc var allowSharingAppStoreAccount: Bool {
        get { purchasesOrchestrator.allowSharingAppStoreAccount }
        set { purchasesOrchestrator.allowSharingAppStoreAccount = newValue }
    }

    /**
     * Deprecated. Where responsibility for completing purchase transactions lies.
     */
    @available(*, deprecated, message: "Use ``purchasesAreCompletedBy`` instead.")
    @objc var finishTransactions: Bool {
        get { self.systemInfo.finishTransactions }
        set { self.systemInfo.finishTransactions = newValue }
    }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    /**
     * Deprecated
     */
    @available(*, deprecated, message: "Use the set<NetworkId> functions instead")
    @objc static func addAttributionData(_ data: [String: Any], fromNetwork network: AttributionNetwork) {
        self.addAttributionData(data, from: network, forNetworkUserId: nil)
    }

    /**
     * Send your attribution data to RevenueCat so you can track the revenue generated by your different campaigns.
     *
     * - Parameter data: Dictionary provided by the network.
     * - Parameter network: Enum for the network the data is coming from, see ``AttributionNetwork`` for supported
     * networks.
     * - Parameter networkUserId: User Id that should be sent to the network. Default is the current App User Id.
     *
     * #### Related articles
     * - [Attribution](https://docs.revenuecat.com/docs/attribution)
     */
    @available(*, deprecated, message: "Use the set<NetworkId> functions instead")
    @objc(addAttributionData:fromNetwork:forNetworkUserId:)
    static func addAttributionData(_ data: [String: Any],
                                   from network: AttributionNetwork,
                                   forNetworkUserId networkUserId: String?) {
        if Self.isConfigured {
            Self.shared.post(attributionData: data, fromNetwork: network, forNetworkUserId: networkUserId)
        } else {
            AttributionPoster.store(postponedAttributionData: data,
                                    fromNetwork: network,
                                    forNetworkUserId: networkUserId)
        }
    }

    #endif

}

extension Purchases: SDKSettingsConfigProviderDelegate {

    func sdkSettingsConfigProviderDidUpdate(_ settings: SDKSettings) {
        self.systemInfo.setPreferApplicationLocale(settings.paywalls?.preferApplicationLocale == true)
        self.setDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: settings.diagnostics?.enabled)
    }

    private func setDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: Bool?) {
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            let isEnabledBySDKConfiguration = self.currentConfiguration?.diagnosticsEnabled ?? false
            let decision = resolvedDiagnosticsCollectionDecision(
                remoteDiagnosticsEnabled: remoteDiagnosticsEnabled,
                diagnosticsEnabled: isEnabledBySDKConfiguration
            )
            Logger.debug(Strings.diagnostics.diagnostics_collection_decision(
                isEnabled: decision == .enabled,
                isEnabledBySDKConfiguration: remoteDiagnosticsEnabled == nil
            ))
            self.diagnosticsTracker?.setCollectionDecision(decision)
            Task { [weak self] in
                await self?.purchasesOrchestrator.diagnosticsSynchronizer?.setCollectionDecision(decision)
            }
        }
    }

}

// @unchecked because:
// - It contains `NotificationCenter`, which isn't thread-safe as of Swift 5.7.
// - It has a mutable `privateDelegate` (this isn't actually thread-safe!)
// - It has a mutable `customerInfoObservationDisposable` because it's late-initialized in the constructor
//
// One could argue this warrants making this class non-Sendable, but the annotation allows its usage in
// async contexts in a much more simple way without errors like:
// "Capture of 'self' with non-sendable type 'Purchases' in a `@Sendable` closure"
extension Purchases: @unchecked Sendable {}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
func initialDiagnosticsCollectionDecision(
    remoteConfigEnabled: Bool
) -> DiagnosticsCollectionDecision {
    return remoteConfigEnabled ? .undetermined : .disabled
}

/// Resolves diagnostics collection using the remote setting when present, otherwise falling back
/// to ``Configuration/Builder/with(diagnosticsEnabled:)``. The remote setting is enabled only at
/// the developer's request or with their explicit approval.
@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
func resolvedDiagnosticsCollectionDecision(
    remoteDiagnosticsEnabled: Bool?,
    diagnosticsEnabled: Bool
) -> DiagnosticsCollectionDecision {
    return .init(enabled: remoteDiagnosticsEnabled ?? diagnosticsEnabled)
}

// MARK: Internal

extension Purchases {

    /// Caches the `PresentedOfferingContext` and an optional `PaywallEvent` for a product.
    /// Used by `RevenueCatUI` for StoreView integration and when `purchasesAreCompletedBy` is `.myApp`
    /// so that `Transaction.updates` can attribute the purchase to the paywall/offering.
    @_spi(Internal) public func cachePurchaseData(
        presentedOfferingContext: PresentedOfferingContext,
        paywallEvent: PaywallEvent?,
        productIdentifier: String
    ) {
        self.purchasesOrchestrator.cachePurchaseData(
            presentedOfferingContext: presentedOfferingContext,
            paywallEvent: paywallEvent,
            productIdentifier: productIdentifier
        )
    }

    /// Clears cached purchase data for a product.
    /// Used by `RevenueCatUI` when `purchasesAreCompletedBy` is `.myApp`
    /// and the purchase is cancelled or fails.
    @_spi(Internal) public func clearCachedPurchaseData(productIdentifier: String) {
        self.purchasesOrchestrator.clearCachedPurchaseData(productIdentifier: productIdentifier)
    }

    /// Purchases a package, optionally with a promotional offer and/or paywall event.
    /// The paywall event is passed through the purchase call tree so the SK2 path
    /// can attribute the purchase deterministically.
    @_spi(Internal) public func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?
    ) async throws -> PurchaseResultData {
        return try await self.purchase(
            package: package,
            promotionalOffer: promotionalOffer,
            paywallEvent: paywallEvent,
            presentationContext: nil
        )
    }

    /// Purchases a package while anchoring purchase-related UI to a platform presentation context.
    @_spi(Internal) public func purchase(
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

    /// Purchases a package and reports an explicit StoreKit 2 cancellation before fetching customer info.
    @_spi(Internal) public func purchase(
        package: Package,
        promotionalOffer: PromotionalOffer?,
        paywallEvent: PaywallEvent?,
        presentationContext: PresentationContext?,
        onStoreKit2UserCancelled: (@MainActor @Sendable () -> Void)?
    ) async throws -> PurchaseResultData {
        return try await withUnsafeThrowingContinuation { continuation in
            self.purchasesOrchestrator.purchase(
                product: package.storeProduct,
                package: package,
                promotionalOffer: promotionalOffer?.signedData,
                presentationContext: presentationContext,
                metadata: nil,
                paywallEvent: paywallEvent,
                trackDiagnostics: true,
                onStoreKit2UserCancelled: onStoreKit2UserCancelled
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(
                    with: Result(customerInfo, error)
                        .map { PurchaseResultData(transaction, $0, userCancelled) }
                )
            }
        }
    }

    /// Exposed so adapter modules (e.g., RevenueCatAdMob) can read the configured key.
    @_spi(Internal) public var apiKey: String {
        return self.systemInfo.apiKey
    }

    // swiftlint:disable missing_docs
    @_spi(Internal) public var preferredLocales: [String] {
        return self.systemInfo.preferredLocales
    }

    // swiftlint:disable missing_docs
    @_spi(Internal) public var isUIPreviewMode: Bool {
        return self.systemInfo.dangerousSettings.uiPreviewMode
    }

    // `preferredLocales` will always include the preferred locale override if set, so this
    // property is only useful for reading the override value
    // swiftlint:disable missing_docs
    @_spi(Internal) public var preferredLocaleOverride: String? {
        return self.systemInfo.preferredLocaleOverride
    }

    // Exposes whether workflows and remote config are available to RevenueCatUI, which
    // can't see the custom entitlement computation mode.
    // swiftlint:disable missing_docs
    @_spi(Internal) public var remoteConfigEnabled: Bool {
        return self.systemInfo.remoteConfigEnabled
    }

    // swiftlint:disable missing_docs
    @_spi(Internal) public static var installationMethod: String {
        return SystemInfo.installationMethod
    }
}

extension Purchases: InternalPurchasesType {

    internal func healthRequest(signatureVerification: Bool) async throws {
        do {
            try await self.backend.healthRequest(signatureVerification: signatureVerification)
        } catch {
            throw NewErrorUtils.purchasesError(withUntypedError: error)
        }
    }

    #if DEBUG
    internal func healthReport() async -> PurchasesDiagnostics.SDKHealthReport {
        await self.healthManager.healthReport()
    }
    #endif

    @discardableResult
    internal func updateProductEntitlementMappingCache() -> Task<Void, Never>? {
        return self.offlineEntitlementsManager.updateProductsEntitlementsCache()
    }

    var responseVerificationMode: Signing.ResponseVerificationMode {
        return self.systemInfo.responseVerificationMode
    }

}

/// Necessary because `ErrorUtils` inside of `Purchases` finds the obsoleted type.
internal typealias NewErrorUtils = ErrorUtils

// MARK: - Custom Paywall Impressions

extension Purchases {

    /// Tracks an impression for a custom paywall.
    ///
    /// Call this method when your custom (non-RevenueCat) paywall is displayed to a user.
    /// This enables RevenueCat to track paywall impressions for analytics.
    ///
    /// - Important: Each call creates a separate impression event. Call this once per paywall presentation,
    ///   not in SwiftUI's `onAppear` or similar callbacks that may fire multiple times for the same display.
    ///
    /// - Parameter params: Parameters for the custom paywall impression.
    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    @objc public func trackCustomPaywallImpression(_ params: CustomPaywallImpressionParams) {
        let cachedOfferings = self.offeringsManager.cachedOfferings
        let resolvedOfferingId: String?
        let resolvedPresentedOfferingContext: PresentedOfferingContext?

        if let presentedOfferingContext = params.presentedOfferingContext {
            resolvedOfferingId = params.offeringId
            resolvedPresentedOfferingContext = presentedOfferingContext
        } else if let offeringId = params.offeringId {
            let resolvedOffering = cachedOfferings?[offeringId]
            resolvedOfferingId = offeringId
            resolvedPresentedOfferingContext = resolvedOffering?.presentedOfferingContext
        } else {
            let resolvedOffering = cachedOfferings?.current
            resolvedOfferingId = resolvedOffering?.identifier
            resolvedPresentedOfferingContext = resolvedOffering?.presentedOfferingContext
        }

        Task {
            let event = CustomPaywallEvent.impression(
                .init(),
                .init(
                    paywallId: params.paywallId,
                    offeringId: resolvedOfferingId,
                    presentedOfferingContext: resolvedPresentedOfferingContext
                )
            )
            await self.eventsManager?.track(featureEvent: event)
        }
    }

    /// Tracks an impression for a custom paywall with no additional parameters.
    ///
    /// Call this method when your custom (non-RevenueCat) paywall is displayed to a user.
    /// This enables RevenueCat to track paywall impressions for analytics.
    ///
    /// - Important: Each call creates a separate impression event. Call this once per paywall presentation,
    ///   not in SwiftUI's `onAppear` or similar callbacks that may fire multiple times for the same display.
    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    @objc public func trackCustomPaywallImpression() {
        trackCustomPaywallImpression(CustomPaywallImpressionParams())
    }

}

// MARK: - Multiseat Sheet Presentations
extension Purchases {

    #if os(iOS) || os(macOS)
    @available(iOS 27.3, macOS 27.3, *)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(multiSeatDataSharingConsentEligibilityForStoreProduct:completion:)
    public func multiSeatDataSharingConsentEligibility(
        for storeProduct: StoreProduct
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        return try await self.multiSeatSheetsHelper.multiSeatDataSharingConsentEligibility(for: storeProduct)
    }

    @available(iOS 27.3, macOS 27.3, *)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(multiSeatDataSharingConsentEligibilityForPackage:completion:)
    public func multiSeatDataSharingConsentEligibility(
        for package: Package
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        return try await self.multiSeatDataSharingConsentEligibility(for: package.storeProduct)
    }
    #endif

    // UIKit
    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatInvitationSheetForStoreProduct:fromViewController:completion:)
    public func presentMultiSeatInvitationSheet(
        for storeProduct: StoreProduct,
        from viewController: UIViewController
    ) async throws {
        try await self.multiSeatSheetsHelper.presentMultiSeatInvitationSheet(
            for: storeProduct,
            from: viewController
        )
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatInvitationSheetForPackage:fromViewController:completion:)
    public func presentMultiSeatInvitationSheet(
        for package: Package,
        from viewController: UIViewController
    ) async throws {
        try await self.presentMultiSeatInvitationSheet(for: package.storeProduct, from: viewController)
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatDataSharingConsentSheetForStoreProduct:fromViewController:completion:)
    public func presentMultiSeatDataSharingConsentSheet(
        for storeProduct: StoreProduct,
        from viewController: UIViewController
    ) async throws {
        try await self.multiSeatSheetsHelper.presentMultiSeatDataSharingConsentSheet(
            for: storeProduct,
            from: viewController
        )
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatDataSharingConsentSheetForPackage:fromViewController:completion:)
    public func presentMultiSeatDataSharingConsentSheet(
        for package: Package,
        from viewController: UIViewController
    ) async throws {
        try await self.presentMultiSeatDataSharingConsentSheet(for: package.storeProduct, from: viewController)
    }
    #endif

    // AppKit
    #if os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatInvitationSheetForStoreProduct:fromWindow:completion:)
    public func presentMultiSeatInvitationSheet(
        for storeProduct: StoreProduct,
        from window: NSWindow
    ) async throws {
        try await self.multiSeatSheetsHelper.presentMultiSeatInvitationSheet(
            for: storeProduct,
            from: window
        )
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatInvitationSheetForPackage:fromWindow:completion:)
    public func presentMultiSeatInvitationSheet(
        for package: Package,
        from window: NSWindow
    ) async throws {
        try await self.presentMultiSeatInvitationSheet(for: package.storeProduct, from: window)
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatDataSharingConsentSheetForStoreProduct:fromWindow:completion:)
    public func presentMultiSeatDataSharingConsentSheet(
        for storeProduct: StoreProduct,
        from window: NSWindow
    ) async throws {
        try await self.multiSeatSheetsHelper.presentMultiSeatDataSharingConsentSheet(
            for: storeProduct,
            from: window
        )
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @_spi(Experimental)
    @objc(presentMultiSeatDataSharingConsentSheetForPackage:fromWindow:completion:)
    public func presentMultiSeatDataSharingConsentSheet(
        for package: Package,
        from window: NSWindow
    ) async throws {
        try await self.presentMultiSeatDataSharingConsentSheet(for: package.storeProduct, from: window)
    }
    #endif

    /// Used by the SwiftUI multiseat sheet modifiers, which need the original transaction ID before
    /// presenting StoreKit's sheet.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    internal func originalTransactionIDForMultiSeatSheet(for storeProduct: StoreProduct) async throws -> UInt64 {
        return try await self.multiSeatSheetsHelper.originalTransactionIDForMultiSeatSheet(for: storeProduct)
    }

    #if os(iOS) || os(macOS)
    /// Used by the SwiftUI multiseat data sharing consent sheet modifier: looks up the original transaction ID
    /// and checks that the customer is eligible to be asked for consent for that same ID, as StoreKit requires
    /// before presenting the sheet.
    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    internal func originalTransactionIDForMultiSeatDataSharingConsentSheet(
        for storeProduct: StoreProduct
    ) async throws -> UInt64 {
        return try await self.multiSeatSheetsHelper.originalTransactionIDForMultiSeatDataSharingConsentSheet(
            for: storeProduct
        )
    }
    #endif

}

internal extension Purchases {

    var isStoreKit1Configured: Bool {
        return self.paymentQueueWrapper.sk1Wrapper != nil
    }

    var isStoreKit2EnabledAndAvailable: Bool {
        return self.systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable
    }

    #if DEBUG

    func workflowIds() async -> [String] {
        return await self.workflowManager.workflowIds()
    }

    func workflowId(forOfferingIdentifier offeringID: String) async -> String? {
        return await self.workflowManager.workflowId(forOfferingId: offeringID)
    }

    func checkpointIds() async -> [String] {
        return await self.checkpointsConfigProvider.checkpointIds()
    }

    /// - Returns: the parsed `AppleReceipt`
    ///
    /// - Warning: this is only meant for integration tests, as a way to debug purchase failures.
    func fetchReceipt(_ policy: ReceiptRefreshPolicy) async throws -> AppleReceipt? {
        let receipt = await self.receiptFetcher.receiptData(refreshPolicy: policy)

        return try receipt.map { try PurchasesReceiptParser.default.parse(from: $0) }
    }

    #endif

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    /// - Parameter syncedAttribute: will be called for every attribute that is updated
    /// - Parameter completion: will be called once all attributes have completed syncing
    func syncSubscriberAttributes(
        syncedAttribute: (@Sendable (PublicError?) -> Void)? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        self.attribution.syncAttributesForAllUsers(
            currentAppUserID: self.appUserID,
            syncedAttribute: { @Sendable in syncedAttribute?($0?.asPublicError) },
            completion: completion
        )
    }

    #endif

}

#if DEBUG

// MARK: - Exposed data for testing only

internal extension Purchases {

    /// Tests can observe queued warmups without retaining Purchases or changing their scheduling.
    static let eligibilityCacheWarmupStarted: Atomic<(@Sendable () -> (@Sendable () -> Void))?> = .init(nil)
    static let eligibilityCacheWarmupTaskCreated: Atomic<(@Sendable (Task<Void, Never>) -> Void)?> = .init(nil)

    var networkTimeout: TimeInterval {
        return self.backend.networkTimeout
    }

    /// The timeout the shared request timeout manager hands out for a request that can't be reduced by the
    /// per-host memory, which is the configured network timeout whenever the developer customized it.
    var requestTimeoutManagerBaseTimeout: TimeInterval {
        return self.backend.requestTimeoutManagerBaseTimeout
    }

    var storeKitTimeout: TimeInterval {
        return self.productsManager.requestTimeout
    }

    var observerMode: Bool {
        return self.systemInfo.observerMode
    }

    var deviceIdentifierCollectionMode: DeviceIdentifierCollectionMode {
        return self.systemInfo.deviceIdentifierCollectionMode
    }

    var configuredUserDefaults: UserDefaults {
        return self.userDefaults
    }

    var weakIdentityManager: WeakBox<IdentityManager> {
        return WeakBox(self.identityManager)
    }

    var offlineCustomerInfoEnabled: Bool {
        return self.backend.offlineCustomerInfoEnabled && self.systemInfo.supportsOfflineEntitlements
    }

    var publicKey: Signing.PublicKey? {
        return self.systemInfo.responseVerificationMode.publicKey
    }

    var receiptURL: URL? {
        return self.receiptFetcher.receiptURL
    }

    func invalidateOfferingsCache() {
        self.offeringsManager.invalidateCachedOfferings(appUserID: self.appUserID)
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func flushPaywallEvents(count: Int) async throws -> Int {
        return try await self.eventsManager?.flushFeatureEvents(batchSize: count) ?? 0
    }

}

#endif

// MARK: Private

private extension Purchases {

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    /// For a backend change made outside StoreKit, which no receipt post brings back. `nil` if no fetch lands.
    func fetchCustomerInfoRetryingTransientErrors(appUserID: String) async -> CustomerInfo? {
        return await Async.retry(maximumRetries: 3) {
            do {
                let info = try await self.customerInfoManager.customerInfo(appUserID: appUserID,
                                                                           fetchPolicy: .fetchCurrent)
                return (shouldRetry: false, info)
            } catch {
                let isTransient = (error as? BackendError)?.isTransient ?? false
                return (shouldRetry: isTransient, nil)
            }
        }
    }
    #endif

    func handleCustomerInfoChanged(from old: CustomerInfo?, to new: CustomerInfo) {
        if old != nil {
            self.trialOrIntroPriceEligibilityChecker.clearCache()
            self.purchasedProductsFetcher?.clearCache()

            if #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *),
               let cache = self.paywallCache {
                self.operationDispatcher.dispatchOnWorkerThread {
                    await cache.clearEligibilityCache()
                }
            }
        }

        self.delegate?.purchases?(self, receivedUpdated: new)
    }

    @objc func applicationDidBecomeActive() {
        purchasesOrchestrator.handleApplicationDidBecomeActive()
    }

    @objc func applicationWillEnterForeground() {
        Logger.debug(Strings.configure.application_foregrounded)

        self.systemInfo.isAppBackgroundedState = false

        // if IAM is enabled and we don't have tokens for the current (anonymous) user,
        // then attempt to get them. If this fails, this will invoke the authentication delegate's
        // callback about failure, because it was not explicitly user-initiated
        self.logInIfNeeded()

        // Note: it's important that we observe "will enter foreground" instead of
        // "did become active" so that we don't trigger cache updates in the middle
        // of purchases due to pop-ups stealing focus from the app.
        let appUserID = self.appUserID
        self.updateAllCachesIfNeeded(
            isAppBackgrounded: false,
            fetchContext: .foreground,
            customerInfoCompletion: { [weak self] result in
                guard case .success = result, self?.appUserID == appUserID else { return }
                self?.dispatchSyncSubscriberAttributes()
            }
        )
        self.customerInfoManager.checkPromotionalEntitlementExpirations()
        self.transactionMetadataSyncHelper.syncIfNeeded(
            allowSharingAppStoreAccount: self.purchasesOrchestrator.allowSharingAppStoreAccount
        )

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        #if os(iOS) || os(macOS) || VISION_OS
        if #available(iOS 14.3, macOS 11.1, macCatalyst 14.3, *) {
            self.attribution.postAdServicesTokenOncePerInstallIfNeeded()
        }
        #endif

        self.purchasesOrchestrator.postEventsIfNeeded(delayed: true)

        #endif
    }

    @objc func applicationDidEnterBackground() {
        self.systemInfo.isAppBackgroundedState = true
    }

    @objc func applicationWillResignActive() {
        self.dispatchSyncSubscriberAttributesIfCustomerInfoAvailable()

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.purchasesOrchestrator.postEventsIfNeeded()
        #endif
    }

    func subscribeToAppStateNotifications() {
        self.notificationCenter.addObserver(self,
                                            selector: #selector(self.applicationWillEnterForeground),
                                            name: SystemInfo.applicationWillEnterForegroundNotification,
                                            object: nil)

        self.notificationCenter.addObserver(self,
                                            selector: #selector(self.applicationWillResignActive),
                                            name: SystemInfo.applicationWillResignActiveNotification,
                                            object: nil)

        self.notificationCenter.addObserver(self,
                                            selector: #selector(self.applicationDidEnterBackground),
                                            name: SystemInfo.applicationDidEnterBackgroundNotification,
                                            object: nil)

        self.notificationCenter.addObserver(self,
                                            selector: #selector(self.applicationDidBecomeActive),
                                            name: SystemInfo.applicationDidBecomeActiveNotification,
                                            object: nil)
    }

    func dispatchSyncSubscriberAttributes() {
        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.operationDispatcher.dispatchOnWorkerThread {
            self.syncSubscriberAttributes()
        }
        #endif
    }

    private func dispatchSyncSubscriberAttributesIfCustomerInfoAvailable() {
        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.operationDispatcher.dispatchOnWorkerThread {
            // Ensure the customer is created server-side before syncing attributes.
            // That check decodes CustomerInfo, so keep it off the main thread.
            guard self.hasCachedCustomerInfo(for: self.appUserID) else { return }
            self.syncSubscriberAttributes()
        }
        #endif
    }

    private func hasCachedCustomerInfo(for appUserID: String) -> Bool {
        return (try? self.customerInfoManager.cachedCustomerInfo(appUserID: appUserID)) != nil
    }

    private func performInitialForegroundSetup() {
        self.systemInfo.isApplicationBackgrounded { [weak self] isBackgrounded in
            guard !isBackgrounded, let self = self else { return }

            self.logInIfNeeded()

            self.operationDispatcher.dispatchOnWorkerThread { [weak self] in
                self?.updateAllCaches(
                    isAppBackgrounded: isBackgrounded,
                    fetchContext: .appStart,
                    completion: nil
                )

                // Run the health check after all cache operations have been
                // enqueued on the serial queue, so it doesn't block user-facing requests.
                #if DEBUG && !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
                self?.enqueueHealthCheckIfNeeded()
                #endif
            }
        }
    }

    #if DEBUG && !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    private func enqueueHealthCheckIfNeeded() {
        // This is a workaround and needs to be fixed at some point. Explanation:
        // The StoreKit integration tests are very time sensitive and set very
        // short expiry times for most products. This results in flakiness, which
        // is further aggravated by the fact that the health check adds an extra async
        // method and thus an extra delay.
        // To avoid this, we skip the health check when running integration tests.
        // This is not ideal, and we should consider making the tests more resilient
        // in the future.
        guard !ProcessInfo.isRunningIntegrationTests else { return }

        let appUserID = self.appUserID

        Task { [weak self] in
            guard let availability = try? await self?.backend.healthReportAvailabilityRequest(
                appUserID: appUserID
            ), availability.reportLogs else {
                return
            }
            await self?.healthManager.logSDKHealthReportOutcome()
        }
    }
    #endif

    func updateAllCachesIfNeeded(
        isAppBackgrounded: Bool,
        fetchContext: RemoteConfigFetchContext,
        customerInfoCompletion: CustomerInfoManager.CustomerInfoCompletion? = nil
    ) {
        guard !self.systemInfo.dangerousSettings.uiPreviewMode else {
            // No need to update caches every time when in UI preview mode.
            // Only needed at configuration time
            return
        }

        self.remoteConfigManager.refreshRemoteConfigIfStale(
            fetchContext: fetchContext,
            isAppBackgrounded: isAppBackgrounded
        )

        if !self.systemInfo.dangerousSettings.customEntitlementComputation {
            self.updateProductEntitlementMappingCache()
            self.customerInfoManager.fetchAndCacheCustomerInfoIfStale(appUserID: self.appUserID,
                                                                      isAppBackgrounded: isAppBackgrounded,
                                                                      completion: customerInfoCompletion)
        }

        if self.deviceCache.isOfferingsCacheStale(isAppBackgrounded: isAppBackgrounded) {
            self.updateOfferingsCache(isAppBackgrounded: isAppBackgrounded)
        }
    }

    func updateAllCaches(
        fetchContext: RemoteConfigFetchContext,
        completion: ((Result<CustomerInfo, PublicError>) -> Void)?
    ) {
        self.systemInfo.isApplicationBackgrounded { isAppBackgrounded in
            self.updateAllCaches(
                isAppBackgrounded: isAppBackgrounded,
                fetchContext: fetchContext,
                completion: completion
            )
        }
    }

    func updateAllCaches(
        isAppBackgrounded: Bool,
        fetchContext: RemoteConfigFetchContext,
        completion: ((Result<CustomerInfo, PublicError>) -> Void)?
    ) {
        Logger.verbose(Strings.purchase.updating_all_caches)

        self.remoteConfigManager.refreshRemoteConfig(
            fetchContext: fetchContext,
            isAppBackgrounded: isAppBackgrounded
        )

        if self.systemInfo.dangerousSettings.customEntitlementComputation ||
            self.systemInfo.dangerousSettings.uiPreviewMode {
            if let completion = completion {
                let error = NewErrorUtils.featureNotAvailableInCustomEntitlementsComputationModeError()
                completion(.failure(error.asPublicError))
            }
        } else {
            self.updateProductEntitlementMappingCache()
            self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: self.appUserID,
                                                               isAppBackgrounded: isAppBackgrounded) { @Sendable in
                completion?($0.mapError { $0.asPublicError })
            }
        }

        self.updateOfferingsCache(isAppBackgrounded: isAppBackgrounded)
    }

    // Used when delegate is being set
    func sendCachedCustomerInfoToDelegateIfExists() {
        guard let info = try? self.customerInfoManager.cachedCustomerInfo(appUserID: self.appUserID) else {
            return
        }

        self.delegate?.purchases?(self, receivedUpdated: info)
        self.customerInfoManager.setLastSentCustomerInfo(info)
        self.customerInfoManager.trackPromotionalEntitlementExpirations(of: info, appUserID: self.appUserID)
    }

    private func updateOfferingsCache(isAppBackgrounded: Bool) {
        self.offeringsManager.updateOfferingsCache(
            appUserID: self.appUserID,
            isAppBackgrounded: isAppBackgrounded
        ) { [weak self] offeringsResultData in
            if #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *),
               let offerings = offeringsResultData.value?.offerings {
                self?.scheduleCachePrewarming(offerings: offerings)
            }
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    private func scheduleCachePrewarming(offerings: Offerings) {
        guard let cache = self.paywallCache else {
            return
        }
        #if DEBUG
        let warmupFinished = Self.eligibilityCacheWarmupStarted.value?()
        #endif
        let priority = self.currentConfiguration?.introEligibilityWarmupPriority
            ?? Configuration.introEligibilityWarmupPriorityDefault
        let warmupTask = self.operationDispatcher.dispatchOnWorkerThread(priority: priority) {
            #if DEBUG
            defer { warmupFinished?() }
            #endif
            await cache.prewarmEligibilityCache(offerings: offerings)
        }
        #if DEBUG
        Self.eligibilityCacheWarmupTaskCreated.value?(warmupTask)
        #else
        _ = warmupTask
        #endif
        self.operationDispatcher.dispatchOnWorkerThread {
            await cache.prewarmPaywallAssetsCache(offerings: offerings)
        }
        self.operationDispatcher.dispatchOnWorkerThread {
            await cache.prewarmPaywallFontsCache(offerings: offerings)
        }
    }

}

private struct SendableRecordPurchaseCompletion: @unchecked Sendable {

    let run: (StoreTransaction?, PublicError?) -> Void

}

// MARK: - Win-Back Offers
#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
extension Purchases {

    /**
     * Returns the win-back offers that the subscriber is eligible for on the provided product.
     *
     * - Parameter product: The product to check for eligible win-back offers.
     * - Returns: The win-back offers on the given product that a subscriber is eligible for.
     * - Important: Win-back offers are only supported when the SDK is running with StoreKit 2 enabled.
     */
    public func eligibleWinBackOffers(
        forProduct product: StoreProduct
    ) async throws -> [WinBackOffer] {
        return try await self.purchasesOrchestrator.eligibleWinBackOffers(forProduct: product)
    }

    /**
     * Returns the win-back offers that the subscriber is eligible for on the provided package.
     *
     * - Parameter package: The package to check for eligible win-back offers.
     * - Returns: The win-back offers on the given product that a subscriber is eligible for.
     * - Important: Win-back offers are only supported when the SDK is running with StoreKit 2 enabled.
     */
    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    public func eligibleWinBackOffers(
        forPackage package: Package
    ) async throws -> [WinBackOffer] {
        return try await self.eligibleWinBackOffers(forProduct: package.storeProduct)
    }

    /**
     * Returns the win-back offers that the subscriber is eligible for on the provided product.
     *
     * - Parameter product: The product to check for eligible win-back offers.
     * - Parameter completion: A completion block that is called with the eligible win-back
     * offers for the provided product.
     * - Important: Win-back offers are only supported when the SDK is running with StoreKit 2 enabled.
     */
    @objc public func eligibleWinBackOffers(
        forProduct product: StoreProduct,
        completion: @escaping @Sendable ([WinBackOffer]?, PublicError?) -> Void
    ) {
        Task {
            do {
                let eligibleWinBackOffers = try await self.eligibleWinBackOffers(forProduct: product)
                OperationDispatcher.dispatchOnMainActor {
                    completion(eligibleWinBackOffers, nil)
                }
            } catch {
                let publicError = NewErrorUtils.purchasesError(withUntypedError: error).asPublicError
                OperationDispatcher.dispatchOnMainActor {
                    completion(nil, publicError)
                }
            }
        }
    }

    /**
     * Returns the win-back offers that the subscriber is eligible for on the provided package.
     *
     * - Parameter package: The package to check for eligible win-back offers.
     * - Parameter completion: A completion block that is called with the eligible win-back
     * offers for the provided product.
     * - Important: Win-back offers are only supported when the SDK is running with StoreKit 2 enabled.
     */
    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    @objc public func eligibleWinBackOffers(
        forPackage package: Package,
        completion: @escaping @Sendable ([WinBackOffer]?, PublicError?) -> Void
    ) {
        self.eligibleWinBackOffers(
            forProduct: package.storeProduct
        ) { winBackOffers, error in
            completion(winBackOffers, error)
        }
    }
}
#endif
