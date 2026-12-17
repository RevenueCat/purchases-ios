//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatSheetsHelper.swift
//
//  Created by Will Taylor on 11/13/26.

import Foundation
import StoreKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// swiftlint:disable file_length
internal protocol MultiSeatSheetsHelperType {

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from controller: UIViewController
    ) async throws

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatDataSharingConsentSheet(
        for product: StoreProduct,
        from controller: UIViewController
    ) async throws
    #endif

    #if os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from window: NSWindow
    ) async throws

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatDataSharingConsentSheet(
        for product: StoreProduct,
        from window: NSWindow
    ) async throws
    #endif

    #if os(iOS) || os(macOS)
    /// See ``MultiSeatSheetsHelper/multiSeatDataSharingConsentEligibility(for:)``.
    @available(iOS 27.3, macOS 27.3, *)
    func multiSeatDataSharingConsentEligibility(
        for product: StoreProduct
    ) async throws -> MultiSeatDataSharingConsentEligibility

    /// See ``MultiSeatSheetsHelper/originalTransactionIDForMultiSeatDataSharingConsentSheet(for:)``.
    @available(iOS 27.3, macOS 27.3, *)
    func originalTransactionIDForMultiSeatDataSharingConsentSheet(for product: StoreProduct) async throws -> UInt64
    #endif

    /// See ``MultiSeatSheetsHelper/originalTransactionIDForMultiSeatSheet(for:)``.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    func originalTransactionIDForMultiSeatSheet(for product: StoreProduct) async throws -> UInt64

}

internal struct MultiSeatSheetsHelper: MultiSeatSheetsHelperType {

    private let systemInfo: SystemInfo
    private let transactionFetcher: StoreKit2TransactionFetcherType
    private let multiSeatSheetPresenter: MultiSeatSheetPresenterType
    private let multiSeatDataSharingConsentEligibilityChecker: MultiSeatDataSharingConsentEligibilityCheckerType
    private let supportsMultiSeatPurchaseCalculator: MultiSeatSheetsHelper.SupportsMultiSeatPurchaseCalculator

