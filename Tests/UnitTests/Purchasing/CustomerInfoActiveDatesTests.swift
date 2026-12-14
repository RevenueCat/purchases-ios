//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import Foundation
import Nimble
import XCTest

@testable import RevenueCat

class CustomerInfoActiveDatesTests: BaseHTTPResponseTest {

    func testPurchaseDateMapsProductIdWithProductPlanIdentifier() {
        var googleStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        googleStyleSubscription.productPlanIdentifier = "monthly"

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: ["pro_google": googleStyleSubscription]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_google:monthly")) ==
        .init(timeIntervalSince1970: 1000)
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_google")).to(beNil())
        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro_google:monthly"]
        expect(Set(customerInfo.subscriptionsByProductIdentifier.keys)) == ["pro_google"]
    }

    func testPurchaseDateMapsProductIdWithoutProductPlanIdentifier() {
        let iOSStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: ["pro": iOSStyleSubscription]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro")) == .init(timeIntervalSince1970: 1000)
        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro"]
    }

    func testPurchaseDateForDuplicateMappedKeyWithoutExpirationUsesMostRecentPurchaseDate() {
        var purchaseWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        purchaseWithPlan.productPlanIdentifier = "monthly"

        let purchaseWithoutPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 2000))
        let iosStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1500))

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": purchaseWithPlan,
                "pro:monthly": purchaseWithoutPlan,
                "pro_ios": iosStyleSubscription
            ]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 2000)
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro")).to(beNil())
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_ios")) == .init(timeIntervalSince1970: 1500)
        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro:monthly", "pro_ios"]
    }

    func testPurchaseDateForDuplicateMappedKeyWithEqualDates() {
        var purchaseWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        purchaseWithPlan.productPlanIdentifier = "monthly"

        let googleStyleRawIDPurchase = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        let iosStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1500))

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": purchaseWithPlan,
                "pro:monthly": googleStyleRawIDPurchase,
                "pro_ios": iosStyleSubscription
            ]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 1000)
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro")).to(beNil())
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_ios")) == .init(timeIntervalSince1970: 1500)
    }

    func testPurchaseDateConsidersNonSubscriptionsWhenMappedKeyCollides() {
        var googleStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        googleStyleSubscription.productPlanIdentifier = "monthly"
        let iosStyleSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1200))

        let nonSubscriptionTransaction = Self.makeTransaction(purchaseDate: .init(timeIntervalSince1970: 3000))

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": googleStyleSubscription,
                "pro_ios": iosStyleSubscription
            ],
            nonSubscriptions: ["pro:monthly": [nonSubscriptionTransaction]]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 3000)
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro")).to(beNil())
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_ios")) == .init(timeIntervalSince1970: 1200)
    }

    func testPurchaseDateForSubscriptionAndNonSubscriptionWithSameProductIdUsesMostRecentPurchase() {
        let subscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 3000))
        let nonSubscriptionTransaction = Self.makeTransaction(purchaseDate: .init(timeIntervalSince1970: 1000))

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: ["pro": subscription],
            nonSubscriptions: ["pro": [nonSubscriptionTransaction]]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro")) == .init(timeIntervalSince1970: 3000)
    }

    func testCreatingCustomerInfoFromFixtureWithDuplicateMappedProductKeysDoesNotCrash() throws {
        let response: CustomerInfoResponse = try Self.decodeFixture("CustomerInfoWithDuplicateMappedProductKeys")
        let data = try response.asJSONDictionary()

        expect { try CustomerInfo(data: data) }.toNot(throwError())

        let customerInfo = try CustomerInfo(data: data)
        expect(customerInfo.purchaseDate(forProductIdentifier: "rc_sub:monthly")) ==
        .init(timeIntervalSince1970: 1709251200)
        expect(customerInfo.purchaseDate(forProductIdentifier: "rc_sub")).to(beNil())
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro_ios")) ==
        .init(timeIntervalSince1970: 1706745600)
    }

    // MARK: - Duplicate mapped keys in `subscriptions` (GitHub issue #8320)

    // `"pro"` (plan `monthly`) and `"pro:monthly"` (no plan) both map to `"pro:monthly"`.
    // This used to trap in `Dictionary(uniqueKeysWithValues:)`.

    #if !os(watchOS)
    func testCreatingCustomerInfoWithDuplicateMappedSubscriptionKeysDoesNotCrash() {
        expect {
            _ = Self.makeCustomerInfoWithDuplicateMappedSubscriptionKeys()
        }.toNot(throwAssertion())
    }
    #endif

    func testDuplicateMappedSubscriptionKeyUsesLatestExpirationDate() {
        let customerInfo = Self.makeCustomerInfoWithDuplicateMappedSubscriptionKeys()

        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro:monthly"]
        expect(customerInfo.expirationDate(forProductIdentifier: "pro:monthly")) ==
        .init(timeIntervalSince1970: 4000)
        expect(customerInfo.expirationDate(forProductIdentifier: "pro")).to(beNil())
    }

    func testDuplicateMappedSubscriptionKeyUsesPurchaseDateFromSameSubscriptionAsExpirationDate() {
        let customerInfo = Self.makeCustomerInfoWithDuplicateMappedSubscriptionKeys()

        // Not the more recent purchase (2000), which expires earlier.
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 1000)
    }

    func testDuplicateMappedSubscriptionKeyKeepsOnlyWinnerWithPlanInSubscriptionsByProductIdentifier() throws {
        let customerInfo = Self.makeCustomerInfoWithDuplicateMappedSubscriptionKeys()

        expect(Set(customerInfo.subscriptionsByProductIdentifier.keys)) == ["pro"]
        let subscription = try XCTUnwrap(customerInfo.subscriptionsByProductIdentifier["pro"])
        expect(subscription.expiresDate) == customerInfo.expirationDate(forProductIdentifier: "pro:monthly")
        expect(subscription.purchaseDate) == customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")
    }

    func testDuplicateMappedSubscriptionKeyKeepsOnlyWinnerWithoutPlanInSubscriptionsByProductIdentifier() throws {
        var subscriptionWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        subscriptionWithPlan.productPlanIdentifier = "monthly"
        subscriptionWithPlan.expiresDate = .init(timeIntervalSince1970: 3000)

        var subscriptionWithCompoundID = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 2000),
                                                               store: .appStore)
        subscriptionWithCompoundID.expiresDate = .init(timeIntervalSince1970: 4000)

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": subscriptionWithPlan,
                "pro:monthly": subscriptionWithCompoundID
            ]
        )

        expect(Set(customerInfo.subscriptionsByProductIdentifier.keys)) == ["pro:monthly"]
        let subscription = try XCTUnwrap(customerInfo.subscriptionsByProductIdentifier["pro:monthly"])
        expect(subscription.expiresDate) == .init(timeIntervalSince1970: 4000)
        expect(subscription.expiresDate) == customerInfo.expirationDate(forProductIdentifier: "pro:monthly")
        expect(subscription.store) == .appStore
    }

    func testDuplicateMappedSubscriptionKeyPrefersLifetimeSubscription() {
        var subscriptionWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        subscriptionWithPlan.productPlanIdentifier = "monthly"
        subscriptionWithPlan.expiresDate = .init(timeIntervalSince1970: 4000)

        let lifetimeSubscription = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 2000),
                                                         store: .appStore)

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": subscriptionWithPlan,
                "pro:monthly": lifetimeSubscription
            ]
        )

        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro:monthly"]
        expect(customerInfo.expirationDate(forProductIdentifier: "pro:monthly")).to(beNil())
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 2000)
        expect(customerInfo.activeSubscriptions) == ["pro:monthly"]
    }

    func testDuplicateMappedSubscriptionKeyWithEqualExpirationPrefersLatestPurchase() {
        var subscriptionWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        subscriptionWithPlan.productPlanIdentifier = "monthly"
        subscriptionWithPlan.expiresDate = .init(timeIntervalSince1970: 4000)

        var subscriptionWithCompoundID = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 2000),
                                                               store: .appStore)
        subscriptionWithCompoundID.expiresDate = .init(timeIntervalSince1970: 4000)

        let customerInfo = Self.makeCustomerInfo(
            subscriptions: [
                "pro": subscriptionWithPlan,
                "pro:monthly": subscriptionWithCompoundID
            ]
        )

        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) == .init(timeIntervalSince1970: 2000)
    }

    func testCreatingCustomerInfoFromJSONWithDuplicateMappedSubscriptionKeys() throws {
        let data: [String: Any] = [
            "request_date": "2026-01-01T00:00:00Z",
            "subscriber": [
                "original_app_user_id": "app_user_id",
                "first_seen": "2025-01-01T00:00:00Z",
                "subscriptions": [
                    "pro": [
                        "purchase_date": "2025-12-01T00:00:00Z",
                        "expires_date": "2026-02-01T00:00:00Z",
                        "period_type": "normal",
                        "product_plan_identifier": "monthly",
                        "store": "play_store",
                        "is_sandbox": false
                    ] as [String: Any],
                    "pro:monthly": [
                        "purchase_date": "2025-11-01T00:00:00Z",
                        "expires_date": "2025-12-01T00:00:00Z",
                        "period_type": "normal",
                        "store": "play_store",
                        "is_sandbox": false
                    ] as [String: Any]
                ] as [String: Any],
                "non_subscriptions": [:] as [String: Any],
                "entitlements": [:] as [String: Any]
            ] as [String: Any]
        ]

        let customerInfo = try CustomerInfo(data: data)
        expect(customerInfo.expirationDate(forProductIdentifier: "pro:monthly")) ==
        .init(timeIntervalSince1970: 1769904000)
        expect(customerInfo.purchaseDate(forProductIdentifier: "pro:monthly")) ==
        .init(timeIntervalSince1970: 1764547200)
        expect(customerInfo.allPurchasedProductIdentifiers) == ["pro:monthly"]
    }

}

