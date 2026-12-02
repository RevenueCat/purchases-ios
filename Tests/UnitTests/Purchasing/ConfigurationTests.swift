//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ConfigurationTests.swift
//
//  Created by Nacho Soto on 5/16/22.

import Foundation
import Nimble
import XCTest

@testable @_spi(Experimental) @_spi(Internal) import RevenueCat

class ConfigurationTests: TestCase {

    func testValidateAPIKeyWithApplPlatformSpecificKey() {
        expect(Configuration.validateAndLog(apiKey: "appl_1a2b3c4d5e6f7h")) == .validApplePlatform
    }

    func testValidateAPIKeyWithMacPlatformSpecificKey() {
        expect(Configuration.validateAndLog(apiKey: "mac_1a2b3c4d5e6f7h")) == .validApplePlatform
    }

    func testValidateAPIKeyWithInvalidPlatformKey() {
        expect(Configuration.validateAndLog(apiKey: "goog_1a2b3c4d5e6f7h")) == .otherPlatforms
    }

    func testValidateAPIKeyWithLegacyKey() {
        expect(Configuration.validateAndLog(apiKey: "swRTCezdEzjnJSxdexDNJfcfiFrMXwqZ")) == .legacy
    }

    func testValidateAPIKeyWithTestStoreKey() {
        expect(Configuration.validateAndLog(apiKey: "test_eg2t9g3098bgqqn")) == .simulatedStore
    }

