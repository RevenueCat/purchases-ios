//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  DeviceDimensionProviderTests.swift
//
//  Created by Rick van der Linden on 8/11/26.
//

// Swift Testing is only available with the Xcode 16+ toolchain
#if compiler(>=5.9)
#if canImport(Testing)

import Foundation
import Testing

@testable import RevenueCat

@Suite("Device variable provider")
struct DeviceDimensionProviderTests {

    @Test
    func providesCanonicalDeviceDimensionsAtTheRoot() async throws {
        let provider = DeviceDimensionProvider(
            appVersion: "1.2.3",
            localeProvider: { "NL-nl" },
            platform: "iOS",
            platformVersion: Self.platformVersion,
            sdkVersion: "5.84.0-SNAPSHOT",
            sdkFlavorVersion: "9.1.0-SNAPSHOT"
        )

        #expect(provider.name == "device")
        #expect(try await provider.dimensions(at: Date()) == [
            "app_version": .string("1.2.3"),
            "locale": .string("nl_nl"),
            "platform": .string("ios"),
            "platform_version": .string("26.3.0"),
            "sdk_version": .string("5.84.0"),
            "client_sdk_flavor_version": .string("9.1.0")
        ])
    }

    @Test
    func omitsUnavailableOptionalValues() async throws {
        let provider = DeviceDimensionProvider(
            appVersion: "",
            localeProvider: { nil },
            platform: "",
            platformVersion: Self.platformVersion,
            sdkVersion: "invalid",
            sdkFlavorVersion: nil
        )

        #expect(try await provider.dimensions(at: Date()) == [
            "platform_version": .string("26.3.0")
        ])
    }

    @Test
    func omitsUnparseableSDKFlavorVersion() async throws {
        let provider = DeviceDimensionProvider(
            appVersion: "1.2.3",
            localeProvider: { "en_US" },
            platform: "iOS",
            platformVersion: Self.platformVersion,
            sdkFlavorVersion: "invalid"
        )

        #expect(try await provider.dimensions(at: Date())["client_sdk_flavor_version"] == nil)
    }

    @Test
    func readsSDKFlavorVersionFromSystemInfo() async throws {
        let systemInfo = MockSystemInfo(
            platformInfo: Purchases.PlatformInfo(flavor: "react-native", version: "9.1.0"),
            finishTransactions: true
        )

        let dimensions = try await DeviceDimensionProvider(systemInfo: systemInfo).dimensions(at: Date())

        #expect(dimensions["client_sdk_flavor_version"] == .string("9.1.0"))
    }

    @Test
    func usesNativeSDKVersionForNativeSystemInfo() async throws {
        let systemInfo = MockSystemInfo(finishTransactions: true)

        let dimensions = try await DeviceDimensionProvider(systemInfo: systemInfo).dimensions(at: Date())

        #expect(dimensions["client_sdk_flavor_version"] != nil)
        #expect(dimensions["client_sdk_flavor_version"] == dimensions["sdk_version"])
    }

    @Test(arguments: [nil, ""])
    func usesNativeSDKVersionWithoutSDKFlavorVersion(sdkFlavorVersion: String?) async throws {
        let provider = DeviceDimensionProvider(
            appVersion: "1.2.3",
            localeProvider: { "en_US" },
            platform: "iOS",
            platformVersion: Self.platformVersion,
            sdkVersion: "5.84.0-SNAPSHOT",
            sdkFlavorVersion: sdkFlavorVersion
        )

        #expect(try await provider.dimensions(at: Date())["client_sdk_flavor_version"] == .string("5.84.0"))
    }

    @Test
    func collectsLocaleForEverySnapshot() async throws {
        let locale = Atomic<String?>("en_US")
        let provider = DeviceDimensionProvider(
            appVersion: "1.2.3",
            localeProvider: { locale.value },
            platform: "iOS",
            platformVersion: Self.platformVersion,
            sdkFlavorVersion: nil
        )

        let first = try await provider.dimensions(at: Date())
        locale.value = "nl_NL"
        let second = try await provider.dimensions(at: Date())

        #expect(first["locale"] == .string("en_us"))
        #expect(second["locale"] == .string("nl_nl"))
    }

    @Test
    func usesPreferredLocaleOverrideForEverySnapshot() async throws {
        let preferredLocalesProvider = PreferredLocalesProvider(
            preferredLocaleOverride: nil,
            systemPreferredLocalesGetter: { ["es-ES"] },
            bundlePreferredLocaleGetter: { nil }
        )
        let systemInfo = MockSystemInfo(
            finishTransactions: true,
            preferredLocalesProvider: preferredLocalesProvider
        )
        let provider = DeviceDimensionProvider(systemInfo: systemInfo)

        let beforeOverride = try await provider.dimensions(at: Date())
        systemInfo.overridePreferredLocale("fr-FR")
        let afterOverride = try await provider.dimensions(at: Date())

        #expect(beforeOverride["locale"] == .string("es_es"))
        #expect(afterOverride["locale"] == .string("fr_fr"))
    }

    @Test
    func appVersionCanBeEvaluatedUsingSDKVariablePath() async throws {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: "1.2.3",
                    localeProvider: { "en_US" },
                    platform: "iOS",
                    platformVersion: Self.platformVersion,
                    sdkFlavorVersion: nil
                )
            ],
            currentAppUserIDProvider: { "user" }
        )

        let match = try await evaluator.match(in: [
            TestRule(
                id: "matching-rule",
                predicate: #"{"==":[{"var":"app_version"},"1.2.3"]}"#
            )
        ], customVariables: [:])

        #expect(match?.id == "matching-rule")
    }

    @Test
    func localeCanBeEvaluatedUsingSDKVariablePath() async throws {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: "1.2.3",
                    localeProvider: { "nl-NL" },
                    platform: "iOS",
                    platformVersion: Self.platformVersion,
                    sdkFlavorVersion: nil
                )
            ],
            currentAppUserIDProvider: { "user" }
        )

        let match = try await evaluator.match(in: [
            TestRule(
                id: "matching-rule",
                predicate: #"{"==":[{"var":"locale"},"nl_nl"]}"#
            )
        ], customVariables: [:])

        #expect(match?.id == "matching-rule")
    }

    @Test
    func platformCanBeEvaluatedUsingSDKVariablePath() async throws {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: "1.2.3",
                    localeProvider: { "en-US" },
                    platform: "iOS",
                    platformVersion: Self.platformVersion,
                    sdkFlavorVersion: nil
                )
            ],
            currentAppUserIDProvider: { "user" }
        )

        let match = try await evaluator.match(in: [
            TestRule(
                id: "matching-rule",
                predicate: #"{"==":[{"var":"platform"},"ios"]}"#
            )
        ], customVariables: [:])

        #expect(match?.id == "matching-rule")
    }

    @Test
    func platformUsesCompileTargetWhenUniversalAppStoreIsForced() async throws {
        let previousValue = SystemInfo.forceUniversalAppStore
        defer { SystemInfo.forceUniversalAppStore = previousValue }
        SystemInfo.forceUniversalAppStore = true

        let provider = DeviceDimensionProvider(localeProvider: { nil }, sdkFlavorVersion: nil)
        let dimensions = try await provider.dimensions(at: Date())

        #expect(dimensions["platform"] == .string(SystemInfo.platformHeaderConstant.lowercased()))
    }

    @Test
    func platformVersionCanBeEvaluatedUsingSDKVariablePath() async throws {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: "1.2.3",
                    localeProvider: { "en-US" },
                    platform: "iOS",
                    platformVersion: Self.platformVersion,
                    sdkFlavorVersion: nil
                )
            ],
            currentAppUserIDProvider: { "user" }
        )

        let match = try await evaluator.match(in: [
            TestRule(
                id: "matching-rule",
                predicate: #"{"==":[{"var":"platform_version"},"26.3.0"]}"#
            )
        ], customVariables: [:])

        #expect(match?.id == "matching-rule")
    }

    @Test
    func sdkVersionCanBeEvaluatedUsingSDKVariablePath() async throws {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: "1.2.3",
                    localeProvider: { "en-US" },
                    platform: "iOS",
                    platformVersion: Self.platformVersion,
                    sdkVersion: "5.84.0-SNAPSHOT",
                    sdkFlavorVersion: nil
                )
            ],
            currentAppUserIDProvider: { "user" }
        )

        let match = try await evaluator.match(in: [
            TestRule(
                id: "matching-rule",
                predicate: #"{"==":[{"var":"sdk_version"},"5.84.0"]}"#
            )
        ], customVariables: [:])

        #expect(match?.id == "matching-rule")
    }

    private static let platformVersion = OperatingSystemVersion(
        majorVersion: 26,
        minorVersion: 3,
        patchVersion: 0
    )

}

private struct TestRule: LocalRule {

    let id: String
    let predicate: String

}

#endif
#endif
