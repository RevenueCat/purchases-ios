//
//  MultiSeatPriceTierAPI.swift
//  CECAPITester
//
//  Created by Will Taylor on 12/8/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation
@_spi(Experimental) import RevenueCat_CustomEntitlementComputation

var multiSeatPriceTier: MultiSeatPriceTier!

func checkMultiSeatPriceTierAPI() {
    let _: Int = multiSeatPriceTier.minimumSeats
    let _: Int? = multiSeatPriceTier.maximumSeats
    let _: Decimal = multiSeatPriceTier.pricePerSeat
    let _: String = multiSeatPriceTier.localizedPricePerSeatString
    let _: String? = multiSeatPriceTier.currencyCode
}
