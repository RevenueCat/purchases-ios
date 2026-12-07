//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesCheckpointEventsTests.swift

import Nimble
import XCTest

@_spi(Internal) @testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class PurchasesCheckpointEventsTests: BasePurchasesTests {

    private static let hitDate = Date(timeIntervalSince1970: 1_699_270_688.995)

    override func setUpWithError() throws {
        try super.setUpWithError()
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
    }

    func testResolvingCheckpointTracksHit() async throws {
        self.setUpCheckpointPurchases()

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete", params: .init(), traceID: "trace-id"
        )

        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.identifier) == "onboarding_complete"
        expect(event.data.date) == Self.hitDate
        expect(event.data.checkpointType) == .custom
    }

    /// The hit is what tells the backend the checkpoint exists, so it has to be reported even when the SDK
    /// has nothing configured to resolve it to.
    func testTracksHitWhenNoWorkflowResolves() async throws {
        self.setUpCheckpointPurchases()

        let resolution = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete",
            params: .init(),
            traceID: "trace-id"
        )

        guard case .noAction(.configurationUnavailable) = resolution else {
            fail("Expected resolution to report no action, got \(resolution)")
            return
        }
        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.result) == .configurationUnavailable
    }

    func testTracksStandardCheckpointHitWhenNoWorkflowResolves() async throws {
        self.setUpCheckpointPurchases()

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "app_foregrounded",
            params: .init(customVariables: [:], checkpointType: .standard),
            traceID: "standard-trace"
        )

        let event = try await self.singleTrackedCheckpointEvent()
        let storedEvent = try XCTUnwrap(StoredFeatureEvent(
            event: event,
            userID: "test_user",
            feature: .checkpoints,
            appSessionID: UUID(),
            eventDiscriminator: nil
        ))
        let request = try XCTUnwrap(FeatureEventsRequest.CheckpointEvent(storedEvent: storedEvent))
        let json = try XCTUnwrap(String(bytes: JSONEncoder().encode(request), encoding: .utf8))
        expect(json).to(contain("\"identifier\":\"app_foregrounded\""))
        expect(json).to(contain("\"checkpoint_type\":\"standard\""))
        expect(request.result) == "configuration_unavailable"
    }

    func testTracksWhatTheCheckpointResolvedTo() async throws {
        self.setUpCheckpointPurchases(resolver: MatchingCheckpointWorkflowResolver())

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete", params: .init(), traceID: "trace-id"
        )

        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.result) == .returnData
        expect(event.data.offeringID) == "onboarding"
        expect(event.data.checkpointRuleID) == "rule_123"
    }

    func testResolvesAndTracksTheLowercasedIdentifierWithTheInvocationTraceId() async throws {
        let resolver = RecordingCheckpointWorkflowResolver()
        self.setUpCheckpointPurchases(resolver: resolver)
        let traceID = "trace-from-invocation"

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "Onboarding_Complete",
            params: .init(),
            traceID: traceID
        )

        let event = try await self.singleTrackedCheckpointEvent()
        expect(resolver.resolvedIdentifiers.value) == ["onboarding_complete"]
        expect(event.data.identifier) == "onboarding_complete"
        expect(event.data.traceID) == traceID
    }

    /// The backend joins the hit to the workflow run it started on this id.
    func testHitSharesTheTraceIdOfTheWorkflowItStarts() async throws {
        self.setUpCheckpointPurchases(resolver: WorkflowCheckpointWorkflowResolver())

        let resolution = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete",
            params: .init(),
            traceID: "trace-id"
        )

        guard case let .matchedWorkflow(workflow) = resolution else {
            fail("Expected a matched workflow, got \(resolution)")
            return
        }
        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.traceID) == workflow.traceId
    }

    func testSeparateCheckpointInvocationsTrackDistinctTraceIds() async throws {
        self.setUpCheckpointPurchases()
        let params = CheckpointParams()

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete", params: params, traceID: "first-trace"
        )
        _ = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete", params: params, traceID: "second-trace"
        )

        let tracked = await (try self.mockEventsManager).trackedEvents
        let events = tracked.compactMap { $0 as? CheckpointEvent }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(Set(events.compactMap(\.data.traceID)), ["first-trace", "second-trace"])
    }

    /// Resolution awaits the network, so the hit has to be dated when the checkpoint was reached.
    func testDatesTheHitBeforeResolving() async throws {
        let afterResolving = Self.hitDate.addingTimeInterval(30)
        self.identityManager.mockIsAnonymous = false
        self.initializePurchasesInstance(
            appUserId: self.identityManager.currentAppUserID,
            checkpointResolver: MatchingCheckpointWorkflowResolver(),
            dateProvider: MockDateProvider(stubbedNow: Self.hitDate, subsequentNows: afterResolving)
        )

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "onboarding_complete", params: .init(), traceID: "trace-id"
        )

        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.date) == Self.hitDate
    }

    /// A resolution that never completes has no outcome to report, so the identifier goes unregistered.
    func testTracksNothingWhenResolutionFails() async throws {
        self.setUpCheckpointPurchases(resolver: ThrowingCheckpointWorkflowResolver())

        do {
            _ = try await self.purchases.resolveCheckpoint(
                identifier: "onboarding_complete", params: .init(), traceID: "trace-id"
            )
            fail("Expected resolution to throw")
        } catch {}

        let tracked = await (try self.mockEventsManager).trackedEvents
        expect(tracked).to(beEmpty())
    }

    // MARK: - Helpers

    private func setUpCheckpointPurchases(
        resolver: CheckpointWorkflowResolver = DisabledCheckpointWorkflowResolver()
    ) {
        self.identityManager.mockIsAnonymous = false
        self.initializePurchasesInstance(
            appUserId: self.identityManager.currentAppUserID,
            checkpointResolver: resolver,
            dateProvider: MockDateProvider(stubbedNow: Self.hitDate)
        )
    }

    private func singleTrackedCheckpointEvent() async throws -> CheckpointEvent {
        let tracked = await (try self.mockEventsManager).trackedEvents
        expect(tracked).to(haveCount(1))
        return try XCTUnwrap(tracked.first as? CheckpointEvent)
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class ThrowingCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    private struct ResolutionError: Error {}

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        throw ResolutionError()
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class RecordingCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    let resolvedIdentifiers: Atomic<[String]> = .init([])

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        self.resolvedIdentifiers.modify { $0.append(identifier) }
        return .init(noAction: .unknownCheckpoint, traceID: traceID)
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class MatchingCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        let offering = Offering(
            identifier: "onboarding",
            serverDescription: "Onboarding offering",
            availablePackages: [],
            webCheckoutUrl: nil
        )

        return .init(
            .matchedOffering(offering, traceID: traceID),
            checkpointRuleID: "rule_123",
            traceID: traceID
        )
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class WorkflowCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        let workflow = PublishedWorkflow(
            id: "wf_123",
            displayName: "Test",
            initialStepId: "step_1",
            singleStepFallbackId: nil,
            steps: [:],
            screens: [:]
        )
        let response = OfferingsResponse(
            currentOfferingId: nil,
            offerings: [],
            placements: nil,
            targeting: nil,
            uiConfig: nil
        )
        let offerings = Offerings(
            offerings: [:],
            currentOfferingID: nil,
            placements: nil,
            targeting: nil,
            contents: Offerings.Contents(response: response, httpResponseOriginalSource: .mainServer),
            loadedFromDiskCache: false
        )

        return .init(
            .matchedWorkflow(.init(workflow: workflow, uiConfig: .empty, offerings: offerings, traceId: traceID)),
            checkpointRuleID: "rule_123",
            traceID: traceID
        )
    }

}
