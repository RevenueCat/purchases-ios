//
//  StoreKitIntegrationTests.swift
//  StoreKitIntegrationTests
//
//  Created by Andrés Boedo on 5/3/21.
//  Copyright © 2021 Purchases. All rights reserved.
//

import Foundation
import Nimble
import OHHTTPStubs
import OHHTTPStubsSwift
@testable @_spi(Internal) import RevenueCat
import SnapshotTesting
import StoreKit
import StoreKitTest
import UniformTypeIdentifiers
import XCTest

#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// swiftlint:disable file_length type_body_length

class StoreKit2IntegrationTests: StoreKit1IntegrationTests {

    override class var storeKitVersion: StoreKitVersion { return .storeKit2 }
    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testRecordingPurchaseThrowsIfPurchasesAreNotCompletedByMyApp() async throws {
        let manager = ObserverModeManager()
        let result = try await manager.purchaseProductFromStoreKit2()

        do {
            _ = try await Purchases.shared.recordPurchase(result)
            fail("Expected error")
        } catch {
            expect(error).to(matchError(ErrorCode.configurationError))
        }
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testRecordingPurchaseForProductIDThrowsIfPurchasesAreNotCompletedByMyApp() async throws {
        let manager = ObserverModeManager()
        _ = try await manager.purchaseProductFromStoreKit2()

        let expectation = self.expectation(description: "Completion called")

        Purchases.shared.recordPurchase(productID: Self.monthlyNoIntroProductID) { transaction, error in
            expect(transaction).to(beNil())
            expect(error).toNot(beNil())
            expect(error).to(matchError(ErrorCode.configurationError))
            expectation.fulfill()
        }

        await fulfillment(of: [expectation], timeout: 5.0)
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalPurchaseDateAvailableAfterPurchase() async throws {
        // In this scenario, the AppTransaction should be posted with the SK2 transaction JWT

        try await self.signInAsNewAppUserID()
        try await self.purchaseMonthlyProduct()

        let originalPurchaseDate = try await Purchases.shared.customerInfo().originalPurchaseDate
        expect(originalPurchaseDate).toNot(beNil())
    }

    #if ENABLE_TRANSACTION_METADATA
    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseMetadataIsInResponse() async throws {
        // In this scenario, the AppTransaction should be posted with the SK2 transaction JWT

        try await self.signInAsNewAppUserID()
        try await self.purchaseMonthlyProduct(metadata: ["sample": "data"])

        let customerInfo = try await Purchases.shared.customerInfo()
        expect(customerInfo.subscriber.subscriptions).to(haveCount(1))

        let subscription = try XCTUnwrap(customerInfo.subscriber.subscriptions.first?.value)
        expect(subscription.metadata).to(equal(["sample": "data"]))
    }
    #endif

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalApplicationVersionAvailableAfterPurchase() async throws {
        // In this scenario, the AppTransaction should be posted with the SK2 transaction JWT

        try await self.signInAsNewAppUserID()
        try await self.purchaseMonthlyProduct()

        let originalApplicationVersion = try await Purchases.shared.customerInfo().originalApplicationVersion
        expect(originalApplicationVersion).toNot(beNil())
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalPurchaseDateAvailableAfterSyncPurchasesWithoutPurchase() async throws {
        // In this scenario, the AppTransaction should be posted without a SK2 transaction JWT when syncPurchases is
        // called

        try await self.signInAsNewAppUserID()
        _ = try await Purchases.shared.syncPurchases()

        let customerInfo = try await Purchases.shared.customerInfo()
        expect(customerInfo.originalPurchaseDate).toNot(beNil())
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalApplicationVersionAvailableAfterSyncPurchasesWithoutPurchase() async throws {
        // In this scenario, the AppTransaction should be posted without a SK2 transaction JWT when syncPurchases is
        // called

        try await self.signInAsNewAppUserID()
        _ = try await Purchases.shared.syncPurchases()

        let customerInfo = try await Purchases.shared.customerInfo()
        expect(customerInfo.originalApplicationVersion).toNot(beNil())
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalPurchaseDateAvailableAfterSyncPurchasesWithPreviousPurchase() async throws {
        // In this scenario, the AppTransaction should be posted with a SK2 transaction JWT when syncPurchases is
        // called
        guard let product = try await self.monthlyPackage.storeProduct.sk2Product else {
            fail("SK2 product missing.")
            return
        }

        _ = try await Purchases.shared.syncPurchases()

        let originalPurchaseDate = try await Purchases.shared.customerInfo().originalPurchaseDate
        expect(originalPurchaseDate).toNot(beNil())
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testOriginalApplicationVersionAvailableAfterSyncPurchasesWithPreviousPurchase() async throws {
        // In this scenario, the AppTransaction should be posted with a SK2 transaction JWT when syncPurchases is
        // called
        guard let product = try await self.monthlyPackage.storeProduct.sk2Product else {
            fail("SK2 product missing.")
            return
        }
        _ = try await product.purchase()
        _ = try await Purchases.shared.syncPurchases()

        let originalApplicationVersion = try await Purchases.shared.customerInfo().originalApplicationVersion
        expect(originalApplicationVersion).toNot(beNil())
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testStoreProductIds() async throws {
        func checkIdForProductWithMonthlyBillingPlan() async throws {
            let id = "\(Self.productIDWithBillingPlans):monthly"
            let product = try await self.product(id)
            expect(product.productIdentifier).to(equal(Self.productIDWithBillingPlans))
            expect(product.id).to(equal(id))
        }

        func checkIdForProductWithUpfrontBillingPlan() async throws {
            let id = "\(Self.productIDWithBillingPlans)"
            let product = try await self.product(id)
            expect(product.productIdentifier).to(equal(id))
            expect(product.id).to(equal(id))
        }

        if #available(iOS 27.0, tvOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            try await checkIdForProductWithMonthlyBillingPlan()
            try await checkIdForProductWithUpfrontBillingPlan()
        } else {
            try await checkIdForProductWithUpfrontBillingPlan()
        }
    }

    private func signInAsNewAppUserID() async throws {
        _ = try await Purchases.shared.logIn("integration-test-user-\(UUID().uuidString)")
    }
}

// MARK: - Billing Plans
#if compiler(>=6.3.2)
@available(iOS 26.4, tvOS 26.4, watchOS 26.4, macOS 26.4, visionOS 26.4, *)
extension StoreKit2IntegrationTests {

    func testCanPurchaseUpFrontBillingPlanProduct() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        try await self.purchaseBillingPlanProduct(
            Self.productIDWithBillingPlans,
            expectedEntitlementIdentifier: "super_premium"
        )
    }

    func testCanPurchaseMonthlyBillingPlanProduct() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        try await self.purchaseBillingPlanProduct(
            "\(Self.productIDWithBillingPlans):monthly",
            expectedEntitlementIdentifier: "premium"
        )
    }

    private func purchaseBillingPlanProduct(
        _ productIdentifier: String,
        expectedEntitlementIdentifier: String,
        file: FileString = #file,
        line: UInt = #line
    ) async throws {
        let product = try await self.product(productIdentifier)
        expect(product.id) == productIdentifier
        expect(product.productIdentifier) == Self.productIDWithBillingPlans

        let result = try await self.purchase(product: product, file: file, line: line)
        let transaction = try XCTUnwrap(result.transaction)

        self.verifyCustomerInfoWasNotComputedOffline(customerInfo: result.customerInfo, file: file, line: line)

        expect(result.customerInfo.allPurchasedProductIdentifiers).to(contain(productIdentifier))
        expect(transaction.productIdentifier) == Self.productIDWithBillingPlans
        expect(result.customerInfo.entitlements[expectedEntitlementIdentifier]?.isActive) == true

        self.verifyAnyTransactionWasFinished(count: nil, file: file, line: line)
    }

}
#endif

class StoreKit1IntegrationTests: BaseStoreKitIntegrationTests {

    override class var storeKitVersion: StoreKitVersion { .storeKit1 }

    private static let introEligibilityRequestStartedLogRegex = #"API request started: [^\n]*intro_eligibility"#

    override func tearDown() async throws {
        HTTPStubs.removeAllStubs()
        try await super.tearDown()
    }

    func testIsSandbox() throws {
        try expect(self.purchases.isSandbox) == true
    }

    func testPurchasesDiagnostics() async throws {
        let diagnostics = PurchasesDiagnostics(purchases: try self.purchases)

        try await diagnostics.testSDKHealth()
    }

    func testCanGetOfferings() async throws {
        self.logger.clearMessages()

        let receivedOfferings = try await self.purchases.offerings()

        expect(receivedOfferings.all).toNot(beEmpty())
        assertSnapshot(of: receivedOfferings.response, as: .formattedJson)

        let storeProducts = receivedOfferings.all.values.flatMap(\.availablePackages).map(\.storeProduct)
        expect(storeProducts).toNot(beEmpty())
        for storeProduct in storeProducts {
            if #available(iOS 26.4, tvOS 26.4, watchOS 26.4, macOS 26.4, visionOS 26.4, *),
                let installmentsInfo = storeProduct.installmentsInfo {
                if installmentsInfo.billingPlanType == .upFront {
                    expect(storeProduct.id) == storeProduct.productIdentifier
                } else {
                    expect(storeProduct.id) == "\(storeProduct.productIdentifier):" +
                    "\(installmentsInfo.billingPlanType.rawValue)"
                }
            } else {
                expect(storeProduct.id) == storeProduct.productIdentifier
            }
        }

        self.logger.verifyMessageWasLogged(Strings.offering.vending_offerings_cache_from_memory,
                                           level: .debug)
        // Verify that offerings from main server have originalSource set to .main
        // Note: This might be from cache, but cache preserves originalSource
        expect(receivedOfferings.contents.originalSource) == .main
    }

    func testCanPurchasePackage() async throws {
        let package = try await self.monthlyPackage
        let transaction = try await XCTAsyncUnwrap(try await self.purchaseMonthlyOffering().transaction)

        self.logger.verifyMessageWasLogged(
            Strings.purchase.transaction_poster_handling_transaction(
                transactionID: transaction.transactionIdentifier,
                productID: package.storeProduct.productIdentifier,
                transactionDate: transaction.purchaseDate,
                offeringID: package.presentedOfferingContext.offeringIdentifier,
                placementID: package.presentedOfferingContext.placementIdentifier,
                paywallSessionID: nil
            )
        )
    }

    func testCanPurchaseProduct() async throws {
        try await self.purchaseMonthlyProduct()
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testPurchasingSK1ProductDoesNotLeaveUnfinishedSK2Transaction() async throws {
        try XCTSkipIf(Self.storeKitVersion == .storeKit2, "Test only for SK1")

        func verifyNoUnfinishedTransactions() async {
            let unfinishedTransactions = await Transaction.unfinished.extractValues()
            expect(unfinishedTransactions).to(beEmpty())
        }

        await verifyNoUnfinishedTransactions()
        try await self.purchaseMonthlyProduct()
        await verifyNoUnfinishedTransactions()
    }

    func testPurchasingPackageWithPresentedOfferingContext() async throws {
        let package = try await self.monthlyPackage
        let presentedOfferingContext = PresentedOfferingContext(
            offeringIdentifier: package.offeringIdentifier,
            placementIdentifier: "a_placement",
            targetingContext: nil
        )

        try self.purchases.cachePurchaseData(
            presentedOfferingContext: presentedOfferingContext,
            paywallEvent: nil,
            productIdentifier: package.storeProduct.productIdentifier
        )

        let transaction = try await XCTAsyncUnwrap(try await self.purchaseMonthlyProduct().transaction)

        try await asyncWait(description: "StoreKit transaction details are not available", timeout: .seconds(5)) {
            let transactionIdentifier = await self.storeKitIdentifier(for: transaction)
            let purchaseDate = await self.storeKitPurchaseDate(for: transaction)
            return transactionIdentifier != nil && purchaseDate != nil
        }
        let transactionIdentifier = try XCTUnwrap(self.storeKitIdentifier(for: transaction))
        let purchaseDate = try XCTUnwrap(self.storeKitPurchaseDate(for: transaction))
        try await self.logger.verifyMessageIsEventuallyLogged(
            Strings.purchase.transaction_poster_handling_transaction(
                transactionID: transactionIdentifier,
                productID: package.storeProduct.productIdentifier,
                transactionDate: purchaseDate,
                offeringID: presentedOfferingContext.offeringIdentifier,
                placementID: presentedOfferingContext.placementIdentifier,
                paywallSessionID: nil
            ),
            level: .debug,
            timeout: .seconds(5),
            pollInterval: .milliseconds(100)
        )
    }

    func testCanPurchaseConsumable() async throws {
        let result = try await self.purchaseConsumablePackage()
        let info = result.customerInfo
        let transaction = try XCTUnwrap(result.transaction)
        let nonSubscription = try XCTUnwrap(info.nonSubscriptions.onlyElement)

        expect(nonSubscription.productIdentifier) == Self.consumable10Coins
        expect(nonSubscription.storeTransactionIdentifier) == transaction.transactionIdentifier
        expect(info.allPurchasedProductIdentifiers).to(contain(Self.consumable10Coins))

        try await self.verifyTransactionWasFinished(transaction)
    }

    func testCanPurchaseConsumableMultipleTimes() async throws {
        let count = 2
        var transactions: [StoreTransaction] = []

        for _ in 0..<count {
            let result = try await self.purchaseConsumablePackage()
            transactions.append(try XCTUnwrap(result.transaction))
        }

        let info = try await self.purchases.customerInfo()
        expect(info.nonSubscriptions).to(haveCount(count))
        expect(info.nonSubscriptions.map(\.productIdentifier)) == Array(repeating: Self.consumable10Coins,
                                                                        count: count)

        for transaction in transactions {
            try await self.verifyTransactionWasFinished(transaction, count: nil)
            if Self.storeKitVersion == .storeKit1 {
                await self.verifyTransactionIsEventuallyRemovedFromSK1Queue(transaction)
            }
        }
    }

    func testCanPurchaseConsumableWithMultipleUsers() async throws {
        if Self.storeKitVersion == .storeKit1 {
            try AvailabilityChecks.lateSK1TransactionIdentifiersFinishOrSkipTest()
        }

        func verifyPurchase(_ info: CustomerInfo) {
            expect(info.nonSubscriptions).to(haveCount(1))
            expect(info.nonSubscriptions.onlyElement?.productIdentifier) == Self.consumable10Coins
        }

        _ = try await self.purchases.logIn("user_1.\(UUID().uuidString)")
        let purchase1 = try await self.purchaseConsumablePackage()
        let transaction1 = try XCTUnwrap(purchase1.transaction)
        verifyPurchase(purchase1.customerInfo)

        let user2 = try await self.purchases.logIn("user_1.\(UUID().uuidString)").customerInfo
        expect(user2.nonSubscriptions).to(beEmpty())

        let purchase2 = try await self.purchaseConsumablePackage()
        let transaction2 = try XCTUnwrap(purchase2.transaction)
        verifyPurchase(purchase2.customerInfo)

        expect(transaction1.transactionIdentifier).toNot(equal(transaction2.transactionIdentifier))
        for transaction in [transaction1, transaction2] {
            try await self.verifyTransactionWasFinished(transaction)
            if Self.storeKitVersion == .storeKit1 {
                await self.verifyTransactionIsEventuallyRemovedFromSK1Queue(transaction)
            }
        }
    }

    func testCanPurchaseNonConsumable() async throws {
        let result = try await self.purchaseNonConsumablePackage()
        let transaction = try XCTUnwrap(result.transaction)
        let info = result.customerInfo
        let nonSubscription = try XCTUnwrap(info.nonSubscriptions.onlyElement)

        expect(info.allPurchasedProductIdentifiers).to(contain(Self.nonConsumableLifetime))
        expect(nonSubscription.productIdentifier) == transaction.productIdentifier
        expect(nonSubscription.storeTransactionIdentifier) == transaction.transactionIdentifier

        try await self.verifyEntitlementWentThrough(info)

        try await self.verifyTransactionWasFinished(transaction)
    }

    func testCanPurchaseNonRenewingSubscription() async throws {
        let result = try await self.purchaseNonRenewingSubscriptionPackage()
        let transaction = try XCTUnwrap(result.transaction)
        let info = result.customerInfo
        let nonSubscription = try XCTUnwrap(info.nonSubscriptions.onlyElement)

        expect(info.allPurchasedProductIdentifiers).to(contain(transaction.productIdentifier))
        expect(nonSubscription.productIdentifier) == transaction.productIdentifier
        expect(nonSubscription.storeTransactionIdentifier) == transaction.transactionIdentifier

        try await self.verifyEntitlementWentThrough(info)

        try await self.verifyTransactionWasFinished(transaction)
    }

    func testCanPurchaseMultipleSubscriptions() async throws {
        let product1 = try await self.monthlyPackage.storeProduct
        let product2 = try await self.annualPackage.storeProduct

        _ = try await self.purchases.purchase(product: product1)
        let info = try await self.purchases.purchase(product: product2).customerInfo

        try await self.verifyEntitlementWentThrough(info)

        expect(info.allPurchasedProductIdentifiers) == [
            product1.productIdentifier,
            product2.productIdentifier
        ]
    }

    func testSubscriptionIsSandbox() async throws {
        let info = try await self.purchaseMonthlyOffering().customerInfo

        let entitlement = try XCTUnwrap(info.entitlements.active.first?.value)

        expect(entitlement.isSandbox) == true
    }

    func testPurchaseUpdatesCustomerInfoDelegate() async throws {
        try await self.purchaseMonthlyOffering()

        let customerInfo = try XCTUnwrap(self.purchasesDelegate.customerInfo)
        try await self.verifyEntitlementWentThrough(customerInfo)
    }

    @available(iOS 17.0, tvOS 17.0, watchOS 10.0, macOS 14.0, *)
    func testPurchaseFailuresAreReportedCorrectly() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        try AvailabilityChecks.simulatedPurchaseFailureWithSKTestWorksOrSkipTest()

        try await self.testSession.setSimulatedError(
            .purchase(Product.PurchaseError.purchaseNotAllowed),
            forAPI: .purchase
        )

        self.continueAfterFailure = true
        do {
            try await self.purchaseMonthlyOffering()
            fail("Expected error")
        } catch {
            expect(error).to(matchError(ErrorCode.purchaseNotAllowedError))
        }
    }

    #if swift(>=5.9)
    @available(iOS 17.0, tvOS 17.0, watchOS 10.0, macOS 14.0, *)
    func testPurchaseCancellationsAreReportedCorrectly() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        try AvailabilityChecks.simulatedCancellationWithSKTestWorksOrSkipTest()

        try await self.testSession.setSimulatedError(.generic(.userCancelled), forAPI: .purchase)

        let (_, info, cancelled) = try await self.purchases.purchase(package: self.monthlyPackage)
        expect(info.entitlements.active).to(beEmpty())
        expect(cancelled) == true
    }
    #endif

    func testPurchaseMadeBeforeLogInIsRetainedAfter() async throws {
        try await self.purchaseMonthlyOffering()

        let anonUserID = try self.purchases.appUserID
        let identifiedUserID = "\(#function)_\(anonUserID)_".replacingOccurrences(of: "RCAnonymous", with: "")

        let (identifiedCustomerInfo, created) = try await self.purchases.logIn(identifiedUserID)
        expect(created) == true
        try await self.verifyEntitlementWentThrough(identifiedCustomerInfo)
    }

    func testPurchaseMadeBeforeLogInWithExistingUserIsNotRetainedUnlessRestoreCalled() async throws {
        let existingUserID = "\(UUID().uuidString)"

        // log in to create the user, then log out
        let (originalCustomerInfo, createdInitialUser) = try await self.purchases.logIn(existingUserID)
        self.assertNoPurchases(originalCustomerInfo)
        expect(createdInitialUser) == true

        let anonymousCustomerInfo = try await self.purchases.logOut()
        self.assertNoPurchases(anonymousCustomerInfo)

        // purchase as anonymous user, then log in
        try await self.purchaseMonthlyOffering()

        let (customerInfo, created) = try await self.purchases.logIn(existingUserID)
        expect(created) == false
        self.assertNoPurchases(customerInfo)

        let restoredCustomerInfo = try await self.purchases.restorePurchases()
        try await self.verifyEntitlementWentThrough(restoredCustomerInfo)
    }

    func testPurchaseAsIdentifiedThenLogOutThenRestoreGrantsEntitlements() async throws {
        let existingUserID = UUID().uuidString

        _ = try await self.purchases.logIn(existingUserID)
        try await self.purchaseMonthlyOffering()

        var customerInfo = try await self.purchases.logOut()
        self.assertNoPurchases(customerInfo)

        customerInfo = try await self.purchases.restorePurchases()
        try await self.verifyEntitlementWentThrough(customerInfo)
    }

    func testPurchaseWithAskToBuyPostsReceipt() async throws {
        // `SKTestSession` ignores the override done by `Purchases.simulatesAskToBuyInSandbox = true`
        self.testSession.askToBuyEnabled = true

        _ = try await self.purchases.logIn(UUID().uuidString)

        do {
            try await self.purchaseMonthlyOffering()
            XCTFail("Expected payment to be deferred")
        } catch ErrorCode.paymentPendingError { /* Expected error */ }

        self.assertNoPurchases(try XCTUnwrap(self.purchasesDelegate.customerInfo))

        let transaction = try XCTUnwrap(self.testSession.allTransactions().onlyElement)

        try self.testSession.approveAskToBuyTransaction(identifier: transaction.identifier)

        // In JWS mode, transaction takes a bit longer to be processed after `approveAskToBuyTransaction`
        // We need to wait so `restorePurchases` actually posts it.
        try await self.waitUntilUnfinishedTransactions { $0 == 1 }

        let customerInfo = try await self.purchases.restorePurchases()
        try await self.verifyEntitlementWentThrough(customerInfo)
    }

    func testLogInReturnsCreatedTrueWhenNewAndFalseWhenExisting() async throws {
        let anonUserID = try self.purchases.appUserID
        let identifiedUserID = "\(#function)_\(anonUserID)".replacingOccurrences(of: "RCAnonymous", with: "")

        var (_, created) = try await self.purchases.logIn(identifiedUserID)
        expect(created) == true

        _ = try await self.purchases.logOut()

        (_, created) = try await self.purchases.logIn(identifiedUserID)
        expect(created) == false
    }

    func testLogInThenLogInAsAnotherUserWontTransferPurchases() async throws {
        let userID1 = UUID().uuidString
        let userID2 = UUID().uuidString

        _ = try await self.purchases.logIn(userID1)
        try await self.purchaseMonthlyOffering()

        testSession.clearTransactions()

        let (identifiedCustomerInfo, _) = try await self.purchases.logIn(userID2)
        self.assertNoPurchases(identifiedCustomerInfo)

        let currentCustomerInfo = try XCTUnwrap(self.purchasesDelegate.customerInfo)

        expect(currentCustomerInfo.originalAppUserId) == userID2
        self.assertNoPurchases(currentCustomerInfo)
    }

    func testRenewalsOnASeparateUserDontTransferPurchases() async throws {
        let prefix = UUID().uuidString
        try await self.verifyRenewalDoesNotTransferPurchases(from: "\(prefix)-user-1", to: "\(prefix)-user-2")
    }

    func testUserCanMakePurchaseAfterTransferBlocked() async throws {
        let prefix = UUID().uuidString
        let userID1 = "\(prefix)-user-1"
        let userID2 = "\(prefix)-user-2"
        try await self.verifyRenewalDoesNotTransferPurchases(from: userID1, to: userID2)

        self.logger.clearMessages()
        let currentCustomerInfo = try await self.purchaseMonthlyOffering().customerInfo
        try await self.verifyReceiptIsEventuallyPosted()
        expect(currentCustomerInfo.originalAppUserId) == userID2
        expect(currentCustomerInfo.entitlements.all).toNot(beEmpty())

        // The new purchase transfers the subscription away from user 1.
        let user1CustomerInfo = try await self.purchases.logIn(userID1).customerInfo
        self.assertNoPurchases(user1CustomerInfo)
    }

    func testPurchaseAfterSigningIntoNewUser() async throws {
        try AvailabilityChecks.activeRepurchaseWithoutSKTestDialogWorksOrSkipTest()

        let prefix = UUID().uuidString
        let userID1 = "\(prefix)-user-1"
        let userID2 = "\(prefix)-user-2"

        let anonymousUser = try self.purchases.appUserID

        // 1. Purchase with user 1
        let user1CustomerInfo = try await self.purchases.logIn(userID1).customerInfo
        expect(user1CustomerInfo.originalAppUserId) == anonymousUser
        try await self.purchaseMonthlyOffering()

        // 2. Change to user 2
        let (identifiedCustomerInfo, _) = try await self.purchases.logIn(userID2)
        self.assertNoPurchases(identifiedCustomerInfo)

        // 3. Purchase again and verify user gets entitlement
        let newCustomerInfo = try await self.purchaseMonthlyOffering().customerInfo
        expect(newCustomerInfo.originalAppUserId) == userID2
    }

    func testLogOutRemovesEntitlements() async throws {
        let anonUserID = try self.purchases.appUserID
        let identifiedUserID = "identified_\(anonUserID)".replacingOccurrences(of: "RCAnonymous", with: "")

        let (_, created) = try await self.purchases.logIn(identifiedUserID)
        expect(created) == true

        try await self.purchaseMonthlyOffering()

        let loggedOutCustomerInfo = try await self.purchases.logOut()
        self.assertNoPurchases(loggedOutCustomerInfo)
    }

    // MARK: - Trial or Intro Eligibility tests

    func testTrialEligibilityMakesNoNetworkRequests() async throws {
        try Self.verifyIntroEligibilityRequestStartedLogRegexMatchesActualLog()
        try await self.verifyReceiptIsPresentBeforeEligibilityChecking()

        let product = try await self.monthlyPackage.storeProduct

        self.logger.clearMessages()

        _ = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product)

        self.logger.verifyMessageWasNotLogged(
            regexPattern: Self.introEligibilityRequestStartedLogRegex
        )
    }

    func testEligibleForIntroBeforePurchase() async throws {
        try await self.verifyReceiptIsPresentBeforeEligibilityChecking()

        let product = try await self.monthlyPackage.storeProduct

        if Self.storeKitVersion == .storeKit2, #available(iOS 27.0, tvOS 27.0, macOS 27.0, watchOS 27.0, *) {
            let subscription = try XCTUnwrap(product.sk2Product?.subscription)
            try await asyncWait(description: "Intro eligibility did not reset for \(product.productIdentifier)",
                                timeout: .seconds(30)) {
                await subscription.isEligibleForIntroOffer
            }
            await self.resetSingleton()
        }

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product)
        expect(eligibility) == .eligible
    }