    func testTestStoreKeyIsBlockedInReleaseByDefault() {
        expect(Configuration.APIKeyValidationResult.simulatedStore
            .shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: DangerousSettings())) == true
    }

    func testTestStoreKeyIsNotBlockedInReleaseWhenForceAllowTestStoreInReleaseBuilds() {
        let settings = DangerousSettings(autoSyncPurchases: true, forceAllowTestStoreInReleaseBuilds: true)

        expect(Configuration.APIKeyValidationResult.simulatedStore
            .shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: settings)) == false
    }

    func testTestStoreKeyIsNotBlockedInReleaseWhenUIPreviewMode() {
        let settings = DangerousSettings(uiPreviewMode: true)

        expect(Configuration.APIKeyValidationResult.simulatedStore
            .shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: settings)) == false
    }

    func testNonTestStoreKeysAreNotBlockedInRelease() {
        let results: [Configuration.APIKeyValidationResult] = [.validApplePlatform, .otherPlatforms, .legacy]

        for result in results {
            expect(result.shouldBlockSimulatedStoreAPIKeyInRelease(dangerousSettings: DangerousSettings())) == false
        }
    }

    func testNoObserverModeWithStoreKit1() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(storeKitVersion: .storeKit1)
            .build()

        expect(configuration.observerMode) == false
        expect(configuration.storeKitVersion) == .storeKit1
    }

    func testNoObserverModeWithStoreKit2() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(storeKitVersion: .storeKit2)
            .build()

        expect(configuration.observerMode) == false
        expect(configuration.storeKitVersion) == .storeKit2
    }

    func testPurchasesAreCompletedByMyAppWithStoreKit1() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit1)
            .build()

        expect(configuration.observerMode) == true
        expect(configuration.storeKitVersion) == .storeKit1
    }

    @available(*, deprecated)
    func testPurchasesAreCompletedByMyAppWithStoreKit2() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
            .build()

        expect(configuration.observerMode) == true
        expect(configuration.storeKitVersion) == .storeKit2
    }

    func testDiagnosticsEnabled() throws {
        guard #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) else {
            throw XCTSkip("Required API is unavailable for this test")
        }

        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(diagnosticsEnabled: true)
            .build()

        expect(configuration.diagnosticsEnabled) == true
    }

    func testAdTrackingEnabledByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "test").build()
        expect(configuration.adTrackingEnabled) == true
    }

    func testAdTrackingCanBeDisabledAndAffectsConfigurationEquality() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            let enabled = Configuration.Builder(withAPIKey: "test").build()
            let disabled = Configuration.Builder(withAPIKey: "test").with(adTrackingEnabled: false).build()
            expect(disabled.adTrackingEnabled) == false
            expect(disabled) != enabled
        }
    }

    func testIAMEnabled() throws {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true)
            .build()

        expect(configuration.iamEnabled) == true
    }

    func testKeychainAccessGroupIsNilByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .build()

        expect(configuration.keychainAccessGroup).to(beNil())
    }

    func testIAMEnabledWithoutKeychainAccessGroupLeavesItNil() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true)
            .build()

        expect(configuration.iamEnabled) == true
        expect(configuration.keychainAccessGroup).to(beNil())
    }

    func testIAMEnabledWithKeychainAccessGroupSetsBothValues() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true, keychainAccessGroup: "group.com.revenuecat.shared")
            .build()

        expect(configuration.iamEnabled) == true
        expect(configuration.keychainAccessGroup) == "group.com.revenuecat.shared"
    }

    func testSingleArgumentIAMEnabledResetsAPreviouslySetKeychainAccessGroup() {
        // `with(iamEnabled:)` (no access group) represents a complete IAM configuration on its
        // own, so it must clear out any keychain access group set by an earlier call to the
        // two-argument overload -- otherwise a stale access group could silently persist.
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true, keychainAccessGroup: "group.com.revenuecat.shared")
            .with(iamEnabled: true)
            .build()

        expect(configuration.iamEnabled) == true
        expect(configuration.keychainAccessGroup).to(beNil())
    }

    func testKeychainAccessGroupCanBeSetAfterAPlainIAMEnabledCall() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true)
            .with(iamEnabled: true, keychainAccessGroup: "group.com.revenuecat.shared")
            .build()

        expect(configuration.iamEnabled) == true
        expect(configuration.keychainAccessGroup) == "group.com.revenuecat.shared"
    }

    func testDifferentKeychainAccessGroupIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true, keychainAccessGroup: "group_a")
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(iamEnabled: true, keychainAccessGroup: "group_b")
            .build()

        expect(lhs) != rhs
    }

    func testStoreKitVersionUsesStoreKit1ByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .build()

        expect(configuration.storeKitVersion) == .default
    }

    func testIntroEligibilityWarmupPriorityDefaultsToUserInitiated() {
        let configuration = Configuration.builder(withAPIKey: "test").build()

        expect(configuration.introEligibilityWarmupPriority) == .userInitiated
    }

    func testIntroEligibilityWarmupPriorityCanBeOverriddenWithoutMutatingBuiltConfiguration() {
        let builder = Configuration.builder(withAPIKey: "test")
            .with(introEligibilityWarmupPriority: .background)
        let configuration = builder.build()
        let updatedConfiguration = builder.with(introEligibilityWarmupPriority: .utility).build()

        expect(configuration.introEligibilityWarmupPriority) == .background
        expect(updatedConfiguration.introEligibilityWarmupPriority) == .utility
        expect(configuration) != updatedConfiguration
    }

    func testExplicitUserInitiatedIntroEligibilityWarmupPriorityEqualsDefault() {
        let configuration = Configuration.builder(withAPIKey: "test").build()
        let explicitConfiguration = Configuration.builder(withAPIKey: "test")
            .with(introEligibilityWarmupPriority: .userInitiated)
            .build()

        expect(configuration) == explicitConfiguration
        expect(configuration.hashValue) == explicitConfiguration.hashValue
    }

    @available(*, deprecated)
    func testLegacyFlagSetsStoreKitVersionWhenStoreKit2Enabled() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(usesStoreKit2IfAvailable: true)
            .build()

        expect(configuration.storeKitVersion) == .storeKit2
    }

    @available(*, deprecated)
    func testLegacyFlagSetsStoreKitVersionWhenStoreKit1Enabled() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(usesStoreKit2IfAvailable: false)
            .build()

        expect(configuration.storeKitVersion) == .default
    }

    func testDeviceIdentifierCollectionModeIsAutomaticByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .build()
        expect(configuration.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.automatic
        expect(configuration.deviceIdentifierCollectionMode.collectsAutomatically) == true
        expect(configuration.deviceIdentifierCollectionMode.sendsHeader) == true
    }

    func testFunctionalDeviceIdentifierCollectionModeOnlySendsTheHeader() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(deviceIdentifierCollectionMode: .functional)
            .build()
        expect(configuration.deviceIdentifierCollectionMode.collectsAutomatically) == false
        expect(configuration.deviceIdentifierCollectionMode.sendsHeader) == true
    }

    func testManualOnlyDeviceIdentifierCollectionModeCollectsNothing() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(deviceIdentifierCollectionMode: .manualOnly)
            .build()
        expect(configuration.deviceIdentifierCollectionMode.collectsAutomatically) == false
        expect(configuration.deviceIdentifierCollectionMode.sendsHeader) == false
    }

    @available(*, deprecated)
    func testAutomaticDeviceIdentifierCollectionEnabledMapsToMode() {
        let enabled = Configuration.Builder(withAPIKey: "test")
            .with(automaticDeviceIdentifierCollectionEnabled: true)
            .build()
        let disabled = Configuration.Builder(withAPIKey: "test")
            .with(automaticDeviceIdentifierCollectionEnabled: false)
            .build()
        expect(enabled.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.automatic
        expect(disabled.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.functional
    }

    @available(*, deprecated)
    func testLastDeviceIdentifierCollectionSettingWins() {
        let modeLast = Configuration.Builder(withAPIKey: "test")
            .with(automaticDeviceIdentifierCollectionEnabled: true)
            .with(deviceIdentifierCollectionMode: .manualOnly)
            .build()
        let deprecatedLast = Configuration.Builder(withAPIKey: "test")
            .with(deviceIdentifierCollectionMode: .manualOnly)
            .with(automaticDeviceIdentifierCollectionEnabled: false)
            .build()
        expect(modeLast.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.manualOnly
        expect(deprecatedLast.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.functional
    }

    func testUseExternalPurchaseCustomLinksIsDisabledByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .build()
        expect(configuration.useExternalPurchaseCustomLinks) == false
        expect(configuration.enableExternalPurchasesInSimulator) == true
    }

    func testUseExternalPurchaseCustomLinksCanBeSet() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(useExternalPurchaseCustomLinks: true)
            .build()
        expect(configuration.useExternalPurchaseCustomLinks) == true
        expect(configuration.enableExternalPurchasesInSimulator) == true
    }

    func testEnableExternalPurchasesInSimulatorCanBeDisabled() {
        let configuration = Configuration.Builder(withAPIKey: "test")
            .with(useExternalPurchaseCustomLinks: true, enableExternalPurchasesInSimulator: false)
            .build()
        expect(configuration.useExternalPurchaseCustomLinks) == true
        expect(configuration.enableExternalPurchasesInSimulator) == false
    }

    // MARK: - Equality

    func testTwoConfigurationsWithIdenticalFieldsAreEqualAndHaveSameHash() {
        let lhs = Self.fullyConfiguredBuilder().build()
        let rhs = Self.fullyConfiguredBuilder().build()

        expect(lhs) == rhs
        expect(lhs.hashValue) == rhs.hashValue
    }

    func testDifferentApiKeyIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "key_a").build()
        let rhs = Configuration.Builder(withAPIKey: "key_b").build()

        expect(lhs) != rhs
    }

    func testDifferentAppUserIDIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(appUserID: "user_a").build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(appUserID: "user_b").build()

        expect(lhs) != rhs
    }

    func testDifferentObserverModeIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(purchasesAreCompletedBy: .revenueCat, storeKitVersion: .storeKit2)
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
            .build()

        expect(lhs) != rhs
    }

    func testDifferentStoreKitVersionIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(storeKitVersion: .storeKit1).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(storeKitVersion: .storeKit2).build()

        expect(lhs) != rhs
    }

    func testDifferentDangerousSettingsIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(dangerousSettings: DangerousSettings(autoSyncPurchases: true))
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(dangerousSettings: DangerousSettings(autoSyncPurchases: false))
            .build()

        expect(lhs) != rhs
    }

    func testDifferentUseExternalPurchaseCustomLinksIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(useExternalPurchaseCustomLinks: true).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(useExternalPurchaseCustomLinks: false).build()

        expect(lhs) != rhs
    }

    func testDifferentEnableExternalPurchasesInSimulatorIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(useExternalPurchaseCustomLinks: true, enableExternalPurchasesInSimulator: true)
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(useExternalPurchaseCustomLinks: true, enableExternalPurchasesInSimulator: false)
            .build()

        expect(lhs) != rhs
    }

    func testDifferentNetworkTimeoutIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(networkTimeout: 5).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(networkTimeout: 10).build()

        expect(lhs) != rhs
    }

    func testDifferentStoreKit1TimeoutIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(storeKit1Timeout: 5).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(storeKit1Timeout: 10).build()

        expect(lhs) != rhs
    }

    func testDifferentPlatformInfoIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(platformInfo: .init(flavor: "flutter", version: "1.0"))
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(platformInfo: .init(flavor: "react-native", version: "1.0"))
            .build()

        expect(lhs) != rhs
    }

    func testDifferentEntitlementVerificationModeIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(entitlementVerificationMode: .disabled)
            .build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(entitlementVerificationMode: .informational)
            .build()

        expect(lhs) != rhs
    }

    func testDifferentShowStoreMessagesAutomaticallyIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(showStoreMessagesAutomatically: true).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(showStoreMessagesAutomatically: false).build()

        expect(lhs) != rhs
    }

    func testDifferentPreferredLocaleIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(preferredUILocaleOverride: "en-US").build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(preferredUILocaleOverride: "fr-FR").build()

        expect(lhs) != rhs
    }

    func testDifferentDeviceIdentifierCollectionModeIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test")
            .with(deviceIdentifierCollectionMode: .functional).build()
        let rhs = Configuration.Builder(withAPIKey: "test")
            .with(deviceIdentifierCollectionMode: .manualOnly).build()

        expect(lhs) != rhs
    }

    func testDifferentDiagnosticsEnabledIsNotEqual() throws {
        guard #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) else {
            throw XCTSkip("Required API is unavailable for this test")
        }

        let lhs = Configuration.Builder(withAPIKey: "test").with(diagnosticsEnabled: true).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(diagnosticsEnabled: false).build()

        expect(lhs) != rhs
    }

    // MARK: - UserDefaults equality (reference identity)

    func testNilUserDefaultsAreEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").build()
        let rhs = Configuration.Builder(withAPIKey: "test").build()

        expect(lhs) == rhs
    }

    func testStandardUserDefaultsAreEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: .standard).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: .standard).build()

        expect(lhs) == rhs
    }

    func testSameCustomUserDefaultsInstanceIsEqual() {
        let shared = UserDefaults(suiteName: "rc_eq_test_shared")!
        defer { shared.removePersistentDomain(forName: "rc_eq_test_shared") }

        let lhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: shared).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: shared).build()

        expect(lhs) == rhs
    }

    func testDifferentCustomUserDefaultsInstancesAreNotEqual() {
        // Distinct `UserDefaults` instances are considered a real configuration change,
        // even if they ultimately point to the same underlying suite.
        let suiteA = UserDefaults(suiteName: "rc_eq_test_a")!
        let suiteB = UserDefaults(suiteName: "rc_eq_test_b")!
        defer {
            suiteA.removePersistentDomain(forName: "rc_eq_test_a")
            suiteB.removePersistentDomain(forName: "rc_eq_test_b")
        }

        let lhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: suiteA).build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: suiteB).build()

        expect(lhs) != rhs
    }

    func testNilVsStandardUserDefaultsIsNotEqual() {
        let lhs = Configuration.Builder(withAPIKey: "test").build()
        let rhs = Configuration.Builder(withAPIKey: "test").with(userDefaults: .standard).build()

        expect(lhs) != rhs
    }

    // MARK: - Helpers

    /// A builder pre-populated on every comparable field so equality tests for individual
    /// fields can vary one field at a time and rely on the rest matching by default.
    private static func fullyConfiguredBuilder() -> Configuration.Builder {
        return Configuration.Builder(withAPIKey: "test")
            .with(appUserID: "user")
            .with(purchasesAreCompletedBy: .revenueCat, storeKitVersion: .storeKit2)
            .with(userDefaults: .standard)
            .with(dangerousSettings: DangerousSettings(autoSyncPurchases: true))
            .with(networkTimeout: 5)
            .with(storeKit1Timeout: 5)
            .with(platformInfo: .init(flavor: "flutter", version: "1.0"))
            .with(showStoreMessagesAutomatically: true)
            .with(entitlementVerificationMode: .disabled)
            .with(preferredUILocaleOverride: "en-US")
            .with(deviceIdentifierCollectionMode: .automatic)
            .with(iamEnabled: false)
            .with(introEligibilityWarmupPriority: .userInitiated)
            .with(useExternalPurchaseCustomLinks: false, enableExternalPurchasesInSimulator: true)
    }

}
