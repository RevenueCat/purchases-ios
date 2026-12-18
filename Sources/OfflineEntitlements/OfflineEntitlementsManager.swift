//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  OfflineEntitlementsManager.swift
//
//  Created by Nacho Soto on 3/22/23.

import Foundation

class OfflineEntitlementsManager: ProductEntitlementMappingFetcher {

    private let deviceCache: DeviceCache
    private let systemInfo: SystemInfo

    private var productEntitlementMappingTopicProvider: EntitlementMappingTopicProviderType?
    private let productEntitlementMappingLock = Lock()
    private var productEntitlementMappingTask: Task<Void, Never>?
    private var isClosed = false

    init(deviceCache: DeviceCache, systemInfo: SystemInfo) {
        self.deviceCache = deviceCache
        self.systemInfo = systemInfo
    }

    // Late-bound to break the OfflineEntitlementsManager → IdentityManager → RemoteConfigManager dependency cycle.
    func setProductEntitlementMappingTopicProvider(_ provider: EntitlementMappingTopicProviderType) {
        self.productEntitlementMappingTopicProvider = provider
    }

    @discardableResult
    func updateProductsEntitlementsCache(isAppBackgrounded: Bool) -> Task<Void, Never>? {
        guard #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *),
              self.systemInfo.supportsOfflineEntitlements else {
            Logger.debug(Strings.offlineEntitlements.product_entitlement_mapping_unavailable)
            return nil
        }

        guard let provider = self.productEntitlementMappingTopicProvider,
              provider.isAvailable else { return nil }

        return self.productEntitlementMappingLock.perform {
            guard !self.isClosed else { return nil }
            if let task = self.productEntitlementMappingTask { return task }

            let task = Task { [weak self, provider] in
                // A generation change after the provider's read can invalidate the snapshot for all joined callers.
                for attempt in 0...1 {
                    let snapshot = await provider.getProductEntitlementMapping()
                    guard let self else { return }

                    if self.completeProductEntitlementMappingUpdate(
                        snapshot: snapshot,
                        provider: provider,
                        canRetry: attempt == 0
                    ) {
                        return
                    }
                }
            }
            self.productEntitlementMappingTask = task
            return task
        }
    }

    func close() {
        let task = self.productEntitlementMappingLock.perform {
            self.isClosed = true
            let task = self.productEntitlementMappingTask
            self.productEntitlementMappingTask = nil
            return task
        }
        task?.cancel()
    }

    var productEntitlementMapping: ProductEntitlementMapping? {
        get async {
            if let cachedMapping = self.deviceCache.cachedProductEntitlementMapping {
                return cachedMapping
            }
            let task = self.productEntitlementMappingLock.perform {
                self.productEntitlementMappingTask
            }
            await task?.value
            return self.deviceCache.cachedProductEntitlementMapping
        }
    }

    /// Returns false only when the shared task should retry an invalidated snapshot.
    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    private func completeProductEntitlementMappingUpdate(
        snapshot: ProductEntitlementMappingSnapshot?,
        provider: EntitlementMappingTopicProviderType,
        canRetry: Bool
    ) -> Bool {
        self.productEntitlementMappingLock.perform {
            if !self.isClosed, !Task.isCancelled, let snapshot {
                if provider.isCurrent(snapshot) {
                    self.handleProductEntitlementMappingBackendResult(with: snapshot.response)
                } else if canRetry {
                    return false
                }
            }
            self.productEntitlementMappingTask = nil
            return true
        }
    }

    func shouldComputeOfflineCustomerInfo(appUserID: String) -> Bool {
        return self.isOfflineEntitlementsEnabled() &&
        self.deviceCache.cachedCustomerInfoData(appUserID: appUserID) == nil
    }

    // We diable offline entitlements for the Test Store since there's no store where to store the client's purchases
    private func isOfflineEntitlementsEnabled() -> Bool {
        return !self.systemInfo.isSimulatedStoreAPIKey
    }

}

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
private extension OfflineEntitlementsManager {

    func handleProductEntitlementMappingBackendResult(with response: ProductEntitlementMappingResponse) {
        Logger.debug(Strings.offlineEntitlements.product_entitlement_mapping_updated_from_remote_config)

        self.deviceCache.store(productEntitlementMapping: response.toMapping())
    }

    func handleProductsEntitlementsUpdateError(_ error: BackendError) {
        Logger.error(Strings.offlineEntitlements.product_entitlement_mapping_fetching_error(error))
    }

}
