//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPresenterTests.swift
//
//  Created by Rick van der Linden.
//

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)
import UIKit

// swiftlint:disable file_length

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
// swiftlint:disable:next type_body_length
final class WorkflowPresenterTests: TestCase, WorkflowPresenterTestFixtures {

    #if os(iOS) && !targetEnvironment(macCatalyst)
    func testLaterExperimentUsesCustomVariablesPassedToCheckpoint() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let proxyURL = Purchases.proxyURL
        try self.installGoldTierAudience()
        Purchases.clearSingleton()
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = proxyURL
            defaults.removePersistentDomain(forName: suite)
        }
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_experiment")
            .with(userDefaults: defaults).with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let context = try WorkflowPaywallViewTests.makeExperimentContext()
        let customer = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
        let handler = PurchaseHandler(purchases: purchases)
        var navigator: WorkflowNavigator?
        let presenter = WorkflowPresenter { presentation, _ in
            navigator = WorkflowNavigator(workflow: presentation.workflow.workflow,
                                          entryCheckpointIdentifier: presentation.checkpointIdentifier,
                                          customVariables: presentation.customVariables,
                                          resolveBranch: handler.resolveBranch)
            return true
        }
        let _: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { "test-user" },
                resolveCheckpoint: { _, params in
                    .matchedWorkflow(.init(workflow: context.workflow, uiConfig: context.uiConfig,
                                           offerings: context.offerings.offerings, traceId: params.traceID))
                },
                customerInfoProvider: { customer },
                checkpointPresenter: CheckpointPresenter(workflowPresenter: presenter),
                customerInfoSynchronizer: { customer }
            )
        }

        defer { presenter.presentationDidDismiss() }
        for (tier, expectedScreen) in [("gold", "variant"), ("silver", "fallback")] {
            navigator = nil
            let ended = expectation(description: "Finished \(tier) flow")
            purchases.checkpoint("checkout", customVariables: ["tier": .string(tier)], errorDialogFactory: nil,
                                 onInvocationEnd: { ended.fulfill() }, { _ in })
            await expect(navigator).toEventuallyNot(beNil())
            let flow = try XCTUnwrap(navigator)
            await flow.waitForBranchResolution()
            XCTAssertEqual(flow.currentStepId, "start")
            XCTAssertEqual(flow.triggerAction(componentId: "continue")?.id, expectedScreen)
            presenter.presentationDidDismiss()
            await fulfillment(of: [ended], timeout: 3)
        }
    }

    private func installGoldTierAudience() throws {
        let manifest = try XCTUnwrap(DirectoryHelper.baseUrl(for: RemoteConfigDiskCache.directoryType))
            .appendingPathComponent(RemoteConfigDiskCache.basePath)
            .appendingPathComponent(RemoteConfigDiskCache.fileName)
        let hasManifest = FileManager.default.fileExists(atPath: manifest.path)
        let previousConfig = hasManifest ? try Data(contentsOf: manifest) : nil
        addTeardownBlock {
            if let previousConfig {
                try previousConfig.write(to: manifest, options: .atomic)
            } else if FileManager.default.fileExists(atPath: manifest.path) {
                try FileManager.default.removeItem(at: manifest)
            }
        }
        let blobs = RemoteConfigBlobStore()
        let audience = #"{"gold":{"id":"gold","rules":{"==":[{"var":["custom.tier",""]},"gold"]}}}"#
        let bytes = Data(audience.utf8)
        let ref = bytes.withUnsafeBytes(RemoteConfigBlobRefHelpers.ref(for:))
        if !blobs.contains(ref: ref) {
            let blob = manifest.deletingLastPathComponent().appendingPathComponent("blobs").appendingPathComponent(ref)
            addTeardownBlock {
                if FileManager.default.fileExists(atPath: blob.path) { try FileManager.default.removeItem(at: blob) }
            }
        }
        XCTAssertTrue(bytes.withUnsafeBytes { blobs.write(ref: ref, bytes: $0) })
        let topics = RemoteConfiguration.Topics(entries: ["audiences": ["default": .init(blobRef: ref)]])
        let config = PersistedRemoteConfiguration(manifest: "fixture", activeTopics: ["audiences"], topics: topics)
        XCTAssertTrue(RemoteConfigDiskCache().write(config))
    }

    #endif

    func testCheckpointFlowPayloadPreservesSourceMetadataWithoutDuplicatingTrace() throws {
        let milliseconds: UInt64 = 1_700_000_000_125
        let source = FlowEvent(rawProperties: [
            FlowEvent.Keys.eventType.name: FlowEvent.EventTypes.flowClose,
            FlowEvent.Keys.timestamp.name: milliseconds,
            FlowEvent.Keys.flowName.name: "Onboarding",
            FlowEvent.Keys.traceId.name: "invocation"
        ])
        let context = CheckpointContext(identifier: "onboarding", traceID: "invocation", customVariables: [:])
        let event = try XCTUnwrap(CheckpointListenerEvent.FlowEvent(checkpoint: context, source: source))

        XCTAssertEqual(event.type, .flowClosed)
        XCTAssertEqual(event.scope, .flow)
        XCTAssertEqual(event.timestamp, Date(timeIntervalSince1970: 1_700_000_000.125))
        XCTAssertEqual(event.timestampMilliseconds, milliseconds)
        XCTAssertEqual(event.property(for: FlowEvent.Keys.flowName), "Onboarding")
        XCTAssertNil(event.flowIdentifier)
        XCTAssertNil(event.stepIdentifier)
        XCTAssertNil(event.stepType)
        XCTAssertNil(event.property(for: FlowEvent.Keys.toStepId))
        XCTAssertNil(event.property(for: FlowEvent.Keys.traceId))
        XCTAssertEqual(source.property(for: FlowEvent.Keys.traceId), context.traceID)
    }

    func testCheckpointPaywallCloseMapsToFlowClosedWithPaywallScope() throws {
        let source = FlowEvent(rawProperties: [
            FlowEvent.Keys.eventType.name: FlowEvent.EventTypes.paywallClose,
            FlowEvent.Keys.timestamp.name: UInt64(1_700_000_000_125)
        ])
        let context = CheckpointContext(identifier: "onboarding", traceID: "invocation", customVariables: [:])
        let event = try XCTUnwrap(CheckpointListenerEvent.FlowEvent(checkpoint: context, source: source))

        XCTAssertEqual(event.type, .flowClosed)
        XCTAssertEqual(event.scope, .paywall)
        XCTAssertEqual(event.property(for: FlowEvent.Keys.eventType), FlowEvent.EventTypes.paywallClose)
    }

    func testCheckpointInteractionScopeDependsOnTheFlowIdentifier() throws {
        let context = CheckpointContext(identifier: "onboarding", traceID: "invocation", customVariables: [:])
        var properties: [String: Any] = [
            FlowEvent.Keys.eventType.name: FlowEvent.EventTypes.flowComponentInteracted,
            FlowEvent.Keys.timestamp.name: UInt64(1_700_000_000_125),
            FlowEvent.Keys.componentValue.name: "three_days"
        ]
        let paywallEvent = try XCTUnwrap(CheckpointListenerEvent.FlowEvent(
            checkpoint: context, source: FlowEvent(rawProperties: properties)
        ))
        properties[FlowEvent.Keys.flowId.name] = "wf_1"
        let flowEvent = try XCTUnwrap(CheckpointListenerEvent.FlowEvent(
            checkpoint: context, source: FlowEvent(rawProperties: properties)
        ))

        XCTAssertEqual(paywallEvent.type, .flowComponentInteracted)
        XCTAssertEqual(paywallEvent.scope, .paywall)
        XCTAssertEqual(flowEvent.type, .flowComponentInteracted)
        XCTAssertEqual(flowEvent.scope, .flow)
        XCTAssertEqual(flowEvent.property(for: FlowEvent.Keys.componentValue), "three_days")
    }

    func testCheckpointUnknownFlowEventPreservesTypeWithoutScope() throws {
        let unknownType = "future_event"
        let source = FlowEvent(rawProperties: [
            FlowEvent.Keys.eventType.name: unknownType,
            FlowEvent.Keys.timestamp.name: UInt64(1_700_000_000_125)
        ])
        let context = CheckpointContext(identifier: "onboarding", traceID: "invocation", customVariables: [:])
        let event = try XCTUnwrap(CheckpointListenerEvent.FlowEvent(checkpoint: context, source: source))

        XCTAssertEqual(event.type.rawValue, unknownType)
        XCTAssertNil(event.scope)
    }

    func testPresenterStagesOutcomeUntilPresentationFinishesDismissing() throws {
        let presenter = WorkflowPresenter { _, _ in true }
        try presenter.startPresentation(Self.presentation())
        presenter.stage(.outcome(.failed))

        let execution = presenter.presentationDidDismiss()
        XCTAssertNil(presenter.presentationDidDismiss())

        guard case .failed? = execution else {
            return XCTFail("Expected an error outcome")
        }
    }

    func testQualifyingRestoreDoesNotTrackWorkflowAbandonment() async throws {
        try await self.assertRestoreWorkflowEvents(
            initialActiveEntitlements: [], restoredEntitlements: ["pro"], shouldDismiss: true
        )
    }

    func testAlreadyActiveRestoreStillTracksAbandonmentWhenClosed() async throws {
        try await self.assertRestoreWorkflowEvents(
            initialActiveEntitlements: ["pro"], restoredEntitlements: ["pro"], shouldDismiss: false
        )
    }

    func testUnrelatedRestoreStillTracksAbandonmentWhenClosed() async throws {
        try await self.assertRestoreWorkflowEvents(
            initialActiveEntitlements: [], restoredEntitlements: ["other"], shouldDismiss: false
        )
    }

    func testWorkflowPresentationErrorProducesErrorOutcomeAfterDismissal() throws {
        var receivedParams: ErrorPresentationParams?
        let presentation = try Self.renderablePresentation(
            customVariables: ["source": "test"],
            errorPresentationHandler: { params, _ in receivedParams = params }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        try presenter.startPresentation(presentation)
        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        viewController.simulateWorkflowPresentationError(error, behavior: .endFlow)
        let execution = presenter.presentationDidDismiss()

        guard case .failed? = execution else {
            return XCTFail("Expected a configuration error outcome")
        }
        XCTAssertEqual(receivedParams?.checkpointIdentifier, "test_checkpoint")
        XCTAssertEqual(receivedParams?.customVariables, ["source": "test"])
        XCTAssertEqual(receivedParams?.error as NSError?, error)
        XCTAssertEqual(receivedParams?.kind, .flowCouldNotBeShown)
    }

    func testCompletionAfterWorkflowPresentationErrorTerminatesDuringFlow() throws {
        var completion: ErrorPresentationCompletion?
        let presentation = try Self.renderablePresentation(
            customVariables: [:],
            errorPresentationHandler: { _, value in completion = value }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        try presenter.startPresentation(presentation)
        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        viewController.simulateWorkflowPresentationError(error, behavior: .endFlow)
        completion?.complete()

        guard case .failed? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected completing a terminal error to preserve the failure outcome")
        }
    }

    // A later screen failure is an action failure and does not replace the workflow outcome.
    func testCompletionAfterLaterScreenPresentationErrorPreservesWorkflowOutcome() throws {
        var receivedParams: ErrorPresentationParams?
        var completion: ErrorPresentationCompletion?
        let presentation = try Self.renderablePresentation(
            customVariables: [:],
            errorPresentationHandler: { params, value in
                receivedParams = params
                completion = value
            }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        try presenter.startPresentation(presentation)
        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        viewController.simulateWorkflowPresentationError(error, behavior: .keepCurrentScreen)
        completion?.complete()

        XCTAssertEqual(receivedParams?.kind, .flowActionFailed)
        guard case .completed(nil)? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected the handled navigation error to preserve the workflow outcome")
        }
    }

    func testPurchaseAndRestoreErrorsDoNotReplaceWorkflowPresentationError() throws {
        var presentedErrors: [ErrorPresentationParams] = []
        var completions: [ErrorPresentationCompletion] = []
        let presentation = try Self.renderablePresentation(
            customVariables: [:],
            errorPresentationHandler: { params, completion in
                presentedErrors.append(params)
                completions.append(completion)
            }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let workflowError = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)
        let purchaseError = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)

        try presenter.startPresentation(presentation)
        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        viewController.simulateWorkflowPresentationError(workflowError, behavior: .endFlow)
        presenter.paywallViewController(viewController, didFailPurchasingWith: purchaseError)
        presenter.paywallViewController(viewController, didFailRestoringWith: purchaseError)

        XCTAssertEqual(presentedErrors.map(\.kind), [.flowCouldNotBeShown])
        try XCTUnwrap(completions.first).complete()
        guard case .failed? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected the terminal error completion to remain active")
        }
    }

    func testPurchaseErrorIsRoutedWhileWorkflowRemainsPresented() throws {
        var receivedParams: ErrorPresentationParams?
        let presentation = Self.presentation(
            customVariables: ["source": "test"],
            errorPresentationHandler: { params, _ in receivedParams = params }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            PaywallViewController(offering: nil),
            didFailPurchasingWith: error
        )

        XCTAssertEqual(receivedParams?.checkpointIdentifier, "test_checkpoint")
        XCTAssertEqual(receivedParams?.customVariables, ["source": "test"])
        XCTAssertEqual(receivedParams?.error as NSError?, error)
        XCTAssertEqual(receivedParams?.kind, .flowActionFailed)
    }

    func testPurchaseErrorIsRoutedAfterRestoreWithoutNewEntitlements() throws {
        var receivedParams: ErrorPresentationParams?
        let customerInfo = try Self.customerInfo(activeEntitlements: ["pro"])
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        let presentation = Self.presentation(
            initialActiveEntitlementIdentifiers: ["pro"],
            errorPresentationHandler: { params, _ in receivedParams = params }
        )
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = PaywallViewController(offering: nil)

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)
        presenter.paywallViewController(controller, didFailPurchasingWith: error)

        XCTAssertEqual(receivedParams?.error as NSError?, error)
        XCTAssertEqual(receivedParams?.kind, .flowActionFailed)
        guard case .failed? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected the purchase failure outcome")
        }
    }

    func testPurchaseCancellationIsNotRoutedToErrorPresenter() throws {
        var presentationCount = 0
        let presentation = Self.presentation(
            errorPresentationHandler: { _, _ in presentationCount += 1 }
        )
        let presenter = WorkflowPresenter { _, _ in true }

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            PaywallViewController(offering: nil),
            didFailPurchasingWith: NSError(
                domain: ErrorCode.errorDomain,
                code: ErrorCode.purchaseCancelledError.rawValue
            )
        )

        XCTAssertEqual(presentationCount, 0)
        guard case .completed(nil)? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected cancellation to leave the workflow outcome unchanged")
        }
    }

    func testCompletionAfterPurchaseErrorKeepsWorkflowPresented() throws {
        var completion: ErrorPresentationCompletion?
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = DismissRecordingPaywallViewController()
        let presentation = Self.presentation(
            errorPresentationHandler: { _, value in completion = value }
        )

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        )
        completion?.complete()

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .completed(nil)? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected the handled error to leave a completed workflow outcome")
        }
    }

    func testNonqualifyingRestorePreservesPendingRecoverableErrorCompletion() throws {
        for scenario in restoreEntitlementSetScenarios where !scenario.closes {
            var completion: ErrorPresentationCompletion?
            let presentation = Self.presentation(
                initialActiveEntitlementIdentifiers: Set(scenario.state.before),
                errorPresentationHandler: { _, value in completion = value }
            )
            let presenter = WorkflowPresenter(
                productEntitlementMappingProvider: {
                    ["monthly": scenario.offered, "annual": ["extra", "bonus"]]
                },
                presentationStarter: { _, _ in true }
            )
            let controller = DismissRecordingPaywallViewController(
                offering: makeRestoreOfferingWithMultipleProducts()
            )
            try presenter.startPresentation(presentation)
            presenter.paywallViewController(
                controller,
                didFailPurchasingWith: NSError(
                    domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue
                )
            )

            presenter.paywallViewController(
                controller,
                didFinishRestoringWith: try Self.customerInfo(activeEntitlements: scenario.state.after)
            )
            try XCTUnwrap(completion).complete()

            XCTAssertEqual(controller.dismissCallCount, 0, scenario.name)
            guard case .completed(nil)? = presenter.presentationDidDismiss() else {
                XCTFail("Handled recoverable error must not fail the flow after restore: \(scenario.name)")
                continue
            }
        }
    }

    func testWorkflowErrorIsPresentedAfterCompletingPurchaseError() throws {
        var presentedErrors: [ErrorPresentationParams] = []
        var completions: [ErrorPresentationCompletion] = []
        let presentation = try Self.renderablePresentation(
            customVariables: [:],
            errorPresentationHandler: { params, completion in
                presentedErrors.append(params)
                completions.append(completion)
            }
        )
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = try presenter.makePaywallViewController(for: presentation, gateController: .init())

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(
                domain: ErrorCode.errorDomain,
                code: ErrorCode.purchaseInvalidError.rawValue
            )
        )
        try XCTUnwrap(completions.first).complete()

        controller.simulateWorkflowPresentationError(
            NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue),
            behavior: .endFlow
        )

        XCTAssertEqual(presentedErrors.map(\.kind), [.flowActionFailed, .flowCouldNotBeShown])
        XCTAssertEqual(completions.count, 2)
        try XCTUnwrap(completions.last).complete()

        guard case .failed? = presenter.presentationDidDismiss() else {
            return XCTFail("Expected the handled terminal error to preserve the failure outcome")
        }
    }

    func testPaywallPresentationBridgeWaitsForActiveTransitionToFinish() {
        let navigationBridge = PaywallPresentationBridge()
        XCTAssertFalse(navigationBridge.navigateBack())
        navigationBridge.workflowDidAppear(
            presentationID: navigationBridge.workflowPresentationID, onCompletion: {}, onDismissal: {}
        )

        XCTAssertTrue(navigationBridge.navigateBack())
        XCTAssertTrue(navigationBridge.hasPendingBackNavigationRequest)
        XCTAssertFalse(navigationBridge.takePendingBackNavigationRequest(isTransitioning: true))
        XCTAssertTrue(navigationBridge.hasPendingBackNavigationRequest)
        XCTAssertTrue(navigationBridge.takePendingBackNavigationRequest(isTransitioning: false))
        XCTAssertFalse(navigationBridge.hasPendingBackNavigationRequest)
        XCTAssertFalse(navigationBridge.takePendingBackNavigationRequest(isTransitioning: false))

        navigationBridge.workflowDidDisappear(presentationID: navigationBridge.workflowPresentationID)
        XCTAssertFalse(navigationBridge.navigateBack())
    }

    func testNewerWorkflowErrorPresentationSupersedesEarlierCompletion() throws {
        var completions: [ErrorPresentationCompletion] = []
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = DismissRecordingPaywallViewController()
        let presentation = Self.presentation(
            errorPresentationHandler: { _, completion in completions.append(completion) }
        )
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(controller, didFailPurchasingWith: error)
        presenter.paywallViewController(controller, didFailPurchasingWith: error)

        let firstCompletion = try XCTUnwrap(completions.first)
        let secondCompletion = try XCTUnwrap(completions.last)
        XCTAssertFalse(firstCompletion === secondCompletion)
        firstCompletion.complete()
        XCTAssertEqual(controller.dismissCallCount, 0)
        secondCompletion.complete()
        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testOnlyFirstErrorPresentationCompletionIsHandled() throws {
        var completion: ErrorPresentationCompletion?
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = DismissRecordingPaywallViewController()
        let presentation = Self.presentation(
            errorPresentationHandler: { _, value in completion = value }
        )

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        )
        completion?.complete()
        completion?.complete()

        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testErrorPresentationCompletionAfterWorkflowDismissalIsIgnored() throws {
        var completion: ErrorPresentationCompletion?
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = DismissRecordingPaywallViewController()
        let presentation = Self.presentation(
            errorPresentationHandler: { _, value in completion = value }
        )

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        )
        _ = presenter.presentationDidDismiss()
        completion?.complete()

        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testWorkflowPresentationErrorDoesNotReplaceEarlierPurchaseOutcome() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        let transaction = StoreTransaction(MockStoreTransaction())
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            controller,
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: transaction
        )
        controller.simulateWorkflowPresentationError(error, behavior: .endFlow)
        let execution = presenter.presentationDidDismiss()

        guard case let .completed(customerInfo)? = execution else {
            return XCTFail("Expected the purchase outcome to win")
        }
        XCTAssertEqual(customerInfo, TestData.customerInfo)
    }

    func testWorkflowPresentationErrorDoesNotReplaceEarlierRestoreOutcome() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)
        let restoredCustomerInfo = try Self.customerInfo(activeEntitlements: ["pro"])

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            DismissRecordingPaywallViewController(), didFinishRestoringWith: restoredCustomerInfo
        )
        controller.simulateWorkflowPresentationError(error, behavior: .endFlow)
        let execution = presenter.presentationDidDismiss()

        guard case let .completed(customerInfo)? = execution else {
            return XCTFail("Expected the restore outcome to win")
        }
        XCTAssertEqual(customerInfo, restoredCustomerInfo)
    }

    func testWorkflowPresentationErrorDoesNotReplaceEarlierWebCheckoutOutcome() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        try presenter.startPresentation(presentation)
        presenter.paywallViewControllerDidOpenWebCheckout(controller)
        controller.simulateWorkflowPresentationError(error, behavior: .endFlow)
        let execution = presenter.presentationDidDismiss()

        guard case .completed(nil)? = execution else {
            return XCTFail("Expected the web-checkout outcome to win")
        }
    }

    func testBackingOutReportsDismissedOutcomeAndBackedOut() throws {
        let presenter = WorkflowPresenter { _, _ in true }

        try presenter.startPresentation(Self.presentation())
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case .backedOut? = execution else {
            return XCTFail("Expected a dismissed outcome")
        }
    }

    func testBackingOutKeepsAStagedErrorOutcome() throws {
        let presenter = WorkflowPresenter { _, _ in true }
        try presenter.startPresentation(Self.presentation())
        presenter.stage(.outcome(.failed))
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case .backedOut? = execution else {
            return XCTFail("Expected a backed-out outcome")
        }
    }

    func testNotPassedGateBacksOutDespiteARecordedPurchase() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter { _, controller in
            controllers.append(controller)
            return true
        }
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)

        presenter.stage(.outcome(.completed(customerInfo: TestData.customerInfo)))
        try XCTUnwrap(controllers.last).markInitialBranchPending()
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case .backedOut? = execution else {
            return XCTFail("Expected an unpassed gate to suppress the recorded purchase")
        }
    }

    func testNotPassedGateBacksOutOnCloseDespiteAGrantingRestore() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { ["monthly": ["pro"]] },
            presentationStarter: { _, controller in
                controllers.append(controller)
                return true
            }
        )
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)

        let controller = DismissRecordingPaywallViewController()
        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )
        XCTAssertEqual(controller.dismissCallCount, 1)
        try XCTUnwrap(controllers.last).markInitialBranchPending()
        let execution = presenter.presentationDidDismiss(reason: .close)

        guard case .backedOut? = execution else {
            return XCTFail("Expected an unpassed gate to suppress the granting restore")
        }
    }

    func testNotPassedGateBacksOutDespiteAStagedError() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter { _, controller in
            controllers.append(controller)
            return true
        }
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)

        presenter.stage(.outcome(.failed))
        try XCTUnwrap(controllers.last).markInitialBranchPending()
        let execution = presenter.presentationDidDismiss()

        guard case .backedOut? = execution else {
            return XCTFail("Expected an unpassed gate to back out")
        }
    }

    func testPassedGateCompletesOnBackWithoutARecordedOutcome() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter { _, controller in
            controllers.append(controller)
            return true
        }
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)

        let controller = try XCTUnwrap(controllers.last)
        _ = controller.beginEntry(step: Self.hardGateStep())
        _ = controller.update(customerInfo: try Self.customerInfo(activeEntitlements: ["pro"]))
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case .completed(nil)? = execution else {
            return XCTFail("Expected a passed gate not to back out")
        }
    }

    func testNotApplicableGateKeepsPurchasePassageOnBack() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter { _, controller in
            controllers.append(controller)
            return true
        }
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)

        let controller = try XCTUnwrap(controllers.last)
        controller.markInitialBranchPending()
        _ = controller.beginEntry(step: WorkflowStep(id: "soft", type: "screen", screenId: "screen"))
        presenter.stage(.outcome(.completed(customerInfo: TestData.customerInfo)))
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case .completed(.some)? = execution else {
            return XCTFail("Expected the purchase to pass the checkpoint")
        }
    }

    func testAbandonedGateControllerCannotChangeTheReplacementPresentation() throws {
        var controllers: [CheckpointWorkflowGateController] = []
        let presenter = WorkflowPresenter { _, controller in
            controllers.append(controller)
            return true
        }
        let presentation = Self.presentation()
        try presenter.startPresentation(presentation)
        let abandonedController = try XCTUnwrap(controllers.last)
        _ = presenter.presentationDidDismiss()

        try presenter.startPresentation(presentation)
        abandonedController.markInitialBranchPending()
        let execution = presenter.presentationDidDismiss()

        guard case .completed(nil)? = execution else {
            return XCTFail("Expected the abandoned controller not to back out the replacement")
        }
    }

    func testNavigatingBackAfterRestoreCompletesWithRestoredOutcome() throws {
        let presenter = WorkflowPresenter { _, _ in true }

        try presenter.startPresentation(Self.presentation())
        presenter.stage(.outcome(.completed(customerInfo: TestData.customerInfo)))
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        guard case let .completed(customerInfo)? = execution else {
            return XCTFail("Expected the restore outcome")
        }
        XCTAssertEqual(customerInfo, TestData.customerInfo)
    }

    func testRestoreWithoutAnOfferedEntitlementDoesNotDismissWorkflow() throws {
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        try presenter.startPresentation(Self.presentation())

        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["unrelated"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .backedOut? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("An unrelated restore must not complete the workflow")
        }
    }

    func testRestoreRequiresACompleteOfferedProductEntitlementSet() throws {
        for scenario in restoreEntitlementSetScenarios {
            let presenter = WorkflowPresenter(
                productEntitlementMappingProvider: { ["monthly": scenario.offered, "annual": ["extra", "bonus"]] },
                presentationStarter: { _, _ in true }
            )
            let controller = DismissRecordingPaywallViewController(
                offering: makeRestoreOfferingWithMultipleProducts()
            )
            try presenter.startPresentation(Self.presentation(
                workflow: Self.workflow(offerings: [makeRestoreOfferingWithMultipleProducts()]),
                initialActiveEntitlementIdentifiers: Set(scenario.state.before)
            ))

            presenter.paywallViewController(
                controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: scenario.state.after)
            )

            XCTAssertEqual(controller.dismissCallCount, scenario.closes ? 1 : 0, scenario.name)
            let execution = presenter.presentationDidDismiss(reason: .navigatedBack)
            if scenario.closes {
                guard case .completed? = execution else { XCTFail(scenario.name); continue }
            } else {
                guard case .backedOut? = execution else { XCTFail(scenario.name); continue }
            }
        }
    }

    func testRestoreWithoutMappingDoesNotDismissWorkflow() throws {
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = DismissRecordingPaywallViewController()
        try presenter.startPresentation(Self.presentation())

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .backedOut? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("Missing mapping must leave the workflow open")
        }
    }

    func testWorkflowRestoreOnlyConsidersCurrentlyDisplayedOffering() throws {
        let first = makeRestoreOffering()
        let second = makeRestoreOffering(identifier: "other", productIdentifier: "annual")
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { ["monthly": ["pro"], "annual": ["other"]] },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        let workflow = Self.workflow(
            offerings: [first, second], referencedOfferingIdentifiers: [first.identifier, second.identifier]
        )
        try presenter.startPresentation(Self.presentation(workflow: workflow))

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["other"])
        )
        XCTAssertEqual(controller.dismissCallCount, 0, "An unvisited screen must not qualify")

        controller.offeringOnScreen = second
        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )
        XCTAssertEqual(controller.dismissCallCount, 0, "The previous screen must not qualify")

        controller.offeringOnScreen = first
        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["other"])
        )
        XCTAssertEqual(controller.dismissCallCount, 0, "Returning must restore the first offering's scope")

        let customerInfo = try Self.customerInfo(activeEntitlements: ["pro"])
        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)

        XCTAssertEqual(controller.dismissCallCount, 1)
        guard case .completed(customerInfo)? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("Restoring the active offering must complete the workflow")
        }
    }

    func testWorkflowRestoreDismissesForTheActiveAlternateBranch() throws {
        let first = makeRestoreOffering()
        let second = makeRestoreOffering(identifier: "other", productIdentifier: "annual")
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { ["monthly": ["pro"], "annual": ["other"]] },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        controller.offeringOnScreen = second
        try presenter.startPresentation(Self.presentation(workflow: Self.workflow(
            offerings: [first, second], referencedOfferingIdentifiers: [first.identifier, second.identifier]
        )))

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["other"])
        )

        XCTAssertEqual(controller.dismissCallCount, 1)
        guard case .completed? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("The active branch's offering must qualify")
        }
    }

    func testUnpresentedPaywallHasNoDisplayedOffering() {
        let controller = PaywallViewController(offering: makeRestoreOffering())

        XCTAssertNil(controller.displayedOffering)
    }

    func testWorkflowRestoreBeforeFirstScreenRendersDoesNotComplete() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        try presenter.startPresentation(presentation)

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        guard case .backedOut? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("An unrendered fallback must not qualify for restore dismissal")
        }
    }

    func testWorkflowRestoreOnContentOnlyScreenDoesNotDismiss() throws {
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        controller.offeringOnScreen = nil
        try presenter.startPresentation(Self.presentation())

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .backedOut? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("A screen without an offering must not qualify")
        }
    }

    func testWorkflowRestoreUsesMappingThatArrivesAfterPresentation() throws {
        var mapping: [String: [String]]?
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { mapping },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        let customerInfo = try Self.customerInfo(activeEntitlements: ["pro"])
        try presenter.startPresentation(Self.presentation())

        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)
        XCTAssertEqual(controller.dismissCallCount, 0)

        mapping = restoreProductEntitlementMapping
        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)

        XCTAssertEqual(controller.dismissCallCount, 1)
        guard case .completed(customerInfo)? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("A late mapping must allow a qualifying restore to complete")
        }
    }

    func testRestoreOfAnEntitlementFromAnUnreferencedOfferingDoesNotDismissWorkflow() throws {
        let presenter = WorkflowPresenter(productEntitlementMappingProvider: {
            ["monthly": ["pro"], "other-product": ["unrelated"]]
        }, presentationStarter: { _, _ in true })
        let workflow = Self.workflow(offerings: [
            makeRestoreOffering(), makeRestoreOffering(identifier: "other", productIdentifier: "other-product")
        ])
        let controller = DismissRecordingPaywallViewController()
        try presenter.startPresentation(Self.presentation(workflow: workflow))

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["unrelated"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .backedOut? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("Unreferenced offerings must not affect restore eligibility")
        }
    }

    func testEntitlementsGrantedByUsesCompoundProductIdentifier() {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)

        XCTAssertEqual(offering.availablePackages.first?.storeProduct.id, "annual:monthly")
        XCTAssertEqual(offering.entitlementsGrantedBy(["annual:monthly": ["pro"]]), [Set(["pro"])])
    }

    func testEntitlementsGrantedByPrefersCompoundMappingOverPlainMapping() {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)

        XCTAssertEqual(
            offering.entitlementsGrantedBy(["annual:monthly": ["pro"], "annual": ["other"]]),
            [Set(["pro"])]
        )
    }

    func testEntitlementsGrantedByFallsBackToPlainIdentifier() {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)

        XCTAssertEqual(offering.entitlementsGrantedBy(["annual": ["pro"]]), [Set(["pro"])])
    }

    func testEntitlementsGrantedByDoesNotFallBackForExplicitlyEmptyCompoundMapping() {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)

        XCTAssertEqual(offering.entitlementsGrantedBy(["annual:monthly": [], "annual": ["other"]]), [])
    }

    func testWorkflowRestoreDismissesForAnOfferedBillingPlanEntitlement() throws {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { ["annual:monthly": ["pro"], "annual": ["other"]] },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController(offering: offering)
        try presenter.startPresentation(Self.presentation(workflow: Self.workflow(offerings: [offering])))

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 1)
        guard case .completed? = presenter.presentationDidDismiss(reason: .navigatedBack) else {
            return XCTFail("Restoring an offered billing-plan entitlement must complete the workflow")
        }
    }

    func testPresentedOfferingsUsesStepOverridesAndScreenFallbacks() throws {
        let screen = try Self.renderablePresentation(customVariables: [:]).workflow.workflow.screens["screen-id"]
        let workflow = PublishedWorkflow(
            id: "workflow", displayName: "Test", initialStepId: "step", singleStepFallbackId: nil,
            steps: [
                "step": makeRestoreStep(
                    id: "step", type: "screen", screenId: "screen-id",
                    paramValues: ["offering": .object(["identifier": .string("override")])]
                ),
                "fallback": makeRestoreStep(id: "fallback", type: "screen", screenId: "screen-id"),
                "duplicate": makeRestoreStep(id: "duplicate", type: "screen", screenId: "screen-id"),
                "missing": makeRestoreStep(
                    id: "missing", type: "screen", screenId: nil,
                    paramValues: ["offering_identifier": .string("missing")]
                )
            ],
            screens: ["screen-id": try XCTUnwrap(screen)]
        )
        let resolved = ResolvedCheckpointWorkflow(
            workflow: workflow, uiConfig: .empty,
            offerings: .preview(offerings: [makeRestoreOffering(), makeRestoreOffering(identifier: "override"),
                                           makeRestoreOffering(identifier: "unreferenced")])
        )

        XCTAssertEqual(Set(resolved.presentedOfferings.map(\.identifier)), ["offering-id", "override"])
        XCTAssertEqual(resolved.presentedOfferings.count, 2)
    }

    func testNavigatingBackAfterRestoreWithoutNewEntitlementsBacksOut() throws {
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        let customerInfo = try Self.customerInfo(activeEntitlements: ["pro"])

        try presenter.startPresentation(Self.presentation(initialActiveEntitlementIdentifiers: ["pro"]))
        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: customerInfo
        )
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        XCTAssertEqual(controller.dismissCallCount, 0)
        guard case .backedOut? = execution else {
            return XCTFail("Expected an unchanged restore not to override back navigation")
        }
    }

    func testNavigatingBackAfterRestoreWithNewEntitlementCompletes() throws {
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { ["monthly": ["pro", "premium"]] },
            presentationStarter: { _, _ in true }
        )
        let controller = DismissRecordingPaywallViewController()
        let customerInfo = try Self.customerInfo(activeEntitlements: ["premium", "pro"])

        try presenter.startPresentation(Self.presentation(initialActiveEntitlementIdentifiers: ["pro"]))
        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: customerInfo
        )
        let execution = presenter.presentationDidDismiss(reason: .navigatedBack)

        XCTAssertEqual(controller.dismissCallCount, 1)
        guard case let .completed(reportedCustomerInfo)? = execution else {
            return XCTFail("Expected a restore that grants a new entitlement to complete")
        }
        XCTAssertEqual(reportedCustomerInfo, customerInfo)
    }

    func testInteractiveDismissalIsNotReportedAsBackingOut() throws {
        let presentation = Self.presentation()
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = PaywallViewController(offering: presentation.workflow.offerings.all["offering-id"])
        let presentationController = UIPresentationController(
            presentedViewController: controller,
            presenting: UIViewController()
        )

        try presenter.startPresentation(presentation)
        controller.presentationControllerWillDismiss(presentationController)
        let execution = presenter.presentationDidDismiss()

        guard case .completed(nil)? = execution else {
            return XCTFail("Expected a dismissed outcome")
        }
    }

    func testPurchaseCallbackPreservesCustomerInfo() throws {
        let presentation = Self.presentation()
        let presenter = WorkflowPresenter { _, _ in true }
        let transaction = StoreTransaction(MockStoreTransaction())

        try presenter.startPresentation(presentation)
        presenter.paywallViewController(
            PaywallViewController(offering: presentation.workflow.offerings.all["offering-id"]),
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: transaction
        )

        let execution = presenter.presentationDidDismiss()

        guard case let .completed(reportedCustomerInfo)? = execution else {
            return XCTFail("Expected a purchased outcome")
        }
        XCTAssertEqual(reportedCustomerInfo, TestData.customerInfo)
    }

    func testWebCheckoutCallbackStagesOutcomeUntilPresentationFinishesDismissing() throws {
        let presentation = Self.presentation()
        let presenter = WorkflowPresenter { _, _ in true }

        try presenter.startPresentation(presentation)
        presenter.paywallViewControllerDidOpenWebCheckout(
            PaywallViewController(offering: presentation.workflow.offerings.all["offering-id"])
        )

        let execution = presenter.presentationDidDismiss()

        guard case .completed(nil)? = execution else {
            return XCTFail("Expected a reported web-checkout outcome")
        }
        XCTAssertNil(presenter.presentationDidDismiss())
    }

    func testPurchaseOutcomeReplacesEarlierWebCheckoutOutcome() throws {
        let presentation = Self.presentation()
        let presenter = WorkflowPresenter { _, _ in true }
        let controller = PaywallViewController(offering: presentation.workflow.offerings.all["offering-id"])
        let transaction = StoreTransaction(MockStoreTransaction())

        try presenter.startPresentation(presentation)
        presenter.paywallViewControllerDidOpenWebCheckout(controller)
        presenter.paywallViewController(
            controller,
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: transaction
        )
        let execution = presenter.presentationDidDismiss()

        guard case let .completed(customerInfo)? = execution else {
            return XCTFail("Expected the later purchase outcome")
        }
        XCTAssertEqual(customerInfo, TestData.customerInfo)
    }

    #if canImport(UIKit) && !os(tvOS) && !os(watchOS)

    func testUnavailablePresentationContextThrowsAndCleansStoredCall() {
        var shouldAcceptPresentation = false
        let presenter = WorkflowPresenter { _, _ in shouldAcceptPresentation }

        XCTAssertThrowsError(
            try presenter.startPresentation(Self.presentation())
        ) { error in
            guard case CheckpointError.presentationContextUnavailable = error else {
                return XCTFail("Expected presentationContextUnavailable, got \(error)")
            }
        }

        shouldAcceptPresentation = true
        XCTAssertNoThrow(try presenter.startPresentation(Self.presentation()))
    }

    func testPresentationSetupErrorIsPropagatedAndCleansStoredCall() {
        let expectedError = NSError(domain: "test", code: 42)
        var presentationError: Error? = expectedError
        let presenter = WorkflowPresenter { _, _ in
            if let presentationError {
                throw presentationError
            }
            return true
        }

        XCTAssertThrowsError(
            try presenter.startPresentation(Self.presentation())
        ) { error in
            XCTAssertEqual(error as NSError, expectedError)
        }

        presentationError = nil
        XCTAssertNoThrow(try presenter.startPresentation(Self.presentation()))
    }

    #endif

    func testCustomVariablesAreKeptWithThePresentedWorkflow() throws {
        let expected: [String: CustomVariableValue] = [
            "name": "Rick",
            "attempt": 2,
            "enabled": true
        ]
        var receivedPresentation: WorkflowPresentationRequest?
        let presenter = WorkflowPresenter { presentation, _ in
            receivedPresentation = presentation
            return true
        }

        try presenter.startPresentation(Self.presentation(customVariables: expected))

        XCTAssertEqual(receivedPresentation?.customVariables, expected)
    }

    func testCustomVariablesAreAppliedToThePaywallViewController() throws {
        let expected: [String: CustomVariableValue] = [
            "name": "Rick",
            "attempt": 2,
            "enabled": true
        ]
        let presenter = WorkflowPresenter { _, _ in true }

        let viewController = try presenter.makePaywallViewController(
            for: Self.renderablePresentation(customVariables: expected),
            gateController: .init()
        )

        XCTAssertEqual(viewController.customVariables, expected)
    }

    func testCheckpointTraceIdReachesTheWorkflowContext() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter { _, _ in true }

        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())

        XCTAssertEqual(viewController.workflowContextForTesting?.traceId, presentation.workflow.traceId)
    }

    func testCheckpointWorkflowPaywallDoesNotAcceptExitOffers() throws {
        let presentation = try Self.renderablePresentation(customVariables: [:])
        let presenter = WorkflowPresenter { _, _ in true }
        let viewController = try presenter.makePaywallViewController(for: presentation, gateController: .init())
        let exitOffering = try XCTUnwrap(presentation.workflow.offerings.all["offering-id"])
        viewController.remoteConfigEnabledForTesting = true

        viewController.simulateWorkflowExitOfferUpdate(exitOffering)
        XCTAssertNil(viewController.exitOfferOfferingForTesting)

        viewController.simulateOfferingBasedExitOfferPrefetchResult(exitOffering)
        XCTAssertNil(viewController.exitOfferOfferingForTesting)
    }

    private func assertRestoreWorkflowEvents(
        initialActiveEntitlements: [String],
        restoredEntitlements: [String],
        shouldDismiss: Bool
    ) async throws {
        for usesDefaultPresenter in [false, true] {
            let presentation = try Self.renderablePresentation(customVariables: [:])
            let controller = DismissRecordingPaywallViewController()
            let delegate = try Self.makeRestoreTrackingDelegate(
                usesDefaultPresenter: usesDefaultPresenter,
                workflow: presentation.workflow, initialActiveEntitlements: initialActiveEntitlements
            )
            let events: Atomic<[WorkflowEvent]> = .init([])
            let tasks: Atomic<[Task<Void, Never>]> = .init([])
            let handler = Self.makeWorkflowEventRecordingHandler(events: events, tasks: tasks)
            let context = WorkflowContext(
                workflow: presentation.workflow.workflow,
                uiConfig: presentation.workflow.uiConfig,
                offerings: .init(offerings: presentation.workflow.offerings, developerProvidedOffering: nil),
                initialOffering: makeRestoreOffering(), presentedOfferingContext: nil
            )
            var workflowDismissalCount = 0
            var dispose: (() -> Void)? = try WorkflowPaywallView(
                context: context, purchaseHandler: handler,
                introEligibilityChecker: .producing(eligibility: .eligible),
                showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
                onDismiss: {
                    workflowDismissalCount += 1
                    controller.dismiss(animated: true, completion: nil)
                },
                presentationBridge: controller.presentationBridgeForTesting
            ).addToHierarchy()
            defer { dispose?() }
            XCTAssertNotNil(controller.presentationBridgeForTesting.displayedOffering)
            delegate.paywallViewController?(
                controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: restoredEntitlements)
            )
            XCTAssertEqual(controller.dismissCallCount, shouldDismiss ? 1 : 0)
            XCTAssertEqual(workflowDismissalCount, shouldDismiss ? 1 : 0)
            XCTAssertFalse(handler.hasPurchasedInSession)
            dispose?()
            dispose = nil
            await expect(controller.presentationBridgeForTesting.hasActiveWorkflow).toEventually(beFalse())
            for task in tasks.value { await task.value }
            let names = events.value.map { event in
                switch event {
                case .stepStarted: return "started"
                case .stepCompleted: return "completed"
                case .close: return "abandoned"
                }
            }
            XCTAssertEqual(names.filter { $0 == "started" }.count, 1)
            XCTAssertEqual(names.filter { $0 == "completed" }.count, 1)
            XCTAssertEqual(names.filter { $0 == "abandoned" }.count, shouldDismiss ? 0 : 1,
                           usesDefaultPresenter ? "Default paywall presenter" : "Workflow presenter")
        }
    }

    private static func makeRestoreTrackingDelegate(
        usesDefaultPresenter: Bool,
        workflow: ResolvedCheckpointWorkflow,
        initialActiveEntitlements: [String]
    ) throws -> PaywallViewControllerDelegate {
        if usesDefaultPresenter {
            let initialCustomerInfo = try Self.customerInfo(activeEntitlements: initialActiveEntitlements)
            let presenter = DefaultPaywallPresenter(
                cachedCustomerInfoProvider: { initialCustomerInfo },
                productEntitlementMappingProvider: { restoreProductEntitlementMapping }
            )
            presenter.prepareForPresentation(params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: makeRestoreOffering(),
                presentationContext: nil
            ))
            return presenter
        }
        let presenter = WorkflowPresenter(
            productEntitlementMappingProvider: { restoreProductEntitlementMapping },
            presentationStarter: { _, _ in true }
        )
        try presenter.startPresentation(Self.presentation(
            workflow: workflow, initialActiveEntitlementIdentifiers: Set(initialActiveEntitlements)
        ))
        return presenter
    }

    private static func makeWorkflowEventRecordingHandler(
        events: Atomic<[WorkflowEvent]>,
        tasks: Atomic<[Task<Void, Never>]>
    ) -> PurchaseHandler {
        let purchases = MockPurchases(
            purchase: { _, _, _ in (nil, TestData.customerInfo, false) },
            restorePurchases: { TestData.customerInfo },
            trackEvent: { _ in },
            customerInfo: { TestData.customerInfo }
        )
        purchases.trackWorkflowEventBlock = { event in events.modify { $0.append(event) } }
        return PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(
                purchases: purchases,
                eventDispatcher: { work in tasks.modify { $0.append(Task { await work() }) } }
            ),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }

    private static func hardGateStep() -> WorkflowStep {
        var step = WorkflowStep(id: "hard", type: "screen", screenId: "screen")
        step.paramValues["gating"] = .object([
            "type": .string("hard"),
            "entitlement_identifiers": .array([.string("pro")])
        ])
        return step
    }

    private static func presentation(
        workflow: ResolvedCheckpointWorkflow? = nil,
        customVariables: [String: CustomVariableValue] = [:],
        initialActiveEntitlementIdentifiers: Set<String> = [],
        errorPresentationHandler: @escaping ErrorPresentationHandler = { _, completion in
            completion.complete()
        }
    ) -> WorkflowPresentationRequest {
        let workflow = workflow ?? self.workflow()
        return WorkflowPresentationRequest(
            checkpointIdentifier: "test_checkpoint",
            workflow: workflow,
            customVariables: customVariables,
            presentationMode: .modalSheet,
            initialActiveEntitlementIdentifiers: initialActiveEntitlementIdentifiers,
            errorPresentationHandler: errorPresentationHandler,
            presentationContext: nil,
            onFlowEvent: nil
        )
    }

    private static func customerInfo(activeEntitlements: [String]) throws -> CustomerInfo {
        return try CheckpointTestFixtures.customerInfo(activeEntitlements: activeEntitlements)
    }

}