    func testEligibleForIntroBeforePurchaseForPackage() async throws {
        try await self.verifyReceiptIsPresentBeforeEligibilityChecking()

        let package = try await self.monthlyPackage

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(package: package)
        expect(eligibility) == .eligible
    }

    func testNoIntroOfferIfProductHasNoIntro() async throws {
        let product = try await XCTAsyncUnwrap(await self.monthlyNoIntroProduct)

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product)
        expect(eligibility) == .noIntroOfferExists
    }

    func testIneligibleForIntroAfterPurchase() async throws {
        setLongestTestSessionTimeRate(self.testSession)

        let product = try await self.shortestDurationProduct

        try await self.purchaseShortestDuration()

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product)
        expect(eligibility) == .ineligible
    }

    func testEligibleForIntroForDifferentProductAfterPurchase() async throws {
        try await self.purchaseMonthlyOffering()

        let product2 = try await self.annualPackage.storeProduct

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product2)

        expect(eligibility) == .eligible
    }

    func testIneligibleForIntroForDifferentProductInSameSubscriptionGroupAfterPurchase() async throws {
        if Self.storeKitVersion == .storeKit2, #unavailable(iOS 17.4) {
            XCTExpectFailure("This test does not pass with SK2 until iOS 17.4 (see FB11889732)")
        }

        let productWithNoTrial = try await self.product(Self.group3MonthlyNoTrialProductID)
        let productWithTrial = try await self.product(Self.group3MonthlyTrialProductID)

        _ = try await self.purchases.purchase(product: productWithNoTrial)

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: productWithTrial)
        expect(eligibility) == .ineligible
    }

    func testEligibleForIntroForDifferentProductInSameSubscriptionGroupAfterExpiration() async throws {
        let productWithNoTrial = try await self.product(Self.group3MonthlyNoTrialProductID)
        let productWithTrial = try await self.annualPackage.storeProduct

        let customerInfo = try await self.purchases.purchase(product: productWithNoTrial).customerInfo
        let entitlement = try XCTUnwrap(customerInfo.entitlements[Self.entitlementIdentifier])

        try await self.expireSubscription(entitlement)

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: productWithTrial)
        expect(eligibility) == .eligible
    }

    func testIneligibleForIntroForDifferentProductInSameSubscriptionGroupAfterTrialExpiration() async throws {
        let monthlyWithTrial = try await self.product(Self.group3YearlyTrialProductID)
        let annualWithTrial = try await self.product(Self.group3MonthlyTrialProductID)

        let customerInfo = try await self.purchases.purchase(product: monthlyWithTrial).customerInfo
        let entitlement = try XCTUnwrap(customerInfo.entitlements[Self.entitlementIdentifier])
        try await self.expireSubscription(entitlement)

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: annualWithTrial)
        expect(eligibility) == .ineligible
    }

    func testIneligibleForIntroAfterPurchaseExpires() async throws {
        setOneSecondIsOneDayTimeRate(self.testSession)

        let product = try await self.shortestDurationProduct

        // 1. Purchase monthly offering
        let customerInfo = try await self.purchaseShortestDuration().customerInfo

        // 2. Expire subscription
        let entitlement = try XCTUnwrap(customerInfo.entitlements[Self.entitlementIdentifier])
        try await self.expireSubscription(entitlement)

        // 3. Check eligibility
        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: product)
        expect(eligibility) == .ineligible
    }

    func testEligibleAfterPurchaseWithNoTrialExpires() async throws {
        let productWithNoIntro = try await self.monthlyNoIntroProduct
        let productWithIntro = try await self.monthlyPackage.storeProduct

        let customerInfo = try await self.purchases.purchase(product: productWithNoIntro).customerInfo
        let entitlement = try await self.verifyEntitlementWentThrough(customerInfo)

        try await self.expireSubscription(entitlement)
        try await self.verifySubscriptionExpired()

        let eligibility = try await self.purchases.checkTrialOrIntroDiscountEligibility(product: productWithIntro)
        expect(eligibility) == .eligible
    }

    // MARK: -

    func testExpireSubscription() async throws {
        setOneSecondIsOneDayTimeRate(self.testSession)

        let (_, created) = try await self.purchases.logIn(UUID().uuidString)
        expect(created) == true

        let customerInfo = try await self.purchaseShortestDuration().customerInfo
        let entitlement = try XCTUnwrap(customerInfo.entitlements.all[Self.entitlementIdentifier])

        try await self.expireSubscription(entitlement)
        try await self.verifySubscriptionExpired()
    }

    func testResubscribeAfterExpiration() async throws {
        if Self.storeKitVersion == .storeKit2 {
            try AvailabilityChecks.expiredRepurchaseWithSKTestWorksOrSkipTest()
        }

        @discardableResult
        func subscribe() async throws -> CustomerInfo {
            return try await self.purchaseMonthlyOffering().customerInfo
        }

        let (_, created) = try await self.purchases.logIn(UUID().uuidString)
        expect(created) == true

        // 1. Subscribe
        let customerInfo = try await subscribe()
        let entitlement = try XCTUnwrap(customerInfo.entitlements[Self.entitlementIdentifier])

        // 2. Expire subscription
        try await self.expireSubscription(entitlement)

        // 3. Resubscribe
        try await subscribe()
    }

    func testSubscribeAfterExpirationWhileAppIsClosed() async throws {
        // forceRenewalOfSubscription doesn't work well, so we use this instead
        setOneSecondIsOneDayTimeRate(self.testSession)

        func waitForNewPurchaseDate() async {
            // The backend uses the transaction purchase date as a way to disambiguate transactions.
            // Therefor we need to sleep to force these to have unique dates.
            try? await Task.sleep(nanoseconds: DispatchTimeInterval.seconds(3).nanoseconds)
        }

        // 1. Subscribe
        let customerInfo = try await self.purchaseMonthlyOffering().customerInfo
        let entitlement = try XCTUnwrap(customerInfo.entitlements[Self.entitlementIdentifier])

        // 2. Simulate closing app
        Purchases.clearSingleton()

        // 3. Force several renewals while app is closed.
        for _ in 0..<3 {
            await waitForNewPurchaseDate()
        }

        await waitForNewPurchaseDate()

        // 4. Expire subscription
        try await self.expireSubscription(entitlement)

        // 5. Re-open app
        await self.resetSingleton()

        // 6. Wait for pending transactions to be posted
        // Should be using self.waitUntilNoUnfinishedTransactions() but its been unreliable
        // Sleeping has been working for now
        try? await Task.sleep(nanoseconds: DispatchTimeInterval.seconds(5).nanoseconds)

        // 7. Purchase again
        self.logger.clearMessages()
        try await self.purchaseShortestDuration()

        // 8. Verify transaction is posted as a purchase.
        try await self.verifyReceiptIsEventuallyPosted()
        self.logger.verifyMessageWasLogged("(source: 'purchase')")
    }

    func testGetPromotionalOfferWithNoPurchasesReturnsIneligible() async throws {
        let product = try await self.monthlyPackage.storeProduct
        let discount = try XCTUnwrap(product.discounts.onlyElement)
        self.logger.clearMessages()

        do {
            _ = try await self.purchases.promotionalOffer(forProductDiscount: discount, product: product)
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }
        self.logger.verifyMessageWasNotLogged("API request started")
    }

    func testUserHasNoEligibleOffersByDefault() async throws {
        let (_, created) = try await self.purchases.logIn(UUID().uuidString)
        expect(created) == true

        let offerings = try await self.purchases.offerings()
        let product = try XCTUnwrap(offerings.current?.monthly?.storeProduct)
        let discount = try XCTUnwrap(product.discounts.onlyElement)

        expect(discount.offerIdentifier) == "com.revenuecat.monthly_4.99.1_free_week"

        let offers = await product.eligiblePromotionalOffers()
        expect(offers).to(beEmpty())
    }

    @available(iOS 15.2, tvOS 15.2, macOS 12.1, watchOS 8.3, *)
    func testApplyPromotionalOfferDuringSubscription() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        try AvailabilityChecks.activeRepurchaseWithoutSKTestDialogWorksOrSkipTest()

        let user = UUID().uuidString

        let (_, created) = try await self.purchases.logIn(user)
        expect(created) == true

        let product = try await self.monthlyNoIntroProduct

        // 1. Purchase subscription

        var customerInfo = try await self.purchases.purchase(product: product).customerInfo

        try await self.verifyEntitlementWentThrough(customerInfo)

        // 2. Get eligible offer

        let offers = await product.eligiblePromotionalOffers()
        expect(offers).to(haveCount(1))
        let offer = try XCTUnwrap(offers.first)

        // 3. Purchase offer

        customerInfo = try await self.purchases.purchase(product: product, promotionalOffer: offer).customerInfo

        // 4. Verify purchase went through

        try await self.verifyEntitlementWentThrough(customerInfo)
    }

    @available(iOS 15.2, tvOS 15.2, macOS 12.1, watchOS 8.3, *)
    func testPurchaseWithPromotionalOffer() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        if Self.storeKitVersion == .storeKit1 {
            try AvailabilityChecks.expiredPromotionalOfferWithoutSKTestDialogWorksOrSkipTest()
        } else {
            try AvailabilityChecks.expiredRepurchaseWithSKTestWorksOrSkipTest()
        }

        let user = UUID().uuidString

        let (_, created) = try await self.purchases.logIn(user)
        expect(created) == true

        let product = try await self.monthlyNoIntroProduct

        // 1. Purchase subscription

        var customerInfo = try await self.purchases.purchase(product: product).customerInfo
        var entitlement = try await self.verifyEntitlementWentThrough(customerInfo)

        // 2. Expire subscription

        try await self.expireSubscription(entitlement)
        try await self.verifySubscriptionExpired()

        // 3. Get eligible offer

        let offer = try await XCTAsyncUnwrap(await product.eligiblePromotionalOffers().onlyElement)

        // 4. Purchase with offer

        customerInfo = try await self.purchases.purchase(product: product, promotionalOffer: offer).customerInfo

        // 5. Verify offer was applied

        entitlement = try await self.verifyEntitlementWentThrough(customerInfo)
        let transaction = try await Self.findTransaction(for: product.productIdentifier)

        expect(entitlement.latestPurchaseDate) != entitlement.originalPurchaseDate
        expect(transaction.offerID) == offer.discount.offerIdentifier
        expect(transaction.offerType) == .promotional
        expect(transaction.appAccountToken?.uuidString) == user
    }

    @available(iOS 15.2, tvOS 15.2, macOS 12.1, watchOS 8.3, *)
    func testPurchaseWithPromotionalOfferWithNonUUIDappUserId() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        if Self.storeKitVersion == .storeKit1 {
            try AvailabilityChecks.expiredPromotionalOfferWithoutSKTestDialogWorksOrSkipTest()
        } else {
            try AvailabilityChecks.expiredRepurchaseWithSKTestWorksOrSkipTest()
        }

        let user = "not_a_uuid.\(UUID().uuidString)"

        let (_, created) = try await self.purchases.logIn(user)
        expect(created) == true

        let product = try await self.monthlyNoIntroProduct

        // 1. Purchase subscription

        var customerInfo = try await self.purchases.purchase(product: product).customerInfo
        var entitlement = try await self.verifyEntitlementWentThrough(customerInfo)

        // 2. Expire subscription

        try await self.expireSubscription(entitlement)
        try await self.verifySubscriptionExpired()

        // 3. Get eligible offer

        let offer = try await XCTAsyncUnwrap(await product.eligiblePromotionalOffers().onlyElement)

        // 4. Purchase with offer

        customerInfo = try await self.purchases.purchase(product: product, promotionalOffer: offer).customerInfo

        // 5. Verify offer was applied

        entitlement = try await self.verifyEntitlementWentThrough(customerInfo)
        let transaction = try await Self.findTransaction(for: product.productIdentifier)

        expect(entitlement.latestPurchaseDate) != entitlement.originalPurchaseDate
        expect(transaction.offerID) == offer.discount.offerIdentifier
        expect(transaction.offerType) == .promotional
        expect(transaction.appAccountToken) == nil
    }

    func testCustomerInfoStream() async throws {
        let purchases = try self.purchases
        let updates: Atomic<[CustomerInfo]> = .init([])

        let task = Task {
            for await info in purchases.customerInfoStream {
                updates.modify { $0.append(info) }
            }
        }
        defer { task.cancel() }

        try await asyncWait(timeout: .seconds(10)) {
            "Expected only one value initially: \($0 ?? [])"
        } until: {
            updates.value
        } condition: {
            $0.count == 1
        }

        let info = try await self.purchaseMonthlyProduct().customerInfo

        expect(updates.value).to(haveCount(2))
        expect(updates.value.last) === info
    }

    func testSandboxXcodePurchasesDoNotGrantProductionEntitlements() async throws {
        // 1. Purchase subscription
        try await self.purchaseMonthlyProduct()

        // 2. Relaunch in "production" mode
        Self.isSandbox = false
        await self.resetSingleton()

        // 3. Verify no subscriptions are active
        let customerInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        self.assertNoActiveSubscription(customerInfo)
    }

    func testVerifyPurchaseGrantsEntitlementsThroughOnRetryAfter429() async throws {
        // Ensure that the first two times POST /receipt is called, we mock a 429 error
        // and then proceed normally with the backend on subsequent requests
        let host = try XCTUnwrap(HTTPRequest.Path.serverHostURL.host)
        var stubbedRequestCount = 0
        stub(condition: isHost(host) && isPath("/v1/receipts")) { _ in
            stubbedRequestCount += 1

            // Fail the first two requests, allow subsequent requests to go through to the backend
            if stubbedRequestCount < 3 {

                if stubbedRequestCount == 2 {
                    HTTPStubs.removeAllStubs()
                }
                return Self.emptyTooManyRequestsResponse()
            }

            return .init()
        }

        let product = try await self.monthlyPackage.storeProduct
        let customerInfo = try await self.purchases.purchase(product: product).customerInfo

        try await self.verifyEntitlementWentThrough(customerInfo)
        expect(stubbedRequestCount).to(equal(2))
        expect(customerInfo.allPurchasedProductIdentifiers) == [
            product.productIdentifier
        ]
    }

    func testVerifyPurchaseDoesntGrantEntitlementsAfter429RetriesExhausted() async throws {
        // Ensure that each time POST /receipt is called, we mock a 429 error.
        // Track the purchase-initiated request by nonce so a separate receipt post from an SK1 queue
        // redelivery does not get counted as part of the original request's retry sequence.
        let purchaseRequest: Atomic<(nonce: String?, retryCounts: [String])> = .init((nil, []))
        let host = try XCTUnwrap(HTTPRequest.Path.serverHostURL.host)
        stub(condition: isHost(host) && isPath("/v1/receipts")) { request in
            let requestBody = request.ohhttpStubs_httpBody.flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }

            if requestBody?["initiation_source"] as? String == "purchase",
               let nonce = request.value(forHTTPHeaderField: HTTPClient.RequestHeader.nonce.rawValue),
               let retryCount = request.value(forHTTPHeaderField: HTTPClient.RequestHeader.retryCount.rawValue) {
                purchaseRequest.modify {
                    if $0.nonce == nil {
                        $0.nonce = nonce
                    }
                    if $0.nonce == nonce {
                        $0.retryCounts.append(retryCount)
                    }
                }
            }

            return Self.emptyTooManyRequestsResponse()
        }

        let product = try await self.product("com.revenuecat.monthly_4.99.1_week_intro")
        do {
            _ = try await self.purchases.purchase(product: product)
            fail("Expected purchases.purchase to fail after exhausting retry count with 429 responses")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(purchaseRequest.value.nonce).toNot(beNil())
        expect(purchaseRequest.value.retryCounts) == ["0", "1", "2", "3"]
    }

    func testVerifyPurchaseDoesntRetryIfIsRetryableHeaderIsFalse() async throws {
        // Ensure that the each time POST /receipt is called, we mock a 429 error with the 
        // Is-Retryable header as "false".
        // Only count the purchase-initiated request so a separate receipt post from an SK1 queue
        // redelivery does not get counted as a retry.
        let purchaseRequestCount: Atomic<Int> = .init(0)
        let host = try XCTUnwrap(HTTPRequest.Path.serverHostURL.host)
        stub(condition: isHost(host) && isPath("/v1/receipts")) { request in
            let requestBody = request.ohhttpStubs_httpBody.flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }
            if requestBody?["initiation_source"] as? String == "purchase" {
                purchaseRequestCount.modify { $0 += 1 }
            }

            return Self.emptyTooManyRequestsResponse(
                headers: [HTTPClient.ResponseHeader.isRetryable.rawValue: "false"]
            )
        }

        let product = try await self.monthlyPackage.storeProduct
        do {
            _ = try await self.purchases.purchase(product: product)
            fail("Expected purchases.purchase to fail with no retries when the Is-Retryable response header is false.")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(purchaseRequestCount.value).to(equal(1)) // 1 original request + 0 retries
    }

    #if canImport(UIKit) && !os(watchOS)
    @available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *)
    func testPurchasePackageWithConfirmInScene() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        let scene = try XCTUnwrap(UIApplication.shared.currentWindowScene)
        let package = try await self.monthlyPackage
        let params = PurchaseParams.Builder(package: package)
            .with(confirmInScene: scene)
            .build()

        let result = try await self.purchase(params: params, file: #file, line: #line)

        let transaction = try XCTUnwrap(result.transaction)
        try await self.verifyEntitlementWentThrough(result.customerInfo)
        try await self.verifyTransactionWasFinished(transaction)
    }
    #endif

    func testSK1ProductId() async throws {
        let id = "\(Self.productIDWithBillingPlans)"
        let product = try await self.product(id)
        expect(product.productIdentifier).to(equal(id))
        expect(product.id).to(equal(id))
    }
}

