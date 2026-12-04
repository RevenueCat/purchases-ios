//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CustomerInfoManager.swift
//
//  Created by Joshua Liebowitz on 8/5/21.

import Foundation

// swiftlint:disable file_length
// swiftlint:disable:next type_body_length
class CustomerInfoManager {

    typealias CustomerInfoCompletion = @MainActor @Sendable (Result<CustomerInfo, BackendError>) -> Void

    private let offlineEntitlementsManager: OfflineEntitlementsManager
    private let operationDispatcher: OperationDispatcher
    private let backend: Backend
    private let deviceCache: DeviceCache
    private let systemInfo: SystemInfo
    private let transactionFetcher: StoreKit2TransactionFetcherType
    private let transactionPoster: TransactionPosterType

    private var diagnosticsTracker: DiagnosticsTrackerType?
    private let dateProvider: DateProvider

    /// Used to avoid notifying observers with a `CustomerInfo` that belongs to a user that is no longer current.
    /// Weak because `IdentityManager` keeps a strong reference to this class.
    weak var currentUserProvider: CurrentUserProvider?

    /// Underlying synchronized data for in-memory-only mutable state.
    private let data: Atomic<Data>

    private let promotionalEntitlementExpirationScheduler: PromotionalEntitlementExpirationScheduler

