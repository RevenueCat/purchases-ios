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
    func testPoppingHostedUIKitFlowRecordsFlowClosed() async throws {
        try await self.assertHostedUIKitFlowRecordsDismissal(usesExitOffer: false)
    }

    @MainActor
    func testHostedUIKitFlowRecordsFlowClosedAfterExitOfferDismissal() async throws {
        try await self.assertHostedUIKitFlowRecordsDismissal(usesExitOffer: true)
    }

    @MainActor
    private func assertHostedUIKitFlowRecordsDismissal(usesExitOffer: Bool) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let suiteName = "standard-uikit-flow-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_uikit_flow_closed")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))

        let root = UIViewController()
        let host = UINavigationController(rootViewController: root)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        let hit = self.expectation(description: "Dismissed UIKit Flow checkpoint hit")
        var hits = 0
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { identifier, params in
                    if identifier == "$flow_closed" {
                        hits += 1
                        XCTAssertNil(host.presentedViewController)
                        XCTAssertTrue(host.topViewController === root)
                        XCTAssertTrue(params.presentationContext?.windowScene === scene)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let fixture = try Self.makeGatedContext()
        let flow = PaywallViewController(
            workflowContext: try WorkflowPreview.makeContext(
                workflow: fixture.workflow, offerings: [fixture.initialOffering], uiConfig: fixture.uiConfig
            ),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: PurchaseHandler(purchases: purchases)
        )

        if usesExitOffer {
            await host.present(flow, animated: false)
            await expect(flow.presentationBridgeForTesting.hasActiveWorkflow).toEventually(beTrue())
            flow.remoteConfigEnabledForTesting = true
            flow.simulateWorkflowExitOfferUpdate(Offering(
                identifier: "exit", serverDescription: "Exit", availablePackages: [], webCheckoutUrl: nil
            ))
            flow.presentationControllerDidAttemptToDismiss(try XCTUnwrap(flow.presentationController))
            await expect(host.presentedViewController).toEventuallyNot(beIdenticalTo(flow))
            await expect(host.presentedViewController).toEventually(beAKindOf(PaywallViewController.self))
            let exitOffer = try XCTUnwrap(host.presentedViewController as? PaywallViewController)
            XCTAssertFalse(exitOffer === flow)
            await expect(exitOffer.isBeingPresented).toEventually(beFalse())
            await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))
            await host.dismiss(animated: true)
            await expect(host.presentedViewController).toEventually(beNil())
        } else {
            host.pushViewController(flow, animated: false)
            await expect(flow.presentationBridgeForTesting.hasActiveWorkflow).toEventually(beTrue())
            XCTAssertTrue(host.popViewController(animated: true) === flow)
        }
        await self.fulfillment(of: [hit], timeout: 3)
        await expect(hits).toAlways(equal(1), until: .milliseconds(200))
    }

    @MainActor
    func testCoveringHostedSwiftUIFlowDoesNotFireFlowClosedUntilItIsDismissed() async throws {
        try await self.assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: true)
    }

    @MainActor
    func testCoveringStandaloneSwiftUIPaywallDoesNotFirePaywallClosedUntilItIsDismissed() async throws {
        try await self.assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: false)
    }

    @MainActor
    private func assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: Bool) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let context = try Self.makeGatedContext()
        let suiteName = "standard-flow-cover-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_cover")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))

        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        let identifier = usesFlow ? "$flow_closed" : "$paywall_closed"
        let hit = self.expectation(description: "Dismissed content checkpoint hit")
        var hits = 0
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { resolvedIdentifier, _ in
                    if resolvedIdentifier == identifier {
                        hits += 1
                        XCTAssertNil(host.presentedViewController)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let bridge = PaywallPresentationBridge()
        var appearances = 0
        var disappearances = 0
        let handler = PurchaseHandler(purchases: purchases)
        var configuration = PaywallViewConfiguration(
            content: .offering(TestData.offeringWithMultiPackagePaywall),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: handler
        )
        configuration.presentationBridge = bridge
        let paywall = PaywallView(configuration: configuration)
        let view = Group {
            if usesFlow {
                WorkflowPaywallView(
                    context: context,
                    purchaseHandler: handler,
                    introEligibilityChecker: .producing(eligibility: .eligible),
                    showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
                    onDismiss: {}, presentationBridge: bridge
                )
            } else {
                paywall
            }
        }
        .onAppear { appearances += 1 }
        .onDisappear { disappearances += 1 }
        let flowHost = UIHostingController(rootView: view)
        flowHost.modalPresentationStyle = .fullScreen
        await host.present(flowHost, animated: false)
        await expect(bridge.displayedOffering).toEventuallyNot(beNil())

        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        await flowHost.present(cover, animated: false)
        await expect(disappearances).toEventually(equal(1))
        await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))

        await cover.dismiss(animated: false)
        await expect(appearances).toEventually(equal(2))
        await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))

        await flowHost.dismiss(animated: true)
        await self.fulfillment(of: [hit], timeout: 3)
        XCTAssertEqual(hits, 1)
        await expect(hits).toNever(beGreaterThan(1), until: .milliseconds(200))
    }

    @MainActor
    func testDirectFlowRecordsOneCloseOnlyAfterLeavingTheFlow() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let context = try Self.makeNavigationContext(
            nextOffering: Offering(
                identifier: "next_offering", serverDescription: "Next", availablePackages: [], webCheckoutUrl: nil
            ),
            actionJSON: """
                { "type": "branch", "routes": [{"audience_id": "aud_a", "step_id": "step_terminal"}],
                  "fallback_step_id": "step_terminal" }
                """
        )
        let suiteName = "standard-flow-dismissal-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_closed")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let hit = self.expectation(description: "Direct Flow dismissal hit")
        hit.assertForOverFulfill = true
        var identifiers: [String] = []
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { identifier, params in
                    if identifier == "$flow_closed" || identifier == "$paywall_closed" {
                        identifiers.append(identifier)
                        XCTAssertEqual(params.coreParams.expectedAppUserID, purchases.appUserID)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let bridge = PaywallPresentationBridge()
        let coordinator = NativePaywallCloseCoordinator()
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: PurchaseHandler(purchases: purchases),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: {}, presentationBridge: bridge
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .fullScreen
        await host.present(controller, animated: false)

        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())
        let action = try XCTUnwrap(coordinator.action(for: .close))
        try await action.perform()
        await expect(bridge.displayedOffering?.internalPaywallComponents?.data.id)
            .toEventually(equal("screen_terminal"))
        XCTAssertTrue(bridge.navigateBack())
        await expect(bridge.displayedOffering?.internalPaywallComponents?.data.id).toEventually(equal("screen_initial"))
        XCTAssertTrue(identifiers.isEmpty)

        await host.dismiss(animated: true)
        await self.fulfillment(of: [hit], timeout: 3)
        bridge.workflowDismissalDidComplete(for: bridge.workflowPresentationID)
        XCTAssertEqual(identifiers, ["$flow_closed"])
    }

    @MainActor
    func testExitOfferDeliversBothCloseEventsExactlyOnceBeforeHandoff() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let (controller, offering, exitOfferCount) = try Self.makeExitOfferPresentation()
        let impression = self.expectation(description: "Original paywall impression")
        let handoff = self.expectation(description: "Exit offer handoff")
        let delegate = FlowDismissalRecordingDelegate(
            readyEvent: FlowEvent.EventTypes.paywallImpression,
            ready: impression,
            handoff: handoff
        )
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

        let presented = self.expectation(description: "Original paywall is presented")
        host.present(controller, animated: false) { presented.fulfill() }
        await self.fulfillment(of: [presented, impression], timeout: 3)
        let presentation = try XCTUnwrap(controller.presentationController)
        controller.simulateWorkflowExitOfferUpdate(offering)
        XCTAssertFalse(controller.presentationControllerShouldDismiss(presentation))
        controller.presentationControllerDidAttemptToDismiss(presentation)

        await self.fulfillment(of: [handoff], timeout: 3)
        // Let any callbacks generated by the actual SwiftUI disappearance reach the delegate.
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }

        let expected = [FlowEvent.EventTypes.flowClose, FlowEvent.EventTypes.paywallClose].sorted()
        XCTAssertEqual(delegate.closeEventsAtExitOfferHandoff?.sorted(), expected)
        XCTAssertEqual(delegate.closeEvents.sorted(), expected)
        let trackedExitOffers = await exitOfferCount()
        XCTAssertEqual(trackedExitOffers, 1)
    }

    @MainActor
    func testExitOfferResolvesOriginalDismissalWhenCloseCallbackPresentsModal() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let (controller, offering, exitOfferCount) = try Self.makeExitOfferPresentation()
        let impression = self.expectation(description: "Original paywall impression")
        let result = self.expectation(description: "Original paywall dismissal result")
        let modalPresented = self.expectation(description: "Close callback's modal is presented")
        let delegate = FlowDismissalRecordingDelegate(
            readyEvent: FlowEvent.EventTypes.paywallImpression,
            ready: impression,
            result: result
        )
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

        let modal = UIViewController()
        delegate.onPaywallClose = {
            host.present(modal, animated: true) { modalPresented.fulfill() }
        }

        let presented = self.expectation(description: "Original paywall is presented")
        host.present(controller, animated: false) { presented.fulfill() }
        await self.fulfillment(of: [presented, impression], timeout: 3)
        let presentation = try XCTUnwrap(controller.presentationController)
        controller.simulateWorkflowExitOfferUpdate(offering)
        XCTAssertFalse(controller.presentationControllerShouldDismiss(presentation))
        controller.presentationControllerDidAttemptToDismiss(presentation)

        await self.fulfillment(of: [modalPresented, result], timeout: 3)
        XCTAssertTrue(host.presentedViewController === modal)
        XCTAssertNil(
            delegate.exitOfferController,
            "The exit offer received the handoff while the host presented a modal"
        )
        let trackedExitOffers = await exitOfferCount()
        XCTAssertEqual(trackedExitOffers, 0)
    }

    @MainActor
    func testExitOfferResolvesOriginalDismissalWhenCloseCallbackReplacesHost() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let (controller, offering, exitOfferCount) = try Self.makeExitOfferPresentation()
        let impression = self.expectation(description: "Original paywall impression")
        let result = self.expectation(description: "Original paywall dismissal result")
        let hostReplaced = self.expectation(description: "Close callback replaces the host")
        let delegate = FlowDismissalRecordingDelegate(
            readyEvent: FlowEvent.EventTypes.paywallImpression,
            ready: impression,
            result: result
        )
        controller.delegate = delegate

        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let host = UIViewController()
        let replacement = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        delegate.onPaywallClose = {
            window.rootViewController = replacement
            hostReplaced.fulfill()
        }

        let presented = self.expectation(description: "Original paywall is presented")
        host.present(controller, animated: false) { presented.fulfill() }
        await self.fulfillment(of: [presented, impression], timeout: 3)
        let presentation = try XCTUnwrap(controller.presentationController)
        controller.simulateWorkflowExitOfferUpdate(offering)
        XCTAssertFalse(controller.presentationControllerShouldDismiss(presentation))
        controller.presentationControllerDidAttemptToDismiss(presentation)

        await self.fulfillment(of: [hostReplaced, result], timeout: 3)
        XCTAssertTrue(window.rootViewController === replacement)
        XCTAssertNil(host.viewIfLoaded?.window)
        XCTAssertNil(host.presentedViewController)
        XCTAssertNil(delegate.exitOfferController)
        let trackedExitOffers = await exitOfferCount()
        XCTAssertEqual(trackedExitOffers, 0)
    }

    @MainActor
    private static func makeExitOfferPresentation() throws -> (
        PaywallViewController, Offering, exitOfferCount: () async -> Int
    ) {
        let fixture = try Self.makeContext(
            singleStepFallbackId: nil,
            initialStepJSON: """
            "step_initial": {
                "id": "step_initial",
                "type": "screen",
                "screen_id": "screen_initial",
                "metadata": { "screen_type": ["paywall"] }
            },
            """
        )
        let context = try WorkflowPreview.makeContext(
            workflow: fixture.workflow,
            offerings: [fixture.initialOffering],
            uiConfig: fixture.uiConfig
        )
        let events: Atomic<[PaywallEvent]> = .init([])
        let dispatcher = PaywallEventTrackerTestDispatcher.value
        let (_, purchaseHandler) = Self.makeEventRecordingPurchaseHandler(
            paywallEvents: events,
            eventDispatcher: dispatcher
        )
        let controller = PaywallViewController(
            workflowContext: context,
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: purchaseHandler
        )
        controller.remoteConfigEnabledForTesting = true
        let exitOfferCount = {
            await withCheckedContinuation { continuation in
                dispatcher { continuation.resume() }
            }
            return events.value.filter {
                if case .exitOffer = $0 { return true }
                return false
            }.count
        }
        return (controller, fixture.initialOffering, exitOfferCount)
    }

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

    private static func makeEventRecordingPurchaseHandler(
        paywallEvents: Atomic<[PaywallEvent]>,
        eventDispatcher: @escaping PaywallEventTracker.EventDispatcher = PaywallEventTrackerTestDispatcher.value
    ) -> (MockPurchases, PurchaseHandler) {
        let purchases = MockPurchases { _, _, _ in
            return (transaction: nil, customerInfo: TestData.customerInfo, userCancelled: false)
        } restorePurchases: {
            return TestData.customerInfo
        } trackEvent: { event in
            paywallEvents.modify { $0.append(event) }
        } customerInfo: {
            return TestData.customerInfo
        }
        let purchaseHandler = PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(purchases: purchases, eventDispatcher: eventDispatcher),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
        return (purchases, purchaseHandler)
    }

    @MainActor
    private func assertProgrammaticDismissalDeliversCloseEvents(
        screenType: String,
        readyEvent: String,
        expectedCloseEvents: [String]
    ) async throws {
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
    private let result: XCTestExpectation?
    private let handoff: XCTestExpectation?
    var onPaywallClose: (() -> Void)?
    private(set) var closeEvents: [String] = []
    private(set) var closeEventsAtExitOfferHandoff: [String]?
    private(set) var exitOfferController: PaywallViewController?

    init(readyEvent: String,
         ready: XCTestExpectation,
         result: XCTestExpectation? = nil,
         handoff: XCTestExpectation? = nil) {
        self.readyEvent = readyEvent
        self.ready = ready
        self.result = result
        self.handoff = handoff
    }

    nonisolated func paywallViewController(_ controller: PaywallViewController, didTrackFlowEvent event: FlowEvent) {
        MainActor.assumeIsolated {
            guard controller !== self.exitOfferController else { return }
            switch event.property(for: FlowEvent.Keys.eventType) {
            case self.readyEvent:
                self.ready.fulfill()
            case FlowEvent.EventTypes.paywallClose, FlowEvent.EventTypes.flowClose:
                if let type = event.property(for: FlowEvent.Keys.eventType) {
                    self.closeEvents.append(type)
                    if type == FlowEvent.EventTypes.paywallClose {
                        self.onPaywallClose?()
                    }
                }
            default:
                break
            }
        }
    }

    nonisolated func paywallViewController(_ controller: PaywallViewController,
                                           willPresentExitOfferController exitOfferController: PaywallViewController) {
        MainActor.assumeIsolated {
            self.closeEventsAtExitOfferHandoff = self.closeEvents
            self.exitOfferController = exitOfferController
            self.handoff?.fulfill()
        }
    }

    nonisolated func paywallViewControllerWasDismissed(_ controller: PaywallViewController) {
        MainActor.assumeIsolated {
            // Model a hybrid presentation releasing its callback route before resolving the result.
            controller.delegate = nil
            self.result?.fulfill()
        }
    }

}
#endif