    init(
        systemInfo: SystemInfo,
        transactionFetcher: StoreKit2TransactionFetcherType,
        multiSeatSheetPresenter: MultiSeatSheetPresenterType = StoreKitMultiSeatSheetPresenter(),
        multiSeatDataSharingConsentEligibilityChecker: MultiSeatDataSharingConsentEligibilityCheckerType =
            MultiSeatDataSharingConsentEligibilityChecker(),
        supportsMultiSeatPurchaseCalculator: MultiSeatSheetsHelper.SupportsMultiSeatPurchaseCalculator = .init()
    ) {
        self.systemInfo = systemInfo
        self.transactionFetcher = transactionFetcher
        self.multiSeatSheetPresenter = multiSeatSheetPresenter
        self.multiSeatDataSharingConsentEligibilityChecker = multiSeatDataSharingConsentEligibilityChecker
        self.supportsMultiSeatPurchaseCalculator = supportsMultiSeatPurchaseCalculator
    }

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from controller: UIViewController
    ) async throws {
        try await self.runInvitationSheetFlow(for: product) { originalTransactionID in
            // The presenter is `@MainActor`, so this call hops to the main actor.
            try await self.multiSeatSheetPresenter.presentMultiSeatInvitationSheet(
                from: controller,
                originalTransactionID: originalTransactionID
            )
        }
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatDataSharingConsentSheet(
        for product: StoreProduct,
        from controller: UIViewController
    ) async throws {
        try await self.runDataSharingConsentSheetFlow(for: product) { originalTransactionID in
            // The presenter is `@MainActor`, so this call hops to the main actor.
            try await self.multiSeatSheetPresenter.presentMultiSeatDataSharingConsentSheet(
                from: controller,
                originalTransactionID: originalTransactionID
            )
        }
    }
    #endif

    #if os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from window: NSWindow
    ) async throws {
        try await self.runInvitationSheetFlow(for: product) { originalTransactionID in
            // The presenter is `@MainActor`, so this call hops to the main actor.
            try await self.multiSeatSheetPresenter.presentMultiSeatInvitationSheet(
                from: window,
                originalTransactionID: originalTransactionID
            )
        }
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatDataSharingConsentSheet(
        for product: StoreProduct,
        from window: NSWindow
    ) async throws {
        try await self.runDataSharingConsentSheetFlow(for: product) { originalTransactionID in
            // The presenter is `@MainActor`, so this call hops to the main actor.
            try await self.multiSeatSheetPresenter.presentMultiSeatDataSharingConsentSheet(
                from: window,
                originalTransactionID: originalTransactionID
            )
        }
    }
    #endif

    /// Shared flow for the imperative (UIKit/AppKit) multiseat invitation sheet presentations:
    /// looks up the original transaction ID with ``originalTransactionIDForMultiSeatSheet(for:)``, calls
    /// `presentSheet` with it, and maps any error thrown by `presentSheet` with ``mapMultiSeatSheetError(_:)``.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    private func runInvitationSheetFlow(
        for product: StoreProduct,
        presentSheet: (_ originalTransactionID: UInt64) async throws -> Void
    ) async throws {
        let originalTransactionID = try await self.originalTransactionIDForMultiSeatSheet(for: product)

        do {
            try await presentSheet(originalTransactionID)
        } catch {
            if let mappedError = Self.mapMultiSeatSheetError(error) {
                throw mappedError
            }
        }
    }

    #if os(iOS) || os(macOS)
    /// Shared flow for the imperative (UIKit/AppKit) multiseat data sharing consent sheet presentations:
    /// looks up the original transaction ID and checks eligibility with
    /// ``originalTransactionIDForMultiSeatDataSharingConsentSheet(for:)``, calls `presentSheet` with it, and maps
    /// any error thrown by `presentSheet` with ``mapMultiSeatSheetError(_:)``.
    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    private func runDataSharingConsentSheetFlow(
        for product: StoreProduct,
        presentSheet: (_ originalTransactionID: UInt64) async throws -> Void
    ) async throws {
        let originalTransactionID = try await self.originalTransactionIDForMultiSeatDataSharingConsentSheet(
            for: product
        )

        do {
            try await presentSheet(originalTransactionID)
        } catch {
            if let mappedError = Self.mapMultiSeatSheetError(error) {
                throw mappedError
            }
        }
    }

    /// Looks up the original transaction ID with ``originalTransactionIDForMultiSeatSheet(for:)`` and checks with
    /// StoreKit that the customer is eligible to give multiseat data sharing consent for that same ID.
    ///
    /// StoreKit refuses to present the data sharing consent sheet for an original transaction ID whose eligibility
    /// hasn't been checked, so the sheet must be presented with the ID this returns. Declarative APIs (e.g.
    /// SwiftUI's `multiSeatDataSharingConsentSheet` modifier) call this directly before presenting.
    /// - Throws: The errors of ``originalTransactionIDForMultiSeatSheet(for:)``, ``ErrorCode/ineligibleError`` if
    /// the customer is ineligible, or a `PurchasesError` mapped from the error thrown by StoreKit if the
    /// eligibility check fails.
    /// - Returns: The original transaction ID to pass to StoreKit's data sharing consent sheet.
    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    func originalTransactionIDForMultiSeatDataSharingConsentSheet(for product: StoreProduct) async throws -> UInt64 {
        let originalTransactionID = try await self.originalTransactionIDForMultiSeatSheet(for: product)

        try await self.validateEligibleForMultiSeatDataSharingConsent(originalTransactionID: originalTransactionID)

        return originalTransactionID
    }

    /// Checks with StoreKit that the customer is eligible to give multiseat data sharing consent for
    /// `originalTransactionID`.
    /// - Throws: ``ErrorCode/ineligibleError`` if the customer is ineligible, or a `PurchasesError` mapped from
    /// the error thrown by StoreKit if the eligibility check fails.
    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    private func validateEligibleForMultiSeatDataSharingConsent(originalTransactionID: UInt64) async throws {
        let consentEligibility = try await self.multiSeatDataSharingConsentEligibility(
            originalTransactionID: originalTransactionID
        )

        guard consentEligibility.isEligible else {
            Logger.warn(Strings.storeKit.sk2_ineligible_for_multi_seat_data_sharing_consent_sheet(
                originalTransactionID: originalTransactionID,
                eligibility: consentEligibility.rawValue
            ))
            throw ErrorUtils.ineligibleError()
        }
    }

    /// Looks up the original transaction ID of the customer's active subscription in `product`'s subscription
    /// group, and checks with StoreKit whether the customer can be asked for multiseat data sharing consent.
    ///
    /// - Throws: A `PurchasesError` if eligibility can't be checked for `product`, or mapped from the error
    /// thrown by StoreKit if the eligibility check fails.
    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    func multiSeatDataSharingConsentEligibility(
        for product: StoreProduct
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        let subscriptionGroupIdentifier = try self.validateCanPresentMultiSeatSheet(for: product)
        guard let originalTransactionID = await self.transactionFetcher.originalTransactionIDForActiveSubscription(
            inGroup: subscriptionGroupIdentifier
        ) else {
            return .noOwnedActiveSubscription
        }

        return try await self.multiSeatDataSharingConsentEligibility(originalTransactionID: originalTransactionID)
    }

    @available(iOS 27.3, macOS 27.3, *)
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    @available(visionOS, unavailable)
    private func multiSeatDataSharingConsentEligibility(
        originalTransactionID: UInt64
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        do {
            return try await self.multiSeatDataSharingConsentEligibilityChecker
                .multiSeatDataSharingConsentEligibility(originalTransactionID: originalTransactionID)
        } catch {
            throw ErrorUtils.purchasesError(withStoreKitError: error)
        }
    }
    #endif

    /// Validates that a multiseat sheet can be presented for `product`, and looks up the original transaction ID
    /// of the customer's active subscription in the product's subscription group.
    ///
    /// This is the first half of every multiseat sheet presentation. Declarative APIs (e.g. SwiftUI's
    /// `multiSeatInvitationSheet` modifier) need the original transaction ID before the sheet is shown,
    /// so they call this directly before presenting.
    /// - Throws: A `PurchasesError` if the sheet can't be presented for `product`, or
    /// ``ErrorCode/itemNotPurchasedError`` if the customer has no active subscription they purchased themselves
    /// in the product's subscription group.
    /// - Returns: The original transaction ID to pass to StoreKit's multiseat sheet APIs.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    func originalTransactionIDForMultiSeatSheet(for product: StoreProduct) async throws -> UInt64 {
        let subscriptionGroupIdentifier = try self.validateCanPresentMultiSeatSheet(
            for: product
        )
        guard let originalTransactionID = await self.transactionFetcher.originalTransactionIDForActiveSubscription(
            inGroup: subscriptionGroupIdentifier
        ) else {
            throw ErrorUtils.itemNotPurchasedError()
        }

        return originalTransactionID
    }

    /// Maps an error returned by StoreKit's multiseat sheet APIs to the error we surface to developers.
    ///
    /// This is the second half of every multiseat sheet presentation. Declarative APIs (e.g. SwiftUI's
    /// `multiSeatInvitationSheet` modifier) report errors through a completion `Result` rather than throwing,
    /// so they call this directly with the failure.
    /// - Returns: `nil` if the user dismissed the sheet, since that isn't an error. Otherwise, a `PurchasesError`.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    static func mapMultiSeatSheetError(_ error: Error) -> PurchasesError? {
        switch error {
        case StoreKitError.userCancelled:
            return nil
        case let error as CancellationError:
            // Task cancelled error, not sheet was cancelled
            return ErrorUtils.purchasesError(withUntypedError: error)
        default:
            return ErrorUtils.purchasesError(withStoreKitError: error)
        }
    }

    #if compiler(>=6.4.4)
    /// Determines if a multiseat sheet can be presented by the OS for a given StoreProduct.
    /// - Parameter storeProduct: The product that you would like to present a multiseat sheet for.
    /// - Throws: If a sheet cannot be presented
    /// - Returns: The subscription group identifier for the product, if the OS can present a multiseat sheet
    /// for the product.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    private func validateCanPresentMultiSeatSheet(for storeProduct: StoreProduct) throws -> String {
        guard self.systemInfo.storeKitVersion.isStoreKit2EnabledAndAvailable else {
            throw ErrorUtils.featureNotSupportedWithStoreKit1Error()
        }

        if storeProduct.testStoreProduct != nil {
            throw ErrorUtils.unsupportedError(
                message: "Multiseat subscription APIs are not supported for Test Store products."
            )
        }

        if storeProduct.installmentsInfo != nil {
            throw ErrorUtils.unsupportedError(
                message: "Multiseat subscription APIs are not supported for products with installments."
            )
        }

        guard let subscriptionGroupIdentifier = storeProduct.subscriptionGroupIdentifier else {
            throw ErrorUtils.unsupportedError(
                message: "Multiseat subscription APIs are not supported for this product: " +
                "the subscription group identifier is missing."
            )
        }

        guard storeProduct.sk2Product != nil else {
            throw ErrorUtils.unsupportedError(
                message: "Multiseat subscription APIs are not supported for products " +
                "that are not StoreKit 2 products."
            )
        }

        // This call can be replaced with storeProduct.sk2Product?.supportsMultiSeatPurchase
        // once multiseat subscriptions are supported in SKConfig files / SKTest.
        guard self.supportsMultiSeatPurchaseCalculator.doesProductSupportMultiSeatPurchase(
            storeProduct: storeProduct
        ) else {
            throw ErrorUtils.unsupportedError(
                message: "Multiseat subscription APIs are not supported for StoreKit 2 products " +
                "that do not support multiseat purchases."
            )
        }

        return subscriptionGroupIdentifier
    }
    #else
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    private func validateCanPresentMultiSeatSheet(for storeProduct: StoreProduct) throws -> String {
        throw ErrorUtils.unsupportedError(
            message: Strings.storeKit.sk2_multi_seat_requires_xcode_27_3.description
        )
    }
    #endif
}

extension MultiSeatSheetsHelper {

    /// Abstraction around SK2Product.supportsMultiSeatPurchase that allows us to override the value
    /// when needed for tests. This is required as of the Xcode 27.3 beta, since SKConfig files/SKTest
    /// don't yet support multiseat purchases. This can be removed and replaced by simply using a product
    /// with multiseat purchases loaded from a SKConfig file in the future.
    internal struct SupportsMultiSeatPurchaseCalculator {

        private let overrideValue: Bool?

        init(
            overrideValue: Bool? = nil
        ) {
            self.overrideValue = overrideValue
        }

        func doesProductSupportMultiSeatPurchase(
            storeProduct: StoreProduct
        ) -> Bool {
            #if DEBUG
            if let overrideValue {
                return overrideValue
            }
            #endif

            #if compiler(>=6.4.4)
            if #available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *) {
                return (storeProduct.sk2Product?.supportsMultiSeatPurchase) ?? false
            } else {
                return false
            }
            #else
            return false
            #endif
        }
    }
}
