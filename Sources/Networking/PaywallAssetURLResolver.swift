//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallAssetURLResolver.swift

import Foundation

/// Maps a URL to the CDN URLs configured for its origin in the `sources` topic, in the order to try them.
/// Each configured CDN has a `url`, `priority` and `weight`, like the API and blob sources: lower priorities come
/// first, and CDNs with the same priority are shuffled by weight. Only the host changes; the path, query and fragment
/// are kept. The canonical host is appended last when the config leaves it out, so it is always tried.
///
/// The weighted shuffle is rolled once per app run, not per asset, so while the config is unchanged every asset from
/// an origin tries the CDNs in the same order and shares a connection.
enum PaywallAssetURLResolver {

    static func resolve(_ url: URL, manager: RemoteConfigManagerType) async -> [URL] {
        guard Self.httpsOrigin(url) != nil else { return [url] }
        return (try? await manager.readConsistent {
            let sources = await manager.topic(.sources, policy: .cachedOnly)
            return Self.resolve(url, sources: sources)
        }) ?? [url]
    }

    static func resolve(
        _ url: URL,
        sources: RemoteConfiguration.ConfigTopic?,
        randomizer: WeightedSourceRandomizer? = nil
    ) -> [URL] {
        guard let origin = Self.httpsOrigin(url),
              let original = URLComponents(url: url, resolvingAgainstBaseURL: false),
              case .object(let sourcesByOrigin)? = sources?["assets"]?.content["base_url_sources"],
              case .array(let destinations)? = sourcesByOrigin[origin] else {
            return [url]
        }

        // A host listed twice keeps its highest priority, and the cap applies after ordering so it can't drop a
        // preferred CDN that's listed late.
        var configured: [AssetSource] = []
        for source in destinations.compactMap(AssetSource.init).sorted(by: { $0.priority < $1.priority })
        where !configured.contains(where: { $0.host == source.host }) {
            configured.append(source)
        }
        let selector = WeightedSourceSelector(
            sources: configured,
            randomizer: randomizer ?? AppRunRandomizer(seed: Self.appRunSeed)
        )
        var hosts: [String] = []
        while let source = selector.current, hosts.count < Self.maxSourcesPerOrigin {
            hosts.append(source.host)
            selector.advance()
        }
        // Keep the canonical host as a last resort so a config that omits it can't strand an asset.
        if let canonicalHost = original.host?.lowercased(), !hosts.contains(canonicalHost) {
            hosts.append(canonicalHost)
        }

        let urls = hosts.compactMap { host -> URL? in
            var components = original
            components.scheme = "https"
            components.host = host
            components.port = nil
            return components.url
        }
        return urls.isEmpty ? [url] : urls
    }

    private static let maxSourcesPerOrigin = 8

    private static let appRunSeed = UInt64.random(in: .min ... .max)

    /// Draws the same sequence on every resolve in this app run, so the same config always gives the same order.
    private final class AppRunRandomizer: WeightedSourceRandomizer {

        private var generator: SplitMix64

        init(seed: UInt64) {
            self.generator = SplitMix64(state: seed)
        }

        func randomInt(below bound: Int) -> Int {
            return Int.random(in: 0..<bound, using: &self.generator)
        }

    }

    /// A small seedable generator, since the system one can't be seeded.
    private struct SplitMix64: RandomNumberGenerator {

        var state: UInt64

        mutating func next() -> UInt64 {
            self.state &+= 0x9E37_79B9_7F4A_7C15
            var value = self.state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }

    }

    private struct AssetSource: WeightedSource {

        let host: String
        let priority: Int
        let weight: Int

        init?(_ value: AnyDecodable) {
            guard case .object(let object) = value,
                  case .string(let url)? = object["url"],
                  let host = PaywallAssetURLResolver.originHost(url),
                  case .int(let priority)? = object["priority"],
                  case .int(let weight)? = object["weight"] else {
                return nil
            }
            self.host = host
            self.priority = priority
            self.weight = weight
        }

    }

    /// Returns the lowercased host of an HTTPS root origin such as `https://assets.example.com`, or `nil`.
    private static func originHost(_ value: String) -> String? {
        guard let destination = URLComponents(string: value),
              destination.scheme?.lowercased() == "https",
              let host = destination.host?.lowercased(), !host.isEmpty,
              destination.user == nil,
              destination.password == nil,
              destination.port == nil || destination.port == 443,
              destination.path.isEmpty || destination.path == "/",
              destination.query == nil,
              destination.fragment == nil else {
            return nil
        }
        return host
    }

    /// The `https://host` origin of `url`, or `nil` when it isn't HTTPS on the default port.
    private static func httpsOrigin(_ url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443 else {
            return nil
        }
        return "https://\(host)"
    }

}
