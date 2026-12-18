//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  OfflineEntitlementsManagerTests.swift
//
//  Created by Nacho Soto on 3/22/23.

import Nimble
@testable import RevenueCat
import StoreKit
import XCTest

class BaseOfflineEntitlementsManagerTests: TestCase {

    let mockBackend = MockBackend()
    var mockSystemInfo: MockSystemInfo!

    var mockDeviceCache: MockDeviceCache!
    var mockOfflineEntitlements: MockOfflineEntitlementsAPI!
    var mockProductEntitlementMappingTopicProvider: MockEntitlementMappingTopicProvider!

    var manager: OfflineEntitlementsManager!

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.mockSystemInfo = MockSystemInfo(finishTransactions: true)
        self.mockOfflineEntitlements = try XCTUnwrap(
            self.mockBackend.offlineEntitlements as? MockOfflineEntitlementsAPI
        )
        self.mockDeviceCache = MockDeviceCache(systemInfo: self.mockSystemInfo)
        self.mockProductEntitlementMappingTopicProvider = MockEntitlementMappingTopicProvider()
        self.manager = self.createManager()
    }

    fileprivate func createManager(
        setProductEntitlementMappingTopicProvider: Bool = true
    ) -> OfflineEntitlementsManager {
        let manager = OfflineEntitlementsManager(deviceCache: self.mockDeviceCache,
                                                 systemInfo: self.mockSystemInfo)
        if setProductEntitlementMappingTopicProvider {
            manager.setProductEntitlementMappingTopicProvider(self.mockProductEntitlementMappingTopicProvider)
        }
        return manager
    }

}

