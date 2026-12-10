//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesUIServiceStrippedTests.swift
//

@_spi(Internal) import RevenueCat
import RevenueCatUI
import XCTest

/// Verifies `RCPurchasesUIService` survives Release dead-stripping / symbol stripping.
///
/// Run with the `RevenueCatUI-Stripped` scheme (Release). This target must not
/// mention `PurchasesUIService` by its Swift name: a Swift reference would keep
/// the class even if the ObjC keep-alive path failed, hiding the production bug.
///
/// `Purchases` looks the class up with `NSClassFromString("RCPurchasesUIService")`.
/// This test covers clients with reachable public RevenueCatUI entry points.
///
/// Release modules are built without `-enable-testing`, so this file uses public
/// / SPI APIs only — no `@testable import`.
final class PurchasesUIServiceStrippedTests: XCTestCase {

    @MainActor
    func testServiceSurvivesSymbolStrippingAndIsDiscoverable() async throws {
        try skipIfNoPublicKeepAlive()

        // Keep the entry points reachable at link time and call them after checking auto-start.
        defer { self.retainPublicRevenueCatUIEntryPoints() }

        // Must match `PurchasesConfiguredNotifier.serviceClassNames`.
        let className = "RCPurchasesUIService"
        let service = NSClassFromString(className)

        XCTAssertNotNil(
            service,
            "\(className) was stripped from the binary. Purchases.configure cannot notify RevenueCatUI."
        )
        XCTAssertNotNil(
            service as? PurchasesPostConfigurationStep.Type,
            "\(className) is present but does not conform to PurchasesPostConfigurationStep."
        )

        let purchases = Purchases.configure(
            with: Configuration.Builder(withAPIKey: "test_purchases_ui_service_stripped")
                .with(dangerousSettings: DangerousSettings(uiPreviewMode: true))
        )

        #if os(iOS) && !targetEnvironment(macCatalyst)
        // The post-configuration task replaces this sentinel with its CheckpointsManager.
        let before = purchases.getOrCreateCheckpointsManager { NSObject() }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        let after = purchases.getOrCreateCheckpointsManager { NSObject() }
        XCTAssertFalse(before === after, "Configuration must start Standard Checkpoints before the first UI call.")
        #else
        _ = purchases
        #endif

        XCTAssertNotNil(
            NSClassFromString(className) as? PurchasesPostConfigurationStep.Type,
            "\(className) must still be discoverable after Purchases.configure."
        )
    }

    /// Touches the same public types an app would. That keeps `RCPurchasesUIService`
    /// through `activateIfNeeded()` without naming the class in this test target.
    private func retainPublicRevenueCatUIEntryPoints() {
        #if os(tvOS)
        return
        #else
        if #available(iOS 15.0, macOS 12.0, watchOS 8.0, *) {
            _ = PaywallView()
            #if os(iOS)
            _ = CustomerCenterView()
            #endif
        }
        #endif
    }

    private func skipIfNoPublicKeepAlive() throws {
        #if os(tvOS)
        throw XCTSkip("RevenueCatUI has no public keep-alive for RCPurchasesUIService on tvOS.")
        #else
        if #available(iOS 15.0, macOS 12.0, watchOS 8.0, *) {
            return
        }
        throw XCTSkip("PaywallView requires iOS 15 / macOS 12 / watchOS 8.")
        #endif
    }

}
