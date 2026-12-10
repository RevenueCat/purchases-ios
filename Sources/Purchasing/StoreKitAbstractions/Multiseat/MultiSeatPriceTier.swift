//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatPriceTier.swift
//
//  Created by Will Taylor on 11/17/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Foundation

/// One tier of a multiseat subscription's tiered-based pricing.
///
/// A tier covers a range of seat counts, from ``minimumSeats`` to ``maximumSeats``, and gives the price
/// of one seat in that range.
///
/// - SeeAlso: ``MultiSeatTieredPricing/priceTiers``
@_spi(Experimental)
@objc(RCMultiSeatPriceTier) public final class MultiSeatPriceTier: NSObject, Sendable {

    /// The smallest number of seats this tier covers, inclusive.
    @objc public let minimumSeats: Int

    /// The largest number of seats this tier covers, inclusive, or `nil` if the tier has no upper limit.
    public let maximumSeats: Int?

    /// The largest number of seats this tier covers, inclusive, or `nil` if the tier has no upper limit.
    ///
    /// - Note: Objective-C only, because `Int?` can't be represented in Objective-C.
    /// Swift callers should use ``maximumSeats`` instead.
    @available(swift, obsoleted: 0.0.1, renamed: "maximumSeats")
    @objc(maximumSeats) public var maximumSeatsNumber: NSNumber? {
        return self.maximumSeats.map { NSNumber(value: $0) }
    }

    /// The price of one seat in this tier, in the product's currency.
    public let pricePerSeat: Decimal

    /// The price of one seat in this tier, in the product's currency.
    ///
    /// - Note: Objective-C only. Swift callers should use ``pricePerSeat`` instead.
    @available(swift, obsoleted: 0.0.1, renamed: "pricePerSeat")
    @objc(pricePerSeat) public var pricePerSeatDecimalNumber: NSDecimalNumber {
        return self.pricePerSeat as NSDecimalNumber
    }

    /// The price of one seat in this tier, formatted in the product's currency and locale.
    /// For example, "$4.99".
    @objc public let localizedPricePerSeatString: String

    /// The ISO 4217 code of the currency of ``pricePerSeat``, which is the product's currency.
    /// For example, "USD".
    @objc public let currencyCode: String?

    init(
        minimumSeats: Int,
        maximumSeats: Int?,
        pricePerSeat: Decimal,
        localizedPricePerSeatString: String,
        currencyCode: String?
    ) {
        self.minimumSeats = minimumSeats
        self.maximumSeats = maximumSeats
        self.pricePerSeat = pricePerSeat
        self.localizedPricePerSeatString = localizedPricePerSeatString
        self.currencyCode = currencyCode
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? MultiSeatPriceTier else { return false }

        if self === other {
            return true
        }

        return self.minimumSeats == other.minimumSeats
            && self.maximumSeats == other.maximumSeats
            && self.pricePerSeat == other.pricePerSeat
            && self.localizedPricePerSeatString == other.localizedPricePerSeatString
            && self.currencyCode == other.currencyCode
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(self.minimumSeats)
        hasher.combine(self.maximumSeats)
        hasher.combine(self.pricePerSeat)
        hasher.combine(self.localizedPricePerSeatString)
        hasher.combine(self.currencyCode)
        return hasher.finalize()
    }

    public override var description: String {
        return """
            <\(String(describing: MultiSeatPriceTier.self)):
                minimumSeats: \(self.minimumSeats)
                maximumSeats: \(self.maximumSeats.map(String.init) ?? "nil")
                pricePerSeat: \(self.pricePerSeat)
                localizedPricePerSeatString: \(self.localizedPricePerSeatString)
                currencyCode: \(self.currencyCode ?? "nil")
            >
            """
    }
}
