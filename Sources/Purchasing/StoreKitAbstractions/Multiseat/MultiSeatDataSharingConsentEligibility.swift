//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatDataSharingConsentEligibility.swift
//
//  Created by Will Taylor on 12/14/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation
import StoreKit

/// Whether the subscriber can be asked for consent to share their multiseat group's information with your app,
/// and if not, why.
///
/// Only display the consent sheet when ``isEligible`` is `true`. Eligibility tells you whether you can ask,
/// not what the group purchaser chose.
@_spi(Experimental)
@objc(RCMultiSeatDataSharingConsentEligibility)
public final class MultiSeatDataSharingConsentEligibility: NSObject, Sendable {

    /// The subscriber can be asked for consent.
    @objc public static let eligible = MultiSeatDataSharingConsentEligibility(rawValue: "eligible")

    /// The group purchaser already consented to share their multiseat group's information. Don't ask again.
    @objc public static let alreadyConsented = MultiSeatDataSharingConsentEligibility(rawValue: "alreadyConsented")

    /// The person isn't the group purchaser of an active multiseat subscription for the original transaction.
    @objc public static let noOwnedActiveSubscription = MultiSeatDataSharingConsentEligibility(
        rawValue: "noOwnedActiveSubscription"
    )

    /// The subscription uses developer-hosted invitations, so your own records describe the group.
    @objc public static let notAppleManaged = MultiSeatDataSharingConsentEligibility(rawValue: "notAppleManaged")

    /// String representation of the eligibility.
    @objc public let rawValue: String

    /// Whether the subscriber can be asked for consent.
    @objc public var isEligible: Bool {
        return self == .eligible
    }

    init(rawValue: String) {
        self.rawValue = rawValue
        super.init()
    }

    /// Pattern matching operator
    public static func ~= (
        lhs: MultiSeatDataSharingConsentEligibility,
        rhs: MultiSeatDataSharingConsentEligibility
    ) -> Bool {
        lhs.rawValue == rhs.rawValue
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MultiSeatDataSharingConsentEligibility else { return false }

        if self === other {
            return true
        }

        return self.rawValue == other.rawValue
    }

    public override var hash: Int {
        return self.rawValue.hashValue
    }

    public override var description: String {
        return self.rawValue
    }

}

#if compiler(>=6.4.4) && (os(iOS) || os(macOS))
extension MultiSeatDataSharingConsentEligibility {

    /// Converts StoreKit's eligibility.
    /// - Throws: ``ErrorCode/unsupportedError`` if StoreKit returned an eligibility or ineligibility reason
    /// this SDK doesn't know about.
    @available(iOS 27.3, macOS 27.3, *)
    static func from(
        storeKitEligibility: StoreKit.Product.SubscriptionInfo.MultiSeatDataSharingConsentEligibility
    ) throws -> MultiSeatDataSharingConsentEligibility {
        switch storeKitEligibility {
        case .eligible:
            return .eligible
        case .ineligible(.alreadyConsented):
            return .alreadyConsented
        case .ineligible(.noOwnedActiveSubscription):
            return .noOwnedActiveSubscription
        case .ineligible(.notAppleManaged):
            return .notAppleManaged
        case .ineligible:
            throw Self.unknownEligibilityError(storeKitEligibility)
        @unknown default:
            throw Self.unknownEligibilityError(storeKitEligibility)
        }
    }

    @available(iOS 27.3, macOS 27.3, *)
    private static func unknownEligibilityError(
        _ storeKitEligibility: StoreKit.Product.SubscriptionInfo.MultiSeatDataSharingConsentEligibility
    ) -> PurchasesError {
        let message = Strings.storeKit.sk2_unknown_multi_seat_data_sharing_consent_eligibility(
            eligibility: String(describing: storeKitEligibility)
        )
        Logger.error(message)
        return ErrorUtils.unsupportedError(message: message.description)
    }

}
#endif