class OfflineEntitlementsManagerAvailableTests: BaseOfflineEntitlementsManagerTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        // These tests only run on iOS 15+
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
    }

    func testUpdateEntitlementsCacheForCustomEntitlementComputation() {
        self.mockSystemInfo = MockSystemInfo(finishTransactions: true, customEntitlementsComputation: true)
        self.manager = self.createManager()

        self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)

        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
        expect(self.mockProductEntitlementMappingTopicProvider.invokedGetProductEntitlementMappingCount) == 0
    }

    func testUpdateEntitlementsCacheForObserverMode() {
        self.mockSystemInfo = MockSystemInfo(finishTransactions: false)
        self.manager = self.createManager()

        self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)

        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
        expect(self.mockProductEntitlementMappingTopicProvider.invokedGetProductEntitlementMappingCount) == 0
    }

    func testRemoteConfigReplacesRecentlyCachedMapping() async {
        _ = self.cacheExistingProductEntitlementMapping()
        let mapping = ProductEntitlementMappingResponse(products: [
            "cached": .init(identifier: "cached", entitlements: ["plus"])
        ])
        self.mockProductEntitlementMappingTopicProvider.stubbedProductEntitlementMapping = mapping

        await self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)?.value

        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == mapping.toMapping()
    }

    func testUpdateProductEntitlementMappingCacheUsesRemoteConfig() async throws {
        let mapping: ProductEntitlementMappingResponse = .init(products: [
            "a": .init(identifier: "a", entitlements: ["pro_1", "pro_2"])
        ])
        self.mockProductEntitlementMappingTopicProvider.stubbedProductEntitlementMapping = mapping

        let task = try XCTUnwrap(self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false))
        await task.value

        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == mapping.toMapping()
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testJoinedUpdateRetriesMappingInvalidatedBeforeCacheWrite() async throws {
        let started = MockAsyncGate()
        let release = MockAsyncGate()
        let updated = ProductEntitlementMappingResponse(products: [
            "monthly": .init(identifier: "monthly", entitlements: ["pro"])
        ])
        let provider = try XCTUnwrap(self.mockProductEntitlementMappingTopicProvider)
        provider.getProductEntitlementMappingHandler = { [weak provider] in
            guard let generation = provider?.configGeneration else { return nil }
            started.open()
            await release.wait()
            return ProductEntitlementMappingSnapshot(
                response: generation == 0 ? .init(products: [:]) : updated,
                configGeneration: generation
            )
        }

        let first = try XCTUnwrap(self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false))
        await started.wait()
        provider.configGeneration += 1
        let joined = try XCTUnwrap(self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false))
        release.open()
        await joined.value

        expect(joined) == first
        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == updated.toMapping()
    }

    func testRepeatedInvalidationStopsAfterOneRetryAndPreservesCachedMapping() async throws {
        let remoteMapping: ProductEntitlementMappingResponse = .init(products: [
            "remote": .init(identifier: "remote", entitlements: ["pro"])
        ])
        let cachedMapping = self.cacheExistingProductEntitlementMapping()
        self.mockProductEntitlementMappingTopicProvider.configGeneration = 1
        self.mockProductEntitlementMappingTopicProvider.getProductEntitlementMappingHandler = {
            return ProductEntitlementMappingSnapshot(response: remoteMapping, configGeneration: 0)
        }

        let task = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        await task.value

        expect(self.mockProductEntitlementMappingTopicProvider.invokedGetProductEntitlementMappingCount) == 2
        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == cachedMapping
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testValidEmptyRemoteConfigMappingCachesAndSkipsLegacyEndpoint() async throws {
        let remoteConfigManager = MockRemoteConfigManager()
        remoteConfigManager.stubbedTopics[.productEntitlementMapping] = [:]
        let mapping = ProductEntitlementMappingResponse(products: [:])
        remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]
        self.manager.setProductEntitlementMappingTopicProvider(
            ProductEntitlementMappingTopicProvider(manager: remoteConfigManager)
        )

        let task = try XCTUnwrap(self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false))
        await task.value

        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == .empty
        expect(remoteConfigManager.invokedBlobDataParameters.first?.itemKey) == "default"
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testEmptyRemoteConfigBlobDoesNotCallLegacyEndpoint() async throws {
        let remoteConfigManager = MockRemoteConfigManager()
        remoteConfigManager.stubbedTopics[.productEntitlementMapping] = [:]
        remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = ["default": Data()]
        self.manager.setProductEntitlementMappingTopicProvider(
            ProductEntitlementMappingTopicProvider(manager: remoteConfigManager)
        )
        let cachedMapping = self.cacheExistingProductEntitlementMapping()

        let task = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        await task.value

        expect(remoteConfigManager.invokedBlobDataParameters.first?.itemKey) == "default"
        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == cachedMapping
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testConcurrentUpdatesShareOneRemoteConfigTask() async throws {
        let mapping: ProductEntitlementMappingResponse = .init(products: [
            "a": .init(identifier: "a", entitlements: ["pro"])
        ])
        let started = MockAsyncGate()
        let release = MockAsyncGate()
        self.mockProductEntitlementMappingTopicProvider.getProductEntitlementMappingHandler = {
            started.open()
            await release.wait()
            return ProductEntitlementMappingSnapshot(response: mapping, configGeneration: 0)
        }

        let firstTask = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        await started.wait()
        let secondTask = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        release.open()
        await secondTask.value

        expect(secondTask) == firstTask
        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == mapping.toMapping()
    }

    func testUnavailableRemoteConfigMappingDoesNotCallLegacyEndpoint() async throws {
        let cachedMapping = self.cacheExistingProductEntitlementMapping()

        let task = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        await task.value

        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == cachedMapping
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testDisabledRemoteConfigDoesNotCallLegacyEndpoint() {
        self.manager = self.createManager(setProductEntitlementMappingTopicProvider: false)

        self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)

        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testCloseCancelsRemoteConfigReadAndDiscardsLateMapping() async throws {
        let started = MockAsyncGate()
        let release = MockAsyncGate()
        let cachedMapping = self.cacheExistingProductEntitlementMapping()
        self.mockProductEntitlementMappingTopicProvider.getProductEntitlementMappingHandler = {
            started.open()
            await release.wait()
            return ProductEntitlementMappingSnapshot(response: .init(products: [:]), configGeneration: 0)
        }

        let task = try XCTUnwrap(
            self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)
        )
        await started.wait()
        self.manager.close()
        release.open()
        await task.value

        expect(task.isCancelled) == true
        expect(self.mockDeviceCache.cachedProductEntitlementMapping) == cachedMapping
        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
    }

    func testShouldComputeOfflineCustomerInfo() {
        expect(self.manager.shouldComputeOfflineCustomerInfo(appUserID: "test")) == true
    }

    func testShouldNotComputeOfflineCustomerInfoIfThereIsACachedCustomerInfo() {
        self.mockDeviceCache.cachedCustomerInfo["test"] = Data()

        expect(self.manager.shouldComputeOfflineCustomerInfo(appUserID: "test")) == false
    }

    // MARK: - Test Store

    func testShouldComputeOfflineCustomerInfoReturnsFalseForTestStore() {
        self.mockSystemInfo = MockSystemInfo(finishTransactions: true, apiKeyValidationResult: .simulatedStore)
        let testStoreManager = createManager()

        expect(testStoreManager.shouldComputeOfflineCustomerInfo(appUserID: "test")) == false
    }

    private func cacheExistingProductEntitlementMapping() -> ProductEntitlementMapping {
        let mapping = ProductEntitlementMappingResponse(products: [
            "cached": .init(identifier: "cached", entitlements: ["pro"])
        ]).toMapping()
        self.mockDeviceCache.store(productEntitlementMapping: mapping)
        return mapping
    }

}

