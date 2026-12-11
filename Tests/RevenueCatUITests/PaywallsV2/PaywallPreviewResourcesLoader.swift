//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallPreviewResourcesLoader.swift
//
//  Created by Chris Vasselli on 2025/07/09.

import Foundation
@_spi(Internal) @testable import RevenueCat
@testable import RevenueCatUI

enum PaywallPreviewResourcesError: Error {

    case noValidResourceDirectories
    case couldNotReadOfferingsFile
    case failedToConvertJSONToData
    case failedToDecodeOfferings
    case couldNotParsePackagesData
    case failedToDecodePackages

}

class PaywallPreviewResourcesLoader {

    struct PackageData: Decodable {

        let packages: [PreviewPackage]

    }

    struct PreviewPackage: Decodable {

        let identifier: String
        let platformProductIdentifier: String
        let webCheckoutUrl: URL?

    }

    private var baseResourcesURL: URL
    private var offerings: [String: Offering] = [:]
    private(set) var expectedPaywallCount: Int = 0

    init(baseResourcesURL: URL) throws {
        self.baseResourcesURL = baseResourcesURL

        let (offerings, expectedPaywallCount) = try self.loadOfferings()
        self.offerings = offerings
        self.expectedPaywallCount = expectedPaywallCount
    }

    var allOfferings: [Offering] {
        return Array(self.offerings.values)
    }

    private func loadOfferings() throws -> (offerings: [String: Offering], expectedPaywallCount: Int) {
        var result: [String: Offering] = [:]
        var expectedPaywallCount = 0
        let resourceDirectories = (try? FileManager.default.contentsOfDirectory(
            at: self.baseResourcesURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: .skipsHiddenFiles
        ))?.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        } ?? []

        if resourceDirectories.isEmpty {
            throw PaywallPreviewResourcesError.noValidResourceDirectories
        }

        let packagesPath = self.baseResourcesURL.appendingPathComponent("packages.json")
        guard let packagesData = try? Data(contentsOf: packagesPath) else {
            throw PaywallPreviewResourcesError.couldNotParsePackagesData
        }
        guard let packages = try? JSONDecoder.default.decode(PackageData.self, from: packagesData) else {
            throw PaywallPreviewResourcesError.failedToDecodePackages
        }

        let productsByID = Self.previewProductsByID()

        for resourceURL in resourceDirectories {
            let (offeringsResponse, rawPaywallCount) = try self.decodeOfferingsResponse(
                for: resourceURL.lastPathComponent
            )
            expectedPaywallCount += rawPaywallCount
            for offering in offeringsResponse.offerings {
                if let builtOffering = Self.makeOffering(
                    from: offering,
                    uiConfig: offeringsResponse.uiConfig,
                    packages: packages.packages,
                    productsByID: productsByID
                ) {
                    result[builtOffering.identifier] = builtOffering
                }
            }
        }

        return (result, expectedPaywallCount)
    }

}

private extension PaywallPreviewResourcesLoader {

    struct PreviewOfferingsResponse: Decodable {

        let offerings: [PreviewOffering]
        let uiConfig: UIConfig?

    }

    struct PreviewOffering: Decodable {

        let identifier: String
        let description: String
        let paywallComponents: PaywallComponentsData?
        let webCheckoutUrl: URL?

    }

    func decodeOfferingsResponse(
        for resource: String
    ) throws -> (response: PreviewOfferingsResponse, rawPaywallCount: Int) {
        let resourceURL = self.baseResourcesURL.appendingPathComponent(resource)
        let offeringsPath = resourceURL.appendingPathComponent("offerings.json")
        let pawwallsURL = resourceURL.appendingPathComponent("pawwalls")

        guard let offeringsRawString = try? String(contentsOf: offeringsPath) else {
            throw PaywallPreviewResourcesError.couldNotReadOfferingsFile
        }

        let modifiedJSON = offeringsRawString
            .replacingOccurrences(
                of: "https://assets.pawwalls.com",
                with: pawwallsURL.appendingPathComponent("assets").absoluteString
            )
            .replacingOccurrences(
                of: "https://icons.pawwalls.com",
                with: pawwallsURL.appendingPathComponent("icons").absoluteString
            )
            .replacingOccurrences(
                of: "https://video.pawwalls.com",
                with: pawwallsURL.appendingPathComponent("video").absoluteString
            )

        guard let modifiedData = modifiedJSON.data(using: .utf8) else {
            throw PaywallPreviewResourcesError.failedToConvertJSONToData
        }
        let rawPaywallCount = try Self.countRawPaywallComponents(in: modifiedData)
        guard let offeringsResponse = try? JSONDecoder.default.decode(
            PreviewOfferingsResponse.self, from: modifiedData
        ) else {
            throw PaywallPreviewResourcesError.failedToDecodeOfferings
        }

        return (offeringsResponse, rawPaywallCount)
    }

    static func countRawPaywallComponents(in data: Data) throws -> Int {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let offerings = root["offerings"] as? [[String: Any]] else {
            throw PaywallPreviewResourcesError.failedToDecodeOfferings
        }

        return offerings.filter { offering in
            guard let paywallComponents = offering["paywall_components"] else { return false }
            return !(paywallComponents is NSNull)
        }.count
    }

    static func makeOffering(
        from offering: PreviewOffering,
        uiConfig: UIConfig?,
        packages: [PreviewPackage],
        productsByID: [String: StoreProduct]
    ) -> Offering? {
        let availablePackages: [Package] = packages.compactMap { package in
            guard let storeProduct = productsByID[package.platformProductIdentifier] else {
                return nil
            }
            return Package(
                identifier: package.identifier,
                packageType: Package.packageType(from: package.identifier),
                storeProduct: storeProduct,
                offeringIdentifier: offering.identifier,
                webCheckoutUrl: package.webCheckoutUrl
            )
        }
        guard !availablePackages.isEmpty else {
            return nil
        }

        let paywallComponents: Offering.PaywallComponents? = {
            guard let uiConfig,
                  let data = offering.paywallComponents else {
                return nil
            }
            return Offering.PaywallComponents(uiConfig: uiConfig, data: data)
        }()

        return Offering(
            identifier: offering.identifier,
            serverDescription: offering.description,
            paywallComponents: paywallComponents,
            availablePackages: availablePackages,
            webCheckoutUrl: offering.webCheckoutUrl
        )
    }

    static func previewProductsByID() -> [String: StoreProduct] {
        return [
            "com.revenuecat.lifetime_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .week,
                localizedTitle: "Lifeime"
            )),
            "com.revenuecat.annual_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .year,
                localizedTitle: "Annual"
            )),
            "com.revenuecat.semester_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .month,
                localizedTitle: "6 Month"
            )),
            "com.revenuecat.quarterly_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .week,
                localizedTitle: "3 Month"
            )),
            "com.revenuecat.bimonthly_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .week,
                localizedTitle: "2 Month"
            )),
            "com.revenuecat.monthly_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .month,
                localizedTitle: "Monthly"
            )),
            "com.revenuecat.weekly_product": .init(sk1Product: PreviewMock.Product(
                price: 1.99,
                unit: .week,
                localizedTitle: "Weekly"
            ))
        ]
    }

}
