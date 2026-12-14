//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StoreKit2TransactionFetcherTests.swift
//
//  Created by Nacho Soto on 5/24/23.

import Nimble
@testable import RevenueCat
import StoreKitTest
import XCTest

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
class StoreKit2TransactionFetcherTests: StoreKitConfigTestCase {

    private var fetcher: StoreKit2TransactionFetcher!

    override func setUp() async throws {
        try await super.setUp()
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        self.fetcher = .init(diagnosticsTracker: nil)
    }

    // MARK: - unfinishedVerifiedTransactions

    func testNoUnfinishedVerifiedTransactions() async {
        let transactions = await self.fetcher.unfinishedVerifiedTransactions
        expect(transactions).to(beEmpty())
    }

    func testOneUnfinishedVerifiedTransaction() async throws {
        let transaction = try await self.createTransaction(finished: false)
        let result = await self.fetcher.unfinishedVerifiedTransactions

        expect(result) == [transaction]
    }

    func testOneUnfinishedConsumablePurchase() async throws {
        let transaction = try await self.createTransaction(productID: Self.consumableProductId,
                                                           finished: false)
        let result = await self.fetcher.unfinishedVerifiedTransactions

        expect(result) == [transaction]
    }

    func testMultipleUnfinishedVerifiedTransaction() async throws {
        try AvailabilityChecks.unfinishedTransactionsWithSKTestWorkOrSkipTest(includingTVOS: true)

        let transaction1 = try await self.createTransactionInTestSession(productID: Self.product1, finished: false)
        let transaction2 = try await self.createTransactionInTestSession(productID: Self.product2, finished: false)
        let transactionIdentifiers = [String(transaction1.id), String(transaction2.id)]
        if #available(iOS 27.0, tvOS 27.0, watchOS 27.0, macOS 27.0, *) {
            try await self.waitUntilUnfinishedTransactions(
                matching: { transactions in
                    let unfinishedIdentifiers = Set(
                        transactions.map { String($0.underlyingTransaction.id) }
                    )
                    return Set(transactionIdentifiers).isSubset(of: unfinishedIdentifiers)
                },
                description: "Fixture purchases did not appear in StoreKit's unfinished queue"
            )
        }

