//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockMultiSeatSheetsHelper.swift
//
//  Created by Will Taylor on 11/13/26.

import Foundation
@testable @_spi(Experimental) import RevenueCat

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

final class MockMultiSeatSheetsHelper: MultiSeatSheetsHelperType {

    // MARK: - UIKit
    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)

    struct InvitationSheetInvocation {
        let product: StoreProduct
        let controller: UIViewController
    }

    private let _stubbedInvitationSheetError: Atomic<Error?> = .init(nil)
    private let _invitationSheetInvocations: Atomic<[InvitationSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatInvitationSheet(for:from:)``, if any.
    var stubbedInvitationSheetError: Error? {
        get { self._stubbedInvitationSheetError.value }
        set { self._stubbedInvitationSheetError.value = newValue }
    }

    var invitationSheetInvocations: [InvitationSheetInvocation] {
        return self._invitationSheetInvocations.value
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from controller: UIViewController
    ) async throws {
        self._invitationSheetInvocations.modify {
            $0.append(.init(product: product, controller: controller))
        }

        if let error = self.stubbedInvitationSheetError {
            throw error
        }
    }

    struct DataSharingConsentSheetInvocation {
        let product: StoreProduct
        let controller: UIViewController
    }

    private let _stubbedDataSharingConsentSheetError: Atomic<Error?> = .init(nil)
    private let _dataSharingConsentSheetInvocations: Atomic<[DataSharingConsentSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatDataSharingConsentSheet(for:from:)``, if any.
    var stubbedDataSharingConsentSheetError: Error? {
        get { self._stubbedDataSharingConsentSheetError.value }
        set { self._stubbedDataSharingConsentSheetError.value = newValue }
    }

    var dataSharingConsentSheetInvocations: [DataSharingConsentSheetInvocation] {
        return self._dataSharingConsentSheetInvocations.value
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
        self._dataSharingConsentSheetInvocations.modify {
            $0.append(.init(product: product, controller: controller))
        }

        if let error = self.stubbedDataSharingConsentSheetError {
            throw error
        }
    }
    #endif

    // MARK: - AppKit
    #if os(macOS) && canImport(AppKit)

    struct InvitationSheetInvocation {
        let product: StoreProduct
        let window: NSWindow
    }

    private let _stubbedInvitationSheetError: Atomic<Error?> = .init(nil)
    private let _invitationSheetInvocations: Atomic<[InvitationSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatInvitationSheet(for:from:)``, if any.
    var stubbedInvitationSheetError: Error? {
        get { self._stubbedInvitationSheetError.value }
        set { self._stubbedInvitationSheetError.value = newValue }
    }

    var invitationSheetInvocations: [InvitationSheetInvocation] {
        return self._invitationSheetInvocations.value
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    func presentMultiSeatInvitationSheet(
        for product: StoreProduct,
        from window: NSWindow
    ) async throws {
        self._invitationSheetInvocations.modify {
            $0.append(.init(product: product, window: window))
        }

        if let error = self.stubbedInvitationSheetError {
            throw error
        }
    }

    struct DataSharingConsentSheetInvocation {
        let product: StoreProduct
        let window: NSWindow
    }

    private let _stubbedDataSharingConsentSheetError: Atomic<Error?> = .init(nil)
    private let _dataSharingConsentSheetInvocations: Atomic<[DataSharingConsentSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatDataSharingConsentSheet(for:from:)``, if any.
    var stubbedDataSharingConsentSheetError: Error? {
        get { self._stubbedDataSharingConsentSheetError.value }
        set { self._stubbedDataSharingConsentSheetError.value = newValue }
    }

    var dataSharingConsentSheetInvocations: [DataSharingConsentSheetInvocation] {
        return self._dataSharingConsentSheetInvocations.value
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
        self._dataSharingConsentSheetInvocations.modify {
            $0.append(.init(product: product, window: window))
        }

        if let error = self.stubbedDataSharingConsentSheetError {
            throw error
        }
    }
    #endif

    // MARK: - Data sharing consent eligibility
    #if os(iOS) || os(macOS)

    private let _stubbedDataSharingConsentEligibilityResult: Atomic<
        Result<MultiSeatDataSharingConsentEligibility, Error>
    > = .init(.success(.eligible))
    private let _dataSharingConsentEligibilityInvocations: Atomic<[StoreProduct]> = .init([])

    /// The result of ``multiSeatDataSharingConsentEligibility(for:)``. Defaults to `.eligible`.
    var stubbedDataSharingConsentEligibilityResult: Result<MultiSeatDataSharingConsentEligibility, Error> {
        get { self._stubbedDataSharingConsentEligibilityResult.value }
        set { self._stubbedDataSharingConsentEligibilityResult.value = newValue }
    }

    var dataSharingConsentEligibilityInvocations: [StoreProduct] {
        return self._dataSharingConsentEligibilityInvocations.value
    }

    @available(iOS 27.3, macOS 27.3, *)
    func multiSeatDataSharingConsentEligibility(
        for product: StoreProduct
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        self._dataSharingConsentEligibilityInvocations.modify { $0.append(product) }

        return try self.stubbedDataSharingConsentEligibilityResult.get()
    }

    private let _stubbedDataSharingConsentOriginalTransactionIDHandler: Atomic<OriginalTransactionIDHandler> =
        .init({ _ in 1 })
    private let _dataSharingConsentOriginalTransactionIDInvocations: Atomic<[StoreProduct]> = .init([])

    /// Produces the result of ``originalTransactionIDForMultiSeatDataSharingConsentSheet(for:)``. Tests can
    /// replace it to return a different result per product, or to suspend the lookup.
    var stubbedDataSharingConsentOriginalTransactionIDHandler: OriginalTransactionIDHandler {
        get { self._stubbedDataSharingConsentOriginalTransactionIDHandler.value }
        set { self._stubbedDataSharingConsentOriginalTransactionIDHandler.value = newValue }
    }

    var dataSharingConsentOriginalTransactionIDInvocations: [StoreProduct] {
        return self._dataSharingConsentOriginalTransactionIDInvocations.value
    }

    @available(iOS 27.3, macOS 27.3, *)
    func originalTransactionIDForMultiSeatDataSharingConsentSheet(for product: StoreProduct) async throws -> UInt64 {
        self._dataSharingConsentOriginalTransactionIDInvocations.modify { $0.append(product) }

        return try await self.stubbedDataSharingConsentOriginalTransactionIDHandler(product)
    }
    #endif

    // MARK: - Original transaction ID

    typealias OriginalTransactionIDHandler = @Sendable (StoreProduct) async throws -> UInt64

    private let _stubbedOriginalTransactionIDHandler: Atomic<OriginalTransactionIDHandler> = .init({ _ in 1 })
    private let _originalTransactionIDInvocations: Atomic<[StoreProduct]> = .init([])

    /// Produces the result of ``originalTransactionIDForMultiSeatSheet(for:)``. Tests can replace it to return
    /// a different result per product, or to suspend the lookup.
    var stubbedOriginalTransactionIDHandler: OriginalTransactionIDHandler {
        get { self._stubbedOriginalTransactionIDHandler.value }
        set { self._stubbedOriginalTransactionIDHandler.value = newValue }
    }

    var originalTransactionIDInvocations: [StoreProduct] {
        return self._originalTransactionIDInvocations.value
    }

    @available(iOS 27.3, macOS 27.3, tvOS 27.3, visionOS 27.3, watchOS 27.3, *)
    func originalTransactionIDForMultiSeatSheet(for product: StoreProduct) async throws -> UInt64 {
        self._originalTransactionIDInvocations.modify { $0.append(product) }

        return try await self.stubbedOriginalTransactionIDHandler(product)
    }

}
