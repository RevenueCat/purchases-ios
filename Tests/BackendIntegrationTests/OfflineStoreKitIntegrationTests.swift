//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  OfflineStoreKitIntegrationTests.swift
//
//  Created by Nacho Soto on 5/17/23.

import Nimble
@_spi(Internal) @testable import RevenueCat
import StoreKit
import StoreKitTest
import XCTest

// swiftlint:disable file_length
class BaseOfflineStoreKitIntegrationTests: BaseStoreKitIntegrationTests {

    override func setUp() async throws {
        try await super.setUp()

        await self.waitForPendingCustomerInfoRequests()
    }

}

class OfflineStoreKit2IntegrationTests: OfflineStoreKit1IntegrationTests {

    override class var storeKitVersion: StoreKitVersion { .storeKit2 }

}

// MARK: - Billing Plans
#if compiler(>=6.3.2)
@available(iOS 26.4, tvOS 26.4, watchOS 26.4, macOS 26.4, visionOS 26.4, *)
extension OfflineStoreKit2IntegrationTests {

    func testOfflineCustomerInfoWithUpFrontBillingPlanProduct() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        try await self.purchaseBillingPlanProductWhileOffline(
            Self.productIDWithBillingPlans,
            expectedEntitlementIdentifier: "super_premium"
        )
    }

    func testOfflineCustomerInfoWithMonthlyBillingPlanProduct() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        try await self.purchaseBillingPlanProductWhileOffline(
            "\(Self.productIDWithBillingPlans):monthly",
            expectedEntitlementIdentifier: "premium"
        )
    }

    private func purchaseBillingPlanProductWhileOffline(
        _ productIdentifier: String,
        expectedEntitlementIdentifier: String,
        file: FileString = #file,
        line: UInt = #line
    ) async throws {
        self.logger.clearMessages()

        let product = try await self.product(productIdentifier)
        expect(product.id) == productIdentifier
        expect(product.productIdentifier) == Self.productIDWithBillingPlans

        self.serverDown()

        let purchaseData = try await self.purchases.purchase(product: product)
        let transaction = try XCTUnwrap(purchaseData.transaction)

        self.verifyCustomerInfoWasComputedOffline(customerInfo: purchaseData.customerInfo, file: file, line: line)
        expect(purchaseData.customerInfo.allPurchasedProductIdentifiers).to(contain(productIdentifier))
        expect(transaction.productIdentifier) == Self.productIDWithBillingPlans
        expect(purchaseData.customerInfo.entitlements[expectedEntitlementIdentifier]?.isActive) == true

        self.verifyNoTransactionsWereFinished(file: file, line: line)
    }

}
#endif

class OfflineStoreKit1IntegrationTests: BaseOfflineStoreKitIntegrationTests {

    override class var storeKitVersion: StoreKitVersion { .storeKit1 }

