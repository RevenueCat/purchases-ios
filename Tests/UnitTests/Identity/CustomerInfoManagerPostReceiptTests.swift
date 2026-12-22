//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CustomerInfoManagerFetchInfoAndPostReceiptTests.swift
//
//  Created by Nacho Soto on 5/24/23.

import Foundation
import Nimble
import XCTest

@testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class CustomerInfoManagerPostReceiptTests: BaseCustomerInfoManagerTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
    }

    func testDoesNotTryToPostUnfinishedTransactionIfNoneExist() async throws {
        self.mockTransationFetcher.stubbedUnfinishedTransactions = []
        self.mockBackend.stubbedGetCustomerInfoResult = .success(self.mockCustomerInfo)

        let result = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                                  isAppBackgrounded: false)
        expect(result) === self.mockCustomerInfo

        expect(self.mockBackend.invokedGetSubscriberDataCount) == 1
        expect(self.mockBackend.invokedGetSubscriberDataParameters?.isAppBackgrounded) == false
        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == false
    }

    func testReturnsFailureWhenBothPostingReceiptAndFetchingCustomerInfoFail() async throws {
        self.mockTransationFetcher.stubbedUnfinishedTransactions = [Self.createTransaction()]
        self.mockTransactionPoster.stubbedHandlePurchasedTransactionResult.value = .failure(
            .networkError(.serverDown())
        )
        self.mockBackend.stubbedGetCustomerInfoResult = .failure(.networkError(.serverDown()))

        do {
            _ = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                             isAppBackgrounded: false)
            fail("Expected error")
        } catch let BackendError.networkError(networkError) {
            expect(networkError.isServerDown) == true

            expect(self.mockBackend.invokedGetSubscriberData) == true
            expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true
        } catch {
            fail("Unexpected error: \(error)")
        }
    }

    func testFallsBackToGetCustomerInfoWhenPostingReceiptFails() async throws {
        self.mockTransationFetcher.stubbedUnfinishedTransactions = [Self.createTransaction()]
        self.mockTransactionPoster.stubbedHandlePurchasedTransactionResult.value = .failure(
            .networkError(.serverDown())
        )
        self.mockBackend.stubbedGetCustomerInfoResult = .success(self.mockCustomerInfo)

        let info = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                                isAppBackgrounded: false)
        expect(info) === self.mockCustomerInfo

        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true
        expect(self.mockBackend.invokedGetSubscriberData) == true
    }

    func testFallsBackToGetCustomerInfoWhenFirstOfMultipleUnfinishedTransactionPostsFails() async throws {
        let transactions = [
            Self.createTransaction(),
            Self.createTransaction(),
            Self.createTransaction()
        ]

        self.mockTransationFetcher.stubbedUnfinishedTransactions = transactions
        // First transaction (posted synchronously, its result drives the caller's result) fails.
        // The other two (posted in a `Task.detached`, fire-and-forget) succeed.
        self.mockTransactionPoster.resultsByTransactionID.value = [
            transactions[0].transactionIdentifier: .failure(.networkError(.serverDown())),
            transactions[1].transactionIdentifier: .success(self.mockCustomerInfo),
            transactions[2].transactionIdentifier: .success(self.mockCustomerInfo)
        ]
        self.mockBackend.stubbedGetCustomerInfoResult = .success(self.mockCustomerInfo)

        let info = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                                isAppBackgrounded: false)
        expect(info) === self.mockCustomerInfo

        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true
        expect(self.mockBackend.invokedGetSubscriberData) == true

        try await asyncWait(
            description: "All unfinished transactions should be posted, including the two in the background"
        ) { [poster = self.mockTransactionPoster!] in
            poster.allHandledTransactions == Set(transactions)
        }
    }

    func testPostsSingleTransaction() async throws {
        let transaction = Self.createTransaction()

        self.mockTransationFetcher.stubbedUnfinishedTransactions = [transaction]
        self.mockTransactionPoster.stubbedHandlePurchasedTransactionResult.value = .success(self.mockCustomerInfo)

        let info = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                                isAppBackgrounded: false)
        expect(info) === self.mockCustomerInfo

        expect(self.mockBackend.invokedGetSubscriberData) == false
        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true

        let parameters = try XCTUnwrap(self.mockTransactionPoster.invokedHandlePurchasedTransactionParameters.value)

        expect(parameters.transaction as? StoreTransaction) === transaction
        expect(parameters.currentUserID) == Self.userID
        expect(parameters.data.presentedOfferingContext?.offeringIdentifier).to(beNil())
        expect(parameters.data.unsyncedAttributes).to(beEmpty())
        expect(parameters.postReceiptSource.isRestore) == false
        expect(parameters.postReceiptSource.initiationSource) == .queue
    }

    func testPostsFirstTransaction() async throws {
        let transactionToPost = Self.createTransaction()
        let transactions = [
            transactionToPost,
            Self.createTransaction(),
            Self.createTransaction()
        ]

        self.mockTransationFetcher.stubbedUnfinishedTransactions = transactions
        self.mockTransactionPoster.stubbedHandlePurchasedTransactionResult.value = .success(self.mockCustomerInfo)

        _ = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                         isAppBackgrounded: false)
        expect(self.mockBackend.invokedGetSubscriberData) == false
        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true
        // The first transaction is posted synchronously.
        // The rest are posted in the background.
        expect(self.mockTransactionPoster.invokedHandlePurchasedTransactionCount.value) >= 1

        expect(self.mockTransactionPoster.allHandledTransactions).to(contain(transactionToPost))

        self.logger.verifyMessageWasLogged(
            Strings.customerInfo.posting_transactions_in_lieu_of_fetching_customerinfo(transactions),
            level: .debug
        )

        try await asyncWait(
            description: "The rest of transactions should be posted asynchronously"
        ) { [poster = self.mockTransactionPoster!] in
            poster.allHandledTransactions == Set(transactions)
        }
    }

    func testUnfinishedTransactionPostsPreserveCallerPriority() async throws {
        let transactions = [Self.createTransaction(), Self.createTransaction(), Self.createTransaction()]
        self.mockTransationFetcher.stubbedUnfinishedTransactions = transactions
        self.mockTransactionPoster.stubbedHandlePurchasedTransactionResult.value = .success(self.mockCustomerInfo)

        let manager = try XCTUnwrap(self.customerInfoManager)
        _ = try await Task.detached(priority: .high) {
            try await manager.fetchAndCacheCustomerInfo(appUserID: Self.userID, isAppBackgrounded: false)
        }.value

        try await asyncWait { [poster = self.mockTransactionPoster!] in
            poster.allHandledTransactions == Set(transactions)
        }

        expect(self.mockTransactionPoster.invokedHandlePurchasedTransactionPriorities.value)
            == Array(repeating: TaskPriority.high, count: transactions.count)
    }

    func testPostingAllTransactionsReturnsFirstResult() async throws {
        let otherMockCustomerInfo = try CustomerInfo(data: [
            "request_date": "2024-12-21T02:40:36Z",
            "subscriber": [
                "original_app_user_id": "other user",
                "first_seen": "2019-06-17T16:05:33Z",
                "subscriptions": [:] as [String: Any],
                "other_purchases": [:] as [String: Any],
                "original_application_version": NSNull()
            ]  as [String: Any]
        ])

        let transactions = [
            Self.createTransaction(),
            Self.createTransaction(),
            Self.createTransaction()
        ]

        self.mockTransationFetcher.stubbedUnfinishedTransactions = transactions
        self.mockTransactionPoster.resultsByTransactionID.value = [
            transactions[0].transactionIdentifier: .success(otherMockCustomerInfo),
            transactions[1].transactionIdentifier: .success(self.mockCustomerInfo),
            transactions[2].transactionIdentifier: .failure(.networkError(.serverDown()))
        ]

        let result = try await self.customerInfoManager.fetchAndCacheCustomerInfo(appUserID: Self.userID,
                                                                                  isAppBackgrounded: false)
        expect(result) === otherMockCustomerInfo

        expect(self.mockBackend.invokedGetSubscriberData) == false
        expect(self.mockTransactionPoster.invokedHandlePurchasedTransaction.value) == true

        self.logger.verifyMessageWasLogged(
            Strings.customerInfo.posting_transactions_in_lieu_of_fetching_customerinfo(transactions),
            level: .debug
        )

        try await asyncWait { [poster = self.mockTransactionPoster!] in
            poster.allHandledTransactions == Set(transactions)
        }
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension CustomerInfoManagerPostReceiptTests {

    static func createTransaction() -> StoreTransaction {
        return .init(sk1Transaction: MockTransaction())
    }

    static let userID: String = "user"

}
