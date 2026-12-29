//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ErrorDisplayTests.swift
//

import Nimble
import RevenueCat
@testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)

@available(iOS 15.0, *)
@MainActor
final class ErrorDisplayTests: TestCase {

    private static let turkishMessage = "Mağazayla ilgili bir sorun oluştu. Lütfen daha sonra tekrar deneyin."

    func testUsesEnvironmentLocaleByDefault() {
        let window = Self.host(
            Text("Paywall")
                .displayError(.constant(ErrorCode.storeProblemError as NSError))
                .environment(\.locale, Locale(identifier: "tr_TR"))
        )
        defer { Self.unhost(window) }

        expect(Self.alert(in: window)?.title).toEventually(equal(Self.turkishMessage))
    }

    func testLocaleOverrideTakesPrecedenceOverEnvironmentLocale() {
        let window = Self.host(
            Text("Paywall")
                .displayError(
                    .constant(ErrorCode.storeProblemError as NSError),
                    localeOverride: Locale(identifier: "tr_TR")
                )
                .environment(\.locale, Locale(identifier: "en_US"))
        )
        defer { Self.unhost(window) }

        expect(Self.alert(in: window)?.title).toEventually(equal(Self.turkishMessage))
        expect(Self.alert(in: window)?.actions.map(\.title)) == ["TAMAM"]
    }

    func testAsyncButtonDisplaysErrors() {
        let window = Self.host(Self.button(throwing: .storeProblemError))
        defer { Self.unhost(window) }

        expect(Self.alert(in: window)).toEventuallyNot(beNil())
    }

    func testAsyncButtonDoesNotDisplayPurchaseCancellation() {
        let window = Self.host(Self.button(throwing: .purchaseCancelledError))
        defer { Self.unhost(window) }

        expect(Self.alert(in: window)).toAlways(beNil())
    }

    private static func button(throwing error: ErrorCode) -> some View {
        return AsyncButton {
            throw error
        } label: {
            Text("Purchase")
        }
        .buttonStyle(TriggerOnAppearButtonStyle())
    }

    private static func alert(in window: UIWindow) -> UIAlertController? {
        return window.rootViewController?.presentedViewController as? UIAlertController
    }

    private static func host<Content: View>(_ content: Content) -> UIWindow {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIHostingController(rootView: content)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return window
    }

    private static func unhost(_ window: UIWindow) {
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

}

@available(iOS 15.0, *)
private struct TriggerOnAppearButtonStyle: PrimitiveButtonStyle {

    func makeBody(configuration: PrimitiveButtonStyleConfiguration) -> some View {
        configuration.label.onAppear { configuration.trigger() }
    }

}

#endif
