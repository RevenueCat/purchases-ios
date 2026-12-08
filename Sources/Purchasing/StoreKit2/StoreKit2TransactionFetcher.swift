//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StoreKit2TransactionFetcher.swift
//
//  Created by Nacho Soto on 5/24/23.

import Foundation
import StoreKit

// swiftlint:disable file_length

protocol StoreKit2TransactionFetcherType: Sendable {

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var unfinishedVerifiedTransactions: [StoreTransaction] { get async }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func fetchReceipt(containing transaction: StoreTransactionType) async -> StoreKit2Receipt

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var hasPendingConsumablePurchase: Bool { get async }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedAutoRenewableTransaction: StoreTransaction? { get async }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedTransaction: StoreTransaction? { get async }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var oldestVerifiedTransaction: StoreTransaction? { get async }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func originalTransactionIDForActiveSubscription(inGroup subscriptionGroupID: String) async -> UInt64?

    var appTransactionJWS: String? { get async }

    func appTransactionJWS(_ completionHandler: @escaping (String?) -> Void)

}

final class StoreKit2TransactionFetcher: StoreKit2TransactionFetcherType {

    private let diagnosticsTracker: DiagnosticsTrackerType?

    init(diagnosticsTracker: DiagnosticsTrackerType?) {
        self.diagnosticsTracker = diagnosticsTracker
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var unfinishedVerifiedTransactions: [StoreTransaction] {
        get async {
            return await StoreKit.Transaction
                .unfinished
                .compactMap { $0.verifiedStoreTransaction }
                .extractValues()
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var hasPendingConsumablePurchase: Bool {
        get async {
            return await StoreKit.Transaction
                .unfinished
                .compactMap { $0.verifiedTransaction }
                .map(\.productType)
                .map { StoreProduct.ProductType($0) }
                .contains {  $0.productCategory == .nonSubscription }
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedAutoRenewableTransaction: StoreTransaction? {
        get async {
            await StoreKit.Transaction.all
                .compactMap { $0.verifiedStoreTransaction }
                .filter { $0.sk2Transaction?.productType == .autoRenewable }
                .first { _ in true }
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var firstVerifiedTransaction: StoreTransaction? {
        get async {
            await StoreKit.Transaction.all
                .compactMap { $0.verifiedStoreTransaction }
                .first { _ in true }
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var oldestVerifiedTransaction: StoreTransaction? {
        get async {
            await StoreKit.Transaction.all
                .compactMap { $0.verifiedStoreTransaction }
                .extractValues()
                // `Transaction.all` does not document iteration order.
                // Although it appears to return newest-first in testing, we sort by `purchaseDate` here
                // so `.first` is reliably the oldest transaction even if the order changes in a future OS version.
                .sorted(by: { $0.purchaseDate < $1.purchaseDate })
                .first
        }
    }

    /// Returns the original transaction ID of the active subscription the customer purchased in the given
    /// subscription group, or `nil` if the customer has no verified, active subscription that they purchased
    /// themselves in that group.
    ///
    /// Subscriptions the customer has access to through Family Sharing or an assigned seat are ignored,
    /// since only the purchaser can manage them.
    ///
    /// The original transaction ID stays the same across renewals and across upgrades, downgrades, and
    /// crossgrades within a subscription group.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func originalTransactionIDForActiveSubscription(inGroup subscriptionGroupID: String) async -> UInt64? {
        let entitlements = StoreKit.Transaction.currentEntitlements
            .compactMap { $0.verifiedTransaction }
            .map { SubscriptionEntitlement($0) }

        return await Self.originalTransactionIDForPurchasedSubscription(
            inGroup: subscriptionGroupID,
            entitlements: entitlements
        )
    }

    /// Returns an `StoreKit2Receipt` making sure `transaction` is contained in it.
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func fetchReceipt(containing transaction: StoreTransactionType) async -> StoreKit2Receipt {
        async let transactions = verifiedTransactions(containing: transaction)
        async let subscriptionStatuses = subscriptionStatusBySubscriptionGroupId
        async let appTransaction = appTransaction

        return await .init(
            environment: .xcode,
            subscriptionStatusBySubscriptionGroupId: subscriptionStatuses.mapValues { statuses in
                statuses.map { status in
                    return .init(state: .from(state: status.state),
                                 renewalInfoJWSToken: status.renewalInfo.jwsRepresentation,
                                 transactionJWSToken: status.transaction.jwsRepresentation)
                }
            },
            transactions: transactions.compactMap(\.jwsRepresentation),
            bundleId: appTransaction?.bundleId ?? "",
            originalApplicationVersion: appTransaction?.originalApplicationVersion,
            originalPurchaseDate: appTransaction?.originalPurchaseDate
        )
    }

    /// A computed property that retrieves the JWS (JSON Web Signature) representation 
    /// of the app transaction asynchronously.
    ///
    /// If the OS does not support AppTransaction (available in iOS16+), it returns `nil`.
    ///
    /// - Returns: A `String` containing the JWS representation of the app transaction, 
    /// or `nil` if the feature is unavailable on the current platform version.
    var appTransactionJWS: String? {
        get async {
            if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                do {
                    return try await AppTransaction.shared.jwsRepresentation
                } catch {
                    self.trackAppleAppTransactionError(error)
                    return nil
                }
            } else {
                return nil
            }
        }
    }

    /// Retrieves the JWS (JSON Web Signature) representation of the AppTransaction asynchronously and
    /// passes it to the provided completion handler.
    ///
    /// If the OS does not support AppTransaction (available in iOS16+), it returns `nil` through the 
    /// completion handler.
    ///
    /// - Parameter completion: A closure that is called with the JWS representation of the app transaction, or `nil`
    /// if the feature is unavailable on the current platform version.
    /// - Parameter result: A `String?` containing the JWS representation of the app transaction, 
    /// or `nil` if unavailable.
    func appTransactionJWS(_ completion: @escaping (String?) -> Void) {
        Async.call(with: completion) {
            if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                do {
                    return try await AppTransaction.shared.jwsRepresentation
                } catch {
                    self.trackAppleAppTransactionError(error)
                    return nil
                }
            } else {
                return nil
            }
        }
    }
}

// MARK: -

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension StoreKit.VerificationResult where SignedType == StoreKit.Transaction {

    var underlyingTransaction: StoreKit.Transaction {
        switch self {
        case let .unverified(transaction, _): return transaction
        case let .verified(transaction): return transaction
        }
    }

    var verifiedTransaction: StoreKit.Transaction? {
        switch self {
        case let .verified(transaction): return transaction
        case let .unverified(transaction, error):
            Logger.warn(Strings.storeKit.sk2_unverified_transaction(identifier: String(transaction.id), error))
            return nil
        }
    }

    var verifiedStoreTransaction: StoreTransaction? {
        switch self {
        case let .verified(transaction): return StoreTransaction(sk2Transaction: transaction,
                                                                 jwsRepresentation: self.jwsRepresentation)
        case let .unverified(transaction, error):
            Logger.warn(Strings.storeKit.sk2_unverified_transaction(identifier: String(transaction.id), error))
            return nil
        }
    }

}

// MARK: - Private

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
extension StoreKit.VerificationResult where SignedType == StoreKit.AppTransaction {

    var verifiedAppTransaction: SK2AppTransaction? {
        switch self {
        case let .verified(transaction): return .init(appTransaction: transaction)
        case let .unverified(transaction, error):
            Logger.warn(
                Strings.storeKit.sk2_unverified_transaction(identifier: transaction.bundleID, error)
            )
            return nil
        }
    }

}

extension StoreKit2TransactionFetcher {

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private var verifiedTransactions: [StoreTransaction] {
        get async {
            return await StoreKit.Transaction.all
                .compactMap { $0.verifiedStoreTransaction }
                .extractValues()
        }
    }

    /// Returns an array of all verified `StoreTransaction`s, making sure `transaction` is contained in it.
    ///
    /// When using SKTestSession / SK config files, a newly generated transaction may not appear immediately
    /// in `Transaction.all`, so we need to retry and introduce a small synthetic delay to make sure it is.s
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private func verifiedTransactions(containing transaction: StoreTransactionType) async -> [StoreTransaction] {

        return await Async.retry {
            let verifiedTransactions = await verifiedTransactions
            if verifiedTransactions.contains(where: { $0.id == transaction.transactionIdentifier }) {
                return  (shouldRetry: false, verifiedTransactions)
            } else {
                Logger.appleWarning(
                    Strings.storeKit.sk2_receipt_missing_purchase(transactionId: transaction.transactionIdentifier)
                )
                return  (shouldRetry: true, verifiedTransactions)
            }
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private var subscriptionStatusBySubscriptionGroupId: [String: [Product.SubscriptionInfo.Status]] {
        get async {
            #if swift(>=5.9)
            if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
                return await StoreKit.Product.SubscriptionInfo.Status.all
                    .extractValues()
                    .reduce(into: [:]) {result, value in
                        result[value.groupID] = value.statuses
                    }
            }
            #endif

            // `StoreKit.Product.SubscriptionInfo.Status.all` is only available starting in iOS 17.0
            // For previous versions, we retrieve all the previously purchased transactions,
            // and fetch the subscription status only once per subscription group.
            var subscriptionGroups: Set<String> = []
            for await transaction in StoreKit.Transaction.all {
                if let verifiedTransaction = transaction.verifiedTransaction,
                   let subscriptionGroup = verifiedTransaction.subscriptionGroupID {
                    subscriptionGroups.insert(subscriptionGroup)
                }
            }

            let statusBySubscriptionGroup: [String: [Product.SubscriptionInfo.Status]] = await withTaskGroup(
                of: Optional<(String, [Product.SubscriptionInfo.Status])>.self
            ) { taskGroup in
                for subscriptionGroup in subscriptionGroups {
                    taskGroup.addTask {
                        do {
                            let status = try await Product.SubscriptionInfo.status(for: subscriptionGroup)
                            return (subscriptionGroup, status)
                        } catch {
                            Logger.warn(
                                Strings.storeKit.sk2_error_fetching_subscription_status(
                                    subscriptionGroupId: subscriptionGroup, error
                                )
                            )
                            return nil
                        }
                    }
                }

                return await taskGroup.reduce(
                    into: [:]
                ) { result, value  in
                    if let value = value {
                        result[value.0] = value.1
                    }
                }
            }

            return statusBySubscriptionGroup
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private var appTransaction: SK2AppTransaction? {
        get async {
            do {
                if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                    let transaction = try await StoreKit.AppTransaction.shared
                    return transaction.verifiedAppTransaction
                } else {
                    Logger.warn(Strings.storeKit.sk2_app_transaction_unavailable)
                    return nil
                }
            } catch {
                self.trackAppleAppTransactionError(error)
                return nil
            }
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    private func trackAppleAppTransactionError(_ error: Error) {
        let purchasesError = ErrorUtils.purchasesError(withStoreKitError: error)
        let errorMessage: String = (purchasesError.userInfo[NSUnderlyingErrorKey] as? Error)?.localizedDescription
            ?? purchasesError.localizedDescription
        let errorCode = purchasesError.errorCode
        let storeKitErrorDescription = StoreKitErrorUtils.extractStoreKitErrorDescription(from: error)
        self.diagnosticsTracker?.trackAppleAppTransactionError(errorMessage: errorMessage,
                                                               errorCode: errorCode,
                                                               storeKitErrorDescription: storeKitErrorDescription)
        Logger.warn(Strings.storeKit.sk2_error_fetching_app_transaction(error))
    }
}

// MARK: - Active subscription lookup

extension StoreKit2TransactionFetcher {

    /// The subset of an entitlement's `StoreKit.Transaction` needed to find the customer's active subscription.
    /// `StoreKit.Transaction` can't be created in tests, and SKTest can't create Family Sharing or assigned
    /// transactions, so this lets us test the selection logic directly.
    struct SubscriptionEntitlement: Equatable, Sendable {

        let subscriptionGroupID: String?
        let originalID: UInt64
        let ownershipType: PurchaseOwnershipType

    }

    /// Returns the original transaction ID of the first entitlement in `subscriptionGroupID` that the customer
    /// purchased themselves, stopping as soon as one is found.
    ///
    /// When there is none, logs whether the group had no entitlements at all, or only entitlements the customer
    /// didn't purchase (e.g. through Family Sharing or an assigned seat).
    static func originalTransactionIDForPurchasedSubscription<Entitlements: AsyncSequence>(
        inGroup subscriptionGroupID: String,
        entitlements: Entitlements
    ) async rethrows -> UInt64? where Entitlements.Element == SubscriptionEntitlement {
        var nonPurchasedOwnershipTypes: [PurchaseOwnershipType] = []

        for try await entitlement in entitlements where entitlement.subscriptionGroupID == subscriptionGroupID {
            if entitlement.ownershipType == .purchased {
                return entitlement.originalID
            }
            nonPurchasedOwnershipTypes.append(entitlement.ownershipType)
        }

        if nonPurchasedOwnershipTypes.isEmpty {
            Logger.warn(Strings.storeKit.sk2_no_active_subscription_in_subscription_group(
                subscriptionGroupID: subscriptionGroupID
            ))
        } else {
            Logger.warn(Strings.storeKit.sk2_active_subscription_in_subscription_group_not_purchased_by_customer(
                subscriptionGroupID: subscriptionGroupID,
                ownershipTypes: nonPurchasedOwnershipTypes
            ))
        }

        return nil
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension StoreKit2TransactionFetcher.SubscriptionEntitlement {

    init(_ transaction: StoreKit.Transaction) {
        self.init(
            subscriptionGroupID: transaction.subscriptionGroupID,
            originalID: transaction.originalID,
            ownershipType: Self.ownershipType(of: transaction)
        )
    }

    /// Unlike `PurchaseOwnershipType.from(storeKitOwnershipType:)`, this maps ownership types this SDK
    /// doesn't know about to `.unknown` instead of `.purchased`, so they are never treated as owned by the customer.
    static func ownershipType(of transaction: StoreKit.Transaction) -> PurchaseOwnershipType {
        switch transaction.ownershipType {
        case .purchased:
            return .purchased
        case .familyShared:
            return .familyShared
        #if compiler(>=6.4)
        case .assigned:
            return .assigned
        #endif
        default:
            return .unknown
        }
    }

}
