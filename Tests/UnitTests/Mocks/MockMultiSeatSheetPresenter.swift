//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockMultiSeatSheetPresenter.swift
//
//  Created by Will Taylor on 11/13/26.

import Foundation
@testable import RevenueCat
import StoreKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

final class MockMultiSeatSheetPresenter: MultiSeatSheetPresenterType {

    // MARK: - UIKit

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)

    struct InvitationSheetInvocation {
        let controller: UIViewController
        let originalTransactionID: UInt64
    }

    private let _stubbedInvitationSheetError: Atomic<Error?> = .init(nil)
    private let _invitationSheetInvocations: Atomic<[InvitationSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatInvitationSheet(from:originalTransactionID:)``, if any.
    var stubbedInvitationSheetError: Error? {
        get { self._stubbedInvitationSheetError.value }
        set { self._stubbedInvitationSheetError.value = newValue }
    }

    var invitationSheetInvocations: [InvitationSheetInvocation] {
        return self._invitationSheetInvocations.value
    }

    @MainActor
    func presentMultiSeatInvitationSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws {
        self._invitationSheetInvocations.modify {
            $0.append(.init(controller: controller, originalTransactionID: originalTransactionID))
        }

        if let error = self.stubbedInvitationSheetError {
            throw error
        }
    }

    struct DataSharingConsentSheetInvocation {
        let controller: UIViewController
        let originalTransactionID: UInt64
    }

    private let _stubbedDataSharingConsentSheetError: Atomic<Error?> = .init(nil)
    private let _dataSharingConsentSheetInvocations: Atomic<[DataSharingConsentSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatDataSharingConsentSheet(from:originalTransactionID:)``, if any.
    var stubbedDataSharingConsentSheetError: Error? {
        get { self._stubbedDataSharingConsentSheetError.value }
        set { self._stubbedDataSharingConsentSheetError.value = newValue }
    }

    var dataSharingConsentSheetInvocations: [DataSharingConsentSheetInvocation] {
        return self._dataSharingConsentSheetInvocations.value
    }

    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws {
        self._dataSharingConsentSheetInvocations.modify {
            $0.append(.init(controller: controller, originalTransactionID: originalTransactionID))
        }

        if let error = self.stubbedDataSharingConsentSheetError {
            throw error
        }
    }

    #endif

    // MARK: - AppKit

    #if os(macOS) && canImport(AppKit)

    struct InvitationSheetInvocation {
        let window: NSWindow
        let originalTransactionID: UInt64
    }

    private let _stubbedInvitationSheetError: Atomic<Error?> = .init(nil)
    private let _invitationSheetInvocations: Atomic<[InvitationSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatInvitationSheet(from:originalTransactionID:)``, if any.
    var stubbedInvitationSheetError: Error? {
        get { self._stubbedInvitationSheetError.value }
        set { self._stubbedInvitationSheetError.value = newValue }
    }

    var invitationSheetInvocations: [InvitationSheetInvocation] {
        return self._invitationSheetInvocations.value
    }

    @MainActor
    func presentMultiSeatInvitationSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws {
        self._invitationSheetInvocations.modify {
            $0.append(.init(window: window, originalTransactionID: originalTransactionID))
        }

        if let error = self.stubbedInvitationSheetError {
            throw error
        }
    }

    struct DataSharingConsentSheetInvocation {
        let window: NSWindow
        let originalTransactionID: UInt64
    }

    private let _stubbedDataSharingConsentSheetError: Atomic<Error?> = .init(nil)
    private let _dataSharingConsentSheetInvocations: Atomic<[DataSharingConsentSheetInvocation]> = .init([])

    /// The error thrown by ``presentMultiSeatDataSharingConsentSheet(from:originalTransactionID:)``, if any.
    var stubbedDataSharingConsentSheetError: Error? {
        get { self._stubbedDataSharingConsentSheetError.value }
        set { self._stubbedDataSharingConsentSheetError.value = newValue }
    }

    var dataSharingConsentSheetInvocations: [DataSharingConsentSheetInvocation] {
        return self._dataSharingConsentSheetInvocations.value
    }

    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws {
        self._dataSharingConsentSheetInvocations.modify {
            $0.append(.init(window: window, originalTransactionID: originalTransactionID))
        }

        if let error = self.stubbedDataSharingConsentSheetError {
            throw error
        }
    }

    #endif

}
