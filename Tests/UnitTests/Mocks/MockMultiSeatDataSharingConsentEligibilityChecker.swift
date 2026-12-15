//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockMultiSeatDataSharingConsentEligibilityChecker.swift
//
//  Created by Will Taylor on 12/14/26.

import Foundation
@testable @_spi(Experimental) import RevenueCat

// swiftlint:disable:next type_name
final class MockMultiSeatDataSharingConsentEligibilityChecker: MultiSeatDataSharingConsentEligibilityCheckerType {

    #if os(iOS) || os(macOS)

    private let _invocations: Atomic<[UInt64]> = .init([])

    /// The original transaction IDs passed to ``multiSeatDataSharingConsentEligibility(originalTransactionID:)``.
    var invocations: [UInt64] {
        return self._invocations.value
    }

    private let _stubbedResult: Atomic<Result<MultiSeatDataSharingConsentEligibility, Error>> = .init(
        .success(.eligible)
    )

    /// The result of ``multiSeatDataSharingConsentEligibility(originalTransactionID:)``. Defaults to `.eligible`.
    var stubbedResult: Result<MultiSeatDataSharingConsentEligibility, Error> {
        get { self._stubbedResult.value }
        set { self._stubbedResult.value = newValue }
    }

    @available(iOS 27.3, macOS 27.3, *)
    func multiSeatDataSharingConsentEligibility(
        originalTransactionID: UInt64
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        self._invocations.modify { $0.append(originalTransactionID) }

        return try self.stubbedResult.get()
    }

    #endif

}
