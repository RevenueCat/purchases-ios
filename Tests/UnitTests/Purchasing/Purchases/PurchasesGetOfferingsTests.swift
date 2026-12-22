//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesGetOfferingsTests.swift
//
//  Created by Nacho Soto on 5/25/22.

import Nimble
import StoreKit
import XCTest

@testable @_spi(Experimental) import RevenueCat

private final class HeldEligibilityChecker: TrialOrIntroPriceEligibilityCheckerType {

    let requests: Atomic<[Set<String>]> = .init([])
    private let completions: Atomic<[ReceiveIntroEligibilityBlock]> = .init([])

    func checkEligibility(productIdentifiers: Set<String>) async -> [String: IntroEligibility] {
        return await Async.call { completion in
            self.completions.modify { $0.append(completion) }
            self.requests.modify { $0.append(productIdentifiers) }
        }
    }

    func completeNext() {
        let completion = self.completions.modify { $0.isEmpty ? nil : $0.removeFirst() }
        completion?([:])
    }

}

class PurchasesGetOfferingsTests: BasePurchasesTests {

    func testFirstInitializationGetsOfferingsIfAppActive() {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).toEventually(equal(1))
    }

    func testFirstInitializationGetsOfferingsIfAppActiveInCustomEntitlementComputation() {
        self.systemInfo = .init(finishTransactions: true, customEntitlementsComputation: true)
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).toEventually(equal(1))
    }

    func testFirstInitializationGetsOfflineEntitlementsIfAppActive() {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()

        expect(self.mockOfflineEntitlementsManager.invokedUpdateProductsEntitlementsCacheCount)
            .toEventually(equal(1))
    }

    func testFirstInitializationDoesntFetchOfferingsOrOfflineEntitlementsIfAppBackgrounded() {
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCache) == false
        expect(self.mockOfflineEntitlementsManager.invokedUpdateProductsEntitlementsCache) == false
    }

    func testProductDataIsCachedForOfferings() throws {
        self.setupPurchases()

        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(
            try XCTUnwrap(self.offeringsFactory.createOfferings(from: [:],
                                                                contents: .mockContents,
                                                                loadedFromDiskCache: false))
        )

        let result: SK1Product? = waitUntilValue { completed in
            self.purchases.getOfferings { (newOfferings, _) in
                let storeProduct = newOfferings!["base"]!.monthly!.storeProduct

                self.purchases.purchase(product: storeProduct) { (_, _, _, _) in }

                let transaction = MockTransaction()
                transaction.mockPayment = self.storeKit1Wrapper.payment!

                transaction.mockState = SKPaymentTransactionState.purchasing
                self.storeKit1Wrapper.delegate?.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

                self.backend.postReceiptResult = .success(CustomerInfo(testData: Self.emptyCustomerInfoData)!)

                transaction.mockState = SKPaymentTransactionState.purchased
                self.storeKit1Wrapper.delegate?.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

                completed(storeProduct.sk1Product)
            }
        }

        let product = try XCTUnwrap(result)

        expect(self.backend.postReceiptDataCalled).to(beTrue())
        expect(self.backend.postedReceiptData).toNot(beNil())

        expect(self.backend.postedProductID) == product.productIdentifier
        expect(self.backend.postedPrice) == product.price as Decimal
        expect(self.backend.postedCurrencyCode) == product.priceLocale.currencyCode

        expect(self.storeKit1Wrapper.finishCalled).toEventually(beTrue())
    }

    func testCachedOfferingsEmptyByDefault() {
        self.setupPurchases()

        expect(self.purchases.cachedOfferings).to(beNil())
    }

    func testCachedOfferings() throws {
        self.setupPurchases()

        let offerings = try XCTUnwrap(self.offeringsFactory.createOfferings(from: [:],
                                                                            contents: .mockContents,
                                                                            loadedFromDiskCache: false))
        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(offerings)

        expect(self.purchases.cachedOfferings) === offerings
    }

    func testInvalidateCustomerInfoCacheDoesntClearOfferingsCache() {
        self.setupPurchases()

        expect(self.deviceCache.clearOfferingsCacheTimestampCount) == 0

        self.purchases.invalidateCustomerInfoCache()
        expect(self.deviceCache.clearOfferingsCacheTimestampCount) == 0
    }

    func testPaywallAssetLookupDoesNotRetainPurchasesWhileReadingCachedSources() async throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let readingSources = self.expectation(description: "Reading cached asset sources")
        let started = Atomic(false)
        let gate = MockAsyncGate()
        self.mockRemoteConfigManager.onCachedTopicRead = { topic in
            // Closing the manager during deinit can cause the resolver to retry.
            guard topic == .sources, !started.getAndSet(true) else { return }
            readingSources.fulfill()
            await gate.wait()
        }
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases(withDelegate: false)
        weak var purchases = self.purchases

        async let lookup = Purchases.paywallAssetDownloadURLs(url)
        await self.fulfillment(of: [readingSources], timeout: 2)
        self.purchases = nil
        Purchases.clearSingleton()
        let releasedDuringLookup = purchases == nil

        gate.open()
        let urls = await lookup
        XCTAssertTrue(releasedDuringLookup, "The cached asset lookup kept Purchases alive")
        XCTAssertEqual(urls, [url])
    }

    func testWarmsUpPaywallsCache() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let bundle = Bundle(for: Self.self)
        let offeringsURL = try XCTUnwrap(bundle.url(forResource: "Offerings",
                                                    withExtension: "json",
                                                    subdirectory: "Fixtures"))
        let offeringsResponse = try OfferingsResponse.create(with: XCTUnwrap(Data(contentsOf: offeringsURL)))

        let offering = Offering(
            identifier: "offering",
            serverDescription: "",
            paywall: nil,
            availablePackages: [],
            webCheckoutUrl: nil
        )
        let offerings = Offerings(
            offerings: [
                offering.identifier: offering
            ],
            currentOfferingID: offering.identifier,
            placements: nil,
            targeting: nil,
            contents: .init(response: offeringsResponse,
                            httpResponseOriginalSource: .mainServer),
            loadedFromDiskCache: false
        )

        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.mockOfferingsManager.stubbedUpdateOfferingsCompletionResult = .success(
            OfferingsResultData(offerings: offerings,
                                requestedProductIds: [offering.identifier],
                                notFoundProductIds: [])
        )

        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).toEventually(equal(1))

        expect(self.paywallCache.invokedPrewarmEligibilityCache).toEventually(beTrue())
        expect(self.paywallCache.invokedPrewarmEligibilityCacheOfferings) == offerings

        expect(self.paywallCache.invokedPrewarmPaywallAssetsCache).toEventually(beTrue())
        expect(self.paywallCache.invokedPrewarmPaywallAssetsCacheOfferings) == offerings
    }

    func testGetOfferingsWarmsUpEligibilityCache() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.setupPurchases()

        let offerings = try XCTUnwrap(
            self.offeringsFactory.createOfferings(from: [:],
                                                  contents: .mockContents,
                                                  loadedFromDiskCache: false)
        )
        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(offerings)

        // Reset any warm-up that may have been triggered during configure.
        self.paywallCache.invokedPrewarmEligibilityCache = false
        self.paywallCache.invokedPrewarmEligibilityCacheOfferings = nil

        waitUntil { completed in
            self.purchases.getOfferings { _, _ in
                completed()
            }
        }

        expect(self.paywallCache.invokedPrewarmEligibilityCache).toEventually(beTrue())
        expect(self.paywallCache.invokedPrewarmEligibilityCacheOfferings) === offerings
    }

    @MainActor
    func testEligibilityWarmupDefaultsToUserInitiatedPriority() async throws {
        try await self.verifyWarmupPriorities(
            configuration: Configuration.builder(withAPIKey: "test").build(),
            expectedEligibilityPriority: .userInitiated
        )
    }

    @MainActor
    func testEligibilityWarmupSupportsBackgroundPriority() async throws {
        try await self.verifyWarmupPriorities(
            configuration: Configuration.builder(withAPIKey: "test")
                .with(introEligibilityWarmupPriority: .background).build(),
            expectedEligibilityPriority: .background
        )
    }

    @MainActor
    func testEligibilityWarmupSupportsUtilityPriority() async throws {
        try await self.verifyWarmupPriorities(
            configuration: Configuration.builder(withAPIKey: "test")
                .with(introEligibilityWarmupPriority: .utility).build(),
            expectedEligibilityPriority: .utility
        )
    }

    // MARK: - overridePreferredUILocale

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    @MainActor
    func testEligibilityWarmupBarrierWaitsForBothStagesButNotCacheDeallocation() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        let checker = HeldEligibilityChecker()
        let cache = PaywallCacheWarming(introEligibiltyChecker: checker)
        let warmups = EligibilityWarmupTracker()
        warmups.install()
        defer { warmups.uninstall() }
        let offerings = ["current", "remaining"].map { identifier in
            Offering(
                identifier: identifier,
                serverDescription: identifier,
                paywall: nil,
                availablePackages: [.init(
                    identifier: "$rc_monthly",
                    packageType: .monthly,
                    storeProduct: StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: identifier)),
                    offeringIdentifier: identifier,
                    webCheckoutUrl: nil
                )],
                webCheckoutUrl: nil
            )
        }
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.initializePurchasesInstance(appUserId: "test", paywallCache: cache)
        self.mockOperationDispatcher.forwardToOriginalDispatchOnWorkerThread = true
        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(.init(
            offerings: Dictionary(uniqueKeysWithValues: offerings.map { ($0.identifier, $0) }),
            currentOfferingID: "current",
            placements: nil,
            targeting: nil,
            contents: .mockContents,
            loadedFromDiskCache: false
        ))

        _ = try await self.purchases.offerings()
        let barrierStarted: Atomic<Bool> = false
        let barrierFinished: Atomic<Bool> = false
        let barrier = Task { @MainActor in
            barrierStarted.value = true
            try await warmups.waitForCompletion(timeout: .seconds(2))
            barrierFinished.value = true
        }
        await expect { checker.requests.value }.toEventually(equal([["current"]]))
        weak var observedPurchases = self.purchases
        Purchases.clearSingleton()
        self.purchases = nil

        await expect { observedPurchases == nil }.toEventually(beTrue())
        expect(warmups.pendingCount) == 1
        await expect { barrierStarted.value }.toEventually(beTrue())
        expect(barrierFinished.value) == false
        checker.completeNext()

        await expect { checker.requests.value }.toEventually(equal([["current"], ["remaining"]]))
        expect(warmups.pendingCount) == 1
        expect(barrierFinished.value) == false
        checker.completeNext()
        try await barrier.value
        expect(barrierFinished.value) == true
        expect(warmups.pendingCount) == 0
        withExtendedLifetime(cache) {}
    }

    @MainActor
    func testEligibilityWarmupBarrierFailsWhenWorkRemains() async throws {
        let warmups = EligibilityWarmupTracker()
        let finish = warmups.start()
        defer { finish() }
        var threw = false
        let assertions = await gatherExpectations(silently: true) {
            do {
                try await warmups.waitForCompletion(timeout: .milliseconds(10))
            } catch {
                threw = true
            }
        }

        expect(threw) == true
        expect(warmups.pendingCount) == 1
        let failure = try XCTUnwrap(assertions.onlyElement)
        expect(failure.success) == false
        expect(failure.message.stringValue).to(contain("1 operations remain"))
    }

    @MainActor
    func testEligibilityWarmupIsTrackedBeforeWorkerStarts() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()
        self.mockOperationDispatcher.shouldInvokeDispatchOnWorkerThreadBlock = false
        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(try XCTUnwrap(
            self.offeringsFactory.createOfferings(from: [:], contents: .mockContents, loadedFromDiskCache: false)
        ))
        let warmups = EligibilityWarmupTracker()
        warmups.install()
        defer { warmups.uninstall() }

        _ = try await self.purchases.offerings()

        expect(self.paywallCache.invokedPrewarmEligibilityCache) == false
        expect(warmups.pendingCount) == 1
        for block in self.mockOperationDispatcher.dispatchedAsyncWorkerThreadBlocks {
            await block()
        }
        try await warmups.waitForCompletion(timeout: .seconds(2))
        expect(self.paywallCache.invokedPrewarmEligibilityCache) == true
        expect(warmups.pendingCount) == 0
    }

    @MainActor
    func testEligibilityWarmupBarrierIncludesReplacementInstances() async throws {
        let warmups = EligibilityWarmupTracker()
        warmups.install()
        defer { warmups.uninstall() }
        let originalFinished = try XCTUnwrap(Purchases.eligibilityCacheWarmupStarted.value)()
        let replacementFinished = try XCTUnwrap(Purchases.eligibilityCacheWarmupStarted.value)()
        let finished: Atomic<Bool> = false
        let barrier = Task { @MainActor in
            try await warmups.waitForCompletion(timeout: .seconds(2))
            finished.value = true
        }

        expect(warmups.pendingCount) == 2
        originalFinished()
        expect(warmups.pendingCount) == 1
        expect(finished.value) == false
        replacementFinished()
        try await barrier.value
        expect(finished.value) == true
    }

    @MainActor
    func testEligibilityWarmupBarrierAwaitsBackgroundTask() async throws {
        let warmups = EligibilityWarmupTracker()
        warmups.install()
        defer { warmups.uninstall() }
        let finish = warmups.start()
        let released: Atomic<Bool> = false
        let priority: Atomic<TaskPriority> = .init(.background)
        defer { released.value = true }
        let task = OperationDispatcher().dispatchOnWorkerThread {
            defer { finish() }
            while Task.currentPriority < .userInitiated && !released.value {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
            priority.value = Task.currentPriority
        }
        try XCTUnwrap(Purchases.eligibilityCacheWarmupTaskCreated.value)(task)

        try await warmups.waitForCompletion(timeout: .seconds(2))
        expect(priority.value) >= .userInitiated
        expect(warmups.pendingCount) == 0
    }

    func testOverridePreferredUILocaleInvalidatesInMemoryCache() {
        self.setupPurchases()

        self.mockOfferingsManager.invokedClearInMemoryOfferingsCache = false
        self.mockOfferingsManager.invokedOfferingsCount = 0

        self.purchases.overridePreferredUILocale("fr_FR")

        expect(self.mockOfferingsManager.invokedClearInMemoryOfferingsCache) == true
        expect(self.mockOfferingsManager.invokedClearInMemoryOfferingsCacheCount) == 1
    }

    func testOverridePreferredUILocaleRefetchesOfferings() {
        self.setupPurchases()

        self.mockOfferingsManager.invokedOfferingsCount = 0

        self.purchases.overridePreferredUILocale("de_DE")

        expect(self.mockOfferingsManager.invokedOfferingsCount) == 1
    }

    func testOverridePreferredUILocaleDoesNothingWhenLocaleUnchanged() {
        self.setupPurchases()

        self.purchases.overridePreferredUILocale("it_IT")
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCache = false
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCacheCount = 0
        self.mockOfferingsManager.invokedOfferingsCount = 0

        // Call again with the same locale
        self.purchases.overridePreferredUILocale("it_IT")

        expect(self.mockOfferingsManager.invokedClearInMemoryOfferingsCache) == false
        expect(self.mockOfferingsManager.invokedOfferingsCount) == 0
    }

    func testOverridePreferredUILocaleDoesNotInvalidateOrFetchWhenRateLimited() {
        self.setupPurchases()

        // Exhaust the rate limiter (maxCalls: 2)
        self.purchases.overridePreferredUILocale("fr_FR")
        self.purchases.overridePreferredUILocale("de_DE")

        // Reset counters after exhausting the rate limiter
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCache = false
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCacheCount = 0
        self.mockOfferingsManager.invokedOfferingsCount = 0

        // Third call should be fully rate-limited
        self.purchases.overridePreferredUILocale("es_ES")

        expect(self.mockOfferingsManager.invokedClearInMemoryOfferingsCache) == false
        expect(self.mockOfferingsManager.invokedOfferingsCount) == 0
    }

    func testOverridePreferredUILocaleWithNilClearsOverride() {
        self.setupPurchases()

        self.purchases.overridePreferredUILocale("fr_FR")
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCache = false
        self.mockOfferingsManager.invokedClearInMemoryOfferingsCacheCount = 0
        self.mockOfferingsManager.invokedOfferingsCount = 0

        self.purchases.overridePreferredUILocale(nil)

        expect(self.mockOfferingsManager.invokedClearInMemoryOfferingsCache) == true
        expect(self.mockOfferingsManager.invokedOfferingsCount) == 1
    }

    // MARK: - UI preview mode

    func testFirstInitializationInUIPreviewModeDoesGetOfferingsIfAppActive() {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         uiPreviewMode: true,
                                         storeKitVersion: self.storeKitVersion,
                                         clock: self.clock)
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).toEventually(equal(1))
    }

    func testFirstInitializationInUIPreviewModeDoesNotGetOfferingsIfAppBackgrounded() {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         uiPreviewMode: true,
                                         storeKitVersion: self.storeKitVersion,
                                         clock: self.clock)
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()

        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).toAlways(equal(0))
    }

}

private extension PurchasesGetOfferingsTests {

    @MainActor
    func verifyWarmupPriorities(configuration: Configuration, expectedEligibilityPriority: TaskPriority) async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.initializePurchasesInstance(appUserId: "test", currentConfiguration: configuration)
        self.mockOperationDispatcher.forwardToOriginalDispatchOnWorkerThread = true
        self.mockOfferingsManager.stubbedOfferingsCompletionResult = .success(try XCTUnwrap(
            self.offeringsFactory.createOfferings(from: [:], contents: .mockContents, loadedFromDiskCache: false)
        ))

        _ = try await self.purchases.offerings()

        // Poll instead of awaiting the warm-up task, which would donate this test's priority.
        await expect { self.paywallCache.eligibilityWarmupPriority.value }
            .toEventually(equal(expectedEligibilityPriority))
        await expect { self.paywallCache.assetsWarmupPriority.value }.toEventually(equal(.background))
        await expect { self.paywallCache.fontsWarmupPriority.value }.toEventually(equal(.background))
    }

}
