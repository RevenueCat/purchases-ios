//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPresenterPaywallEventTests.swift
//
//  Created by Antonio Pallares.

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)
import UIKit

/// Presents a checkpoint's paywall from a real UIKit host, so dismissal is driven by UIKit.
@available(iOS 15.0, *)
@MainActor
final class WorkflowPresenterPaywallEventTests: TestCase, WorkflowPresenterTestFixtures {

    func testCheckpointFlowPaywallEventsPrecedeCompletion() async throws {
        try await self.assertCheckpointPaywallEvents(usesFlow: true)
    }

    func testCheckpointDefaultPaywallEventsPrecedeCompletion() async throws {
        try await self.assertCheckpointPaywallEvents(usesFlow: false)
    }

    func testFullscreenCheckpointFlowPreservesPresenter() async throws {
        try await self.assertCheckpointPaywallEvents(usesFlow: true, presentationMode: .modalFullScreen)
    }

    func testFullscreenCheckpointDefaultPaywallPreservesPresenter() async throws {
        try await self.assertCheckpointPaywallEvents(usesFlow: false, presentationMode: .modalFullScreen)
    }

    func testFullscreenCheckpointPreservesInitiallyHiddenAccessibility() async throws {
        try await self.assertCheckpointPaywallEvents(
            usesFlow: true,
            presentationMode: .modalFullScreen,
            presenterAccessibilityInitiallyHidden: true
        )
    }

    func testFullscreenBackdropUsesOnlyOpaqueWindowColors() async throws {
        for color in [UIColor.green, .clear, .red.withAlphaComponent(0.5)] {
            try await self.assertCheckpointPaywallEvents(
                usesFlow: true,
                presentationMode: .modalFullScreen,
                windowColor: color,
                expectedBackdrop: color == .green ? .green : .black
            )
        }
    }

    func testFullscreenBackdropReevaluatesDynamicWindowOpacity() async throws {
        let color = UIColor { $0.userInterfaceStyle == .dark ? .clear : .blue }
        let expected = UIColor { $0.userInterfaceStyle == .dark ? .black : .blue }
        try await self.assertCheckpointPaywallEvents(
            usesFlow: false,
            presentationMode: .modalFullScreen,
            windowColor: color,
            expectedBackdrop: expected
        )
    }