    init(offlineEntitlementsManager: OfflineEntitlementsManager,
         operationDispatcher: OperationDispatcher,
         deviceCache: DeviceCache,
         backend: Backend,
         transactionFetcher: StoreKit2TransactionFetcherType,
         transactionPoster: TransactionPosterType,
         systemInfo: SystemInfo,
         dateProvider: DateProvider = DateProvider(),
         promotionalEntitlementExpirationScheduler: PromotionalEntitlementExpirationScheduler = .init()
    ) {
        self.offlineEntitlementsManager = offlineEntitlementsManager
        self.operationDispatcher = operationDispatcher
        self.backend = backend
        self.transactionFetcher = transactionFetcher
        self.transactionPoster = transactionPoster
        self.systemInfo = systemInfo
        self.dateProvider = dateProvider
        self.deviceCache = deviceCache
        self.promotionalEntitlementExpirationScheduler = promotionalEntitlementExpirationScheduler

        self.data = .init(.init())

        self.promotionalEntitlementExpirationScheduler.handler = { [weak self] appUserID in
            self?.handlePromotionalEntitlementsExpired(appUserID: appUserID)
        }
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    convenience init(offlineEntitlementsManager: OfflineEntitlementsManager,
                     operationDispatcher: OperationDispatcher,
                     deviceCache: DeviceCache,
                     backend: Backend,
                     transactionFetcher: StoreKit2TransactionFetcherType,
                     transactionPoster: TransactionPosterType,
                     systemInfo: SystemInfo,
                     diagnosticsTracker: DiagnosticsTrackerType?,
                     dateProvider: DateProvider = DateProvider()
    ) {
        self.init(offlineEntitlementsManager: offlineEntitlementsManager,
                  operationDispatcher: operationDispatcher,
                  deviceCache: deviceCache,
                  backend: backend,
                  transactionFetcher: transactionFetcher,
                  transactionPoster: transactionPoster,
                  systemInfo: systemInfo,
                  dateProvider: dateProvider)
        self.diagnosticsTracker = diagnosticsTracker
    }

    func fetchAndCacheCustomerInfo(appUserID: String,
                                   isAppBackgrounded: Bool,
                                   completion: CustomerInfoCompletion?) {
        let mappedCompetion: CustomerInfoDataCompletion?
        if let completion {
            mappedCompetion = { customerInfoData in
                completion(customerInfoData.result)
            }
        } else {
            mappedCompetion = nil
        }
        self.fetchAndCacheCustomerInfoData(appUserID: appUserID,
                                           isAppBackgrounded: isAppBackgrounded,
                                           completion: mappedCompetion)
    }

    func fetchAndCacheCustomerInfoIfStale(appUserID: String,
                                          isAppBackgrounded: Bool,
                                          completion: CustomerInfoCompletion?) {
        let mappedCompetion: CustomerInfoDataCompletion?
        if let completion {
            mappedCompetion = { customerInfoData in
                completion(customerInfoData.result)
            }
        } else {
            mappedCompetion = nil
        }
        self.fetchAndCacheCustomerInfoDataIfStale(appUserID: appUserID,
                                                  isAppBackgrounded: isAppBackgrounded,
                                                  completion: mappedCompetion)
    }

    // swiftlint:disable:next function_body_length
    func customerInfo(
        appUserID: String,
        fetchPolicy: CacheFetchPolicy,
        trackDiagnostics: Bool = false,
        completion: CustomerInfoCompletion?
    ) {
        self.trackGetCustomerInfoStartedIfNeeded(trackDiagnostics: trackDiagnostics)
        let startTime = self.dateProvider.now()

        switch fetchPolicy {
        case .fromCacheOnly:
            self.operationDispatcher.dispatchOnMainActor {
                let result = Result { try self.cachedCustomerInfo(appUserID: appUserID) }

                // We want the specific error for diagnostics
                let resultForDiagnostics: Result<CustomerInfo, Error> = Result(
                    result.value as? CustomerInfo,
                    result.error ?? BackendError.missingCachedCustomerInfo()
                )
                self.trackGetCustomerInfoResultIfNeeded(trackDiagnostics: trackDiagnostics,
                                                        startTime: startTime,
                                                        cacheFetchPolicy: fetchPolicy,
                                                        hadUnsyncedPurchasesBefore: nil,
                                                        usedOfflineEntitlements: false,
                                                        result: resultForDiagnostics)

                // But for callers we only pass `.missingCachedCustomerInfo()` error
                completion?(
                    Result(result.value as? CustomerInfo, .missingCachedCustomerInfo())
                )
            }

        case .fetchCurrent:
            self.systemInfo.isApplicationBackgrounded { [self] isAppBackgrounded in
                self.fetchAndCacheCustomerInfoData(
                    appUserID: appUserID,
                    isAppBackgrounded: isAppBackgrounded
                ) { [weak self] customerInfoData in
                    self?.trackGetCustomerInfoResultIfNeeded(
                        trackDiagnostics: trackDiagnostics,
                        startTime: startTime,
                        cacheFetchPolicy: fetchPolicy,
                        customerInfoDataResult: customerInfoData)
                    completion?(customerInfoData.result)
                }
            }

        case .cachedOrFetched:
            let completionCalled: Bool
            if let infoFromCache = try? self.cachedCustomerInfo(appUserID: appUserID) {
                Logger.debug(Strings.customerInfo.vending_cache)
                completionCalled = true

                self.trackGetCustomerInfoResultIfNeeded(trackDiagnostics: trackDiagnostics,
                                                        startTime: startTime,
                                                        cacheFetchPolicy: fetchPolicy,
                                                        hadUnsyncedPurchasesBefore: nil,
                                                        usedOfflineEntitlements: false,
                                                        result: .success(infoFromCache))
                if let completion = completion {
                    self.operationDispatcher.dispatchOnMainActor {
                        completion(.success(infoFromCache))
                    }
                }
            } else {
                completionCalled = false
            }

            // Prevent calling completion twice.
            let completionIfNotCalledAlready: CustomerInfoDataCompletion?
            if completionCalled {
                completionIfNotCalledAlready = nil
            } else {
                completionIfNotCalledAlready = { [weak self] customerInfoData in
                    self?.trackGetCustomerInfoResultIfNeeded(
                        // Only track diagnostics upon calling completion
                        trackDiagnostics: trackDiagnostics && !completionCalled,
                        startTime: startTime,
                        cacheFetchPolicy: fetchPolicy,
                        customerInfoDataResult: customerInfoData)
                    completion?(customerInfoData.result)
                }
            }

            self.systemInfo.isApplicationBackgrounded { [self] isAppBackgrounded in
                self.operationDispatcher.dispatchOnWorkerThread {
                    self.fetchAndCacheCustomerInfoDataIfStale(appUserID: appUserID,
                                                              isAppBackgrounded: isAppBackgrounded,
                                                              completion: completionIfNotCalledAlready)
                }
            }

        case .notStaleCachedOrFetched:
            let infoFromCache = try? self.cachedCustomerInfo(appUserID: appUserID)

            self.systemInfo.isApplicationBackgrounded { [self] isAppBackgrounded in
                let isCacheStale = self.deviceCache.isCustomerInfoCacheStale(
                    appUserID: appUserID,
                    isAppBackgrounded: isAppBackgrounded
                )

                if let infoFromCache = infoFromCache, !isCacheStale {
                    Logger.debug(Strings.customerInfo.vending_cache)
                    self.trackGetCustomerInfoResultIfNeeded(trackDiagnostics: trackDiagnostics,
                                                            startTime: startTime,
                                                            cacheFetchPolicy: fetchPolicy,
                                                            hadUnsyncedPurchasesBefore: nil,
                                                            usedOfflineEntitlements: false,
                                                            result: .success(infoFromCache))
                    if let completion = completion {
                        self.operationDispatcher.dispatchOnMainActor {
                            completion(.success(infoFromCache))
                        }
                    }
                } else {
                    self.fetchAndCacheCustomerInfoData(
                        appUserID: appUserID,
                        isAppBackgrounded: isAppBackgrounded
                    ) { [weak self] customerInfoData in
                        self?.trackGetCustomerInfoResultIfNeeded(
                            trackDiagnostics: trackDiagnostics,
                            startTime: startTime,
                            cacheFetchPolicy: fetchPolicy,
                            customerInfoDataResult: customerInfoData)
                        completion?(customerInfoData.result)
                    }
                }
            }
        }
    }

    func cachedCustomerInfo(appUserID: String) throws -> CustomerInfo? {
        guard !self.systemInfo.dangerousSettings.uiPreviewMode else {
            return Self.createPreviewCustomerInfo()
        }

        let cachedCustomerInfoData = self.deviceCache.cachedCustomerInfoData(appUserID: appUserID)
        guard let customerInfoData = cachedCustomerInfoData else { return nil }

        do {
            let info: CustomerInfo = try CustomerInfo.decoder(dateProvider: self.dateProvider)
                .decode(jsonData: customerInfoData)

            if info.schemaVersionIsCompatible {
                return info.loadedFromCache()
            } else {
                let msg = Strings.customerInfo.cached_customerinfo_incompatible_schema.description
                throw ErrorUtils.customerInfoError(withMessage: msg)
            }
        } catch {
            Logger.error("Error loading customer info from cache:\n \(error.localizedDescription)")
            throw error
        }
    }

    func cache(customerInfo: CustomerInfo, appUserID: String) {
        guard !self.systemInfo.dangerousSettings.uiPreviewMode else {
            return
        }

        if customerInfo.shouldCache {
            do {
                let jsonData = try JSONEncoder.default.encode(customerInfo)
                self.deviceCache.cache(customerInfo: jsonData, appUserID: appUserID)

                if let attrs = customerInfo.subscriber.subscriberAttributes?.attributes {
                    let map = Dictionary(uniqueKeysWithValues: attrs.map { ($0.key, $0) })
                    self.deviceCache.merge(subscriberAttributes: map, appUserID: appUserID)
                }
            } catch {
                Logger.error(Strings.customerInfo.error_encoding_customerinfo(error))
            }
        } else {
            Logger.debug(Strings.customerInfo.not_caching_offline_customer_info)
            self.clearCustomerInfoCache(forAppUserID: appUserID)
        }

        self.sendUpdateIfChanged(customerInfo: customerInfo, appUserID: appUserID)
        self.trackPromotionalEntitlementExpirations(of: customerInfo, appUserID: appUserID)
    }

    func clearCustomerInfoCache(forAppUserID appUserID: String) {
        self.deviceCache.clearCustomerInfoCache(appUserID: appUserID)
    }

    func setLastSentCustomerInfo(_ info: CustomerInfo) {
        self.modifyData {
            $0.lastSentCustomerInfo = info
        }
    }

    var customerInfoStream: AsyncStream<CustomerInfo> {
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            if let lastSentCustomerInfo = self.lastSentCustomerInfo {
                continuation.yield(lastSentCustomerInfo)
            }

            let disposable = self.monitorChanges { _, new in continuation.yield(new) }

            continuation.onTermination = { @Sendable _ in disposable() }
        }
    }