private extension CustomerInfoActiveDatesTests {

    static func makeCustomerInfo(
        subscriptions: [String: CustomerInfoResponse.Subscription] = [:],
        nonSubscriptions: [String: [CustomerInfoResponse.Transaction]] = [:]
    ) -> CustomerInfo {
        let response = CustomerInfoResponse(
            subscriber: .init(
                originalAppUserId: "app_user_id",
                firstSeen: .init(timeIntervalSince1970: 0),
                subscriptions: subscriptions,
                nonSubscriptions: nonSubscriptions,
                entitlements: [:]
            ),
            requestDate: Date(),
            rawData: [:]
        )

        return CustomerInfo(response: response,
                            entitlementVerification: .notRequested,
                            sandboxEnvironmentDetector: MockSandboxEnvironmentDetector(),
                            httpResponseOriginalSource: nil,
                            unsyncedProductIdentifiers: [])
    }

    /// `"pro"` (plan `monthly`, older purchase, expires later) and `"pro:monthly"`
    /// (no plan, newer purchase, expires earlier) map to the same key.
    static func makeCustomerInfoWithDuplicateMappedSubscriptionKeys() -> CustomerInfo {
        var subscriptionWithPlan = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 1000))
        subscriptionWithPlan.productPlanIdentifier = "monthly"
        subscriptionWithPlan.expiresDate = .init(timeIntervalSince1970: 4000)

        var subscriptionWithCompoundID = Self.makeSubscription(purchaseDate: .init(timeIntervalSince1970: 2000),
                                                               store: .appStore)
        subscriptionWithCompoundID.expiresDate = .init(timeIntervalSince1970: 3000)

        return Self.makeCustomerInfo(
            subscriptions: [
                "pro": subscriptionWithPlan,
                "pro:monthly": subscriptionWithCompoundID
            ]
        )
    }

    static func makeSubscription(purchaseDate: Date, store: Store = .playStore) -> CustomerInfoResponse.Subscription {
        return .init(
            periodType: .normal,
            purchaseDate: purchaseDate,
            originalPurchaseDate: nil,
            expiresDate: nil,
            store: store,
            isSandbox: false
        )
    }

    static func makeTransaction(purchaseDate: Date) -> CustomerInfoResponse.Transaction {
        return .init(
            purchaseDate: purchaseDate,
            originalPurchaseDate: nil,
            transactionIdentifier: nil,
            storeTransactionIdentifier: nil,
            store: .playStore,
            isSandbox: false
        )
    }

}