@available(iOS 15.0, macOS 12.0, *)
@MainActor
final class DefaultPaywallPresenterTests: TestCase {

    func testExplicitPresentationContextDoesNotFallBackToAnotherScene() throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        var fallbackCallCount = 0
        var receivedError: ErrorPresentationParams?
        let presenter = DefaultPaywallPresenter(presentationViewControllerProvider: {
            fallbackCallCount += 1
            return UIViewController()
        })

        presenter.present(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: Self.offering(),
                errorPresentationHandler: { params, completion in
                    receivedError = params
                    completion.complete()
                },
                presentationContext: .init(scene: scene)
            ),
            completion: { _ in }
        )

        XCTAssertEqual(fallbackCallCount, 0)
        guard case .noPresentationContext? = receivedError?.error as? CheckpointError else {
            return XCTFail("Expected noPresentationContext")
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        XCTAssertTrue(receivedError?.windowScene === scene)
        #endif
    }

    // Missing presentation context: route the startup error before reporting presentation failure.
    func testMissingPresentationContextRoutesErrorBeforeReportingFailure() throws {
        var receivedParams: ErrorPresentationParams?
        var errorCompletion: ErrorPresentationCompletion?
        var presentationResult: PaywallPresentationResult?
        let presenter = DefaultPaywallPresenter(presentationViewControllerProvider: { nil })

        presenter.present(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                customVariables: ["source": "test"],
                offering: Self.offering(),
                errorPresentationHandler: { params, completion in
                    receivedParams = params
                    errorCompletion = completion
                },
                presentationContext: nil
            ),
            completion: { presentationResult = $0 }
        )

        XCTAssertNil(presentationResult)
        XCTAssertEqual(receivedParams?.checkpointIdentifier, "test_checkpoint")
        XCTAssertEqual(receivedParams?.customVariables, ["source": "test"])
        XCTAssertEqual(receivedParams?.kind, .flowCouldNotBeShown)
        let error = try XCTUnwrap(receivedParams?.error as? CheckpointError)
        guard case .noPresentationContext = error else {
            return XCTFail("Expected noPresentationContext, got \(error)")
        }

        errorCompletion?.complete()

        XCTAssertEqual(presentationResult, .failed)
    }

    func testPurchaseErrorIsRoutedWhilePaywallRemainsPresented() {
        var receivedParams: ErrorPresentationParams?
        let presenter = DefaultPaywallPresenter()
        let controller = self.makePaywallViewController()
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        let params = PaywallPresentationParams(
            checkpointIdentifier: "test_checkpoint",
            customVariables: ["source": "test"],
            offering: Self.offering(),
            errorPresentationHandler: { params, _ in receivedParams = params },
            presentationContext: nil
        )

        presenter.prepareForPresentation(params: params)
        presenter.paywallViewController(controller, didFailPurchasingWith: error)

        XCTAssertEqual(receivedParams?.checkpointIdentifier, "test_checkpoint")
        XCTAssertEqual(receivedParams?.customVariables, ["source": "test"])
        XCTAssertEqual(receivedParams?.error as NSError?, error)
        XCTAssertEqual(receivedParams?.kind, .flowActionFailed)
    }

    func testPurchaseCancellationIsNotRoutedToErrorPresenter() {
        var presentationCount = 0
        let presenter = DefaultPaywallPresenter()
        let controller = self.makePaywallViewController()
        presenter.prepareForPresentation(params: .init(
            checkpointIdentifier: "test_checkpoint",
            offering: Self.offering(),
            errorPresentationHandler: { _, _ in presentationCount += 1 },
            presentationContext: nil
        ))

        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(
                domain: ErrorCode.errorDomain,
                code: ErrorCode.purchaseCancelledError.rawValue
            )
        )

        XCTAssertEqual(presentationCount, 0)
    }

    func testCompletionAfterPurchaseErrorKeepsPaywallPresented() {
        var completion: ErrorPresentationCompletion?
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(params: .init(
            checkpointIdentifier: "test_checkpoint",
            offering: Self.offering(),
            errorPresentationHandler: { _, value in completion = value },
            presentationContext: nil
        ))

        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        )
        completion?.complete()

        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    // A later screen failure is an action failure and leaves the current valid screen presented.
    func testCompletionAfterLaterScreenPresentationErrorKeepsPaywallPresented() {
        var receivedParams: ErrorPresentationParams?
        var errorCompletion: ErrorPresentationCompletion?
        var presentationResult: PaywallPresentationResult?
        let presenter = DefaultPaywallPresenter()
        presenter.prepareForPresentation(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: Self.offering(),
                errorPresentationHandler: { params, completion in
                    receivedParams = params
                    errorCompletion = completion
                },
                presentationContext: nil
            ),
            completion: { presentationResult = $0 }
        )
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue)

        presenter.handleWorkflowPresentationError(error, behavior: .keepCurrentScreen)
        errorCompletion?.complete()

        XCTAssertEqual(receivedParams?.kind, .flowActionFailed)
        XCTAssertNil(presentationResult)
    }

    func testErrorPresentationCompletionAfterPaywallDismissalIsIgnored() {
        var completion: ErrorPresentationCompletion?
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(params: .init(
            checkpointIdentifier: "test_checkpoint",
            offering: Self.offering(),
            errorPresentationHandler: { _, value in completion = value },
            presentationContext: nil
        ))

        presenter.paywallViewController(
            controller,
            didFailPurchasingWith: NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)
        )
        presenter.paywallViewControllerWasDismissed(controller)
        completion?.complete()

        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testNewerPaywallErrorPresentationSupersedesEarlierCompletion() throws {
        var completions: [ErrorPresentationCompletion] = []
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(params: .init(
            checkpointIdentifier: "test_checkpoint",
            offering: Self.offering(),
            errorPresentationHandler: { _, completion in completions.append(completion) },
            presentationContext: nil
        ))
        let error = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.purchaseInvalidError.rawValue)

        presenter.paywallViewController(controller, didFailPurchasingWith: error)
        presenter.paywallViewController(controller, didFailPurchasingWith: error)

        let firstCompletion = try XCTUnwrap(completions.first)
        let secondCompletion = try XCTUnwrap(completions.last)
        XCTAssertFalse(firstCompletion === secondCompletion)
        firstCompletion.complete()
        XCTAssertEqual(controller.dismissCallCount, 0)
        secondCompletion.complete()
        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    // A terminal rendering error releases the presentation only after the paywall finishes dismissing.
    func testTerminalWorkflowErrorCompletesOnlyAfterPaywallDismissal() throws {
        var errorCompletion: ErrorPresentationCompletion?
        var result: PaywallPresentationResult?
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: Self.offering(),
                errorPresentationHandler: { params, completion in
                    XCTAssertEqual(params.kind, .flowCouldNotBeShown)
                    errorCompletion = completion
                },
                presentationContext: nil
            ),
            completion: { result = $0 },
            presentedViewController: controller
        )

        presenter.handleWorkflowPresentationError(
            NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue),
            behavior: .endFlow
        )
        try XCTUnwrap(errorCompletion).complete()

        XCTAssertEqual(controller.dismissCallCount, 1)
        XCTAssertNil(result)

        presenter.paywallViewControllerWasDismissed(controller)

        XCTAssertEqual(result, .failed)
    }

    // A successful purchase takes precedence over a later terminal rendering error.
    func testPurchaseTakesPrecedenceOverLaterTerminalWorkflowError() throws {
        var errorCompletion: ErrorPresentationCompletion?
        var result: PaywallPresentationResult?
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: Self.offering(),
                errorPresentationHandler: { _, completion in errorCompletion = completion },
                presentationContext: nil
            ),
            completion: { result = $0 },
            presentedViewController: controller
        )

        presenter.paywallViewController(
            controller,
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: nil
        )
        presenter.handleWorkflowPresentationError(
            NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue),
            behavior: .endFlow
        )
        try XCTUnwrap(errorCompletion).complete()
        presenter.paywallViewControllerWasDismissed(controller)

        XCTAssertEqual(result, .continued)
    }

    // A successful restore takes precedence over a later terminal rendering error.
    func testRestoreTakesPrecedenceOverLaterTerminalWorkflowError() throws {
        var errorCompletion: ErrorPresentationCompletion?
        var result: PaywallPresentationResult?
        let presenter = DefaultPaywallPresenter(
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: ["pro"]) },
            productEntitlementMappingProvider: { ["monthly": ["pro", "premium"]] }
        )
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(
            params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: Self.offering(),
                errorPresentationHandler: { _, completion in errorCompletion = completion },
                presentationContext: nil
            ),
            completion: { result = $0 },
            presentedViewController: controller
        )

        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        )
        presenter.handleWorkflowPresentationError(
            NSError(domain: ErrorCode.errorDomain, code: ErrorCode.configurationError.rawValue),
            behavior: .endFlow
        )
        try XCTUnwrap(errorCompletion).complete()
        presenter.paywallViewControllerWasDismissed(controller)

        XCTAssertEqual(result, .continued)
    }

    func testNavigatingBackWithoutPurchaseOrRestoreReportsNavigatedBack() {
        let presenter = DefaultPaywallPresenter()

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
    }

    func testPurchaseTakesPrecedenceOverNavigatingBack() {
        let presenter = DefaultPaywallPresenter()
        let controller = self.makePaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)

        delegate.paywallViewController?(
            controller,
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: nil
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
    }

    func testRestoreWithNewEntitlementTakesPrecedenceOverNavigatingBack() throws {
        let presenter = DefaultPaywallPresenter(
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: ["pro"]) },
            productEntitlementMappingProvider: { ["monthly": ["pro", "premium"]] }
        )
        let controller = DismissRecordingPaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
        XCTAssertEqual(controller.dismissCallCount, 1)
    }

    func testRestoreWithoutAnOfferedEntitlementDoesNotDismissPaywall() throws {
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: { restoreProductEntitlementMapping })
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(params: Self.presentationParams)

        presenter.paywallViewController(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["unrelated"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
    }

    func testPaywallRestoreDismissesForAnOfferedBillingPlanEntitlement() throws {
        let offering = makeRestoreOffering(productIdentifier: "annual", installmentsInfo: restoreMonthlyInstallments)
        let presenter = DefaultPaywallPresenter(
            productEntitlementMappingProvider: { ["annual:monthly": ["pro"], "annual": ["other"]] }
        )
        let controller = DismissRecordingPaywallViewController(offering: offering)
        presenter.prepareForPresentation(params: .init(
            checkpointIdentifier: "test_checkpoint",
            offering: offering,
            presentationContext: nil
        ))

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 1)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
    }

    func testRestoreRequiresACompleteOfferedProductEntitlementSet() throws {
        for scenario in restoreEntitlementSetScenarios {
            let presenter = DefaultPaywallPresenter(
                cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: scenario.state.before) },
                productEntitlementMappingProvider: { ["monthly": scenario.offered, "annual": ["extra", "bonus"]] }
            )
            let controller = DismissRecordingPaywallViewController(
                offering: makeRestoreOfferingWithMultipleProducts()
            )
            presenter.prepareForPresentation(params: .init(
                checkpointIdentifier: "test_checkpoint",
                offering: makeRestoreOfferingWithMultipleProducts(),
                presentationContext: nil
            ))

            presenter.paywallViewController(
                controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: scenario.state.after)
            )

            XCTAssertEqual(controller.dismissCallCount, scenario.closes ? 1 : 0, scenario.name)
            XCTAssertEqual(
                presenter.presentationResult(dismissalReason: .navigatedBack),
                scenario.closes ? .continued : .navigatedBack,
                scenario.name
            )
        }
    }

    func testFallbackPaywallPublishesRestoreResultWithAndWithoutActiveSubscription() async throws {
        for hasActiveSubscription in [true, false] {
            let customerInfo = try makeCustomerInfo(
                activeEntitlements: hasActiveSubscription ? ["pro"] : [],
                activeSubscriptionProductIdentifiers: hasActiveSubscription ? ["pro-product"] : []
            )
            let purchases = MockPurchases { _, _, _ in
                (transaction: nil, customerInfo: customerInfo, userCancelled: false)
            } restorePurchases: {
                customerInfo
            } trackEvent: { _ in
            } customerInfo: {
                customerInfo
            }
            let handler = PurchaseHandler(
                purchases: purchases,
                eventTracker: .init(purchases: purchases, eventDispatcher: PaywallEventTrackerTestDispatcher.value),
                onNativeCheckoutCancelled: { _, _, _, _ in }
            )
            let view = DefaultPaywallView(handler: handler, offering: makeRestoreOffering())

            await view.restorePurchases()

            XCTAssertEqual(handler.restoredCustomerInfo?.customerInfo, customerInfo)
            XCTAssertEqual(handler.restoredCustomerInfo?.success, hasActiveSubscription)
        }
    }

    func testRestoreWithoutMappingDoesNotDismissPaywall() throws {
        let presenter = DefaultPaywallPresenter()
        let controller = DismissRecordingPaywallViewController()
        presenter.prepareForPresentation(params: Self.presentationParams)

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
    }

    func testPaywallRestoreUsesMappingThatArrivesAfterPresentation() throws {
        var mapping: [String: [String]]?
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: { mapping })
        let controller = DismissRecordingPaywallViewController()
        let customerInfo = try Self.customerInfo(activeEntitlements: ["pro"])
        presenter.prepareForPresentation(params: Self.presentationParams)

        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)
        XCTAssertEqual(controller.dismissCallCount, 0)

        mapping = restoreProductEntitlementMapping
        presenter.paywallViewController(controller, didFinishRestoringWith: customerInfo)

        XCTAssertEqual(controller.dismissCallCount, 1)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
    }

    func testPaywallRestoreUsesTheActiveWorkflowOfferingInsteadOfTheOriginalOffering() throws {
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: {
            ["monthly": ["pro"], "annual": ["other"]]
        })
        let controller = DismissRecordingPaywallViewController()
        controller.offeringOnScreen = makeRestoreOffering(identifier: "other", productIdentifier: "annual")
        presenter.prepareForPresentation(params: Self.presentationParams)

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )
        XCTAssertEqual(controller.dismissCallCount, 0)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["other"])
        )
        XCTAssertEqual(controller.dismissCallCount, 1)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
    }

    func testPaywallRestoreOnContentOnlyWorkflowScreenDoesNotDismiss() throws {
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: { restoreProductEntitlementMapping })
        let controller = DismissRecordingPaywallViewController()
        controller.offeringOnScreen = nil
        presenter.prepareForPresentation(params: Self.presentationParams)

        presenter.paywallViewController(
            controller, didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(controller.dismissCallCount, 0)
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
    }

    func testRestoreWithoutNewEntitlementDoesNotOverrideNavigatingBack() throws {
        let presenter = DefaultPaywallPresenter(
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: ["pro"]) },
            productEntitlementMappingProvider: { restoreProductEntitlementMapping }
        )
        let controller = DismissRecordingPaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testRestoreWithoutNewEntitlementDoesNotOverrideClose() throws {
        let presenter = DefaultPaywallPresenter(
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: ["pro"]) },
            productEntitlementMappingProvider: { restoreProductEntitlementMapping }
        )
        let controller = DismissRecordingPaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .close), .closed)
        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testRestoreTreatsActiveEntitlementsAsNewWithoutCachedCustomerInfo() throws {
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: { restoreProductEntitlementMapping })
        let controller = DismissRecordingPaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: ["pro"])
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)
        XCTAssertEqual(controller.dismissCallCount, 1)
    }

    func testRestoreWithoutActiveEntitlementsDoesNotOverrideBackWhenCacheIsMissing() throws {
        let presenter = DefaultPaywallPresenter(productEntitlementMappingProvider: { restoreProductEntitlementMapping })
        let controller = DismissRecordingPaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishRestoringWith: try Self.customerInfo(activeEntitlements: [])
        )

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
        XCTAssertEqual(controller.dismissCallCount, 0)
    }

    func testPreparingForAnotherPresentationResetsTheRecordedOutcome() {
        let presenter = DefaultPaywallPresenter()
        let controller = self.makePaywallViewController()
        let delegate: PaywallViewControllerDelegate = presenter

        presenter.prepareForPresentation(params: Self.presentationParams)
        delegate.paywallViewController?(
            controller,
            didFinishPurchasingWith: TestData.customerInfo,
            transaction: nil
        )
        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .continued)

        presenter.prepareForPresentation(params: Self.presentationParams)

        XCTAssertEqual(presenter.presentationResult(dismissalReason: .navigatedBack), .navigatedBack)
    }

    func testMatchedOfferingReceivesCustomVariables() {
        let controller = makeDefaultCheckpointPaywallViewController(
            params: .init(
                checkpointIdentifier: "checkout",
                customVariables: ["tier": .string("gold")],
                offering: Self.offering(),
                presentationContext: nil
            )
        )

        XCTAssertEqual(controller.customVariables["tier"], .string("gold"))
    }

    func testDefaultCheckpointPaywallDoesNotAcceptExitOffers() throws {
        let offering = Offering(
            identifier: "offering-id",
            serverDescription: "Test offering",
            availablePackages: [],
            webCheckoutUrl: nil
        )
        let controller = makeDefaultCheckpointPaywallViewController(
            params: .init(
                checkpointIdentifier: "checkpoint",
                customVariables: [:],
                offering: offering,
                presentationContext: nil
            )
        )
        controller.remoteConfigEnabledForTesting = true

        controller.simulateWorkflowExitOfferUpdate(offering)
        XCTAssertNil(controller.exitOfferOfferingForTesting)

        controller.simulateOfferingBasedExitOfferPrefetchResult(offering)
        XCTAssertNil(controller.exitOfferOfferingForTesting)
    }
    private func makePaywallViewController() -> PaywallViewController {
        return PaywallViewController(
            offering: Offering(
                identifier: "offering-id",
                serverDescription: "Test offering",
                availablePackages: [],
                webCheckoutUrl: nil
            )
        )
    }

    private static func offering() -> Offering {
        return makeRestoreOffering()
    }

    private static var presentationParams: PaywallPresentationParams {
        return .init(
            checkpointIdentifier: "test_checkpoint",
            offering: Self.offering(),
            presentationContext: nil
        )
    }

    private static func customerInfo(activeEntitlements: [String]) throws -> CustomerInfo {
        return try CheckpointTestFixtures.customerInfo(activeEntitlements: activeEntitlements)
    }

}

