//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallPreviewResourcesLoaderTests.swift

import Foundation
import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

#if !os(watchOS) && !os(tvOS)

@available(iOS 15.0, macOS 12.0, *)
final class PaywallPreviewResourcesLoaderTests: TestCase {

    func testLoadsPaywallComponentsIntoOfferings() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PaywallPreviewResourcesLoaderTests-\(UUID().uuidString)")
        let templatesURL = rootURL.appendingPathComponent("templates")
        try FileManager.default.createDirectory(at: templatesURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let packagesJSON = """
        {
          "packages": [
            {
              "identifier": "$rc_monthly",
              "platform_product_identifier": "com.revenuecat.monthly_product"
            },
            {
              "identifier": "$rc_annual",
              "platform_product_identifier": "com.revenuecat.annual_product"
            }
          ]
        }
        """
        try Data(packagesJSON.utf8).write(to: rootURL.appendingPathComponent("packages.json"))

        let offeringsJSON = """
        {
          "current_offering_id": "with_paywall",
          "ui_config": {
            "app": { "colors": {}, "fonts": {} },
            "localizations": {},
            "variable_config": {
              "variable_compatibility_map": {},
              "function_compatibility_map": {}
            }
          },
          "offerings": [
            {
              "identifier": "with_paywall",
              "description": "Offering with V2 paywall",
              "packages": [],
              "paywall_components": {
                "template_name": "components",
                "asset_base_url": "https://assets.pawwalls.com",
                "revision": 1,
                "default_locale": "en_US",
                "components_config": {
                  "base": {
                    "background": {
                      "type": "color",
                      "value": { "light": { "type": "hex", "value": "#ffffffff" } }
                    },
                    "stack": {
                      "type": "stack",
                      "components": [],
                      "size": { "width": { "type": "fill" }, "height": { "type": "fit" } },
                      "dimension": {
                        "type": "vertical",
                        "alignment": "center",
                        "distribution": "center"
                      },
                      "padding": { "leading": 0, "trailing": 0, "top": 0, "bottom": 0 },
                      "margin": { "leading": 0, "trailing": 0, "top": 0, "bottom": 0 }
                    }
                  }
                },
                "components_localizations": {
                  "en_US": {
                    "icon_url": "https://icons.pawwalls.com/icon.png",
                    "video_url": "https://video.pawwalls.com/clip.mp4"
                  }
                }
              }
            },
            {
              "identifier": "without_paywall",
              "description": "Offering without V2 paywall",
              "packages": []
            }
          ]
        }
        """
        try Data(offeringsJSON.utf8).write(to: templatesURL.appendingPathComponent("offerings.json"))

        let loader = try PaywallPreviewResourcesLoader(baseResourcesURL: rootURL)
        let offeringsByID = Dictionary(uniqueKeysWithValues: loader.allOfferings.map { ($0.identifier, $0) })

        expect(loader.expectedPaywallCount) == 1

        let withPaywall = try XCTUnwrap(offeringsByID["with_paywall"])
        let paywallData = try XCTUnwrap(withPaywall.internalPaywallComponents?.data)
        expect(paywallData.errorInfo).to(beNil())
        expect(paywallData.assetBaseURL.absoluteString)
            == templatesURL.appendingPathComponent("pawwalls/assets").absoluteString
        expect(paywallData.componentsLocalizations["en_US"]?["icon_url"])
            == .string(templatesURL.appendingPathComponent("pawwalls/icons/icon.png").absoluteString)
        expect(paywallData.componentsLocalizations["en_US"]?["video_url"])
            == .string(templatesURL.appendingPathComponent("pawwalls/video/clip.mp4").absoluteString)
        expect(withPaywall.availablePackages.map(\.identifier)) == ["$rc_monthly", "$rc_annual"]

        let withoutPaywall = try XCTUnwrap(offeringsByID["without_paywall"])
        expect(withoutPaywall.internalPaywallComponents).to(beNil())
    }

}

#endif
