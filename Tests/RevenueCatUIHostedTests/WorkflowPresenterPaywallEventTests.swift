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

    func testReusedPaywallViewControllerIgnoresLateSwiftUIDismissal() async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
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

        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_reused_paywall_controller")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let recorder = CheckpointHitRecorder()
        purchases.eventsListener = recorder
        var closeCount: Int {
            recorder.hits.filter { $0.identifier == "$paywall_closed" && $0.checkpointType == "standard" }.count
        }

        let offering = TestData.offeringWithMultiPackagePaywall
        let controller = PaywallViewController(offering: offering)
        controller.modalPresentationStyle = .fullScreen
        let bridge = controller.presentationBridgeForTesting
        let deliverLateSwiftUIDismissal = {
            // SwiftUI can render again and register A’s disappearing view with B’s ID.
            bridge.stageSwiftUIWorkflowDismissal(for: bridge.workflowPresentationID) { _ in
                XCTFail("The delayed SwiftUI callback must not stage a UIKit dismissal")
            }
        }
        var previousPresentationID: UUID?
        for expectedCount in 1...2 {
            await host.present(controller, animated: false)
            await expect(controller.displayedOffering?.identifier).toEventually(equal(offering.identifier))
            let cover = UIViewController()
            cover.modalPresentationStyle = .fullScreen
            await controller.present(cover, animated: false)
            await expect(controller.displayedOffering).toEventually(beNil())
            await cover.dismiss(animated: false)
            await expect(controller.displayedOffering?.identifier).toEventually(equal(offering.identifier))
            await expect(closeCount).toNever(beGreaterThan(expectedCount - 1), until: .milliseconds(200))
            if let previousPresentationID {
                XCTAssertNotEqual(bridge.workflowPresentationID, previousPresentationID)
                deliverLateSwiftUIDismissal()
            }
            previousPresentationID = bridge.workflowPresentationID

            await controller.dismiss(animated: false)
            await expect(closeCount).toEventually(equal(expectedCount))
            await expect(closeCount).toNever(beGreaterThan(expectedCount), until: .milliseconds(200))
        }
        XCTAssertEqual(closeCount, 2)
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

    func testFullscreenCheckpointFlowHidesTheScreenBehindAnExistingSheet() async throws {
        try await self.assertCheckpointPaywallEvents(
            usesFlow: true,
            presentationMode: .modalFullScreen,
            presentsOverSheet: true
        )
    }

    func testFullscreenCheckpointDefaultPaywallPreservesHiddenAccessibilityBehindASheet() async throws {
        try await self.assertCheckpointPaywallEvents(
            usesFlow: false,
            presentationMode: .modalFullScreen,
            presenterAccessibilityInitiallyHidden: true,
            presentsOverSheet: true
        )
    }

    private func assertCheckpointPaywallEvents(
        usesFlow: Bool,
        presentationMode: FlowPresentationMode = .modalSheet,
        presenterAccessibilityInitiallyHidden: Bool = false,
        windowColor: UIColor? = nil,
        expectedBackdrop: UIColor = .black,
        presentsOverSheet: Bool = false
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
        let sheet = presentsOverSheet ? UIViewController() : nil
        let checkpointPresenter = sheet ?? host

        var resolverTraceID: String?
        var dismissalTraces: [String] = []
        var dismissalIdentifiers: [String] = []
        let closeHits = self.expectation(description: "Standard dismissal hits")
        closeHits.expectedFulfillmentCount = usesFlow ? 2 : 1
        closeHits.assertForOverFulfill = true
        let _: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                               resolveCheckpoint: { identifier, params in
                if identifier == "$flow_closed" || identifier == "$paywall_closed" {
                    XCTAssertNil(checkpointPresenter.presentedViewController)
                    XCTAssertTrue(params.presentationContext?.windowScene === scene)
                    dismissalTraces.append(params.traceID)
                    dismissalIdentifiers.append(identifier)
                    closeHits.fulfill()
                    return .noAction(.noMatch)
                }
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

        if let sheet {
            sheet.modalPresentationStyle = .pageSheet
            sheet.sheetPresentationController?.detents = [.medium()]
            await withCheckedContinuation { continuation in
                host.present(sheet, animated: false) { continuation.resume() }
            }
        }

        purchases.checkpoint(
            "Onboarding",
            customVariables: ["source": "test"],
            presentationMode: presentationMode,
            errorDialogFactory: nil,
            onInvocationEnd: {
                XCTAssertEqual(host.view.accessibilityElementsHidden, presenterAccessibilityInitiallyHidden)
                if let sheet {
                    XCTAssertFalse(sheet.view.accessibilityElementsHidden)
                    XCTAssertTrue(host.presentedViewController === sheet)
                }
                listener.events.append("end")
                ended.fulfill()
            },
            { _ in listener.events.append("passed") }
        )
        await expect(
            (checkpointPresenter.presentedViewController as? PaywallViewController)?.displayedOffering?.identifier
        ).toEventually(equal(offering.identifier), timeout: .seconds(3))
        let presentedPaywall = try XCTUnwrap(checkpointPresenter.presentedViewController as? PaywallViewController)
        let isFullScreen = presentationMode == .modalFullScreen
        XCTAssertEqual(presentedPaywall.modalPresentationStyle, isFullScreen ? .overFullScreen : .pageSheet)
        XCTAssertEqual(presentedPaywall.modalPresentationCapturesStatusBarAppearance, isFullScreen)
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            XCTAssertEqual(presentedPaywall.view.backgroundColor?.resolvedColor(with: traits),
                           isFullScreen ? expectedBackdrop.resolvedColor(with: traits) : nil)
        }
        XCTAssertEqual(host.view.accessibilityElementsHidden, isFullScreen || presenterAccessibilityInitiallyHidden)
        if let sheet {
            XCTAssertEqual(sheet.view.accessibilityElementsHidden, isFullScreen)
            XCTAssertFalse(presentedPaywall.view.accessibilityElementsHidden)
        }
        if isFullScreen {
            XCTAssertTrue(host.view.window === window)
        }
        presentedPaywall.dismiss(animated: false)
        await self.fulfillment(of: [ended], timeout: 3)
        await expect(presentedPaywall.displayedOffering).toEventually(beNil())
        await self.fulfillment(of: [closeHits], timeout: 3)
        let expectedIdentifiers = usesFlow ? ["$flow_closed", "$paywall_closed"] : ["$paywall_closed"]
        XCTAssertEqual(dismissalIdentifiers.sorted(), expectedIdentifiers)
        XCTAssertEqual(Set(dismissalTraces).count, dismissalIdentifiers.count)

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
        XCTAssertFalse(dismissalTraces.contains(traceID))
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