final class EntitlementMappingTopicProviderTests: TestCase {

    private var remoteConfigManager: MockRemoteConfigManager!
    private var provider: ProductEntitlementMappingTopicProvider!

    override func setUp() {
        super.setUp()

        self.remoteConfigManager = MockRemoteConfigManager()
        self.remoteConfigManager.stubbedTopics[.productEntitlementMapping] = [:]
        self.provider = ProductEntitlementMappingTopicProvider(manager: self.remoteConfigManager)
    }

    func testReturnsDecodedDefaultBlob() async throws {
        let mapping: ProductEntitlementMappingResponse = .init(products: [
            "monthly": .init(identifier: "monthly", entitlements: ["pro"])
        ])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]

        let result = await self.provider.getProductEntitlementMapping()

        expect(result?.response) == mapping
        expect(result?.configGeneration) == self.remoteConfigManager.configGeneration
        expect(self.remoteConfigManager.invokedBlobDataParameters.first?.topic)
            == .productEntitlementMapping
        expect(self.remoteConfigManager.invokedBlobDataParameters.first?.itemKey) == "default"
    }

    func testWaitsForInFlightRefreshBeforeReadingWarmBlob() async throws {
        let oldMapping = ProductEntitlementMappingResponse(products: [
            "old": .init(identifier: "old", entitlements: ["pro"])
        ])
        let refreshedMapping = ProductEntitlementMappingResponse(products: [
            "new": .init(identifier: "new", entitlements: ["pro"])
        ])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(oldMapping)
        ]
        let refreshedMappingData = try JSONEncoder.default.encode(refreshedMapping)
        self.remoteConfigManager.committedTopicAfterInFlightRefreshHandler = { [remoteConfigManager] topic in
            remoteConfigManager?.stubbedBlobData[topic] = [
                "default": refreshedMappingData
            ]
            remoteConfigManager?.configGeneration += 1
            return [:]
        }

        let result = await self.provider.getProductEntitlementMapping()

        expect(result?.response) == refreshedMapping
    }

    func testFallsBackToFetchCapableTopicReadWhenNoCommittedTopicIsAvailable() async throws {
        let oldMapping = ProductEntitlementMappingResponse(products: [
            "old": .init(identifier: "old", entitlements: ["pro"])
        ])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(oldMapping)
        ]
        self.remoteConfigManager.committedTopicAfterInFlightRefreshHandler = { _ in nil }

        let result = await self.provider.getProductEntitlementMapping()

        expect(result?.response) == oldMapping
        expect(self.remoteConfigManager.invokedTopicCount) == 1
    }

    func testReturnsNilWhenBlobIsUnavailable() async {
        self.logger.clearMessages()

        let result = await self.provider.getProductEntitlementMapping()

        expect(result).to(beNil())
        self.logger.verifyMessageWasLogged(
            regexPattern: "Product entitlement mapping not found in Remote Config\\.",
            level: .debug
        )
    }

    func testReturnsNilWhenBlobCannotBeDecoded() async {
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": "{ invalid json".asData
        ]
        self.logger.clearMessages()

        let result = await self.provider.getProductEntitlementMapping()

        expect(result).to(beNil())
        self.logger.verifyMessageWasLogged(
            regexPattern: "Failed decoding product entitlement mapping from Remote Config:",
            level: .warn
        )
    }

    func testCancellationDoesNotLogDecodingError() async throws {
        let mapping = ProductEntitlementMappingResponse(products: [:])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]
        self.remoteConfigManager.shouldStoreBlobDataCompletion = true
        self.logger.clearMessages()
        let task = Task { await self.provider.getProductEntitlementMapping() }
        await self.remoteConfigManager.firstBlobReadHeld.wait()

        task.cancel()
        self.remoteConfigManager.completeStoredBlobReads()

        let result = await task.value
        expect(result).to(beNil())
        self.logger.verifyMessageWasNotLogged(
            regexPattern: "Failed decoding product entitlement mapping from Remote Config:",
            allowNoMessages: true
        )
    }

    func testStaleReadDoesNotLogDecodingError() async throws {
        let mapping = ProductEntitlementMappingResponse(products: [:])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]
        var generationReadCount = 0
        self.remoteConfigManager.onConfigGenerationRead = {
            generationReadCount += 1
            if generationReadCount == 2 || generationReadCount == 5 {
                self.remoteConfigManager.configGeneration += 1
            }
        }
        self.logger.clearMessages()

        let result = await self.provider.getProductEntitlementMapping()

        expect(result).to(beNil())
        self.logger.verifyMessageWasNotLogged(
            regexPattern: "Failed decoding product entitlement mapping from Remote Config:",
            allowNoMessages: true
        )
    }

    func testReturnsEmptyMappingWhenBlobContainsValidEmptyMapping() async throws {
        let mapping = ProductEntitlementMappingResponse(products: [:])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]

        let result = await self.provider.getProductEntitlementMapping()

        expect(result?.response) == mapping
    }

    func testReturnsNilWhenBlobIsMissingMappingEnvelope() async {
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": "{}".asData
        ]

        let result = await self.provider.getProductEntitlementMapping()

        expect(result).to(beNil())
    }

    func testReturnsNilWhenRemoteConfigManagerIsReleased() async {
        self.remoteConfigManager = nil

        let result = await self.provider.getProductEntitlementMapping()

        expect(result).to(beNil())
    }

    func testSnapshotIsCurrentOnlyForItsConfigGeneration() async throws {
        let mapping = ProductEntitlementMappingResponse(products: [:])
        self.remoteConfigManager.stubbedBlobData[.productEntitlementMapping] = [
            "default": try JSONEncoder.default.encode(mapping)
        ]
        let result = await self.provider.getProductEntitlementMapping()
        let snapshot = try XCTUnwrap(result)

        expect(self.provider.isCurrent(snapshot)) == true

        self.remoteConfigManager.configGeneration += 1

        expect(self.provider.isCurrent(snapshot)) == false
    }

}