private let restoreEntitlementSetScenarios: [
    (name: String, offered: [String], state: (before: [String], after: [String]), closes: Bool)
] = [
    ("Partial set", ["pro", "premium"], ([], ["pro"]), false),
    ("Complete set", ["pro", "premium"], ([], ["pro", "premium"]), true),
    ("Completes partially owned set", ["pro", "premium"], (["pro"], ["pro", "premium"]), true),
    ("Already owns complete set", ["pro", "premium"], (["pro", "premium"], ["pro", "premium"]), false),
    ("Only unrelated entitlement is new", ["pro", "premium"],
     (["pro", "premium"], ["pro", "premium", "other"]), false),
    ("Missing entitlement despite unrelated grant", ["pro", "premium"], ([], ["pro", "other"]), false),
    ("Empty product mapping", [], ([], ["pro"]), false),
    ("Complete second product only", ["pro", "premium"], ([], ["extra", "bonus"]), true),
    ("Partial second product", ["pro", "premium"], ([], ["extra"]), false),
    ("Partial sets from different products", ["pro", "premium"], ([], ["pro", "extra"]), false),
    ("Already owned product and partial new product", ["pro", "premium"],
     (["pro", "premium"], ["pro", "premium", "extra"]), false)
]

private let restoreMonthlyInstallments = InstallmentsInfo(
    commitmentInstallmentsCount: 12,
    commitmentInstallmentPeriod: SubscriptionPeriod(value: 1, unit: .month),
    installmentBillingPrice: 1.99,
    installmentBillingDisplayPrice: "$1.99",
    commitmentTotalPeriod: SubscriptionPeriod(value: 1, unit: .year),
    commitmentTotalPrice: 23.88,
    commitmentTotalDisplayPrice: "$23.88",
    billingPlanType: .monthly
)

