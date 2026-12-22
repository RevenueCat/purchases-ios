//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockStoreKit2TransactionFetcher.swift
//
//  Created by Nacho Soto on 5/23/23.

import Foundation
@testable import RevenueCat

final class MockStoreKit2TransactionFetcher: StoreKit2TransactionFetcherType {

    private let _stubbedUnfinishedTransactions: Atomic<[StoreTransaction]> = .init([])
    private let _stubbedFirstVerifiedTransaction: Atomic<StoreTransaction?> = .init(nil)
    private let _stubbedOldestVerifiedTransaction: Atomic<StoreTransaction?> = .init(nil)
    private let _stubbedFirstVerifiedAutoRenewableTransaction: Atomic<StoreTransaction?> = .init(nil)
    private let _stubbedHasPendingConsumablePurchase: Atomic<Bool> = false
    private let _stubbedReceipt: Atomic<StoreKit2Receipt?> = .init(nil)
    private let _stubbedAppTransactionJWS: Atomic<String?> = .init(nil)

    var stubbedUnfinishedTransactions: [StoreTransaction] {
        get { return self._stubbedUnfinishedTransactions.value }
        set { self._stubbedUnfinishedTransactions.set(newValue) }
    }

    var stubbedFirstVerifiedTransaction: StoreTransaction? {
        get { return self._stubbedFirstVerifiedTransaction.value }
        set { self._stubbedFirstVerifiedTransaction.set(newValue) }
    }

    var stubbedOldestVerifiedTransaction: StoreTransaction? {
        get { return self._stubbedOldestVerifiedTransaction.value }
        set { self._stubbedOldestVerifiedTransaction.set(newValue) }
    }

    var stubbedReceipt: StoreKit2Receipt? {
        get { return self._stubbedReceipt.value }
        set { self._stubbedReceipt.set(newValue) }
    }

    var stubbedFirstVerifiedAutoRenewableTransaction: StoreTransaction? {
        get { return self._stubbedFirstVerifiedAutoRenewableTransaction.value }
        set { self._stubbedFirstVerifiedAutoRenewableTransaction.set(newValue) }
    }

    var stubbedAppTransactionJWS: String? {
        get { return self._stubbedAppTransactionJWS.value }
        set { self._stubbedAppTransactionJWS.set(newValue) }
    }

    let invokedUnfinishedVerifiedTransactions = Atomic<Bool>(false)
    let invokedUnfinishedVerifiedTransactionsCount = Atomic<Int>(0)

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var unfinishedVerifiedTransactions: [StoreTransaction] {
        get async {
            self.invokedUnfinishedVerifiedTransactions.set(true)
            self.invokedUnfinishedVerifiedTransactionsCount.modify { $0 += 1 }
            return self.stubbedUnfinishedTransactions
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func fetchReceipt(containing transaction: StoreTransactionType) async -> StoreKit2Receipt {
        return self.stubbedReceipt!
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedTransaction: RevenueCat.StoreTransaction? {
        get async {
            self.stubbedFirstVerifiedTransaction
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var oldestVerifiedTransaction: RevenueCat.StoreTransaction? {
        get async {
            self.stubbedOldestVerifiedTransaction
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedAutoRenewableTransaction: RevenueCat.StoreTransaction? {
        get async {
            self.stubbedFirstVerifiedAutoRenewableTransaction
        }
    }

    private let _stubbedOriginalTransactionIDForActiveSubscription: Atomic<UInt64?> = .init(nil)
    var stubbedOriginalTransactionIDForActiveSubscription: UInt64? {
        get { return self._stubbedOriginalTransactionIDForActiveSubscription.value }
        set { self._stubbedOriginalTransactionIDForActiveSubscription.set(newValue) }
    }

    let invokedOriginalTransactionIDForActiveSubscriptionGroupIDs = Atomic<[String]>([])

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func originalTransactionIDForActiveSubscription(inGroup subscriptionGroupID: String) async -> UInt64? {
        self.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.modify { $0.append(subscriptionGroupID) }
        return self.stubbedOriginalTransactionIDForActiveSubscription
    }

    let appTransactionJWSCalled = Atomic<Bool>(false)
    var appTransactionJWS: String? {
        get async {
            self.appTransactionJWSCalled.set(true)
            return self.stubbedAppTransactionJWS
        }
    }

    func appTransactionJWS(_ completion: @escaping (String?) -> Void) {
        self.appTransactionJWSCalled.set(true)
        completion(self.stubbedAppTransactionJWS)
    }

    // MARK: -

    var stubbedHasPendingConsumablePurchase: Bool {
        get { return self._stubbedHasPendingConsumablePurchase.value }
        set { self._stubbedHasPendingConsumablePurchase.set(newValue) }
    }

    var hasPendingConsumablePurchase: Bool {
        return self.stubbedHasPendingConsumablePurchase
    }

}
