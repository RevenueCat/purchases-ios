// Copyright RevenueCat Inc. All Rights Reserved.

#if compiler(>=5.9)
#if canImport(Testing)

import Foundation
@_spi(Internal) @testable import RevenueCat
import Testing

// If you rename this struct, update `scripts/sdk_fixture_alerts.mjs` and its tests.
@Suite("Audience compatibility", .serialized)
struct AudienceCompatibilityTests {

    @Test(arguments: try AudienceCompatibilityTests.loadBundle().cases)
    private func khepriConditionMatchesSDKResult(_ testCase: CompatibilityCase) async throws {
        let bundle = try Self.loadBundle()
        let profile = try #require(bundle.profiles[testCase.profile], "Profile for \(testCase.id)")
        let result = try await profile.evaluator().match(
            in: [testCase], customVariables: [:], entryCheckpointIdentifier: profile.entryCheckpointIdentifier
        ) { $0.predicate }
        let expected = testCase.expectedIos ?? testCase.expected
        #expect((result != nil) == expected, "Case \(testCase.id)")
    }

    @Test
    func requiredConditionsHaveExecutableCoverage() throws {
        let bundle = try Self.loadBundle(includeAndroidPlatformCases: true)
        let requiredFields = Set(bundle.requiredFields)
        try #require(!requiredFields.isEmpty)
        let required = bundle.coverage.filter { requiredFields.contains($0.field) }
        #expect(Set(required.map(\.field)) == requiredFields)
        for row in required {
            let condition = "\(row.field)/\(row.operator)"
            let cases = bundle.cases.filter { $0.field == row.field && $0.operator == row.operator }
            let outcomes = Set(cases.map(\.expected))
            if row.field == "customerId", ["isEmpty", "isNotEmpty"].contains(row.operator) {
                #expect(row.status == "unverified", "\(condition)")
                #expect(outcomes == [row.operator == "isNotEmpty"], "\(condition)")
            } else if row.field == "latestProduct", ["is", "isNot", "isAnyOf", "isNotAnyOf"].contains(row.operator) {
                #expect(outcomes.isEmpty, "\(condition)")
                #expect(row.status == "unsupported", "\(condition): \(row.status)")
            } else {
                #expect(outcomes == [true, false], "\(condition)")
                #expect(row.status == "covered", "\(condition): \(row.status)")
            }
        }
    }

    private static func loadBundle(includeAndroidPlatformCases: Bool = false) throws -> CompatibilityBundle {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("AudienceCompatibility")
        let decoder = JSONDecoder.default
        let profiles = try decoder.decode(
            CompatibilityProfiles.self, from: Data(contentsOf: directory.appendingPathComponent("profiles.json"))
        )
        let coverage = try decoder.decode(
            CompatibilityCoverage.self, from: Data(contentsOf: directory.appendingPathComponent("coverage.json"))
        )
        try #require(profiles.schemaVersion == 1)
        try #require(coverage.schemaVersion == 1)
        try #require(!coverage.conditionFiles.isEmpty)
        var cases: [CompatibilityCase] = []
        for name in coverage.conditionFiles {
            let condition = try decoder.decode(
                CompatibilityCondition.self, from: Data(contentsOf: directory.appendingPathComponent(name))
            )
            try #require(condition.schemaVersion == 1, "\(name)")
            try #require(!condition.cases.isEmpty, "\(name)")
            for testCase in condition.cases {
                if !includeAndroidPlatformCases, ["platform", "platformVersion"].contains(testCase.field) {
                    let profile = try #require(profiles.profiles[testCase.profile], "Profile for \(testCase.id)")
                    if profile.device.platform.lowercased() == "android" { continue }
                }
                cases.append(testCase)
            }
        }
        return CompatibilityBundle(
            profiles: profiles.profiles, cases: cases,
            coverage: coverage.coverage, requiredFields: coverage.requiredFields
        )
    }

}

private struct CompatibilityBundle {

    let profiles: [String: CompatibilityProfile]
    let cases: [CompatibilityCase]
    let coverage: [CompatibilityCoverage.Row]
    let requiredFields: [String]

}