    private func assertCheckpointPaywallEvents(
        usesFlow: Bool,
        presentationMode: FlowPresentationMode = .modalSheet,
        presenterAccessibilityInitiallyHidden: Bool = false,
        windowColor: UIColor? = nil,
        expectedBackdrop: UIColor = .black
    ) async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.backgroundColor = windowColor
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.accessibilityElementsHidden = presenterAccessibilityInitiallyHidden
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKeyAndVisible()
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkpoint_paywall_listener")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let fixture = try Self.renderablePresentation(customVariables: [:], tracksPaywall: true).workflow
        let screen = try XCTUnwrap(fixture.workflow.screens["screen-id"])
        let offering = makeRestoreOffering().withPaywallComponents(
            WorkflowScreenMapper.toPaywallComponents(screen: screen, uiConfig: fixture.uiConfig)
        )
        let customer = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
        var resolverTraceID: String?
        let _: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(appUserIDProvider: { "test-user" }, resolveCheckpoint: { identifier, params in
                guard identifier == "onboarding" else { return .noAction(.noMatch) }
                resolverTraceID = params.traceID
                if usesFlow {
                    return .matchedWorkflow(.init(
                        workflow: fixture.workflow,
                        uiConfig: fixture.uiConfig,
                        offerings: fixture.offerings,
                        traceId: params.traceID
                    ))
                }
                return .matchedOffering(offering, traceID: params.traceID, onPresented: nil)
            }, customerInfoProvider: { customer }, customerInfoSynchronizer: { customer })
        }
        let ended = self.expectation(description: "Checkpoint invocation ended")
        let listener = CheckpointFlowRecorder()
        purchases.addCheckpointListener(listener)

        purchases.checkpoint(
            "Onboarding",
            customVariables: ["source": "test"],
            presentationMode: presentationMode,
            errorDialogFactory: nil,
            onInvocationEnd: {
                XCTAssertEqual(host.view.accessibilityElementsHidden, presenterAccessibilityInitiallyHidden)
                listener.events.append("end")
                ended.fulfill()
            },
            { _ in listener.events.append("passed") }
        )
        await expect((host.presentedViewController as? PaywallViewController)?.displayedOffering?.identifier)
            .toEventually(equal(offering.identifier), timeout: .seconds(3))
        let presentedPaywall = try XCTUnwrap(host.presentedViewController as? PaywallViewController)
        let isFullScreen = presentationMode == .modalFullScreen
        XCTAssertEqual(presentedPaywall.modalPresentationStyle, isFullScreen ? .overFullScreen : .pageSheet)
        XCTAssertEqual(presentedPaywall.modalPresentationCapturesStatusBarAppearance, isFullScreen)
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            XCTAssertEqual(presentedPaywall.view.backgroundColor?.resolvedColor(with: traits),
                           isFullScreen ? expectedBackdrop.resolvedColor(with: traits) : nil)
        }
        XCTAssertEqual(host.view.accessibilityElementsHidden, isFullScreen || presenterAccessibilityInitiallyHidden)
        if isFullScreen {
            XCTAssertTrue(host.view.window === window)
        }
        presentedPaywall.dismiss(animated: false)
        await self.fulfillment(of: [ended], timeout: 3)
        await expect(presentedPaywall.displayedOffering).toEventually(beNil())

        let sourceTypes = listener.flowEvents.compactMap { $0.property(for: FlowEvent.Keys.eventType) }
        XCTAssertFalse(sourceTypes.contains(FlowEvent.EventTypes.paywallImpression))
        XCTAssertEqual(Array(listener.events.prefix(2)), ["hit", "resolved"])
        XCTAssertEqual(Array(listener.events.suffix(3)), ["completed", "passed", "end"])
        let closes = listener.flowEvents.filter { $0.type == .flowClosed }
        XCTAssertEqual(closes.map(\.scope), usesFlow ? [.flow, .paywall] : [.paywall])
        let paywallEvents = closes.filter { $0.scope == .paywall }
        XCTAssertEqual(paywallEvents.map { $0.property(for: FlowEvent.Keys.eventType) },
                       [FlowEvent.EventTypes.paywallClose])
        let traceID = try XCTUnwrap(resolverTraceID)
        XCTAssertEqual(listener.traceID, traceID)
        for event in paywallEvents {
            XCTAssertEqual(event.checkpoint.traceID, traceID)
            XCTAssertEqual(event.checkpoint.identifier, "Onboarding")
            XCTAssertEqual(event.checkpoint.customVariables, ["source": "test"])
            XCTAssertEqual(event.flowIdentifier, usesFlow ? "workflow-id" : nil)
            XCTAssertEqual(event.stepIdentifier, usesFlow ? "step-id" : nil)
            XCTAssertEqual(event.property(for: FlowEvent.Keys.offeringId), offering.identifier)
            XCTAssertNil(event.property(for: FlowEvent.Keys.traceId))
            let sourceTimestamp = try XCTUnwrap(event.property(for: FlowEvent.Keys.timestamp))
            XCTAssertEqual(event.timestamp, Date(timeIntervalSince1970: TimeInterval(sourceTimestamp) / 1000))
        }
    }

}

@available(iOS 15.0, *)
@MainActor
private final class CheckpointFlowRecorder: CheckpointListener {

    var events: [String] = []
    var traceID: String?
    var flowEvents: [CheckpointListenerEvent.FlowEvent] = []
    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit) {
        self.events.append("hit")
        self.traceID = event.checkpoint.traceID
    }

    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved) {
        self.events.append("resolved")
    }

    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent) {
        self.flowEvents.append(event)
        self.events.append(event.type.rawValue)
    }

    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted) {
        self.events.append("completed")
    }

}

#endif