        let result = await self.fetcher.unfinishedVerifiedTransactions
        expect(result).to(haveCount(2))
        expect(result.map(\.transactionIdentifier)).to(contain(transactionIdentifiers))
    }

    func testFiltersOutFinishedTransaction() async throws {
        let finishedTransaction = try await self.createTransaction(productID: Self.product1, finished: false)
        // On iOS 17, finish() can be lost if purchase() returns before the transaction enters this queue.
        try await self.waitUntilUnfinishedTransactions(condition: { $0 == 1 })
        try await XCTUnwrap(finishedTransaction.sk2Transaction).finish()
        let transaction = try await self.createTransaction(productID: Self.product2, finished: false)

        // On iOS 27, finish() is eventually consistent. This also waits for the second transaction to appear.
        try await self.waitUntilUnfinishedTransactions(condition: { $0 == 1 })

        let result = await self.fetcher.unfinishedVerifiedTransactions
        expect(result) == [transaction]
    }

    // MARK: - hasPendingConsumablePurchase

    func testHasNoPendingConsumablePurchase() async throws {
        let result = await self.fetcher.hasPendingConsumablePurchase
        expect(result) == false
    }

    func testHasNoPendingConsumablePurchaseWithNormalProduct() async throws {
        _ = try await self.createTransaction(finished: false)

        let result = await self.fetcher.hasPendingConsumablePurchase
        expect(result) == false
    }

    func testHasNoPendingConsumablePurchaseWithFinishedConsumable() async throws {
        _ = try await self.createTransactionInTestSession(productID: Self.consumableProductId, finished: true)

        let result = await self.fetcher.hasPendingConsumablePurchase
        expect(result) == false
    }

    func testHasPendingConsumablePurchase() async throws {
        _ = try await self.createTransaction(productID: Self.consumableProductId, finished: false)

        let result = await self.fetcher.hasPendingConsumablePurchase
        expect(result) == true
    }

    // MARK: - firstVerifiedAutoRenewableTransaction

    func testHasFirstVerifiedAutoRenewableTransaction() async throws {
        let transaction = try await self.createTransaction(finished: true)
        let result = await self.fetcher.firstVerifiedAutoRenewableTransaction
        expect(result) == transaction
    }

    func testDoesNotHaveFirstVerifiedAutoRenewableTransaction() async throws {
        let result = await self.fetcher.firstVerifiedAutoRenewableTransaction
        expect(result) == nil
    }

    func testFirstVerifiedAutoRenewableTransactionDoesNotIncludeFinishedConsumableTransaction() async throws {
        _ = try await self.createTransaction(productID: Self.consumableProductId, finished: true)
        let result = await self.fetcher.firstVerifiedAutoRenewableTransaction
        expect(result) == nil
    }

    func testHasVerifiedAutoRenewableTransactionDoesNotIncludeUnfinishedConsumableTransaction() async throws {
        _ = try await self.createTransaction(productID: Self.consumableProductId, finished: false)
        let result = await self.fetcher.firstVerifiedAutoRenewableTransaction
        expect(result) == nil
    }

    // MARK: - firstVerifiedTransaction

    func testHasFirstVerifiedTransaction() async throws {
        let transaction = try await self.createTransaction(finished: true)
        let result = await self.fetcher.firstVerifiedTransaction
        expect(result) == transaction
    }

    func testDoesNotHaveFirstVerifiedTransaction() async throws {
        let result = await self.fetcher.firstVerifiedTransaction
        expect(result) == nil
    }

    func testFirstVerifiedTransactionDoesNotIncludeFinishedConsumableTransaction() async throws {
        _ = try await self.createTransactionInTestSession(productID: Self.consumableProductId, finished: true)
        let result = await self.fetcher.firstVerifiedTransaction
        expect(result) == nil
    }

    func testHasVerifiedTransactionIncludesUnfinishedConsumableTransaction() async throws {
        let transaction = try await self.createTransaction(productID: Self.consumableProductId,
                                                           finished: false)
        let result = await self.fetcher.firstVerifiedTransaction
        expect(result) == transaction
    }

    // MARK: - originalTransactionIDForActiveSubscription

    func testOriginalTransactionIDForActiveSubscriptionIsNilWithNoTransactions() async throws {
        let result = await self.fetcher.originalTransactionIDForActiveSubscription(inGroup: Self.product1GroupID)
        expect(result).to(beNil())
    }

    func testOriginalTransactionIDForActiveSubscriptionReturnsOriginalIDOfActiveSubscription() async throws {
        let transaction = try await self.createTransactionInTestSession(productID: Self.product1, finished: false)
        try await self.waitUntilCurrentEntitlementsContain([transaction])

        let result = await self.fetcher.originalTransactionIDForActiveSubscription(inGroup: Self.product1GroupID)
        expect(result) == transaction.originalID
    }

    func testOriginalTransactionIDForActiveSubscriptionReturnsOriginalIDAfterRenewal() async throws {
        let originalTransaction = try await self.createTransactionInTestSession(productID: Self.product1,
                                                                                finished: false)

        // Make sure the renewal transaction has a later purchase date than the original one.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try self.testSession.forceRenewalOfSubscription(productIdentifier: Self.product1)

        try await asyncWait(description: "Renewal transaction never became the current entitlement",
                            timeout: .seconds(10)) {
            await StoreKit.Transaction.currentEntitlements.contains {
                $0.underlyingTransaction.id != originalTransaction.id
                && $0.underlyingTransaction.productID == Self.product1
            }
        }

        let result = await self.fetcher.originalTransactionIDForActiveSubscription(inGroup: Self.product1GroupID)
        expect(result) == originalTransaction.id
    }

    func testOriginalTransactionIDForActiveSubscriptionIsNilForSubscriptionInADifferentGroup() async throws {
        let transaction = try await self.createTransactionInTestSession(productID: Self.product2, finished: false)
        try await self.waitUntilCurrentEntitlementsContain([transaction])

        let result = await self.fetcher.originalTransactionIDForActiveSubscription(inGroup: Self.product1GroupID)
        expect(result).to(beNil())
    }

    func testOriginalTransactionIDForActiveSubscriptionReturnsIDForMatchingGroupOnly() async throws {
        let product1Transaction = try await self.createTransactionInTestSession(productID: Self.product1,
                                                                                finished: false)
        let product2Transaction = try await self.createTransactionInTestSession(productID: Self.product2,
                                                                                finished: false)
        try await self.waitUntilCurrentEntitlementsContain([product1Transaction, product2Transaction])

        let product1Result = await self.fetcher.originalTransactionIDForActiveSubscription(
            inGroup: Self.product1GroupID
        )
        let product2Result = await self.fetcher.originalTransactionIDForActiveSubscription(
            inGroup: Self.product2GroupID
        )

        expect(product1Result) == product1Transaction.originalID
        expect(product2Result) == product2Transaction.originalID
    }

    func testOriginalTransactionIDForActiveSubscriptionIsNilWithOnlyConsumablePurchase() async throws {
        _ = try await self.createTransaction(productID: Self.consumableProductId, finished: false)

        let result = await self.fetcher.originalTransactionIDForActiveSubscription(inGroup: Self.product1GroupID)
        expect(result).to(beNil())
    }

    // MARK: - receipt

    func testGeneratesReceipt() async throws {
        _ = try await self.createTransaction(productID: Self.product1,
                                             finished: false)
        let transaction = try await self.createTransaction(productID: Self.product2,
                                                           finished: false)
        let receipt = await self.fetcher.fetchReceipt(containing: transaction)
        expect(receipt.transactions).to(haveCount(2))
        expect(receipt.subscriptionStatusBySubscriptionGroupId).to(haveCount(2))
        expect(receipt.environment) == .xcode

        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            expect(receipt.bundleId) == Bundle.main.bundleIdentifier
            expect(receipt.originalApplicationVersion).notTo(beEmpty())
            expect(receipt.originalPurchaseDate).notTo(beNil())
        } else {
            // AppTransaction is not available on iOS 15
            expect(receipt.bundleId).to(beEmpty())
            expect(receipt.originalApplicationVersion).to(beNil())
            expect(receipt.originalPurchaseDate).to(beNil())

            self.logger.verifyMessageWasLogged(
                Strings.storeKit.sk2_app_transaction_unavailable,
                level: .warn
            )
        }
    }

    // MARK: - unverified transactions

    func testVerifiedTransactionHandlesUnverifiedTransactions() async throws {
        let transaction = try await self.simulateAnyPurchase()
        let error: StoreKit.VerificationResult<Transaction>.VerificationError = .invalidSignature
        let result: StoreKit.VerificationResult<Transaction> = .unverified(transaction.underlyingTransaction, error)

        expect(result.verifiedTransaction).to(beNil())

        self.logger.verifyMessageWasLogged(
            Strings.storeKit.sk2_unverified_transaction(identifier: String(result.underlyingTransaction.id), error),
            level: .warn
        )
    }

    func testVerifiedStoreTransactionHandlesUnverifiedTransactions() async throws {
        let transaction = try await self.simulateAnyPurchase()
        let error: StoreKit.VerificationResult<Transaction>.VerificationError = .invalidSignature
        let result: StoreKit.VerificationResult<Transaction> = .unverified(transaction.underlyingTransaction, error)

        expect(result.verifiedStoreTransaction).to(beNil())

        self.logger.verifyMessageWasLogged(
            Strings.storeKit.sk2_unverified_transaction(identifier: String(result.underlyingTransaction.id), error),
            level: .warn
        )
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    func testVerifiedAppTransactionHandlesUnverifiedTransactions() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let transaction = try await StoreKit.AppTransaction.shared
        let error: StoreKit.VerificationResult<AppTransaction>.VerificationError = .invalidSignature
        let result: StoreKit.VerificationResult<AppTransaction> = .unverified(transaction.unsafePayloadValue, error)

        expect(result.verifiedAppTransaction).to(beNil())

        self.logger.verifyMessageWasLogged(
            Strings.storeKit.sk2_unverified_transaction(identifier: transaction.unsafePayloadValue.bundleID, error),
            level: .warn
        )
    }

}

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
private extension StoreKit2TransactionFetcherTests {

