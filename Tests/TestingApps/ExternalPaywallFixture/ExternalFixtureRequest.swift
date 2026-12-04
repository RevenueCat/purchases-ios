//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ExternalFixtureRequest.swift

import Foundation
@_spi(Internal) import RevenueCat
@_spi(Internal) import RevenueCatUI
import UIKit

/// One paywall to render, handed to the app from outside: the published workflow and `ui_config`
/// exactly as the backend serves them to the SDK, made-up products for the offerings the workflow
/// references, and the device options. Android's PaywallFixtures reads the same file.
struct ExternalFixtureRequest {

    static let supportedVersion = 1
    static let maximumSize = 5 * 1024 * 1024
    static let fontInstallTimeout: TimeInterval = 10

    let workflow: PublishedWorkflow
    let uiConfig: UIConfig
    let offerings: [OfferingSpec]
    let options: Options
    /// The `ui_config` font keys the workflow's components name and the SDK can download.
    let downloadableFontKeys: Set<String>

    struct Options: Decodable {
        let locale: String
        let darkMode: Bool
        let introEligible: Bool
        let customVariables: [String: CustomVariable]

        private enum CodingKeys: String, CodingKey {
            case locale
            case darkMode = "dark_mode"
            case introEligible = "intro_eligible"
            case customVariables = "custom_variables"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.locale = try container.decodeIfPresent(String.self, forKey: .locale) ?? "en_US"
            self.darkMode = try container.decodeIfPresent(Bool.self, forKey: .darkMode) ?? false
            self.introEligible = try container.decodeIfPresent(Bool.self, forKey: .introEligible) ?? true
            self.customVariables = try container.decodeIfPresent(
                [String: CustomVariable].self, forKey: .customVariables
            ) ?? [:]
        }
    }

    /// A custom variable keeps its JSON type, so `{{ custom.count }}` formats a number as one.
    struct CustomVariable: Decodable {
        let value: CustomVariableValue

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let bool = try? container.decode(Bool.self) {
                self.value = .bool(bool)
            } else if let number = try? container.decode(Double.self) {
                self.value = .number(number)
            } else {
                self.value = .string(try container.decode(String.self))
            }
        }
    }

    struct OfferingSpec: Decodable {
        let identifier: String
        let packages: [PackageSpec]
    }

    struct PackageSpec: Decodable {
        let identifier: String
        let packageType: String
        let product: ProductSpec

        private enum CodingKeys: String, CodingKey {
            case identifier
            case packageType = "package_type"
            case product
        }
    }

    struct ProductSpec: Decodable {
        let id: String
        let title: String
        let price: Price
        let currency: String
        /// ISO 8601 duration such as `P1M`. Missing for a one-time purchase.
        let period: String?
        let intro: IntroSpec?
    }

    struct IntroSpec: Decodable {
        let type: String
        let period: String
        let price: Price
        let cycles: Int
    }

    /// Read through `Double` and its shortest description: decoding `Decimal` straight from JSON can
    /// turn 69.99 into 69.98999…, which the SDK's per-period prices then round down to 69.98.
    struct Price: Decodable {
        let value: Decimal

        init(from decoder: Decoder) throws {
            let number = try decoder.singleValueContainer().decode(Double.self)
            guard let value = Decimal(string: String(number), locale: Locale(identifier: "en_US_POSIX")) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                        debugDescription: "Invalid price \(number)"))
            }
            self.value = value
        }
    }

}

extension ExternalFixtureRequest {