final class MockEntitlementMappingTopicProvider: EntitlementMappingTopicProviderType {

    var isAvailable = true
    var configGeneration = 0
    var stubbedProductEntitlementMapping: ProductEntitlementMappingResponse?
    var getProductEntitlementMappingHandler: (() async -> ProductEntitlementMappingSnapshot?)?
    private(set) var invokedGetProductEntitlementMappingCount = 0

    func getProductEntitlementMapping() async -> ProductEntitlementMappingSnapshot? {
        self.invokedGetProductEntitlementMappingCount += 1
        if let handler = self.getProductEntitlementMappingHandler {
            return await handler()
        }
        return self.stubbedProductEntitlementMapping.map { mapping in
            ProductEntitlementMappingSnapshot(response: mapping, configGeneration: 0)
        }
    }

    func isCurrent(_ snapshot: ProductEntitlementMappingSnapshot) -> Bool {
        return snapshot.configGeneration == self.configGeneration
    }

}

// swiftlint:disable:next type_name
class OfflineEntitlementsManagerUnavailableTests: BaseOfflineEntitlementsManagerTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            throw XCTSkip("This test is for older devices.")
        }
    }

    func testUpdateEntitlementsCacheDoesNothingWhenUnavailable() {
        self.manager.updateProductsEntitlementsCache(isAppBackgrounded: false)

        expect(self.mockOfflineEntitlements.invokedGetProductEntitlementMapping) == false
        expect(self.mockProductEntitlementMappingTopicProvider.invokedGetProductEntitlementMappingCount) == 0
    }

}