private extension BaseStoreKitIntegrationTests {

    func verifyReceiptIsPresentBeforeEligibilityChecking() async throws {
        if Self.storeKitVersion == .storeKit1 {
            // SK1 implementation relies on the receipt being loaded already.
            // See `TrialOrIntroPriceEligibilityChecker.sk1CheckEligibility`
            _ = try await self.purchases.restorePurchases()
        }
    }

    static func emptyTooManyRequestsResponse(
        headers: [String: String]? = nil
    ) -> HTTPStubsResponse {
        // `HTTPStubsResponse` doesn't have value semantics, it's a mutable class!
        // This creates a new response each time so modifications in one test don't affect others.
        return .init(data: Data(),
                     statusCode: 429,
                     headers: headers)
    }
}

private extension StoreKit1IntegrationTests {

    func verifyRenewalDoesNotTransferPurchases(
        from userID1: String,
        to userID2: String,
        file: FileString = #file,
        line: UInt = #line
    ) async throws {
        // Keep automatic renewals from racing the switch to user 2.
        setLongestTestSessionTimeRate(self.testSession)
        let anonymousUser = try self.purchases.appUserID
        let user1CustomerInfo = try await self.purchases.logIn(userID1).customerInfo
        self.assertNoPurchases(user1CustomerInfo)
        expect(user1CustomerInfo.originalAppUserId) == anonymousUser

        // Use the configured StoreKit implementation for this inherited SK1/SK2 test.
        let product = try await self.shortestDurationProduct
        let purchase = try await self.purchaseShortestDuration(product: product)
        let original = try XCTUnwrap(purchase.transaction)

        let (identifiedCustomerInfo, _) = try await self.purchases.logIn(userID2)
        self.assertNoPurchases(identifiedCustomerInfo)

        let originalID = try await pollUnwrap(
            file: file,
            line: line,
            timeout: .seconds(5),
            description: "Expected a numeric StoreKit test transaction identifier"
        ) {
            await MainActor.run { self.storeKitIdentifier(for: original).flatMap(UInt.init) }
        }

        try require(file: file, line: line, self.testSession.timeRate).to(equal(.automaticRenewalSuppression))
        self.logger.clearMessages()
        let existingIDs = Set(self.testSession.allTransactions().map(\.identifier))
        try self.testSession.forceRenewalOfSubscription(productIdentifier: original.productIdentifier)
        let renewal = try await pollUnwrap(
            file: file,
            line: line,
            timeout: .seconds(10),
            description: "StoreKit did not create the expected renewal transaction"
        ) {
            await MainActor.run {
                self.testSession.allTransactions().first {
                    !existingIDs.contains($0.identifier)
                        && $0.originalTransactionIdentifier == originalID
                        && $0.productIdentifier == original.productIdentifier
                }
            }
        }

        try await self.verifyRenewalReceiptPost(renewal, appUserID: userID2, file: file, line: line)

        let currentCustomerInfo = try await self.purchases.customerInfo(fetchPolicy: .fetchCurrent)
        expect(currentCustomerInfo.originalAppUserId) == userID2
        self.assertNoPurchases(currentCustomerInfo)
    }

