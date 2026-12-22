//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPresenterRestoreDismissalTests.swift
//
//  Created by Antonio Pallares.

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)
import UIKit

/// Presents a workflow from a real UIKit presenter, so dismissal is reported by UIKit.
@available(iOS 15.0, *)
@MainActor
final class WorkflowPresenterRestoreDismissalTests: TestCase, WorkflowPresenterTestFixtures {

    func testWorkflowRestoreTracksCompletionBeforeUIKitReportsDismissal() async throws {
        try await self.assertRestoreReportsAfterTerminalAnalytics(usesDefaultPresenter: false)
    }

    func testMatchedOfferingRestoreTracksCompletionBeforeUIKitReportsDismissal() async throws {
        try await self.assertRestoreReportsAfterTerminalAnalytics(usesDefaultPresenter: true)
    }

    private func assertRestoreReportsAfterTerminalAnalytics(usesDefaultPresenter: Bool) async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "Requires UnitTestsHostApp"
        )
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let restored = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"])
        let recorder = RestoreWorkflowEventRecorder(restoredCustomerInfo: restored)
        let context = try PurchaseHandler.makeWorkflowContext(
            workflow: presentation.workflow.workflow, uiConfig: presentation.workflow.uiConfig,
            allOfferings: presentation.workflow.offerings,
            presentedOfferingContext: nil, developerProvidedOffering: nil
        )
        let controller = PaywallViewController(
            workflowContext: context, displayCloseButton: true,
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: recorder.handler
        )
        let reported = self.expectation(description: "Checkpoint reports after UIKit dismissal")
        let delegate: PaywallViewControllerDelegate
        var resultTask: Task<CheckpointPresentationOutcome, Error>?
        if usesDefaultPresenter {
            let presenter = DefaultPaywallPresenter(
                cachedCustomerInfoProvider: { nil },
                productEntitlementMappingProvider: { restoreProductEntitlementMapping }
            )
            presenter.prepareForPresentation(
                params: .init(
                    checkpointIdentifier: "test_checkpoint",
                    offering: makeRestoreOffering(),
                    presentationContext: nil
                ),
                completion: { result in
                    guard case .continued = result else { return XCTFail("Expected restored access") }
                    reported.fulfill()
                }
            )
            delegate = presenter
        } else {
            let started = self.expectation(description: "Workflow presentation starts")
            let presenter = WorkflowPresenter(
                productEntitlementMappingProvider: { restoreProductEntitlementMapping },
                presentationStarter: { _, _ in started.fulfill(); return true }
            )
            resultTask = Task {
                let result = try await presenter.present(presentation)
                reported.fulfill()
                return result
            }
            await self.fulfillment(of: [started], timeout: 3)
            delegate = presenter
        }
        defer {
            if let presenter = delegate as? WorkflowPresenter { _ = presenter.presentationDidDismiss() }
        }
        let observer = RestoreDismissalObservingDelegate(forwardingTo: delegate) {
            recorder.captureDispatchesAtDismissal()
        }
        controller.delegate = observer
        let host = UIViewController()
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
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
        await self.fulfillment(of: [presented], timeout: 3)
        await expect(controller.displayedOffering?.identifier).toEventually(equal("offering-id"))
        XCTAssertTrue(controller.presentationBridgeForTesting.hasActiveWorkflow)

        recorder.handler.setRestored(restored, success: true)

        await self.fulfillment(of: [reported], timeout: 3)
        guard recorder.didReportDismissal else { return }
        if let resultTask {
            guard case let .completed(customerInfo) = try await resultTask.value else {
                return XCTFail("Expected workflow completion with restored access")
            }
            XCTAssertEqual(customerInfo, restored)
        }
        await expect(recorder.terminalEventCount).toEventually(equal(1))
        for task in recorder.tasks.value { await task.value }
        recorder.assertTerminalEventWasDispatchedBeforeDismissal()
        XCTAssertNil(host.presentedViewController)
    }

}

/// Associates asynchronous event writes with their dispatch, so ordering assertions do not depend on scheduling.
private enum RestoreEventDispatchContext {

    @TaskLocal static var id: UUID?

}

@available(iOS 15.0, *)
@MainActor
private final class RestoreWorkflowEventRecorder {

    let handler: PurchaseHandler
    let tasks: Atomic<[Task<Void, Never>]> = .init([])
    var didReportDismissal: Bool { self.dispatchesAtDismissal != nil }

    var terminalEventCount: Int {
        self.events.value.filter { if case .stepCompleted = $0.event { return true }; return false }.count
    }

    private let dispatches: Atomic<Set<UUID>> = .init([])
    private let events: Atomic<[(id: UUID, event: WorkflowEvent)]> = .init([])
    private var dispatchesAtDismissal: Set<UUID>?

    init(restoredCustomerInfo: CustomerInfo) {
        let purchases = MockPurchases(
            purchase: { _, _, _ in (nil, restoredCustomerInfo, false) },
            restorePurchases: { restoredCustomerInfo },
            trackEvent: { _ in }, customerInfo: { restoredCustomerInfo }
        )
        purchases.trackWorkflowEventBlock = { [events] event in
            if let id = RestoreEventDispatchContext.id { events.modify { $0.append((id, event)) } }
        }
        self.handler = PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(
                purchases: purchases,
                eventDispatcher: { [dispatches, tasks] work in
                    let id = UUID()
                    dispatches.modify { $0.insert(id) }
                    tasks.modify { $0.append(Task {
                        await RestoreEventDispatchContext.$id.withValue(id) { await work() }
                    }) }
                }
            ),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }

    func captureDispatchesAtDismissal() {
        XCTAssertNil(self.dispatchesAtDismissal, "UIKit must report dismissal once")
        self.dispatchesAtDismissal = self.dispatches.value
    }

    func assertTerminalEventWasDispatchedBeforeDismissal(file: StaticString = #filePath, line: UInt = #line) {
        let terminal = self.events.value.filter { if case .stepCompleted = $0.event { return true }; return false }
        let abandoned = self.events.value.filter { if case .close = $0.event { return true }; return false }
        XCTAssertEqual(terminal.count, 1, file: file, line: line)
        XCTAssertTrue(abandoned.isEmpty, file: file, line: line)
        guard let event = terminal.first else { return }
        XCTAssertEqual(self.dispatchesAtDismissal?.contains(event.id), true,
                       "Terminal event must be enqueued before UIKit reports dismissal", file: file, line: line)
    }

}

@available(iOS 15.0, *)
@MainActor
private final class RestoreDismissalObservingDelegate: NSObject, PaywallViewControllerDelegate {

    private let forwardingDelegate: PaywallViewControllerDelegate
    private let onDismiss: () -> Void

    init(forwardingTo delegate: PaywallViewControllerDelegate, onDismiss: @escaping () -> Void) {
        self.forwardingDelegate = delegate
        self.onDismiss = onDismiss
    }

    nonisolated func paywallViewController(
        _ controller: PaywallViewController,
        didFinishRestoringWith customerInfo: CustomerInfo
    ) {
        MainActor.assumeIsolated {
            self.forwardingDelegate.paywallViewController?(controller, didFinishRestoringWith: customerInfo)
        }
    }

    nonisolated func paywallViewControllerWasDismissed(_ controller: PaywallViewController) {
        MainActor.assumeIsolated {
            self.onDismiss()
            self.forwardingDelegate.paywallViewControllerWasDismissed?(controller)
        }
    }

}

#endif
