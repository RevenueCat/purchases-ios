//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatTieredPricing+SK2.swift
//
//  Created by Will Taylor on 11/17/26.

import Foundation
import StoreKit

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
extension MultiSeatTieredPricing {

    /// Creates the multiseat tiered pricing of a StoreKit 2 product.
    ///
    /// Returns `nil` if the product doesn't support multiseat purchases, has no seat-based pricing,
    /// or if multiseat subscriptions aren't supported by this OS or compiler.
    convenience init?(sk2Product: SK2Product, installmentsInfo: InstallmentsInfo?) {
        #if compiler(>=6.4.4)
        guard #available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *) else {
            // Multiseat subscriptions are not supported with this version of the OS
            return nil
        }

        guard sk2Product.supportsMultiSeatPurchase,
              let subscription = sk2Product.subscription else {
            return nil
        }

        let pricingTerms = subscription.pricingTerms.map { terms in
            StorePricingTerms(
                billingPlanType: BillingPlanType.from(storeKitBillingPlanType: terms.billingPlanType),
                seatTiers: Self.seatTiers(of: terms)
            )
        }

        // Only consider the pricing terms of the selected billing plan, or of the up-front plan if none was selected
        guard let storeTiers = Self.seatTiers(
            in: pricingTerms,
            billingPlanType: installmentsInfo?.billingPlanType
        ) else {
            return nil
        }

        self.init(storeTiers: storeTiers, currencyCode: sk2Product.priceFormatStyle.currencyCode)
        #else
        // Multiseat subscriptions are not supported with this version of Swift/Xcode
        return nil
        #endif
    }

    #if compiler(>=6.4.4)
    /// The seat tiers of one set of pricing terms, or `nil` if they don't use seat-based pricing.
    @available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *)
    private static func seatTiers(
        of terms: StoreKit.Product.SubscriptionInfo.PricingTerms
    ) -> [StoreTier]? {
        guard case .seatBased(let seatBasedPricing) = terms.pricingModel else {
            return nil
        }

        return seatBasedPricing.priceTiers.map { priceTier in
            let billingInfo = priceTier.billingInfo // Price of one seat in this tier

            return StoreTier(
                minimumSeats: priceTier.minimumSeats,
                maximumSeats: priceTier.maximumSeats,
                price: billingInfo.price,
                displayPrice: billingInfo.displayPrice
            )
        }
    }
    #endif

}
