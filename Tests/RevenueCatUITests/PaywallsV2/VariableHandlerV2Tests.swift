//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  VariableHandlerV2Tests.swift
//
//  Created by Josh Holtz on 1/5/25.
// swiftlint:disable file_length type_body_length 

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class VariableHandlerV2Test: TestCase {

    let localizations = [
        "en_US": [
            "day": "day",
            "daily": "daily",
            "day_short": "day",
            "week": "week",
            "weekly": "weekly",
            "week_short": "wk",
            "month": "month",
            "monthly": "monthly",
            "month_short": "mo",
            "year": "year",
            "yearly": "yearly",
            "year_short": "yr",
            "annual": "annual",
            "annually": "annually",
            "annual_short": "yr",
            "lifetime": "lifetime",
            "free_price": "free",
            "percent": "%d%%",
            "num_day_zero": "%d day",
            "num_day_one": "%d day",
            "num_day_two": "%d days",
            "num_day_few": "%d days",
            "num_day_many": "%d days",
            "num_day_other": "%d days",
            "num_week_zero": "%d week",
            "num_week_one": "%d week",
            "num_week_two": "%d weeks",
            "num_week_few": "%d weeks",
            "num_week_many": "%d weeks",
            "num_week_other": "%d weeks",
            "num_month_zero": "%d month",
            "num_month_one": "%d month",
            "num_month_two": "%d months",
            "num_month_few": "%d months",
            "num_month_many": "%d months",
            "num_month_other": "%d months",
            "num_year_zero": "%d year",
            "num_year_one": "%d year",
            "num_year_two": "%d years",
            "num_year_few": "%d years",
            "num_year_many": "%d years",
            "num_year_other": "%d years",
            "num_days_short": "%dd",
            "num_weeks_short": "%dwk",
            "num_months_short": "%dmo",
            "num_years_short": "%dyr"
        ]
    ]

    let locale = Locale(identifier: "en_US")

    static let variableMapping: [String: String] = [:]
    static let functionMapping: [String: String] = [:]

    let variableHandler = VariableHandlerV2(
        variableCompatibilityMap: variableMapping,
        functionCompatibilityMap: functionMapping,
        discountRelativeToMostExpensivePerMonth: nil,
        showZeroDecimalPlacePrices: false,
        dateProvider: {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: "2024-12-12")!
        }
    )

    func testCountdownWithPreviewProductWithoutPriceLocale() {
        let package = Package(
            identifier: "weekly",
            packageType: .weekly,
            storeProduct: .init(sk1Product: .init()),
            offeringIdentifier: "default",
            webCheckoutUrl: nil
        )
        let result = variableHandler.processVariables(
            in: "Ends in {{ count_hours_without_zero }} hours",
            with: package,
            locale: locale,
            localizations: [:],
            isEligibleForIntroOffer: false,
            countdownTime: .zero
        )

        expect(result).to(equal("Ends in 0 hours"))
    }

    func testArabicCountdownUsesPriceNumberingSystem() {
        let template = "باقي {{ count_days_with_zero }}:{{ count_hours_with_zero }}:"
            + "{{ count_minutes_with_zero }}:{{ count_seconds_with_zero }} / "
            + "{{ count_days_without_zero }}:{{ count_hours_without_zero }}:"
            + "{{ count_minutes_without_zero }}:{{ count_seconds_without_zero }}"

        func render(numberingSystem: String?) -> String {
            return self.variableHandler.processVariables(
                in: template,
                with: nil,
                locale: Locale(identifier: "ar"),
                priceLocale: Locale(identifier: "ar_EG"),
                numberingSystem: numberingSystem,
                localizations: [:],
                isEligibleForIntroOffer: false,
                countdownTime: .init(days: 1, hours: 2, minutes: 3, seconds: 4, countFrom: .days)
            )
        }

        expect(render(numberingSystem: nil)).to(equal("باقي ٠١:٠٢:٠٣:٠٤ / ١:٢:٣:٤"))
        expect(render(numberingSystem: "latn")).to(equal("باقي 01:02:03:04 / 1:2:3:4"))
    }

    func testCountdownKeepsTotalMinutesUngrouped() {
        let result = self.variableHandler.processVariables(
            in: "{{ count_minutes_with_zero }}:{{ count_seconds_with_zero }} ({{ count_minutes_without_zero }})",
            with: nil,
            locale: Locale(identifier: "en_US"),
            priceLocale: Locale(identifier: "ar_EG"),
            localizations: [:],
            isEligibleForIntroOffer: false,
            countdownTime: .init(interval: 60_000, countFrom: .minutes)
        )

        expect(result).to(equal("١٠٠٠:٠٠ (١٠٠٠)"))
    }

    func testProductCurrencyCode() {
        let result = variableHandler.processVariables(
            in: "{{ product.currency_code }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("USD"))
    }

    func testProductCurrencySymbol() {
        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$"))
    }

    func testProductCurrencySymbolUsesProductCurrencyNotLocale() {
        // A Romanian locale user with a USD product should see "$", not "¤"
        let romanianLocale = Locale(identifier: "ro_RO")
        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: TestData.monthlyPackage,
            locale: romanianLocale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$"))
    }

    func testProductCurrencySymbolUsesDisplayedPriceWhenFormatterLocaleDoesNotMatchCurrency() {
        let package = Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 6.99,
                currencyCode: "USD",
                localizedPriceString: "$6.99",
                productIdentifier: "com.revenuecat.product.currency_symbol_regression",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 1, unit: .month),
                locale: Locale(identifier: "ro_RO")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("$"))
    }

    func testProductCurrencySymbolSupportsMultiCharacterDisplayedSymbols() {
        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: TestData.annualPackage60Taiwan,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("US$"))
    }

    func testProductCurrencySymbolSupportsPrefixSymbolsWithPunctuation() {
        let package = Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 6.99,
                currencyCode: "BOB",
                localizedPriceString: "Bs.6.99",
                productIdentifier: "com.revenuecat.product.currency_symbol_prefix_punctuation",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 1, unit: .month),
                locale: Locale(identifier: "es_BO")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("Bs."))
    }

    func testProductCurrencySymbolSupportsSuffixSymbols() {
        let package = Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 6.99,
                currencyCode: "SEK",
                localizedPriceString: "6,99 kr",
                productIdentifier: "com.revenuecat.product.currency_symbol_suffix",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 1, unit: .month),
                locale: Locale(identifier: "sv_SE")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("kr"))
    }

    func testProductCurrencySymbolFallsBackWhenDisplayedPriceHasNoDigits() {
        let package = Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 0,
                currencyCode: "USD",
                localizedPriceString: "Free",
                productIdentifier: "com.revenuecat.product.currency_symbol_free",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 1, unit: .month),
                locale: Locale(identifier: "en_US")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = variableHandler.processVariables(
            in: "{{ product.currency_symbol }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("$"))
    }

    func testProductPeriodly() {
        let result = variableHandler.processVariables(
            in: "{{ product.periodly }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("monthly"))
    }

    func testProductPeriodlyMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.periodly }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("3 months"))
    }

    func testProductPrice() {
        let result = variableHandler.processVariables(
            in: "{{ product.price }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$6.99"))
    }

    func testProductPricePerPeriod() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$6.99/month"))
    }

    func testProductPricePerPeriodMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$4.99/3 months"))
    }

    func testProductPricePerPeriodAbbreviated() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$6.99/mo"))
    }

    func testProductPricePerPeriodAbbreviatedMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$4.99/3mo"))
    }

    func testProductPricePerPeriodAbbreviatedForAccessibility() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            spoken: true
        )
        expect(result).to(equal("$6.99 monthly"))
    }

    func testProductPricePerPeriodAbbreviatedForAccessibilityMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            spoken: true
        )
        expect(result).to(equal("$4.99 3 months"))
    }

    func testProductPricePerPeriodForAccessibility() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            spoken: true
        )
        expect(result).to(equal("$6.99 monthly"))
    }

    func testProductPricePerDay() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_day }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$0.23"))
    }

    func testProductPricePerDayUsesCurrencyPrecision() {
        let package = discountTestPackage(
            price: 9800,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: nil,
            currencyCode: "JPY"
        )

        let result = variableHandler.processVariables(
            in: "{{ product.price_per_day }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("¥26"))
    }

    func testProductPricePerWeek() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_week }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$1.60"))
    }

    func testProductPricePerMonth() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$6.99"))
    }

    func testProductPricePerMonthUsesCurrencyPrecision() {
        let package = discountTestPackage(
            price: 9800,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: nil,
            currencyCode: "JPY"
        )

        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("¥816"))
    }

    func testProductPricePerMonthUsesCurrencyPrecisionWithNonUSPaywallLocale() {
        let package = discountTestPackage(
            price: 9800,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: nil,
            currencyCode: "JPY"
        )

        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}",
            with: package,
            locale: Locale(identifier: "de_DE"),
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("816\u{00a0}¥"))
    }

    func testProductPricePerMonthFallsBackWithoutCurrencyCode() {
        var product = TestStoreProduct(
            localizedTitle: "Pro",
            price: 29.99,
            currencyCode: "USD",
            localizedPriceString: "$29.99",
            productIdentifier: "com.revenuecat.product.currency_fallback",
            productType: .autoRenewableSubscription,
            localizedDescription: "Pro",
            subscriptionPeriod: .init(value: 1, unit: .year),
            locale: Locale(identifier: "en_US")
        )
        product.currencyCode = nil
        let package = Package(
            identifier: PackageType.annual.identifier,
            packageType: .annual,
            storeProduct: product.toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("$29.99"))
    }

    func testDiscountFormattingUsesPaywallFormatterWhenStoreFormatterIsUnavailable() {
        var product = TestStoreProduct(
            localizedTitle: "Pro",
            price: 29.99,
            currencyCode: "USD",
            localizedPriceString: "$29.99",
            productIdentifier: "com.revenuecat.product.currency_fallback",
            productType: .autoRenewableSubscription,
            localizedDescription: "Pro",
            subscriptionPeriod: .init(value: 1, unit: .year),
            locale: Locale(identifier: "en_US")
        )
        product.currencyCode = nil
        let package = Package(
            identifier: PackageType.annual.identifier,
            packageType: .annual,
            storeProduct: product.toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "en_US")
        formatter.currencyCode = "USD"

        let result = VariablesV2.productAbsoluteDiscount.formatDiscountPrice(
            1.23,
            package: package,
            priceFormatting: .init(
                locale: Locale(identifier: "en_US"),
                allowsRightToLeftSymbol: false,
                showZeroDecimalPlacePrices: false
            ),
            paywallFormatter: formatter
        )

        expect(result).to(equal("$1.23"))
    }

    func testCurrencyFractionDigitsPrefersPaywallFormatterThenStoreFormatter() {
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 3

        expect(VariablesV2.productPrice.currencyFractionDigits(
            package: TestData.monthlyPackage,
            paywallFormatter: formatter
        )).to(equal(3))
        expect(VariablesV2.productPrice.currencyFractionDigits(
            package: TestData.monthlyPackage,
            paywallFormatter: nil
        )).to(equal(2))
    }

    func testProductPricePerYear() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_year }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$83.88"))
    }

    func testProductPeriod() {
        let result = variableHandler.processVariables(
            in: "{{ product.period }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("month"))
    }

    func testProductPeriodMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.period }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("3 months"))
    }

    func testProductPeriodAbbreviated() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_abbreviated }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("mo"))
    }

    func testProductPeriodAbbreviatedMultipleMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_abbreviated }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("3mo"))
    }

    /// Paywall copy types the separator literally, which no variable substitution reaches.
    func testLiteralPeriodAbbreviationIsExpandedForAccessibility() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}/mo",
            with: TestData.annualPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            spoken: true
        )

        expect(result).to(equal("$4.49 monthly"))
    }

    func testLiteralPeriodAbbreviationIsLeftAloneForDisplay() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_month }}/mo",
            with: TestData.annualPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("$4.49/mo"))
    }

    /// The expansion runs after both the V2 and V1 passes, so it must be idempotent.
    /// A URL path segment can look exactly like an abbreviation. Rewriting one breaks the link,
    /// and a broken link makes VoiceOver read the literal `[title](url)` markdown.
    func testLinkURLIsNotMistakenForAPeriod() {
        let localizations = ["month_short": "mo", "monthly": "monthly"]

        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "[Terms](https://rev.cat/mo)",
                localizations: localizations
            ),
            "[Terms](https://rev.cat/mo)"
        )
        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "See https://rev.cat/mo for details",
                localizations: localizations
            ),
            "See https://rev.cat/mo for details"
        )
        // A digit before the segment is what a price looks like, so the URL has to be skipped
        // as a URL rather than by what precedes the slash.
        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "[Docs](https://rev.cat/v2/mo)",
                localizations: localizations
            ),
            "[Docs](https://rev.cat/v2/mo)"
        )
    }

    /// `day_short` is "day" in English, so an ordinary URL path hits this.
    func testLinkURLWithDayPathIsNotExpanded() {
        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "See https://rev.cat/2024/day for details",
                localizations: ["day_short": "day", "daily": "daily"]
            ),
            "See https://rev.cat/2024/day for details"
        )
        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "$1/day",
                localizations: ["day_short": "day", "daily": "daily"]
            ),
            "$1 daily"
        )
    }

    /// The guard keys on the character before the slash, so a price still expands.
    func testPriceStillExpandsAlongsideALink() {
        XCTAssertEqual(
            VariableHandlerV2.expandPeriodAbbreviations(
                in: "$5.83/mo. See [terms](https://rev.cat/mo).",
                localizations: ["month_short": "mo", "monthly": "monthly"]
            ),
            "$5.83 monthly. See [terms](https://rev.cat/mo)."
        )
    }

    func testPeriodAbbreviationExpansionIsIdempotent() {
        let once = VariableHandlerV2.expandPeriodAbbreviations(
            in: "$6.99/mo and $69.99/yr",
            localizations: localizations["en_US"]!
        )
        let twice = VariableHandlerV2.expandPeriodAbbreviations(
            in: once,
            localizations: localizations["en_US"]!
        )

        expect(once).to(equal("$6.99 monthly and $69.99 yearly"))
        expect(twice).to(equal(once))
    }

    /// Long forms expand too: paywall copy writes "/month" more often than "/mo", and
    /// `product.period_abbreviated` resolves to the long form when spoken.
    func testSpelledOutPeriodIsExpanded() {
        expect(VariableHandlerV2.expandPeriodAbbreviations(
            in: "$4.16/month",
            localizations: self.localizations["en_US"]!
        )).to(equal("$4.16 monthly"))

        expect(VariableHandlerV2.expandPeriodAbbreviations(
            in: "$1.99/week",
            localizations: self.localizations["en_US"]!
        )).to(equal("$1.99 weekly"))

        expect(VariableHandlerV2.expandPeriodAbbreviations(
            in: "$69.99/year",
            localizations: self.localizations["en_US"]!
        )).to(equal("$69.99 yearly"))
    }

    /// `day_short` is "day", so the short and long paths were already inconsistent between units.
    func testShortAndLongFormsAgreeAcrossUnits() {
        let localizations = self.localizations["en_US"]!

        for (written, spoken) in [("mo", "monthly"), ("month", "monthly"),
                                  ("wk", "weekly"), ("week", "weekly"),
                                  ("day", "daily")] {
            expect(VariableHandlerV2.expandPeriodAbbreviations(
                in: "$1/\(written)",
                localizations: localizations
            )).to(equal("$1 \(spoken)"))
        }
    }

    func testPeriodAbbreviationExpansionUsesPaywallLocalizations() {
        var german = localizations["en_US"]!
        german["month_short"] = "Mon."
        german["monthly"] = "monatlich"

        let result = VariableHandlerV2.expandPeriodAbbreviations(
            in: "9,99 €/Mon.",
            localizations: german
        )

        expect(result).to(equal("9,99 € monatlich"))
    }

    func testProductPeriodAbbreviatedForAccessibility() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_abbreviated }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            spoken: true
        )
        expect(result).to(equal("month"))
    }

    func testProductPeriodInDays() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_in_days }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("30"))
    }

    func testProductPeriodInWeeks() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_in_weeks }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("4"))
    }

    func testProductPeriodInMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_in_months }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("1"))
    }

    func testProductPeriodInYears() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_in_years }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("0"))
    }

    func testProductPeriodWithUnit1Month() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_with_unit }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("1 month"))
    }

    func testProductPeriodWithUnit3Months() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_with_unit }}",
            with: TestData.threeMonthPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("3 months"))
    }

    func testProductFreeOfferPrice() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("free"))
    }

    func testProductFreeOfferPricePerDay() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_day }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("free"))
    }

    func testProductFreeOfferPricePerWeek() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_week }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("free"))
    }

    func testOfferPricePerMonthReturnsEmptyForDayBasedTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testOfferPricePerMonthUsesCurrencyPrecision() {
        let package = discountTestPackage(
            price: 19.999,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(
                paymentMode: .payUpFront,
                price: 9.999,
                period: .init(value: 1, unit: .year),
                periods: 1
            ),
            currencyCode: "KWD",
            localizedPriceString: "KWD\u{00a0}19.999"
        )

        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("KWD\u{00a0}0.833"))
    }

    func testPromoOfferPricePerDayUsesCurrencyPrecision() {
        let package = discountTestPackage(
            price: 19600,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(
                paymentMode: .payUpFront,
                price: 9800,
                period: .init(value: 1, unit: .year),
                periods: 1
            ),
            currencyCode: "JPY",
            localizedPriceString: "¥19,600",
            isPromotionalOffer: true
        )
        let discount = package.storeProduct.discounts.first!

        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_day }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false,
            promoOffer: .init(
                discount: discount,
                signedData: .init(identifier: "", keyIdentifier: "", nonce: .init(), signature: "", timestamp: 0)
            )
        )

        expect(result).to(equal("¥26"))
    }

    func testOfferPricePerYearReturnsEmptyForDayBasedTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_year }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    // MARK: - offer_price_with_zero

    func testOfferPriceWithZeroRendersTheAmountForAFreeTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_with_zero }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$0.00"))
    }

    func testOfferPriceWithZeroPerDayRendersTheAmountForAFreeTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_with_zero_per_day }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$0.00"))
    }

    func testOfferPriceWithZeroPerWeekRendersTheAmountForAFreeTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_with_zero_per_week }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$0.00"))
    }

    /// Same period guard as `offer_price_per_month`: a one week trial has no monthly equivalent.
    func testOfferPriceWithZeroPerMonthStillReturnsEmptyForAWeeklyTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_with_zero_per_month }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    /// A paid offer is unaffected: `_with_zero` only changes what a free trial renders.
    func testOfferPriceWithZeroMatchesOfferPriceForAPaidOffer() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_with_zero }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$1.99"))
    }

    /// The existing variables keep substituting the word, that behavior is not changing.
    func testOfferPriceStillRendersTheWordForAFreeTrial() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }} {{ product.offer_price_per_day }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("free free"))
    }

    func testProductPayUpFrontOfferPrice() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$1.99"))
    }

    func testOfferPriceUsesDisplayedPriceCurrencyTokenWhenFormatterLocaleDoesNotMatch() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: mismatchedFormatterLocalePackage(price: 6.99, localizedPriceString: "$6.99"),
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(result).to(equal("$6.99"))
    }

    func testProductPayUpFrontOfferPricePerDay() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_day }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$0.28"))
    }

    func testProductPayUpFrontPromoOfferPrice() {
        let discount = TestData.packageWithPromoOfferPayUpFront.storeProduct.discounts.first!
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithPromoOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            promoOffer: .init(
                discount: discount,
                signedData: .init(identifier: "", keyIdentifier: "", nonce: .init(), signature: "", timestamp: 0)
            )
        )
        expect(result).to(equal("$1.99"))
    }

    func testProductPayUpFrontPromoOfferPricePerDay() {
        let discount = TestData.packageWithPromoOfferPayUpFront.storeProduct.discounts.first!

        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_day }}",
            with: TestData.packageWithPromoOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true,
            promoOffer: .init(
                discount: discount,
                signedData: .init(identifier: "", keyIdentifier: "", nonce: .init(), signature: "", timestamp: 0)
            )
        )
        expect(result).to(equal("$0.28"))
    }

    func testProductPayUpFrontOfferPricePerWeek() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_week }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$1.99"))
    }

    func testProductPayUpFrontOfferPricePerMonth() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductPayUpFrontOfferPricePerYear() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_year }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductOfferPeriod() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("week"))
    }

    func testProductOfferPeriodAbbreviated() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_abbreviated }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("wk"))
    }

    func testProductOfferPeriodInDays() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_days }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("7"))
    }

    func testProductOfferPeriodInWeeks() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_weeks }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("1"))
    }

    func testProductOfferPeriodInMonths() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_months }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductOfferPeriodInYears() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_years }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductOfferPeriodWithUnit() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_with_unit }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("1 week"))
    }

    func testProductOfferEndDate() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_end_date }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("December 19, 2024"))
    }

    func testProductSecondaryOfferPrice() {
        let result = variableHandler.processVariables(
            in: "{{ product.secondary_offer_price }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductSecondaryOfferPeriod() {
        let result = variableHandler.processVariables(
            in: "{{ product.secondary_offer_period }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductSecondaryOfferPeriodAbbreviated() {
        let result = variableHandler.processVariables(
            in: "{{ product.secondary_offer_period_abbreviated }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductRelativeDiscount() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: Self.variableMapping,
            functionCompatibilityMap: Self.functionMapping,
            discountRelativeToMostExpensivePerMonth: 0.3,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "{{ product.relative_discount }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("30%"))
    }

    func testArabicPaywallUsesArabicDigitsForPricesAndDiscounts() {
        let package = self.monthlyPackage(storeKitLocale: Locale(identifier: "en_US"))

        let result = self.pricesAndDiscount(package, priceLocale: Locale(identifier: "ar_SA"))

        expect(result) == [
            Self.formatted(2.58, "USD", "ar_SA"),
            Self.formatted(2.58, "USD", "ar_SA"),
            "٣٠%"
        ]
        expect(result[0]).to(contain("٢٫٥٨"))
    }

    func testPriceLocaleWithLatinNumbersUsesWesternDigits() {
        let package = self.monthlyPackage(storeKitLocale: Locale(identifier: "en_US"))

        let result = self.pricesAndDiscount(package, priceLocale: Locale(identifier: "ar_SA@numbers=latn"))

        expect(result) == [
            Self.formatted(2.58, "USD", "ar_SA@numbers=latn"),
            Self.formatted(2.58, "USD", "ar_SA@numbers=latn"),
            "30%"
        ]
        expect(result[0]).to(contain("2.58"))
    }

    func testEnglishPaywallUsesWesternDigitsWhenStoreKitFormatsInArabic() {
        let package = self.monthlyPackage(
            storeKitLocale: Locale(identifier: "ar_SA"),
            localizedPriceString: Self.formatted(2.58, "USD", "ar_SA")
        )

        let result = self.pricesAndDiscount(package, priceLocale: Locale(identifier: "en_US"))

        expect(result) == ["$2.58", "$2.58", "30%"]
    }

    func testPriceLocaleDefaultsToPaywallLocale() {
        let package = self.monthlyPackage(
            storeKitLocale: Locale(identifier: "ar_SA"),
            localizedPriceString: Self.formatted(2.58, "USD", "ar_SA")
        )

        let result = self.pricesAndDiscount(package, priceLocale: nil)

        expect(result) == ["$2.58", "$2.58", "30%"]
    }

    func testPricePerPeriodUsesSameFormatterAsFullPrice() {
        let package = self.monthlyPackage(storeKitLocale: Locale(identifier: "en_US"), periodValue: 12)

        let result = self.variable(
            "{{ product.price }}|{{ product.price_per_month }}|{{ product.price_per_period_abbreviated }}",
            package,
            priceLocale: Locale(identifier: "ar_SA")
        )

        expect(result) == [
            Self.formatted(2.58, "USD", "ar_SA"),
            Self.formatted(0.21, "USD", "ar_SA"),
            "\(Self.formatted(2.58, "USD", "ar_SA"))/١٢mo"
        ].joined(separator: "|")
    }

    func testOfferVariablesUsePriceLocale() {
        let package = self.monthlyPackage(
            storeKitLocale: Locale(identifier: "en_US"),
            introDiscount: .init(
                identifier: "intro",
                price: 1.29,
                localizedPriceString: "$1.29",
                paymentMode: .payUpFront,
                subscriptionPeriod: .init(value: 1, unit: .month),
                numberOfPeriods: 1,
                type: .introductory
            )
        )

        let result = self.variable(
            "{{ product.offer_price }}|{{ product.offer_relative_discount }}|{{ product.offer_absolute_discount }}",
            package,
            priceLocale: Locale(identifier: "ar_SA")
        )

        expect(result) == [
            Self.formatted(1.29, "USD", "ar_SA"),
            "٥٠%",
            Self.formatted(1.29, "USD", "ar_SA")
        ].joined(separator: "|")
    }

    func testUsesStorefrontCurrencySymbolForBaseOfferAndDerivedPrices() {
        let result = self.process(
            "{{ product.price }}|{{ product.price_per_month }}|{{ product.offer_price }}|"
                + "{{ product.offer_absolute_discount }}|{{ product.currency_symbol }}|{{ product.currency_code }}",
            self.polishStoreKitPackage(),
            priceLocale: Locale(identifier: "en_PL"),
            numberingSystem: nil
        )

        expect(result.replacingOccurrences(of: "\u{00a0}", with: " ")) ==
            "120,00 zł|40,00 zł|60,00 zł|60,00 zł|zł|PLN"
    }

    func testStorefrontCurrencySymbolPreservesExplicitNumberingAndWholePrices() {
        let result = self.process(
            "{{ product.price }}",
            self.polishStoreKitPackage(),
            priceLocale: Locale(identifier: "en_PL"),
            numberingSystem: "arab",
            showZeroDecimalPlacePrices: true
        )

        expect(result.replacingOccurrences(of: "\u{00a0}", with: " ")) == "١٢٠ zł"
    }

    func testEnglishPaywallKeepsLocaleFormattingForArabicStorefrontPricesAndOffers() {
        let package = Package(
            identifier: "saudi_storefront",
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 299.99,
                currencyCode: "SAR",
                localizedPriceString: "\u{200f}٢٩٩٫٩٩\u{00a0}ر.س.\u{200f}",
                productIdentifier: "com.revenuecat.product.saudi_storefront",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 1, unit: .month),
                introductoryDiscount: .init(
                    identifier: "intro",
                    price: 149.99,
                    localizedPriceString: "\u{200f}١٤٩٫٩٩\u{00a0}ر.س.\u{200f}",
                    paymentMode: .payUpFront,
                    subscriptionPeriod: .init(value: 1, unit: .month),
                    numberOfPeriods: 1,
                    type: .introductory
                ),
                locale: Locale(identifier: "ar_SA")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let result = self.process(
            "{{ product.price }}|{{ product.offer_price }}|{{ product.offer_price_per_month }}",
            package,
            priceLocale: Locale(identifier: "en_SA"),
            numberingSystem: nil
        )

        // Foundation uses the Saudi riyal sign on iOS 27, so the ISO-code override no longer runs.
        let expectedEnglishSymbol: String
        let expectedArabicSymbol: String
        if #available(iOS 27.0, macOS 27.0, tvOS 27.0, watchOS 27.0, visionOS 27.0, *) {
            expectedEnglishSymbol = "\u{20c1}"
            expectedArabicSymbol = expectedEnglishSymbol
        } else {
            expectedEnglishSymbol = "SAR"
            expectedArabicSymbol = "ر.س."
        }

        let normalizedResult = result
            .replacingOccurrences(of: "\u{200e}", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
        expect(normalizedResult) == ["299.99", "149.99", "149.99"]
            .map { "\(expectedEnglishSymbol) \($0)" }
            .joined(separator: "|")

        let arabicPaywallPrice = self.process(
            "{{ product.offer_price }}",
            package,
            paywallLocale: Locale(identifier: "ar_SA"),
            priceLocale: Locale(identifier: "en_SA"),
            numberingSystem: nil
        )
        expect(arabicPaywallPrice).to(contain(expectedArabicSymbol, "149.99"))
    }

    private func polishStoreKitPackage() -> Package {
        return Package(
            identifier: "polish_storefront",
            packageType: .threeMonth,
            storeProduct: TestStoreProduct(
                localizedTitle: "Quarterly",
                price: 120,
                currencyCode: "PLN",
                localizedPriceString: "120,00 zł",
                productIdentifier: "com.revenuecat.product.polish_storefront",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO quarterly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: 3, unit: .month),
                introductoryDiscount: .init(
                    identifier: "intro",
                    price: 60,
                    localizedPriceString: "60,00 zł",
                    paymentMode: .payUpFront,
                    subscriptionPeriod: .init(value: 3, unit: .month),
                    numberOfPeriods: 1,
                    type: .introductory
                ),
                locale: Locale(identifier: "pl_PL")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )
    }

    func testPeriodVariablesUsePriceLocale() {
        let package = self.monthlyPackage(storeKitLocale: Locale(identifier: "en_US"), periodValue: 3)

        let result = self.variable(
            "{{ product.period_abbreviated }}|{{ product.period_with_unit }}|{{ product.offer_period_with_unit }}",
            package,
            priceLocale: Locale(identifier: "ar_SA")
        )

        expect(result) == "٣mo|٣ months|٣ months"
    }

    func testPeriodInUnitVariablesUsePriceLocale() {
        let package = self.monthlyPackage(storeKitLocale: Locale(identifier: "en_US"), periodValue: 3)

        let result = self.variable(
            "{{ product.period_in_days }}|{{ product.period_in_weeks }}|"
                + "{{ product.period_in_months }}|{{ product.period_in_years }}",
            package,
            priceLocale: Locale(identifier: "ar_SA")
        )

        let period = package.storeProduct.subscriptionPeriod
        let expected = [SubscriptionPeriod.Unit.day, .week, .month, .year].map {
            String(format: "%d", locale: Locale(identifier: "ar_SA"), period?.periodInUnit(unit: $0) ?? -1)
        }
        expect(result) == expected.joined(separator: "|")
        expect(result).to(contain("٣"))
        expect(result.unicodeScalars.contains { CharacterSet(charactersIn: "0123456789").contains($0) }) == false
    }

    func testOfferPeriodInUnitVariablesUsePriceLocale() {
        let package = self.monthlyPackage(
            storeKitLocale: Locale(identifier: "en_US"),
            introDiscount: .init(
                identifier: "intro",
                price: 1.29,
                localizedPriceString: "$1.29",
                paymentMode: .payUpFront,
                subscriptionPeriod: .init(value: 2, unit: .week),
                numberOfPeriods: 1,
                type: .introductory
            )
        )

        let result = self.variable(
            "{{ product.offer_period_in_days }}|{{ product.offer_period_in_weeks }}",
            package,
            priceLocale: Locale(identifier: "ar_SA")
        )

        expect(result) == "١٤|٢"
    }

    private func monthlyPackage(
        storeKitLocale: Locale,
        localizedPriceString: String = "$2.58",
        periodValue: Int = 1,
        introDiscount: TestStoreProductDiscount? = nil
    ) -> Package {
        return Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: 2.58,
                currencyCode: "USD",
                localizedPriceString: localizedPriceString,
                productIdentifier: "com.revenuecat.product.price_locale",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: periodValue, unit: .month),
                introductoryDiscount: introDiscount,
                locale: storeKitLocale
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )
    }

    private func pricesAndDiscount(_ package: Package, priceLocale: Locale?) -> [String] {
        return self.variable(
            "{{ product.price }}|{{ product.price_per_month }}|{{ product.relative_discount }}",
            package,
            priceLocale: priceLocale,
            discountRelativeToMostExpensivePerMonth: 0.3
        ).components(separatedBy: "|")
    }

    private func variable(
        _ text: String,
        _ package: Package,
        priceLocale: Locale?,
        discountRelativeToMostExpensivePerMonth: Decimal? = nil
    ) -> String {
        return VariableHandlerV2(
            variableCompatibilityMap: Self.variableMapping,
            functionCompatibilityMap: Self.functionMapping,
            discountRelativeToMostExpensivePerMonth: discountRelativeToMostExpensivePerMonth,
            showZeroDecimalPlacePrices: false
        ).processVariables(
            in: text,
            with: package,
            locale: locale,
            priceLocale: priceLocale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
    }

    private static func formatted(_ price: Decimal, _ currencyCode: String, _ localeIdentifier: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: localeIdentifier)
        formatter.currencyCode = currencyCode
        return formatter.string(from: price as NSDecimalNumber) ?? ""
    }

    // MARK: - Numbering system override

    func testNumberingSystemOverrideUsesWesternDigitsWithArabicStoreKitLocale() {
        let result = self.numberingSystemVariables(numberingSystem: "latn")

        expect(result) == [
            Self.formatted(7.74, "ar_SA@numbers=latn"),
            Self.formatted(2.58, "ar_SA@numbers=latn"),
            "30%",
            "3mo",
            Self.formatted(3.87, "ar_SA@numbers=latn"),
            Self.formatted(3.87, "ar_SA@numbers=latn")
        ]
        expect(result.joined().unicodeScalars.contains { (0x0660...0x0669).contains($0.value) }) == false
    }

    func testWithoutNumberingSystemOverrideKeepsPriceLocaleDigits() {
        let result = self.numberingSystemVariables(numberingSystem: nil)

        expect(result) == [
            Self.formatted(7.74, "ar_SA"),
            Self.formatted(2.58, "ar_SA"),
            "٣٠%",
            "٣mo",
            Self.formatted(3.87, "ar_SA"),
            Self.formatted(3.87, "ar_SA")
        ]
    }

    func testNumberingSystemOverrideKeepsZeroDecimalPlacePrices() {
        let package = self.arabicStoreKitPackage(price: 2, periodValue: 1, introDiscount: nil)

        let result = self.process(
            "{{ product.price }}",
            package,
            priceLocale: Locale(identifier: "ar_SA"),
            numberingSystem: "latn",
            showZeroDecimalPlacePrices: true
        )

        expect(result) == Self.formatted(2, "ar_SA@numbers=latn", maximumFractionDigits: 0)
        expect(result).toNot(contain(".00"))
    }

    private func numberingSystemVariables(numberingSystem: String?) -> [String] {
        let package = self.arabicStoreKitPackage(
            price: 7.74,
            periodValue: 3,
            introDiscount: .init(
                identifier: "intro",
                price: 3.87,
                localizedPriceString: "StoreKit ٣٫٨٧",
                paymentMode: .payUpFront,
                subscriptionPeriod: .init(value: 3, unit: .month),
                numberOfPeriods: 1,
                type: .introductory
            )
        )

        return self.process(
            "{{ product.price }}|{{ product.price_per_month }}|{{ product.relative_discount }}|"
                + "{{ product.period_abbreviated }}|{{ product.offer_price }}|{{ product.offer_absolute_discount }}",
            package,
            priceLocale: Locale(identifier: "ar_SA"),
            numberingSystem: numberingSystem,
            discountRelativeToMostExpensivePerMonth: 0.3
        ).components(separatedBy: "|")
    }

    private func arabicStoreKitPackage(
        price: Decimal,
        periodValue: Int,
        introDiscount: TestStoreProductDiscount?
    ) -> Package {
        return Package(
            identifier: PackageType.monthly.identifier,
            packageType: .monthly,
            storeProduct: TestStoreProduct(
                localizedTitle: "Monthly",
                price: price,
                currencyCode: "USD",
                localizedPriceString: "StoreKit ٧٫٧٤",
                productIdentifier: "com.revenuecat.product.numbering_system",
                productType: .autoRenewableSubscription,
                localizedDescription: "PRO monthly",
                subscriptionGroupIdentifier: "group",
                subscriptionPeriod: .init(value: periodValue, unit: .month),
                introductoryDiscount: introDiscount,
                locale: Locale(identifier: "ar_SA")
            ).toStoreProduct(),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )
    }

    private func process(
        _ text: String,
        _ package: Package,
        paywallLocale: Locale? = nil,
        priceLocale: Locale? = nil,
        numberingSystem: String?,
        discountRelativeToMostExpensivePerMonth: Decimal? = nil,
        showZeroDecimalPlacePrices: Bool = false
    ) -> String {
        return VariableHandlerV2(
            variableCompatibilityMap: Self.variableMapping,
            functionCompatibilityMap: Self.functionMapping,
            discountRelativeToMostExpensivePerMonth: discountRelativeToMostExpensivePerMonth,
            showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
        ).processVariables(
            in: text,
            with: package,
            locale: paywallLocale ?? self.locale,
            priceLocale: priceLocale,
            numberingSystem: numberingSystem,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
    }

    private static func formatted(
        _ price: Decimal,
        _ localeIdentifier: String,
        maximumFractionDigits: Int? = nil
    ) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: localeIdentifier)
        formatter.currencyCode = "USD"
        if let maximumFractionDigits {
            formatter.maximumFractionDigits = maximumFractionDigits
        }
        return formatter.string(from: price as NSDecimalNumber) ?? ""
    }

    // MARK: - Discount variables

    func testOfferDiscountsProrateAFreeTrialOverTheFirstYear() {
        let package = self.yearlyWithOneWeekTrial()

        // 59.99 - 59.99 * 358 / 365 = 1.15
        expect(self.discountVariable("product.offer_absolute_discount", package)).to(equal("$1.15"))
        expect(self.discountVariable("product.offer_relative_discount", package)).to(equal("2%"))
    }

    func testFullPeriodDiscountsWithOfferIncludeTheOfferInTheFirstYear() {
        let package = self.yearlyWithOneWeekTrial()

        // 9.99 * 12 - 59.99 * 358 / 365 = 61.04
        expect(self.discountVariable("product.absolute_discount_with_offer_full_period", package, mostExpensive: 9.99))
            .to(equal("$61.04"))
        expect(self.discountVariable("product.relative_discount_with_offer_full_period", package, mostExpensive: 9.99))
            .to(equal("51%"))
    }

    func testAbsoluteDiscountComparesTheStandardPriceWithTheMostExpensiveOverTheProductPeriod() {
        // 9.99 * 12 - 59.99, ignoring the offer
        expect(self.discountVariable("product.absolute_discount", self.yearlyWithOneWeekTrial(), mostExpensive: 9.99))
            .to(equal("$59.89"))
    }

    func testAbsoluteDiscountIsNotOneCentTooLow() {
        let package = discountTestPackage(
            price: 119.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: nil
        )

        // 19.99 * 12 - 119.99
        expect(self.discountVariable("product.absolute_discount", package, mostExpensive: 19.99))
            .to(equal("$119.89"))
    }

    func testDiscountsWithOfferCompareTheOfferTermWithTheMostExpensive() {
        let package = discountTestPackage(
            price: 99.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(paymentMode: .payUpFront, price: 52.99, period: .init(value: 1, unit: .year), periods: 1)
        )

        // (9.99 - 52.99 / 12) / 9.99 and 9.99 * 12 - 52.99
        expect(self.discountVariable("product.relative_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("56%"))
        expect(self.discountVariable("product.absolute_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("$66.89"))
    }

    func testDiscountsWithOfferMeasureAShortOfferOverItsOwnTerm() {
        let package = discountTestPackage(
            price: 99.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(paymentMode: .payAsYouGo, price: 0.99, period: .init(value: 1, unit: .month), periods: 1)
        )

        // 9.99 - 0.99 over the offer month
        expect(self.discountVariable("product.absolute_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("$9.00"))
        expect(self.discountVariable("product.relative_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("90%"))
        // 9.99 * 12 - (0.99 + 99.99 * 335 / 365) over the first year
        expect(self.discountVariable("product.absolute_discount_with_offer_full_period", package, mostExpensive: 9.99))
            .to(equal("$27.12"))
        expect(self.discountVariable("product.relative_discount_with_offer_full_period", package, mostExpensive: 9.99))
            .to(equal("23%"))
        // 99.99 - (0.99 + 99.99 * 335 / 365) over the first year
        expect(self.discountVariable("product.offer_absolute_discount", package, mostExpensive: 9.99))
            .to(equal("$7.23"))
        expect(self.discountVariable("product.offer_relative_discount", package, mostExpensive: 9.99))
            .to(equal("7%"))
    }

    func testDiscountsWithOfferTreatAFreeTrialAsNoOffer() {
        let package = self.yearlyWithOneWeekTrial()

        expect(self.discountVariable("product.absolute_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("$59.89"))
        expect(self.discountVariable("product.relative_discount_with_offer", package, mostExpensive: 9.99))
            .to(equal("50%"))
    }

    func testOfferDiscountsCountOnlyTheFirstPeriodOfAPayAsYouGoOffer() {
        let package = self.monthlyWithThreeHalfPriceMonths()

        expect(self.discountVariable("product.offer_absolute_discount", package)).to(equal("$5.00"))
        expect(self.discountVariable("product.offer_relative_discount", package)).to(equal("50%"))
    }

    func testOfferDiscountsProrateAPayUpFrontOfferLongerThanThePeriod() {
        let package = discountTestPackage(
            price: 9.99,
            period: .init(value: 1, unit: .month),
            packageType: .monthly,
            offer: .init(paymentMode: .payUpFront, price: 19.99, period: .init(value: 3, unit: .month), periods: 1)
        )

        // 9.99 - 19.99 / 3
        expect(self.discountVariable("product.offer_absolute_discount", package)).to(equal("$3.33"))
    }

    func testOfferDiscountsChargeTheRegularPriceForThePeriodAfterAShortOffer() {
        let package = discountTestPackage(
            price: 9.99,
            period: .init(value: 1, unit: .month),
            packageType: .monthly,
            offer: .init(paymentMode: .freeTrial, price: 0, period: .init(value: 1, unit: .week), periods: 1)
        )

        // 9.99 * 7 / 30
        expect(self.discountVariable("product.offer_absolute_discount", package)).to(equal("$2.33"))
    }

    func testAbsoluteDiscountsDropTrailingZerosWhenConfigured() {
        expect(self.discountVariable(
            "product.offer_absolute_discount",
            self.monthlyWithThreeHalfPriceMonths(),
            showZeroDecimalPlacePrices: true
        )).to(equal("$5"))
    }

    func testDiscountsWithOfferMatchAbsoluteDiscountWhenNotEligibleForTheOffer() {
        let package = self.yearlyWithOneWeekTrial()

        for variable in ["product.offer_relative_discount", "product.offer_absolute_discount"] {
            expect(self.discountVariable(variable, package, mostExpensive: 9.99, isEligibleForIntroOffer: false))
                .to(equal(""), description: variable)
        }
        for variable in [
            "product.absolute_discount",
            "product.absolute_discount_with_offer",
            "product.absolute_discount_with_offer_full_period"
        ] {
            expect(self.discountVariable(variable, package, mostExpensive: 9.99, isEligibleForIntroOffer: false))
                .to(equal("$59.89"), description: variable)
        }
    }

    func testDiscountsVsMostExpensiveAreEmptyWithoutAMostExpensivePrice() {
        for variable in [
            "product.absolute_discount",
            "product.relative_discount_with_offer",
            "product.absolute_discount_with_offer",
            "product.relative_discount_with_offer_full_period",
            "product.absolute_discount_with_offer_full_period"
        ] {
            expect(self.discountVariable(variable, self.yearlyWithOneWeekTrial())).to(equal(""), description: variable)
        }
    }

    func testAbsoluteDiscountIsEmptyForTheMostExpensiveProduct() {
        let package = discountTestPackage(
            price: 9.99,
            period: .init(value: 1, unit: .month),
            packageType: .monthly,
            offer: nil
        )

        expect(self.discountVariable("product.absolute_discount", package, mostExpensive: 9.99)).to(equal(""))
    }

    func testDiscountVariablesAreEmptyForLifetime() {
        for variable in Self.discountVariables {
            expect(self.discountVariable(variable, TestData.lifetimePackage, mostExpensive: 9.99))
                .to(equal(""), description: variable)
        }
    }

    func testDiscountVariablesIgnoreAnOfferWithoutPeriods() {
        let package = discountTestPackage(
            price: 99.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(paymentMode: .payAsYouGo, price: 0.99, period: .init(value: 1, unit: .month), periods: 0)
        )

        for variable in [
            "product.offer_relative_discount",
            "product.offer_absolute_discount",
            "product.relative_discount_with_offer",
            "product.absolute_discount_with_offer"
        ] {
            expect(self.discountVariable(variable, package, mostExpensive: 9.99)).to(equal(""), description: variable)
        }
        // 9.99 * 12 - 99.99, as without an offer
        expect(self.discountVariable("product.absolute_discount_with_offer_full_period", package, mostExpensive: 9.99))
            .to(equal("$19.89"))
    }

    func testRelativeDiscountsUseTheUnroundedAmount() {
        let package = discountTestPackage(
            price: 50,
            period: .init(value: 1, unit: .week),
            packageType: .weekly,
            offer: .init(paymentMode: .freeTrial, price: 0, period: .init(value: 3, unit: .day), periods: 1),
            currencyCode: "JPY"
        )

        // 50 * 3 / 7 = 21.43 saved, shown as ¥21, but 43% rather than 21 / 50
        expect(self.discountVariable("product.offer_relative_discount", package)).to(equal("43%"))
    }

    func testDiscountsVsMostExpensiveUseTheExactMostExpensivePricePerMonth() {
        let quarterly = discountTestPackage(
            price: 29.99,
            period: .init(value: 3, unit: .month),
            packageType: .threeMonth,
            offer: nil
        )
        let annual = discountTestPackage(
            price: 59.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: nil
        )
        let mostExpensive = PackageContext.VariableContext(packages: [quarterly, annual])
            .exactMostExpensivePricePerMonth

        // 29.99 / 3 * 12 - 59.99, not 9.99 * 12 - 59.99
        expect(self.discountVariable("product.absolute_discount", annual, mostExpensive: mostExpensive))
            .to(equal("$59.97"))
    }

    private static let discountVariables = [
        "product.absolute_discount",
        "product.offer_relative_discount",
        "product.offer_absolute_discount",
        "product.relative_discount_with_offer",
        "product.absolute_discount_with_offer",
        "product.relative_discount_with_offer_full_period",
        "product.absolute_discount_with_offer_full_period"
    ]

    private func yearlyWithOneWeekTrial() -> Package {
        return discountTestPackage(
            price: 59.99,
            period: .init(value: 1, unit: .year),
            packageType: .annual,
            offer: .init(paymentMode: .freeTrial, price: 0, period: .init(value: 1, unit: .week), periods: 1)
        )
    }

    private func monthlyWithThreeHalfPriceMonths() -> Package {
        return discountTestPackage(
            price: 9.99,
            period: .init(value: 1, unit: .month),
            packageType: .monthly,
            offer: .init(paymentMode: .payAsYouGo, price: 4.99, period: .init(value: 1, unit: .month), periods: 3)
        )
    }

    private func discountVariable(
        _ variable: String,
        _ package: Package,
        mostExpensive: Decimal? = nil,
        isEligibleForIntroOffer: Bool = true,
        showZeroDecimalPlacePrices: Bool = false
    ) -> String {
        return VariableHandlerV2(
            variableCompatibilityMap: Self.variableMapping,
            functionCompatibilityMap: Self.functionMapping,
            discountRelativeToMostExpensivePerMonth: nil,
            mostExpensivePricePerMonth: mostExpensive,
            showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
        ).processVariables(
            in: "{{ \(variable) }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: isEligibleForIntroOffer
        )
    }

    func testFunctionUppercase() {
        let result = variableHandler.processVariables(
            in: "{{ product.period | uppercase }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("MONTH"))
    }

    func testFunctionLowercase() {
        let result = variableHandler.processVariables(
            in: "{{ product.period | lowercase }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("month"))
    }

    func testFunctionCapitalize() {
        let result = variableHandler.processVariables(
            in: "{{ product.period | capitalize }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Month"))
    }

    func testVariableMapping() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [
                "product_name": "product.store_product_name"
            ],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: 0.3,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "Name is {{ product_name }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Name is Monthly"))
    }

    func testVariableMappingWithNoMapping() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: 0.3,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "Name is {{ product_name_that_does_not_exist }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Name is "))
    }

    func testFunctionMapping() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [
                "loud": "uppercase"
            ],
            discountRelativeToMostExpensivePerMonth: 0.3,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "{{ product.store_product_name || loud }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("MONTHLY"))
    }

    func testFunctionMappingWithNoMapping() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: 0.3,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "{{ product.store_product_name || loud }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Monthly"))
    }

    // MARK: - Intro Offer Ineligibility Fallback Tests

    func testOfferPriceFallsBackToProductPriceWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // packageWithIntroOffer product price is $3.99
        expect(result).to(equal("$3.99"))
    }

    func testOfferPricePerDayFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_day }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product price per day ($3.99/month => ~$0.13/day)
        expect(result).to(equal("$0.13"))
    }

    func testOfferPricePerWeekFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_week }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product price per week ($3.99/month => ~$0.91/week)
        expect(result).to(equal("$0.91"))
    }

    func testOfferPricePerMonthFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product price per month ($3.99)
        expect(result).to(equal("$3.99"))
    }

    func testOfferPricePerYearFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_year }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product price per year ($3.99/month => ~$47.88/year)
        expect(result).to(equal("$47.88"))
    }

    func testOfferPeriodFallsBackToProductPeriodWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period (month)
        expect(result).to(equal("month"))
    }

    func testOfferPeriodAbbreviatedFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_abbreviated }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period abbreviated (mo)
        expect(result).to(equal("mo"))
    }

    func testOfferPeriodInDaysFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_days }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period in days (1 month = 30 days)
        expect(result).to(equal("30"))
    }

    func testOfferPeriodInWeeksFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_weeks }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period in weeks (1 month = 4 weeks)
        expect(result).to(equal("4"))
    }

    func testOfferPeriodInMonthsFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_months }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period in months (1)
        expect(result).to(equal("1"))
    }

    func testOfferPeriodInYearsFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_in_years }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period in years (1 month = 0 years)
        expect(result).to(equal("0"))
    }

    func testOfferPeriodWithUnitFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period_with_unit }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Falls back to product period with unit (1 month)
        expect(result).to(equal("1 month"))
    }

    func testOfferEndDateReturnsEmptyWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_end_date }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        expect(result).to(equal(""))
    }

    func testOfferEndDateReturnsEmptyWhenNoIntroOffer() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_end_date }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        // Unlike other offer variables, there's no product fallback for end date
        expect(result).to(equal(""))
    }

    func testPromoOfferPriceWorksWhenIneligibleForIntro() {
        let discount = TestData.packageWithPromoOfferPayUpFront.storeProduct.discounts.first!
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithPromoOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false,
            promoOffer: .init(
                discount: discount,
                signedData: .init(identifier: "", keyIdentifier: "", nonce: .init(), signature: "", timestamp: 0)
            )
        )
        expect(result).to(equal("$1.99"))
    }

    func testPromoOfferPeriodWorksWhenIneligibleForIntro() {
        let discount = TestData.packageWithPromoOfferPayUpFront.storeProduct.discounts.first!
        let result = variableHandler.processVariables(
            in: "{{ product.offer_period }}",
            with: TestData.packageWithPromoOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false,
            promoOffer: .init(
                discount: discount,
                signedData: .init(identifier: "", keyIdentifier: "", nonce: .init(), signature: "", timestamp: 0)
            )
        )
        expect(result).to(equal("week"))
    }

    func testOfferPriceUsesIntroWhenEligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOffer,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("free"))
    }

    func testAnnualProductOfferPriceFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.annualPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        expect(result).to(equal("$53.99"))
    }

    func testAnnualProductOfferPricePerMonthFallsBackWhenIneligible() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.annualPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        expect(result).to(equal("$4.49"))
    }

    func testOfferVariablesWithLifetimeProduct() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }} for {{ product.offer_period }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        // No offer, so offer_period falls back to the product period
        expect(result).to(equal("$119.49 for lifetime"))
    }

    func testOfferVariablesWithConsumableProduct() {
        let result = variableHandler.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.consumablePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("$4.99"))
    }

    // MARK: - Non-Subscription Tests

    func testProductPeriodlyForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.periodly }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("lifetime"))
    }

    func testProductPeriodForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.period }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("lifetime"))
    }

    func testProductPeriodAbbreviatedForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_abbreviated }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("lifetime"))
    }

    func testProductPeriodWithUnitForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.period_with_unit }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("lifetime"))
    }

    func testProductPeriodlyForNonSubscriptionOutsideLifetimePackage() {
        // A non-subscription product in a custom package is not a lifetime purchase, so there is
        // no period to describe and the variable stays empty.
        let result = variableHandler.processVariables(
            in: "{{ product.periodly }}",
            with: TestData.consumablePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductPeriodlyForLifetimeWithoutLocalization() {
        // Older paywalls may be served a localizations payload with no `lifetime` key.
        var withoutLifetime = localizations["en_US"]!
        withoutLifetime.removeValue(forKey: "lifetime")

        let result = variableHandler.processVariables(
            in: "{{ product.periodly }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: withoutLifetime,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductPricePerPeriodForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        // Lifetime products should not have a period suffix (no slash)
        expect(result).to(equal("$119.49"))
    }

    func testProductPricePerPeriodAbbreviatedForLifetime() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.lifetimePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        // Lifetime products should not have a period suffix (no slash)
        expect(result).to(equal("$119.49"))
    }

    func testProductPricePerPeriodForConsumable() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.consumablePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        // Consumable products should not have a period suffix (no slash)
        expect(result).to(equal("$4.99"))
    }

    func testProductPricePerPeriodAbbreviatedForConsumable() {
        let result = variableHandler.processVariables(
            in: "{{ product.price_per_period_abbreviated }}",
            with: TestData.consumablePackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        // Consumable products should not have a period suffix (no slash)
        expect(result).to(equal("$4.99"))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class V2ZeroDecimalPlacePricesTest: TestCase {

    let localizations = [
        "en_US": [
            "day": "day",
            "daily": "daily",
            "day_short": "day",
            "week": "week",
            "weekly": "weekly",
            "week_short": "wk",
            "month": "month",
            "monthly": "monthly",
            "month_short": "mo",
            "year": "year",
            "yearly": "yearly",
            "year_short": "yr",
            "annual": "annual",
            "annually": "annually",
            "annual_short": "yr",
            "lifetime": "lifetime",
            "free_price": "free",
            "percent": "%d%%",
            "num_day_zero": "%d day",
            "num_day_one": "%d day",
            "num_day_two": "%d days",
            "num_day_few": "%d days",
            "num_day_many": "%d days",
            "num_day_other": "%d days",
            "num_week_zero": "%d week",
            "num_week_one": "%d week",
            "num_week_two": "%d weeks",
            "num_week_few": "%d weeks",
            "num_week_many": "%d weeks",
            "num_week_other": "%d weeks",
            "num_month_zero": "%d month",
            "num_month_one": "%d month",
            "num_month_two": "%d months",
            "num_month_few": "%d months",
            "num_month_many": "%d months",
            "num_month_other": "%d months",
            "num_year_zero": "%d year",
            "num_year_one": "%d year",
            "num_year_two": "%d years",
            "num_year_few": "%d years",
            "num_year_many": "%d years",
            "num_year_other": "%d years",
            "num_days_short": "%dd",
            "num_weeks_short": "%dwk",
            "num_months_short": "%dmo",
            "num_years_short": "%dyr"
        ]
    ]

    let locale = Locale(identifier: "en_US")

    // Variable handler with showZeroDecimalPlacePrices enabled
    let variableHandlerWithZeroDecimal = VariableHandlerV2(
        variableCompatibilityMap: [:],
        functionCompatibilityMap: [:],
        discountRelativeToMostExpensivePerMonth: nil,
        showZeroDecimalPlacePrices: true,
        dateProvider: {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: "2024-12-12")!
        }
    )

    // Variable handler with showZeroDecimalPlacePrices disabled (default)
    let variableHandlerWithoutZeroDecimal = VariableHandlerV2(
        variableCompatibilityMap: [:],
        functionCompatibilityMap: [:],
        discountRelativeToMostExpensivePerMonth: nil,
        showZeroDecimalPlacePrices: false,
        dateProvider: {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.date(from: "2024-12-12")!
        }
    )

    func testProductPriceWithZeroDecimalPlacePrices() {
        // With showZeroDecimalPlacePrices: true, whole number prices should not show .00
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$60"))

        // With showZeroDecimalPlacePrices: false, whole number prices should show .00
        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$60.00"))
    }

    func testProductPricePerMonthWithZeroDecimalPlacePrices() {
        // With showZeroDecimalPlacePrices: true, whole number prices should not show .00
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.price_per_month }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$5"))

        // With showZeroDecimalPlacePrices: false, whole number prices should show .00
        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price_per_month }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$5.00"))
    }

    func testProductPricePerPeriodWithZeroDecimalPlacePrices() {
        // With showZeroDecimalPlacePrices: true
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$60/year"))

        // With showZeroDecimalPlacePrices: false
        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price_per_period }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$60.00/year"))
    }

    // MARK: - Discount Zero Decimal Place Tests

    func testOfferPriceRespectsZeroDecimalPlacePrices() {
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOfferPayUpFrontWholeDollar,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$2"))

        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOfferPayUpFrontWholeDollar,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$2.00"))
    }

    func testOfferPriceMatchesProductPriceWhenStoreKitFormatterLocaleDoesNotMatch() {
        // Prices are formatted from their value with the paywall's price locale, not parsed from
        // StoreKit's ro_RO/USD string, so zero decimal places apply and both prices stay consistent.
        let package = mismatchedFormatterLocalePackage(price: 2.00, localizedPriceString: "$2.00")

        let offerPrice = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        let productPrice = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: package,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )

        expect(offerPrice).to(equal("$2"))
        expect(offerPrice).to(equal(productPrice))
    }

    func testOfferPricePerMonthRespectsZeroDecimalPlacePrices() {
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.packageWithIntroOfferPayUpFrontWholeDollar,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$2"))

        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.offer_price_per_month }}",
            with: TestData.packageWithIntroOfferPayUpFrontWholeDollar,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$2.00"))
    }

    func testOfferPriceNonWholeNumberUnaffectedByZeroDecimalFlag() {
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$1.99"))

        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.packageWithIntroOfferPayUpFront,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$1.99"))
    }

    func testOfferPriceFallbackRespectsZeroDecimalPlacePrices() {
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        expect(resultWithZeroDecimal).to(equal("$60"))

        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.offer_price }}",
            with: TestData.annualPackage60,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: false
        )
        expect(resultWithoutZeroDecimal).to(equal("$60.00"))
    }

    func testNonWholeNumberPricesAreUnaffected() {
        // Non-whole number prices should show decimals regardless of flag
        let resultWithZeroDecimal = variableHandlerWithZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithZeroDecimal).to(equal("$6.99"))

        let resultWithoutZeroDecimal = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(resultWithoutZeroDecimal).to(equal("$6.99"))
    }

    // MARK: - Optional Package Tests

    func testProductVariablesReturnEmptyStringWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductCurrencyCodeReturnsEmptyStringWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.currency_code }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductPricePerPeriodReturnsEmptyStringWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.price_per_period }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductPeriodReturnsEmptyStringWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.period }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductStoreProductNameReturnsEmptyStringWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.store_product_name }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testProductCurrencySymbolReturnsEmptyWhenPackageIsNil() {
        let result = variableHandlerWithoutZeroDecimal.processVariables(
            in: "{{ product.currency_symbol }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal(""))
    }

    func testRelativeDiscountWorksWhenPackageIsNil() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: 0.25,
            showZeroDecimalPlacePrices: false
        )

        let result = variableHandler.processVariables(
            in: "{{ product.relative_discount }}",
            with: nil,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("25%"))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class CustomVariablesV2Tests: TestCase {

    let localizations = [
        "en_US": [
            "month": "month"
        ]
    ]

    let locale = Locale(identifier: "en_US")

    // MARK: - Custom Variables Tests

    func testCustomVariableWithSDKProvidedValue() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["player_name": .string("John")],
            defaultCustomVariables: ["player_name": .string("Player")]
        )

        let result = variableHandler.processVariables(
            in: "Hello {{ custom.player_name }}!",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello John!"))
    }

    func testCustomVariableFallsBackToDefaultValue() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: [:],
            defaultCustomVariables: ["player_name": .string("Player")]
        )

        let result = variableHandler.processVariables(
            in: "Hello {{ custom.player_name }}!",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello Player!"))
    }

    func testCustomVariableReturnsEmptyWhenNotFound() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: [:],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Hello {{ custom.unknown_var }}!",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello !"))
    }

    func testCustomVariableWithFunction() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["player_name": .string("john")],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Hello {{ custom.player_name | uppercase }}!",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello JOHN!"))
    }

    func testCustomVariableWithNumericValue() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["max_health": .number(100)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Your max health is {{ custom.max_health }}.",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Your max health is 100."))
    }

    func testCustomVariableWithBooleanValue() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["is_premium": .bool(true)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Premium status: {{ custom.is_premium }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Premium status: true"))
    }

    func testMultipleCustomVariables() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: [
                "player_name": .string("John"),
                "level": .number(42)
            ],
            defaultCustomVariables: [
                "max_health": .number(100)
            ]
        )

        let result = variableHandler.processVariables(
            in: "{{ custom.player_name }} (Level {{ custom.level }}) - Max HP: {{ custom.max_health }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("John (Level 42) - Max HP: 100"))
    }

    func testCustomVariableMixedWithBuiltInVariables() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["player_name": .string("John")],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Hello {{ custom.player_name }}! Subscribe for {{ product.price }}/{{ product.period }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello John! Subscribe for $6.99/month"))
    }

    func testSDKProvidedValueOverridesDefault() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["setting": .string("override")],
            defaultCustomVariables: ["setting": .string("default")]
        )

        let result = variableHandler.processVariables(
            in: "Setting: {{ custom.setting }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Setting: override"))
    }

    func testCustomVariableWithDecimalNumber() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["price": .number(9.99)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Price: {{ custom.price }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Price: 9.99"))
    }

    func testCustomVariableWithNegativeNumber() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["offset": .number(-10)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Offset: {{ custom.offset }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Offset: -10"))
    }

    func testCustomVariableWithBooleanFalse() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["enabled": .bool(false)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Enabled: {{ custom.enabled }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Enabled: false"))
    }

    func testCustomVariableNumberWithFunction() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["level": .number(42)],
            defaultCustomVariables: [:]
        )

        // Functions like uppercase on a number just return the number as string
        let result = variableHandler.processVariables(
            in: "Level: {{ custom.level | uppercase }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Level: 42"))
    }

    func testCustomVariableBoolWithFunction() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["enabled": .bool(true)],
            defaultCustomVariables: [:]
        )

        let result = variableHandler.processVariables(
            in: "Status: {{ custom.enabled | uppercase }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Status: TRUE"))
    }

    func testDefaultCustomVariableWithDifferentTypeThanSDKProvided() {
        // SDK provides a number, default is a string - SDK value should win
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["value": .number(100)],
            defaultCustomVariables: ["value": .string("default")]
        )

        let result = variableHandler.processVariables(
            in: "Value: {{ custom.value }}",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Value: 100"))
    }

    func testVariableLookingLikeCustomButIncorrectSyntaxReturnsEmpty() {
        let variableHandler = VariableHandlerV2(
            variableCompatibilityMap: [:],
            functionCompatibilityMap: [:],
            discountRelativeToMostExpensivePerMonth: nil,
            showZeroDecimalPlacePrices: false,
            customVariables: ["player": .string("John")],
            defaultCustomVariables: [:]
        )

        // Using "custom_player" instead of "custom.player" - should return empty
        // and log a warning about incorrect syntax
        let result = variableHandler.processVariables(
            in: "Hello {{ custom_player }}!",
            with: TestData.monthlyPackage,
            locale: locale,
            localizations: localizations["en_US"]!,
            isEligibleForIntroOffer: true
        )
        expect(result).to(equal("Hello !"))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class CustomVariableValueTests: TestCase {

    func testEnvironmentFiltersInvalidCustomVariableKeys() {
        var environment = EnvironmentValues()

        environment.customPaywallVariables = [
            "valid_key": "kept",
            "invalid-key": "dropped",
            "2fast": "also kept",
            "_private": "also kept"
        ]

        expect(environment.customPaywallVariables).to(equal([
            "valid_key": "kept",
            "2fast": "also kept",
            "_private": "also kept"
        ]))
    }

    // MARK: - stringValue Tests

    func testStringValueForString() {
        let value = CustomVariableValue.string("Hello")
        expect(value.stringValue).to(equal("Hello"))
    }

    func testStringValueForWholeNumber() {
        let value = CustomVariableValue.number(100.0)
        expect(value.stringValue).to(equal("100"))
    }

    func testStringValueForDecimalNumber() {
        let value = CustomVariableValue.number(99.99)
        expect(value.stringValue).to(equal("99.99"))
    }

    func testStringValueForBoolTrue() {
        let value = CustomVariableValue.bool(true)
        expect(value.stringValue).to(equal("true"))
    }

    func testStringValueForBoolFalse() {
        let value = CustomVariableValue.bool(false)
        expect(value.stringValue).to(equal("false"))
    }

    // MARK: - doubleValue Tests

    func testDoubleValueForNumber() {
        let value = CustomVariableValue.number(42.5)
        expect(value.doubleValue).to(equal(42.5))
    }

    func testDoubleValueForString() {
        let value = CustomVariableValue.string("123.45")
        expect(value.doubleValue).to(equal(123.45))
    }

    func testDoubleValueForInvalidString() {
        let value = CustomVariableValue.string("not a number")
        expect(value.doubleValue).to(equal(0))
    }

    func testDoubleValueForBoolTrue() {
        let value = CustomVariableValue.bool(true)
        expect(value.doubleValue).to(equal(1.0))
    }

    func testDoubleValueForBoolFalse() {
        let value = CustomVariableValue.bool(false)
        expect(value.doubleValue).to(equal(0.0))
    }

    // MARK: - boolValue Tests

    func testBoolValueForBool() {
        expect(CustomVariableValue.bool(true).boolValue).to(beTrue())
        expect(CustomVariableValue.bool(false).boolValue).to(beFalse())
    }

    func testBoolValueForNumber() {
        expect(CustomVariableValue.number(1).boolValue).to(beTrue())
        expect(CustomVariableValue.number(42).boolValue).to(beTrue())
        expect(CustomVariableValue.number(-1).boolValue).to(beTrue())
        expect(CustomVariableValue.number(0).boolValue).to(beFalse())
    }

    func testBoolValueForString() {
        expect(CustomVariableValue.string("true").boolValue).to(beTrue())
        expect(CustomVariableValue.string("TRUE").boolValue).to(beTrue())
        expect(CustomVariableValue.string("1").boolValue).to(beTrue())
        expect(CustomVariableValue.string("yes").boolValue).to(beTrue())
        expect(CustomVariableValue.string("YES").boolValue).to(beTrue())
        expect(CustomVariableValue.string("false").boolValue).to(beFalse())
        expect(CustomVariableValue.string("0").boolValue).to(beFalse())
        expect(CustomVariableValue.string("no").boolValue).to(beFalse())
        expect(CustomVariableValue.string("random").boolValue).to(beFalse())
    }

    // MARK: - ExpressibleBy Literal Tests

    func testExpressibleByStringLiteral() {
        let value: CustomVariableValue = "test"
        expect(value).to(equal(.string("test")))
    }

    func testExpressibleByNumericAndBooleanLiterals() {
        let integer: CustomVariableValue = 42
        let double: CustomVariableValue = 4.5
        let boolean: CustomVariableValue = true

        expect(integer).to(equal(.number(42)))
        expect(double).to(equal(.number(4.5)))
        expect(boolean).to(equal(.bool(true)))
    }

    // MARK: - Foundation Bridge Tests

    func testFoundationValuesPreserveSupportedPrimitiveTypes() {
        expect(CustomVariableValue(foundationValue: "value")).to(equal(.string("value")))
        expect(CustomVariableValue(foundationValue: NSNumber(value: true))).to(equal(.bool(true)))
        expect(CustomVariableValue(foundationValue: NSNumber(value: false))).to(equal(.bool(false)))
        expect(CustomVariableValue(foundationValue: NSNumber(value: Int64(42)))).to(equal(.number(42)))
        expect(CustomVariableValue(foundationValue: NSNumber(value: Double(4.5)))).to(equal(.number(4.5)))
    }

    func testFoundationValuesSupportAllNSNumberIntegerAndFloatingPointStorageTypes() {
        let integers: [NSNumber] = [
            NSNumber(value: Int8(1)), NSNumber(value: Int16(2)), NSNumber(value: Int32(3)),
            NSNumber(value: Int64(4)), NSNumber(value: UInt8(5)), NSNumber(value: UInt16(6)),
            NSNumber(value: UInt32(7)), NSNumber(value: UInt64(8))
        ]

        for number in integers {
            expect(CustomVariableValue(foundationValue: number)).to(equal(.number(number.doubleValue)))
        }

        expect(CustomVariableValue(foundationValue: NSNumber(value: Float(1.5)))).to(equal(.number(1.5)))
        expect(CustomVariableValue(foundationValue: NSNumber(value: Double(2.5)))).to(equal(.number(2.5)))
    }

    func testFoundationValueRejectsUnsupportedTypes() {
        expect(CustomVariableValue(foundationValue: Date())).to(beNil())
        expect(CustomVariableValue(foundationValue: NSNull())).to(beNil())
        expect(CustomVariableValue(foundationValue: ["nested": "value"])).to(beNil())
    }

    func testFoundationValueRoundTripsEverySupportedType() {
        let values: [CustomVariableValue] = [
            .string("value"),
            .number(42),
            .number(4.5),
            .bool(true),
            .bool(false)
        ]

        for value in values {
            expect(CustomVariableValue(foundationValue: value.foundationValue)).to(equal(value))
        }
    }

    // MARK: - Dictionary Conversion Tests

    func testAsStringDictionary() {
        let variables: [String: CustomVariableValue] = [
            "name": .string("John"),
            "level": .number(42),
            "premium": .bool(true)
        ]

        let stringDict = variables.asStringDictionary

        expect(stringDict["name"]).to(equal("John"))
        expect(stringDict["level"]).to(equal("42"))
        expect(stringDict["premium"]).to(equal("true"))
    }

}

private struct DiscountTestOffer {

    let paymentMode: StoreProductDiscount.PaymentMode
    let price: Decimal
    let period: SubscriptionPeriod
    let periods: Int

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private func discountTestPackage(
    price: Decimal,
    period: SubscriptionPeriod,
    packageType: PackageType,
    offer: DiscountTestOffer?,
    currencyCode: String = "USD",
    localizedPriceString: String? = nil,
    isPromotionalOffer: Bool = false
) -> Package {
    let testOffer = offer.map {
        TestStoreProductDiscount(
            identifier: "offer",
            price: $0.price,
            localizedPriceString: "$\($0.price)",
            paymentMode: $0.paymentMode,
            subscriptionPeriod: $0.period,
            numberOfPeriods: $0.periods,
            type: isPromotionalOffer ? .promotional : .introductory
        )
    }

    return Package(
        identifier: packageType.identifier,
        packageType: packageType,
        storeProduct: TestStoreProduct(
            localizedTitle: "Pro",
            price: price,
            currencyCode: currencyCode,
            localizedPriceString: localizedPriceString ?? "$\(price)",
            productIdentifier: "com.revenuecat.product.discount_variables",
            productType: .autoRenewableSubscription,
            localizedDescription: "PRO",
            subscriptionGroupIdentifier: "group",
            subscriptionPeriod: period,
            introductoryDiscount: isPromotionalOffer ? nil : testOffer,
            discounts: isPromotionalOffer ? testOffer.map { [$0] } ?? [] : [],
            locale: Locale(identifier: "en_US")
        ).toStoreProduct(),
        offeringIdentifier: "offering",
        webCheckoutUrl: nil
    )
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class WhiskerTests: TestCase {

    func testVariableNamesUseTheSameExpressionsAsRendering() {
        let template = "{{ first }} and {{ second | uppercase }} then {{ third|lowercase|ignored }}"

        expect(Whisker.variableNames(in: template)).to(equal(["first", "second", "third"]))

        let rendered = Whisker(template: template) { variable, function in
            return "\(variable):\(function ?? "none")"
        }.render()

        expect(rendered).to(equal("first:none and second:uppercase then third:lowercase"))
    }

    func testEmptyAndIncompleteExpressionsAreIgnored() {
        let template = "Empty: {{ }} incomplete: {{ product.offer_price"

        expect(Whisker.variableNames(in: template)).to(beEmpty())
        expect(Whisker(template: template, resolve: { _, _ in "resolved" }).render()).to(equal(template))
    }

}

/// Product whose displayed price uses "$" but whose formatter locale (ro_RO) renders USD as "2,00 USD".
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private func mismatchedFormatterLocalePackage(price: Decimal, localizedPriceString: String) -> Package {
    return Package(
        identifier: PackageType.monthly.identifier,
        packageType: .monthly,
        storeProduct: TestStoreProduct(
            localizedTitle: "Monthly",
            price: price,
            currencyCode: "USD",
            localizedPriceString: localizedPriceString,
            productIdentifier: "com.revenuecat.product.mismatched_formatter_locale",
            productType: .autoRenewableSubscription,
            localizedDescription: "PRO monthly",
            subscriptionGroupIdentifier: "group",
            subscriptionPeriod: .init(value: 1, unit: .month),
            introductoryDiscount: .init(
                identifier: "intro",
                price: price,
                localizedPriceString: localizedPriceString,
                paymentMode: .payUpFront,
                subscriptionPeriod: .init(value: 1, unit: .week),
                numberOfPeriods: 1,
                type: .introductory
            ),
            locale: Locale(identifier: "ro_RO")
        ).toStoreProduct(),
        offeringIdentifier: "offering",
        webCheckoutUrl: nil
    )
}

#endif
