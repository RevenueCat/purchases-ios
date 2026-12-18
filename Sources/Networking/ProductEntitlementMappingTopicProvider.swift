//
//  ProductEntitlementMappingTopicProvider.swift
//  RevenueCat
//
//  Created by Rick van der Linden.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.

import Foundation

protocol EntitlementMappingTopicProviderType: AnyObject {

    var isAvailable: Bool { get }

    /// Returns the mapping when its remote-config blob is available and decodes successfully.
    func getProductEntitlementMapping() async -> ProductEntitlementMappingSnapshot?
    func isCurrent(_ snapshot: ProductEntitlementMappingSnapshot) -> Bool

}

struct ProductEntitlementMappingSnapshot: @unchecked Sendable {

    let response: ProductEntitlementMappingResponse
    let configGeneration: Int

}

/// Decodes the `product_entitlement_mapping.default` remote-config blob.
final class ProductEntitlementMappingTopicProvider: EntitlementMappingTopicProviderType {

    private static let itemKey = "default"

    private weak var manager: RemoteConfigManagerType?

    init(manager: RemoteConfigManagerType) {
        self.manager = manager
    }

    var isAvailable: Bool {
        return self.manager != nil
    }

    func getProductEntitlementMapping() async -> ProductEntitlementMappingSnapshot? {
        guard let manager = self.manager else { return nil }

        do {
            // Avoid reading a stale committed mapping while a newer Remote Config refresh is in flight.
            if await manager.committedTopicAfterInFlightRefresh(.productEntitlementMapping) == nil {
                guard await manager.topic(.productEntitlementMapping) != nil else { return nil }
            }
            return try await manager.readConsistent {
                let generation = manager.configGeneration
                guard let blobData = await manager.blobData(
                    for: .productEntitlementMapping,
                    itemKey: Self.itemKey
                ) else {
                    Logger.debug(Strings.offlineEntitlements.product_entitlement_mapping_remote_config_not_found)
                    return nil
                }
                let response = try JSONDecoder.default.decode(
                    ProductEntitlementMappingResponse.self,
                    from: blobData
                )
                return ProductEntitlementMappingSnapshot(
                    response: response,
                    configGeneration: generation
                )
            }
        } catch is CancellationError {
            return nil
        } catch RemoteConfigConsistencyError.stale {
            return nil
        } catch {
            Logger.warn(Strings.offlineEntitlements.product_entitlement_mapping_remote_config_decoding_error(error))
            return nil
        }
    }

    func isCurrent(_ snapshot: ProductEntitlementMappingSnapshot) -> Bool {
        return self.manager?.configGeneration == snapshot.configGeneration
    }

}

extension ProductEntitlementMappingTopicProvider: @unchecked Sendable {}
