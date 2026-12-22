//
//  ConfigurationAPI.swift
//  SwiftAPITester
//
//  Created by Joshua Liebowitz on 5/6/22.
//

import Foundation
@_spi(Experimental) @_spi(Internal) import RevenueCat

func checkConfigurationAPI() {
    let builder = Configuration
        .builder(withAPIKey: "")
        .with(apiKey: "")
        .with(appUserID: nil)
        .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
        .with(userDefaults: UserDefaults.standard)
        .with(dangerousSettings: DangerousSettings())
        .with(dangerousSettings: DangerousSettings(autoSyncPurchases: true))
        .with(networkTimeout: 1)
        .with(storeKit1Timeout: 1)
        .with(platformInfo: Purchases.PlatformInfo(flavor: "", version: ""))
        .with(platformInfo: Purchases.PlatformInfo(flavor: "", version: "", additionalHeaders: [:]))
        .with(storeKitVersion: .default)
        .with(introEligibilityWarmupPriority: .userInitiated)
        .with(entitlementVerificationMode: .informational)
        .with(deviceIdentifierCollectionMode: .automatic)
        .with(deviceIdentifierCollectionMode: .functional)
        .with(deviceIdentifierCollectionMode: .manualOnly)
        .with(authenticationConfiguration: AuthenticationConfiguration())
        .with(preferredUILocaleOverride: "de_DE")
        .with(preferredUILocaleOverride: nil)
        .with(useExternalPurchaseCustomLinks: true)
        .with(useExternalPurchaseCustomLinks: true, enableExternalPurchasesInSimulator: false)


    let _: Configuration = builder.build()

    if #available(iOS 13.0, macOS 10.15, tvOS 13.0, watchOS 6.2, *) {
        let _: Configuration = builder
            .with(entitlementVerificationMode: .informational)
            .build()
    }

    if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
        let _: Configuration = builder
            .with(diagnosticsEnabled: true)
            .with(adTrackingEnabled: false)
            .build()
    }
}

@available(*, deprecated)
func checkDeprecatedConfiguration(_ builder: Configuration.Builder) {
    _ = builder
        .with(usesStoreKit2IfAvailable: false)
        .with(automaticDeviceIdentifierCollectionEnabled: true)
        .with(appUserID: "")
        .with(iamEnabled: false)
        .with(iamEnabled: false, keychainAccessGroup: "access_group")
}
