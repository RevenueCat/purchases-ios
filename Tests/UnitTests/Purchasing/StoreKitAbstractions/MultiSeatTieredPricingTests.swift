//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatTieredPricingTests.swift
//
//  Created by Will Taylor on 12/8/26.

import Nimble
@testable @_spi(Experimental) import RevenueCat
import XCTest

class MultiSeatTieredPricingTests: TestCase {

    func testEmptyTiersStayEmpty() {
        let pricing = MultiSeatTieredPricing(priceTiers: [])

        expect(pricing.priceTiers).to(beEmpty())
    }

    func testSingleTierIsKept() {
        let tier = Self.tier(minimumSeats: 1, maximumSeats: nil)

        let pricing = MultiSeatTieredPricing(priceTiers: [tier])

        expect(pricing.priceTiers).to(haveCount(1))
        expect(pricing.priceTiers.first) === tier
    }

    func testTiersKeepTheirOrder() {
        let tiers = [
            Self.tier(minimumSeats: 1, maximumSeats: 4),
            Self.tier(minimumSeats: 5, maximumSeats: 9),
            Self.tier(minimumSeats: 10, maximumSeats: nil)
        ]

        let pricing = MultiSeatTieredPricing(priceTiers: tiers)

        expect(pricing.priceTiers.map(\.minimumSeats)) == [1, 5, 10]
    }

    // MARK: - Equality

    func testPricingWithEqualTiersIsEqualAndHasTheSameHash() {
        let pricing = MultiSeatTieredPricing(storeTiers: [
            Self.storeTier(minimumSeats: 1, maximumSeats: 4),
            Self.storeTier(minimumSeats: 5, maximumSeats: nil, price: 3.99, displayPrice: "$3.99")
        ], currencyCode: "USD")
        let samePricing = MultiSeatTieredPricing(storeTiers: [
            Self.storeTier(minimumSeats: 1, maximumSeats: 4),
            Self.storeTier(minimumSeats: 5, maximumSeats: nil, price: 3.99, displayPrice: "$3.99")
        ], currencyCode: "USD")

        expect(pricing) == samePricing
        expect(pricing.hash) == samePricing.hash
    }

    func testPricingWithDifferentTiersIsNotEqual() {
        let pricing = MultiSeatTieredPricing(
            storeTiers: [Self.storeTier(minimumSeats: 1, maximumSeats: 4)],
            currencyCode: "USD"
        )

        expect(pricing) != MultiSeatTieredPricing(
            storeTiers: [Self.storeTier(minimumSeats: 1, maximumSeats: 9)],
            currencyCode: "USD"
        )
        expect(pricing) != MultiSeatTieredPricing(storeTiers: [], currencyCode: "USD")
        expect(pricing) != MultiSeatTieredPricing(
            storeTiers: [Self.storeTier(minimumSeats: 1, maximumSeats: 4)],
            currencyCode: "EUR"
        )
    }

    // MARK: - Description

    func testDescriptionIncludesEachTier() {
        let pricing = MultiSeatTieredPricing(storeTiers: [
            Self.storeTier(minimumSeats: 1, maximumSeats: 4, price: 10, displayPrice: "$10.00"),
            Self.storeTier(minimumSeats: 5, maximumSeats: nil, price: 8, displayPrice: "$8.00")
        ], currencyCode: "USD")

        expect(pricing.description).to(beginWith("<MultiSeatTieredPricing:"))
        for tier in pricing.priceTiers {
            expect(pricing.description).to(contain(tier.description))
        }
    }

    // MARK: - init(storeTiers:)

    func testStoreTiersEmptyProducesNoPriceTiers() {
        let pricing = MultiSeatTieredPricing(storeTiers: [], currencyCode: "USD")

        expect(pricing.priceTiers).to(beEmpty())
    }

    func testStoreTierValuesAreMappedToPriceTier() throws {
        let pricing = MultiSeatTieredPricing(storeTiers: [
            Self.storeTier(minimumSeats: 5, maximumSeats: 9, price: 7.99, displayPrice: "$7.99")
        ], currencyCode: "USD")

        let tier = try XCTUnwrap(pricing.priceTiers.onlyElement)
        expect(tier.minimumSeats) == 5
        expect(tier.maximumSeats) == 9
        expect(tier.pricePerSeat) == 7.99
        expect(tier.localizedPricePerSeatString) == "$7.99"
        expect(tier.currencyCode) == "USD"
    }

    func testCurrencyCodeIsSetOnEveryTier() {
        let pricing = MultiSeatTieredPricing(
            storeTiers: [
                Self.storeTier(minimumSeats: 1, maximumSeats: 4, price: 10, displayPrice: "10,00 €"),
                Self.storeTier(minimumSeats: 5, maximumSeats: nil, price: 8, displayPrice: "8,00 €")
            ],
            currencyCode: "EUR"
        )

        expect(pricing.priceTiers.map(\.currencyCode)) == ["EUR", "EUR"]
    }

    func testNilCurrencyCodeIsKeptOnEveryTier() {
        let pricing = MultiSeatTieredPricing(
            storeTiers: [
                Self.storeTier(minimumSeats: 1, maximumSeats: 4),
                Self.storeTier(minimumSeats: 5, maximumSeats: nil)
            ],
            currencyCode: nil
        )

        expect(pricing.priceTiers).to(haveCount(2))
        expect(pricing.priceTiers).to(allPass { $0.currencyCode == nil })
    }

