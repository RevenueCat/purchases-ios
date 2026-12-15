//
//  MultiSeatDataSharingConsentEligibilityAPI.swift
//  SwiftAPITester
//
//  Created by Will Taylor on 12/14/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation
@_spi(Experimental) import RevenueCat

var multiSeatDataSharingConsentEligibility: MultiSeatDataSharingConsentEligibility!

func checkMultiSeatDataSharingConsentEligibilityAPI() {
    let _: Bool = multiSeatDataSharingConsentEligibility.isEligible
    let _: String = multiSeatDataSharingConsentEligibility.rawValue

    switch multiSeatDataSharingConsentEligibility! {
    case .eligible,
         .alreadyConsented,
         .noOwnedActiveSubscription,
         .notAppleManaged:
        break
    default:
        break
    }
}