    typealias CustomerInfoChangeClosure = (_ old: CustomerInfo?, _ new: CustomerInfo) -> Void

    /// Allows monitoring changes to the active `CustomerInfo`.
    /// - Returns: closure that removes the created observation.
    func monitorChanges(_ changes: @escaping CustomerInfoChangeClosure) -> () -> Void {
        self.modifyData {
            let lastIdentifier = $0.customerInfoObserversByIdentifier.keys
                .sorted()
                .last
            let nextIdentifier = lastIdentifier
                .map { $0 + 1 } // Next index
            ?? 0 // Or default to 0

            $0.customerInfoObserversByIdentifier[nextIdentifier] = changes

            return { [weak self] in
                self?.removeObserver(with: nextIdentifier)
            }
        }
    }

    // Visible for tests
    var lastSentCustomerInfo: CustomerInfo? { return self.data.value.lastSentCustomerInfo }

    private func removeObserver(with identifier: Int) {
        self.modifyData {
            $0.customerInfoObserversByIdentifier.removeValue(forKey: identifier)
        }
    }

    private func sendUpdateIfChanged(customerInfo: CustomerInfo, appUserID: String) {
        self.sendUpdateIfChanged(appUserID: appUserID) { _ in customerInfo }
    }

    /// `makeCustomerInfo` runs inside the lock against the current `lastSentCustomerInfo`; return `nil` to skip.
    private func sendUpdateIfChanged(appUserID: String,
                                     makeCustomerInfo: (CustomerInfo?) -> CustomerInfo?) {
        // Read outside of the lock: `IdentityManager` reads `DeviceCache`, which must not happen while holding `data`.
        let currentAppUserID = self.currentUserProvider?.currentAppUserID

        return self.modifyData {
            let lastSentCustomerInfo = $0.lastSentCustomerInfo
            guard let customerInfo = makeCustomerInfo(lastSentCustomerInfo) else { return }

            if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
                if let tracker = self.diagnosticsTracker, lastSentCustomerInfo != customerInfo {
                    tracker.trackCustomerInfoVerificationResultIfNeeded(customerInfo)
                }
            }

            // A response for a user that is no longer current (e.g. an anonymous fetch that finished
            // after `logIn`) must not be surfaced as the active user's `CustomerInfo`.
            if let currentAppUserID, currentAppUserID != appUserID {
                Logger.debug(Strings.customerInfo.not_sending_customerinfo_for_non_current_user(
                    appUserID: appUserID,
                    currentAppUserID: currentAppUserID
                ))
                return
            }

            guard !$0.customerInfoObserversByIdentifier.isEmpty else {
                return
            }

            let activeEntitlementsChanged = lastSentCustomerInfo.map {
                Set($0.entitlements.active.keys) != Set(customerInfo.entitlements.active.keys)
            } ?? false

            guard lastSentCustomerInfo != customerInfo || activeEntitlementsChanged else {
                return
            }

            if lastSentCustomerInfo == nil {
                Logger.debug(Strings.customerInfo.sending_latest_customerinfo_to_delegate)
            } else if lastSentCustomerInfo == customerInfo {
                Logger.debug(Strings.customerInfo.sending_customerinfo_with_changed_active_entitlements_to_delegate)
            } else {
                Logger.debug(Strings.customerInfo.sending_updated_customerinfo_to_delegate)
            }

            $0.lastSentCustomerInfo = customerInfo

            // This must be async to prevent deadlocks if the observer calls a method that ends up reading
            // this class' data. By making it async, the closure is invoked outside of the lock.
            self.operationDispatcher.dispatchAsyncOnMainThread { [observers = $0.customerInfoObserversByIdentifier] in
                for closure in observers.values {
                    closure(lastSentCustomerInfo, customerInfo)
                }
            }
        }
    }

}

