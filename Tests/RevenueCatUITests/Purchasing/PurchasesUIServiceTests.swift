//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesUIServiceTests.swift
//

import Nimble
@_spi(Internal) @testable import RevenueCat
@testable import RevenueCatUI
import XCTest

class PurchasesUIServiceTests: TestCase {

    override func setUp() {
        super.setUp()

        Purchases.clearSingleton()
        PurchasesUIService.resetForTests()
    }

    override func tearDown() {
        Purchases.clearSingleton()
        PurchasesUIService.resetForTests()

        super.tearDown()
    }

    func testServiceConformsAndIsDiscoverable() {
        // swiftlint:disable:next force_unwrapping
        let service: AnyClass? = NSClassFromString(PurchasesConfiguredNotifier.serviceClassNames.first!)

        expect(service).toNot(beNil())
        expect(service as? PurchasesPostConfigurationStep.Type).toNot(beNil())
    }

    func testConfigurePingsRevenueCatUIOnce() {
        _ = Purchases.configure(withAPIKey: "test_purchases_ui_service")
        self.verifyPurchasesDidConfigureLogged(count: 1)

        // same config: dedup must not ping again
        _ = Purchases.configure(withAPIKey: "test_purchases_ui_service")
        self.verifyPurchasesDidConfigureLogged(count: 1)
    }

    func testActivateIfNeededPingsEvenWhenPurchasesIsNotConfigured() {
        // Keep-alive must actually run: a no-op would be stripped, and UI may
        // load before ``Purchases/configure``.
        PurchasesUIService.activateIfNeeded()
        self.verifyPurchasesDidConfigureLogged(count: 1)
    }

    func testActivateIfNeededReplaysWhenPurchasesAlreadyConfigured() {
        _ = Purchases.configure(withAPIKey: "test_purchases_ui_service")
        self.verifyPurchasesDidConfigureLogged(count: 1)

        // Simulate RevenueCatUI loading after configuration: the class is now
        // present, but its once-only flag has not run yet.
        PurchasesUIService.resetForTests()
        self.logger.clearMessages()

        PurchasesUIService.activateIfNeeded()
        self.verifyPurchasesDidConfigureLogged(count: 1)
    }

    func testPaywallViewConfigurationActivateIfNeededWhenConfigured() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        _ = Purchases.configure(withAPIKey: "test_purchases_ui_service")
        PurchasesUIService.resetForTests()
        self.logger.clearMessages()

        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *) {
            _ = PaywallViewConfiguration(purchaseHandler: .default())
        }

        self.verifyPurchasesDidConfigureLogged(count: 1)
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @MainActor
    func testStandardCheckpointsDoNotCreateManagerInCustomEntitlementMode() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        if #available(iOS 15.0, *) {
            let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_purchases_ui_service")
                .with(appUserID: "custom-entitlement-user")
                .with(dangerousSettings: DangerousSettings(customEntitlementComputation: true))
                .build())
            XCTAssertFalse(purchases.remoteConfigEnabled)

            purchases.startStandardCheckpoints()

            let sentinel = NSObject()
            let storedManager = purchases.getOrCreateCheckpointsManager { () -> AnyObject in sentinel }
            XCTAssertTrue(storedManager === sentinel)
        }
    }
    #endif

    #if os(iOS)
    func testCustomerCenterViewActivateIfNeededWhenConfigured() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        _ = Purchases.configure(withAPIKey: "test_purchases_ui_service")
        PurchasesUIService.resetForTests()
        self.logger.clearMessages()

        if #available(iOS 15.0, *) {
            _ = CustomerCenterView()
        }

        self.verifyPurchasesDidConfigureLogged(count: 1)
    }
    #endif

}

private extension PurchasesUIServiceTests {

    func verifyPurchasesDidConfigureLogged(count: Int) {
        if count == 0 {
            self.logger.verifyMessageWasNotLogged(
                Strings.purchases_did_configure,
                allowNoMessages: true
            )
        } else {
            self.logger.verifyMessageWasLogged(
                Strings.purchases_did_configure,
                level: .debug,
                expectedCount: count
            )
        }
    }

}
