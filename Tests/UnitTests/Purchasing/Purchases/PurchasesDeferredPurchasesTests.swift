//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesDeferredPurchasesTests.swift
//
//  Created by Nacho Soto on 5/31/22.

import Nimble
import StoreKit
import XCTest

@testable import RevenueCat

class PurchaseDeferredPurchasesTests: BasePurchasesTests {

    private var storeKit1WrapperDelegate: StoreKit1WrapperDelegate {
        get throws {
            return try XCTUnwrap(self.storeKit1Wrapper.delegate)
        }
    }

    private var product: MockSK1Product!

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.setupPurchases()

        self.product = MockSK1Product(mockProductIdentifier: "mock_product")
    }

    func testDeferBlockMakesPayment() throws {
        let payment = SKPayment(product: self.product)

        _ = try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper,
                                                               shouldAddStorePayment: payment,
                                                               for: self.product)

        expect(self.purchasesDelegate.makeDeferredPurchase).toNot(beNil())
        expect(self.storeKit1Wrapper.payment).to(beNil())

        let makeDeferredPurchase = try XCTUnwrap(purchasesDelegate.makeDeferredPurchase)

        makeDeferredPurchase { (_, _, _, _) in }

        expect(self.storeKit1Wrapper.payment) === payment
    }

    func testDeferBlockCallsCompletionBlockAfterPurchaseCompletes() throws {
        let payment = SKPayment(product: self.product)

        _ = try self.storeKit1WrapperDelegate.storeKit1Wrapper(storeKit1Wrapper,
                                                               shouldAddStorePayment: payment,
                                                               for: self.product)

        expect(self.purchasesDelegate.makeDeferredPurchase).toNot(beNil())
        expect(self.storeKit1Wrapper.payment).to(beNil())

        let completionCalled: Atomic<Bool> = false

        let makeDeferredPurchase = try XCTUnwrap(self.purchasesDelegate.makeDeferredPurchase)

        makeDeferredPurchase { (_, _, _, _) in
            completionCalled.set(true)
        }

        let transaction = MockTransaction()
        transaction.mockPayment = self.storeKit1Wrapper.payment!
        transaction.mockState = SKPaymentTransactionState.purchased
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        expect(self.storeKit1Wrapper.payment) === payment
        expect(completionCalled.value).toEventually(beTrue())
    }

    func testCallsShouldAddPromoPaymentDelegateMethod() throws {
        let payment = SKMutablePayment()
        payment.productIdentifier = "test"

        _ = try self.storeKit1WrapperDelegate.storeKit1Wrapper(storeKit1Wrapper,
                                                               shouldAddStorePayment: payment,
                                                               for: self.product)

        expect(self.purchasesDelegate.promoProduct) == StoreProduct(sk1Product: self.product)
    }

    func testShouldAddStorePaymentReturnsFalseForNilProductIdentifier() throws {
        let payment = SKMutablePayment()
        payment.productIdentifier = ""

        let result = try self.storeKit1WrapperDelegate.storeKit1Wrapper(storeKit1Wrapper,
                                                                        shouldAddStorePayment: payment,
                                                                        for: self.product)

        expect(result) == false
        expect(self.purchasesDelegate.promoProduct).to(beNil())
    }

    func testPromoPaymentDelegateMethodMakesRightCalls() throws {
        let payment = SKPayment(product: self.product)

        _ = try self.storeKit1WrapperDelegate.storeKit1Wrapper(storeKit1Wrapper,
                                                               shouldAddStorePayment: payment,
                                                               for: self.product)

        let transaction = MockTransaction()
        transaction.mockPayment = payment

        transaction.mockState = .purchasing
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        transaction.mockState = .purchased
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        expect(self.backend.postReceiptDataCalled) == true
        expect(self.backend.postedProductID) == self.product.productIdentifier
        expect(self.backend.postedPrice) == self.product.price as Decimal
    }

    func testPromoPaymentDelegateMethodCachesProduct() throws {
        let payment = SKPayment(product: product)

        _ = try self.storeKit1WrapperDelegate.storeKit1Wrapper(storeKit1Wrapper,
                                                               shouldAddStorePayment: payment,
                                                               for: self.product)

        let transaction = MockTransaction()
        transaction.mockPayment = payment

        transaction.mockState = .purchasing
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        transaction.mockState = .purchased
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        expect(self.mockProductsManager.invokedCacheProduct) == true
        expect(self.mockProductsManager.invokedCacheProductParameter.map(StoreProduct.from(product:)))
        == StoreProduct(sk1Product: self.product)
    }

    @MainActor
    func testPurchasingUpdateProcessedAfterPurchasePostsReceiptOnlyOnce() throws {
        self.backend.postReceiptResult = .success(.emptyInfo)
        var completed = false
        self.purchases.purchase(product: StoreProduct(sk1Product: self.product)) { _, _, error, _ in
            XCTAssertNil(error)
            completed = true
        }

        let queue = MockPaymentQueue()
        let wrapper = StoreKit1Wrapper(paymentQueue: queue,
                                       operationDispatcher: self.mockOperationDispatcher,
                                       observerMode: false,
                                       diagnosticsTracker: nil)
        wrapper.delegate = try self.storeKit1WrapperDelegate
        let transaction = MockTransaction()
        transaction.mockPayment = try XCTUnwrap(self.storeKit1Wrapper.payment)

        // StoreKit can mutate the same object before the worker processes either update.
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = true
        transaction.mockState = .purchasing
        wrapper.paymentQueue(queue, updatedTransactions: [transaction])
        transaction.mockState = .purchased
        wrapper.paymentQueue(queue, updatedTransactions: [transaction])
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = false
        self.mockOperationDispatcher.shouldHoldDispatchOnMainActorBlocks = true
        self.mockOperationDispatcher.performHeldWorkerThreadBlocks()

        self.mockOperationDispatcher.drainHeldMainActorBlocks()
        XCTAssertTrue(completed)
        XCTAssertEqual(self.backend.postReceiptDataCallCount, 1)
    }

    @MainActor
    func testDeferredUpdateImmediatelyFollowedByPurchasePostsAndFinishesWithoutCompletingTwice() throws {
        self.backend.postReceiptResult = .success(.emptyInfo)
        var completionErrorCodes: [Int?] = []
        self.purchases.purchase(product: StoreProduct(sk1Product: self.product)) { _, _, error, _ in
            completionErrorCodes.append((error as NSError?)?.code)
        }

        let transaction = StateChangingMockTransaction()
        transaction.initialState = .deferred
        transaction.mockPayment = try XCTUnwrap(self.storeKit1Wrapper.payment)
        let delegate = try self.storeKit1WrapperDelegate

        // Deliver approval before the app receives the deferred completion.
        self.mockOperationDispatcher.shouldHoldDispatchOnMainActorBlocks = true
        delegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)
        expect(self.backend.postReceiptDataCalled) == false
        expect(self.storeKit1Wrapper.finishCalled) == false

        transaction.mockTransactionIdentifier = "approved_transaction_id"
        delegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)
        self.mockOperationDispatcher.drainHeldMainActorBlocks()

        expect(self.storeKit1Wrapper.finishProductIdentifier) == self.product.productIdentifier
        expect(self.backend.postedAssociatedTransactionIds) == ["approved_transaction_id"]
        expect(self.backend.postedInitiationSource) == .queue
        expect(completionErrorCodes) == [ErrorCode.paymentPendingError.rawValue]
    }

    @MainActor
    func testConsecutivePurchasedUpdatesForSameTransactionCompletePurchaseOnlyOnce() throws {
        self.backend.postReceiptResult = .success(.emptyInfo)
        var completedTransactionIDs: [String?] = []
        self.purchases.purchase(product: StoreProduct(sk1Product: self.product)) { transaction, _, error, cancelled in
            expect(error).to(beNil())
            expect(cancelled) == false
            completedTransactionIDs.append(transaction?.transactionIdentifier)
        }

        let transaction = MockTransaction()
        transaction.mockPayment = try XCTUnwrap(self.storeKit1Wrapper.payment)
        transaction.mockState = .purchased
        transaction.mockTransactionIdentifier = "purchased_transaction_id"
        let delegate = try self.storeKit1WrapperDelegate

        // Both updates see the same purchase callback before either receipt result is handled.
        self.mockOperationDispatcher.shouldHoldDispatchOnMainActorBlocks = true
        delegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)
        delegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)
        expect(completedTransactionIDs).to(beEmpty())

        self.mockOperationDispatcher.drainHeldMainActorBlocks()

        expect(completedTransactionIDs) == ["purchased_transaction_id"]
    }

    func testPurchasingUpdateThatBecomesPurchasedDoesNotPostTransactionWithGeneratedIdentifier() throws {
        self.storeKit1Wrapper.mockCallUpdatedTransactionInstantly = false

        let completedTransactionID: Atomic<String?> = nil
        let completionCalled: Atomic<Bool> = false

        self.purchases.purchase(product: StoreProduct(sk1Product: self.product)) { transaction, _, _, _ in
            completedTransactionID.set(transaction?.transactionIdentifier)
            completionCalled.set(true)
        }

        let payment = try XCTUnwrap(self.storeKit1Wrapper.payment)

        let transaction = StateChangingMockTransaction()
        transaction.mockPayment = payment
        transaction.mockTransactionIdentifier = "real_transaction_id"

        // The state reads `.purchasing` first, and `.purchased` afterwards (as StoreKit can do).
        // The update must be handled as `.purchasing`, so nothing may be posted or finished.
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        expect(self.backend.postReceiptDataCalled) == false
        expect(self.storeKit1Wrapper.finishCalled) == false
        expect(completionCalled.value) == false

        // Now the transaction is really purchased and has its identifier.
        try self.storeKit1WrapperDelegate.storeKit1Wrapper(self.storeKit1Wrapper, updatedTransaction: transaction)

        expect(completionCalled.value).toEventually(beTrue())
        expect(completedTransactionID.value) == "real_transaction_id"
        expect(self.backend.postReceiptDataCalled) == true
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class PurchaseDeferredPurchasesSK2Tests: BasePurchasesTests {

    private var paymentQueueWrapperDelegate: PaymentQueueWrapperDelegate {
        get throws {
            return try XCTUnwrap(self.mockPaymentQueueWrapper.delegate)
        }
    }
    private var product: MockSK1Product!

    override var storeKitVersion: StoreKitVersion { .storeKit2 }

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        self.setupPurchases()

        self.product = MockSK1Product(mockProductIdentifier: "mock_product")
    }

    func testDeferBlockMakesPayment() async throws {
        let payment = SKPayment(product: self.product)

        _ = try self.paymentQueueWrapperDelegate.paymentQueueWrapper(
            self.mockPaymentQueueWrapper,
            shouldAddStorePayment: payment,
            for: self.product
        )

        await expect(self.purchasesDelegate.makeDeferredPurchase).toEventuallyNot(beNil(), timeout: .seconds(2))

        expect(self.purchasesDelegate.promoProduct) == StoreProduct(sk1Product: self.product)
        expect(self.purchasesDelegate.makeDeferredPurchase).toNot(beNil())
    }
}

/// Returns the initial state on the first read and `.purchased` afterwards.
private final class StateChangingMockTransaction: SKPaymentTransaction, @unchecked Sendable {

    var mockPayment: SKPayment?
    override var payment: SKPayment { self.mockPayment ?? super.payment }

    var initialState: SKPaymentTransactionState = .purchasing
    private let reads: Atomic<Int> = .init(0)
    override var transactionState: SKPaymentTransactionState {
        self.reads.increment() == 1 ? self.initialState : .purchased
    }

    var mockTransactionIdentifier: String?
    override var transactionIdentifier: String? { self.mockTransactionIdentifier }

}