// MARK: - Entitlement expiration

extension CustomerInfoManager {

    /// Starts (or restarts) tracking expirations of `customerInfo`'s active entitlements.
    /// `cache(customerInfo:appUserID:)` does this automatically; this exists for `CustomerInfo`
    /// that was read from cache without going through it.
    func trackPromotionalEntitlementExpirations(of customerInfo: CustomerInfo, appUserID: String) {
        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        guard !self.systemInfo.dangerousSettings.customEntitlementComputation,
              !self.systemInfo.dangerousSettings.uiPreviewMode else {
            return
        }
        // A late response for a user that is no longer current must not replace the current user's tracking.
        if let currentAppUserID = self.currentUserProvider?.currentAppUserID, currentAppUserID != appUserID {
            return
        }
        self.promotionalEntitlementExpirationScheduler.track(customerInfo, appUserID: appUserID)
        #endif
    }

    /// Re-checks the last tracked `CustomerInfo` against the wall clock. Call on foreground: the
    /// sleeping task does not advance while the process is suspended.
    func checkPromotionalEntitlementExpirations() {
        self.promotionalEntitlementExpirationScheduler.checkExpirations()
    }

    /// Sends observers the cached `CustomerInfo` decoded again now, which is what `customerInfo()`
    /// would return: its promotional entitlements are evaluated against the device clock.
    private func handlePromotionalEntitlementsExpired(appUserID: String) {
        // Read outside of the lock: `DeviceCache` must not be accessed while holding `data`.
        guard let customerInfo = try? self.cachedCustomerInfo(appUserID: appUserID) else { return }

        self.sendUpdateIfChanged(appUserID: appUserID) { lastSentCustomerInfo in
            // A different `lastSentCustomerInfo` means a newer one landed in between and already superseded this.
            return lastSentCustomerInfo == customerInfo ? customerInfo : nil
        }
    }

}

