//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallAssetURLResolverTests.swift

import Foundation
@testable import RevenueCat
import XCTest

final class PaywallAssetURLResolverTests: TestCase {

    func testAssetRoutingReadsCachedConfigWithoutStartingARefresh() async throws {
        let manager = MockRemoteConfigManager()
        manager.stubbedTopics[.sources] = Self.assetOverrides()
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))

        let resolved = await PaywallAssetURLResolver.resolve(url, manager: manager)

        XCTAssertEqual(resolved.first?.host, "assets.8-lives-cat.io")
        XCTAssertEqual(manager.invokedTopicCount, 0)
        XCTAssertEqual(manager.invokedRefreshRemoteConfigCount, 0)
    }

    func testAssetRoutingObservesConfigRollbackOnNextDownload() async throws {
        let manager = MockRemoteConfigManager()
        manager.stubbedTopics[.sources] = Self.assetOverrides()
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let switched = await PaywallAssetURLResolver.resolve(url, manager: manager)
        XCTAssertNotEqual(switched, [url])

        manager.stubbedTopics[.sources] = [
            "assets": .init(content: ["base_url_sources": .object([:])])
        ]
        let rolledBack = await PaywallAssetURLResolver.resolve(url, manager: manager)
        XCTAssertEqual(rolledBack, [url])
    }

    func testAssetRoutingDoesNotUseConfigFromAnInvalidatedGeneration() async throws {
        let manager = MockRemoteConfigManager()
        manager.stubbedTopics[.sources] = Self.assetOverrides()
        var generation = 0
        manager.onConfigGenerationRead = {
            generation += 1
            manager.configGeneration = generation
        }
        defer { manager.onConfigGenerationRead = nil }
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))

        let resolved = await PaywallAssetURLResolver.resolve(url, manager: manager)

        XCTAssertEqual(resolved, [url])
    }

    func testAssetOverridePreservesEncodedPathQueryAndFragment() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/a%2Fb%20c.heic?q=a%2Fb#preview"))
        let resolved = PaywallAssetURLResolver.resolve(url, sources: Self.assetOverrides())
        XCTAssertEqual(
            resolved.first?.absoluteString,
            "https://assets.8-lives-cat.io/a%2Fb%20c.heic?q=a%2Fb#preview"
        )
    }

    func testFontOverrideUsesItsOwnDestination() throws {
        let url = try XCTUnwrap(URL(string: "https://fonts.pawwalls.com/123_font.ttf"))
        XCTAssertEqual(
            PaywallAssetURLResolver.resolve(url, sources: Self.assetOverrides()).first?.absoluteString,
            "https://fonts.8-lives-cat.io/123_font.ttf"
        )
    }

    func testMissingAndRemovedAssetOverridesKeepOriginalURL() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: nil), [url])
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: [:]), [url])
        XCTAssertNotEqual(PaywallAssetURLResolver.resolve(url, sources: Self.assetOverrides()), [url])
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: [
            "assets": .init(content: ["base_url_sources": .object([:])])
        ]), [url])
    }

    func testAssetOverridesLeaveUnmirroredAndExternalOriginsAlone() throws {
        for value in [
            "https://video.pawwalls.com/video.mp4",
            "https://example.com/image.heic",
            "https://assets.pawwalls.com.evil.example/image.heic",
            "https://assets.pawwalls.com:8443/image.heic",
            "https://user:password@assets.pawwalls.com/image.heic",
            "http://assets.pawwalls.com/image.heic",
            "file:///image.heic"
        ] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: Self.assetOverrides()), [url], value)
        }
    }

    func testMalformedAndNonOriginDestinationsKeepOriginalURL() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        for value in [
            "http://cdn.example.com", "file:///tmp", "not-a-url",
            "https://cdn.example.com/prefix", "https://cdn.example.com?query=true",
            "https://cdn.example.com#fragment", "https://user:password@cdn.example.com",
            "https://cdn.example.com:8443"
        ] {
            let sources: RemoteConfiguration.ConfigTopic = [
                "assets": .init(content: ["base_url_sources": .object([
                    "https://assets.pawwalls.com": Self.sourceList([value])
                ])])
            ]
            XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources), [url], value)
        }
    }

    func testConfiguredOrderCanMakeCloudflarePrimaryAndPreservesFallbackPaths() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/a%2Fb.heic?q=a%2Fb#preview"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": Self.sourceList([
                    "https://ASSETS.8-lives-cat.io:443/",
                    "https://assets.8-lives-cat.io",
                    "http://invalid.example",
                    "https://assets.pawwalls.com"
                ])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/a%2Fb.heic?q=a%2Fb#preview",
            url.absoluteString
        ])
    }

    func testCanonicalURLIsTriedLastWhenConfigOmitsIt() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": Self.sourceList([
                    "https://assets.8-lives-cat.io",
                    "https://rc-paywall-assets.global.ssl.fastly.net"
                ])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://rc-paywall-assets.global.ssl.fastly.net/image.heic",
            url.absoluteString
        ])
    }

    func testInvalidAndDuplicateSourcesDoNotCountTowardsTheSourceLimit() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let invalidAndDuplicates = Array(repeating: "http://invalid.example", count: 8)
            + Array(repeating: "https://assets.8-lives-cat.io", count: 8)
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": Self.sourceList(
                    invalidAndDuplicates + ["https://rc-paywall-assets.global.ssl.fastly.net"]
                )
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.host), [
            "assets.8-lives-cat.io",
            "rc-paywall-assets.global.ssl.fastly.net",
            "assets.pawwalls.com"
        ])
    }

    func testIconDownloadsUseTheirOwnOrderedSources() throws {
        let url = try XCTUnwrap(URL(string: "https://icons.pawwalls.com/icons/check.png"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://icons.pawwalls.com": Self.sourceList(["https://icons.8-lives-cat.io"])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).first?.absoluteString,
                       "https://icons.8-lives-cat.io/icons/check.png")
    }

    func testAnyHostInTheConfigUsesItsSources() throws {
        let url = try XCTUnwrap(URL(string: "https://media.example.com/clip.mp4"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://media.example.com": Self.sourceList(["https://media-backup.example.com"])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://media-backup.example.com/clip.mp4",
            "https://media.example.com/clip.mp4"
        ])
    }

    func testLowerPriorityComesFirstWhateverTheListOrder() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array([
                    Self.source("https://rc-paywall-assets.global.ssl.fastly.net", priority: 2),
                    Self.source("https://assets.pawwalls.com", priority: 1),
                    Self.source("https://assets.8-lives-cat.io", priority: 0)
                ])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://assets.pawwalls.com/image.heic",
            "https://rc-paywall-assets.global.ssl.fastly.net/image.heic"
        ])
    }

    func testSourcesWithTheSamePriorityAreSplitByWeight() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array([
                    Self.source("https://assets.pawwalls.com", priority: 0, weight: 70),
                    Self.source("https://assets.8-lives-cat.io", priority: 0, weight: 30)
                ])
            ])])
        ]
        // The selector draws below the total weight of 100: draws under 70 pick CloudFront, the rest Cloudflare.
        let cloudFrontFirst = PaywallAssetURLResolver.resolve(url, sources: sources, randomizer: FixedRandomizer(69))
        let cloudflareFirst = PaywallAssetURLResolver.resolve(url, sources: sources, randomizer: FixedRandomizer(70))

        XCTAssertEqual(cloudFrontFirst.map(\.absoluteString), [
            "https://assets.pawwalls.com/image.heic",
            "https://assets.8-lives-cat.io/image.heic"
        ])
        XCTAssertEqual(cloudflareFirst.map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://assets.pawwalls.com/image.heic"
        ])
    }

    func testEveryAssetInAnAppRunGetsTheSameCDNOrder() throws {
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array([
                    Self.source("https://assets.pawwalls.com", priority: 0, weight: 50),
                    Self.source("https://assets.8-lives-cat.io", priority: 0, weight: 50)
                ])
            ])])
        ]

        // If the shuffle were rolled per asset, this would pass by chance about once in 500,000 runs.
        let hostOrders = try (1...20).map { index in
            let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image\(index).heic"))
            return PaywallAssetURLResolver.resolve(url, sources: sources).compactMap(\.host)
        }

        XCTAssertEqual(Set(hostOrders).count, 1)
    }

    func testSourceCapKeepsTheHighestPrioritySourcesWhateverTheListOrder() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array((1...10).map {
                    Self.source("https://cdn\($0).example.com", priority: 10 - $0)
                })
            ])])
        ]
        let resolved = PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString)

        XCTAssertEqual(resolved.first, "https://cdn10.example.com/image.heic")
        XCTAssertEqual(resolved.count, 9)
        XCTAssertFalse(resolved.contains("https://cdn1.example.com/image.heic"))
    }

    func testHostListedTwiceKeepsItsHighestPriority() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array([
                    Self.source("https://assets.8-lives-cat.io", priority: 5),
                    Self.source("https://assets.pawwalls.com", priority: 1),
                    Self.source("https://assets.8-lives-cat.io", priority: 0)
                ])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://assets.pawwalls.com/image.heic"
        ])
    }

    func testSourcesWithoutAPriorityOrWeightAreSkipped() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://assets.pawwalls.com": .array([
                    .object(["url": .string("https://cdn1.example.com"), "weight": .int(100)]),
                    .object(["url": .string("https://cdn2.example.com"), "priority": .int(0)]),
                    .string("https://cdn3.example.com"),
                    Self.source("https://assets.8-lives-cat.io", priority: 1)
                ])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://assets.pawwalls.com/image.heic"
        ])
    }

    func testDecodesTheSourcesItemKhepriSends() throws {
        // The `assets` item exactly as khepri's sources topic serializes it, with Cloudflare made primary.
        let json = """
        {"base_url_sources": {"https://assets.pawwalls.com": [
          {"id": "primary", "url": "https://assets.8-lives-cat.io", "priority": 0, "weight": 100},
          {"id": "source_1", "url": "https://assets.pawwalls.com", "priority": 1, "weight": 100},
          {"id": "source_2", "url": "https://rc-paywall-assets.global.ssl.fastly.net", "priority": 2, "weight": 100}
        ]}}
        """
        let item = try JSONDecoder.default.decode(RemoteConfiguration.ConfigItem.self, from: Data(json.utf8))
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))

        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: ["assets": item]).map(\.absoluteString), [
            "https://assets.8-lives-cat.io/image.heic",
            "https://assets.pawwalls.com/image.heic",
            "https://rc-paywall-assets.global.ssl.fastly.net/image.heic"
        ])
    }

    func testVideoDownloadsUseTheirOwnOrderedSources() throws {
        let url = try XCTUnwrap(URL(string: "https://video.pawwalls.com/abc_processed_highres.mp4"))
        let sources: RemoteConfiguration.ConfigTopic = [
            "assets": .init(content: ["base_url_sources": .object([
                "https://video.pawwalls.com": Self.sourceList(["https://video.8-lives-cat.io"])
            ])])
        ]
        XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources).map(\.absoluteString), [
            "https://video.8-lives-cat.io/abc_processed_highres.mp4",
            "https://video.pawwalls.com/abc_processed_highres.mp4"
        ])
    }

    func testEmptyOrWronglyTypedSourceListsKeepOriginalURL() throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let values: [AnyDecodable] = [.array([]), .array([.bool(true)]), .string("https://assets.8-lives-cat.io")]
        for value in values {
            let sources: RemoteConfiguration.ConfigTopic = [
                "assets": .init(content: ["base_url_sources": .object(["https://assets.pawwalls.com": value])])
            ]
            XCTAssertEqual(PaywallAssetURLResolver.resolve(url, sources: sources), [url])
        }
    }

}

private extension PaywallAssetURLResolverTests {

    /// A source with a `url`, `priority` and `weight`, the shape khepri sends.
    static func source(_ url: String, priority: Int, weight: Int = 100) -> AnyDecodable {
        return .object(["url": .string(url), "priority": .int(priority), "weight": .int(weight)])
    }

    /// Sources with their list position as their priority, like khepri sends today.
    static func sourceList(_ urls: [String]) -> AnyDecodable {
        return .array(urls.enumerated().map { Self.source($1, priority: $0) })
    }

    static func assetOverrides() -> RemoteConfiguration.ConfigTopic {
        return ["assets": .init(content: ["base_url_sources": .object([
            "https://assets.pawwalls.com": Self.sourceList(["https://assets.8-lives-cat.io"]),
            "https://fonts.pawwalls.com": Self.sourceList(["https://fonts.8-lives-cat.io"])
        ])])]
    }

}

private struct FixedRandomizer: WeightedSourceRandomizer {

    let value: Int

    init(_ value: Int) {
        self.value = value
    }

    func randomInt(below bound: Int) -> Int {
        return min(self.value, bound - 1)
    }

}