    func createTransactionInTestSession(productID: String, finished: Bool) async throws -> StoreKit.Transaction {
        // Create fixtures through StoreKitTest: on iOS 27, Product.purchase() can leave transaction query state
        // inconsistent across consecutive purchases or after finishing a consumable. Keep the original
        // purchase fixtures on older OS versions, where buyProduct does not reliably leave purchases unfinished.
        // buyProduct(identifier:) was added in Xcode 15.
        #if compiler(>=5.9)
        if #available(iOS 27.0, tvOS 27.0, watchOS 27.0, macOS 27.0, *) {
            let transaction = try await self.testSession.buyProduct(identifier: productID)
            if finished {
                try await self.waitUntilUnfinishedTransactions(
                    matching: { $0.contains { $0.underlyingTransaction.id == transaction.id } },
                    description: "Fixture transaction did not appear in StoreKit's unfinished queue"
                )
                await transaction.finish()
                try await self.waitUntilUnfinishedTransactions(
                    matching: { !$0.contains { $0.underlyingTransaction.id == transaction.id } },
                    description: "Fixture transaction remained unfinished after finish()"
                )
            }
            return transaction
        }
        #endif
        let transaction = try await self.createTransaction(productID: productID, finished: finished)
        return try XCTUnwrap(transaction.sk2Transaction)
    }

    /// On iOS 27, `Transaction.currentEntitlements` can lag behind a StoreKitTest purchase.
    func waitUntilCurrentEntitlementsContain(_ transactions: [StoreKit.Transaction]) async throws {
        let transactionIDs = Set(transactions.map(\.id))

        try await asyncWait(description: "Fixture transactions did not appear in current entitlements",
                            timeout: .seconds(10)) {
            let entitlementIDs = await StoreKit.Transaction.currentEntitlements
                .extractValues()
                .map(\.underlyingTransaction.id)
            return transactionIDs.isSubset(of: entitlementIDs)
        }
    }

    static let product1 = "com.revenuecat.monthly_4.99.1_week_intro"
    static let product2 = "com.revenuecat.annual_39.99_no_trial"

    // Subscription group IDs from `UnitTestsConfiguration.storekit`.
    static let product1GroupID = "7096FF06"
    static let product2GroupID = "4BB746BD"

}