    /// Reads the request named by `PAYWALL_REQUEST`: an `https` URL, a `file` URL, an absolute
    /// path, or the name of a JSON file bundled with this app (what the UI tests use).
    static func load(from location: String) async throws -> Self {
        let data: Data
        if let url = URL(string: location), url.scheme == "https" {
            let (downloaded, response) = try await URLSession.shared.data(from: url)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw Failure("Downloading the request failed with HTTP \(status)")
            }
            data = downloaded
        } else {
            data = try Data(contentsOf: Self.localURL(for: location))
        }
        guard data.count <= Self.maximumSize else {
            throw Failure("The request is \(data.count) bytes, over the \(Self.maximumSize) byte limit")
        }
        return try Self(data: data)
    }

    init(data: Data) throws {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure("The request is not a JSON object")
        }
        let version = object["version"] as? Int
        guard version == Self.supportedVersion else {
            throw Failure("Unsupported request version \(version.map(String.init) ?? "none")")
        }
        // The SDK decodes these two with snake case conversion, so they go through the same decoder.
        self.workflow = try Self.decode("workflow", from: object, convertingFromSnakeCase: true)
        self.uiConfig = try Self.decode("ui_config", from: object, convertingFromSnakeCase: true)
        // Ours keep literal keys: custom variable names must not be camel-cased.
        self.offerings = try Self.decode("offerings", from: object, convertingFromSnakeCase: false)
        self.options = try Self.decode("options", from: object, convertingFromSnakeCase: false)
        self.downloadableFontKeys = Self.strings(forKey: "font_name", in: object["workflow"])
            .filter { Self.hasDownloadURL(fontKey: $0, in: object["ui_config"]) }
    }

    /// The context `PaywallView(workflowContext:)` renders, with no offerings or workflow fetch.
    func makeContext() throws -> WorkflowContext {
        return try WorkflowPreview.makeContext(
            workflow: self.workflow,
            offerings: self.offerings.map { self.offering(from: $0) },
            uiConfig: self.uiConfig
        )
    }

    var introEligibility: TrialOrIntroEligibilityChecker {
        let status: IntroEligibilityStatus = self.options.introEligible ? .eligible : .ineligible
        return TrialOrIntroEligibilityChecker { packages in
            Dictionary(uniqueKeysWithValues: packages.map { ($0, status) })
        }
    }

    var customVariables: [String: CustomVariableValue] {
        return self.options.customVariables.mapValues(\.value)
    }

    /// The SDK installs a paywall's fonts while it prefetches the workflow, before showing it. Nothing
    /// is prefetched here, so this asks the SDK to install the fonts the workflow uses and waits until
    /// they resolve: otherwise the first launch renders the system font in their place.
    func installFonts() async {
        let pending = self.uiConfig.app.fonts
            .filter { self.downloadableFontKeys.contains($0.key) && $0.value.ios.type == .name }
            .map(\.value)
            .filter { !Self.isInstalled($0) }
        pending.forEach(Purchases.shared.failedToLoadFontWithConfig)

        let deadline = Date().addingTimeInterval(Self.fontInstallTimeout)
        while Date() < deadline, !pending.allSatisfy(Self.isInstalled) {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

}

private extension ExternalFixtureRequest {

    struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ description: String) {
            self.errorDescription = description
        }
    }

    static func localURL(for location: String) throws -> URL {
        if let url = URL(string: location), url.isFileURL {
            return url
        }
        if location.hasPrefix("/") {
            return URL(fileURLWithPath: location)
        }
        let name = (location as NSString).deletingPathExtension
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw Failure("No request at \(location)")
        }
        return url
    }

    static func decode<T: Decodable>(
        _ key: String,
        from object: [String: Any],
        convertingFromSnakeCase: Bool
    ) throws -> T {
        guard let value = object[key] else {
            throw Failure("The request has no \(key)")
        }
        let decoder = JSONDecoder()
        if convertingFromSnakeCase {
            decoder.keyDecodingStrategy = .convertFromSnakeCase
        }
        do {
            // A `null` or other non-object value raises an Objective-C exception without `.fragmentsAllowed`,
            // which crashes the app before the decoder can report the type mismatch.
            let data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
            return try decoder.decode(T.self, from: data)
        } catch {
            throw Failure("Could not decode \(key): \(error)")
        }
    }

    /// The SDK downloads a font only when its iOS entry has a file URL. A generic face such as
    /// `sans-serif` has none, so a wait for it only runs out the timeout.
    static func hasDownloadURL(fontKey: String, in uiConfig: Any?) -> Bool {
        let fonts = ((uiConfig as? [String: Any])?["app"] as? [String: Any])?["fonts"] as? [String: Any]
        let iosFont = (fonts?[fontKey] as? [String: Any])?["ios"] as? [String: Any]
        return (iosFont?["url"] as? String).flatMap(URL.init(string:)) != nil
    }

    static func isInstalled(_ font: UIConfig.FontsConfig) -> Bool {
        return UIFont(name: font.ios.value, size: UIFont.systemFontSize) != nil
    }

    static func strings(forKey key: String, in value: Any?) -> Set<String> {
        if let object = value as? [String: Any] {
            return object.reduce(into: Set<String>()) { result, entry in
                if entry.key == key, let string = entry.value as? String {
                    result.insert(string)
                }
                result.formUnion(Self.strings(forKey: key, in: entry.value))
            }
        }
        if let array = value as? [Any] {
            return array.reduce(into: Set<String>()) { $0.formUnion(Self.strings(forKey: key, in: $1)) }
        }
        return []
    }

    func offering(from spec: OfferingSpec) -> Offering {
        return Offering(
            identifier: spec.identifier,
            serverDescription: spec.identifier,
            availablePackages: spec.packages.map { package in
                Package(
                    identifier: package.identifier,
                    packageType: Self.packageTypes[package.packageType] ?? .custom,
                    storeProduct: self.product(from: package.product).toStoreProduct(),
                    offeringIdentifier: spec.identifier,
                    webCheckoutUrl: nil
                )
            },
            webCheckoutUrl: nil
        )
    }

    func product(from spec: ProductSpec) -> TestStoreProduct {
        let locale = Locale(identifier: self.options.locale)
        let period = spec.period.flatMap(Self.subscriptionPeriod(from:))
        let intro = spec.intro.flatMap { intro in
            Self.subscriptionPeriod(from: intro.period).map { introPeriod in
                TestStoreProductDiscount(
                    identifier: "intro",
                    price: intro.price.value,
                    localizedPriceString: Self.format(intro.price.value, currency: spec.currency, locale: locale),
                    paymentMode: Self.paymentModes[intro.type] ?? .freeTrial,
                    subscriptionPeriod: introPeriod,
                    numberOfPeriods: intro.cycles,
                    type: .introductory
                )
            }
        }
        return TestStoreProduct(
            localizedTitle: spec.title,
            price: spec.price.value,
            currencyCode: spec.currency,
            localizedPriceString: Self.format(spec.price.value, currency: spec.currency, locale: locale),
            productIdentifier: spec.id,
            productType: period == nil ? .nonConsumable : .autoRenewableSubscription,
            localizedDescription: spec.title,
            subscriptionGroupIdentifier: period == nil ? nil : "external",
            subscriptionPeriod: period,
            introductoryDiscount: intro,
            locale: locale
        )
    }

    static func format(_ price: Decimal, currency: String, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = currency
        return formatter.string(from: price as NSDecimalNumber) ?? "\(price) \(currency)"
    }

    /// `P1W`, `P3M`, `P1Y`: the only shapes store products have.
    static func subscriptionPeriod(from iso8601: String) -> SubscriptionPeriod? {
        let units: [Character: SubscriptionPeriod.Unit] = ["D": .day, "W": .week, "M": .month, "Y": .year]
        guard iso8601.first == "P", let unitSymbol = iso8601.last, let unit = units[unitSymbol],
              let value = Int(iso8601.dropFirst().dropLast()) else {
            return nil
        }
        return SubscriptionPeriod(value: value, unit: unit)
    }

    static let packageTypes: [String: PackageType] = [
        "weekly": .weekly,
        "monthly": .monthly,
        "two_month": .twoMonth,
        "three_month": .threeMonth,
        "six_month": .sixMonth,
        "annual": .annual,
        "lifetime": .lifetime,
        "custom": .custom
    ]

    static let paymentModes: [String: StoreProductDiscount.PaymentMode] = [
        "free_trial": .freeTrial,
        "pay_as_you_go": .payAsYouGo,
        "pay_up_front": .payUpFront
    ]

}
