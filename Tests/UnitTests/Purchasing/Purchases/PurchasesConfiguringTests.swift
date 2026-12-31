//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesConfiguringTests.swift
//
//  Created by Nacho Soto on 5/25/22.

import Nimble
import OHHTTPStubs
import OHHTTPStubsSwift
import StoreKit
import XCTest

@_spi(Internal) @_spi(Experimental) @testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class DiagnosticsSynchronizerSpy: DiagnosticsSynchronizerType {

    let collectionDecisions: Atomic<[DiagnosticsCollectionDecision]> = .init([])

    func setCollectionDecision(_ decision: DiagnosticsCollectionDecision) async {
        self.collectionDecisions.modify { $0.append(decision) }
    }

    func syncDiagnosticsIfNeeded() async throws {}

}

class PurchasesConfiguringTests: BasePurchasesTests {

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testRemoteDiagnosticsSettingOverridesSDKConfiguration() {
        expect(
            resolvedDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: false, diagnosticsEnabled: true)
        ) == .disabled
        expect(
            resolvedDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: true, diagnosticsEnabled: false)
        ) == .enabled
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testMissingRemoteDiagnosticsSettingDefersToSDKConfiguration() {
        expect(
            resolvedDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: nil, diagnosticsEnabled: false)
        ) == .disabled
        expect(
            resolvedDiagnosticsCollectionDecision(remoteDiagnosticsEnabled: nil, diagnosticsEnabled: true)
        ) == .enabled
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testInitialDiagnosticsCollectionDependsOnRemoteConfigAvailability() {
        expect(
            initialDiagnosticsCollectionDecision(remoteConfigEnabled: true)
        ) == .undetermined
        expect(
            initialDiagnosticsCollectionDecision(remoteConfigEnabled: false)
        ) == .disabled
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSDKSettingsUpdateConfiguresDiagnosticsTrackerAndSynchronizer() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let settingsProvider = MockSDKSettingsConfigProvider()
        let synchronizer = DiagnosticsSynchronizerSpy()
        self.initializePurchasesInstance(
            appUserId: Self.appUserID,
            sdkSettingsConfigProvider: settingsProvider
        )
        self.purchasesOrchestrator._diagnosticsSynchronizer = synchronizer

        settingsProvider.delegate?.sdkSettingsConfigProviderDidUpdate(
            .mock(diagnostics: .init(enabled: true))
        )

        let tracker = try self.mockDiagnosticsTracker
        expect(tracker.collectionDecisions.value) == [.enabled]
        await expect(synchronizer.collectionDecisions.value).toEventually(equal([.enabled]))
    }

    func testSDKSettingsUpdatesPreferredLocalesAndRestoresDefaultWhenRemoved() {
        self.systemInfo = MockSystemInfo(
            finishTransactions: true,
            preferredLocalesProvider: .mock(bundlePreferredLocale: "en", locales: ["zh-Hans"])
        )
        let settingsProvider = MockSDKSettingsConfigProvider()
        self.initializePurchasesInstance(appUserId: Self.appUserID, sdkSettingsConfigProvider: settingsProvider)

        expect(self.purchases.preferredLocales) == ["zh-Hans"]

        settingsProvider.delegate?.sdkSettingsConfigProviderDidUpdate(
            .mock(paywalls: .init(preferApplicationLocale: true))
        )
        expect(self.purchases.preferredLocales) == ["en", "zh-Hans"]

        settingsProvider.delegate?.sdkSettingsConfigProviderDidUpdate(
            .mock(paywalls: .init(preferApplicationLocale: false))
        )
        expect(self.purchases.preferredLocales) == ["zh-Hans"]

        settingsProvider.delegate?.sdkSettingsConfigProviderDidUpdate(
            .mock(paywalls: .init(preferApplicationLocale: true))
        )
        settingsProvider.delegate?.sdkSettingsConfigProviderDidUpdate(SDKSettings())
        expect(self.purchases.preferredLocales) == ["zh-Hans"]
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testPublicConfigurationStartsAdTrackingDisabled() {
        let configuration = Configuration.Builder(withAPIKey: "")
            .with(userDefaults: self.userDefaults)
            .with(adTrackingEnabled: false)
            .build()

        let purchases = Purchases.configure(with: configuration)

        expect(purchases.adTracker.isEnabled) == false
        expect(Purchases.shared.adTracker.isEnabled) == false
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testPublicConfigurationStartsAdTrackingEnabledByDefault() {
        let configuration = Configuration.Builder(withAPIKey: "")
            .with(userDefaults: self.userDefaults)
            .build()

        let purchases = Purchases.configure(with: configuration)

        expect(purchases.adTracker.isEnabled) == true
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testReconfiguringWithSameConfigurationPreservesRuntimeAdRecordingFlag() {
        let configuration = Configuration.Builder(withAPIKey: "")
            .with(userDefaults: self.userDefaults)
            .build()
        let purchases = Purchases.configure(with: configuration)
        purchases.adTracker.isEnabled = false

        let reconfigured = Purchases.configure(with: configuration)

        expect(reconfigured) === purchases
        expect(reconfigured.adTracker.isEnabled) == false
    }

    func testIsAbleToBeInitialized() {
        self.setupPurchases()
        expect(self.purchases).toNot(beNil())
    }

    func testConfiguredStoreEnvironmentDerivesProviderNameFromAPIKey() {
        let environments = [
            ("mac_key", "mac_app_store"),
            ("appl_key", "app_store"),
            ("test_key", "test_store"),
            ("legacykey", "app_store"),
            ("unknown_key", "unknown")
        ]

        for (apiKey, expectedProviderName) in environments {
            let environment = ConfiguredStoreEnvironment(apiKey: apiKey, storeFrontCountryCode: nil)

            expect(environment.entitlementProviderName()) == expectedProviderName
        }
    }

    func testConfiguredStoreEnvironmentReadsCurrentStorefront() {
        let systemInfo = MockSystemInfo(finishTransactions: true, apiKey: "appl_key")
        let environment = ConfiguredStoreEnvironment(systemInfo: systemInfo)

        expect(environment.storeFrontCountryCode).to(beNil())

        systemInfo.stubbedStorefront = MockStorefront(countryCode: "USA")

        expect(environment.storeFrontCountryCode) == "USA"
    }

    func testRemoteConfigRefreshesDuringLifecycleCacheUpdatesByDefault() {
        self.setupPurchases()

        expect(self.mockRemoteConfigManager.invokedRefreshRemoteConfigCount).toEventually(equal(1))

        self.notificationCenter.fireNotifications()

        expect(self.mockRemoteConfigManager.invokedRefreshRemoteConfigIfStaleCount) == 1
        expect(self.mockRemoteConfigManager.invokedRefreshRemoteConfigCount) == 1
    }

    func testConfigurationStartsRemoteConfigAndOfflineEntitlementsUpdatesBeforeCustomerInfo() async {
        let callOrder: Atomic<[String]> = .init([])
        let customerInfoManager = self.installMockCustomerInfoManager()
        self.mockRemoteConfigManager.refreshRemoteConfigHandler = {
            callOrder.modify { $0.append("remote_config") }
        }
        self.mockOfflineEntitlementsManager.updateProductsEntitlementsCacheHandler = {
            callOrder.modify { $0.append("offline_entitlements") }
        }
        await withCheckedContinuation { continuation in
            customerInfoManager.fetchAndCacheCustomerInfoHandler = {
                callOrder.modify { $0.append("customer_info") }
                continuation.resume()
            }
            self.setupPurchases()
        }

        expect(callOrder.value) == ["remote_config", "offline_entitlements", "customer_info"]
    }

    func testLifecycleStartsRemoteConfigAndOfflineEntitlementsUpdatesBeforeCustomerInfo() {
        let callOrder: Atomic<[String]> = .init([])
        let customerInfoManager = self.installMockCustomerInfoManager()
        self.initializePurchasesInstance(appUserId: self.identityManager.currentAppUserID)
        self.mockRemoteConfigManager.refreshRemoteConfigIfStaleHandler = {
            callOrder.modify { $0.append("remote_config") }
        }
        self.mockOfflineEntitlementsManager.updateProductsEntitlementsCacheHandler = {
            callOrder.modify { $0.append("offline_entitlements") }
        }
        customerInfoManager.fetchAndCacheCustomerInfoIfStaleHandler = {
            callOrder.modify { $0.append("customer_info") }
        }

        self.notificationCenter.fireNotifications()

        expect(callOrder.value) == ["remote_config", "offline_entitlements", "customer_info"]
    }

    func testRemoteConfigIsNoOpInCustomEntitlementsComputationMode() {
        self.systemInfo = MockSystemInfo(finishTransactions: true, customEntitlementsComputation: true)
        self.systemInfo.stubbedRemoteConfigEnabled = true

        self.initializePurchasesInstance(appUserId: Self.appUserID)

        self.notificationCenter.fireNotifications()
        self.purchases.logOut(completion: nil)
        self.purchases.internalSwitchUser(to: "new-user")

        expect(self.mockRemoteConfigManager.invokedRefreshRemoteConfigCount) == 0
        expect(self.mockRemoteConfigManager.invokedRefreshRemoteConfigIfStaleCount) == 0
    }

    #if !os(watchOS)
    func testUsingSharedInstanceWithoutInitializingThrowsAssertion() {
        expect {
            _ = Purchases.shared
        }.to(throwAssertion())
    }

    func testUsingSharedInstanceAfterInitializingDoesntThrowAssertion() {
        self.setupPurchases()
        expect {
            _ = Purchases.shared
        }.toNot(throwAssertion())
    }
    #endif

    func testIsConfiguredReturnsCorrectValue() {
        expect(Purchases.isConfigured) == false
        self.setupPurchases()
        expect(Purchases.isConfigured) == true
    }

    func testAuthenticationConfigurationPassedThroughConfiguration() {
        let authConfiguration = AuthenticationConfiguration()
        authConfiguration.keychainAccessGroup = "group.com.revenuecat.shared"
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(authenticationConfiguration: authConfiguration)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.currentConfiguration?.authConfiguration) == authConfiguration.config
        expect(purchases.currentConfiguration?.authConfiguration?.keychainAccessGroup)
            == "group.com.revenuecat.shared"
    }

    func testAuthenticationDelegatePassedThroughConfiguration() {
        let delegate = MockAuthenticationDelegate()
        let authConfiguration = AuthenticationConfiguration()
        authConfiguration.delegate = delegate
        let purchases = Purchases.configure(
            with: Configuration.Builder(withAPIKey: "").with(authenticationConfiguration: authConfiguration).build()
        )

        expect(purchases.authentication.delegate) === delegate
    }

    func testAuthenticationDelegateIsNilWhenNotConfigured() {
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "").build())

        expect(purchases.authentication.delegate).to(beNil())
    }

    func testKeychainAccessGroupIsNilWhenNotConfigured() {
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(authenticationConfiguration: AuthenticationConfiguration())
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.currentConfiguration?.authConfiguration?.keychainAccessGroup).to(beNil())
    }

    func testAuthenticationConfigurationIsNilWhenNotConfigured() {
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "").build())

        expect(purchases.currentConfiguration?.authConfiguration).to(beNil())
    }

    @available(*, deprecated)
    func testDeprecatedKeychainAccessGroupPassedThroughConfiguration() {
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(iamEnabled: true, keychainAccessGroup: "group.com.revenuecat.shared")
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.currentConfiguration?.authConfiguration?.keychainAccessGroup)
            == "group.com.revenuecat.shared"
    }

    func testConfigurationPassedThroughTimeouts() {
        let networkTimeoutSeconds: TimeInterval = 9
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(networkTimeout: networkTimeoutSeconds)
            .with(storeKit1Timeout: networkTimeoutSeconds)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.networkTimeout) == networkTimeoutSeconds
        expect(purchases.storeKitTimeout) == networkTimeoutSeconds
        // The shared timeout manager must be built from the configured timeout too, otherwise every
        // request would silently fall back to the built-in tiers.
        expect(purchases.requestTimeoutManagerBaseTimeout) == networkTimeoutSeconds
    }

    func testConfigurationPassedThroughDeviceIdentifierCollectionMode() {
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(deviceIdentifierCollectionMode: .manualOnly)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.deviceIdentifierCollectionMode) === DeviceIdentifierCollectionMode.manualOnly
    }

    func testSharedInstanceIsSetWhenConfiguring() {
        let purchases = Purchases.configure(withAPIKey: "")
        expect(Purchases.shared) === purchases
    }

    func testSharedInstanceIsSetWhenConfiguringWithConfiguration() {
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
        let purchases = Purchases.configure(with: configurationBuilder.build())
        expect(Purchases.shared) === purchases
    }

    @available(*, deprecated)
    func testSharedInstanceIsSetWhenConfiguringWithAppUserID() {
        let purchases = Purchases.configure(withAPIKey: "", appUserID: "")
        expect(Purchases.shared) === purchases
    }

    @available(*, deprecated)
    func testSharedInstanceIsSetWhenConfiguringWithObserverMode() {
        let nonStaticString = String(123)
        let purchases = Purchases.configure(withAPIKey: "",
                                            appUserID: nonStaticString,
                                            purchasesAreCompletedBy: .myApp,
                                            storeKitVersion: .storeKit2)
        expect(Purchases.shared) === purchases
        expect(Purchases.shared.finishTransactions) == false
        expect(Purchases.shared.purchasesAreCompletedBy) == .myApp
    }

    @available(*, deprecated)
    func testSharedInstanceIsSetWhenConfiguringWithObserverModeDisabled() {
        let nonStaticString = String(123)
        let purchases = Purchases.configure(withAPIKey: "",
                                            appUserID: nonStaticString,
                                            purchasesAreCompletedBy: .revenueCat,
                                            storeKitVersion: .storeKit2)
        expect(Purchases.shared) === purchases
        expect(Purchases.shared.finishTransactions) == true
        expect(Purchases.shared.purchasesAreCompletedBy) == .revenueCat
    }

    @available(*, deprecated) // Ignore deprecation warnings
    func testSharedInstanceIsSetWhenConfiguringWithAppUserIDAndUserDefaults() {
        let nonStaticString = String(123)
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(appUserID: nonStaticString)
            .with(userDefaults: UserDefaults.standard)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(Purchases.shared) === purchases
        expect(Purchases.shared.finishTransactions) == true
        expect(Purchases.shared.purchasesAreCompletedBy) == .revenueCat
    }

    func testUserIdIsSetWhenConfiguringWithUserID() {
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(appUserID: Self.appUserID)
        )
        expect(purchases.appUserID) == Self.appUserID
    }

    @available(*, deprecated)
    func testUserIdIsSetToAnonymousWhenConfiguringWithEmptyUserID() {
        self.deviceCache.userIDStoredInCache = nil

        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                // This test requires no previously stored user
                .with(userDefaults: .emptyNewUserDefaults())
                .with(appUserID: "")
        )
        expect(purchases.appUserID).toNot(beEmpty())
        expect(IdentityManager.userIsAnonymous(purchases.appUserID))
            .to(beTrue(), description: "User '\(purchases.appUserID)' should be anonymous")
    }

    func testUserIdOverridesPreviouslyConfiguredUser() {
        // This test requires no previously stored user
        let userDefaults: UserDefaults = .emptyNewUserDefaults()

        let newUserID = Self.appUserID + "_new"

        _ = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(userDefaults: userDefaults)
                .with(appUserID: Self.appUserID)
        )
        Purchases.clearSingleton()
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(userDefaults: userDefaults)
                .with(appUserID: newUserID)
        )

        expect(purchases.appUserID) == newUserID
    }

    func testNilUserIdIsIgnoredIfPreviousUserExists() {
        // This test requires no previously stored user
        let userDefaults: UserDefaults = .emptyNewUserDefaults()

        _ = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(userDefaults: userDefaults)
                .with(appUserID: Self.appUserID)
        )
        Purchases.clearSingleton()
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(userDefaults: userDefaults)
                .with(appUserID: nil)
        )

        expect(purchases.appUserID) == Self.appUserID
    }

    @available(*, deprecated)
    func testStaticUserIdSringLogsMessage() {
        _ = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(appUserID: "Static string")
        )

        self.logger.verifyMessageWasLogged(Strings.identity.logging_in_with_static_string)
    }

    func testUserIdSringDoesNotLogMessage() {
        let appUserID = "user ID"

        _ = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(appUserID: appUserID)
        )

        self.logger.verifyMessageWasNotLogged(Strings.identity.logging_in_with_static_string)
    }

    func testApiKeyIsExposedThroughInternalSPI() {
        let key = "test_configured_api_key"
        let purchases = Purchases.configure(withAPIKey: key)

        expect(purchases.apiKey) == key
        expect(Purchases.shared.apiKey) == key
    }

    func testEntitlementVerificationModeDisabledDoesNotSetPublicKey() throws {
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(entitlementVerificationMode: .disabled)
        )
        expect(purchases.publicKey).to(beNil())
    }

    func testEntitlementVerificationModeInformationalSetsPublicKey() throws {
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(entitlementVerificationMode: .informational)
        )
        expect(purchases.publicKey).toNot(beNil())
    }

    // Can't compile this test while `Configuration.EntitlementVerificationMode.enforced` is unavailable.
    /*
    func testEntitlementVerificationModeEnforcedSetsPublicKey() throws {
        let purchases = Purchases.configure(
            with: .init(withAPIKey: "")
                .with(entitlementVerificationMode: .enforced)
        )
        expect(purchases.publicKey).toNot(beNil())
    }
    */

    func testFirstInitializationCallDelegate() async {
        self.setupPurchases()
        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))
    }

    func testFirstInitializationDoesNotClearIntroEligibilityCache() async {
        self.setupPurchases()
        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))

        expect(self.cachingTrialOrIntroPriceEligibilityChecker.invokedClearCache) == false
    }

    func testFirstInitializationDoesNotClearPurchasedProductsCache() async {
        self.setupPurchases()
        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))

        expect(self.mockPurchasedProductsFetcher.invokedClearCache) == false
    }

    func testFirstInitializationFromForegroundDelegateForAnonIfNothingCached() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()
        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))
    }

    func testFirstInitializationFromBackgroundDoesntCallDelegateForAnonIfNothingCached() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()
        await expect(self.purchasesDelegate.customerInfoReceivedCount).toAlways(equal(0))
    }

    func testFirstInitializationFromBackgroundCallsDelegateForAnonIfInfoCached() async throws {
        self.systemInfo.stubbedIsApplicationBackgrounded = true

        let info = try CustomerInfo(data: Self.emptyCustomerInfoData)
        let object = try info.jsonEncodedData

        self.deviceCache.cachedCustomerInfo[self.identityManager.currentAppUserID] = object

        self.setupPurchases()

        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))
        expect(self.purchasesDelegate.customerInfo) == info
    }

    func testSettingTheDelegateAfterInitializationSendsCachedCustomerInfo() throws {
        let info = try CustomerInfo(data: Self.emptyCustomerInfoData)
        let object = try info.jsonEncodedData

        self.deviceCache.cachedCustomerInfo[identityManager.currentAppUserID] = object

        self.setupPurchases(withDelegate: false)
        expect(self.purchasesDelegate.customerInfoReceivedCount) == 0

        self.purchases.delegate = self.purchasesDelegate
        expect(self.purchasesDelegate.customerInfoReceivedCount) == 1
        expect(self.purchasesDelegate.customerInfo) == info
    }

    func testSettingTheDelegateLaterPastInitializationSendsCachedCustomerInfo() throws {
        let info = try CustomerInfo(data: Self.emptyCustomerInfoData)
        let object = try info.jsonEncodedData

        self.deviceCache.cachedCustomerInfo[identityManager.currentAppUserID] = object

        self.setupPurchases(withDelegate: false)
        expect(self.purchasesDelegate.customerInfoReceivedCount) == 0

        let expectation = XCTestExpectation()

        DispatchQueue.main.async {
            self.purchases.delegate = self.purchasesDelegate
            expect(self.purchasesDelegate.customerInfoReceivedCount) == 1
            expect(self.purchasesDelegate.customerInfo) == info

            expectation.fulfill()
        }

        self.wait(for: [expectation], timeout: 5)
    }

    func testFirstInitializationFromBackgroundDoesntUpdateCustomerInfoCache() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()
        await expect(self.backend.getCustomerInfoCallCount).toEventually(equal(0))
    }

    func testFirstInitializationFromForegroundUpdatesCustomerInfoCacheIfNotInUserDefaults() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()
        await expect(self.backend.getCustomerInfoCallCount).toEventually(equal(1))
    }

    func testFirstInitializationFromBackgroundAndDefaultConfigurationDoesNotLogHealth() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = true
        self.setupPurchases()
        await expect(self.backend.healthReportRequests).toEventually(equal([]))
    }

    func testFirstInitializationFromForegroundAndDefaultConfigurationLogsHealth() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()
        await expect(self.backend.healthReportRequests).toEventually(equal([self.identityManager.currentAppUserID]))
    }

    func testFirstInitializationFromForegroundAndDefaultConfigurationWithNoAvailabilityDoesNotLogHealth() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.backend.overrideHealthReportAvailabilityResponse = HealthReportAvailability(reportLogs: false)
        self.setupPurchases()
        await expect(self.backend.healthReportAvailabilityRequests)
            .toEventually(equal([identityManager.currentAppUserID]))
        await expect(self.backend.healthReportRequests).toEventually(equal([]))
    }

    func testHealthCheckIsEnqueuedAfterCacheOperations() async {
        self.systemInfo.stubbedIsApplicationBackgrounded = false
        self.setupPurchases()

        // healthReportAvailability should be the last operation enqueued,
        // so once it's called, all cache operations must have already been called.
        await expect(self.backend.healthReportAvailabilityRequests).toEventually(haveCount(1))

        expect(self.backend.getCustomerInfoCallCount).to(beGreaterThan(0))
        expect(self.mockOfferingsManager.invokedUpdateOfferingsCacheCount).to(beGreaterThan(0))
        expect(self.mockOfflineEntitlementsManager.invokedUpdateProductsEntitlementsCacheCount)
            .to(beGreaterThan(0))

        // Verify getCustomerInfo was called before healthReportAvailability
        let order = self.backend.callOrder
        guard let customerInfoIndex = order.firstIndex(of: .getCustomerInfo),
              let healthAvailabilityIndex = order.firstIndex(of: .healthReportAvailability) else {
            fail("Expected both getCustomerInfo and healthReportAvailability to be called")
            return
        }
        expect(customerInfoIndex).to(beLessThan(healthAvailabilityIndex))
    }

    func testFirstInitializationFromForegroundUpdatesCustomerInfoCacheIfUserDefaultsCacheStale() async {
        let staleCacheDateForForeground = Calendar.current.date(byAdding: .minute, value: -20, to: Date())!
        self.deviceCache.setCustomerInfoCache(timestamp: staleCacheDateForForeground,
                                              appUserID: identityManager.currentAppUserID)
        self.systemInfo.stubbedIsApplicationBackgrounded = false

        self.setupPurchases()

        await expect(self.backend.getCustomerInfoCallCount).toEventually(equal(1))
    }

    func testFirstInitializationFromForegroundUpdatesCustomerInfoEvenIfCacheValid() async {
        let staleCacheDateForForeground = Calendar.current.date(byAdding: .minute, value: -2, to: Date())!
        self.deviceCache.setCustomerInfoCache(timestamp: staleCacheDateForForeground,
                                              appUserID: identityManager.currentAppUserID)

        self.systemInfo.stubbedIsApplicationBackgrounded = false

        self.setupPurchases()

        await expect(self.backend.getCustomerInfoCallCount).toEventually(equal(1))
    }

    func testIsAnonymous() {
        setupAnonPurchases()
        expect(self.purchases.isAnonymous).to(beTrue())
    }

    func testIsNotAnonymous() {
        setupPurchases()
        expect(self.purchases.isAnonymous).to(beFalse())
    }

    func testSetsSelfAsStoreKit1WrapperDelegate() {
        self.setupPurchases()

        expect(self.storeKit1Wrapper.delegate) === self.purchasesOrchestrator
    }

    func testSetsSelfAsStoreKit1WrapperDelegateForSK1() {
        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(storeKitVersion: .storeKit1)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.isStoreKit1Configured) == true
    }

    @MainActor
    private func releasePurchases() async throws {
        let purchases = WeakBox(try XCTUnwrap(self.purchases))
        Purchases.clearSingleton()
        self.purchases = nil
        try await asyncWait(description: "Purchases did not deallocate") { purchases.value == nil }
    }

    @MainActor
    func testRemoteConfigDoesNotRetainIdentityManagerAfterPurchasesDeinit() async throws {
        self.purchases = Purchases.configure(withAPIKey: "")
        let identityManager = self.purchases.weakIdentityManager
        let remoteConfig = try XCTUnwrap(identityManager.value?.remoteConfigManager as? RemoteConfigManager)

        // Workflow prewarming can keep remote config alive after Purchases closes.
        defer { withExtendedLifetime(remoteConfig) {} }
        try await self.releasePurchases()
        try await asyncWait(description: "Remote config retained IdentityManager") { identityManager.value == nil }
    }

    #if !os(watchOS)
    @MainActor
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, *)
    func testDelayedEventFlushUsesIAMTokenAfterPurchasesDeinit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }

        let posted = self.expectation(description: "Delayed paywall event POST")
        let authorization = Atomic<String?>(nil)
        let eventsURL = try XCTUnwrap(HTTPRequest.Path.postFeatureEvents.url(preferIAMPath: true))
        let responses = stub(condition: { _ in true }, response: { request in
            if request.httpMethod == "POST", request.url?.absoluteURL == eventsURL.absoluteURL {
                authorization.set(request.value(forHTTPHeaderField: "Authorization"))
                posted.fulfill()
            }
            return HTTPStubsResponse(jsonObject: [:], statusCode: 200, headers: nil)
        })
        defer { HTTPStubs.removeStub(responses) }

        let storage = MockSecureItemStorage()
        try TokenStorage(storage: storage).replaceTokens(.init(accessToken: "user-token"), for: Self.appUserID)
        let dispatcher = DelayedFlushDispatcher()
        self.purchases = Purchases(apiKey: "app-key",
                                   appUserID: Self.appUserID,
                                   userDefaults: self.userDefaults,
                                   applicationSupportDirectory: directory,
                                   responseVerificationMode: .disabled,
                                   showStoreMessagesAutomatically: false,
                                   preferredLocale: nil,
                                   deviceIdentifierCollectionMode: .automatic,
                                   authConfiguration: .init(),
                                   tokenStorage: storage,
                                   operationDispatcher: dispatcher,
                                   currentConfiguration: nil)
        let identityManager = self.purchases.weakIdentityManager
        await self.purchases.track(paywallEvent: PaywallEvent.close(.random(), .random()))
        NotificationCenter.default.post(name: SystemInfo.applicationWillEnterForegroundNotification, object: nil)
        let flush = try XCTUnwrap(dispatcher.delayedFlush.getAndSet(nil))

        try await self.releasePurchases()
        try await asyncWait(description: "Pending flush retained IdentityManager", timeout: .seconds(10)) {
            identityManager.value == nil
        }
        XCTAssertNil(authorization.value)

        flush()
        await self.fulfillment(of: [posted], timeout: 5)
        XCTAssertEqual(authorization.value, "Bearer user-token")
    }
    #endif

    @MainActor
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testDelayedForegroundFlushStillRunsAfterPurchasesDeinit() async throws {
        self.setupPurchases()
        let manager = try self.mockEventsManager
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = true
        self.notificationCenter.fireApplicationWillEnterForegroundNotification()
        XCTAssertTrue(self.mockOperationDispatcher.invokedDispatchOnWorkerThreadDelayParams.contains(.long))

        try await self.releasePurchases()
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = false
        self.mockOperationDispatcher.performHeldWorkerThreadBlocks()

        XCTAssertEqual(manager.invokedFlushAllEventsCountWithBackgroundTask.value, 1)
    }

    @MainActor
    func testDeinitDuringSK1FinishStillCompletesPurchase() async throws {
        try await self.checkSK1PurchaseSurvivesDeinit(holdUpdate: false)
    }

    @MainActor
    func testDeinitWithQueuedSK1UpdateStillCompletesPurchase() async throws {
        try await self.checkSK1PurchaseSurvivesDeinit(holdUpdate: true)
    }

    @MainActor
    private func checkSK1PurchaseSurvivesDeinit(holdUpdate: Bool) async throws {
        let queue = MockPaymentQueue()
        self.setupPurchases(storeKit1Wrapper: StoreKit1Wrapper(
            paymentQueue: queue,
            operationDispatcher: self.mockOperationDispatcher,
            observerMode: false,
            diagnosticsTracker: nil
        ))
        self.transactionMetadataSyncHelper = nil
        self.backend.postReceiptResult = .success(.emptyInfo)
        let product = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.id1"))
        let completed = self.expectation(description: "SK1 purchase completed")
        self.purchases.purchase(product: product) { transaction, info, error, _ in
            XCTAssertEqual(transaction?.productIdentifier, product.productIdentifier)
            XCTAssertNotNil(info)
            XCTAssertNil(error)
            completed.fulfill()
        }

        let purchase = MockTransaction()
        purchase.mockPayment = try XCTUnwrap(queue.addedPayments.first)
        purchase.mockState = .purchased
        self.purchasesOrchestrator = nil
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = holdUpdate
        try XCTUnwrap(queue.observers.first).paymentQueue(queue, updatedTransactions: [purchase])
        if !holdUpdate {
            await expect(queue.finishedTransactions).toEventually(equal([purchase]))
        }

        try await self.releasePurchases()
        self.mockOperationDispatcher.shouldHoldDispatchOnWorkerThreadBlocks = false
        self.mockOperationDispatcher.performHeldWorkerThreadBlocks()
        await expect(queue.finishedTransactions).toEventually(equal([purchase]))

        let dispatchCount = self.mockOperationDispatcher.invokedDispatchOnWorkerThreadCount
        try XCTUnwrap(queue.observers.first).paymentQueue(queue, updatedTransactions: [MockTransaction()])
        XCTAssertEqual(self.mockOperationDispatcher.invokedDispatchOnWorkerThreadCount, dispatchCount)

        // Force delivery on a later main actor turn, after the orchestrator releases its callback.
        self.mockOperationDispatcher.shouldHoldDispatchOnMainActorBlocks = true
        try XCTUnwrap(queue.observers.first).paymentQueue?(queue, removedTransactions: [purchase])
        self.mockOperationDispatcher.shouldHoldDispatchOnMainActorBlocks = false
        self.mockOperationDispatcher.performHeldMainActorBlocks()
        await self.fulfillment(of: [completed], timeout: 2)
        await expect(queue.observers.isEmpty).toEventually(beTrue())
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testClearSingletonStopsTransactionUpdatesWhilePurchasesIsRetained() async throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true, storeKitVersion: .storeKit2)
        self.setupPurchases()
        let listener = StoreKit2TransactionListener(delegate: self.purchasesOrchestrator, diagnosticsTracker: nil)
        self.purchasesOrchestrator._storeKit2TransactionListener = listener
        await listener.listenForTransactions()
        let task = await listener.taskHandle
        let observation = try XCTUnwrap(task)
        XCTAssertFalse(observation.isCancelled)

        Purchases.clearSingleton()
        XCTAssertTrue(observation.isCancelled)

        try await self.releasePurchases()
        // The asynchronous startup task may run after Purchases.deinit.
        await listener.listenForTransactions()
        let restarted = await listener.taskHandle
        XCTAssertNil(restarted)
    }

    func testDoesNotInitializeSK1IfSK2Enabled() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let configurationBuilder = Configuration.Builder(withAPIKey: "")
            .with(storeKitVersion: .storeKit2)
        let purchases = Purchases.configure(with: configurationBuilder.build())

        expect(purchases.isStoreKit1Configured) == false
    }

    func testSetsPaymentQueueWrapperDelegateToPurchasesOrchestratorIfSK1IsEnabled() {
        self.systemInfo = MockSystemInfo(finishTransactions: false,
                                         storeKitVersion: .storeKit1)

        self.setupPurchases()

        expect(self.mockPaymentQueueWrapper.delegate).to(beNil())
    }

    func testSetsPaymentQueueWrapperDelegateToPaymentQueueWrapperIfSK1IsNotEnabled() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        self.systemInfo = MockSystemInfo(finishTransactions: false,
                                         storeKitVersion: .storeKit2)

        self.setupPurchases()

        expect(self.mockPaymentQueueWrapper.delegate) === self.purchasesOrchestrator
    }

    // MARK: - Custom Entitlement Computation
    func testCustomEntitlementComputationSkipsFirstDelegateCall() async throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: true)
        self.setupPurchases(withDelegate: true) // This sets the delegate to self.purchasesDelegate

        await expect(self.purchasesDelegate.customerInfoReceivedCount).toAlways(equal(0))

        let anotherDelegate = MockPurchasesDelegate()
        self.purchases.delegate = anotherDelegate
        expect(anotherDelegate.customerInfoReceivedCount) == 0
    }

    func testWithoutCustomEntitlementComputationDoesntSkipFirstDelegateCall() async throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: false)
        self.setupPurchases(withDelegate: true) // This sets the delegate to self.purchasesDelegate

        await expect(self.purchasesDelegate.customerInfoReceivedCount).toEventually(beGreaterThanOrEqualTo(1))

        let anotherDelegate = MockPurchasesDelegate()
        self.purchases.delegate = anotherDelegate
        expect(anotherDelegate.customerInfoReceivedCount) == 1
    }

    #if !os(watchOS)
    func testConfigureWithCustomEntitlementComputationFatalErrorIfNoAppUserID() throws {
        expect {
            _ = Purchases(apiKey: "",
                          appUserID: nil,
                          userDefaults: .emptyNewUserDefaults(),
                          observerMode: false,
                          responseVerificationMode: .default,
                          dangerousSettings: .init(customEntitlementComputation: true),
                          showStoreMessagesAutomatically: true,
                          preferredLocale: nil,
                          deviceIdentifierCollectionMode: .automatic,
                          currentConfiguration: nil)
        }.to(throwAssertion())
    }

    func testConfigureWithCustomEntitlementComputationNoFatalErrorIfAppUserIDPassedIn() throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: true)
        expect {
            self.setupPurchases()
        }.toNot(throwAssertion())
    }
    #endif

    func testConfigureWithCustomEntitlementComputationLogsInformationMessage() throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: true)
        self.setupPurchases()

        self.logger.verifyMessageWasLogged(Strings.configure.custom_entitlements_computation_enabled, level: .info)
    }

    func testConfigureWithoutCustomEntitlementComputationDoesntLogInformationMessage() throws {
        self.setupPurchases()

        self.logger.verifyMessageWasNotLogged(Strings.configure.custom_entitlements_computation_enabled)
    }

    func testConfigureWithCustomEntitlementComputationDisablesLogOut() async throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: true)
        self.setupPurchases()

        var receivedCustomerInfo: CustomerInfo?
        var receivedError: PublicError?
        var completionCalled = false

        self.purchases.logOut { customerInfo, error in
            completionCalled = true
            receivedCustomerInfo = customerInfo
            receivedError = error
        }

        await expect(completionCalled).toEventually(beTrue())
        expect(receivedCustomerInfo).to(beNil())
        let unwrappedError = try XCTUnwrap(receivedError)
        expect(unwrappedError).to(matchError(ErrorUtils.featureNotAvailableInCustomEntitlementsComputationModeError()))
    }

    func testConfigureWithCustomEntitlementComputationDisablesAutomaticCacheUpdateForCustomerInfo() async throws {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         customEntitlementsComputation: true)
        self.systemInfo.stubbedIsApplicationBackgrounded = false

        self.setupPurchases()

        await expect(self.backend.getCustomerInfoCallCount).toEventually(equal(0))
    }

    // MARK: - UserDefaults

    func testCustomUserDefaultsIsUsed() {
        expect(Self.create(userDefaults: Self.customUserDefaults).configuredUserDefaults) === Self.customUserDefaults
    }

    func testDefaultUserDefaultsIsUsedByDefault() {
        expect(Self.create(userDefaults: nil).configuredUserDefaults) === UserDefaults.computeDefault()
    }

    private static func create(userDefaults: UserDefaults?) -> Purchases {
        var configurationBuilder: Configuration.Builder = .init(withAPIKey: "")

        if let userDefaults = userDefaults {
            configurationBuilder = configurationBuilder.with(userDefaults: userDefaults)
        }

        return Purchases.configure(with: configurationBuilder.build())
    }

    private static let customUserDefaults: UserDefaults = .init(suiteName: "com.revenuecat.testing_user_defaults")!

    // MARK: - OfflineCustomerInfoCreator

    func testPurchasesAreCompletedByMyAppDoesNotCreateOfflineCustomerInfoCreator() {
        expect(Self.create(purchasesAreCompletedBy: .myApp).offlineCustomerInfoEnabled) == false
    }

    func testOlderVersionsDoNoCreateOfflineCustomerInfo() throws {
        if #available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *) {
            throw XCTSkip("Test for older versions")
        }

        expect(Self.create(purchasesAreCompletedBy: .revenueCat).offlineCustomerInfoEnabled) == false
    }

    func testOfflineCustomerInfoEnabled() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        expect(Self.create(purchasesAreCompletedBy: .revenueCat).offlineCustomerInfoEnabled) == true
    }

    func testOfflineCustomerInfoDisabledForCustomEntitlementsComputation() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        expect(
            Self.create(
                purchasesAreCompletedBy: .revenueCat,
                dangerousSettings: .init(customEntitlementComputation: true),
                appUserID: "MockUserID"
            ).offlineCustomerInfoEnabled
        ) == false
    }

    // MARK: StoreKit2PurchaseIntentListener Configuration Tests
    func testDoesntSetPurchasesOrchestratorStoreKit2PurchaseIntentListenerIfSK1IsEnabled() {
        self.systemInfo = MockSystemInfo(finishTransactions: false,
                                         storeKitVersion: .storeKit1)

        self.setupPurchases()

        expect(self.purchasesOrchestrator._storeKit2PurchaseIntentListener).to(beNil())
    }

    func testSetsPurchasesOrchestratorStoreKit2PurchaseIntentListenerIfSK2IsEnabled() async {
        self.systemInfo = MockSystemInfo(finishTransactions: false,
                                         storeKitVersion: .storeKit2)

        self.setupPurchases()

        #if os(watchOS) || os(tvOS) || os(visionOS)
        expect(self.purchasesOrchestrator._storeKit2PurchaseIntentListener).to(beNil())
        #else
        if #available(iOS 16.4, macOS 14.4, *) {
            await expect(self.purchasesOrchestrator._storeKit2PurchaseIntentListener).toEventuallyNot(beNil())
        } else {
            expect(self.purchasesOrchestrator._storeKit2PurchaseIntentListener).to(beNil())
        }
        #endif
    }

    func testNoCustomerInfoFetchInUIPreviewModeOnDidBecomeActive() async {
        self.systemInfo = MockSystemInfo(finishTransactions: true,
                                         uiPreviewMode: true,
                                         storeKitVersion: self.storeKitVersion,
                                         clock: self.clock)
        self.setupPurchases()

        self.deviceCache.stubbedIsCustomerInfoCacheStale = true

        self.notificationCenter.fireNotifications()
        await expect(self.backend.getCustomerInfoCallCount).toAlways(equal(0))
    }

  private static func create(
      purchasesAreCompletedBy: PurchasesAreCompletedBy,
      dangerousSettings: DangerousSettings = .init(),
      appUserID: String? = nil
  ) -> Purchases {
        return Purchases.configure(
            with: .init(withAPIKey: "")
                .with(purchasesAreCompletedBy: purchasesAreCompletedBy, storeKitVersion: .storeKit1)
                .with(dangerousSettings: dangerousSettings)
                .with(appUserID: appUserID)
        )
    }

    // MARK: - Configuration deduplication

    func testConfigureTwiceWithSameConfigurationReusesInstanceAndLogsDedupMessage() {
        let configuration = Self.dedupConfiguration()

        let first = Purchases.configure(with: configuration)
        let second = Purchases.configure(with: configuration)

        expect(first) === second
        expect(Purchases.shared) === first
        self.logger.verifyMessageWasLogged(
            Strings.configure.instance_already_exists_with_same_config,
            level: .info
        )
    }

    func testConfigureTwiceWithSameConfigurationDoesNotLogReplacementWarning() {
        let configuration = Self.dedupConfiguration()

        _ = Purchases.configure(with: configuration)
        _ = Purchases.configure(with: configuration)

        self.logger.verifyMessageWasNotLogged(Strings.configure.purchase_instance_already_set)
    }

    func testConfigureTwiceWithEqualButDistinctConfigurationsReturnsSameInstance() {
        // Two `Configuration` instances built from identical builders should still
        // dedupe — the check is by equality, not by object identity.
        let first = Purchases.configure(with: Self.dedupConfiguration())
        let second = Purchases.configure(with: Self.dedupConfiguration())

        expect(first) === second
    }

    func testConfigureTwiceWithSameNilUserDefaultsReturnsSameInstance() {
        let first = Purchases.configure(with: Self.dedupConfiguration(userDefaults: nil))
        let second = Purchases.configure(with: Self.dedupConfiguration(userDefaults: nil))

        expect(first) === second
    }

    func testConfigureTwiceWithSameUserDefaultsReferenceReturnsSameInstance() {
        let shared = UserDefaults(suiteName: "rc_dedup_test_shared")!
        defer { shared.removePersistentDomain(forName: "rc_dedup_test_shared") }

        let first = Purchases.configure(with: Self.dedupConfiguration(userDefaults: shared))
        let second = Purchases.configure(with: Self.dedupConfiguration(userDefaults: shared))

        expect(first) === second
    }

    /// Asserts the dedup short-circuit correctly differentiates configurations without
    /// going through the public `Purchases.configure(with:)` API, because triggering the
    /// historical "different configuration" precondition in test builds would otherwise
    /// crash. The configuration mismatch path is still exercised end-to-end in
    /// `Configuration` equality tests + the `setDefaultInstance` behavior below.
    func testSetDefaultInstanceDedupingAgainstDifferentConfigurationDoesNotReuseExistingInstance() {
        let first = Purchases.configure(with: Self.dedupConfiguration())
        let different = Self.dedupConfiguration(apiKey: "different_key")

        // We can't safely re-enter `Purchases.configure(with:)` here in DEBUG tests because
        // a different configuration would fire the historical precondition. Instead, check
        // the dedup decision directly via the `Configuration` equality the short-circuit
        // relies on.
        expect(first.currentConfiguration) != different
        expect(first.currentConfiguration?.apiKey) != different.apiKey
    }

    func testSetDefaultInstanceDedupingAgainstSameConfigurationReusesExistingInstance() {
        let configuration = Self.dedupConfiguration()
        let first = Purchases.configure(with: configuration)

        // Equivalent assertion for the same-config path: the stored `currentConfiguration`
        // is equal to the configuration we just used, which is exactly the condition the
        // short-circuit inside `setDefaultInstance(_:dedupingAgainst:)` checks.
        expect(first.currentConfiguration) == configuration
    }

    private static func dedupConfiguration(
        apiKey: String = "test_dedup_api_key",
        userDefaults: UserDefaults? = .standard
    ) -> Configuration {
        var builder = Configuration.Builder(withAPIKey: apiKey)
            .with(appUserID: "test_user")
        if let userDefaults {
            builder = builder.with(userDefaults: userDefaults)
        }
        return builder.build()
    }

    private func installMockCustomerInfoManager() -> MockCustomerInfoManager {
        let manager = MockCustomerInfoManager(
            offlineEntitlementsManager: self.mockOfflineEntitlementsManager,
            operationDispatcher: self.mockOperationDispatcher,
            deviceCache: self.deviceCache,
            backend: self.backend,
            transactionFetcher: self.mockTransactionFetcher,
            transactionPoster: MockTransactionPoster(),
            systemInfo: self.systemInfo
        )
        manager.currentUserProvider = self.identityManager
        self.customerInfoManager = manager
        return manager
    }

}

private extension UserDefaults {

    static func emptyNewUserDefaults() -> Self {
        return .init(suiteName: UUID().uuidString)!
    }

}

private final class DelayedFlushDispatcher: OperationDispatcher, @unchecked Sendable {

    let delayedFlush = Atomic<(@Sendable () -> Void)?>(nil)

    override func dispatchOnWorkerThread(jitterableDelay delay: JitterableDelay,
                                         block: @escaping @Sendable () -> Void) {
        if delay == .long {
            self.delayedFlush.set(block)
        } else {
            super.dispatchOnWorkerThread(jitterableDelay: delay, block: block)
        }
    }

}
