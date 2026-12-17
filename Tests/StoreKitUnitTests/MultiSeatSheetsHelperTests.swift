//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatSheetsHelperTests.swift
//
//  Created by Will Taylor on 11/13/26.

import Foundation
import Nimble
@testable @_spi(Experimental) import RevenueCat
import StoreKit
import XCTest

#if ((os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)) || (os(macOS) && canImport(AppKit))
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@available(iOS 15.0, macOS 12.0, *)
class MultiSeatSheetsHelperTests: StoreKitConfigTestCase {

    private static let originalTransactionID: UInt64 = 1_000_000_123

    private var presenter: MockMultiSeatSheetPresenter!
    private var transactionFetcher: MockStoreKit2TransactionFetcher!
    private var eligibilityChecker: MockMultiSeatDataSharingConsentEligibilityChecker!

    override func setUp() async throws {
        try await super.setUp()
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()
        self.presenter = MockMultiSeatSheetPresenter()
        self.eligibilityChecker = MockMultiSeatDataSharingConsentEligibilityChecker()
        self.transactionFetcher = MockStoreKit2TransactionFetcher()
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = Self.originalTransactionID
    }
}

#if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
// MARK: - UIKit Functions
@available(iOS 15.0, *)
extension MultiSeatSheetsHelperTests {
    // --- Validation
    @MainActor
    @available(iOS 27.3, *)
    func testThrowsWhenStoreKit1IsConfigured() async throws {
        let helper = self.makeHelper(storeKitVersion: .storeKit1)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.presentInvitationSheet(helper: helper, product: product)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    #if compiler(>=6.4.4)
    @MainActor
    @available(iOS 27.3, *)
    func testDoesNotThrowWhenCompiledWithCompiler6_4_4OrNewer() async throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        try await self.presentInvitationSheetForValidMultiSeatProduct()

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }
    #endif

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsForTestStoreProduct() async throws {
        let helper = self.makeHelper()
        let product = TestStoreProduct(
            localizedTitle: "Product",
            price: 3.99,
            currencyCode: "USD",
            localizedPriceString: "$3.99",
            productIdentifier: "product",
            productType: .autoRenewableSubscription,
            localizedDescription: "Description",
            subscriptionGroupIdentifier: "group",
            locale: Locale(identifier: "en_US")
        ).toStoreProduct()

        do {
            try await self.presentInvitationSheet(helper: helper, product: product)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unsupportedError))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsForProductWithInstallments() async throws {
        let helper = self.makeHelper()
        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: "\(Self.productIDWithBillingPlans):monthly")
        expect(storeProduct.installmentsInfo).toNot(beNil())