private func makeRestoreOfferingWithMultipleProducts() -> Offering {
    let offerings = [makeRestoreOffering(), makeRestoreOffering(productIdentifier: "annual")]
    return Offering(
        identifier: "offering-id", serverDescription: "Multiple products",
        availablePackages: offerings.flatMap(\.availablePackages), webCheckoutUrl: nil
    )
}

private func makeCustomerInfo(
    activeEntitlements: [String],
    activeSubscriptionProductIdentifiers: [String] = []
) throws -> CustomerInfo {
    let infos = Dictionary(uniqueKeysWithValues: activeEntitlements.map { identifier in
        (
            identifier,
            EntitlementInfo(
                identifier: identifier,
                isActive: true,
                willRenew: true,
                periodType: .normal,
                latestPurchaseDate: Date(timeIntervalSince1970: 0),
                expirationDate: Date(timeIntervalSince1970: 4_102_444_800),
                store: .appStore,
                productIdentifier: "\(identifier)-product",
                isSandbox: true,
                ownershipType: .purchased
            )
        )
    })

    return CustomerInfo(
        entitlements: EntitlementInfos(entitlements: infos),
        expirationDatesByProductId: Dictionary(uniqueKeysWithValues: activeSubscriptionProductIdentifiers.map {
            ($0, Date(timeIntervalSince1970: 4_102_444_800))
        }),
        requestDate: Date(timeIntervalSince1970: 0),
        firstSeen: Date(timeIntervalSince1970: 0),
        originalAppUserId: "test-user"
    )
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private final class DismissRecordingPaywallViewController: PaywallViewController {

    private(set) var dismissCallCount = 0
    var offeringOnScreen: Offering?

    override var displayedOffering: Offering? { self.offeringOnScreen }

    init(offering: Offering = makeRestoreOffering()) {
        self.offeringOnScreen = offering
        super.init(
            content: .offering(offering),
            fonts: DefaultPaywallFontProvider(),
            displayCloseButton: false,
            shouldBlockTouchEvents: false,
            performPurchase: nil,
            performRestore: nil,
            dismissRequestedHandler: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)?) {
        self.dismissCallCount += 1
        completion?()
    }

}

#endif