// MARK: - async extensions

extension CustomerInfoManager {

    func fetchAndCacheCustomerInfo(appUserID: String, isAppBackgrounded: Bool) async throws -> CustomerInfo {
        return try await Async.call { completion in
            return self.fetchAndCacheCustomerInfo(appUserID: appUserID,
                                                  isAppBackgrounded: isAppBackgrounded,
                                                  completion: completion)
        }
    }

    func customerInfo(
        appUserID: String,
        trackDiagnostics: Bool = false,
        fetchPolicy: CacheFetchPolicy
    ) async throws -> CustomerInfo {
        return try await Async.call { completion in
            return self.customerInfo(appUserID: appUserID,
                                     fetchPolicy: fetchPolicy,
                                     trackDiagnostics: trackDiagnostics,
                                     completion: completion)
        }
    }

}

// MARK: -

private extension CustomerInfoManager {

    private typealias CustomerInfoDataCompletion = @MainActor @Sendable (CustomerInfoDataResult) -> Void

    /// Wrapper around `Result<CustomerInfo, BackendError>` to hold some additional information
    /// useful for diagnostics.
    private struct CustomerInfoDataResult {
        let result: Result<CustomerInfo, BackendError>
        let hadUnsyncedPurchasesBefore: Bool
        let usedOfflineEntitlements: Bool

