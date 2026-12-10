//
//  MultiSeatTieredPricingAPI.swift
//  CECAPITester
//
//  Created by Will Taylor on 12/8/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation
@_spi(Experimental) import RevenueCat_CustomEntitlementComputation

var multiSeatTieredPricing: MultiSeatTieredPricing!

func checkMultiSeatTieredPricingAPI() {
    let _: [MultiSeatPriceTier] = multiSeatTieredPricing.priceTiers
}
