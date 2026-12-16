//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesMultiSeatSheetsTests.swift
//
//  Created by Will Taylor on 11/13/26.

import Nimble
import XCTest

@_spi(Experimental) @testable import RevenueCat

#if ((os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)) || (os(macOS) && canImport(AppKit))
#if os(macOS)
import AppKit
#else
import UIKit
#endif

class PurchasesMultiSeatSheetsTests: BasePurchasesTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        self.setupPurchases()
    }

    // MARK: - Original transaction ID

    @available(iOS 27.3, macOS 27.3, *)
    func testOriginalTransactionIDForMultiSeatSheetForwardsProductToHelper() async throws {
        let product = Self.product

        _ = try await self.purchases.originalTransactionIDForMultiSeatSheet(for: product)

        let invocations = self.mockMultiSeatSheetsHelper.originalTransactionIDInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first) === product
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testOriginalTransactionIDForMultiSeatSheetReturnsHelperResult() async throws {
        self.mockMultiSeatSheetsHelper.stubbedOriginalTransactionIDHandler = { _ in 123 }

        let originalTransactionID = try await self.purchases.originalTransactionIDForMultiSeatSheet(
            for: Self.product
        )

        expect(originalTransactionID) == 123
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testOriginalTransactionIDForMultiSeatSheetPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }

        do {
            _ = try await self.purchases.originalTransactionIDForMultiSeatSheet(for: Self.product)
            fail("Expected looking up the original transaction ID to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.itemNotPurchasedError))
        }

        expect(self.mockMultiSeatSheetsHelper.originalTransactionIDInvocations).to(haveCount(1))
    }

    // MARK: - Data sharing consent eligibility

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityForStoreProductForwardsToHelperAndReturnsItsResult() async throws {
        let product = Self.product
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentEligibilityResult = .success(.alreadyConsented)

        let eligibility = try await self.purchases.multiSeatDataSharingConsentEligibility(for: product)

        expect(eligibility) == .alreadyConsented
        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentEligibilityInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first) === product
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityForStoreProductPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentEligibilityResult = .failure(
            ErrorUtils.storeProblemError()
        )

        do {
            _ = try await self.purchases.multiSeatDataSharingConsentEligibility(for: Self.product)
            fail("Expected checking data sharing consent eligibility to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentEligibilityInvocations).to(haveCount(1))
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityForPackageForwardsPackageProductToHelper() async throws {
        let package = Self.package
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentEligibilityResult = .success(.notAppleManaged)

        let eligibility = try await self.purchases.multiSeatDataSharingConsentEligibility(for: package)

        expect(eligibility) == .notAppleManaged
        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentEligibilityInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first) === package.storeProduct
    }

    @available(iOS 27.3, macOS 27.3, *)
    func testDataSharingConsentEligibilityForPackagePropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentEligibilityResult = .failure(
            ErrorUtils.storeProblemError()
        )

        do {
            _ = try await self.purchases.multiSeatDataSharingConsentEligibility(for: Self.package)
            fail("Expected checking data sharing consent eligibility to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentEligibilityInvocations).to(haveCount(1))
    }

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    // MARK: - StoreProduct

    @MainActor
    @available(iOS 27.3, *)
    func testPresentInvitationSheetForStoreProductForwardsToHelper() async throws {
        let product = Self.product
        let controller = UIViewController()

        try await self.purchases.presentMultiSeatInvitationSheet(for: product, from: controller)

        let invocations = self.mockMultiSeatSheetsHelper.invitationSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === product
        expect(invocations.first?.controller) === controller
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPresentInvitationSheetForStoreProductPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedInvitationSheetError = ErrorUtils.storeProblemError()

        do {
            try await self.purchases.presentMultiSeatInvitationSheet(for: Self.product, from: UIViewController())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(haveCount(1))
    }

    // MARK: - Package

    @MainActor
    @available(iOS 27.3, *)
    func testPresentInvitationSheetForPackageForwardsPackageProductToHelper() async throws {
        let package = Self.package
        let controller = UIViewController()

        try await self.purchases.presentMultiSeatInvitationSheet(for: package, from: controller)

        let invocations = self.mockMultiSeatSheetsHelper.invitationSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === package.storeProduct
        expect(invocations.first?.controller) === controller
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPresentInvitationSheetForPackagePropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedInvitationSheetError = ErrorUtils.storeProblemError()

        do {
            try await self.purchases.presentMultiSeatInvitationSheet(for: Self.package, from: UIViewController())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(haveCount(1))
    }

    // MARK: - Data sharing consent sheet: StoreProduct

    @MainActor
    @available(iOS 27.3, *)
    func testPresentDataSharingConsentSheetForStoreProductForwardsToHelper() async throws {
        let product = Self.product
        let controller = UIViewController()

        try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: product, from: controller)

        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === product
        expect(invocations.first?.controller) === controller
        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPresentDataSharingConsentSheetForStoreProductPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentSheetError = ErrorUtils.ineligibleError()

        do {
            try await self.purchases.presentMultiSeatDataSharingConsentSheet(
                for: Self.product,
                from: UIViewController()
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    // MARK: - Data sharing consent sheet: Package

    @MainActor
    @available(iOS 27.3, *)
    func testPresentDataSharingConsentSheetForPackageForwardsPackageProductToHelper() async throws {
        let package = Self.package
        let controller = UIViewController()

        try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: package, from: controller)

        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === package.storeProduct
        expect(invocations.first?.controller) === controller
        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPresentDataSharingConsentSheetForPackagePropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentSheetError = ErrorUtils.ineligibleError()

        do {
            try await self.purchases.presentMultiSeatDataSharingConsentSheet(
                for: Self.package,
                from: UIViewController()
            )
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations).to(haveCount(1))
    }
    #endif

}

private extension PurchasesMultiSeatSheetsTests {

    static let product = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.multiseat"))

    static let package = Package(
        identifier: "monthly",
        packageType: .monthly,
        storeProduct: StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.multiseat")),
        offeringIdentifier: "offering",
        webCheckoutUrl: nil
    )

}

// MARK: - AppKit

#if os(macOS) && canImport(AppKit)
extension PurchasesMultiSeatSheetsTests {

    // MARK: - StoreProduct

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentInvitationSheetForStoreProductForwardsToHelper() async throws {
        let product = Self.product
        let window = NSWindow()

        try await self.purchases.presentMultiSeatInvitationSheet(for: product, from: window)

        let invocations = self.mockMultiSeatSheetsHelper.invitationSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === product
        expect(invocations.first?.window) === window
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentInvitationSheetForStoreProductPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedInvitationSheetError = ErrorUtils.storeProblemError()

        do {
            try await self.purchases.presentMultiSeatInvitationSheet(for: Self.product, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(haveCount(1))
    }

    // MARK: - Package

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentInvitationSheetForPackageForwardsPackageProductToHelper() async throws {
        let package = Self.package
        let window = NSWindow()

        try await self.purchases.presentMultiSeatInvitationSheet(for: package, from: window)

        let invocations = self.mockMultiSeatSheetsHelper.invitationSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === package.storeProduct
        expect(invocations.first?.window) === window
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentInvitationSheetForPackagePropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedInvitationSheetError = ErrorUtils.storeProblemError()

        do {
            try await self.purchases.presentMultiSeatInvitationSheet(for: Self.package, from: NSWindow())
            fail("Expected presenting the invitation sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.storeProblemError))
        }

        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(haveCount(1))
    }

    // MARK: - Data sharing consent sheet: StoreProduct

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentDataSharingConsentSheetForStoreProductForwardsToHelper() async throws {
        let product = Self.product
        let window = NSWindow()

        try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: product, from: window)

        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === product
        expect(invocations.first?.window) === window
        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentDataSharingConsentSheetForStoreProductPropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentSheetError = ErrorUtils.ineligibleError()

        do {
            try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: Self.product, from: NSWindow())
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

    // MARK: - Data sharing consent sheet: Package

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentDataSharingConsentSheetForPackageForwardsPackageProductToHelper() async throws {
        let package = Self.package
        let window = NSWindow()

        try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: package, from: window)

        let invocations = self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations
        expect(invocations).to(haveCount(1))
        expect(invocations.first?.product) === package.storeProduct
        expect(invocations.first?.window) === window
        expect(self.mockMultiSeatSheetsHelper.invitationSheetInvocations).to(beEmpty())
    }

    @MainActor
    @available(macOS 27.3, *)
    func testAppKitPresentDataSharingConsentSheetForPackagePropagatesHelperError() async throws {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentSheetError = ErrorUtils.ineligibleError()

        do {
            try await self.purchases.presentMultiSeatDataSharingConsentSheet(for: Self.package, from: NSWindow())
            fail("Expected presenting the data sharing consent sheet to throw")
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }

        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentSheetInvocations).to(haveCount(1))
    }

}
#endif

#endif
