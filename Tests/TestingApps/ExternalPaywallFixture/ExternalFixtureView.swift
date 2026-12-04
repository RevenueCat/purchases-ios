//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ExternalFixtureView.swift

import SwiftUI
@_spi(Internal) import RevenueCat
@_spi(Internal) import RevenueCatUI

/// Renders the paywall a caller hands over through `PAYWALL_REQUEST`, and nothing else, through the
/// same injected-workflow path the RevenueCat dashboard app uses for its previews. Screenshots and
/// taps happen outside the app, so all it does besides rendering is say when it is ready.
struct ExternalFixtureView: View {

    static let readyIdentifier = "snapshot-ready"
    static let failedIdentifier = "snapshot-failed"
    /// A driver outside the app cannot read the accessibility tree without a UI test, so the app
    /// also writes its state here, in its own temporary folder: `ready` with the App Store
    /// storefront the SDK sees (it formats prices for that country), or `failed` with the reason.
    static let statusFileName = "snapshot-status.json"

    private enum LoadState {
        case loading
        case loaded(ExternalFixtureRequest, WorkflowContext)
        case failed(String)
    }

    @State private var state: LoadState = .loading
    @State private var paywallAppeared = false

    var body: some View {
        switch self.state {
        case .loading:
            ProgressView()
                .task { await self.load() }
        case let .loaded(request, context):
            PaywallView(
                workflowContext: context,
                introEligibility: request.introEligibility,
                performPurchase: { package in
                    NSLog("ExternalPaywallFixture: purchase of \(package.identifier) stubbed")
                    return (userCancelled: true, error: nil)
                },
                performRestore: {
                    NSLog("ExternalPaywallFixture: restore stubbed")
                    return (success: false, error: nil)
                }
            )
            .customPaywallVariables(request.customVariables)
            .preferredColorScheme(request.options.darkMode ? .dark : .light)
            .onAppear {
                self.paywallAppeared = true
                Self.writeStatus(["status": "ready", "storefront": Purchases.shared.storeFrontCountryCode ?? ""])
            }
            .overlay(alignment: .topLeading) {
                if self.paywallAppeared {
                    // A point-sized marker: present in the accessibility tree, invisible in screenshots.
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityLabel(Self.readyIdentifier)
                        .accessibilityIdentifier(Self.readyIdentifier)
                }
            }
        case let .failed(reason):
            Text(reason)
                .padding()
                .accessibilityIdentifier(Self.failedIdentifier)
                .onAppear { Self.writeStatus(["status": "failed", "reason": reason]) }
        }
    }

    private static func writeStatus(_ status: [String: String]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.statusFileName)
        guard let data = try? JSONSerialization.data(withJSONObject: status) else { return }
        try? data.write(to: url, options: .atomic)
        NSLog("ExternalPaywallFixture: \(status)")
    }

    private func load() async {
        guard let location = ProcessInfo.processInfo.environment["PAYWALL_REQUEST"] else {
            self.state = .failed("PAYWALL_REQUEST is not set")
            return
        }
        do {
            let request = try await ExternalFixtureRequest.load(from: location)
            // RevenueCatUI picks the paywall language from the SDK's preferred locales, so the
            // override is what a device set to this language looks like to it.
            Purchases.shared.overridePreferredUILocale(request.options.locale)
            await request.installFonts()
            self.state = .loaded(request, try request.makeContext())
        } catch {
            self.state = .failed("\(error.localizedDescription)")
        }
    }

}