    func verifyRenewalReceiptPost(
        _ renewal: SKTestTransaction,
        appUserID: String,
        file: FileString,
        line: UInt
    ) async throws {
        try await self.logger.verifyMessageIsEventuallyLogged(
            Self.finishingSpecificTransactionLog(
                transactionId: String(renewal.identifier),
                productId: renewal.productIdentifier
            ),
            level: .info,
            timeout: .seconds(10),
            file: file,
            line: line
        )

        try await self.logger.verifyMessageIsEventuallyLogged(
            "Enqueing network operation 'PostReceiptDataOperation' with cache key: "
                + "'PostReceiptDataOperation \(appUserID)-false-",
            level: .verbose,
            timeout: .seconds(10),
            file: file,
            line: line
        )
        try await self.logger.verifyMessageIsEventuallyLogged(
            regexPattern: "PostReceiptDataOperation: Posting (StoreKit 2 )?receipt \\(source: 'queue'\\)",
            level: .debug,
            timeout: .seconds(10),
            file: file,
            line: line
        )
        try await self.verifyReceiptIsEventuallyPosted(timeout: .seconds(10), file: file, line: line)
        self.logger.verifyMessageWasLogged(
            "API request completed: POST '/v1/receipts'",
            level: .debug,
            file: file,
            line: line
        )
    }

    /// Verifies that our test regex (`introEligibilityRequestStartedLogRegex`) actually matches the string
    /// `description` of the HTTP request used for the `POST /get_intro_eligibility` request. This gives us a bit
    /// more confidence that an actual HTTP request would be caught by our test, since we're testing for the absence
    /// of the log line.
    static func verifyIntroEligibilityRequestStartedLogRegexMatchesActualLog(
        file: FileString = #file,
        line: UInt = #line
    ) throws {
        let request = HTTPRequest(
            method: .post(EmptyRequestBody()),
            path: .getIntroEligibility(appUserID: "test-app-user-id")
        )
        let message = Strings.network.api_request_started(request).description
        let regex = try NSRegularExpression(pattern: Self.introEligibilityRequestStartedLogRegex)
        let range = NSRange(location: 0, length: message.utf16.count)

        expect(
            file: file,
            line: line,
            regex.firstMatch(in: message, options: [], range: range)
        ).toNot(
            beNil(),
            description: "Expected intro eligibility request matcher to match actual log: \(message)"
        )
    }

    struct EmptyRequestBody: HTTPRequestBody {}

}
