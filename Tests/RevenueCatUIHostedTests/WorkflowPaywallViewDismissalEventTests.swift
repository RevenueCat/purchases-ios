//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallViewDismissalEventTests.swift
//
//  Created by Antonio Pallares.

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)
import UIKit

/// Presents a workflow paywall from a real UIKit host, so dismissal is driven by UIKit.
@available(iOS 15.0, *)
final class WorkflowPaywallViewDismissalEventTests: TestCase, WorkflowPaywallTestFixtures {

    @MainActor
    func testProgrammaticDismissalDeliversPaywallCloseBeforeResult() async throws {
        try await self.assertProgrammaticDismissalDeliversCloseEvents(
            screenType: "paywall",
            readyEvent: FlowEvent.EventTypes.paywallImpression,
            expectedCloseEvents: [FlowEvent.EventTypes.paywallClose, FlowEvent.EventTypes.flowClose]
        )
    }

    @MainActor
    func testProgrammaticDismissalDeliversFlowCloseBeforeResultOnNonPaywallStep() async throws {
        try await self.assertProgrammaticDismissalDeliversCloseEvents(
            screenType: "onboarding",
            readyEvent: FlowEvent.EventTypes.flowStepStarted,
            expectedCloseEvents: [FlowEvent.EventTypes.flowClose]
        )
    }

    @MainActor
    private func assertProgrammaticDismissalDeliversCloseEvents(
        screenType: String,
        readyEvent: String,
        expectedCloseEvents: [String]
    ) async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let fixture = try Self.makeContext(
            singleStepFallbackId: nil,
            initialStepJSON: """
            "step_initial": {
                "id": "step_initial",
                "type": "screen",
                "screen_id": "screen_initial",
                "metadata": { "screen_type": ["\(screenType)"] }
            },
            """
        )
        let context = try WorkflowPreview.makeContext(
            workflow: fixture.workflow,
            offerings: [fixture.initialOffering],
            uiConfig: fixture.uiConfig
        )
        let controller = PaywallViewController(
            workflowContext: context,
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: .mock()
        )
        controller.disableExitOffers()
        let ready = self.expectation(description: readyEvent)
        let result = self.expectation(description: "Dismissal result")
        let delegate = FlowDismissalRecordingDelegate(readyEvent: readyEvent, ready: ready, result: result)
        controller.delegate = delegate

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

        let presented = self.expectation(description: "Paywall is presented")
        host.present(controller, animated: false) { presented.fulfill() }
        await self.fulfillment(of: [presented, ready], timeout: 3)

        host.dismiss(animated: false)

        await self.fulfillment(of: [result], timeout: 3)
        XCTAssertEqual(delegate.closeEvents.sorted(), expectedCloseEvents.sorted())
    }

}

@available(iOS 15.0, *)
@MainActor
private final class FlowDismissalRecordingDelegate: NSObject, PaywallViewControllerDelegate {

    private let readyEvent: String
    private let ready: XCTestExpectation
    private let result: XCTestExpectation
    private(set) var closeEvents: [String] = []

    init(readyEvent: String, ready: XCTestExpectation, result: XCTestExpectation) {
        self.readyEvent = readyEvent
        self.ready = ready
        self.result = result
    }

    nonisolated func paywallViewController(_ controller: PaywallViewController, didTrackFlowEvent event: FlowEvent) {
        MainActor.assumeIsolated {
            switch event.property(for: FlowEvent.Keys.eventType) {
            case self.readyEvent:
                self.ready.fulfill()
            case FlowEvent.EventTypes.paywallClose, FlowEvent.EventTypes.flowClose:
                if let type = event.property(for: FlowEvent.Keys.eventType) {
                    self.closeEvents.append(type)
                }
            default:
                break
            }
        }
    }

    nonisolated func paywallViewControllerWasDismissed(_ controller: PaywallViewController) {
        MainActor.assumeIsolated {
            // Model a hybrid presentation releasing its callback route before resolving the result.
            controller.delegate = nil
            self.result.fulfill()
        }
    }

}

#endif