    func testStoreTierWithoutMaximumSeatsHasNoUpperLimit() throws {
        let pricing = MultiSeatTieredPricing(storeTiers: [
            Self.storeTier(minimumSeats: 10, maximumSeats: nil)
        ], currencyCode: "USD")

        let tier = try XCTUnwrap(pricing.priceTiers.onlyElement)
        expect(tier.minimumSeats) == 10
        expect(tier.maximumSeats).to(beNil())
    }

    // MARK: - seatTiers(in:billingPlanType:)

    func testSeatTiersUseTheSelectedBillingPlanWhenItIsNotFirst() {
        let pricingTerms = [Self.upFrontTerms, Self.monthlyTerms]

        let seatTiers = MultiSeatTieredPricing.seatTiers(in: pricingTerms, billingPlanType: .monthly)

        expect(seatTiers) == Self.monthlyTerms.seatTiers
    }

    func testSeatTiersUseTheUpFrontPlanWithoutABillingPlan() {
        let pricingTerms = [Self.nonSeatBasedTerms, Self.monthlyTerms, Self.upFrontTerms]

        let seatTiers = MultiSeatTieredPricing.seatTiers(in: pricingTerms, billingPlanType: nil)

        expect(seatTiers) == Self.upFrontTerms.seatTiers
    }

    func testSeatTiersAreNilWithoutABillingPlanWhenThereIsNoUpFrontPlan() {
        let seatTiers = MultiSeatTieredPricing.seatTiers(in: [Self.monthlyTerms], billingPlanType: nil)

        expect(seatTiers).to(beNil())
    }

    func testSeatTiersAreNilWhenTheSelectedBillingPlanIsNotSeatBased() {
        let monthlyWithoutSeats = MultiSeatTieredPricing.StorePricingTerms(billingPlanType: .monthly, seatTiers: nil)
        let pricingTerms = [Self.upFrontTerms, monthlyWithoutSeats]

        let seatTiers = MultiSeatTieredPricing.seatTiers(in: pricingTerms, billingPlanType: .monthly)

        expect(seatTiers).to(beNil())
    }

    func testSeatTiersAreNilWhenTheSelectedBillingPlanIsMissing() {
        let seatTiers = MultiSeatTieredPricing.seatTiers(in: [Self.upFrontTerms], billingPlanType: .monthly)

        expect(seatTiers).to(beNil())
    }

    func testSeatTiersAreNilWhenSeatBasedTermsHaveNoTiers() {
        let monthlyWithEmptyTiers = MultiSeatTieredPricing.StorePricingTerms(billingPlanType: .monthly, seatTiers: [])
        let upFrontWithEmptyTiers = MultiSeatTieredPricing.StorePricingTerms(billingPlanType: .upFront, seatTiers: [])

        expect(MultiSeatTieredPricing.seatTiers(in: [monthlyWithEmptyTiers], billingPlanType: .monthly)).to(beNil())
        expect(MultiSeatTieredPricing.seatTiers(in: [upFrontWithEmptyTiers], billingPlanType: nil)).to(beNil())
    }

    func testSeatTiersUseTheSelectedBillingPlanWhenAnEarlierPlanHasNoTiers() {
        let upFrontWithEmptyTiers = MultiSeatTieredPricing.StorePricingTerms(billingPlanType: .upFront, seatTiers: [])
        let pricingTerms = [upFrontWithEmptyTiers, Self.monthlyTerms]

        let seatTiers = MultiSeatTieredPricing.seatTiers(in: pricingTerms, billingPlanType: .monthly)

        expect(seatTiers) == Self.monthlyTerms.seatTiers
    }

}

private extension MultiSeatTieredPricingTests {

    static func tier(
        minimumSeats: Int,
        maximumSeats: Int?,
        pricePerSeat: Decimal = 4.99,
        localizedPrice: String = "$4.99"
    ) -> MultiSeatPriceTier {
        return MultiSeatPriceTier(
            minimumSeats: minimumSeats,
            maximumSeats: maximumSeats,
            pricePerSeat: pricePerSeat,
            localizedPricePerSeatString: localizedPrice,
            currencyCode: "USD"
        )
    }

    static func storeTier(
        minimumSeats: Int,
        maximumSeats: Int?,
        price: Decimal = 4.99,
        displayPrice: String = "$4.99"
    ) -> MultiSeatTieredPricing.StoreTier {
        return MultiSeatTieredPricing.StoreTier(
            minimumSeats: minimumSeats,
            maximumSeats: maximumSeats,
            price: price,
            displayPrice: displayPrice
        )
    }

    static let upFrontTerms = MultiSeatTieredPricing.StorePricingTerms(
        billingPlanType: .upFront,
        seatTiers: [
            MultiSeatTieredPricingTests.storeTier(minimumSeats: 1, maximumSeats: 4, price: 120, displayPrice: "$120"),
            MultiSeatTieredPricingTests.storeTier(minimumSeats: 5, maximumSeats: nil, price: 96, displayPrice: "$96")
        ]
    )

    static let monthlyTerms = MultiSeatTieredPricing.StorePricingTerms(
        billingPlanType: .monthly,
        seatTiers: [
            MultiSeatTieredPricingTests.storeTier(minimumSeats: 1, maximumSeats: 4, price: 10, displayPrice: "$10.00"),
            MultiSeatTieredPricingTests.storeTier(minimumSeats: 5, maximumSeats: nil, price: 8, displayPrice: "$8.00")
        ]
    )

    static let nonSeatBasedTerms = MultiSeatTieredPricing.StorePricingTerms(billingPlanType: .upFront, seatTiers: nil)

}