        do {
            try await self.presentInvitationSheet(helper: helper, product: storeProduct)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unsupportedError))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsForProductWithoutSubscriptionGroupIdentifier() async throws {
        let helper = self.makeHelper()
        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: "com.revenuecat.consumable")
        expect(storeProduct.subscriptionGroupIdentifier).to(beNil())

        do {
            try await self.presentInvitationSheet(helper: helper, product: storeProduct)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unsupportedError))
            expect(error.localizedDescription).to(contain("subscription group identifier is missing"))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsForNonStoreKit2Product() async throws {
        // The override would otherwise let the product pass, so the error must come from the SK2 check.
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk1Product: MockSK1Product(
            mockProductIdentifier: "com.revenuecat.sk1_subscription",
            mockSubscriptionGroupIdentifier: "group"
        ))

        do {
            try await self.presentInvitationSheet(helper: helper, product: product)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unsupportedError))
            expect(error.localizedDescription).to(contain("not StoreKit 2 products"))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsForProductThatDoesNotSupportMultiSeatPurchases() async throws {
        let helper = self.makeHelper()
        let sk2Product = try await self.fetchSk2Product()
        #if compiler(>=6.4.4)
        expect(sk2Product.supportsMultiSeatPurchase) == false
        #endif

        do {
            try await self.presentInvitationSheet(helper: helper, product: StoreProduct(sk2Product: sk2Product))
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unsupportedError))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    // --- Presentation

    @MainActor
    @available(iOS 27.3, *)
    func testSuccessfullyPresentsInvitationSheet() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())
        let controller = UIViewController()

        try await self.presentInvitationSheet(helper: helper, product: product, controller: controller)

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
        expect(self.presenter.invitationSheetInvocations.first?.originalTransactionID) == Self.originalTransactionID
        expect(self.presenter.invitationSheetInvocations.first?.controller) === controller
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPresentsInvitationSheetForProductInADifferentSubscriptionGroup() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: "com.revenuecat.annual_39.99_no_trial")

        try await self.presentInvitationSheet(helper: helper, product: storeProduct)

        expect(self.presenter.invitationSheetInvocations.map(\.originalTransactionID)) == [
            Self.originalTransactionID
        ]
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "4BB746BD"
        ]
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsWhenThereIsNoActiveSubscriptionInTheSubscriptionGroup() async throws {
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = nil

        do {
            try await self.presentInvitationSheetForValidMultiSeatProduct()
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.itemNotPurchasedError))
        }

        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDoesNotLookUpOriginalTransactionIDWhenValidationFails() async throws {
        let helper = self.makeHelper(storeKitVersion: .storeKit1)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.presentInvitationSheet(helper: helper, product: product)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
    }

    // --- Error mapping

    @MainActor
    @available(iOS 27.3, *)
    func testDoesNotThrowWhenUserCancels() async throws {
        try await self.presentInvitationSheet(simulatedPresenterError: StoreKitError.userCancelled)

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testMapsNetworkStoreKitErrorToNetworkError() async throws {
        do {
            try await self.presentInvitationSheet(
                simulatedPresenterError: StoreKitError.networkError(URLError(.notConnectedToInternet))
            )
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.networkError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testMapsSystemStoreKitErrorToStoreProblemError() async throws {
        do {
            try await self.presentInvitationSheet(
                simulatedPresenterError: StoreKitError.systemError(NSError(domain: "test", code: 1))
            )
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    #if compiler(>=6.4)
    @MainActor
    @available(iOS 27.3, *)
    func testMapsInvalidPresentationContextStoreKitErrorToStoreProblemError() async throws {
        do {
            try await self.presentInvitationSheet(simulatedPresenterError: StoreKitError.invalidPresentationContext)
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }
    #endif

    @MainActor
    @available(iOS 27.3, *)
    func testMapsNonStoreKitErrorToUnknownError() async throws {
        do {
            try await self.presentInvitationSheet(simulatedPresenterError: NSError(domain: "test", code: 1))
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testThrowsWhenTaskIsCancelled() async throws {
        // A cancelled task must not be treated like the user dismissing the sheet.
        do {
            try await self.presentInvitationSheet(simulatedPresenterError: CancellationError())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }
}
#endif

// MARK: - UIKit Data Sharing Consent Sheet

// Like the eligibility tests, these need Swift 6.4.4 (Xcode 27.3): before it, `validateCanPresentMultiSeatSheet`
// always throws `unsupportedError`.
#if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit) && compiler(>=6.4.4)
@available(iOS 15.0, *)
extension MultiSeatSheetsHelperTests {

    // --- Presentation

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetIsPresentedWhenEligible() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())
        let controller = UIViewController()

        try await self.presentDataSharingConsentSheet(helper: helper, product: product, controller: controller)

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
        expect(self.presenter.dataSharingConsentSheetInvocations.first?.originalTransactionID)
            == Self.originalTransactionID
        expect(self.presenter.dataSharingConsentSheetInvocations.first?.controller) === controller
        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    // --- Eligibility

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetThrowsIneligibleErrorForEveryIneligibilityReason() async throws {
        let reasons: [MultiSeatDataSharingConsentEligibility] = [
            .alreadyConsented,
            .noOwnedActiveSubscription,
            .notAppleManaged
        ]

        for reason in reasons {
            self.eligibilityChecker.stubbedResult = .success(reason)

            do {
                try await self.presentDataSharingConsentSheetForValidMultiSeatProduct()
                fail("Expected presenting the data sharing consent sheet to throw for \(reason)")
            } catch {
                expect(error).to(matchError(ErrorCode.ineligibleError))
            }
        }

        expect(self.eligibilityChecker.invocations) == Array(repeating: Self.originalTransactionID, count: 3)
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    // --- Eligibility check errors

    // Error mapping for the eligibility check is covered by the `testDataSharingConsentEligibility...` tests.

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetThrowsEligibilityCheckErrorWithoutPresentingTheSheet() async throws {
        let error = await self.presentDataSharingConsentSheet(
            simulatedEligibilityCheckError: StoreKitError.networkError(URLError(.notConnectedToInternet))
        )

        expect(error).to(matchError(ErrorCode.networkError))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetThrowsWhenEligibilityCheckThrowsUserCancelled() async throws {
        // Only dismissing the sheet counts as a cancellation that isn't an error. The eligibility
        // check runs before the sheet is shown, so its errors are always surfaced.
        let error = await self.presentDataSharingConsentSheet(
            simulatedEligibilityCheckError: StoreKitError.userCancelled
        )

        expect(error).to(matchError(ErrorCode.purchaseCancelledError))
    }

    // --- Validation and original transaction ID lookup

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetDoesNotCheckEligibilityWhenValidationFails() async throws {
        let helper = self.makeHelper(storeKitVersion: .storeKit1)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.presentDataSharingConsentSheet(helper: helper, product: product)
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
        expect(self.eligibilityChecker.invocations).to(beEmpty())
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    // --- Error mapping

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetDoesNotThrowWhenUserCancels() async throws {
        try await self.presentDataSharingConsentSheet(simulatedPresenterError: StoreKitError.userCancelled)

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetMapsNetworkStoreKitErrorToNetworkError() async throws {
        do {
            try await self.presentDataSharingConsentSheet(
                simulatedPresenterError: StoreKitError.networkError(URLError(.notConnectedToInternet))
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.networkError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetMapsSystemStoreKitErrorToStoreProblemError() async throws {
        do {
            try await self.presentDataSharingConsentSheet(
                simulatedPresenterError: StoreKitError.systemError(NSError(domain: "test", code: 1))
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetMapsInvalidPresentationContextStoreKitErrorToStoreProblemError() async throws {
        do {
            try await self.presentDataSharingConsentSheet(
                simulatedPresenterError: StoreKitError.invalidPresentationContext
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetMapsNonStoreKitErrorToUnknownError() async throws {
        do {
            try await self.presentDataSharingConsentSheet(
                simulatedPresenterError: NSError(domain: "test", code: 1)
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDataSharingConsentSheetThrowsWhenTaskIsCancelled() async throws {
        // A cancelled task must not be treated like the user dismissing the sheet.
        do {
            try await self.presentDataSharingConsentSheet(simulatedPresenterError: CancellationError())
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }
}

@available(iOS 15.0, *)
private extension MultiSeatSheetsHelperTests {

    /// Presents the data sharing consent sheet, rethrowing any error thrown by the helper.
    @available(iOS 27.3, *)
    @MainActor
    func presentDataSharingConsentSheet(
        helper: MultiSeatSheetsHelper,
        product: StoreProduct,
        controller: UIViewController? = nil
    ) async throws {
        try await helper.presentMultiSeatDataSharingConsentSheet(
            for: product,
            from: controller ?? UIViewController()
        )
    }

    /// Presents the data sharing consent sheet for a valid multi-seat product while the presenter
    /// throws `simulatedPresenterError`, rethrowing the error thrown by the helper.
    @available(iOS 27.3, *)
    @MainActor
    func presentDataSharingConsentSheet(simulatedPresenterError: Error) async throws {
        self.presenter.stubbedDataSharingConsentSheetError = simulatedPresenterError
        try await self.presentDataSharingConsentSheetForValidMultiSeatProduct()
    }

    /// Presents the data sharing consent sheet for a valid multi-seat product while the eligibility check
    /// throws `simulatedEligibilityCheckError`, and returns the error thrown by the helper.
    ///
    /// Also checks that the eligibility check ran once with the original transaction ID, and that the sheet
    /// was not presented.
    @available(iOS 27.3, *)
    @MainActor
    func presentDataSharingConsentSheet(simulatedEligibilityCheckError: Error) async -> Error? {
        self.eligibilityChecker.stubbedResult = .failure(simulatedEligibilityCheckError)

        var thrownError: Error?
        do {
            try await self.presentDataSharingConsentSheetForValidMultiSeatProduct()
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            thrownError = error
        }

        expect(thrownError).to(beAKindOf(PurchasesError.self))
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())

        return thrownError
    }

    /// Presents the data sharing consent sheet for a product that passes every validation check,
    /// rethrowing any error thrown by the helper.
    @available(iOS 27.3, *)
    @MainActor
    func presentDataSharingConsentSheetForValidMultiSeatProduct() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        try await self.presentDataSharingConsentSheet(helper: helper, product: product)
    }
}
#endif

// MARK: - Helpers

@available(iOS 15.0, macOS 12.0, *)
private extension MultiSeatSheetsHelperTests {

    func makeHelper(
        storeKitVersion: StoreKitVersion = .storeKit2,
        supportsMultiSeatPurchaseOverride: Bool? = nil
    ) -> MultiSeatSheetsHelper {
        return MultiSeatSheetsHelper(
            systemInfo: MockSystemInfo(
                finishTransactions: true,
                storeKitVersion: storeKitVersion
            ),
            transactionFetcher: self.transactionFetcher,
            multiSeatSheetPresenter: self.presenter,
            multiSeatDataSharingConsentEligibilityChecker: self.eligibilityChecker,
            supportsMultiSeatPurchaseCalculator: .init(overrideValue: supportsMultiSeatPurchaseOverride)
        )
    }

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    /// Presents the invitation sheet, rethrowing any error thrown by the helper.
    @available(iOS 27.3, *)
    @MainActor
    func presentInvitationSheet(
        helper: MultiSeatSheetsHelper,
        product: StoreProduct,
        controller: UIViewController? = nil
    ) async throws {
        try await helper.presentMultiSeatInvitationSheet(
            for: product,
            from: controller ?? UIViewController()
        )
    }

    /// Presents the invitation sheet for a valid multi-seat product while the presenter
    /// throws `simulatedPresenterError`, rethrowing the error thrown by the helper.
    ///
    /// This can be replaced with SKTest's simulated error functionality in the future if/when
    /// SKTest introduces support for simulated errors when displaying the multiseat sheets.
    @available(iOS 27.3, *)
    @MainActor
    func presentInvitationSheet(simulatedPresenterError: Error) async throws {
        self.presenter.stubbedInvitationSheetError = simulatedPresenterError
        try await self.presentInvitationSheetForValidMultiSeatProduct()
    }

    /// Presents the invitation sheet for a product that passes every validation check other than
    /// the compiler version check, rethrowing any error thrown by the helper.
    @available(iOS 27.3, *)
    @MainActor
    func presentInvitationSheetForValidMultiSeatProduct() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        try await self.presentInvitationSheet(helper: helper, product: product)
    }
    #endif

}

// MARK: - AppKit Functions

// On macOS, the `#available(macOS 27.3, *)` check in `setUp` tests the host OS, not the SDK the tests were
// built with. Before Swift 6.4.4 (Xcode 27.3), `validateCanPresentMultiSeatSheet` always throws
// `unsupportedError`, so these tests would fail on a macOS 27.3+ host when built with an older Xcode.
#if os(macOS) && canImport(AppKit) && compiler(>=6.4.4)
@available(macOS 12.0, *)
extension MultiSeatSheetsHelperTests {

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentsInvitationSheetFromWindowWithOriginalTransactionID() async throws {
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())
        let window = NSWindow()

        try await self.makeHelper(supportsMultiSeatPurchaseOverride: true)
            .presentMultiSeatInvitationSheet(for: product, from: window)

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
        expect(self.presenter.invitationSheetInvocations.first?.window) === window
        expect(self.presenter.invitationSheetInvocations.first?.originalTransactionID) == Self.originalTransactionID
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDoesNotPresentWhenValidationFails() async throws {
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.makeHelper(storeKitVersion: .storeKit1)
                .presentMultiSeatInvitationSheet(for: product, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDoesNotPresentWhenThereIsNoActiveSubscriptionInTheSubscriptionGroup() async throws {
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = nil
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.makeHelper(supportsMultiSeatPurchaseOverride: true)
                .presentMultiSeatInvitationSheet(for: product, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.itemNotPurchasedError))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDoesNotThrowWhenUserCancels() async throws {
        self.presenter.stubbedInvitationSheetError = StoreKitError.userCancelled
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        try await self.makeHelper(supportsMultiSeatPurchaseOverride: true)
            .presentMultiSeatInvitationSheet(for: product, from: NSWindow())

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitThrowsMappedPresenterError() async throws {
        self.presenter.stubbedInvitationSheetError = StoreKitError.networkError(URLError(.notConnectedToInternet))
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.makeHelper(supportsMultiSeatPurchaseOverride: true)
                .presentMultiSeatInvitationSheet(for: product, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.networkError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitThrowsWhenTaskIsCancelled() async throws {
        // A cancelled task must not be treated like the user dismissing the sheet.
        self.presenter.stubbedInvitationSheetError = CancellationError()
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.makeHelper(supportsMultiSeatPurchaseOverride: true)
                .presentMultiSeatInvitationSheet(for: product, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.invitationSheetInvocations).to(haveCount(1))
    }

}
#endif

// MARK: - AppKit Data Sharing Consent Sheet

// Like the AppKit invitation sheet tests above, these need Swift 6.4.4 (Xcode 27.3).
// The error mapping shared with UIKit is covered by the UIKit data sharing consent sheet tests.
#if os(macOS) && canImport(AppKit) && compiler(>=6.4.4)
@available(macOS 12.0, *)
extension MultiSeatSheetsHelperTests {

    // --- Presentation

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetIsPresentedFromWindowWhenEligible() async throws {
        let window = NSWindow()

        try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct(window: window)

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
        expect(self.presenter.dataSharingConsentSheetInvocations.first?.originalTransactionID)
            == Self.originalTransactionID
        expect(self.presenter.dataSharingConsentSheetInvocations.first?.window) === window
        expect(self.presenter.invitationSheetInvocations).to(beEmpty())
    }

    // --- Eligibility

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetThrowsIneligibleErrorForEveryIneligibilityReason() async throws {
        let reasons: [MultiSeatDataSharingConsentEligibility] = [
            .alreadyConsented,
            .noOwnedActiveSubscription,
            .notAppleManaged
        ]

        for reason in reasons {
            self.eligibilityChecker.stubbedResult = .success(reason)

            do {
                try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()
                fail("Expected presenting the data sharing consent sheet to throw for \(reason)")
            } catch {
                expect(error).to(matchError(ErrorCode.ineligibleError))
            }
        }

        expect(self.eligibilityChecker.invocations) == Array(repeating: Self.originalTransactionID, count: 3)
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetThrowsEligibilityCheckErrorWithoutPresentingTheSheet() async throws {
        self.eligibilityChecker.stubbedResult = .failure(StoreKitError.networkError(URLError(.notConnectedToInternet)))

        do {
            try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.networkError))
        }

        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    // --- Validation and original transaction ID lookup

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetDoesNotCheckEligibilityWhenValidationFails() async throws {
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            try await self.makeHelper(storeKitVersion: .storeKit1)
                .presentMultiSeatDataSharingConsentSheet(for: product, from: NSWindow())
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
        expect(self.eligibilityChecker.invocations).to(beEmpty())
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetDoesNotCheckEligibilityWithoutAnActiveSubscription() async throws {
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = nil

        do {
            try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.itemNotPurchasedError))
        }

        expect(self.eligibilityChecker.invocations).to(beEmpty())
        expect(self.presenter.dataSharingConsentSheetInvocations).to(beEmpty())
    }

    // --- Error mapping

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetDoesNotThrowWhenUserCancels() async throws {
        self.presenter.stubbedDataSharingConsentSheetError = StoreKitError.userCancelled

        try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetThrowsMappedPresenterError() async throws {
        self.presenter.stubbedDataSharingConsentSheetError = StoreKitError.networkError(
            URLError(.notConnectedToInternet)
        )

        do {
            try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.networkError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitDataSharingConsentSheetThrowsWhenTaskIsCancelled() async throws {
        // A cancelled task must not be treated like the user dismissing the sheet.
        self.presenter.stubbedDataSharingConsentSheetError = CancellationError()

        do {
            try await self.presentAppKitDataSharingConsentSheetForValidMultiSeatProduct()
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.unknownError))
        }

        expect(self.presenter.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

}

@available(macOS 12.0, *)
private extension MultiSeatSheetsHelperTests {

    /// Presents the data sharing consent sheet from `window` for a product that passes every validation check,
    /// rethrowing any error thrown by the helper.
    @available(macOS 27.3, *)
    @MainActor
    func presentAppKitDataSharingConsentSheetForValidMultiSeatProduct(window: NSWindow? = nil) async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        try await helper.presentMultiSeatDataSharingConsentSheet(for: product, from: window ?? NSWindow())
    }
}
#endif

// MARK: - Data Sharing Consent Eligibility

// Like the AppKit tests above, these need Swift 6.4.4 (Xcode 27.3): before it, `validateCanPresentMultiSeatSheet`
// always throws `unsupportedError`, and StoreKit's eligibility type doesn't exist.
#if (os(iOS) || os(macOS)) && compiler(>=6.4.4)
@available(iOS 15.0, macOS 12.0, *)
extension MultiSeatSheetsHelperTests {

    // --- Result

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityChecksTheActiveSubscriptionsOriginalTransactionID() async throws {
        let eligibility = try await self.dataSharingConsentEligibilityForValidMultiSeatProduct()

        expect(eligibility) == .eligible
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityReturnsEveryIneligibilityReasonWithoutThrowing() async throws {
        let reasons: [MultiSeatDataSharingConsentEligibility] = [
            .alreadyConsented,
            .noOwnedActiveSubscription,
            .notAppleManaged
        ]

        for reason in reasons {
            self.eligibilityChecker.stubbedResult = .success(reason)

            let eligibility = try await self.dataSharingConsentEligibilityForValidMultiSeatProduct()

            expect(eligibility) == reason
            expect(eligibility.isEligible) == false
        }
    }

    // --- Eligibility check error mapping

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityPassesThroughPurchasesError() async throws {
        let error = await self.dataSharingConsentEligibility(
            simulatedEligibilityCheckError: ErrorUtils.unsupportedError(message: "Requires Xcode 27.3")
        )

        expect(error).to(matchError(ErrorCode.unsupportedError))
        expect(error?.localizedDescription).to(contain("Requires Xcode 27.3"))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsNetworkStoreKitErrorToNetworkError() async throws {
        let error = await self.dataSharingConsentEligibility(
            simulatedEligibilityCheckError: StoreKitError.networkError(URLError(.notConnectedToInternet))
        )

        expect(error).to(matchError(ErrorCode.networkError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsSystemStoreKitErrorToStoreProblemError() async throws {
        let error = await self.dataSharingConsentEligibility(
            simulatedEligibilityCheckError: StoreKitError.systemError(NSError(domain: "test", code: 1))
        )

        expect(error).to(matchError(ErrorCode.storeProblemError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsNotEntitledStoreKitErrorToStoreProblemError() async throws {
        let error = await self.dataSharingConsentEligibility(simulatedEligibilityCheckError: StoreKitError.notEntitled)

        expect(error).to(matchError(ErrorCode.storeProblemError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsUnknownStoreKitErrorToStoreProblemError() async throws {
        let error = await self.dataSharingConsentEligibility(simulatedEligibilityCheckError: StoreKitError.unknown)

        expect(error).to(matchError(ErrorCode.storeProblemError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsUserCancelledStoreKitErrorToPurchaseCancelledError() async throws {
        let error = await self.dataSharingConsentEligibility(
            simulatedEligibilityCheckError: StoreKitError.userCancelled
        )

        expect(error).to(matchError(ErrorCode.purchaseCancelledError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsNonStoreKitErrorToUnknownError() async throws {
        let error = await self.dataSharingConsentEligibility(
            simulatedEligibilityCheckError: NSError(domain: "test", code: 1)
        )

        expect(error).to(matchError(ErrorCode.unknownError))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityMapsCancellationErrorToUnknownError() async throws {
        let error = await self.dataSharingConsentEligibility(simulatedEligibilityCheckError: CancellationError())

        expect(error).to(matchError(ErrorCode.unknownError))
    }

    // --- Validation and original transaction ID lookup

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityDoesNotCheckEligibilityWhenValidationFails() async throws {
        let helper = self.makeHelper(storeKitVersion: .storeKit1)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            _ = try await helper.multiSeatDataSharingConsentEligibility(for: product)
            fail("Expected checking data sharing consent eligibility to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.featureNotSupportedWithStoreKit1))
        }

        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value).to(beEmpty())
        expect(self.eligibilityChecker.invocations).to(beEmpty())
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityReturnsNoOwnedActiveSubscriptionWithoutAnActiveSubscription()
    async throws {
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = nil

        let eligibility = try await self.dataSharingConsentEligibilityForValidMultiSeatProduct()

        expect(eligibility) == .noOwnedActiveSubscription
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.eligibilityChecker.invocations).to(beEmpty())
    }

    // --- Conversion from StoreKit

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityConvertsEveryKnownStoreKitEligibility() throws {
        typealias StoreKitEligibility = StoreKit.Product.SubscriptionInfo.MultiSeatDataSharingConsentEligibility

        let expectations: [(StoreKitEligibility, MultiSeatDataSharingConsentEligibility)] = [
            (.eligible, .eligible),
            (.ineligible(.alreadyConsented), .alreadyConsented),
            (.ineligible(.noOwnedActiveSubscription), .noOwnedActiveSubscription),
            (.ineligible(.notAppleManaged), .notAppleManaged)
        ]

        for (storeKitEligibility, expected) in expectations {
            expect(try MultiSeatDataSharingConsentEligibility.from(storeKitEligibility: storeKitEligibility))
                == expected
        }
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityThrowsForUnknownStoreKitIneligibilityReason() throws {
        let storeKitEligibility = StoreKit.Product.SubscriptionInfo.MultiSeatDataSharingConsentEligibility.ineligible(
            .init(rawValue: "someFutureReason")
        )

        expect { try MultiSeatDataSharingConsentEligibility.from(storeKitEligibility: storeKitEligibility) }
            .to(throwError(ErrorCode.unsupportedError))
    }

    // --- Original transaction ID for the data sharing consent sheet

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentSheetOriginalTransactionIDIsTheIDWhoseEligibilityWasChecked() async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        let originalTransactionID = try await helper.originalTransactionIDForMultiSeatDataSharingConsentSheet(
            for: product
        )

        expect(originalTransactionID) == Self.originalTransactionID
        // One lookup, so StoreKit's sheet gets the same ID whose eligibility was checked.
        expect(self.transactionFetcher.invokedOriginalTransactionIDForActiveSubscriptionGroupIDs.value) == [
            "7096FF06"
        ]
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentSheetOriginalTransactionIDThrowsIneligibleErrorForEveryIneligibilityReason()
    async throws {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())
        let reasons: [MultiSeatDataSharingConsentEligibility] = [
            .alreadyConsented,
            .noOwnedActiveSubscription,
            .notAppleManaged
        ]

        for reason in reasons {
            self.eligibilityChecker.stubbedResult = .success(reason)

            do {
                _ = try await helper.originalTransactionIDForMultiSeatDataSharingConsentSheet(for: product)
                fail("Expected looking up the original transaction ID to throw for \(reason)")
            } catch {
                expect(error).to(matchError(ErrorCode.ineligibleError))
            }
        }
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentSheetOriginalTransactionIDThrowsItemNotPurchasedWithoutAnActiveSubscription()
    async throws {
        self.transactionFetcher.stubbedOriginalTransactionIDForActiveSubscription = nil
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        do {
            _ = try await helper.originalTransactionIDForMultiSeatDataSharingConsentSheet(for: product)
            fail("Expected looking up the original transaction ID to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.itemNotPurchasedError))
        }

        expect(self.eligibilityChecker.invocations).to(beEmpty())
    }

}

@available(iOS 15.0, macOS 12.0, *)
private extension MultiSeatSheetsHelperTests {

    /// Checks data sharing consent eligibility for a product that passes every validation check.
    @available(iOS 27.3, macOS 27.3, *)
    func dataSharingConsentEligibilityForValidMultiSeatProduct() async throws
    -> MultiSeatDataSharingConsentEligibility {
        let helper = self.makeHelper(supportsMultiSeatPurchaseOverride: true)
        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())

        return try await helper.multiSeatDataSharingConsentEligibility(for: product)
    }

    /// Checks data sharing consent eligibility for a valid multi-seat product while StoreKit's eligibility check
    /// throws `simulatedEligibilityCheckError`, and returns the error thrown by the helper.
    ///
    /// Also checks that the eligibility check ran once with the original transaction ID.
    @available(iOS 27.3, macOS 27.3, *)
    func dataSharingConsentEligibility(simulatedEligibilityCheckError: Error) async -> Error? {
        self.eligibilityChecker.stubbedResult = .failure(simulatedEligibilityCheckError)

        var thrownError: Error?
        do {
            _ = try await self.dataSharingConsentEligibilityForValidMultiSeatProduct()
            fail("Expected checking data sharing consent eligibility to throw")
        } catch {
            thrownError = error
        }

        expect(thrownError).to(beAKindOf(PurchasesError.self))
        expect(self.eligibilityChecker.invocations) == [Self.originalTransactionID]

        return thrownError
    }
}
#endif

#endif
