//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PresentationContextModifierTests.swift
//
//  Created by Antonio Pallares.

import Nimble
@testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)
import UIKit

@available(iOS 15.0, *)
@MainActor
final class PresentationContextModifierTests: TestCase {

    func testPresentationContextModifierConfirmsModalDismissalAfterCoverAndReveal() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        var dismissals = 0
        weak var observedWindow: UIWindow?
        let content = Color.clear.modifier(PresentationContextModifier(
            onWindowChange: { window, _ in observedWindow = window },
            onDismiss: { dismissals += 1 }
        ))
        let presented = UIHostingController(rootView: content)
        presented.modalPresentationStyle = .fullScreen
        await host.present(presented, animated: false)
        await expect(observedWindow).toEventually(beIdenticalTo(window))

        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        await presented.present(cover, animated: false)
        await expect(observedWindow).toEventually(beNil())
        XCTAssertEqual(dismissals, 0)

        await cover.dismiss(animated: false)
        await expect(observedWindow).toEventually(beIdenticalTo(window))
        XCTAssertEqual(dismissals, 0)

        await host.dismiss(animated: true)
        await expect(dismissals).toEventually(equal(1))
    }

    func testPresentationContextModifierConfirmsRemovalFromViewTree() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        weak var observedWindow: UIWindow?
        var dismissals = 0
        let host = UIHostingController(rootView: AnyView(Color.clear.modifier(PresentationContextModifier(
            onWindowChange: { window, _ in observedWindow = window },
            onDismiss: { dismissals += 1 }
        ))))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        await expect(observedWindow).toEventually(beIdenticalTo(window))
        XCTAssertEqual(dismissals, 0)

        host.rootView = AnyView(Color.clear)
        await expect(dismissals).toEventually(equal(1))
        XCTAssertTrue(window.rootViewController === host)
    }

}
#endif
