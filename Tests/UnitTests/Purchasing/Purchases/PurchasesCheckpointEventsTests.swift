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
            identifier: "$app_foregrounded",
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
        expect(json).to(contain("\"identifier\":\"$app_foregrounded\""))
        expect(json).to(contain("\"checkpoint_type\":\"standard\""))
        expect(request.result) == "configuration_unavailable"
    }

    func testCustomAndStandardForegroundCheckpointsResolveIndependently() async throws {
        let resolver = RecordingCheckpointWorkflowResolver(results: [
            "app_foregrounded": .noMatch,
            "$app_foregrounded": .unknownCheckpoint
        ])
        self.setUpCheckpointPurchases(resolver: resolver)

        let custom = try await self.purchases.resolveCheckpoint(
            identifier: "app_foregrounded", params: .init(), traceID: "custom-trace"
        )
        let standard = try await self.purchases.resolveCheckpoint(
            identifier: "$app_foregrounded",
            params: .init(customVariables: [:], checkpointType: .standard),
            traceID: "standard-trace"
        )

        guard case .noAction(.noMatch) = custom,
              case .noAction(.unknownCheckpoint) = standard else {
            return XCTFail("Expected each identifier to resolve independently")
        }
        let tracked = await (try self.mockEventsManager).trackedEvents.compactMap { $0 as? CheckpointEvent }
        XCTAssertEqual(resolver.resolvedIdentifiers.value, ["app_foregrounded", "$app_foregrounded"])
        XCTAssertEqual(tracked.map(\.data.identifier), ["app_foregrounded", "$app_foregrounded"])
        XCTAssertEqual(tracked.map(\.data.checkpointType), [.custom, .standard])
    }

    func testRejectsInvalidCheckpointNamespaceAndTypePairingsBeforeResolution() async throws {
        let resolver = RecordingCheckpointWorkflowResolver()
        self.setUpCheckpointPurchases(resolver: resolver)

        let invalid: [(String, CheckpointType)] = [
            ("$app_foregrounded", .custom), ("app$foregrounded", .custom),
            ("app_foregrounded", .standard), ("$unknown", .standard)
        ]
        for (identifier, type) in invalid {
            do {
                _ = try await self.purchases.resolveCheckpoint(
                    identifier: identifier,
                    params: .init(customVariables: [:], checkpointType: type),
                    traceID: "invalid-trace"
                )
                XCTFail("Expected the resolver to reject \(identifier)")
            } catch {
                XCTAssertEqual((error as? PurchasesError)?.error, .configurationError)
            }
        }

        XCTAssertTrue(resolver.resolvedIdentifiers.value.isEmpty)
        let tracked = await (try self.mockEventsManager).trackedEvents
        XCTAssertTrue(tracked.isEmpty)
    }

    func testStandardCheckpointHitUsesForegroundTransitionDate() async throws {
        self.setUpCheckpointPurchases()
        let foregroundDate = Self.hitDate.addingTimeInterval(-60)

        _ = try await self.purchases.resolveCheckpoint(
            identifier: "$app_session_started",
            params: .init(customVariables: [:], checkpointType: .standard, triggerDate: foregroundDate),
            traceID: "session-trace"
        )

        let event = try await self.singleTrackedCheckpointEvent()
        expect(event.data.date) == foregroundDate
        expect(event.data.checkpointType) == .standard
    }

    func testStandardCheckpointHitIsDroppedWhenAppUserChangesDuringResolution() async throws {
        let resolutionStarted = self.expectation(description: "Checkpoint resolution started")
        let pendingResolution: Atomic<CheckedContinuation<Void, Never>?> = .init(nil)
        let resolver = MatchingCheckpointWorkflowResolver {
            await withCheckedContinuation { continuation in
                pendingResolution.value = continuation
                resolutionStarted.fulfill()
            }
        }
        self.identityManager.mockIsAnonymous = false
        self.identityManager.mockAppUserID = "user-a"
        let store = FeatureEventStore(handler: MockFileHandler())
        let eventsManager = EventsManager(
            internalAPI: MockInternalAPI(),
            userProvider: self.identityManager,
            store: store,
            systemInfo: self.systemInfo
        )
        self.initializePurchasesInstance(
            appUserId: "user-a",
            checkpointResolver: resolver,
            eventsManager: eventsManager
        )
        let purchases = try XCTUnwrap(self.purchases)

        let resolution = Task {
            try await purchases.resolveCheckpoint(
                identifier: "$app_session_started",
                params: .init(customVariables: [:], checkpointType: .standard),
                traceID: "stale-session-trace"
            )
        }
        await self.fulfillment(of: [resolutionStarted], timeout: 1)
        let resume = try XCTUnwrap(pendingResolution.value)
        self.identityManager.mockAppUserID = "user-b"
        resume.resume()

        guard case .matchedOffering = try await resolution.value else {
            return XCTFail("Expected the checkpoint resolution to return its original match")
        }
        let events = await store.fetch(1)
        XCTAssertTrue(events.events.isEmpty)
    }

    func testStandardCheckpointHitIsDroppedWhenBatchUserChangesBeforeCoreResolution() async throws {
        self.identityManager.mockIsAnonymous = false
        self.identityManager.mockAppUserID = "user-a"
        let store = FeatureEventStore(handler: MockFileHandler())
        let eventsManager = EventsManager(
            internalAPI: MockInternalAPI(),
            userProvider: self.identityManager,
            store: store,
            systemInfo: self.systemInfo
        )
        self.initializePurchasesInstance(
            appUserId: "user-a",
            checkpointResolver: MatchingCheckpointWorkflowResolver(),
            eventsManager: eventsManager
        )

        let params = CheckpointParams(
            customVariables: [:],
            checkpointType: .standard,
            triggerDate: Self.hitDate,
            expectedAppUserID: self.purchases.appUserID
        )
        self.identityManager.mockAppUserID = "user-b"

        let resolution = try await self.purchases.resolveCheckpoint(
            identifier: "$app_foregrounded", params: params, traceID: "stale-foreground-trace"
        )

        guard case .matchedOffering = resolution else {
            return XCTFail("Expected checkpoint resolution to return a match")
        }
        let events = await store.fetch(1)
        XCTAssertTrue(events.events.isEmpty)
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

    // The delivery store is compiled out of custom entitlement computation builds.
    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func testPresentedRuleCapsSubsequentHitsAfterOfflineReopenAndIdentityChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let date = MockCurrentDateProvider()
        try self.configureOfflineCheckpointSDK(user: "alice", directory: directory, date: date)
        async let one = self.resolveEntryWorkflow()
        async let two = self.resolveEntryWorkflow()
        let (presented, pending) = try await (one, two)
        XCTAssertEqual([presented.workflow.id, pending.workflow.id], ["wf1234", "wf1234"])
        XCTAssertNotEqual(presented.traceId, pending.traceId)
        presented.confirmPresentation()
        presented.confirmPresentation()
        let next = try await self.resolveEntryWorkflow()
        XCTAssertEqual(next.workflow.id, "wf5678")
        let databases = try FileManager.default.subpathsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".sqlite") }
        let database = try XCTUnwrap(databases.onlyElement)
        do {
            let reader = try CheckpointRuleDeliveryStore(databaseURL: directory.appendingPathComponent(database))
            let first = try reader.countDeliveriesInWindow(ruleID: "first", cutoffMillis: 0, evaluationMillis: 0)
            XCTAssertEqual(first, 1)
            let fallback = try reader.countDeliveriesInWindow(ruleID: "fallback", cutoffMillis: 0, evaluationMillis: 0)
            XCTAssertEqual(fallback, 0)
        }

        let previousSDK = self.purchases
        defer { withExtendedLifetime(previousSDK) {} }
        try self.configureOfflineCheckpointSDK(user: "alice", directory: directory, date: date)
        date.advance(by: 300)
        let reopened = try await self.resolveEntryWorkflow()
        XCTAssertEqual(reopened.workflow.id, "wf5678")
        date.advance(by: 1)
        // A presentation callback retained across same-user reconfiguration belongs to the previous SDK.
        pending.confirmPresentation()
        let expired = try await self.resolveEntryWorkflow()
        XCTAssertEqual(expired.workflow.id, "wf1234")
        expired.confirmPresentation()

        try self.configureOfflineCheckpointSDK(user: "bob", directory: directory, date: date)
        let bob = try await self.resolveEntryWorkflow()
        XCTAssertEqual(bob.workflow.id, "wf1234")
        try self.configureOfflineCheckpointSDK(user: "alice", directory: directory, date: date)
        bob.confirmPresentation()
        let aliceAgain = try await self.resolveEntryWorkflow()
        XCTAssertEqual(aliceAgain.workflow.id, "wf1234")
    }

    func testLoggedOutUsersPendingPresentationDoesNotConsumeAnonymousUsersCap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        self.httpClient.disableSnapshotTesting()
        self.httpClient.mock(requestPath: .logIn, response: .init(statusCode: .success,
                                                                  response: Self.emptyCustomerInfoData))
        try self.configureOfflineCheckpointSDK(user: nil, directory: directory, date: MockCurrentDateProvider())
        let firstAnonymousID = self.purchases.appUserID
        XCTAssertTrue(self.purchases.isAnonymous)

        let bobID = "Bob"
        _ = try await self.purchases.logIn(bobID)
        XCTAssertEqual(self.purchases.appUserID, bobID)
        let bob = try await self.resolveEntryWorkflow()
        XCTAssertEqual(bob.workflow.id, "wf1234")

        _ = try await self.purchases.logOut()
        XCTAssertTrue(self.purchases.isAnonymous)
        XCTAssertNotEqual(self.purchases.appUserID, firstAnonymousID)
        XCTAssertNotEqual(self.purchases.appUserID, bobID)
        bob.confirmPresentation()

        let anonymous = try await self.resolveEntryWorkflow()
        XCTAssertEqual(anonymous.workflow.id, "wf1234")
        anonymous.confirmPresentation()
        let next = try await self.resolveEntryWorkflow()
        XCTAssertEqual(next.workflow.id, "wf5678")
    }

    private func resolveEntryWorkflow() async throws -> ResolvedCheckpointWorkflow {
        let result = try await self.purchases.resolveCheckpoint(identifier: "entry", params: .init(),
                                                                traceID: UUID().uuidString)
        guard case let .matchedWorkflow(workflow) = result else {
            XCTFail("Expected a matched workflow, got \(result)")
            throw CheckpointRulesProviderError.payloadUnavailable
        }
        return workflow
    }

    private func configureOfflineCheckpointSDK(
        user: String?,
        directory: URL,
        date: DateProvider
    ) throws {
        let fixtureURL = try XCTUnwrap(Bundle(for: Self.self)
            .url(forResource: "frequency_cap_checkpoint_rules", withExtension: "json"))
        let cache = DeviceCache(systemInfo: self.systemInfo, userDefaults: self.userDefaults)
        let identity = IdentityManager(deviceCache: cache, systemInfo: self.systemInfo, backend: self.backend,
                                       customerInfoManager: self.customerInfoManager, tokenManager: self.tokenManager,
                                       attributeSyncing: MockAttributeSyncing(), appUserID: user)
        self.customerInfoManager.currentUserProvider = identity
        let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: directory,
                                                deviceCache: cache, dateProvider: date)
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.checkpointRules] = ["entry": .init(blobRef: "rules")]
        config.stubbedBlobData[.checkpointRules] = ["entry": try Data(contentsOf: fixtureURL)]
        config.stubbedTopics[.audiences] = ["default": .init(blobRef: "audiences")]
        config.stubbedBlobData[.audiences] = ["default": #"{"audience":{"id":"audience","rules":{}}}"#.asData]
        let workflows = MockWorkflowsConfigProvider()
        for id in ["wf1234", "wf5678"] {
            let step = WorkflowStep(id: "screen", type: "screen", screenId: "screen")
            let workflow = PublishedWorkflow(id: id, displayName: id, initialStepId: step.id,
                                             singleStepFallbackId: nil, steps: [step.id: step], screens: [:])
            workflows.stubbedGetWorkflowResult[id] = .init(
                workflow: workflow, uiConfig: .empty, enrolledVariants: nil
            )
        }
        let resolver = DefaultCheckpointWorkflowResolver(
            checkpointsConfigProvider: CheckpointsConfigProvider(manager: config),
            audiencesConfigProvider: AudiencesConfigProvider(manager: config),
            localRulesEvaluator: LocalRulesEvaluator(dimensionProviders: [],
                                                     currentAppUserIDProvider: { identity.currentAppUserID },
                                                     dateProvider: date),
            workflowManager: WorkflowManager(workflowsConfigProvider: workflows, paywallCache: nil,
                                             operationDispatcher: self.mockOperationDispatcher),
            offeringsProvider: { Self.fixtureOfferings },
            deliveryHistory: history,
            trackWorkflowEvent: { _ in }
        )
        Purchases.clearSingleton()
        self.purchases = nil
        self.initializePurchasesInstance(appUserId: user, deviceCache: cache, identityManager: identity,
                                         checkpointResolver: resolver, dateProvider: date)
    }

    private static var fixtureOfferings: Offerings {
        let response = OfferingsResponse(currentOfferingId: nil, offerings: [], placements: nil, targeting: nil,
                                         uiConfig: nil)
        return Offerings(offerings: [:], currentOfferingID: nil, placements: nil, targeting: nil,
                         contents: .init(response: response, httpResponseOriginalSource: .mainServer),
                         loadedFromDiskCache: true)
    }
    #endif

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
    private let results: [String: CheckpointResolutionReason]

    init(results: [String: CheckpointResolutionReason] = [:]) {
        self.results = results
    }

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        self.resolvedIdentifiers.modify { $0.append(identifier) }
        return .init(noAction: self.results[identifier] ?? .unknownCheckpoint, traceID: traceID)
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private final class MatchingCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    private let beforeResolving: @Sendable () async -> Void

    init(beforeResolving: @escaping @Sendable () async -> Void = {}) {
        self.beforeResolving = beforeResolving
    }

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        await self.beforeResolving()
        let offering = Offering(
            identifier: "onboarding",
            serverDescription: "Onboarding offering",
            availablePackages: [],
            webCheckoutUrl: nil
        )

        return .init(
            .matchedOffering(offering, traceID: traceID, onPresented: nil),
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
