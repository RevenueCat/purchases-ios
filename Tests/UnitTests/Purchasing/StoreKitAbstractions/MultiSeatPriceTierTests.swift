//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatPriceTierTests.swift
//
//  Created by Will Taylor on 12/8/26.

import Nimble
@testable @_spi(Experimental) import RevenueCat
import XCTest

class MultiSeatPriceTierTests: TestCase {

    func testMaximumSeatsNumberIsNilWhenMaximumSeatsIsNil() {
        let tier = Self.tier(maximumSeats: nil)

        expect(Self.objcMaximumSeats(of: tier)).to(beNil())
    }

    func testMaximumSeatsNumberMatchesMaximumSeats() {
        let tier = Self.tier(maximumSeats: 25)

        expect(Self.objcMaximumSeats(of: tier)) == NSNumber(value: 25)
        expect(Self.objcMaximumSeats(of: tier)?.intValue) == tier.maximumSeats
    }

    func testMaximumSeatsNumberWhenMaximumEqualsMinimum() {
        let tier = Self.tier(minimumSeats: 1, maximumSeats: 1)

        expect(Self.objcMaximumSeats(of: tier)) == NSNumber(value: 1)
    }

    func testPricePerSeatIsAnNSDecimalNumberInObjectiveC() {
        let tier = Self.tier(maximumSeats: nil)

        // KVC looks up the getter by its Objective-C name, `pricePerSeat`.
        expect(tier.value(forKey: "pricePerSeat") as? NSDecimalNumber) == NSDecimalNumber(decimal: tier.pricePerSeat)
    }

    // MARK: - Currency code

    func testCurrencyCodeIsKept() {
        let tier = Self.tier(maximumSeats: nil, currencyCode: "EUR")

        expect(tier.currencyCode) == "EUR"
    }

    func testCurrencyCodeCanBeNil() {
        let tier = Self.tier(maximumSeats: nil, currencyCode: nil)

        expect(tier.currencyCode).to(beNil())
    }

    func testCurrencyCodeIsExposedToObjectiveC() {
        let tier = Self.tier(maximumSeats: nil, currencyCode: "USD")

        // KVC looks up the getter by its Objective-C name, `currencyCode`.
        expect(tier.value(forKey: "currencyCode") as? String) == "USD"
    }

    // MARK: - Equality

    func testTiersWithTheSameValuesAreEqualAndHaveTheSameHash() {
        let tier = Self.tier(minimumSeats: 5, maximumSeats: 9)
        let sameTier = Self.tier(minimumSeats: 5, maximumSeats: 9)

        expect(tier) == sameTier
        expect(tier.hash) == sameTier.hash
    }

    func testTiersWithDifferentValuesAreNotEqual() {
        let tier = Self.tier(minimumSeats: 5, maximumSeats: 9)

        expect(tier) != Self.tier(minimumSeats: 1, maximumSeats: 9)
        expect(tier) != Self.tier(minimumSeats: 5, maximumSeats: nil)
        expect(tier) != MultiSeatPriceTier(
            minimumSeats: 5,
            maximumSeats: 9,
            pricePerSeat: 3.99,
            localizedPricePerSeatString: "$4.99",
            currencyCode: "USD"
        )
        expect(tier) != MultiSeatPriceTier(
            minimumSeats: 5,
            maximumSeats: 9,
            pricePerSeat: 4.99,
            localizedPricePerSeatString: "4,99 €",
            currencyCode: "USD"
        )
        expect(tier) != Self.tier(minimumSeats: 5, maximumSeats: 9, currencyCode: "EUR")
        expect(tier) != Self.tier(minimumSeats: 5, maximumSeats: 9, currencyCode: nil)
    }

    // MARK: - Description

    func testDescriptionIncludesEachValue() {
        let tier = MultiSeatPriceTier(
            minimumSeats: 5,
            maximumSeats: nil,
            pricePerSeat: 10,
            localizedPricePerSeatString: "$10.00",
            currencyCode: "USD"
        )

        expect(tier.description) == """
            <MultiSeatPriceTier:
                minimumSeats: 5
                maximumSeats: nil
                pricePerSeat: 10
                localizedPricePerSeatString: $10.00
                currencyCode: USD
            >
            """
    }

    func testDescriptionShowsNilCurrencyCode() {
        let tier = Self.tier(maximumSeats: nil, currencyCode: nil)

        expect(tier.description).to(contain("currencyCode: nil"))
    }

}

private extension MultiSeatPriceTierTests {

    static func tier(
        minimumSeats: Int = 1,
        maximumSeats: Int?,
        currencyCode: String? = "USD"
    ) -> MultiSeatPriceTier {
        return MultiSeatPriceTier(
            minimumSeats: minimumSeats,
            maximumSeats: maximumSeats,
            pricePerSeat: 4.99,
            localizedPricePerSeatString: "$4.99",
            currencyCode: currencyCode
        )
    }

    /// Reads `maximumSeatsNumber` the way Objective-C callers do.
    ///
    /// `maximumSeatsNumber` is marked `@available(swift, obsoleted: 0.0.1)`, so Swift code can't call it:
    /// `tier.maximumSeatsNumber` doesn't compile. KVC looks up the getter by its Objective-C name,
    /// `maximumSeats`, at runtime, which skips that compile-time check and also checks the `@objc` name mapping.
    static func objcMaximumSeats(of tier: MultiSeatPriceTier) -> NSNumber? {
        return tier.value(forKey: "maximumSeats") as? NSNumber
    }

}