        init(result: Result<CustomerInfo, BackendError>,
             hadUnsyncedPurchasesBefore: Bool = false,
             usedOfflineEntitlements: Bool = false) {
            self.result = result
            self.hadUnsyncedPurchasesBefore = hadUnsyncedPurchasesBefore
            self.usedOfflineEntitlements = usedOfflineEntitlements
        }

    }

    // swiftlint:disable:next function_body_length
    private func getCustomerInfoData(appUserID: String,
                                     isAppBackgrounded: Bool,
                                     completion: @escaping @Sendable (CustomerInfoDataResult) -> Void) {
        guard !self.systemInfo.dangerousSettings.uiPreviewMode else {
            let previewCustomerInfo = Self.createPreviewCustomerInfo()
            completion(CustomerInfoDataResult(result: .success(previewCustomerInfo)))
            return
        }

        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            _ = Task<Void, Never> {
                let transactions = await self.transactionFetcher.unfinishedVerifiedTransactions

                if let transactionToPost = transactions.first {
                    Logger.debug(
                        Strings.customerInfo.posting_transactions_in_lieu_of_fetching_customerinfo(transactions)
                    )

                    let transactionData = PurchasedTransactionData(
                        presentedOfferingContext: nil,
                        unsyncedAttributes: [:],
                        storeCountry: await Storefront.currentStorefront?.countryCode
                    )

                    // Post everything but the first transaction in the background
                    // in parallel so they can be de-duped
                    let otherTransactionsToPostInParalel = Array(transactions.dropFirst())
                    Task.detached(priority: Task.currentPriority) {
                        await self.postTransactions(
                            otherTransactionsToPostInParalel,
                            transactionData,
                            postReceiptSource: Self.sourceForUnfinishedTransaction,
                            appUserID: appUserID
                        )
                    }

                    // Return the result of posting the first transaction.
                    // The posted receipt will include the content of every other transaction
                    // so we don't need to wait for those.
                    let result = await self.transactionPoster.handlePurchasedTransaction(
                        transactionToPost,
                        data: transactionData,
                        postReceiptSource: Self.sourceForUnfinishedTransaction,
                        currentUserID: appUserID
                    )
                    switch result {
                    case .success:
                        completion(CustomerInfoDataResult(result: result, hadUnsyncedPurchasesBefore: true))
                    case .failure(let error):
                        // If posting the unfinished transaction fails, fall back to fetching
                        // CustomerInfo directly so observers are still notified instead of
                        // being silently skipped.
                        Logger.warn(
                            // swiftlint:disable:next line_length
                            Strings.customerInfo.posting_receipt_for_unfinished_transaction_failed_falling_back_to_get_customerinfo(error)
                        )
                        self.requestCustomerInfo(appUserID: appUserID,
                                                 isAppBackgrounded: isAppBackgrounded) { fallbackResult in
                            completion(CustomerInfoDataResult(result: fallbackResult,
                                                              hadUnsyncedPurchasesBefore: true))
                        }
                    }
                } else {
                    self.requestCustomerInfo(appUserID: appUserID,
                                             isAppBackgrounded: isAppBackgrounded) { result in
                        completion(CustomerInfoDataResult(result: result, hadUnsyncedPurchasesBefore: false))
                    }
                }
            }
        } else {
            return self.requestCustomerInfo(appUserID: appUserID,
                                            isAppBackgrounded: isAppBackgrounded) { result in
                completion(CustomerInfoDataResult(result: result))
            }
        }
    }

    private func requestCustomerInfo(appUserID: String,
                                     isAppBackgrounded: Bool,
                                     completion: @escaping CustomerAPI.CustomerInfoResponseHandler) {
        let allowComputingOffline = self.offlineEntitlementsManager.shouldComputeOfflineCustomerInfo(
            appUserID: appUserID
        )

        self.backend.getCustomerInfo(appUserID: appUserID,
                                     isAppBackgrounded: isAppBackgrounded,
                                     allowComputingOffline: allowComputingOffline,
                                     completion: completion)
    }

    private func fetchAndCacheCustomerInfoData(appUserID: String,
                                               isAppBackgrounded: Bool,
                                               completion: CustomerInfoDataCompletion?) {
        self.getCustomerInfoData(appUserID: appUserID,
                                 isAppBackgrounded: isAppBackgrounded) { customerInfoDataResult in
            switch customerInfoDataResult.result {
            case let .failure(error):
                self.deviceCache.clearCustomerInfoCacheTimestamp(appUserID: appUserID)
                Logger.warn(Strings.customerInfo.customerinfo_updated_from_network_error(error))

            case let .success(info):
                self.cache(customerInfo: info, appUserID: appUserID)
                Logger.rcSuccess(
                    info.isComputedOffline
                    ? Strings.customerInfo.customerinfo_updated_offline
                    : Strings.customerInfo.customerinfo_updated_from_network
                )
            }

            if let completion = completion {
                self.operationDispatcher.dispatchOnMainActor {
                    completion(customerInfoDataResult)
                }
            }
        }
    }

    private func fetchAndCacheCustomerInfoDataIfStale(appUserID: String,
                                                      isAppBackgrounded: Bool,
                                                      completion: CustomerInfoDataCompletion?) {
        let isCacheStale = self.deviceCache.isCustomerInfoCacheStale(
            appUserID: appUserID,
            isAppBackgrounded: isAppBackgrounded
        )

        guard !isCacheStale, let customerInfo = try? self.cachedCustomerInfo(appUserID: appUserID) else {
            Logger.debug(isAppBackgrounded
                         ? Strings.customerInfo.customerinfo_stale_updating_in_background
                         : Strings.customerInfo.customerinfo_stale_updating_in_foreground)
            self.fetchAndCacheCustomerInfoData(appUserID: appUserID,
                                               isAppBackgrounded: isAppBackgrounded,
                                               completion: completion)
            return
        }

        if let completion = completion {
            self.operationDispatcher.dispatchOnMainActor {
                completion(CustomerInfoDataResult(result: .success(customerInfo)))
            }
        }
    }

    /// Posts all `transactions` in parallel.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private func postTransactions(
        _ transactions: [StoreTransaction],
        _ data: PurchasedTransactionData,
        postReceiptSource: PostReceiptSource,
        appUserID: String
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for transaction in transactions {
                group.addTask {
                    _ = await self.transactionPoster.handlePurchasedTransaction(
                        transaction,
                        data: data,
                        postReceiptSource: postReceiptSource,
                        currentUserID: appUserID
                    )
                }
            }
        }
    }

    // Note: this is just a best guess.
    private static let sourceForUnfinishedTransaction: PostReceiptSource = .init(
        isRestore: false,
        // This might have been in theory a `.purchase`. The only downside of this is that the server
        // won't validate that the product is present in the receipt.
        initiationSource: .queue
    )
}

