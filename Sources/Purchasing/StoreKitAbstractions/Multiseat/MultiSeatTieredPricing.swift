//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatTieredPricing.swift
//
//  Created by Will Taylor on 11/17/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation

/// The seat-based pricing of a multiseat subscription.
///
/// - SeeAlso: ``StoreProduct/multiSeatTieredPricing``
@_spi(Experimental)
@objc(RCMultiSeatTieredPricing)
public final class MultiSeatTieredPricing: NSObject, Sendable {

    /// The tiers for the multiseat pricing, in ascending order based on seat count.
    @objc public let priceTiers: [MultiSeatPriceTier]

    /// - Parameters:
    ///   - priceTiers: The tiers, in ascending order of seat count.
    internal init(
        priceTiers: [MultiSeatPriceTier]
    ) {
        self.priceTiers = priceTiers
    }

    /// Creates the pricing from the tier values a store reports.
    ///
    /// - Parameters:
    ///   - storeTiers: The tiers, in ascending order of seat count, as the store reports them.
    ///   - currencyCode: The currency code of the product, which every tier's price is in.
    internal convenience init(storeTiers: [StoreTier], currencyCode: String?) {
        self.init(priceTiers: storeTiers.map { storeTier in
            MultiSeatPriceTier(
                minimumSeats: storeTier.minimumSeats,
                maximumSeats: storeTier.maximumSeats,
                pricePerSeat: storeTier.price,
                localizedPricePerSeatString: storeTier.displayPrice,
                currencyCode: currencyCode
            )
        })
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MultiSeatTieredPricing else { return false }

        if self === other {
            return true
        }

        // Compares the tiers by value, using `MultiSeatPriceTier.isEqual(_:)`
        return self.priceTiers == other.priceTiers
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(self.priceTiers)
        return hasher.finalize()
    }

    public override var description: String {
        return """
            <\(String(describing: MultiSeatTieredPricing.self)):
                priceTiers: \(self.priceTiers)
            >
            """
    }
}

extension MultiSeatTieredPricing {

    /// The values of one price tier as a store reports them, before they become a ``MultiSeatPriceTier``.
    /// This is necessary for testing since we can't yet create tiered pricing with SKConfig files.
    /// This can likely be removed once we can create tiered pricing with SKConfig files.
    internal struct StoreTier: Equatable, Sendable {

        /// The smallest number of seats this tier covers, inclusive.
        let minimumSeats: Int

        /// The largest number of seats this tier covers, inclusive, or `nil` if the tier has no upper limit.
        let maximumSeats: Int?

        /// The price of one seat in this tier.
        let price: Decimal

        /// The price of one seat in this tier, formatted for display.
        let displayPrice: String

    }

    /// The values of one set of pricing terms as a store reports them.
    /// Like ``StoreTier``, this exists so the choice of pricing terms can be tested without StoreKit.
    internal struct StorePricingTerms: Sendable {

        /// The billing plan these terms apply to, or `nil` if the store reports none we recognize.
        let billingPlanType: BillingPlanType?

        /// The seat tiers of these terms, or `nil` if these terms don't use seat-based pricing.
        let seatTiers: [StoreTier]?

    }

    /// Picks the seat tiers to use from a product's pricing terms.
    ///
    /// - Parameters:
    ///   - pricingTerms: All the pricing terms of the product, in the order the store reports them.
    ///   - billingPlanType: The billing plan of the product, or `nil` if none was chosen.
    /// - Returns: The tiers of the first seat-based terms for `billingPlanType`, or for the up-front plan
    /// if `billingPlanType` is `nil`, since that's the plan a product without a chosen billing plan is sold with.
    /// `nil` if there are none, or if those terms have no tiers.
    internal static func seatTiers(
        in pricingTerms: [StorePricingTerms],
        billingPlanType: BillingPlanType?
    ) -> [StoreTier]? {
        let billingPlanType = billingPlanType ?? .upFront

        let seatTiers = pricingTerms
            .lazy
            .filter { $0.billingPlanType == billingPlanType }
            .compactMap(\.seatTiers)
            .first

        // Seat-based pricing without any tiers has no tiered pricing to report
        return seatTiers?.isEmpty == false ? seatTiers : nil
    }

}
