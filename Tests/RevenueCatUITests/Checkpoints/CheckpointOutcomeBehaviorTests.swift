//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointOutcomeBehaviorTests.swift
//
//  Created by Rick van der Linden.
//

@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import XCTest

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointOutcomeBehaviorTests: TestCase {

    // Unknown checkpoint: invoke the callback with nil and do not invoke the error presenter.
    func testUnknownCheckpoint() async {
        await self.assertCompletedWithNil(.noAction(.unknownCheckpoint))
    }

    // No matching rule: invoke the callback with nil and do not invoke the error presenter.
    func testNoMatchingRule() async {
        await self.assertCompletedWithNil(.noAction(.noMatch))
    }

    // Invalid checkpoint identifier: invoke the error presenter and do not invoke the callback.
    func testInvalidCheckpointIdentifier() async {
        await self.assertInvalidCheckpointIdentifier("bad id!")
    }

    func testWhitespaceOnlyIdentifierIsRejected() async {
        await self.assertInvalidCheckpointIdentifier(" \n\t")
    }

    // Checkpoint resolution failure: invoke the error presenter and do not invoke the callback.
    func testResolutionFailure() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 1)
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager { _, _ in
            throw expectedError
        }

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
    }

    func testResolutionAndErrorPresentationUseNormalizedIdentifier() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 1)
        let errorPresenter = ErrorPresentationRecorder()
        var resolvedIdentifiers: [String] = []
        let manager = CheckpointsManager { identifier, _ in
            resolvedIdentifiers.append(identifier)
            throw expectedError
        }

        let result = await manager.checkpointForCallback(
            identifier: "\u{0085}1Chec\u{212A}out\u{001C}",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        XCTAssertEqual(resolvedIdentifiers, ["1checkout"])
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "1checkout")
    }

    // Customer information read failure: invoke the error presenter and do not invoke the callback.
    func testCustomerInfoReadFailure() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 2)
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            customerInfoProvider: { throw expectedError }
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
    }

    // Configuration unavailable: invoke the error presenter and do not invoke the callback.
    func testConfigurationUnavailable() async {
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager { _, _ in .noAction(.configurationUnavailable) }

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(
            (errorPresenter.presentations.first?.error as NSError?)?.code,
            ErrorCode.configurationError.rawValue
        )
    }

    // Presentation startup failure: invoke the error presenter and do not invoke the callback.
    func testPresentationStartupFailure() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 2)
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: FailingCheckpointPresenter(error: expectedError)
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
    }

    #if canImport(UIKit) && !os(tvOS) && !os(watchOS)
    // Default Offering startup failure: invoke the error presenter with the concrete error and suppress the callback.
    func testDefaultOfferingStartupFailure() async {
        let errorPresenter = ErrorPresentationRecorder()
        let presenter = CheckpointPresenter(
            workflowPresenter: WorkflowPresenter(),
            defaultPaywallPresenter: DefaultPaywallPresenter(presentationViewControllerProvider: { nil })
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            checkpointPresenter: presenter
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(
            (errorPresenter.presentations.first?.error as NSError?)?.localizedDescription,
            CheckpointError.noPresentationContext.localizedDescription
        )
    }
    #endif

    // Terminal workflow error: invoke the during-Flow error presenter and do not invoke the callback.
    func testTerminalWorkflowError() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 3)
        let listener = RecordingCheckpointListener()
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: TerminalErrorCheckpointPresenter(error: expectedError)
        )
        manager.addCheckpointListener(listener)

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        XCTAssertEqual(errorPresenter.presentations.count, 1)
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
        XCTAssertEqual(errorPresenter.presentations.first?.kind, .flowActionFailed)
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.matchedFlow), .error])
        guard case let .error(event)? = listener.events.last else {
            return XCTFail("Expected a terminal listener error")
        }
        XCTAssertEqual(event.error as NSError, expectedError)
        XCTAssertEqual(event.failureKind, .flowActionFailed)
    }

    func testRecoverableErrorCanBeFollowedByCompletion() async {
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: TerminalErrorCheckpointPresenter(
                error: NSError(domain: "test", code: 1),
                recover: true
            )
        )
        manager.addCheckpointListener(listener)
        let presenter = ErrorPresentationRecorder()

        _ = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: presenter)
        )

        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.matchedFlow), .error, .completed])
        XCTAssertEqual(presenter.presentations.count, 1)
    }

    // Terminal custom paywall error: invoke the during-Flow error presenter and do not invoke the callback.
    func testTerminalCustomPaywallError() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 4)
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager { _, _ in
            .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil)
        }

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: .init(
                paywallPresenter: { params, completion in
                    params.errorPresentationHandler?(
                        .init(
                            checkpointIdentifier: params.checkpointIdentifier,
                            error: expectedError,
                            customVariables: params.customVariables,
                            kind: .flowActionFailed,
                            presentationContext: params.presentationContext
                        ),
                        .init { completion(.failed) }
                    )
                },
                errorPresenter: { params, completion in
                    errorPresenter.presentations.append(params)
                    completion.complete()
                }
            )
        )

        self.assertSuppressed(result)
        XCTAssertEqual(errorPresenter.presentations.count, 1)
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
        XCTAssertEqual(errorPresenter.presentations.first?.kind, .flowActionFailed)
    }

    // Completed Flow with a newly active entitlement: invoke the callback with that entitlement.
    func testFlowCompletesWithObtainedEntitlement() async throws {
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: OutcomeCheckpointPresenter(
                outcome: .completed(
                    customerInfo: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
                )
            ),
            customerInfoProvider: {
                try Self.customerInfo(activeEntitlements: ["pro"])
            }
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected the callback to be invoked")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
        XCTAssertNotNil(checkpointResult.customer)
        XCTAssertTrue(errorPresenter.presentations.isEmpty)
    }

    // Completed Flow with only previously active entitlements: invoke the callback with an empty result.
    func testFlowCompletesWithoutObtainedEntitlement() async throws {
        let errorPresenter = ErrorPresentationRecorder()
        let customerInfo = try Self.customerInfo(activeEntitlements: ["premium"])
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: OutcomeCheckpointPresenter(outcome: .completed(customerInfo: customerInfo)),
            customerInfoProvider: { customerInfo }
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected the callback to be invoked")
        }
        XCTAssertTrue(checkpointResult.flow?.obtainedEntitlements.isEmpty == true)
        XCTAssertEqual(checkpointResult.customer, customerInfo)
        XCTAssertTrue(errorPresenter.presentations.isEmpty)
    }

    // Post-Flow synchronization failure: invoke the after-Flow error presenter, then callback with an empty result.
    func testPostFlowSynchronizationFailure() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 5)
        let listener = RecordingCheckpointListener()
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            checkpointPresenter: OutcomeCheckpointPresenter(
                outcome: .synchronizationFailed(expectedError)
            )
        )
        manager.addCheckpointListener(listener)

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected the callback to be invoked")
        }
        XCTAssertTrue(checkpointResult.flow?.obtainedEntitlements.isEmpty == true)
        XCTAssertTrue(checkpointResult.flow?.obtainedProducts.isEmpty == true)
        XCTAssertEqual(checkpointResult.customer, try Self.customerInfo(activeEntitlements: []))
        XCTAssertEqual(errorPresenter.presentations.count, 1)
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
        XCTAssertEqual(errorPresenter.presentations.first?.kind, .flowResultSyncFailed)
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.matchedFlow), .error, .completed])
        guard case let .completed(event)? = listener.events.last else {
            return XCTFail("Expected listener completion with the fallback result")
        }
        XCTAssertEqual(event.result.customer, checkpointResult.customer)
    }

    // Ad step without a registered ad presenter: do not invoke the callback or the error presenter.
    func testAdStepWithoutAdPresenter() async {
        let errorPresenter = ErrorPresentationRecorder()
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                .matchedAd(ResolvedAdStep(
                    adIdentifier: "ad-unit",
                    mediator: MediatorName(rawValue: "admob"),
                    adFormat: .interstitial,
                    rewardVerificationEnabled: true
                ))
            }
        )
        manager.addCheckpointListener(listener)

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        XCTAssertTrue(errorPresenter.presentations.isEmpty)
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.matchedAd)])
    }

    // Ad that could not be shown: invoke the error presenter and do not invoke the callback, like a flow that
    // could not be shown.
    func testAdPresentationFailure() async {
        let expectedError = NSError(domain: "CheckpointOutcomeBehaviorTests", code: 6)
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                .matchedAd(ResolvedAdStep(
                    adIdentifier: "ad-unit",
                    mediator: MediatorName(rawValue: "admob"),
                    adFormat: .interstitial,
                    rewardVerificationEnabled: true
                ))
            }
        )
        manager.adPresenter = FailingAdPresenter(error: expectedError)

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: "soft_paywall")
        XCTAssertEqual(errorPresenter.presentations.first?.error as NSError?, expectedError)
    }

    private func assertCompletedWithNil(
        _ resolution: CheckpointResolution,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager { _, _ in resolution }

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: self.params(errorPresenter: errorPresenter)
        )

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected the callback to be invoked", file: file, line: line)
        }
        XCTAssertNil(checkpointResult.flow, file: file, line: line)
        XCTAssertEqual(checkpointResult.customer, try Self.customerInfo(activeEntitlements: []), file: file, line: line)
        XCTAssertTrue(errorPresenter.presentations.isEmpty, file: file, line: line)
    }

    private func assertInvalidCheckpointIdentifier(_ identifier: String) async {
        let expectedMessage = "Dropping invalid checkpoint identifier '\(identifier)'. " +
            "After trimming and lowercasing, identifiers must be 1 to 255 characters long " +
            "and contain only ASCII letters, numbers, underscores, and hyphens."
        let errorPresenter = ErrorPresentationRecorder()
        let manager = CheckpointsManager { _, _ in
            XCTFail("Invalid identifiers must not reach resolution")
            return .noAction(.noMatch)
        }

        let result = await manager.checkpointForCallback(
            identifier: identifier,
            params: self.params(errorPresenter: errorPresenter)
        )

        self.assertSuppressed(result)
        self.assertTerminalErrorWasPresented(by: errorPresenter, checkpointIdentifier: identifier)
        let error = errorPresenter.presentations.first?.error as NSError?
        XCTAssertEqual(error?.code, ErrorCode.configurationError.rawValue)
        XCTAssertEqual(error?.localizedDescription, expectedMessage)
        self.logger.verifyMessageWasLogged(expectedMessage, level: .error, expectedCount: 1)
    }

    private func assertSuppressed(
        _ result: CheckpointCallbackResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .suppressed = result else {
            return XCTFail("Expected the callback not to be invoked", file: file, line: line)
        }
    }

    private func assertTerminalErrorWasPresented(
        by errorPresenter: ErrorPresentationRecorder,
        checkpointIdentifier: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(errorPresenter.presentations.count, 1, file: file, line: line)
        XCTAssertEqual(
            errorPresenter.presentations.first?.checkpointIdentifier,
            checkpointIdentifier,
            file: file,
            line: line
        )
        XCTAssertEqual(errorPresenter.presentations.first?.kind, .flowCouldNotBeShown, file: file, line: line)
        XCTAssertEqual(
            errorPresenter.presentations.first?.customVariables,
            ["source": "test"],
            file: file,
            line: line
        )
    }

    private func params(errorPresenter: ErrorPresentationRecorder) -> CheckpointCallParams {
        return .init(
            customVariables: ["source": "test"],
            errorPresenter: { params, completion in
                errorPresenter.presentations.append(params)
                completion.complete()
            }
        )
    }

    private static func workflow() -> ResolvedCheckpointWorkflow {
        return ResolvedCheckpointWorkflow(
            workflow: PublishedWorkflow(
                id: "workflow-id",
                displayName: "Test",
                initialStepId: "step-id",
                singleStepFallbackId: nil,
                steps: ["step-id": WorkflowStep(id: "step-id", type: "screen", screenId: nil)],
                screens: [:]
            ),
            uiConfig: .empty,
            offerings: .preview(offerings: [])
        )
    }

    private static func offering() -> Offering {
        return Offering(
            identifier: "offering-id",
            serverDescription: "Test offering",
            availablePackages: [],
            webCheckoutUrl: nil
        )
    }

    fileprivate static func customerInfo(activeEntitlements: [String]) throws -> CustomerInfo {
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
            requestDate: Date(timeIntervalSince1970: 0),
            firstSeen: Date(timeIntervalSince1970: 0),
            originalAppUserId: "test-user"
        )
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManager {

    convenience init(
        resolveCheckpoint: @escaping (String, CheckpointCallParams) async throws -> CheckpointResolution,
        checkpointPresenter: CheckpointPresenterType? = nil,
        customerInfoProvider: @escaping CustomerInfoProvider = {
            try CheckpointOutcomeBehaviorTests.customerInfo(activeEntitlements: [])
        },
        cachedCustomerInfoProvider: @escaping CachedCustomerInfoProvider = { nil }
    ) {
        self.init(
            appUserIDProvider: { "test-user" },
            resolveCheckpoint: resolveCheckpoint,
            customerInfoProvider: customerInfoProvider,
            checkpointPresenter: checkpointPresenter,
            cachedCustomerInfoProvider: cachedCustomerInfoProvider
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class ErrorPresentationRecorder: @unchecked Sendable {
    var presentations: [ErrorPresentationParams] = []
}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class FailingAdPresenter: AdPresenter {

    private let error: NSError

    init(error: NSError) {
        self.error = error
    }

    func present(params: AdPresentationParams, completion: @escaping AdPresentationCompletion) {
        completion(.failed(error: self.error))
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class FailingCheckpointPresenter: CheckpointPresenterType {

    private let error: any Error

    init(error: any Error) {
        self.error = error
    }

    func presentWorkflow(_ presentation: WorkflowPresentationRequest) async throws -> CheckpointPresentationOutcome {
        throw self.error
    }

    func presentOffering(
        params: PaywallPresentationParams,
        globalPaywallPresenter: PaywallPresenter?,
        localPaywallPresentationHandler: PaywallPresentationHandler?
    ) async throws -> CheckpointPresentationOutcome {
        throw self.error
    }

    func presentAd(
        _ presentation: AdPresentationRequest,
        adPresenter: AdPresenter
    ) async throws -> CheckpointPresentationOutcome {
        throw self.error
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class OutcomeCheckpointPresenter: CheckpointPresenterType {

    private let outcome: CheckpointPresentationOutcome

    init(outcome: CheckpointPresentationOutcome) {
        self.outcome = outcome
    }

    func presentWorkflow(_ presentation: WorkflowPresentationRequest) async throws -> CheckpointPresentationOutcome {
        return self.outcome
    }

    func presentOffering(
        params: PaywallPresentationParams,
        globalPaywallPresenter: PaywallPresenter?,
        localPaywallPresentationHandler: PaywallPresentationHandler?
    ) async throws -> CheckpointPresentationOutcome {
        return self.outcome
    }

    func presentAd(
        _ presentation: AdPresentationRequest,
        adPresenter: AdPresenter
    ) async throws -> CheckpointPresentationOutcome {
        return self.outcome
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class TerminalErrorCheckpointPresenter: CheckpointPresenterType {

    private let error: any Error
    private let recover: Bool

    init(error: any Error, recover: Bool = false) {
        self.error = error
        self.recover = recover
    }

    func presentWorkflow(_ presentation: WorkflowPresentationRequest) async throws -> CheckpointPresentationOutcome {
        await withCheckedContinuation { continuation in
            presentation.errorPresentationHandler(
                .init(
                    checkpointIdentifier: presentation.checkpointIdentifier,
                    error: self.error,
                    customVariables: presentation.customVariables,
                    kind: .flowActionFailed,
                    presentationContext: presentation.presentationContext
                ),
                .init { continuation.resume() }
            )
        }
        return self.recover ? .completed(customerInfo: nil) : .failed
    }

    func presentOffering(
        params: PaywallPresentationParams,
        globalPaywallPresenter: PaywallPresenter?,
        localPaywallPresentationHandler: PaywallPresentationHandler?
    ) async throws -> CheckpointPresentationOutcome {
        return .failed
    }

    func presentAd(
        _ presentation: AdPresentationRequest,
        adPresenter: AdPresenter
    ) async throws -> CheckpointPresentationOutcome {
        return .failed
    }

}