private struct CompatibilityProfiles: Decodable {

    let schemaVersion: Int
    let profiles: [String: CompatibilityProfile]

}

private struct CompatibilityCondition: Decodable {

    let schemaVersion: Int
    let cases: [CompatibilityCase]

}

private struct CompatibilityCoverage: Decodable {

    let schemaVersion: Int
    let conditionFiles: [String]
    let requiredFields: [String]
    let coverage: [Row]

    struct Row: Decodable {
        let field: String
        let `operator`: String
        let status: String
    }

}

private struct CompatibilityCase: Decodable, LocalRule {

    let id: String
    let field: String
    let `operator`: String
    let profile: String
    let predicate: String
    let expected: Bool
    let expectedIos: Bool?

}

extension CompatibilityCase: CustomTestStringConvertible {

    var testDescription: String { self.id }

}

private struct CompatibilityProfile: Decodable {

    let appUserId: String
    let entryCheckpointIdentifier: String?
    let evaluatedAt: TimeInterval
    let device: Device
    let storeCountry: String?
    let attributes: [String: Attribute]
    let customerInfo: [String: AnyDecodable]?
    let subscriberDimensions: SubscriberDimensions

    struct Device: Decodable, Sendable {
        let appVersion: String
        let platform: String
        let platformVersion: [Int]
        let sdkVersion: String
        let locale: String?
    }

    struct Attribute: Decodable {
        let value: String
        let updatedAt: TimeInterval
    }

    func evaluator() throws -> LocalRulesEvaluator {
        let user = self.appUserId
        let device = self.device
        let storeCountry = self.storeCountry
        let clock = MockDateProvider(stubbedNow: Date(timeIntervalSince1970: self.evaluatedAt))
        let customerInfo = try self.customerInfo.map { payload in
            try CustomerInfo(data: payload.mapValues(\.asAny), dateProvider: clock)
        }
        let attributes = self.attributes.reduce(into: SubscriberAttribute.Dictionary()) { result, item in
            result[item.key] = SubscriberAttribute(
                withKey: item.key, value: item.value.value, isSynced: true,
                setTime: Date(timeIntervalSince1970: item.value.updatedAt)
            )
        }
        try #require(device.platformVersion.count == 3)
        let version = device.platformVersion
        return LocalRulesEvaluator(
            dimensionProviders: [
                DeviceDimensionProvider(
                    appVersion: device.appVersion, localeProvider: { device.locale }, platform: device.platform,
                    platformVersion: OperatingSystemVersion(
                        majorVersion: version[0], minorVersion: version[1], patchVersion: version[2]
                    ), sdkVersion: device.sdkVersion, sdkFlavorVersion: nil
                ),
                StoreDimensionProvider(storefrontCountryCodeProvider: { storeCountry }),
                CustomerInfoDimensionProvider(
                    currentAppUserIDProvider: { user },
                    customerInfoProvider: { _ in
                        guard let customerInfo else { throw URLError(.notConnectedToInternet) }
                        return customerInfo
                    }
                ),
                SubscriberAttributesDimensionProvider(attributesProvider: { attributes }),
                SubscriberDimensionsProvider(
                    store: SubscriberDimensionsStore(deviceCache: MockDeviceCache()),
                    currentUserProvider: MockCurrentUserProvider(mockAppUserID: user),
                    configProvider: CompatibilityDimensionsConfig(dimensions: self.subscriberDimensions)
                )
            ],
            currentAppUserIDProvider: { user },
            dateProvider: clock
        )
    }

}

private final class CompatibilityDimensionsConfig: SubscriberDimensionsConfigProviderType {

    let value: SubscriberDimensions

    init(dimensions: SubscriberDimensions) {
        self.value = dimensions
    }

    func dimensions() async throws -> SubscriberDimensionsResolution { .resolved(self.value) }
    func cachedDimensions() -> SubscriberDimensionsResolution? { .resolved(self.value) }
    func remoteConfigEventReceived(_ event: RemoteConfigLifecycleEvent) {}

}

#endif
#endif