// MARK: - For UI Preview mode

extension CustomerInfoManager {

    /// Generates a dummy `CustomerInfo` with hardcoded information exclusively for UI Preview mode.
    static func createPreviewCustomerInfo() -> CustomerInfo {
        let previewSubscriber = CustomerInfoResponse.Subscriber(
            originalAppUserId: IdentityManager.uiPreviewModeAppUserID,
            firstSeen: Date(),
            subscriptions: [:],
            nonSubscriptions: [:],
            entitlements: [:]
        )
        let previewCustomerInfoResponse = CustomerInfoResponse(subscriber: previewSubscriber,
                                                               requestDate: Date(),
                                                               rawData: [:])
        let previewCustomerInfo = CustomerInfo(response: previewCustomerInfoResponse,
                                               entitlementVerification: .verified,
                                               sandboxEnvironmentDetector: BundleSandboxEnvironmentDetector.default,
                                               httpResponseOriginalSource: .mainServer,
                                               unsyncedProductIdentifiers: [])
        return previewCustomerInfo
    }

}

// MARK: - Diagnostics

private extension CustomerInfoManager {

    private func trackGetCustomerInfoStartedIfNeeded(trackDiagnostics: Bool) {
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *), trackDiagnostics {
            self.diagnosticsTracker?.trackGetCustomerInfoStarted()
        }
    }

    private func trackGetCustomerInfoResultIfNeeded(trackDiagnostics: Bool,
                                                    startTime: Date,
                                                    cacheFetchPolicy: CacheFetchPolicy,
                                                    customerInfoDataResult: CustomerInfoDataResult) {
        self.trackGetCustomerInfoResultIfNeeded(
            trackDiagnostics: trackDiagnostics,
            startTime: startTime,
            cacheFetchPolicy: cacheFetchPolicy,
            hadUnsyncedPurchasesBefore: customerInfoDataResult.hadUnsyncedPurchasesBefore,
            usedOfflineEntitlements: customerInfoDataResult.usedOfflineEntitlements,
            result: customerInfoDataResult.result.mapError({ $0 as Error })
        )
    }

    // swiftlint:disable:next function_parameter_count
    private func trackGetCustomerInfoResultIfNeeded(trackDiagnostics: Bool,
                                                    startTime: Date,
                                                    cacheFetchPolicy: CacheFetchPolicy,
                                                    hadUnsyncedPurchasesBefore: Bool?,
                                                    usedOfflineEntitlements: Bool,
                                                    result: Swift.Result<CustomerInfo, Error>) {
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *), trackDiagnostics {

            let error: PurchasesError?
            switch result.error {
            case let purchasesError as PurchasesError:
                error = purchasesError
            case let purchasesErrorConvertible as PurchasesErrorConvertible:
                error = purchasesErrorConvertible.asPurchasesError
            case let otherError:
                error = otherError.map { PurchasesError(error: .unknownError, userInfo: ($0 as NSError).userInfo) }
            }
            let customerInfo = result.value
            let responseTime = self.dateProvider.now().timeIntervalSince(startTime)

            self.diagnosticsTracker?.trackGetCustomerInfoResult(
                cacheFetchPolicy: cacheFetchPolicy,
                verificationResult: customerInfo?.entitlements.verification,
                hadUnsyncedPurchasesBefore: hadUnsyncedPurchasesBefore,
                errorMessage: error?.localizedDescription,
                errorCode: error?.errorCode,
                responseTime: responseTime
            )
        }
    }
}

