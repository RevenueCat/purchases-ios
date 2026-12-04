//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ExternalPaywallFixtureApp.swift

import SwiftUI
@_spi(Internal) import RevenueCat

@main
struct ExternalPaywallFixtureApp: App {

    init() {
        let configuration = Configuration.builder(withAPIKey: "appl_paywallFixtures")
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true))
            .with(purchasesAreCompletedBy: .myApp, storeKitVersion: .storeKit2)
        Purchases.configure(with: configuration)
    }

    var body: some Scene {
        WindowGroup {
            ExternalFixtureView()
        }
    }

}