    override func setUp() async throws {
        try await super.setUp()

        if #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *) {
            try await self.ensureEntitlementMappingIsAvailable()
        }
    }

    func testOfferingsAreCachedInMemory() async throws {
        let onlineOfferings = try await self.purchases.offerings()
        expect(onlineOfferings.all).toNot(beEmpty())

        self.serverDown()

        let offlineOfferings = try await self.purchases.offerings()
        expect(offlineOfferings) === onlineOfferings
    }

    func testOfferingsAreCachedOnDisk() async throws {
        let onlineOfferings = try await self.purchases.offerings()
        expect(onlineOfferings.all).toNot(beEmpty())

        self.serverDown()
        await self.resetSingleton()

        let offlineOfferings = try await self.purchases.offerings()
        expect(offlineOfferings.response) == onlineOfferings.response

        let offering = try XCTUnwrap(offlineOfferings.current)
        expect(offering.availablePackages.count) == onlineOfferings.current?.availablePackages.count
        expect(offering.monthly?.storeProduct.productIdentifier) == "com.revenuecat.monthly_4.99.1_week_intro"
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testOfflineCustomerInfoWithNoPurchases() async throws {
        try self.purchases.invalidateCustomerInfoCache()

        self.serverDown()

        let info = try await self.purchases.customerInfo()
        expect(info.entitlements.all).to(beEmpty())
        verifyCustomerInfoWasComputedOffline(customerInfo: info)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testReturnsCachedCustomerInfo() async throws {
        self.serverDown()

       let info = try await self.purchases.customerInfo()

        verifyCustomerInfoWasNotComputedOffline(customerInfo: info)
        expect(info.isLoadedFromCache) == true
        expect(info.originalSource) == .main
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testOfflineCustomerInfoWithOnePurchase() async throws {
        self.setLongestTestSessionTimeRate(self.testSession)
        try await self.purchaseMonthlyOffering()

        // StoreKit 1 can trigger another receipt post after the purchase callback returns.
        // Drain it while online so the offline request below cannot join that operation.
        try self.purchases.invalidateCustomerInfoCache()
        await self.waitForPendingCustomerInfoRequests()

        try self.purchases.invalidateCustomerInfoCache()
        self.serverDown()

        let info = try await self.purchases.customerInfo()
        expect(info.entitlements.all).toNot(beEmpty())
        try await self.verifyEntitlementWentThrough(info)

        verifyCustomerInfoWasComputedOffline(customerInfo: info)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseWhileServerIsDownSucceedsButDoesNotFinishTransaction() async throws {
        self.logger.clearMessages()

        self.serverDown()
        let purchaseData = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)

        XCTAssertEqual(purchaseData.customerInfo.entitlements.verification, .verifiedOnDevice)
        self.verifyCustomerInfoWasComputedOffline(customerInfo: purchaseData.customerInfo)
        self.verifySpecificTransactionWasNotFinished(try XCTUnwrap(purchaseData.transaction))
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseWhileServerIsDownPostsReceiptAfterServerComesBack() async throws {
        self.logger.clearMessages()
        self.setLongestTestSessionTimeRate(self.testSession)

        // 1. Purchase while server is down
        self.serverDown()
        let purchase = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)
        let transaction = try XCTUnwrap(purchase.transaction)

        let transactionIdentifier = try await self.waitForUnfinishedTransactionIdentifier(for: transaction)
        self.verifySpecificTransactionWasNotFinished(transaction)

        // 2. "Re-open" the app after the server is back
        self.allServersUp()
        try self.purchases.invalidateCustomerInfoCache()
        await self.resetSingleton()

        // 3. Ensure delegate is notified of subscription
        try await asyncWait(
            description: "Subscription never became active",
            timeout: .seconds(5),
            pollInterval: .milliseconds(200)
        ) { [delegate = self.purchasesDelegate] in
            delegate?.customerInfo?.activeSubscriptions.isEmpty == false
        }

        // 4. Ensure transaction is eventually finished
        try await self.verifyTransactionWasFinished(transaction, count: nil)
        try await self.waitUntilUnfinishedTransactions(
            matching: { unfinishedTransactions in
                !unfinishedTransactions.contains {
                    String($0.underlyingTransaction.id) == transactionIdentifier
                }
            },
            description: "Recovered transaction is still unfinished"
        )

        // 5. Restart app again
        try self.purchases.invalidateCustomerInfoCache()
        await self.resetSingleton()

        // 6. To ensure (with a clean cache) that the receipt was posted
        let info = try await self.purchases.customerInfo()
        try await self.verifyEntitlementWentThrough(info)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testReopeningAppWithOfflineEntitlementsDoesNotReturnStaleCache() async throws {
        // 1. Purchase while server is down
        self.serverDown()
        try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)

        // 2. "Re-open" the app
        await self.resetSingleton()

        // 3. `CustomerInfo` should contain offline purchase
        let info = try await self.purchases.customerInfo()
        try await self.verifyEntitlementWentThrough(info)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseAgainAfterServerRecovers() async throws {
        // 1. Purchase while server is down
        self.serverDown()
        try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)

        // StoreKit 1 can deliver the purchased transaction more than once. Wait until every delivery
        // has produced its offline result, otherwise a pending one completes the purchase below.
        let logger = try XCTUnwrap(self.logger)
        try await asyncWait(
            description: "Transactions from the first purchase are still being processed",
            timeout: .seconds(10)
        ) {
            await MainActor.run {
                let messages = logger.messages.map(\.message)
                let handled = messages.filter { $0.contains("TransactionPoster: handling transaction") }.count
                let finished = messages.filter {
                    $0.contains(Strings.customerInfo.not_caching_offline_customer_info.description)
                }.count

                return finished >= handled
            }
        }

        // 2. Purchase again when the server is back up
        // (maybe the app failed the first time?)
        self.allServersUp()
        try await self.purchaseMonthlyProduct()

        // 3. `CustomerInfo` from the server should contain the purchase
        let info = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        self.verifyCustomerInfoWasNotComputedOffline(customerInfo: info)
        try await self.verifyEntitlementWentThrough(info)
        expect(info.activeSubscriptions).to(haveCount(1))
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchasingTwoProductsWhileServerIsDown() async throws {
        let product1 = try await self.monthlyPackage.storeProduct
        let product2 = try await self.annualPackage.storeProduct

        self.serverDown()

        _ = try await self.purchases.purchase(product: product1)
        let info = try await self.purchases.purchase(product: product2).customerInfo

        try await self.verifyEntitlementWentThrough(info)
        expect(info.allPurchasedProductIdentifiers) == [
            product1.productIdentifier,
            product2.productIdentifier
        ]
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchasingSecondProductAfterServerIsUp() async throws {
        let product1 = try await self.monthlyPackage.storeProduct
        let product2 = try await self.annualPackage.storeProduct

        self.serverDown()

        _ = try await self.purchases.purchase(product: product1)

        self.allServersUp()

        let info = try await self.purchases.purchase(product: product2).customerInfo

        try await self.verifyEntitlementWentThrough(info)
        expect(info.allPurchasedProductIdentifiers) == [
            product1.productIdentifier,
            product2.productIdentifier
        ]
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testLocalRulesReportSyncedAndUnsyncedPurchases() async throws {
        // Renewals would create extra unfinished transactions.
        self.setLongestTestSessionTimeRate(self.testSession)
        let syncedProduct = try await self.monthlyPackage.storeProduct
        let unsyncedProduct = try await self.annualPackage.storeProduct

        // 1. Online purchase: posted to the backend and finished.
        try await self.purchaseMonthlyProduct()

        // Wait until the transaction no longer appears unfinished before using that state to
        // determine which purchases are synced.
        try await self.waitUntilNoUnfinishedTransactions()

        // 2. Offline purchase: the transaction stays unfinished and CustomerInfo is computed on device.
        self.serverDown()
        let offlineData = try await self.purchases.purchase(product: unsyncedProduct)
        self.verifyCustomerInfoWasComputedOffline(customerInfo: offlineData.customerInfo)
        self.verifySpecificTransactionWasNotFinished(try XCTUnwrap(offlineData.transaction))
        expect(offlineData.customerInfo.unsyncedProductIdentifiers) == [unsyncedProduct.productIdentifier]

        let offlinePurchases = try await self.localRulesPurchases(for: offlineData.customerInfo)
        expect(offlinePurchases[syncedProduct.productIdentifier]?["is_synced"]) == .bool(true)
        expect(offlinePurchases[unsyncedProduct.productIdentifier]?["is_synced"]) == .bool(false)

        // 3. Server back: fetching CustomerInfo posts the unfinished transaction, so everything is synced.
        self.allServersUp()
        let onlineInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        self.verifyCustomerInfoWasNotComputedOffline(customerInfo: onlineInfo)
        expect(onlineInfo.unsyncedProductIdentifiers).to(beEmpty())

        let onlinePurchases = try await self.localRulesPurchases(for: onlineInfo)
        expect(onlinePurchases[syncedProduct.productIdentifier]?["is_synced"]) == .bool(true)
        expect(onlinePurchases[unsyncedProduct.productIdentifier]?["is_synced"]) == .bool(true)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testSimultanousCallsToGetCustomerInfoWithPendingTransactionPostsReceiptOnlyOnce() async throws {
        self.serverDown()

        _ = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)

        self.logger.clearMessages()
        self.allServersUp()

        let task1 = Task { try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent) }
        let task2 = Task { try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent) }

        let info1 = try await task1.value
        let info2 = try await task2.value
        try await self.verifyEntitlementWentThrough(info1)
        try await self.verifyEntitlementWentThrough(info2)
        XCTAssertFalse(info1.isComputedOffline)
        XCTAssertFalse(info2.isComputedOffline)

        self.logger.verifyMessageWasLogged(
            "API request started: POST '/v1/receipts'",
            level: .debug,
            expectedCount: 1
        )
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testCallToGetCustomerInfoWithPendingPurchaseAndRenewalPostsReceiptAtLeastTwice() async throws {
        // This test requires the "production" behavior to make sure
        // we don't refresh the receipt a second time when posting the second transaction.
        self.enableReceiptFetchRetry = false
        self.setLongestTestSessionTimeRate(self.testSession)

        self.serverDown()

        let result = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)
        expect(result.customerInfo.isComputedOffline).to(beTrue())

        let transaction = try XCTUnwrap(result.transaction)

        let expectedIdentifier = try await self.waitForUnfinishedTransactionIdentifier(for: transaction)
        expect(transaction.transactionIdentifier) == expectedIdentifier

        // Add 1s delay to ensure the renewal transaction has a later purchase date than the original one
        try await Task.sleep(for: .seconds(1))
        try self.testSession.forceRenewalOfSubscription(
            productIdentifier: await self.monthlyPackage.storeProduct.productIdentifier
        )

        try await self.waitUntilUnfinishedTransactions(
            matching: { unfinishedTransactions in
                let allTransactions = await MainActor.run { self.testSession.allTransactions() }
                guard allTransactions.count == 2 else { return false }

                let expected = Set(allTransactions.map { String($0.identifier) })
                let unfinished = Set(unfinishedTransactions.map { String($0.underlyingTransaction.id) })
                return unfinished == expected
            }
        )

        self.logger.clearMessages()
        self.allServersUp()

        let customerInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        try await self.verifyEntitlementWentThrough(customerInfo)

        self.logger.verifyMessageWasLogged(
            "unfinished transactions, will post receipt in lieu of fetching CustomerInfo",
            level: .debug,
            expectedCount: 1
        )

        try await self.waitUntilNoUnfinishedTransactions(timeout: .seconds(15))

        let transactionId = transaction.transactionIdentifier

        // 1 POST receipt for the original transaction
        let regex = "Enqueing network operation 'PostReceiptDataOperation' with cache key: .*-\(transactionId)'"
        // The original transaction can be posted after the renewal, so it can still be in flight
        // once `Transaction.unfinished` is empty.
        try await self.logger.verifyMessageIsEventuallyLogged(regexPattern: regex,
                                                              level: .verbose,
                                                              timeout: .seconds(15))

        // 1 POST receipt for the renewal (regex: the cache key does not end with the original transactionId)
        let regex2 = "Enqueing network operation 'PostReceiptDataOperation' with cache key: (?!.*-\(transactionId)'$).*"
        try await self.logger.verifyMessageIsEventuallyLogged(regexPattern: regex2,
                                                              level: .verbose,
                                                              timeout: .seconds(15))
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testCallToGetCustomerInfoWithPendingRenewalsPostsReceiptOnlyOnce() async throws {
        if Self.storeKitVersion == .storeKit1 {
            try AvailabilityChecks.concurrentSK1ReceiptRefreshDeduplicatesOrSkipTest()
        }

        // This test requires the "production" behavior to make sure
        // we don't refresh the receipt a second time when posting the second transaction.
        self.enableReceiptFetchRetry = false
        self.setLongestTestSessionTimeRate(self.testSession)

        // Match the restore flag used by CustomerInfoManager when posting unfinished transactions.
        _ = try await self.purchases.logIn("integration-test-user-\(UUID().uuidString)")

        // 1. Make a successful purchase while the server is up
        let result = try await self.purchaseMonthlyProduct()

        // 2. Ensure the purchase transaction is finished before server goes down
        let transaction = try XCTUnwrap(result.transaction)
        try await self.verifyTransactionWasFinished(transaction)

        // 3. Server goes down
        self.serverDown()
        self.logger.clearMessages()

        // 4. Force multiple renewals while offline
        try await Task.sleep(for: .seconds(1))
        try self.testSession.forceRenewalOfSubscription(
            productIdentifier: await self.monthlyPackage.storeProduct.productIdentifier
        )
        try await Task.sleep(for: .seconds(1))
        try self.testSession.forceRenewalOfSubscription(
            productIdentifier: await self.monthlyPackage.storeProduct.productIdentifier
        )

        try await self.waitUntilUnfinishedTransactions { $0 >= 2 }

        // 5. Server comes back up
        self.allServersUp()
        self.logger.clearMessages()

        let customerInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        try await self.verifyEntitlementWentThrough(customerInfo)

        try await self.logger.verifyMessageIsEventuallyLogged(
            "unfinished transactions, will post receipt in lieu of fetching CustomerInfo",
            level: .debug,
            expectedCount: 1
        )

        // Renewals don't contain attribution data, so they share the same cache key
        // and are deduplicated - only one POST /receipt request should be made.
        try await self.logger.verifyMessageIsEventuallyLogged(
            "Network operation 'PostReceiptDataOperation' found with the same cache key",
            level: .debug
        )

    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testCallToGetCustomerInfoWithPendingTransactionsPostsReceiptIncludingTransactionId() async throws {
        // This test requires the "production" behavior to make sure
        // we don't refresh the receipt a second time when posting the second transaction.
        self.enableReceiptFetchRetry = false

        self.serverDown()

        let purchaseResult = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)
        let transactionId = try XCTUnwrap(purchaseResult.transaction?.transactionIdentifier)

        try await self.waitUntilUnfinishedTransactions { $0 >= 1 }

        self.logger.clearMessages()
        self.allServersUp()

        let customerInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        try await self.verifyEntitlementWentThrough(customerInfo)

        self.logger.verifyMessageWasLogged(
            "unfinished transactions, will post receipt in lieu of fetching CustomerInfo",
            level: .debug,
            expectedCount: 1
        )

        try await self.logger.verifyMessageIsEventuallyLogged(
            "Enqueing network operation 'PostReceiptDataOperation' with cache key:",
            level: .verbose
        )

        let regex = "Enqueing network operation 'PostReceiptDataOperation' with cache key: .*-\(transactionId)'"
        self.logger.verifyMessageWasLogged(regexPattern: regex,
                                           level: .verbose,
                                           expectedCount: 1)

    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchasingConsumableInvalidatesOfflineMode() async throws {
        try AvailabilityChecks.unfinishedTransactionsWithSKTestWorkOrSkipTest()

        self.serverDown()

        do {
            _ = try await self.purchaseConsumablePackage()
            fail("Expected error")
        } catch let error as ErrorCode {
            expect(error).to(matchError(ErrorCode.unknownError))

            self.logger.verifyMessageWasLogged(
                Strings.offlineEntitlements.computing_offline_customer_info_failed(
                    PurchasedProductsFetcher.Error.foundConsumablePurchase
                ),
                level: .error
            )
        } catch {
            fail("Unexpected error: \(error)")
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseWhileServerIsDownPostsReceiptWhenForegroundingApp() async throws {
        self.logger.clearMessages()

        // 1. Purchase while server is down
        self.serverDown()
        let resultData = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)

        let transaction = try XCTUnwrap(resultData.transaction)
        self.verifySpecificTransactionWasNotFinished(transaction)

        // 2. Server is back
        self.allServersUp()

        // 3. Request current CustomerInfo
        let info1 = try await self.purchases.customerInfo()
        try await self.verifyEntitlementWentThrough(info1)

        // 4. Ensure transaction is finished
        try await self.verifyTransactionWasFinished(transaction)

        // 5. Restart app
        try self.purchases.invalidateCustomerInfoCache()
        await self.resetSingleton()

        // 6. To ensure (with a clean cache) that the receipt was posted
        let info2 = try await self.purchases.customerInfo()
        try await self.verifyEntitlementWentThrough(info2)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchasingMultipleProductsWhileServerIsDownHandlesAllTransactionsWhenForegroundingApp() async throws {
        try AvailabilityChecks.unfinishedTransactionsWithSKTestWorkOrSkipTest()

        self.continueAfterFailure = true

        // To prevent the subscription renewal from happening during the test. Otherwise,
        // it could sometimes interfere with the consumable purchase verification, causing flakiness.
        self.setLongestTestSessionTimeRate(self.testSession)

        self.logger.clearMessages()

        // 1. Purchase while server is down
        self.serverDown()

        let subscriptionPurchaseData = try await self.purchaseMonthlyProduct(allowOfflineEntitlements: true)
        do {
            try await self.purchaseConsumablePackage()
            fail("Consumable purchases should fail while offline")
        } catch {}

        let transaction = try XCTUnwrap(subscriptionPurchaseData.transaction)
        self.verifySpecificTransactionWasNotFinished(transaction)

        // 2. Server is back
        self.allServersUp()

        // 3. Request current CustomerInfo
        let info = try await self.purchases.customerInfo()

        // 4. Verify subscription is active
        try await self.verifyEntitlementWentThrough(info)

        // 5. Verify consumable
        expect(info.nonSubscriptions).to(haveCount(1))
        expect(info.nonSubscriptions.onlyElement?.productIdentifier) == Self.consumable10Coins

        // 6. Ensure transactions are finished
        if Self.storeKitVersion == .storeKit2 {
            try await self.verifyAnyTransactionIsEventuallyFinished(count: 2)
        }
        try await self.verifyTransactionWasFinished(transaction)
        let expectedCount = Self.storeKitVersion == .storeKit1 ? nil : 1
        try await self.verifyTransactionWasFinishedForProductIdentifier(Self.consumable10Coins, count: expectedCount)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseWhileServerIsDownPreservesOfferingContextWhenServerRecovers() async throws {
        self.logger.clearMessages()
        self.setLongestTestSessionTimeRate(self.testSession)

        // 1. Get the package to capture the offering context before purchase
        let package = try await self.monthlyPackage

        // 2. Purchase package while server is down
        self.serverDown()
        let purchaseData = try await self.purchases.purchase(package: package)
        let transaction = try XCTUnwrap(purchaseData.transaction)

        // Verify offline purchase succeeded but transaction wasn't finished
        self.verifyCustomerInfoWasComputedOffline(customerInfo: purchaseData.customerInfo)
        self.verifySpecificTransactionWasNotFinished(transaction)

        // 3. Clear logs before server comes back to isolate the re-post logs
        self.logger.clearMessages()

        // 4. Server is back
        self.allServersUp()

        // 5. Request CustomerInfo to trigger receipt re-post
        let info = try await self.purchases.customerInfo()
        try await self.verifyEntitlementWentThrough(info)

        // 6. Verify transaction is finished and receipt was posted, including the transaction id in the cache key
        try await self.logger.verifyMessageIsEventuallyLogged(
            "Enqueing network operation 'PostReceiptDataOperation' with cache key:",
            level: .verbose
        )

        let transactionId = try XCTUnwrap(self.storeKitIdentifier(for: transaction))
        let offeringId = NSRegularExpression.escapedPattern(for: package.presentedOfferingContext.offeringIdentifier)
        let regex = "Enqueing network operation 'PostReceiptDataOperation' with cache key: "
            + ".*-\(offeringId)-\\n--false.*-\(transactionId)'"
        self.logger.verifyMessageWasLogged(regexPattern: regex,
                                           level: .verbose,
                                           expectedCount: 1)

        try await self.verifyTransactionWasFinished(transaction)
        self.logger.verifyMessageWasLogged(
            "API request completed: POST '/v1/receipts'",
            level: .debug
        )
    }

}

// swiftlint:disable type_name

/// Verifies offline Customer Info fails when the backend is unavailable and no entitlement mapping was cached.
class OfflineWithNoMappingStoreKitIntegrationTests: BaseOfflineStoreKitIntegrationTests {

    override class var responseVerificationMode: Signing.ResponseVerificationMode { .disabled }

    override func setUp() async throws {
        self.forceServerErrorStrategy = try .remoteConfigWithoutProductEntitlementMapping()
        try await super.setUp()
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testOfflineCustomerInfoFailsIfNoEntitlementMapping() async throws {
        try await self.expectCustomerInfoToFailWithoutEntitlementMapping()
    }

}

/// Verifies a fresh mapping from Remote Config enables offline entitlements while all other backend requests fail.
class OfflineWithOnlyRemoteConfigStoreKitIntegrationTests: BaseOfflineStoreKitIntegrationTests {

    override func setUp() async throws {
        let remoteConfigPathNames: Set<String> = [
            HTTPRequest.Path.remoteConfig(domain: "app").name,
            HTTPRequest.Path.remoteConfigFallback(domain: "app").name
        ]
        self.forceServerErrorStrategy = .init { request in
            return remoteConfigPathNames.contains(request.httpRequest.path.name)
                ? .performRequest
                : .defaultServerError
        }

        try await super.setUp()
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testOfflineCustomerInfoUsesMappingFetchedFromRemoteConfig() async throws {
        try await self.ensureEntitlementMappingIsAvailable()

        try self.testSession.buyProduct(productIdentifier: Self.monthlyNoIntroProductID)
        try await self.waitForUnfinishedTransaction(productIdentifier: Self.monthlyNoIntroProductID)

        try self.purchases.invalidateCustomerInfoCache()
        let info = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)

        let entitlement = try XCTUnwrap(info.entitlements[Self.entitlementIdentifier])
        expect(entitlement.isActive) == true
        expect(entitlement.productIdentifier) == Self.monthlyNoIntroProductID
        self.verifyCustomerInfoWasComputedOffline(customerInfo: info)
    }

}

/// Verifies offline Customer Info fails when Remote Config succeeds but omits the product entitlement mapping.
class OfflineWhenRemoteConfigOmitsProductEntitlementMappingStoreKitIntegrationTests:
    BaseOfflineStoreKitIntegrationTests {

    override class var responseVerificationMode: Signing.ResponseVerificationMode { .disabled }

    override func setUp() async throws {
        self.forceServerErrorStrategy = try .remoteConfigWithoutProductEntitlementMapping()
        try await super.setUp()
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testOfflineCustomerInfoWithPurchaseFailsIfRemoteConfigHasNoMapping() async throws {
        let purchases = try self.purchases
        let task = purchases.updateProductEntitlementMappingCache()
        await task?.value
        self.logger.verifyMessageWasLogged(
            Strings.remoteConfig.persistedConfiguration(
                domain: "app",
                activeTopicCount: 0,
                referencedBlobCount: 0
            ),
            level: .debug
        )
        expect(purchases.cachedProductEntitlementMapping).to(beNil())

        try self.testSession.buyProduct(productIdentifier: Self.monthlyNoIntroProductID)
        try await self.waitForUnfinishedTransaction(productIdentifier: Self.monthlyNoIntroProductID)

        self.logger.clearMessages()
        try await self.expectCustomerInfoToFailWithoutEntitlementMapping()
    }

}

// swiftlint:enable type_name

// MARK: -

private extension ForceServerErrorStrategy {

    static func remoteConfigWithoutProductEntitlementMapping() throws -> Self {
        let remoteConfigPath = HTTPRequest.Path.remoteConfig(domain: "app")
        let remoteConfigURL = try XCTUnwrap(remoteConfigPath.url(preferIAMPath: false))
        let remoteConfigResponse = try XCTUnwrap(
            HTTPURLResponse(
                url: remoteConfigURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )
        )
        let configuration = Data(
            #"{"domain":"app","manifest":"v1.test","active_topics":[],"topics":{}}"#.utf8
        )
        let container = Self.remoteConfigContainer(configuration: configuration)
        let serverErrorResponse = try XCTUnwrap(
            HTTPURLResponse(
                url: ForceServerErrorStrategy.defaultServerErrorURL,
                statusCode: 503,
                httpVersion: nil,
                headerFields: nil
            )
        )

        return .init { request in
            if request.httpRequest.path.name == remoteConfigPath.name {
                return .fakeResponse(remoteConfigResponse, container)
            }
            return .fakeResponse(serverErrorResponse, Data())
        }
    }

    static func remoteConfigContainer(configuration: Data) -> Data {
        var result = Data([UInt8(ascii: "R"), UInt8(ascii: "C"), 1, 0, 0, 0, 0, 0])
        result.append(configuration.sha256.prefix(24))

        let size = UInt32(configuration.count)
        result.append(contentsOf: [
            UInt8(size & 0xff),
            UInt8((size >> 8) & 0xff),
            UInt8((size >> 16) & 0xff),
            UInt8((size >> 24) & 0xff)
        ])
        result.append(contentsOf: [0, 0, 0, 0])
        result.append(configuration)
        result.append(Data(repeating: 0, count: (8 - configuration.count % 8) % 8))

        return result
    }

}

private extension BaseOfflineStoreKitIntegrationTests {

    func waitForPendingCustomerInfoRequests() async {
        _ = try? await self.purchases.customerInfo()
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func ensureEntitlementMappingIsAvailable() async throws {
        let purchases = try self.purchases
        let task = purchases.updateProductEntitlementMappingCache()
        await task?.value
        let mapping = try XCTUnwrap(purchases.cachedProductEntitlementMapping)
        expect(mapping[Self.monthlyNoIntroProductID]) == [Self.entitlementIdentifier]
    }

    /// Returns the ID of the verified unfinished transaction matching this purchase and product.
    /// Polls StoreKit because an SK1 transaction may initially have no identifier.
    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func waitForUnfinishedTransactionIdentifier(for transaction: StoreTransaction) async throws -> String {
        var matchedIdentifier: String?

        try await self.waitUntilUnfinishedTransactions(
            matching: { @MainActor transactions in
                let expectedIdentifier = self.storeKitIdentifier(for: transaction)
                let match = transactions.compactMap(\.verifiedTransaction).first {
                    String($0.id) == expectedIdentifier && $0.productID == transaction.productIdentifier
                }
                matchedIdentifier = match.map { String($0.id) }
                return matchedIdentifier != nil
            },
            description: "Purchased transaction is not available for recovery"
        )

        return try XCTUnwrap(matchedIdentifier)
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func waitForUnfinishedTransaction(productIdentifier: String) async throws {
        try await self.waitUntilUnfinishedTransactions(
            matching: { transactions in
                transactions.contains {
                    guard case let .verified(transaction) = $0 else { return false }
                    return transaction.productID == productIdentifier
                }
            },
            description: "Purchased transaction did not appear in StoreKit's unfinished queue"
        )
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func expectCustomerInfoToFailWithoutEntitlementMapping() async throws {
        try self.purchases.invalidateCustomerInfoCache()

        do {
            _ = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
            fail("Fetch should have failed")
        } catch let error as ErrorCode {
            expect(error).to(matchError(ErrorCode.unknownError))
        } catch let error {
            fail("Unexpected error: \(error)")
        }

        self.logger.verifyMessageWasLogged(
            Strings.offlineEntitlements.computing_offline_customer_info_with_no_entitlement_mapping
        )
    }

}

// MARK: - Local rules helpers

private extension BaseOfflineStoreKitIntegrationTests {

    /// Resolves the `customer_info` local rules dimension for `customerInfo`, indexing purchases by product identifier.
    func localRulesPurchases(for customerInfo: CustomerInfo) async throws -> [String: [String: DimensionValue]] {
        let provider = CustomerInfoDimensionProvider(
            currentAppUserIDProvider: { customerInfo.originalAppUserId },
            customerInfoProvider: { _ in customerInfo }
        )
        let dimensions = try await provider.dimensions(at: Date())

        guard case let .objectList(purchases) = dimensions["purchases"] else { return [:] }

        return purchases.reduce(into: [:]) { result, purchase in
            guard case let .string(identifier) = purchase["product_identifier"] else { return }
            result[identifier] = purchase
        }
    }

}