// MARK: - originalTransactionIDForPurchasedSubscription

/// SKTest can't create Family Sharing or assigned transactions, so ownership filtering is tested
/// against `SubscriptionEntitlement` values directly.
class PurchasedSubscriptionLookupTests: TestCase {

    private typealias Entitlement = StoreKit2TransactionFetcher.SubscriptionEntitlement

    private static let groupID = "group"
    private static let otherGroupID = "other_group"

    func testReturnsNilWithNoEntitlements() async {
        let originalID = await self.originalID(entitlements: [])

        expect(originalID).to(beNil())
    }

    func testReturnsOriginalIDOfPurchasedSubscriptionInGroup() async {
        let entitlements = [Entitlement(subscriptionGroupID: Self.groupID, originalID: 1, ownershipType: .purchased)]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID) == 1
    }

    func testReturnsNilForFamilySharedSubscription() async {
        let entitlements = [
            Entitlement(subscriptionGroupID: Self.groupID, originalID: 1, ownershipType: .familyShared)
        ]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID).to(beNil())
    }

    func testReturnsNilForAssignedSubscription() async {
        let entitlements = [Entitlement(subscriptionGroupID: Self.groupID, originalID: 1, ownershipType: .assigned)]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID).to(beNil())
    }

    func testReturnsNilForUnknownOwnershipType() async {
        let entitlements = [Entitlement(subscriptionGroupID: Self.groupID, originalID: 1, ownershipType: .unknown)]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID).to(beNil())
    }

    func testSkipsNonPurchasedSubscriptionsInGroup() async {
        let entitlements = [
            Entitlement(subscriptionGroupID: Self.groupID, originalID: 1, ownershipType: .assigned),
            Entitlement(subscriptionGroupID: Self.groupID, originalID: 2, ownershipType: .familyShared),
            Entitlement(subscriptionGroupID: Self.groupID, originalID: 3, ownershipType: .purchased)
        ]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID) == 3
    }

    func testIgnoresPurchasedSubscriptionInOtherGroup() async {
        let entitlements = [
            Entitlement(subscriptionGroupID: Self.otherGroupID, originalID: 1, ownershipType: .purchased),
            Entitlement(subscriptionGroupID: Self.groupID, originalID: 2, ownershipType: .assigned)
        ]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID).to(beNil())
    }

    func testIgnoresEntitlementsWithoutSubscriptionGroup() async {
        let entitlements = [Entitlement(subscriptionGroupID: nil, originalID: 1, ownershipType: .purchased)]

        let originalID = await self.originalID(entitlements: entitlements)

        expect(originalID).to(beNil())
    }

    private func originalID(entitlements: [Entitlement]) async -> UInt64? {
        let stream = AsyncStream<Entitlement> { continuation in
            entitlements.forEach { continuation.yield($0) }
            continuation.finish()
        }

        return await StoreKit2TransactionFetcher.originalTransactionIDForPurchasedSubscription(
            inGroup: Self.groupID,
            entitlements: stream
        )
    }

}