// @unchecked because:
// - Class is not `final` (it's mocked). This implicitly makes subclasses `Sendable` even if they're not thread-safe.
extension CustomerInfoManager: @unchecked Sendable {}

// MARK: -

private extension CustomerInfoManager {

    /// Underlying in-memory mutable data for `CustomerInfoManager`.
    /// `DeviceCache` is intentionally **not** stored here to avoid holding this lock
    /// during `UserDefaults` I/O, which can deadlock with the main thread.
    struct Data {

        var lastSentCustomerInfo: CustomerInfo?
        /// Observers keyed by a monotonically increasing identifier.
        /// This allows cancelling observations by deleting them from this dictionary.
        /// These observers are used both for ``Purchases/customerInfoStream`` and
        /// `PurchasesDelegate/purchases(_:receivedUpdated:)``.
        var customerInfoObserversByIdentifier: [Int: CustomerInfoManager.CustomerInfoChangeClosure]

        init() {
            self.lastSentCustomerInfo = nil
            self.customerInfoObserversByIdentifier = [:]
        }

    }

    func withData<Result>(_ action: (Data) -> Result) -> Result {
        return self.data.withValue(action)
    }

    @discardableResult
    func modifyData<Result>(_ action: (inout Data) -> Result) -> Result {
        return self.data.modify(action)
    }

}

private extension CustomerInfo {

    var shouldCache: Bool {
        return self.entitlements.verification.shouldCache
    }

}

private extension VerificationResult {

    var shouldCache: Bool {
        switch self {
        case .failed, .verified, .notRequested: return true
        case .verifiedOnDevice: return false
        }
    }

}
