//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  VariableHandlerV2.swift
//
//  Created by Josh Holtz on 1/5/25.
// swiftlint:disable file_length

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct VariableHandlerV2 {

    /// Prefix for custom variables in paywall text.
    /// Custom variables use the `{{ custom.variable_name }}` syntax.
    private static let customVariablePrefix = "custom."

    private let variableCompatibilityMap: [String: String]
    private let functionCompatibilityMap: [String: String]

    private let showZeroDecimalPlacePrices: Bool
    private let discountRelativeToMostExpensivePerMonth: Decimal?
    private let mostExpensivePricePerMonth: Decimal?
    private let dateProvider: () -> Date

    /// Custom variables provided by the SDK at runtime.
    private let customVariables: [String: CustomVariableValue]
    /// Default custom variables defined in the dashboard.
    private let defaultCustomVariables: [String: CustomVariableValue]

    init(
        variableCompatibilityMap: [String: String],
        functionCompatibilityMap: [String: String],
        discountRelativeToMostExpensivePerMonth: Decimal?,
        mostExpensivePricePerMonth: Decimal? = nil,
        showZeroDecimalPlacePrices: Bool,
        customVariables: [String: CustomVariableValue] = [:],
        defaultCustomVariables: [String: CustomVariableValue] = [:],
        dateProvider: @escaping () -> Date = { Date() }
    ) {
        self.variableCompatibilityMap = variableCompatibilityMap
        self.functionCompatibilityMap = functionCompatibilityMap
        self.discountRelativeToMostExpensivePerMonth = discountRelativeToMostExpensivePerMonth
        self.mostExpensivePricePerMonth = mostExpensivePricePerMonth
        self.showZeroDecimalPlacePrices = showZeroDecimalPlacePrices
        self.customVariables = customVariables
        self.defaultCustomVariables = defaultCustomVariables
        self.dateProvider = dateProvider
    }

    func processVariables(
        in text: String,
        with package: Package?,
        locale: Locale,
        priceLocale: Locale? = nil,
        numberingSystem: String? = nil,
        localizations: [String: String],
        isEligibleForIntroOffer: Bool,
        promoOffer: PromotionalOffer? = nil,
        countdownTime: CountdownTime? = nil,
        spoken: Bool = false
    ) -> String {
        let context = VariablesV2.ProcessContext(
            package: package,
            locale: locale,
            priceFormatting: .init(
                locale: (priceLocale ?? locale).withNumberingSystem(numberingSystem),
                allowsRightToLeftSymbol: locale.swiftUILayoutDirection == .rightToLeft,
                showZeroDecimalPlacePrices: self.showZeroDecimalPlacePrices
            ),
            localizations: localizations,
            discountRelativeToMostExpensivePerMonth: self.discountRelativeToMostExpensivePerMonth,
            mostExpensivePricePerMonth: self.mostExpensivePricePerMonth,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            date: self.dateProvider(),
            promoOffer: promoOffer,
            countdownTime: countdownTime,
            spoken: spoken
        )

        let whisker = Whisker(template: text) { variableRaw, functionRaw in
            // Check for custom variable first (uses custom. prefix)
            if variableRaw.hasPrefix(Self.customVariablePrefix) {
                let processedValue = self.processCustomVariable(variableRaw)
                let function = functionRaw.flatMap { self.findFunction($0) }
                return function?.process(processedValue) ?? processedValue
            }

            let variable = self.findVariable(variableRaw)
            let function = functionRaw.flatMap { self.findFunction($0) }

            let processedVariable = variable?.process(with: context) ?? ""

            return function?.process(processedVariable) ?? processedVariable
        }

        let rendered = whisker.render()

        guard spoken else {
            return rendered
        }

        return Self.expandPeriodAbbreviations(in: rendered, localizations: localizations)
    }

    /// Both sides come from the paywall's localizations, so expansion stays in its language.
    /// Long forms as well as abbreviations: `product.period_abbreviated` resolves to the long form
    /// when spoken, and paywall copy writes "/month" more often than "/mo".
    private static let periodKeys: [(written: String, spoken: String)] = [
        ("day_short", "daily"),
        ("week_short", "weekly"),
        ("month_short", "monthly"),
        ("year_short", "yearly"),
        ("annual_short", "annually"),
        ("day", "daily"),
        ("week", "weekly"),
        ("month", "monthly"),
        ("year", "yearly"),
        ("annual", "annually")
    ]

    /// Rewrites "$5.83/mo" as "$5.83 monthly". Paywall copy types the separator literally
    /// ("{{ product.price_per_month }}/mo"), which no variable substitution reaches.
    static func expandPeriodAbbreviations(in text: String, localizations: [String: String]) -> String {
        let replacements = self.periodKeys.compactMap { keys -> (String, String)? in
            guard let written = localizations[keys.written], !written.isEmpty,
                  let spoken = localizations[keys.spoken], !spoken.isEmpty else {
                return nil
            }

            return (written, spoken)
        }

        // A URL path segment can read exactly like an abbreviation ("day" is `day_short` in
        // English), and rewriting one breaks the link.
        return Self.outsideURLs(of: text) { segment in
            // Longest first, so "/month" is taken by the long form and not left to "mo".
            replacements
                .sorted { $0.0.count > $1.0.count }
                .reduce(segment) { partial, replacement in
                    let (written, spoken) = replacement
                    // Trailing guard so "/mo" does not match inside a spelled-out "/month".
                    let pattern = "/\\s*" + NSRegularExpression.escapedPattern(for: written) + "(?![\\p{L}])"

                    return partial.replacingOccurrences(
                        of: pattern,
                        with: " " + spoken,
                        options: [.regularExpression, .caseInsensitive]
                    )
                }
        }
    }

    private static let urlPattern = "[A-Za-z][A-Za-z0-9+.-]*://[^\\s)]+"

    /// Applies `transform` to everything except the URLs, which are left byte for byte.
    private static func outsideURLs(of text: String, transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: Self.urlPattern) else {
            return transform(text)
        }

        let full = text as NSString
        var result = ""
        var consumed = 0

        for match in regex.matches(in: text, range: NSRange(location: 0, length: full.length)) {
            let before = NSRange(location: consumed, length: match.range.location - consumed)
            result += transform(full.substring(with: before))
            result += full.substring(with: match.range)
            consumed = match.range.location + match.range.length
        }

        return result + transform(full.substring(from: consumed))
    }

    /// Process a custom variable, returning the resolved value.
    /// Resolution order: SDK-provided value -> default value from dashboard -> empty string (with warning)
    private func processCustomVariable(_ variableRaw: String) -> String {
        let key = String(variableRaw.dropFirst(Self.customVariablePrefix.count))

        // First, check SDK-provided custom variables
        if let value = customVariables[key] {
            return value.stringValue
        }

        // Then, check default values from the dashboard
        if let defaultValue = defaultCustomVariables[key] {
            return defaultValue.stringValue
        }

        // Variable not found - log warning and return empty string
        Logger.warning(Strings.paywall_custom_variable_not_found(variableName: key))
        return ""
    }

    private func findVariable(_ variableRaw: String) -> VariablesV2? {
        guard let originalVariable = VariablesV2(rawValue: variableRaw) else {

            let backSupportedVariableRaw = self.variableCompatibilityMap[variableRaw]

            guard let backSupportedVariableRaw else {
                // Check if this looks like a custom variable with incorrect syntax
                // e.g., "custom_player" or "customPlayer" instead of "custom.player"
                if variableRaw.lowercased().hasPrefix("custom") &&
                    !variableRaw.hasPrefix(Self.customVariablePrefix) {
                    Logger.warning(Strings.paywall_variable_looks_like_custom(variableName: variableRaw))
                } else {
                    Logger.warning(
                        "Paywall variable '\(variableRaw)' is not supported " +
                        "and no backward compatible replacement found."
                    )
                }
                return nil
            }

            guard let backSupportedVariable = VariablesV2(rawValue: backSupportedVariableRaw) else {
                Logger.warning(
                    "Paywall variable '\(variableRaw)' is not supported " +
                    "and could not find backward compatible '\(backSupportedVariableRaw)'."
                )
                return nil
            }

            return backSupportedVariable
        }

        return originalVariable
    }

    private func findFunction(_ functionRaw: String) -> FunctionsV2? {
        guard let originalFunction = FunctionsV2(rawValue: functionRaw) else {

            let backSupportedFunctionRaw = self.functionCompatibilityMap[functionRaw]

            guard let backSupportedFunctionRaw else {
                Logger.warning(
                    "Paywall function '\(functionRaw)' is not supported " +
                    "and no backward compatible replacement found.")
                return nil
            }

            guard let backSupportedFunction = FunctionsV2(rawValue: backSupportedFunctionRaw) else {
                Logger.warning(
                    "Paywall function '\(functionRaw)' is not supported " +
                    "and could not find backward compatible '\(backSupportedFunctionRaw)'.")
                return nil
            }

            return backSupportedFunction
        }

        return originalFunction
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private enum VariableLocalizationKey: String {
    case day = "day"
    case daily = "daily"
    case dayShort = "day_short"
    case week = "week"
    case weekly = "weekly"
    case weekShort = "week_short"
    case month = "month"
    case monthly = "monthly"
    case monthShort = "month_short"
    case year = "year"
    case yearly = "yearly"
    case yearShort = "year_short"
    case annual = "annual"
    case annually = "annually"
    case annualShort = "annual_short"
    case lifetime = "lifetime"
    case freePrice = "free_price"
    case percent = "percent"
    case numDayZero = "num_day_zero"
    case numDayOne = "num_day_one"
    case numDayTwo = "num_day_two"
    case numDayFew = "num_day_few"
    case numDayMany = "num_day_many"
    case numDayOther = "num_day_other"
    case numWeekZero = "num_week_zero"
    case numWeekOne = "num_week_one"
    case numWeekTwo = "num_week_two"
    case numWeekFew = "num_week_few"
    case numWeekMany = "num_week_many"
    case numWeekOther = "num_week_other"
    case numMonthZero = "num_month_zero"
    case numMonthOne = "num_month_one"
    case numMonthTwo = "num_month_two"
    case numMonthFew = "num_month_few"
    case numMonthMany = "num_month_many"
    case numMonthOther = "num_month_other"
    case numYearZero = "num_year_zero"
    case numYearOne = "num_year_one"
    case numYearTwo = "num_year_two"
    case numYearFew = "num_year_few"
    case numYearMany = "num_year_many"
    case numYearOther = "num_year_other"
    case numDaysShort = "num_days_short"
    case numWeeksShort = "num_weeks_short"
    case numMonthsShort = "num_months_short"
    case numYearsShort = "num_years_short"
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum VariablesV2: String, CaseIterable {

    case productCurrencyCode = "product.currency_code"
    case productCurrencySymbol = "product.currency_symbol"
    case productPeriodly = "product.periodly"
    case productPrice = "product.price"
    case productPricePerPeriod = "product.price_per_period"
    case productPricePerPeriodAbbreviated = "product.price_per_period_abbreviated"
    case productPricePerDay = "product.price_per_day"
    case productPricePerWeek = "product.price_per_week"
    case productPricePerMonth = "product.price_per_month"
    case productPricePerYear = "product.price_per_year"
    case productPeriod = "product.period"
    case productPeriodAbbreviated = "product.period_abbreviated"
    case productPeriodInDays = "product.period_in_days"
    case productPeriodInWeeks = "product.period_in_weeks"
    case productPeriodInMonths = "product.period_in_months"
    case productPeriodInYears = "product.period_in_years"
    case productPeriodWithUnit = "product.period_with_unit"
    // These read intro and promo eligibility. `dependsOnOfferEligibility` includes every `product.offer_*` case.
    case productOfferPrice = "product.offer_price"
    case productOfferPricePerDay = "product.offer_price_per_day"
    case productOfferPricePerWeek = "product.offer_price_per_week"
    case productOfferPricePerMonth = "product.offer_price_per_month"
    case productOfferPricePerYear = "product.offer_price_per_year"
    case productOfferPriceWithZero = "product.offer_price_with_zero"
    case productOfferPriceWithZeroPerDay = "product.offer_price_with_zero_per_day"
    case productOfferPriceWithZeroPerWeek = "product.offer_price_with_zero_per_week"
    case productOfferPriceWithZeroPerMonth = "product.offer_price_with_zero_per_month"
    case productOfferPriceWithZeroPerYear = "product.offer_price_with_zero_per_year"
    case productOfferPeriod = "product.offer_period"
    case productOfferPeriodAbbreviated = "product.offer_period_abbreviated"
    case productOfferPeriodInDays = "product.offer_period_in_days"
    case productOfferPeriodInWeeks = "product.offer_period_in_weeks"
    case productOfferPeriodInMonths = "product.offer_period_in_months"
    case productOfferPeriodInYears = "product.offer_period_in_years"
    case productOfferPeriodWithUnit = "product.offer_period_with_unit"
    case productOfferEndDate = "product.offer_end_date"
    case productSecondaryOfferPrice = "product.secondary_offer_price"
    case productSecondaryOfferPeriod = "product.secondary_offer_period"
    case productSecondaryOfferPeriodAbbreviated = "product.secondary_offer_period_abbreviated"
    case productRelativeDiscount = "product.relative_discount"
    case productAbsoluteDiscount = "product.absolute_discount"
    case productOfferRelativeDiscount = "product.offer_relative_discount"
    case productOfferAbsoluteDiscount = "product.offer_absolute_discount"
    case productRelativeDiscountWithOffer = "product.relative_discount_with_offer"
    case productAbsoluteDiscountWithOffer = "product.absolute_discount_with_offer"
    case productRelativeDiscountWithOfferFullPeriod = "product.relative_discount_with_offer_full_period"
    case productAbsoluteDiscountWithOfferFullPeriod = "product.absolute_discount_with_offer_full_period"
    case productStoreProductName = "product.store_product_name"

    // Countdown variables
    case countDaysWithZero = "count_days_with_zero"
    case countDaysWithoutZero = "count_days_without_zero"
    case countHoursWithZero = "count_hours_with_zero"
    case countHoursWithoutZero = "count_hours_without_zero"
    case countMinutesWithZero = "count_minutes_with_zero"
    case countMinutesWithoutZero = "count_minutes_without_zero"
    case countSecondsWithZero = "count_seconds_with_zero"
    case countSecondsWithoutZero = "count_seconds_without_zero"

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum FunctionsV2: String {

    case lowercase
    case uppercase
    case capitalize

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension VariablesV2 {

    struct ProcessContext {
        let package: Package?
        let locale: Locale
        let priceFormatting: PriceFormatting
        let localizations: [String: String]
        let discountRelativeToMostExpensivePerMonth: Decimal?
        let mostExpensivePricePerMonth: Decimal?
        let isEligibleForIntroOffer: Bool
        let date: Date
        let promoOffer: PromotionalOffer?
        let countdownTime: CountdownTime?
        var spoken: Bool = false
    }

    struct PriceFormatting {
        let locale: Locale
        let allowsRightToLeftSymbol: Bool
        let showZeroDecimalPlacePrices: Bool
    }

    struct OfferContext {
        let isEligibleForIntroOffer: Bool
        let promoOffer: PromotionalOffer?
        let priceFormatting: PriceFormatting

        var priceLocale: Locale { self.priceFormatting.locale }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func process(with context: ProcessContext) -> String {
        let package = context.package
        let locale = context.locale
        let priceFormatting = context.priceFormatting
        let priceLocale = priceFormatting.locale
        let localizations = context.localizations
        let discountRelativeToMostExpensivePerMonth = context.discountRelativeToMostExpensivePerMonth
        let isEligibleForIntroOffer = context.isEligibleForIntroOffer
        let date = context.date
        let promoOffer = context.promoOffer
        let countdownTime = context.countdownTime
        let offerContext = OfferContext(
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            promoOffer: promoOffer,
            priceFormatting: priceFormatting
        )
        switch self {
        case .productCurrencyCode:
            if let package {
                return self.productCurrencyCode(package: package)
            }
        case .productCurrencySymbol:
            if let package {
                return self.productCurrencySymbol(package: package)
            }
        case .productPeriodly:
            if let package {
                return self.productPeriodly(package: package, localizations: localizations, priceLocale: priceLocale)
            }
        case .productPrice:
            if let package {
                return self.productPrice(
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerPeriod:
            if let package {
                if context.spoken {
                    return self.productPricePerPeriodSpoken(
                        package: package,
                        localizations: localizations,
                        priceFormatting: priceFormatting
                    )
                }
                return self.productPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerPeriodAbbreviated:
            if let package {
                if context.spoken {
                    return self.productPricePerPeriodSpoken(
                        package: package,
                        localizations: localizations,
                        priceFormatting: priceFormatting
                    )
                }
                return self.productPricePerPeriodAbbreviated(
                    package: package,
                    localizations: localizations,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerDay:
            if let package {
                return self.productPricePerDay(
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerWeek:
            if let package {
                return self.productPricePerWeek(
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerMonth:
            if let package {
                return self.productPricePerMonth(
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productPricePerYear:
            if let package {
                return self.productPricePerYear(
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productPeriod:
            if let package {
                return self.productPeriod(package: package, localizations: localizations, priceLocale: priceLocale)
            }
        case .productPeriodAbbreviated:
            if let package {
                if context.spoken {
                    // The full noun, so a screen reader says "month" and not "mo". Copy that
                    // supplies its own slash then reads as "/month", which
                    // `expandPeriodAbbreviations` leaves alone on purpose.
                    return self.productPeriod(package: package, localizations: localizations, priceLocale: priceLocale)
                }
                return self.productPeriodAbbreviated(
                    package: package,
                    localizations: localizations,
                    priceLocale: priceLocale
                )
            }
        case .productPeriodInDays:
            if let package {
                return self.productPeriodInDays(package: package, priceLocale: priceLocale)
            }
        case .productPeriodInWeeks:
            if let package {
                return self.productPeriodInWeeks(package: package, priceLocale: priceLocale)
            }
        case .productPeriodInMonths:
            if let package {
                return self.productPeriodInMonths(package: package, priceLocale: priceLocale)
            }
        case .productPeriodInYears:
            if let package {
                return self.productPeriodInYears(package: package, priceLocale: priceLocale)
            }
        case .productPeriodWithUnit:
            if let package {
                return self.productPeriodWithUnit(
                    package: package,
                    localizations: localizations,
                    priceLocale: priceLocale
                )
            }
        case .productOfferPrice:
            if let package {
                return self.offerPrice(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    freeTrialRendering: .word
                )
            }
        case .productOfferPricePerDay:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .day,
                    freeTrialRendering: .word
                )
            }
        case .productOfferPricePerWeek:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .week,
                    freeTrialRendering: .word
                )
            }
        case .productOfferPricePerMonth:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .month,
                    freeTrialRendering: .word
                )
            }
        case .productOfferPricePerYear:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .year,
                    freeTrialRendering: .word
                )
            }
        case .productOfferPriceWithZero:
            if let package {
                return self.offerPrice(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    freeTrialRendering: .amount
                )
            }
        case .productOfferPriceWithZeroPerDay:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .day,
                    freeTrialRendering: .amount
                )
            }
        case .productOfferPriceWithZeroPerWeek:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .week,
                    freeTrialRendering: .amount
                )
            }
        case .productOfferPriceWithZeroPerMonth:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .month,
                    freeTrialRendering: .amount
                )
            }
        case .productOfferPriceWithZeroPerYear:
            if let package {
                return self.offerPricePerPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext,
                    unit: .year,
                    freeTrialRendering: .amount
                )
            }
        case .productOfferPeriod:
            if let package {
                return self.productOfferPeriod(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodAbbreviated:
            if let package {
                if context.spoken {
                    return self.productOfferPeriod(
                        package: package,
                        localizations: localizations,
                        offerContext: offerContext
                    )
                }
                return self.productOfferPeriodAbbreviated(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodInDays:
            if let package {
                return self.productOfferPeriodInDays(
                    package: package,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodInWeeks:
            if let package {
                return self.productOfferPeriodInWeeks(
                    package: package,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodInMonths:
            if let package {
                return self.productOfferPeriodInMonths(
                    package: package,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodInYears:
            if let package {
                return self.productOfferPeriodInYears(
                    package: package,
                    offerContext: offerContext
                )
            }
        case .productOfferPeriodWithUnit:
            if let package {
                return self.productOfferPeriodWithUnit(
                    package: package,
                    localizations: localizations,
                    offerContext: offerContext
                )
            }
        case .productOfferEndDate:
            if let package {
                return self.productOfferEndDate(
                    package: package,
                    locale: locale,
                    offerContext: offerContext,
                    date: date
                )
            }
        case .productSecondaryOfferPrice:
            if let package {
                return self.productSecondaryOfferPrice(package: package)
            }
        case .productSecondaryOfferPeriod:
            if let package {
                return self.productSecondaryOfferPeriod(package: package)
            }
        case .productSecondaryOfferPeriodAbbreviated:
            if let package {
                if context.spoken {
                    return self.productSecondaryOfferPeriod(package: package)
                }
                return self.productSecondaryOfferPeriodAbbreviated(package: package)
            }
        case .productRelativeDiscount:
            return self.productRelativeDiscount(
                discountRelativeToMostExpensivePerMonth: discountRelativeToMostExpensivePerMonth,
                priceLocale: priceLocale,
                localizations: localizations
            )
        case .productAbsoluteDiscount:
            if let package {
                return self.absoluteDiscount(
                    self.standardSavings(
                        package: package,
                        mostExpensivePricePerMonth: context.mostExpensivePricePerMonth,
                        priceFormatting: priceFormatting
                    ),
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productOfferRelativeDiscount:
            if let package {
                return self.percent(
                    self.offerSavings(package: package, offerContext: offerContext)?.relative,
                    priceLocale: priceLocale,
                    localizations: localizations
                )
            }
        case .productOfferAbsoluteDiscount:
            if let package {
                return self.absoluteDiscount(
                    self.offerSavings(package: package, offerContext: offerContext),
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productRelativeDiscountWithOffer:
            if let package {
                return self.percent(
                    self.offerTermSavings(
                        package: package,
                        offerContext: offerContext,
                        mostExpensivePricePerMonth: context.mostExpensivePricePerMonth
                    )?.relative,
                    priceLocale: priceLocale,
                    localizations: localizations
                )
            }
        case .productAbsoluteDiscountWithOffer:
            if let package {
                return self.absoluteDiscount(
                    self.offerTermSavings(
                        package: package,
                        offerContext: offerContext,
                        mostExpensivePricePerMonth: context.mostExpensivePricePerMonth
                    ),
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productRelativeDiscountWithOfferFullPeriod:
            if let package {
                return self.percent(
                    self.fullPeriodSavings(
                        package: package,
                        offerContext: offerContext,
                        mostExpensivePricePerMonth: context.mostExpensivePricePerMonth
                    )?.relative,
                    priceLocale: priceLocale,
                    localizations: localizations
                )
            }
        case .productAbsoluteDiscountWithOfferFullPeriod:
            if let package {
                return self.absoluteDiscount(
                    self.fullPeriodSavings(
                        package: package,
                        offerContext: offerContext,
                        mostExpensivePricePerMonth: context.mostExpensivePricePerMonth
                    ),
                    package: package,
                    priceFormatting: priceFormatting
                )
            }
        case .productStoreProductName:
            if let package {
                return self.productStoreProductName(package: package)
            }
        case .countDaysWithZero:
            return self.countdownValue(countdownTime?.days, minimumDigits: 2, locale: priceLocale)
        case .countDaysWithoutZero:
            return self.countdownValue(countdownTime?.days, minimumDigits: 1, locale: priceLocale)
        case .countHoursWithZero:
            return self.countdownValue(countdownTime?.hours, minimumDigits: 2, locale: priceLocale)
        case .countHoursWithoutZero:
            return self.countdownValue(countdownTime?.hours, minimumDigits: 1, locale: priceLocale)
        case .countMinutesWithZero:
            return self.countdownValue(countdownTime?.minutes, minimumDigits: 2, locale: priceLocale)
        case .countMinutesWithoutZero:
            return self.countdownValue(countdownTime?.minutes, minimumDigits: 1, locale: priceLocale)
        case .countSecondsWithZero:
            return self.countdownValue(countdownTime?.seconds, minimumDigits: 2, locale: priceLocale)
        case .countSecondsWithoutZero:
            return self.countdownValue(countdownTime?.seconds, minimumDigits: 1, locale: priceLocale)
        }

        Logger.verbose(Strings.variable_requires_package(variableName: self.rawValue))
        return ""
    }

    func productCurrencyCode(package: Package) -> String {
        return package.storeProduct.currencyCode ?? ""
    }

    func productCurrencySymbol(package: Package) -> String {
        // Derive the currency token from the displayed price string rather than
        // `NumberFormatter.currencySymbol`, because formatter metadata can reflect
        // the formatter locale instead of the product's displayed currency token.
        return package.storeProduct.localizedPriceString.currencySymbolFromPriceString
            ?? package.storeProduct.priceFormatter?.currencySymbol
            ?? ""
    }

    func productPrice(package: Package, priceFormatting: PriceFormatting) -> String {
        return self.formatPrice(
            package.storeProduct.price,
            package: package,
            priceFormatting: priceFormatting
        ) ?? package.localizedPrice(showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices)
    }

    func productPricePerPeriod(
        package: Package,
        localizations: [String: String],
        priceFormatting: PriceFormatting
    ) -> String {
        let price = self.productPrice(
            package: package,
            priceFormatting: priceFormatting
        )

        guard package.storeProduct.subscriptionPeriod != nil else {
            return price
        }

        let period = self.productPeriod(
            package: package,
            localizations: localizations,
            priceLocale: priceFormatting.locale
        )
        return "\(price)/\(period)"
    }

    func productPricePerPeriodAbbreviated(
        package: Package,
        localizations: [String: String],
        priceFormatting: PriceFormatting
    ) -> String {
        let price = self.productPrice(
            package: package,
            priceFormatting: priceFormatting
        )

        guard package.storeProduct.subscriptionPeriod != nil else {
            return price
        }

        let periodAbbreviated = self.productPeriodAbbreviated(
            package: package,
            localizations: localizations,
            priceLocale: priceFormatting.locale
        )
        return "\(price)/\(periodAbbreviated)"
    }

    /// Spoken counterpart of `productPricePerPeriodAbbreviated`: "$1.24 monthly", not "$1.24/mo".
    func productPricePerPeriodSpoken(
        package: Package,
        localizations: [String: String],
        priceFormatting: PriceFormatting
    ) -> String {
        let price = self.productPrice(
            package: package,
            priceFormatting: priceFormatting
        )

        guard package.storeProduct.subscriptionPeriod != nil else {
            return price
        }

        let periodly = self.productPeriodly(
            package: package,
            localizations: localizations,
            priceLocale: priceFormatting.locale
        )
        guard !periodly.isEmpty else {
            return price
        }

        return "\(price) \(periodly)"
    }

    /// Lifetime is a package-level concept, not a product one: the developer declares it by putting the
    /// product in the `$rc_lifetime` package. A non-subscription product in any other package has no
    /// period to describe, so the period variables stay empty for it.
    private func isLifetime(package: Package) -> Bool {
        return package.packageType == .lifetime
    }

    func productPeriodly(package: Package, localizations: [String: String], priceLocale: Locale?) -> String {
        if self.isLifetime(package: package) {
            return localizations[VariableLocalizationKey.lifetime.rawValue] ?? ""
        }

        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        // Ex: "3 months" will return as "3 months"
        if period.value > 1 {
            return self.productPeriodWithUnit(package: package, localizations: localizations, priceLocale: priceLocale)
        }

        let value: String
        switch period.unit {
        case .day:
            value = VariableLocalizationKey.daily.rawValue
        case .week:
            value = VariableLocalizationKey.weekly.rawValue
        case .month:
            value = VariableLocalizationKey.monthly.rawValue
        case .year:
            value = VariableLocalizationKey.yearly.rawValue
        }

        return localizations[value] ?? ""
    }

    func productPricePerDay(package: Package, priceFormatting: PriceFormatting) -> String {
        return self.productPricePerPeriod(
            package: package,
            priceFormatting: priceFormatting,
            calculatedBy: SubscriptionPeriod.pricePerDay,
            fallback: package.localizedPricePerDay(
                showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
            )
        )
    }

    func productPricePerWeek(package: Package, priceFormatting: PriceFormatting) -> String {
        return self.productPricePerPeriod(
            package: package,
            priceFormatting: priceFormatting,
            calculatedBy: SubscriptionPeriod.pricePerWeek,
            fallback: package.localizedPricePerWeek(
                showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
            )
        )
    }

    func productPricePerMonth(package: Package, priceFormatting: PriceFormatting) -> String {
        return self.productPricePerPeriod(
            package: package,
            priceFormatting: priceFormatting,
            calculatedBy: SubscriptionPeriod.pricePerMonth,
            fallback: package.localizedPricePerMonth(
                showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
            )
        )
    }

    func productPricePerYear(package: Package, priceFormatting: PriceFormatting) -> String {
        return self.productPricePerPeriod(
            package: package,
            priceFormatting: priceFormatting,
            calculatedBy: SubscriptionPeriod.pricePerYear,
            fallback: package.localizedPricePerYear(
                showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
            )
        )
    }

    func productPeriod(package: Package, localizations: [String: String], priceLocale: Locale?) -> String {
        if self.isLifetime(package: package) {
            return localizations[VariableLocalizationKey.lifetime.rawValue] ?? ""
        }

        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        if period.value > 1 {
            return self.productPeriodWithUnit(package: package, localizations: localizations, priceLocale: priceLocale)
        } else {
            return localizations[period.periodLocalizationKey] ?? ""
        }
    }

    func productPeriodAbbreviated(package: Package, localizations: [String: String], priceLocale: Locale?) -> String {
        if self.isLifetime(package: package) {
            return localizations[VariableLocalizationKey.lifetime.rawValue] ?? ""
        }

        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        if period.value > 1 {
            let localizedFormatKey: String
            switch period.unit {
            case .day:
                localizedFormatKey = VariableLocalizationKey.numDaysShort.rawValue
            case .week:
                localizedFormatKey = VariableLocalizationKey.numWeeksShort.rawValue
            case .month:
                localizedFormatKey = VariableLocalizationKey.numMonthsShort.rawValue
            case .year:
                localizedFormatKey = VariableLocalizationKey.numYearsShort.rawValue
            }

            guard let localizedFormat = localizations[localizedFormatKey] else {
                return ""
            }
            return String(format: localizedFormat, locale: priceLocale, period.value)

        } else {
            guard let abbreviation = localizations[period.periodAbbreviatedLocalizationKey] else {
                return ""
            }

            return abbreviation
        }
    }

    func productPeriodInDays(package: Package, priceLocale: Locale?) -> String {
        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        return String(format: "%d", locale: priceLocale, period.periodInUnit(unit: .day))
    }

    func productPeriodInWeeks(package: Package, priceLocale: Locale?) -> String {
        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        return String(format: "%d", locale: priceLocale, period.periodInUnit(unit: .week))
    }

    func productPeriodInMonths(package: Package, priceLocale: Locale?) -> String {
        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        return String(format: "%d", locale: priceLocale, period.periodInUnit(unit: .month))
    }

    func productPeriodInYears(package: Package, priceLocale: Locale?) -> String {
        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        return String(format: "%d", locale: priceLocale, period.periodInUnit(unit: .year))
    }

    func productPeriodWithUnit(package: Package, localizations: [String: String], priceLocale: Locale?) -> String {
        if self.isLifetime(package: package) {
            return localizations[VariableLocalizationKey.lifetime.rawValue] ?? ""
        }

        guard let period = package.storeProduct.subscriptionPeriod else {
            return ""
        }

        guard let localizedFormat = localizations[period.unitPeriodLocalizationKey] else {
            return ""
        }

        return String(format: localizedFormat, locale: priceLocale, period.value)
    }

    private func offerPrice(
        package: Package,
        localizations: [String: String],
        offerContext: OfferContext,
        freeTrialRendering: FreeTrialRendering
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPrice(package: package, priceFormatting: offerContext.priceFormatting)
        }

        if freeTrialRendering == .word, isFree(discount) {
            return localizations[VariableLocalizationKey.freePrice.rawValue] ?? ""
        }

        return self.formatPrice(
            discount.price,
            package: package,
            priceFormatting: offerContext.priceFormatting
        ) ?? formatDiscountPrice(
            discount.localizedPriceString,
            package: package,
            showZeroDecimalPlacePrices: offerContext.priceFormatting.showZeroDecimalPlacePrices
        )
    }

    private func offerPricePerPeriod(
        package: Package,
        localizations: [String: String],
        offerContext: OfferContext,
        unit: SubscriptionPeriod.Unit,
        freeTrialRendering: FreeTrialRendering
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPricePerPeriodFallback(package: package, unit: unit, offerContext: offerContext)
        }

        if !canDiscountDisplay(discount, unit: unit) {
            return ""
        }

        if freeTrialRendering == .word, isFree(discount) {
            return localizations[VariableLocalizationKey.freePrice.rawValue] ?? ""
        }

        let formatter = self.paywallPriceFormatter(
            package: package,
            priceFormatting: offerContext.priceFormatting
        )
        let fractionDigits = self.currencyFractionDigits(package: package, paywallFormatter: formatter)

        return formatDiscountPrice(
            self.discountPrice(discount, unit: unit, fractionDigits: fractionDigits),
            package: package,
            priceFormatting: offerContext.priceFormatting,
            paywallFormatter: formatter
        )
    }

    private func productPricePerPeriodFallback(
        package: Package,
        unit: SubscriptionPeriod.Unit,
        offerContext: OfferContext
    ) -> String {
        let priceFormatting = offerContext.priceFormatting
        switch unit {
        case .day:
            return self.productPricePerDay(
                package: package,
                priceFormatting: priceFormatting
            )
        case .week:
            return self.productPricePerWeek(
                package: package,
                priceFormatting: priceFormatting
            )
        case .month:
            return self.productPricePerMonth(
                package: package,
                priceFormatting: priceFormatting
            )
        case .year:
            return self.productPricePerYear(
                package: package,
                priceFormatting: priceFormatting
            )
        }
    }

    private func discountPrice(
        _ discount: StoreProductDiscount,
        unit: SubscriptionPeriod.Unit,
        fractionDigits: Int
    ) -> Decimal {
        switch unit {
        case .day:
            return discount.subscriptionPeriod.pricePerDay(
                withTotalPrice: discount.price,
                fractionDigits: fractionDigits
            )
        case .week:
            return discount.subscriptionPeriod.pricePerWeek(
                withTotalPrice: discount.price,
                fractionDigits: fractionDigits
            )
        case .month:
            return discount.subscriptionPeriod.pricePerMonth(
                withTotalPrice: discount.price,
                fractionDigits: fractionDigits
            )
        case .year:
            return discount.subscriptionPeriod.pricePerYear(
                withTotalPrice: discount.price,
                fractionDigits: fractionDigits
            )
        }
    }

    func productOfferPeriod(
        package: Package,
        localizations: [String: String],
        offerContext: OfferContext
    ) -> String {
        guard let period = resolvedDiscount(
            for: package,
            offerContext: offerContext
        )?.subscriptionPeriod else {
            return self.productPeriod(
                package: package,
                localizations: localizations,
                priceLocale: offerContext.priceLocale
            )
        }

        return localizations[period.periodLocalizationKey] ?? ""
    }

    func productOfferPeriodAbbreviated(
        package: Package,
        localizations: [String: String],
        offerContext: OfferContext
    ) -> String {
        guard let period = resolvedDiscount(
            for: package,
            offerContext: offerContext
        )?.subscriptionPeriod else {
            return self.productPeriodAbbreviated(
                package: package,
                localizations: localizations,
                priceLocale: offerContext.priceLocale
            )
        }

        return localizations[period.periodAbbreviatedLocalizationKey] ?? ""
    }

    func productOfferPeriodInDays(
        package: Package,
        offerContext: OfferContext
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPeriodInDays(package: package, priceLocale: offerContext.priceLocale)
        }

        if !canDiscountDisplay(discount, unit: .day) {
            return ""
        }

        return String(
            format: "%d",
            locale: offerContext.priceLocale,
            discount.subscriptionPeriod.periodInUnit(unit: .day)
        )
    }

    func productOfferPeriodInWeeks(
        package: Package,
        offerContext: OfferContext
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPeriodInWeeks(package: package, priceLocale: offerContext.priceLocale)
        }

        if !canDiscountDisplay(discount, unit: .week) {
            return ""
        }

        return String(
            format: "%d",
            locale: offerContext.priceLocale,
            discount.subscriptionPeriod.periodInUnit(unit: .week)
        )
    }

    func productOfferPeriodInMonths(
        package: Package,
        offerContext: OfferContext
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPeriodInMonths(package: package, priceLocale: offerContext.priceLocale)
        }

        if !canDiscountDisplay(discount, unit: .month) {
            return ""
        }

        return String(
            format: "%d",
            locale: offerContext.priceLocale,
            discount.subscriptionPeriod.periodInUnit(unit: .month)
        )
    }

    func productOfferPeriodInYears(
        package: Package,
        offerContext: OfferContext
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return self.productPeriodInYears(package: package, priceLocale: offerContext.priceLocale)
        }

        if !canDiscountDisplay(discount, unit: .year) {
            return ""
        }

        return String(
            format: "%d",
            locale: offerContext.priceLocale,
            discount.subscriptionPeriod.periodInUnit(unit: .year)
        )
    }

    func productOfferPeriodWithUnit(
        package: Package,
        localizations: [String: String],
        offerContext: OfferContext
    ) -> String {
        guard let period = resolvedDiscount(
            for: package,
            offerContext: offerContext
        )?.subscriptionPeriod else {
            return self.productPeriodWithUnit(
                package: package,
                localizations: localizations,
                priceLocale: offerContext.priceLocale
            )
        }

        guard let localizedFormat = localizations[period.unitPeriodLocalizationKey] else {
            return ""
        }

        return String(format: localizedFormat, locale: offerContext.priceLocale, period.value)
    }

    func productOfferEndDate(
        package: Package,
        locale: Locale,
        offerContext: OfferContext,
        date: Date
    ) -> String {
        guard let discount = resolvedDiscount(for: package, offerContext: offerContext) else {
            return ""
        }

        let daysFromToday = discount.subscriptionPeriod.periodInUnit(unit: .day)

        let calendar = Calendar.current
        // swiftlint:disable:next force_unwrapping
        let futureDate = calendar.date(byAdding: .day, value: daysFromToday, to: date)!

        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.locale = locale

        return formatter.string(from: futureDate)
    }

    func productSecondaryOfferPrice(package: Package) -> String {
        // Not implemented on this platform
        return ""
    }

    func productSecondaryOfferPeriod(package: Package) -> String {
        // Not implemented on this platform
        return ""
    }

    func productSecondaryOfferPeriodAbbreviated(package: Package) -> String {
        // Not implemented on this platform
        return ""
    }

    func productRelativeDiscount(
        discountRelativeToMostExpensivePerMonth: Decimal?,
        priceLocale: Locale?,
        localizations: [String: String]
    ) -> String {
        guard let discountRelativeToMostExpensivePerMonth,
              let localizedFormat = localizations[VariableLocalizationKey.percent.rawValue] else {
            return ""
        }

        let percent = Localization.discountPercentage(discountRelativeToMostExpensivePerMonth)
        return String(format: localizedFormat, locale: priceLocale, percent)
    }

    private func percent(_ fraction: Double?, priceLocale: Locale?, localizations: [String: String]) -> String {
        guard let fraction else {
            return ""
        }

        guard let localizedFormat = localizations[VariableLocalizationKey.percent.rawValue] else {
            return ""
        }

        let percent = Int((fraction * 100).rounded(.toNearestOrAwayFromZero))
        return String(format: localizedFormat, locale: priceLocale, percent)
    }

    private func standardSavings(
        package: Package,
        mostExpensivePricePerMonth: Decimal?,
        priceFormatting: PriceFormatting
    ) -> DiscountSavings? {
        guard !self.isLifetime(package: package) else {
            return nil
        }

        return DiscountSavings(
            firstPeriodOf: package.storeProduct,
            discount: nil,
            baseline: self.mostExpensiveBaseline(
                package: package,
                mostExpensivePricePerMonth: mostExpensivePricePerMonth
            ),
            fractionDigits: self.currencyFractionDigits(package: package, priceFormatting: priceFormatting)
        )
    }

    /// The most expensive per-month price, scaled to the package's period.
    private func mostExpensiveBaseline(package: Package, mostExpensivePricePerMonth: Decimal?) -> Decimal? {
        guard let mostExpensivePricePerMonth, let period = package.storeProduct.subscriptionPeriod else {
            return nil
        }

        return mostExpensivePricePerMonth * period.numberOfUnitsAs(unit: .month)
    }

    /// The offer against the product's own standard price. `nil` without an offer.
    private func offerSavings(package: Package, offerContext: OfferContext) -> DiscountSavings? {
        guard !self.isLifetime(package: package),
              let discount = self.resolvedDiscount(for: package, offerContext: offerContext) else {
            return nil
        }

        return DiscountSavings(
            firstPeriodOf: package.storeProduct,
            discount: discount,
            baseline: package.storeProduct.price,
            fractionDigits: self.currencyFractionDigits(
                package: package,
                priceFormatting: offerContext.priceFormatting
            )
        )
    }

    /// Without an offer, this matches `product.absolute_discount`.
    private func fullPeriodSavings(
        package: Package,
        offerContext: OfferContext,
        mostExpensivePricePerMonth: Decimal?
    ) -> DiscountSavings? {
        guard !self.isLifetime(package: package) else {
            return nil
        }

        return DiscountSavings(
            firstPeriodOf: package.storeProduct,
            discount: self.resolvedDiscount(for: package, offerContext: offerContext),
            baseline: self.mostExpensiveBaseline(
                package: package,
                mostExpensivePricePerMonth: mostExpensivePricePerMonth
            ),
            fractionDigits: self.currencyFractionDigits(
                package: package,
                priceFormatting: offerContext.priceFormatting
            )
        )
    }

    /// Without a paid offer, this matches `product.absolute_discount`.
    private func offerTermSavings(
        package: Package,
        offerContext: OfferContext,
        mostExpensivePricePerMonth: Decimal?
    ) -> DiscountSavings? {
        guard !self.isLifetime(package: package) else {
            return nil
        }

        return DiscountSavings(
            offerTermOf: package.storeProduct,
            discount: self.resolvedDiscount(for: package, offerContext: offerContext),
            mostExpensivePricePerMonth: mostExpensivePricePerMonth,
            fractionDigits: self.currencyFractionDigits(
                package: package,
                priceFormatting: offerContext.priceFormatting
            )
        )
    }

    private func absoluteDiscount(
        _ savings: DiscountSavings?,
        package: Package,
        priceFormatting: PriceFormatting
    ) -> String {
        guard let amount = savings?.amount else {
            return ""
        }

        let formatter = self.paywallPriceFormatter(package: package, priceFormatting: priceFormatting)

        return self.formatDiscountPrice(
            amount,
            package: package,
            priceFormatting: priceFormatting,
            paywallFormatter: formatter
        )
    }

    func productStoreProductName(package: Package) -> String {
        return package.storeProduct.localizedTitle
    }

    private func countdownValue(_ value: Int?, minimumDigits: Int, locale: Locale) -> String {
        guard let value else {
            return ""
        }

        return value.formatted(.number.locale(locale).grouping(.never).precision(.integerLength(minimumDigits...)))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension VariablesV2 {

    private static let fallbackCurrencyFractionDigits = 2

    /// Uses the paywall formatter when available, then StoreKit's formatter, then the historical two-digit default.
    func currencyFractionDigits(package: Package, paywallFormatter: NumberFormatter?) -> Int {
        return paywallFormatter?.maximumFractionDigits
            ?? package.storeProduct.priceFormatter?.maximumFractionDigits
            ?? Self.fallbackCurrencyFractionDigits
    }

    func formatDiscountPrice(
        _ price: Decimal,
        package: Package,
        priceFormatting: PriceFormatting,
        paywallFormatter: NumberFormatter?
    ) -> String {
        guard let formatter = paywallFormatter ?? package.storeProduct.priceFormatter else {
            return ""
        }

        return formatter.formattedPriceStrippingTrailingZerosIfNeeded(
            price,
            showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
        ) ?? ""
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension VariablesV2 {

    func currencyFractionDigits(package: Package, priceFormatting: PriceFormatting) -> Int {
        let formatter = self.paywallPriceFormatter(package: package, priceFormatting: priceFormatting)
        return self.currencyFractionDigits(package: package, paywallFormatter: formatter)
    }

    func canDiscountDisplay(_ discount: StoreProductDiscount, unit: SubscriptionPeriod.Unit) -> Bool {
        return unit.rawValue <= discount.subscriptionPeriod.unit.rawValue
    }

    /// Whether a free trial shows the localized word ("Free") or the formatted amount ("$0.00").
    enum FreeTrialRendering {

        case word
        case amount

    }

    func isFree(_ discount: StoreProductDiscount) -> Bool {
        switch discount.paymentMode {
        case .freeTrial:
            return true
        case .payAsYouGo, .payUpFront:
            return false
        }
    }

    func resolvedDiscount(
        for package: Package,
        offerContext: VariablesV2.OfferContext
    ) -> StoreProductDiscount? {
        let introDiscount = offerContext.isEligibleForIntroOffer
            ? package.storeProduct.introductoryDiscount : nil
        return offerContext.promoOffer?.discount ?? introDiscount
    }

    /// Formats with the paywall's price locale and the product's currency, so every price on the paywall has the
    /// same digits and separators. `nil` without a currency code, so callers keep StoreKit's formatting.
    func formatPrice(
        _ price: Decimal,
        package: Package,
        priceFormatting: PriceFormatting
    ) -> String? {
        guard let formatter = self.paywallPriceFormatter(
            package: package,
            priceFormatting: priceFormatting
        ) else {
            return nil
        }

        return formatter.formattedPriceStrippingTrailingZerosIfNeeded(
            price,
            showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
        )
    }

    private func productPricePerPeriod(
        package: Package,
        priceFormatting: PriceFormatting,
        calculatedBy calculation: (SubscriptionPeriod) -> (Decimal, Int) -> Decimal,
        fallback: @autoclosure () -> String
    ) -> String {
        guard let period = package.storeProduct.subscriptionPeriod,
              let formatter = self.paywallPriceFormatter(package: package, priceFormatting: priceFormatting)
        else {
            return fallback()
        }

        let fractionDigits = self.currencyFractionDigits(package: package, paywallFormatter: formatter)
        let price = calculation(period)(package.storeProduct.price, fractionDigits)

        return formatter.formattedPriceStrippingTrailingZerosIfNeeded(
            price,
            showZeroDecimalPlacePrices: priceFormatting.showZeroDecimalPlacePrices
        ) ?? fallback()
    }

    private func paywallPriceFormatter(
        package: Package,
        priceFormatting: PriceFormatting
    ) -> NumberFormatter? {
        guard let currencyCode = package.storeProduct.currencyCode else {
            return nil
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = priceFormatting.locale
        formatter.currencyCode = currencyCode
        if formatter.currencySymbol == currencyCode,
           let storefrontSymbol = package.storeProduct.localizedPriceString.currencySymbolFromPriceString,
           storefrontSymbol != currencyCode,
           priceFormatting.allowsRightToLeftSymbol || !storefrontSymbol.hasRightToLeftCharacters {
            formatter.currencySymbol = storefrontSymbol
        }

        return formatter
    }

    /// Formats an already-displayed discount price string, mirroring `Package.localizedPrice`.
    func formatDiscountPrice(
        _ priceString: String,
        package: Package,
        showZeroDecimalPlacePrices: Bool
    ) -> String {
        guard let formatter = package.storeProduct.priceFormatter else {
            return priceString
        }
        return formatter.formattedPriceStrippingTrailingZerosIfNeeded(
            from: priceString,
            showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
        )
    }

}

extension Locale {

    /// The numbering system (`nu`) in a preferred locale override, such as `latn` in `ar-SA-u-nu-latn`.
    /// `nil` without one, or when it isn't a numbering system Foundation can format with.
    static func numberingSystemOverride(from preferredLocaleOverride: String?) -> String? {
        guard let preferredLocaleOverride,
              let numberingSystem = NSLocale.components(fromLocaleIdentifier: preferredLocaleOverride)["numbers"] else {
            return nil
        }

        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en@numbers=\(numberingSystem)")
        return formatter.string(from: 0) == nil ? nil : numberingSystem
    }

    func withNumberingSystem(_ numberingSystem: String?) -> Locale {
        guard let numberingSystem else {
            return self
        }

        var components = NSLocale.components(fromLocaleIdentifier: self.identifier)
        components["numbers"] = numberingSystem
        return Locale(identifier: Locale.identifier(fromComponents: components))
    }

}

private extension String {

    var hasRightToLeftCharacters: Bool {
        self.range(of: #"[\p{bc=R}\p{bc=AL}]"#, options: .regularExpression) != nil
    }

    var currencySymbolFromPriceString: String? {
        guard let firstDigit = self.firstIndex(where: \.isNumber),
              let lastDigit = self.lastIndex(where: \.isNumber) else {
            return nil
        }

        let symbol = "\(self[..<firstDigit])\(self[self.index(after: lastDigit)...])"
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return symbol.isEmpty ? nil : symbol
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension SubscriptionPeriod {

    var periodLocalizationKey: String {
        switch self.unit {
        case .day:
            return VariableLocalizationKey.day.rawValue
        case .week:
            return VariableLocalizationKey.week.rawValue
        case .month:
            return VariableLocalizationKey.month.rawValue
        case .year:
            return VariableLocalizationKey.year.rawValue
        }
    }

    var periodAbbreviatedLocalizationKey: String {
        switch self.unit {
        case .day:
            return VariableLocalizationKey.dayShort.rawValue
        case .week:
            return VariableLocalizationKey.weekShort.rawValue
        case .month:
            return VariableLocalizationKey.monthShort.rawValue
        case .year:
            return VariableLocalizationKey.yearShort.rawValue
        }
    }

    var unitPeriodLocalizationKey: String {
        switch (self.value, self.unit) {
        // Zero
        case (0, .day):
            return VariableLocalizationKey.numDayZero.rawValue
        case (0, .week):
            return VariableLocalizationKey.numWeekZero.rawValue
        case (0, .month):
            return VariableLocalizationKey.numMonthZero.rawValue
        case (0, .year):
            return VariableLocalizationKey.numYearZero.rawValue
        // One
        case (1, .day):
            return VariableLocalizationKey.numDayOne.rawValue
        case (1, .week):
            return VariableLocalizationKey.numWeekOne.rawValue
        case (1, .month):
            return VariableLocalizationKey.numMonthOne.rawValue
        case (1, .year):
            return VariableLocalizationKey.numYearOne.rawValue
        // Two
        case (2, .day):
            return VariableLocalizationKey.numDayTwo.rawValue
        case (2, .week):
            return VariableLocalizationKey.numWeekTwo.rawValue
        case (2, .month):
            return VariableLocalizationKey.numMonthTwo.rawValue
        case (2, .year):
            return VariableLocalizationKey.numYearTwo.rawValue
        // Few
        case (3...4, .day):
            return VariableLocalizationKey.numDayFew.rawValue
        case (3...4, .week):
            return VariableLocalizationKey.numWeekFew.rawValue
        case (3...4, .month):
            return VariableLocalizationKey.numMonthFew.rawValue
        case (3...4, .year):
            return VariableLocalizationKey.numYearFew.rawValue
        // Many
        case (5...10, .day):
            return VariableLocalizationKey.numDayMany.rawValue
        case (5...10, .week):
            return VariableLocalizationKey.numWeekMany.rawValue
        case (5...10, .month):
            return VariableLocalizationKey.numMonthMany.rawValue
        case (5...10, .year):
            return VariableLocalizationKey.numYearMany.rawValue
        // Other
        case (_, .day):
            return VariableLocalizationKey.numDayOther.rawValue
        case (_, .week):
            return VariableLocalizationKey.numWeekOther.rawValue
        case (_, .month):
            return VariableLocalizationKey.numMonthOther.rawValue
        case (_, .year):
            return VariableLocalizationKey.numYearOther.rawValue
        }
    }

    func periodInUnit(unit: SubscriptionPeriod.Unit) -> Int {
        return NSDecimalNumber(
            decimal: self.numberOfUnitsAs(unit: unit)
        ).rounding(accordingToBehavior: nil).intValue
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension FunctionsV2 {

    func process(_ text: String) -> String {
        switch self {
        case .lowercase:
            return lowercase(text)
        case .uppercase:
            return uppercase(text)
        case .capitalize:
            return capitalize(text)
        }
    }

    func lowercase(_ text: String) -> String {
        return text.lowercased()
    }

    func uppercase(_ text: String) -> String {
        return text.uppercased()
    }

    func capitalize(_ text: String) -> String {
        return text.capitalized
    }

}

struct Whisker {

    private struct Expression {
        let range: NSRange
        let variable: String
        let function: String?
    }

    // swiftlint:disable:next force_try
    private static let regex = try! NSRegularExpression(pattern: "\\{\\{\\s*(.*?)\\s*\\}\\}")

    let template: String
    let resolve: (String, String?) -> String?

    static func variableNames(in template: String) -> [String] {
        return self.expressions(in: template).map(\.variable)
    }

    func render() -> String {
        var result = template
        for expression in Self.expressions(in: template).reversed() {
            if let resolvedValue = resolve(expression.variable, expression.function) {
                // Replace the full match range in the result
                if let fullRange = Range(expression.range, in: result) {
                    result.replaceSubrange(fullRange, with: "\(resolvedValue)")
                }
            }
        }

        return result
    }

    private static func expressions(in template: String) -> [Expression] {
        return self.regex.matches(
            in: template,
            range: NSRange(template.startIndex..., in: template)
        ).compactMap { match in
            guard let range = Range(match.range(at: 1), in: template) else {
                return nil
            }

            let parts = template[range].split(separator: "|").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let variable = parts.first, !variable.isEmpty else {
                return nil
            }

            return Expression(
                range: match.range,
                variable: variable,
                function: parts.count > 1 ? parts[1] : nil
            )
        }
    }

}
