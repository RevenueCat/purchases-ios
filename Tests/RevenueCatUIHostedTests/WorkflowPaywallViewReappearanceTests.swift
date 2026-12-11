//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallViewReappearanceTests.swift
//
//  Created by Antonio Pallares.

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)

/// Hides and shows a workflow's hosting controller. Before iOS 26, SwiftUI only receives the resulting
/// `onDisappear` and `onAppear` when the tests run inside a host app.
@available(iOS 15.0, *)
final class WorkflowPaywallViewReappearanceTests: TestCase, WorkflowPaywallTestFixtures {

    @MainActor
    func testSatisfiedInitialGateCannotRestartWhenTheSameViewAppearsAgain() async throws {
        try await self.assertPassedGateSurvivesReappearance(initialBranch: false)
    }

    @MainActor
    func testSatisfiedInitialBranchGateCannotRestartWhenTheSameViewAppearsAgain() async throws {
        try await self.assertPassedGateSurvivesReappearance(initialBranch: true)
    }

    @MainActor
    func testPurchaseCompletingWhileHiddenPassesTheGateAfterReappearance() async throws {
        try await self.assertOperationCompletingWhileHiddenPassesAfterReappearance(isRestore: false)
    }

    @MainActor
    func testRestoreCompletingWhileHiddenPassesTheGateAfterReappearance() async throws {
        try await self.assertOperationCompletingWhileHiddenPassesAfterReappearance(isRestore: true)
    }

    @MainActor
    func testEndedWorkflowCannotResumeADeferredPurchaseAfterReappearance() async throws {
        try await self.assertOperationCompletingWhileHiddenPassesAfterReappearance(
            isRestore: false, closesBeforeHiding: true
        )
    }

    @MainActor
    private func assertPassedGateSurvivesReappearance(initialBranch: Bool) async throws {
        try Self.hostingControllerReappearanceWorksOrSkipTest()
        let reads = Atomic(0)
        let info = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"])
        let harness = try WorkflowGateHarness(activeEntitlements: [], gateRead: {
            reads.modify { $0 += 1 }
            return info
        })
        let appearances = Atomic(0)
        let disappearances = Atomic(0)
        let controller = UIHostingController(rootView: harness.host(
            try Self.makeGatedContext(firstGating: Self.hardGating("pro"), initialBranch: initialBranch)
        )
        .onAppear { appearances.modify { $0 += 1 } }
        .onDisappear { disappearances.modify { $0 += 1 } })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        await expect(harness.dismissals.value).toEventually(equal(1))

        controller.beginAppearanceTransition(false, animated: false)
        controller.view.removeFromSuperview()
        controller.endAppearanceTransition()
        await expect(disappearances.value).toEventually(equal(1))
        controller.beginAppearanceTransition(true, animated: false)
        window.addSubview(controller.view)
        window.layoutIfNeeded()
        controller.endAppearanceTransition()
        await expect(appearances.value).toEventually(equal(2))

        await expect(reads.value).toNever(beGreaterThan(1), until: .milliseconds(300))
        expect(harness.gateController.status) == .passed
        expect(harness.dismissals.value) == 1
    }

}

#endif
