//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatDataSharingConsentEligibilityCheckerType.swift
//
//  Created by Will Taylor on 12/14/26.

import Foundation
import StoreKit

/// Abstraction over StoreKit's multiseat data sharing consent eligibility API, so it can be easily mocked in tests.
// swiftlint:disable:next type_name
internal protocol MultiSeatDataSharingConsentEligibilityCheckerType: Sendable {

    // StoreKit's multiseat data sharing consent APIs only exist on iOS and macOS (including Mac Catalyst).
    #if os(iOS) || os(macOS)
    /// Returns whether the customer can be asked to share their multiseat group's information with the app.
    /// - Throws: An ``ErrorCode/unsupportedError`` if the app wasn't built with Xcode 27.3 or later, or StoreKit
    /// returned an eligibility this SDK doesn't know about. Otherwise, the error thrown by StoreKit.
    @available(iOS 27.3, macOS 27.3, *)
    func multiSeatDataSharingConsentEligibility(
        originalTransactionID: UInt64
    ) async throws -> MultiSeatDataSharingConsentEligibility
    #endif

}

/// Default ``MultiSeatDataSharingConsentEligibilityCheckerType`` that forwards to StoreKit.
// swiftlint:disable:next type_name
internal struct MultiSeatDataSharingConsentEligibilityChecker: MultiSeatDataSharingConsentEligibilityCheckerType {

    #if os(iOS) || os(macOS)
    @available(iOS 27.3, macOS 27.3, *)
    func multiSeatDataSharingConsentEligibility(
        originalTransactionID: UInt64
    ) async throws -> MultiSeatDataSharingConsentEligibility {
        #if compiler(>=6.4.4)
        Logger.debug(Strings.storeKit.sk2_checking_multi_seat_data_sharing_consent_eligibility(
            originalTransactionID: originalTransactionID
        ))

        let eligibility = try await StoreKit.Product.SubscriptionInfo.multiSeatDataSharingConsentEligibility(
            originalTransactionID: originalTransactionID
        )

        Logger.debug(Strings.storeKit.sk2_received_multi_seat_data_sharing_consent_eligibility(
            originalTransactionID: originalTransactionID,
            eligibility: String(describing: eligibility)
        ))

        return try MultiSeatDataSharingConsentEligibility.from(storeKitEligibility: eligibility)
        #else
        Logger.warn(Strings.storeKit.sk2_multi_seat_data_sharing_consent_eligibility_requires_xcode_27_3)
        throw ErrorUtils.unsupportedError(
            message: Strings.storeKit.sk2_multi_seat_data_sharing_consent_eligibility_requires_xcode_27_3.description
        )
        #endif
    }
    #endif

}
