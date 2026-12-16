//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointWorkflowResolverTests.swift
//
//  Created by Rick van der Linden.
//

import XCTest

// swiftlint:disable type_body_length

#if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
@_spi(Internal) @testable import RevenueCat_CustomEntitlementComputation
#else
@_spi(Internal) @testable import RevenueCat
#endif

@MainActor
final class DefaultCheckpointWorkflowResolverTests: TestCase {

    private let checkpointIdentifier = "test_checkpoint"
    private let params = CheckpointParams()
    private let traceID = "checkpoint-trace"
    private let workflowID = "wf1234"
    private let offeringID = "default"

    private var checkpointsProvider: MockCheckpointsConfigProvider!
    private var audiencesProvider: MockAudiencesConfigProvider!
    private var workflowsProvider: MockWorkflowsConfigProvider!
    private var workflowManager: WorkflowManager!
    private var offering: Offering!
    private var offerings: Offerings!
    private var trackedEvents: [WorkflowEvent] = []

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.checkpointsProvider = MockCheckpointsConfigProvider()
        self.audiencesProvider = MockAudiencesConfigProvider()
        self.workflowsProvider = MockWorkflowsConfigProvider()
        self.workflowManager = WorkflowManager(
            workflowsConfigProvider: self.workflowsProvider,
            paywallCache: nil,
            operationDispatcher: MockOperationDispatcher()
        )
        self.checkpointsProvider.result = .success(
            CheckpointRuleSet(rules: [Self.rule(workflowID: self.workflowID)])
        )
        self.workflowsProvider.stubbedGetWorkflowResult = [
            self.workflowID: Self.workflowDataResult(id: self.workflowID)
        ]
        self.offering = Self.offering(id: self.offeringID)
        self.offerings = Self.offerings([self.offering])
    }

    #if DEBUG
    func testSimulatedErrorCheckpointThrowsConfigurationError() async {
        do {
            _ = try await self.resolve(identifier: "f0rc3_3rr0r")
            XCTFail("Expected resolution to throw")
        } catch {
            XCTAssertEqual((error as NSError).code, ErrorCode.configurationError.rawValue)
        }
    }
    #endif

    func testDisabledResolverResolvesConfigurationUnavailable() async throws {
        let resolver = DisabledCheckpointWorkflowResolver()

        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(Self.noActionReason(resolved.resolution), .configurationUnavailable)
        XCTAssertEqual(resolved.traceID, self.traceID)
    }

    func testUnconfiguredCheckpointResolvesUnknownCheckpointAndLogsAtInfo() async throws {
        let previousLogLevel = Purchases.logLevel
        Purchases.logLevel = .info
        defer { Purchases.logLevel = previousLogLevel }

        self.checkpointsProvider.result = .success(nil)

        let resolution = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(resolution), .unknownCheckpoint)
        self.logger.verifyMessageWasLogged(
            "Checkpoint '\(self.checkpointIdentifier)' is not configured in the dashboard.",
            level: .info
        )
    }

    func testStaleRulesReadRetriesBeforeReportingUnknownCheckpoint() async throws {
        self.checkpointsProvider.results = [
            .failure(.stale),
            .success(CheckpointRuleSet(rules: [Self.rule(workflowID: self.workflowID)]))
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(self.checkpointsProvider.requestedIdentifiers, [
            self.checkpointIdentifier,
            self.checkpointIdentifier
        ])
    }

    func testUnavailableRulesResolveConfigurationUnavailable() async throws {
        self.checkpointsProvider.result = .failure(.payloadUnavailable)

        let resolution = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testCancellationWhileLoadingRulesPropagates() async {
        self.checkpointsProvider.error = CancellationError()

        do {
            _ = try await self.resolve()
            XCTFail("Expected resolution to throw")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testCancellationWhileLoadingWorkflowPropagates() async {
        self.workflowsProvider.stubbedGetWorkflowError[self.workflowID] = .cancelled

        do {
            _ = try await self.resolve()
            XCTFail("Expected resolution to throw")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testMatchedWorkflowReportsTheServedRule() async throws {
        let resolved = try await self.resolveCheckpoint()

        XCTAssertNotNil(Self.resolvedWorkflow(resolved.resolution))
        XCTAssertEqual(resolved.checkpointRuleID, "rule_\(self.workflowID)")
    }

    func testMatchedWorkflowReportsNoRuleWhenTheRulesTopicOmitsIt() async throws {
        self.checkpointsProvider.result = .success(
            CheckpointRuleSet(rules: [
                CheckpointRule(
                    id: nil,
                    audienceId: "audience",
                    workflowId: self.workflowID,
                    requiredFeatures: .absent,
                    schedule: nil,
                    timingFrequencyPredicate: nil
                )
            ])
        )

        let resolved = try await self.resolveCheckpoint()

        XCTAssertNotNil(Self.resolvedWorkflow(resolved.resolution))
        XCTAssertNil(resolved.checkpointRuleID)
    }

    func testUnservableRuleReportsNoRuleID() async throws {
        self.workflowsProvider.stubbedGetWorkflowResult = [:]

        let resolved = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.noActionReason(resolved.resolution), .configurationUnavailable)
        XCTAssertNil(resolved.checkpointRuleID)
    }

    func testIgnoredUnsupportedFeatureKeepsSupportedConditionsAndPrecedence() async throws {
        let cases: [(String, String?, Bool)] = [
            (#"{"future":{"type":"ignore"}}"#, "first", false),
            (#"{"future":{"type":"ignore"},"frequency_cap_v1":{"type":"stop"}}"#, self.workflowID, true),
            (#"{"future":{"type":"ignore"},"other":{"type":"skip"}}"#, self.workflowID, false),
            (#"{"other":{"type":"skip"},"future":{"type":"ignore"}}"#, self.workflowID, false),
            (#"{"future":{"type":"ignore"},"other":{"type":"stop"}}"#, nil, false),
            (#"{"other":{"type":"stop"},"future":{"type":"ignore"}}"#, nil, false),
            (#"{"ignore":{"type":"ignore"},"skip":{"type":"skip"},"stop":{"type":"stop"}}"#, nil, false),
            (#"{"stop":{"type":"stop"},"skip":{"type":"skip"},"ignore":{"type":"ignore"}}"#, nil, false),
            (#"{"future":{"type":"ignore"},"other":{"type":"unknown"}}"#, nil, false),
            (#"{"future":{"type":"ignore"},"other":{}}"#, nil, false)
        ]
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")
        let resolver = self.makeResolver(eventCountSourceAt: { _ in { _, _ in 1 } })
        for (requirements, expected, capped) in cases {
            let predicate = capped
                ? #", "timing_frequency_predicate":{"===":["#
                    + #"{"rc.eventCount":["rule_delivered","first","period",300]},0]}"#
                : ""
            let payload = """
            {"rules":[
                {"id":"first","audience_id":"audience","workflow_id":"first",
                 "required_features":\(requirements)\(predicate)},
                {"audience_id":"audience","workflow_id":"\(self.workflowID)"}
            ]}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await resolver.resolve(identifier: self.checkpointIdentifier,
                                                    params: self.params, traceID: self.traceID)
            XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, expected, requirements)
            if expected == "first" { XCTAssertEqual(result.checkpointRuleID, "first", requirements) }
            if expected == nil {
                XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, requirements)
            }
        }
    }

    func testFallbackLookupUsesOnlyTheMap() async throws {
        let cases: [(lookup: String, sibling: String, fallback: String, matches: Bool)] = [
            ("target", #", {"id":"target","audience_id":"audience","workflow_id":"target"}"#, "", false),
            ("target", #", {"id":"target","audience_id":"audience","workflow_id":"normal"}"#,
             #", "fallback_rules":{"target":{"id":"source","audience_id":"audience","workflow_id":"alternative"}}"#,
             true),
            ("source", "",
             #", "fallback_rules":{"source":{"id":"source","audience_id":"audience","workflow_id":"alternative"}}"#,
             true),
            ("lookup", #", {"id":"lookup","workflow_id":"malformed"}"#,
             #", "fallback_rules":{"lookup":{"id":"source","audience_id":"audience","workflow_id":"alternative"}}"#,
             true)
        ]
        self.workflowsProvider.stubbedGetWorkflowResult["target"] = Self.workflowDataResult(id: "target")
        self.workflowsProvider.stubbedGetWorkflowResult["alternative"] = Self.workflowDataResult(id: "alternative")
        for item in cases {
            let payload = """
            {"rules":[{"id":"source","audience_id":"audience","workflow_id":"source",
              "required_features":{"f":{"type":"rule","rule_id":"\(item.lookup)"}}}\(item.sibling)]\(item.fallback)}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await self.resolveCheckpoint()
            if item.matches {
                XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "alternative", payload)
                XCTAssertEqual(result.checkpointRuleID, "source", payload)
            } else {
                XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, payload)
            }
        }
    }

    func testInvalidFallbackMetadataStopsWhenAudienceIsFalse() async throws {
        let invalidFields = [
            #""required_features":null"#,
            #""required_features":{"future":{"type":"rule","rule_id":"next"}}"#,
            #""required_features":{"a":{"type":"rule","rule_id":"next"},"b":{"type":"rule","rule_id":"other"}}"#
        ]
        self.audiencesProvider.rulesByAudienceID["miss"] = "false"
        self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
        for field in invalidFields {
            let payload = """
            {"rules":[
              {"id":"source","audience_id":"audience","workflow_id":"source",
               "required_features":{"future":{"type":"rule","rule_id":"lookup"}}},
              {"id":"next","audience_id":"audience","workflow_id":"next"}
            ],"fallback_rules":{"lookup":{"id":"source","audience_id":"miss","workflow_id":"target",\(field)}}}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await self.resolveCheckpoint()
            XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, field)
        }
    }

    func testFallbackUsesItsOwnIdentityAndBypassesSourceConditions() async throws {
        let payload = #"""
        {"rules":[{"id":"source","audience_id":"missing","workflow_id":"source",
          "schedule":{"start":"9999-01-01T00:00:00Z"},"timing_frequency_predicate":null,
          "required_features":{"f":{"type":"rule","rule_id":"lookup"}}},
          {"id":"lookup","audience_id":"audience","workflow_id":"normal"}],
         "fallback_rules":{"lookup":{"id":"independent","audience_id":"audience","workflow_id":"target"}}}
        """#
        self.checkpointsProvider.result = .success(
            try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
        )
        self.workflowsProvider.stubbedGetWorkflowResult["target"] = Self.workflowDataResult(id: "target")
        let result = try await self.resolveCheckpoint()
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "target")
        XCTAssertEqual(result.checkpointRuleID, "independent")
    }

    func testMalformedFallbackPredicateIsCheckedOnlyWhenReached() async throws {
        let predicates = ["null", "false", "{}", #"{"a":1,"b":2}"#]
        let cases: [(String, String, String, String?)] = [
            ("miss", "", "", "next"),
            ("audience", #", "schedule":{"start":"9999-01-01T00:00:00Z"}"#, "", "next"),
            ("audience", "", #", "required_features":{"f":{"type":"skip"}}"#, "next"),
            ("missing", "", #", "required_features":{"f":{"type":"skip"}}"#, "next"),
            ("audience", "", "", nil)
        ]
        self.audiencesProvider.rulesByAudienceID["miss"] = "false"
        self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
        for predicate in predicates {
            for (audience, schedule, requirements, expected) in cases {
                let payload = """
                {"rules":[{"id":"source","audience_id":"audience","workflow_id":"source",
                  "required_features":{"f":{"type":"rule","rule_id":"lookup"}}},
                  {"id":"next","audience_id":"audience","workflow_id":"next"}],
                 "fallback_rules":{"lookup":{"id":"source","audience_id":"\(audience)","workflow_id":"target",
                  "timing_frequency_predicate":\(predicate)\(schedule)\(requirements)}}}
                """
                self.checkpointsProvider.result = .success(
                    try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
                )
                let result = try await self.resolveCheckpoint()
                XCTAssertEqual(result.checkpointRuleID, expected, payload)
                if expected == nil {
                    XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, payload)
                }
            }
        }

    }

    func testFallbackOnlyValidationAndTraversal() async throws {
        let cases: [(String, String, String, String?)] = [
            (#""id":"source","#, #""id":"source","#,
             #", "schedule":{"start":"9999-01-01T00:00:00Z"}"#, "next"),
            (#""id":"source","#, #""id":"source","#, #", "timing_frequency_predicate":false"#, nil),
            (#""id":"source","#, #""id":"source","#,
             #", "required_features":{"f":{"type":"rule","rule_id":"other"}}"#, nil),
            (#""id":"source","#, "", "", nil),
            (#""id":"source","#, #""id":"different","#, "", "different"),
            ("", #""id":"source","#, "", "source"),
            (#""id":"","#, #""id":"","#, "", nil)
        ]
        self.workflowsProvider.stubbedGetWorkflowResult["target"] = Self.workflowDataResult(id: "target")
        self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
        self.workflowsProvider.stubbedGetWorkflowResult["other"] = Self.workflowDataResult(id: "other")
        for (sourceID, targetID, extra, expected) in cases {
            let payload = """
            {"rules":[{\(sourceID)"audience_id":"audience","workflow_id":"source",
              "required_features":{"f":{"type":"rule","rule_id":"lookup"}}},
              {"id":"next","audience_id":"audience","workflow_id":"next"}],
             "fallback_rules":{"lookup":{\(targetID)"audience_id":"audience","workflow_id":"target"\(extra)},
               "other":{"id":"source","audience_id":"audience","workflow_id":"other"}}}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await self.resolveCheckpoint()
            XCTAssertEqual(result.checkpointRuleID, expected, payload)
            if expected == nil {
                XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, payload)
            }
        }
    }

    func testFallbackOnlyPrecedenceAndTargetFailures() async throws {
        let cases: [(String, String, String?, Bool)] = [
            (#"{"a":{"type":"rule","rule_id":"lookup"},"b":{"type":"ignore"}}"#, "", "source", false),
            (#"{"a":{"type":"rule","rule_id":"lookup"},"b":{"type":"skip"}}"#, "", "next", false),
            (#"{"a":{"type":"rule","rule_id":"lookup"},"b":{"type":"stop"}}"#, "", nil, true),
            (#"{"a":{"type":"rule","rule_id":"lookup"},"b":{"type":"rule","rule_id":"other"}}"#, "", nil, true),
            (#"{"a":{"type":"rule","rule_id":"lookup"}}"#,
             #", "required_features":{"f":{"type":"skip"}}"#, "next", false),
            (#"{"a":{"type":"rule","rule_id":"lookup"}}"#, #", "required_features":{"f":{"type":"stop"}}"#, nil, true),
            (#"{"a":{"type":"rule","rule_id":"lookup"}}"#,
             #", "required_features":{"f":{"type":"ignore"}}"#, "source", false),
            (#"{"a":{"type":"rule","rule_id":"lookup"}}"#, #", "required_features":null"#, nil, true)
        ]
        self.workflowsProvider.stubbedGetWorkflowResult["target"] = Self.workflowDataResult(id: "target")
        self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
        for (requirements, extra, expected, unavailable) in cases {
            let payload = """
            {"rules":[{"id":"source","audience_id":"audience","workflow_id":"source",
              "required_features":\(requirements)}, {"id":"next","audience_id":"audience","workflow_id":"next"}],
             "fallback_rules":{"lookup":{"id":"source","audience_id":"audience","workflow_id":"target"\(extra)}}}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await self.resolveCheckpoint()
            XCTAssertEqual(result.checkpointRuleID, expected, payload)
            if unavailable {
                XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, payload)
            }
        }
    }

    func testUnsupportedFallbackAudienceOperatorFailsOnlyWhenNoLaterRuleMatches() async throws {
        self.audiencesProvider.rulesByAudienceID["fallback"] = #"{"future_operator":[]}"#
        self.audiencesProvider.rulesByAudienceID["later"] = "true"
        let payload = #"""
        {"rules":[
          {"id":"source","audience_id":"missing","workflow_id":"source",
           "required_features":{"future":{"type":"rule","rule_id":"lookup"}}},
          {"id":"next","audience_id":"later","workflow_id":"wf1234"}],
         "fallback_rules":{"lookup":{"id":"target","audience_id":"fallback","workflow_id":"target"}}}
        """#
        self.checkpointsProvider.result = .success(
            try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
        )

        let matched = try await self.resolveCheckpoint()
        XCTAssertEqual(matched.checkpointRuleID, "next")
        XCTAssertEqual(Self.resolvedWorkflow(matched.resolution)?.workflow.id, self.workflowID)

        self.audiencesProvider.rulesByAudienceID["later"] = "false"
        let missed = try await self.resolveCheckpoint()
        XCTAssertEqual(Self.noActionReason(missed.resolution), .configurationUnavailable)
    }

    func testFallbackOnlyAudienceNonmatchAndMissingAudience() async throws {
        let collections = Atomic<Int>(0)
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [CallbackDimensionProvider { collections.modify { $0 += 1 } }],
            currentAppUserIDProvider: { "user" }
        )
        let targetChecks = Atomic<Int>(0)
        let resolver = self.makeResolver(eventCountSourceAt: { _ in { _, _ in
            targetChecks.modify { $0 += 1 }
            return 1
        } }, localRulesEvaluator: evaluator)
        for (audience, expected) in [("audience", "next"), ("miss", "next"), ("missing", nil as String?)] {
            let payload = """
            {"rules":[{"id":"source","audience_id":"audience","workflow_id":"source",
              "required_features":{"f":{"type":"rule","rule_id":"lookup"}}},
              {"id":"next","audience_id":"audience","workflow_id":"next"}],
             "fallback_rules":{"lookup":{"id":"source","audience_id":"\(audience)","workflow_id":"target",
               "timing_frequency_predicate":{"===":[{"rc.eventCount":["rule_delivered","source","ever"]},0]}}}}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            self.audiencesProvider.rulesByAudienceID["miss"] = "false"
            self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
            collections.value = 0
            targetChecks.value = 0
            let result = try await resolver.resolve(identifier: self.checkpointIdentifier,
                                                    params: self.params, traceID: self.traceID)
            XCTAssertEqual(result.checkpointRuleID, expected)
            XCTAssertEqual(collections.value, 1)
            XCTAssertEqual(targetChecks.value, audience == "audience" ? 1 : 0)
            if expected == nil { XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable) }
        }
    }

    func testMalformedNormalSiblingDoesNotPreventFallback() async throws {
        let payload = #"""
        {"rules":[{"id":"source","audience_id":"audience","workflow_id":"source",
          "required_features":{"f":{"type":"rule","rule_id":"lookup"}}},
          {"id":"bad","workflow_id":"malformed"}],
         "fallback_rules":{"lookup":{"id":"source","audience_id":"audience","workflow_id":"target"}}}
        """#
        self.checkpointsProvider.result = .success(
            try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
        )
        self.workflowsProvider.stubbedGetWorkflowResult["target"] = Self.workflowDataResult(id: "target")
        let result = try await self.resolveCheckpoint()
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "target")
        XCTAssertEqual(result.checkpointRuleID, "source")
    }

    func testUnreferencedFallbackOnlyNeverRuns() async throws {
        let payload = #"""
        {"rules":[{"id":"next","audience_id":"audience","workflow_id":"next"}],
         "fallback_rules":{"lookup":{"id":"next","audience_id":"audience","workflow_id":"target"}}}
        """#
        self.checkpointsProvider.result = .success(
            try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
        )
        self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
        let result = try await self.resolveCheckpoint()
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "next")
    }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func testFallbackDeliveryIdentitiesAndHistory() async throws {
        enum Path { case normal, fallback, source }
        let scenarios: [(owner: String, limit: Int, deliveries: [Path], capped: Path)] = [
            ("source", 1, [.normal], .fallback),
            ("source", 1, [.fallback], .normal),
            ("standard", 2, [.normal, .fallback], .fallback),
            ("standard", 2, [.fallback, .normal], .fallback),
            ("independent", 1, [.fallback], .fallback)
        ]
        for scenario in scenarios {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false),
                                    userDefaults: MockUserDefaults())
            cache.cache(appUserID: "user")
            let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: directory,
                                                    deviceCache: cache)
            let resolver = self.makeResolver(deliveryHistory: history)
            self.stubOfferingWorkflow(offeringID: self.offeringID)
            self.workflowsProvider.stubbedGetWorkflowResult["next"] = Self.workflowDataResult(id: "next")
            func configure(_ path: Path) throws {
                let fallback = path == .fallback
                let requirements = fallback
                    ? #", "required_features":{"future":{"type":"rule","rule_id":"lookup"}}"# : ""
                let id = path == .normal ? scenario.owner : "source"
                let workflow = fallback ? "source" : "wf1234"
                let sibling = fallback && scenario.owner == "standard"
                    ? #", {"id":"standard","audience_id":"audience","workflow_id":"standard"}"# : ""
                let payload = """
                {"rules":[{"id":"\(id)","audience_id":"audience","workflow_id":"\(workflow)"\(requirements),
                  "timing_frequency_predicate":{"<":[
                    {"rc.eventCount":["rule_delivered","\(id)","ever"]},\(scenario.limit)]}},
                  {"id":"next","audience_id":"audience","workflow_id":"next"}\(sibling)],
                 "fallback_rules":{"lookup":{"id":"\(scenario.owner)","audience_id":"audience","workflow_id":"wf1234",
                  "timing_frequency_predicate":{"<":[
                    {"rc.eventCount":["rule_delivered","\(scenario.owner)","ever"]},\(scenario.limit)]}}}}
                """
                self.checkpointsProvider.result = .success(
                    try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
                )
            }
            func hit() async throws -> ResolvedCheckpoint {
                try await resolver.resolve(identifier: self.checkpointIdentifier,
                                           params: self.params, traceID: self.traceID)
            }
            var reader: CheckpointRuleDeliveryStore?
            for (index, path) in scenario.deliveries.enumerated() {
                try configure(path)
                let abandoned = try await hit()
                XCTAssertEqual(abandoned.checkpointRuleID, scenario.owner)
                let selected = try await hit()
                XCTAssertEqual(selected.checkpointRuleID, scenario.owner)
                let event = CheckpointEvent.Data(identifier: self.checkpointIdentifier,
                                                 date: Date(), resolved: selected)
                XCTAssertEqual(event.checkpointRuleID, scenario.owner)
                guard case let .matchedOffering(offering, _, onPresented?) = selected.resolution else {
                    return XCTFail("Expected offering presentation callback")
                }
                XCTAssertEqual(offering.identifier, self.offeringID)
                if reader == nil {
                    let database = try XCTUnwrap(FileManager.default.subpathsOfDirectory(atPath: directory.path)
                        .first { $0.hasSuffix(".sqlite") })
                    reader = try CheckpointRuleDeliveryStore(databaseURL: directory.appendingPathComponent(database))
                }
                let store = try XCTUnwrap(reader)
                XCTAssertEqual(try store.countDeliveriesEver(ruleID: scenario.owner, evaluationMillis: .max),
                               Int64(index))
                onPresented()
                _ = try await hit()
                XCTAssertEqual(try store.countDeliveriesEver(ruleID: scenario.owner, evaluationMillis: .max),
                               Int64(index + 1))
            }
            try configure(scenario.capped)
            let capped = try await hit()
            XCTAssertEqual(capped.checkpointRuleID, "next")
            let store = try XCTUnwrap(reader)
            XCTAssertEqual(try store.countDeliveriesEver(ruleID: "lookup", evaluationMillis: .max), 0)
            if scenario.owner != "source" {
                XCTAssertEqual(try store.countDeliveriesEver(ruleID: "source", evaluationMillis: .max), 0)
                try configure(.source)
                let source = try await hit()
                XCTAssertEqual(source.checkpointRuleID, "source")
            }
        }
    }

    #endif

    func testUnsupportedSkipBypassesMissingAudienceAndSelectsNextRule() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first", audienceID: "missing", requiredFeatures: .valid(["future_v1": .skip])),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(result.checkpointRuleID, "rule_\(self.workflowID)")
    }

    func testOnlySkippedRulesReturnNoMatchWithoutLoadingAudiences() async throws {
        self.audiencesProvider.configurationUnavailable = true
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first", requiredFeatures: .valid(["future_v1": .skip]))
        ]))

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
        XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 0)
    }

    func testSkipDoesNotEvaluateUnsupportedAudienceOrHideItFromAnotherRule() async throws {
        self.audiencesProvider.rulesByAudienceID["shared"] = #"{"and":[true,{"or":[{"future_operator":[]},true]}]}"#
        self.audiencesProvider.rulesByAudienceID["miss"] = "false"
        let skipped = Self.rule(workflowID: "first", audienceID: "shared", requiredFeatures: .valid(["future": .skip]))
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            skipped, Self.rule(workflowID: "second", audienceID: "miss")
        ]))
        let missed = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(missed), .noMatch)

        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            skipped, Self.rule(workflowID: "second", audienceID: "shared")
        ]))
        let unavailable = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(unavailable), .configurationUnavailable)
    }

    func testUnsupportedOrInvalidRequirementsStopBeforeNextRule() async throws {
        let requirements = [
            #"{"future_v1":{"type":"stop"}}"#,
            #"{"future_v1":{"type":"rule","rule_id":"target"}}"#,
            #"{"future_v1":{"type":"rule","rule_id":"target"},"other":{"type":"ignore"}}"#,
            #"{"skip_v1":{"type":"skip"},"stop_v1":{"type":"stop"}}"#,
            #"{"stop_v1":{"type":"stop"},"skip_v1":{"type":"skip"}}"#,
            "null",
            #"{"future_v1":{}}"#,
            #"{"frequency_cap_v1":{"type":"skip"},"future_v1":{}}"#,
            #"{"future_v1":{},"frequency_cap_v1":{"type":"skip"}}"#,
            #"{"future_v1":{"type":"unknown"}}"#
        ]
        for requirement in requirements {
            let payload = """
            {"rules":[
                {"audience_id":"audience","workflow_id":"first","required_features":\(requirement)},
                {"audience_id":"audience","workflow_id":"\(self.workflowID)"}
            ]}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

            let result = try await self.resolveCheckpoint()

            XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable, requirement)
            XCTAssertNil(result.checkpointRuleID, requirement)
            XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 0, requirement)
        }
    }

    func testStopAppliesBeforeScheduleAndAudienceOnNormalAndFallbackRules() async throws {
        let stop = #"""
        {"id":"stop","audience_id":"miss","workflow_id":"first","schedule":{"start":"9999-01-01T00:00:00Z"},
         "required_features":{"future":{"type":"stop"}}}
        """#
        let redirect = #"""
        {"audience_id":"audience","workflow_id":"source","required_features":{"f":{"type":"rule","rule_id":"lookup"}}}
        """#
        self.audiencesProvider.rulesByAudienceID["miss"] = "false"
        for first in [stop, redirect] {
            let payload = """
            {"rules":[\(first),{"audience_id":"audience","workflow_id":"wf1234"}],"fallback_rules":{"lookup":\(stop)}}
            """
            self.checkpointsProvider.result = .success(
                try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
            )
            let result = try await self.resolve()
            XCTAssertEqual(Self.noActionReason(result), .configurationUnavailable)
            XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 0)
        }
    }

    func testStopAppliesOnlyIfEarlierRulesMiss() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: self.workflowID),
            Self.rule(workflowID: "second", requiredFeatures: .valid(["future": .stop]))
        ]))

        let result = try await self.resolve()
        XCTAssertEqual(Self.resolvedWorkflow(result)?.workflow.id, self.workflowID)

        self.audiencesProvider.defaultRules = "false"
        let missed = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(missed), .configurationUnavailable)
    }

    func testSupportedStopKeepsFirstMatchingRule() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first", requiredFeatures: .valid(["frequency_cap_v1": .stop])),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "first")
        XCTAssertEqual(result.checkpointRuleID, "rule_first")
    }

    func testMalformedRequirementsStopBeforeAudienceLookup() async throws {
        self.audiencesProvider.rulesByAudienceID["nonmatching"] = "false"
        let payload = """
        {"rules":[
            {"audience_id":"nonmatching","workflow_id":"first","required_features":null},
            {"audience_id":"audience","workflow_id":"\(self.workflowID)"}
        ]}
        """
        self.checkpointsProvider.result = .success(
            try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
        )

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable)
        XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 0)
    }

    func testSupportedFeatureKeepsFirstMatchingRule() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first", requiredFeatures: .valid(["frequency_cap_v1": .skip])),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "first")
        XCTAssertEqual(result.checkpointRuleID, "rule_first")
    }

    func testAbsentRequirementsKeepFirstMatchingRule() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first"), Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, "first")
        XCTAssertEqual(result.checkpointRuleID, "rule_first")
    }

    func testNonmatchingAudienceFallsThroughWithUnsupportedSkip() async throws {
        self.audiencesProvider.rulesByAudienceID["nonmatching"] = "false"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: "first", audienceID: "nonmatching",
                      requiredFeatures: .valid(["future_v1": .skip])),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult["first"] = Self.workflowDataResult(id: "first")

        let result = try await self.resolveCheckpoint()

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(result.checkpointRuleID, "rule_\(self.workflowID)")
    }

    func testCheckpointWithNoRulesResolvesNoMatch() async throws {
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: []))

        let resolution = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
    }

    func testScheduledRuleUsesFreshTimeWithTheSameCachedRules() async throws {
        let second = try XCTUnwrap(ISO8601DateFormatter.default.date(from: "2026-12-10T12:00:00Z"))
        let cases = [
            (second.addingTimeInterval(0.123455), self.workflowID),
            (second.addingTimeInterval(0.123456), "scheduled"),
            (second.addingTimeInterval(0.123457), "scheduled"),
            (second.addingTimeInterval(0.123458), self.workflowID),
            (second.addingTimeInterval(0.123459), self.workflowID)
        ]
        let clock = MockDateProvider(stubbedNow: cases[0].0, subsequentNows: cases.dropFirst().map { $0.0 })
        let evaluator = LocalRulesEvaluator(dimensionProviders: [], currentAppUserIDProvider: { "user" },
                                            dateProvider: clock)
        let resolver = self.makeResolver(localRulesEvaluator: evaluator)
        self.checkpointsProvider.result = .success(try self.rulesWithScheduledWorkflow(audienceID: "audience"))
        self.workflowsProvider.stubbedGetWorkflowResult["scheduled"] = Self.workflowDataResult(id: "scheduled")

        for (date, expectedWorkflowID) in cases {
            let result = try await resolver.resolve(
                identifier: self.checkpointIdentifier,
                params: self.params,
                traceID: self.traceID
            )
            XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, expectedWorkflowID, "\(date)")
        }
    }

    func testOutOfWindowRuleSkipsItsAudienceLookupAndAllowsFallback() async throws {
        let clock = MockDateProvider(stubbedNow: Date(timeIntervalSince1970: 0))
        let evaluator = LocalRulesEvaluator(dimensionProviders: [], currentAppUserIDProvider: { "user" },
                                            dateProvider: clock)
        let resolver = self.makeResolver(localRulesEvaluator: evaluator)
        self.checkpointsProvider.result = .success(try self.rulesWithScheduledWorkflow(audienceID: "missing"))

        let result = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
    }

    func testNoEligibleRulesReturnsNoMatchWithoutLoadingUnavailableAudienceConfig() async throws {
        let beforeStart = Date(timeIntervalSince1970: 0)
        let second = try XCTUnwrap(ISO8601DateFormatter.default.date(from: "2026-12-10T12:00:00Z"))
        let clock = MockDateProvider(stubbedNow: beforeStart, subsequentNows: second.addingTimeInterval(0.123456))
        let evaluator = LocalRulesEvaluator(dimensionProviders: [], currentAppUserIDProvider: { "user" },
                                            dateProvider: clock)
        let resolver = self.makeResolver(localRulesEvaluator: evaluator)
        let rules = try self.rulesWithScheduledWorkflow(audienceID: "audience")
        self.checkpointsProvider.result = .success(.init(rules: [try XCTUnwrap(rules.rules.first)]))
        self.audiencesProvider.configurationUnavailable = true

        let outsideWindow = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
        XCTAssertEqual(Self.noActionReason(outsideWindow.resolution), .noMatch)
        XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 0)

        let insideWindow = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
        XCTAssertEqual(Self.noActionReason(insideWindow.resolution), .configurationUnavailable)
        XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 1)
    }

    func testLogsRuleEvaluationWithCheckpointPrefix() async throws {
        let previousLogLevel = Purchases.logLevel
        Purchases.logLevel = .verbose
        defer { Purchases.logLevel = previousLogLevel }

        let firstWorkflowID = "wf_first"
        let secondWorkflowID = "wf_second"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: firstWorkflowID, audienceID: "audience_false"),
            Self.rule(workflowID: secondWorkflowID, audienceID: "audience_true")
        ]))
        self.audiencesProvider.rulesByAudienceID = [
            "audience_false": "false",
            "audience_true": "true"
        ]
        self.workflowsProvider.stubbedGetWorkflowResult = [
            firstWorkflowID: Self.workflowDataResult(id: firstWorkflowID),
            secondWorkflowID: Self.workflowDataResult(id: secondWorkflowID)
        ]

        _ = try await self.resolve()

        self.logger.verifyMessageWasLogged(
            "[Checkpoint '\(self.checkpointIdentifier)'] Rule 1 did not match.",
            level: .verbose
        )
        self.logger.verifyMessageWasLogged(
            "[Checkpoint '\(self.checkpointIdentifier)'] Rule 2 matched.",
            level: .verbose
        )
        XCTAssertTrue(self.logger.messages.allSatisfy {
            !$0.message.contains("false") && !$0.message.contains("true")
        })
    }

    func testCheckpointWhoseInitialStepHasNoOfferingResolvesWorkflowWithFullOfferings() async throws {
        self.workflowsProvider.stubbedGetWorkflowResult[self.workflowID] = Self.workflowDataResult(
            id: self.workflowID,
            offeringID: nil
        )

        let resolution = try await self.resolve()
        let resolved = try XCTUnwrap(Self.resolvedWorkflow(resolution))
        XCTAssertEqual(resolved.workflow.id, self.workflowID)
        XCTAssertEqual(resolved.offerings.all[self.offeringID], self.offering)
    }

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func testIdentityChangeDuringOfferingLoadDoesNotRetryForTheNewUser() async throws {
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: MockUserDefaults())
        cache.cache(appUserID: "alice")
        let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: nil, deviceCache: cache)
        let resolver = self.makeResolver(offeringsProvider: {
            cache.cache(appUserID: "bob")
            return self.offerings
        }, deliveryHistory: history)
        let result = try await resolver.resolve(
            identifier: self.checkpointIdentifier, params: self.params, traceID: self.traceID
        )
        XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable)
        XCTAssertEqual(self.checkpointsProvider.requestedIdentifiers.count, 1)
    }

    func testCapSelectsFirstWorkflowWithEmptyHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: MockUserDefaults())
        cache.cache(appUserID: "user")
        let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: directory, deviceCache: cache)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "frequency_cap_checkpoint_rules",
                                                           withExtension: "json"))
        let rules = try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(contentsOf: url))
        self.checkpointsProvider.result = .success(rules)
        let resolver = self.makeResolver(deliveryHistory: history)
        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier, params: self.params, traceID: self.traceID
        )
        XCTAssertEqual(resolved.checkpointRuleID, "first")
    }

    func testCapReadsHistoryWhenEventStoresCreatedTheirFolderFirst() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        // The event stores create this folder at configuration. The simulator can't create a
        // folder whose name differs from an existing one only in case.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("revenuecat/paywall_event_store"),
                                                withIntermediateDirectories: true)
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: MockUserDefaults())
        cache.cache(appUserID: "user")
        let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: directory, deviceCache: cache)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "frequency_cap_checkpoint_rules",
                                                           withExtension: "json"))
        let rules = try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(contentsOf: url))
        self.checkpointsProvider.result = .success(rules)
        let resolver = self.makeResolver(deliveryHistory: history)
        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier, params: self.params, traceID: self.traceID
        )
        XCTAssertEqual(resolved.checkpointRuleID, "first")
    }

    func testOnlyConfirmedTerminalOfferingConsumesTheCap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: MockUserDefaults())
        cache.cache(appUserID: "user")
        let history = CheckpointDeliveryHistory(apiKey: "fixture", persistenceDirectory: directory, deviceCache: cache)
        let resolver = self.makeResolver(deliveryHistory: history)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "frequency_cap_checkpoint_rules",
                                                               withExtension: "json"))
        let rules = try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(contentsOf: fixture))
        self.checkpointsProvider.result = .success(rules)
        self.stubOfferingWorkflow(offeringID: self.offeringID)
        self.workflowsProvider.stubbedGetWorkflowResult["wf5678"] = Self.workflowDataResult(id: "wf5678")

        func hit() async throws -> ResolvedCheckpoint {
            try await resolver.resolve(
                identifier: self.checkpointIdentifier, params: self.params, traceID: self.traceID
            )
        }
        let abandoned = try await hit()
        XCTAssertEqual(abandoned.checkpointRuleID, "first")
        let presented = try await hit()
        guard case let .matchedOffering(_, _, onPresented?) = presented.resolution else {
            return XCTFail("Expected an offering with a presentation callback, got \(presented.resolution)")
        }
        onPresented()
        onPresented()
        let next = try await hit()
        XCTAssertEqual(next.checkpointRuleID, "fallback")
        let database = try XCTUnwrap(FileManager.default.subpathsOfDirectory(atPath: directory.path)
            .first { $0.hasSuffix(".sqlite") })
        let reader = try CheckpointRuleDeliveryStore(databaseURL: directory.appendingPathComponent(database))
        XCTAssertEqual(try reader.countDeliveriesEver(ruleID: "first", evaluationMillis: .max), 1)
    }

    func testDeliveryHistoryReusesConnectionUntilUserChangesOrCloses() async throws {
        let previousLogLevel = Purchases.logLevel
        Purchases.logLevel = .debug
        defer { Purchases.logLevel = previousLogLevel }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: MockUserDefaults())
        cache.cache(appUserID: "first")
        let urls = Atomic<[URL]>([])
        let stores = Atomic<[WeakBox<CheckpointRuleDeliveryStore>]>([])
        let date = MockCurrentDateProvider()
        let history = CheckpointDeliveryHistory(apiKey: "test", persistenceDirectory: directory, deviceCache: cache,
                                                dateProvider: date) { url in
            XCTAssertFalse(Thread.isMainThread)
            urls.modify { $0.append(url) }
            if urls.value.count == 1 { throw CocoaError(.fileReadUnknown) }
            let store = try CheckpointRuleDeliveryStore(databaseURL: url)
            stores.modify { $0.append(WeakBox(store)) }
            return store
        }
        let snapshot = DimensionSnapshot(values: [:], evaluationDate: date.now())
        let count: RulesEngine.Value = .object([
            "rc.eventCount": .array([.string("rule_delivered"), .string("A"), .string("period"), .int(30)])
        ])
        func matches(_ session: CheckpointDeliveryAttempt, _ expected: Int64) async throws -> Bool {
            try await session.evaluate(.object(["==": .array([count, .int(expected)])]), snapshot: snapshot)
        }

        let first = history.attempt()
        XCTAssertTrue(urls.value.isEmpty)
        do {
            _ = try await matches(first, 0)
            XCTFail("Expected the first open to fail")
        } catch is DeliveryHistoryUnavailableError {}
        let empty = try await matches(first, 0)
        XCTAssertTrue(empty)
        first.recordPresentation(for: "A")
        first.recordPresentation(for: "A")
        let delivered = try await matches(history.attempt(), 1)
        XCTAssertTrue(delivered)
        XCTAssertEqual(urls.value.count, 2)
        XCTAssertNotNil(stores.value.first?.value)

        let late = history.attempt()
        let journal = URL(fileURLWithPath: try XCTUnwrap(urls.value.last).path + "-journal")
        try Data().write(to: journal)
        cache.clearCaches(oldAppUserID: "first", andSaveWithNewUserID: "second")
        let second = history.attempt()
        let fresh = try await matches(second, 0)
        XCTAssertTrue(fresh)
        XCTAssertNil(stores.value.first?.value)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        // The new user's database is already open: a late confirmation must not reopen the old one.
        late.recordPresentation(for: "A")
        let stillFresh = try await matches(second, 0)
        XCTAssertTrue(stillFresh)
        self.logger.verifyMessageWasLogged(Strings.checkpoints.deliveryUserChanged, level: .debug)
        XCTAssertEqual(urls.value.count, 3)
        XCTAssertNotEqual(urls.value.first, urls.value.last)
        XCTAssertNotNil(stores.value.last?.value)

        history.close()
        second.recordPresentation(for: "A")
        _ = try await second.evaluate(.bool(true), snapshot: snapshot)
        XCTAssertNil(stores.value.last?.value)
        self.logger.verifyMessageWasLogged(Strings.checkpoints.deliveryHistoryClosed, level: .debug)
        XCTAssertEqual(urls.value.count, 3)
    }

    func testDeliveryHistoryCountsPeriodSessionAndEverModes() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = MockUserDefaults()
        let cache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false), userDefaults: defaults)
        cache.cache(appUserID: "user")
        let date = MockCurrentDateProvider()
        var appSessionID = UUID()
        let history = CheckpointDeliveryHistory(
            apiKey: "test",
            persistenceDirectory: directory,
            deviceCache: cache,
            dateProvider: date,
            appSessionID: { appSessionID }
        )
        let snapshot = DimensionSnapshot(values: [:], evaluationDate: date.now())
        func assertCount(
            _ expected: Int64,
            in session: CheckpointDeliveryAttempt,
            mode: String,
            file: StaticString = #filePath,
            line: UInt = #line
        ) async throws {
            let window = mode == "period" ? ",30" : ""
            let predicate = try RulesEngine.Value.fromJSONString(
                #"{"rc.eventCount":["rule_delivered","A","\#(mode)"\#(window)]}"#
            )
            let matches = try await session.evaluate(.object(["==": .array([predicate, .int(expected)])]),
                                                     snapshot: snapshot)
            XCTAssertTrue(matches, "Expected \(expected) deliveries for \(mode)", file: file, line: line)
        }

        let first = history.attempt()
        first.recordPresentation(for: "A")
        try await assertCount(1, in: first, mode: "period")
        try await assertCount(1, in: first, mode: "session")
        try await assertCount(1, in: first, mode: "ever")

        appSessionID = UUID()
        let second = history.attempt()
        try await assertCount(0, in: second, mode: "session")
        try await assertCount(1, in: second, mode: "ever")

        history.close()
        let restartedCache = DeviceCache(systemInfo: MockSystemInfo(finishTransactions: false),
                                         userDefaults: defaults)
        let restarted = CheckpointDeliveryHistory(apiKey: "test", persistenceDirectory: directory,
                                                  deviceCache: restartedCache, dateProvider: date)
        try await assertCount(1, in: restarted.attempt(), mode: "ever")
        let delayed = restarted.attempt()
        restartedCache.clearCaches(oldAppUserID: "user", andSaveWithNewUserID: "other")
        delayed.recordPresentation(for: "A")
        try await assertCount(0, in: restarted.attempt(), mode: "ever")
        restartedCache.clearCaches(oldAppUserID: "other", andSaveWithNewUserID: "user")
        try await assertCount(0, in: restarted.attempt(), mode: "ever")
    }

    #endif

    func testEventCountsUseOneSnapshotAndFallThroughInOrder() async throws {
        let date = Date(timeIntervalSince1970: 1234)
        let clock = MockDateProvider(stubbedNow: date)
        let evaluator = LocalRulesEvaluator(dimensionProviders: [], currentAppUserIDProvider: { "user" },
                                            dateProvider: clock)
        let hits = Atomic<[String]>([])
        let resolver = self.makeResolver(eventCountSourceAt: { snapshotDate in
            XCTAssertEqual(snapshotDate, date)
            return { rule, mode in
                hits.modify { $0.append(rule) }
                XCTAssertEqual(mode, .period(windowSeconds: 300))
                return rule == "first" ? 1 : 0
            }
        }, localRulesEvaluator: evaluator)
        self.checkpointsProvider.result = .success(.init(rules: [
            try self.cappedRule("first", workflowID: "capped"),
            try self.cappedRule("next", workflowID: self.workflowID)
        ]))

        let result = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(hits.value, ["first", "next"])
        XCTAssertEqual(clock.invokedNowCount, 1)
    }

    func testMissedAudienceAndLegacyRuleNeverRequestCounts() async throws {
        self.audiencesProvider.rulesByAudienceID["miss"] = "false"
        self.checkpointsProvider.result = .success(.init(rules: [
            Self.rule(workflowID: "skip", audienceID: "miss", timingFrequencyPredicate: .null),
            Self.rule(workflowID: self.workflowID)
        ]))
        let resolver = self.makeResolver(eventCountSourceAt: { _ in
            XCTFail("Unexpected count source request")
            return nil
        })
        let result = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
    }

    func testInvalidPredicatesAndReadFailuresBlockFallback() async throws {
        let cap = try self.cappedRule("first", workflowID: "skip")
        let unavailableCount = self.makeResolver(eventCountSourceAt: { _ in
            { _, _ in throw CheckpointRulesProviderError.payloadUnavailable }
        })
        let shape = "timing_frequency_predicate expected one operator"
        let invalid = "timing_frequency_predicate is invalid"
        let history = "timing_frequency_predicate could not read the delivery history"
        for (rule, reason) in [
            (Self.rule(workflowID: "skip", timingFrequencyPredicate: .null), shape),
            (Self.rule(workflowID: "skip", timingFrequencyPredicate: .object([:])), shape),
            (Self.rule(workflowID: "skip", timingFrequencyPredicate: .object(["future": .null])), invalid),
            (cap, history)
        ] {
            self.checkpointsProvider.result = .success(.init(rules: [rule, Self.rule(workflowID: self.workflowID)]))
            let logged = self.loggedReasons(containing: reason)
            let result = try await unavailableCount.resolve(
                identifier: self.checkpointIdentifier,
                params: self.params,
                traceID: self.traceID
            )
            XCTAssertEqual(Self.noActionReason(result.resolution), .configurationUnavailable)
            XCTAssertGreaterThan(self.loggedReasons(containing: reason), logged, reason)
        }
        let logged = self.loggedReasons(containing: history)
        let missingSource = try await self.resolve()
        XCTAssertEqual(Self.noActionReason(missingSource), .configurationUnavailable)
        XCTAssertGreaterThan(self.loggedReasons(containing: history), logged)
        XCTAssertTrue(self.workflowsProvider.invokedGetWorkflowParameters.isEmpty)
    }

    private func loggedReasons(containing reason: String) -> Int {
        return self.logger.messages.filter { $0.level == .error && $0.message.contains(reason) }.count
    }

    func testCountCancellationPropagatesBeforeFallback() async throws {
        self.checkpointsProvider.result = .success(.init(rules: [
            try self.cappedRule("first", workflowID: "skip"), Self.rule(workflowID: self.workflowID)
        ]))
        let resolver = self.makeResolver(eventCountSourceAt: { _ in { _, _ in throw CancellationError() } })
        do {
            _ = try await resolver.resolve(
                identifier: self.checkpointIdentifier,
                params: self.params,
                traceID: self.traceID
            )
            XCTFail("Expected count cancellation")
        } catch is CancellationError {
            XCTAssertTrue(self.workflowsProvider.invokedGetWorkflowParameters.isEmpty)
        }
    }

    func testStaleCountFailureRetriesWithFreshSnapshot() async throws {
        self.checkpointsProvider.result = .success(.init(rules: [
            try self.cappedRule("first", workflowID: self.workflowID)
        ]))
        let first = Date(timeIntervalSince1970: 1)
        let second = Date(timeIntervalSince1970: 2)
        let evaluator = LocalRulesEvaluator(dimensionProviders: [], currentAppUserIDProvider: { "user" },
                                            dateProvider: MockDateProvider(stubbedNow: first, subsequentNows: second))
        let resolver = self.makeResolver(eventCountSourceAt: { date in
            return { _, _ in
                if date == first {
                    self.checkpointsProvider.configGeneration += 1
                    self.audiencesProvider.configGeneration += 1
                    throw CheckpointRulesProviderError.payloadUnavailable
                }
                XCTAssertEqual(date, second)
                return 0
            }
        }, localRulesEvaluator: evaluator)
        let result = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
        XCTAssertEqual(Self.resolvedWorkflow(result.resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(self.workflowsProvider.invokedGetWorkflowParameters, [self.workflowID])
    }

    private func cappedRule(_ name: String, workflowID: String) throws -> CheckpointRule {
        let predicate = try RulesEngine.Value.fromJSONString(
            #"""
            {"===":[{"rc.eventCount":[
                "rule_delivered","\#(name)","period",300
            ]},0]}
            """#
        )
        return Self.rule(workflowID: workflowID, timingFrequencyPredicate: predicate)
    }

    func testCheckpointResolvesFirstRuleInServedOrder() async throws {
        let secondWorkflowID = "wf5678"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: self.workflowID),
            Self.rule(workflowID: secondWorkflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult[secondWorkflowID] = Self.workflowDataResult(
            id: secondWorkflowID
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(self.workflowsProvider.invokedGetWorkflowParameters, [self.workflowID])
    }

    func testDimensionProviderFailureResolvesConfigurationUnavailableWithoutFetchingOfferings() async throws {
        let fetchCount = Atomic<Int>(0)
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [FailingDimensionProvider()],
            currentAppUserIDProvider: { "user" }
        )
        let resolver = self.makeResolver(
            offeringsProvider: {
                fetchCount.modify { $0 += 1 }
                return self.offerings
            },
            localRulesEvaluator: evaluator
        )

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
        XCTAssertEqual(fetchCount.value, 0)
        XCTAssertTrue(self.workflowsProvider.invokedGetWorkflowParameters.isEmpty)
        self.logger.verifyMessageWasLogged(
            "The rules for checkpoint '\(self.checkpointIdentifier)' could not be evaluated:",
            level: .error
        )
    }

    func testCancellationWhileCollectingDimensionsPropagates() async {
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [CancellingDimensionProvider()],
            currentAppUserIDProvider: { "user" }
        )
        let resolver = self.makeResolver(localRulesEvaluator: evaluator)

        do {
            _ = try await resolver.resolve(
                identifier: self.checkpointIdentifier,
                params: self.params,
                traceID: self.traceID
            )
            XCTFail("Expected resolution to throw")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testFirstRuleWithoutOfferingMetadataResolvesWithoutFallingThrough() async throws {
        let workflowID = "wf_without_offering"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: workflowID),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult[workflowID] = Self.workflowDataResult(
            id: workflowID,
            offeringID: nil
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, workflowID)
        XCTAssertEqual(self.workflowsProvider.invokedGetWorkflowParameters, [workflowID])
    }

    func testFirstRuleWhoseOfferingIsMissingResolvesWithoutFallingThrough() async throws {
        let workflowID = "wf_missing_offering"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: workflowID),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult[workflowID] = Self.workflowDataResult(
            id: workflowID,
            offeringID: "missing"
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, workflowID)
        XCTAssertEqual(self.workflowsProvider.invokedGetWorkflowParameters, [workflowID])
    }

    func testFirstRuleWhoseWorkflowFailsToLoadDoesNotFallThrough() async throws {
        let unavailableWorkflowID = "wf_unavailable"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: unavailableWorkflowID),
            Self.rule(workflowID: self.workflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowError[unavailableWorkflowID] = .notFound

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
        XCTAssertEqual(self.workflowsProvider.invokedGetWorkflowParameters, [unavailableWorkflowID])
    }

    func testNoPresentableRuleResolvesConfigurationUnavailableWithoutFetchingOfferings() async throws {
        self.workflowsProvider.stubbedGetWorkflowResult = [:]
        self.workflowsProvider.stubbedGetWorkflowError[self.workflowID] = .notFound
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            return self.offerings
        }

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
        XCTAssertEqual(fetchCount.value, 0)
    }

    func testOfferingsFetchFailureResolvesConfigurationUnavailable() async throws {
        let resolver = self.makeResolver {
            throw ErrorUtils.networkError(message: "Offline")
        }

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testSuccessfulResolutionIncludesWorkflowUIConfigAndAllOfferings() async throws {
        let secondaryOffering = Self.offering(id: "secondary")
        self.offerings = Self.offerings([self.offering, secondaryOffering])

        let resolution = try await self.resolve()
        let resolved = try XCTUnwrap(Self.resolvedWorkflow(resolution))

        XCTAssertEqual(resolved.workflow.id, self.workflowID)
        XCTAssertEqual(resolved.uiConfig, .empty)
        XCTAssertEqual(Set(resolved.offerings.all.keys), [self.offeringID, secondaryOffering.identifier])
    }

    func testConfigGenerationChangeDuringResolutionRetriesOnce() async throws {
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            if fetchCount.value == 1 {
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
            }
            return self.offerings
        }

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(fetchCount.value, 2)
    }

    func testConfigChangingDuringBothResolutionAttemptsReturnsConfigurationUnavailable() async throws {
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            self.checkpointsProvider.configGeneration += 1
            self.audiencesProvider.configGeneration += 1
            return self.offerings
        }

        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(Self.noActionReason(resolved.resolution), .configurationUnavailable)
        XCTAssertEqual(resolved.traceID, self.traceID)
        XCTAssertEqual(fetchCount.value, 2)
    }

    func testConfigGenerationChangeDuringAudienceEvaluationRetriesBeforeResolving() async throws {
        let configurationCount = Atomic<Int>(0)
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            return self.offerings
        }
        self.audiencesProvider.onConfiguration = {
            configurationCount.modify { $0 += 1 }
            if configurationCount.value == 1 {
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
            }
        }

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(configurationCount.value, 2)
        XCTAssertEqual(fetchCount.value, 1, "The stale attempt should not resolve its matched rule")
    }

    func testStaleUnavailableAudienceConfigurationRetries() async throws {
        let configurationCount = Atomic<Int>(0)
        self.audiencesProvider.onConfiguration = {
            let count = configurationCount.modify { $0 += 1; return $0 }
            self.audiencesProvider.configurationUnavailable = count == 1
            if count == 1 {
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
            }
        }

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(configurationCount.value, 2)
    }

    func testStaleEmptyRulesRetry() async throws {
        let rulesRequestCount = Atomic<Int>(0)
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: []))
        self.checkpointsProvider.onRules = {
            let count = rulesRequestCount.modify { $0 += 1; return $0 }
            if count == 1 {
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
                self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
                    Self.rule(workflowID: self.workflowID)
                ]))
            }
        }

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(rulesRequestCount.value, 2)
    }

    func testAppUserChangeDuringAudienceEvaluationRetriesAgainstTheNewGeneration() async throws {
        let currentAppUserID = Atomic("user-a")
        let evaluationCount = Atomic(0)
        let provider = CheckpointTestDimensionProvider(name: "identity_flipper") { _ in
            let count = evaluationCount.modify { $0 += 1; return $0 }
            if count == 1 {
                currentAppUserID.value = "user-b"
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
            }
            return [:]
        }
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [provider],
            currentAppUserIDProvider: { currentAppUserID.value }
        )

        let resolution = try await self.makeResolver(localRulesEvaluator: evaluator).resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
        XCTAssertEqual(evaluationCount.value, 2)
        self.logger.verifyMessageWasNotLogged(
            "The rules for checkpoint '\(self.checkpointIdentifier)' could not be evaluated:",
            level: .error,
            allowNoMessages: true
        )
    }

    func testOfferingsAreFetchedOnceForTheMatchingRule() async throws {
        let secondWorkflowID = "wf5678"
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: self.workflowID),
            Self.rule(workflowID: secondWorkflowID)
        ]))
        self.workflowsProvider.stubbedGetWorkflowResult[secondWorkflowID] = Self.workflowDataResult(
            id: secondWorkflowID
        )
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            return self.offerings
        }

        _ = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(fetchCount.value, 1)
    }

    // MARK: - Audience evaluation

    func testFirstRuleWhoseAudienceMatchesDeterminesTheWorkflow() async throws {
        let secondWorkflowID = "wf5678"
        self.stubTwoRules(secondWorkflowID: secondWorkflowID)
        self.audiencesProvider.rulesByAudienceID = [
            "audience_\(self.workflowID)": "false",
            "audience_\(secondWorkflowID)": "true"
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, secondWorkflowID)
    }

    func testAudienceConfigurationLoadsOnceForAllRules() async throws {
        let secondWorkflowID = "wf5678"
        self.stubTwoRules(secondWorkflowID: secondWorkflowID)

        _ = try await self.resolve()

        XCTAssertEqual(self.audiencesProvider.configurationRequestCount, 1)
    }

    func testCheckpointWhoseAudiencesAllMissMatchesResolvesNoMatch() async throws {
        self.audiencesProvider.defaultRules = "false"

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
    }

    /// An audience the SDK couldn't read is not the same answer as one the customer is outside of, so it can't
    /// report `noMatch`, and it can't let a lower-priority rule win either.
    func testMissingAudienceBeforeAMatchResolvesConfigurationUnavailable() async throws {
        let secondWorkflowID = "wf5678"
        self.stubTwoRules(secondWorkflowID: secondWorkflowID)
        self.audiencesProvider.defaultRules = nil
        self.audiencesProvider.rulesByAudienceID = ["audience_\(secondWorkflowID)": "true"]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
        XCTAssertTrue(self.workflowsProvider.invokedGetWorkflowParameters.isEmpty)
    }

    func testCustomVariablesAreAvailableToAudiencePredicates() async throws {
        self.audiencesProvider.defaultRules = #"{"==":[{"var":"custom.plan"},"pro"]}"#
        let resolver = self.makeResolver()

        let matched = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: CheckpointParams(customVariables: ["plan": .string("pro")]),
            traceID: self.traceID
        ).resolution
        let missed = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: CheckpointParams(customVariables: ["plan": .string("free")]),
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.resolvedWorkflow(matched)?.workflow.id, self.workflowID)
        XCTAssertEqual(Self.noActionReason(missed), .noMatch)
    }

    /// A malformed predicate is an evaluation failure, not a lookup failure: the audience was read, the engine
    /// just couldn't run it. That doesn't block a lower-priority rule from winning on its own merits.
    func testMalformedAudienceBeforeAMatchDoesNotPreventALaterWorkflow() async throws {
        let secondWorkflowID = "wf5678"
        self.stubTwoRules(secondWorkflowID: secondWorkflowID)
        self.audiencesProvider.rulesByAudienceID = [
            "audience_\(self.workflowID)": "{not-json",
            "audience_\(secondWorkflowID)": "true"
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, secondWorkflowID)
    }

    /// A predicate the engine can't evaluate leaves the customer's membership unknown, so when nothing else
    /// matches, resolution can't claim they simply didn't match.
    func testUnevaluatablePredicateResolvesConfigurationUnavailable() async throws {
        self.audiencesProvider.defaultRules = "{not-json"

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testStaleConfigurationAfterUnevaluatablePredicateRetriesBeforeReturningUnavailable() async throws {
        let dimensionEvaluationCount = Atomic<Int>(0)
        let evaluator = LocalRulesEvaluator(
            dimensionProviders: [CallbackDimensionProvider {
                let count = dimensionEvaluationCount.modify { $0 += 1; return $0 }
                if count == 1 {
                    self.checkpointsProvider.configGeneration += 1
                    self.audiencesProvider.configGeneration += 1
                }
            }],
            currentAppUserIDProvider: { "user" }
        )
        self.audiencesProvider.defaultRules = "{not-json"
        let resolver = self.makeResolver(localRulesEvaluator: evaluator)

        let resolution = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        ).resolution

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
        XCTAssertEqual(dimensionEvaluationCount.value, 2)
    }

    // MARK: - Served audience payloads

    /// Empty rules are a documented payload shape. The engine only dispatches single-key objects, and every
    /// object is truthy, so `{}` matches everyone rather than nobody. Worth pinning: it is the opposite of how
    /// the backend fails closed.
    func testAudienceWithEmptyRulesMatchesEveryone() async throws {
        self.audiencesProvider.rulesByAudienceID = [
            "audience": try Self.servedRules(#"{ "id": "audience", "rules": {} }"#)
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, self.workflowID)
    }

    /// The backend substitutes an always-false predicate for an audience it can't express for the SDK, so a
    /// fail-closed audience has to resolve to a clean non-match rather than an error.
    func testFailClosedAudienceResolvesNoMatch() async throws {
        self.audiencesProvider.rulesByAudienceID = [
            "audience": try Self.servedRules(#"{ "id": "audience", "rules": { "==": [1, 0] } }"#)
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
    }

    /// No dimension provider supplies `last_seen.*`, so the audience rule is treated as a non-match.
    func testAudienceOnAnUnsuppliedVariableResolvesNoMatch() async throws {
        self.audiencesProvider.rulesByAudienceID = [
            "audience": try Self.servedRules(
                #"{ "id": "audience", "rules": { "in": [{ "var": "last_seen.country" }, ["ES"]] } }"#
            )
        ]

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
    }

    /// An unresolved variable must not be converted into a match by negation.
    func testNegatedAudienceOnAnUnsuppliedVariableResolvesNoMatch() async throws {
        self.audiencesProvider.rulesByAudienceID = [
            "audience": try Self.servedRules(
                #"{ "id": "audience", "rules": { "!": [{ "==": [{ "var": "last_seen.country" }, "NL"] }] } }"#
            )
        ]

        let resolution = try await self.resolve()

        XCTAssertNil(Self.resolvedWorkflow(resolution))
        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
    }

    func testAudienceOnAnUnsuppliedVariableDoesNotBlockALaterMatch() async throws {
        let secondWorkflowID = "wf5678"
        self.stubTwoRules(secondWorkflowID: secondWorkflowID)
        self.audiencesProvider.rulesByAudienceID["audience_\(self.workflowID)"] =
            #"{ "in": [{ "var": "last_seen.country" }, ["ES"]] }"#
        self.audiencesProvider.rulesByAudienceID["audience_\(secondWorkflowID)"] = "true"

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.id, secondWorkflowID)
    }

    /// Decodes with the real `Audience` decoder, so what gets evaluated is the string a served payload
    /// actually produces rather than a hand-written one.
    private static func servedRules(_ json: String) throws -> String {
        return try JSONDecoder.default.decode(Audience.self, from: Data(json.utf8)).rules
    }

    // MARK: - Terminal offering workflows

    func testTerminalOfferingWorkflowResolvesItsOfferingWithoutAWorkflowToPresent() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedOffering(resolution)?.identifier, self.offeringID)
        XCTAssertNil(Self.resolvedWorkflow(resolution))
    }

    func testTerminalOfferingWorkflowAttributesPackagesToCheckpoint() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolution = try await self.resolve()
        let offering = try XCTUnwrap(Self.resolvedOffering(resolution))

        XCTAssertTrue(offering.availablePackages.allSatisfy {
            $0.presentedOfferingContext.checkpointIdentifier == self.checkpointIdentifier
        })
        XCTAssertTrue(self.offering.availablePackages.allSatisfy {
            $0.presentedOfferingContext.checkpointIdentifier == nil
        })
    }

    func testTerminalOfferingWorkflowAttributesPackagesToTheHitTraceID() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolved = try await self.resolveCheckpoint()
        let offering = try XCTUnwrap(Self.resolvedOffering(resolved.resolution))
        let hit = CheckpointEvent.Data(identifier: self.checkpointIdentifier, date: Date(), resolved: resolved)

        let package = try XCTUnwrap(offering.availablePackages.first)
        XCTAssertEqual(package.presentedOfferingContext.traceID, hit.traceID)
    }

    func testTerminalOfferingWorkflowWithoutPackagesReportsTheResolutionTraceID() async throws {
        self.offerings = Self.offerings([
            Offering(identifier: self.offeringID, serverDescription: "Test offering", availablePackages: [],
                     webCheckoutUrl: nil)
        ])
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolved = try await self.resolveCheckpoint()

        guard case let .matchedOffering(_, traceID, _) = resolved.resolution else {
            return XCTFail("Expected a matched offering, got \(resolved.resolution)")
        }
        XCTAssertEqual(resolved.traceID, traceID)
    }

    func testTerminalOfferingWorkflowReadsItsOfferingFromTheStep() async throws {
        let secondaryOffering = Self.offering(id: "secondary")
        self.offerings = Self.offerings([self.offering, secondaryOffering])
        self.stubOfferingWorkflow(offeringID: secondaryOffering.identifier)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedOffering(resolution)?.identifier, secondaryOffering.identifier)
    }

    func testTerminalOfferingWorkflowWhoseOfferingIsUnavailableResolvesConfigurationUnavailable() async throws {
        self.stubOfferingWorkflow(offeringID: "missing")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    private func stubTwoRules(secondWorkflowID: String) {
        let audienceIDs = ["audience_\(self.workflowID)", "audience_\(secondWorkflowID)"]
        self.checkpointsProvider.result = .success(CheckpointRuleSet(rules: [
            Self.rule(workflowID: self.workflowID, audienceID: audienceIDs[0]),
            Self.rule(workflowID: secondWorkflowID, audienceID: audienceIDs[1])
        ]))
        self.audiencesProvider.registerDefaultAudienceIdentifiers(audienceIDs)
        self.workflowsProvider.stubbedGetWorkflowResult[secondWorkflowID] = Self.workflowDataResult(
            id: secondWorkflowID
        )
    }

    func testInvalidGatingOnAnyStepDoesNotFallThroughToALaterRule() async throws {
        self.stubTwoRules(secondWorkflowID: "wf_later")
        let invalidGates: [AnyDecodable] = [
            .null, .string("hard"), .object(["type": .string("unknown")]),
            .object(["type": .string("hard")])
        ]
        var offeringsFetched = 0
        let resolver = self.makeResolver(offeringsProvider: {
            offeringsFetched += 1
            return self.offerings
        })

        for gate in invalidGates {
            self.workflowsProvider.stubbedGetWorkflowResult[self.workflowID] = Self.workflowDataResult(
                id: self.workflowID,
                gates: [nil, gate]
            )

            let resolved = try await resolver.resolve(
                identifier: self.checkpointIdentifier,
                params: self.params,
                traceID: self.traceID
            )

            XCTAssertEqual(Self.noActionReason(resolved.resolution), .configurationUnavailable)
            XCTAssertNil(resolved.checkpointRuleID)
        }

        XCTAssertEqual(offeringsFetched, 0)
        XCTAssertFalse(self.workflowsProvider.invokedGetWorkflowParameters.contains("wf_later"))
    }

    func testSoftAndHardGatesAllowWorkflowResolution() async throws {
        self.workflowsProvider.stubbedGetWorkflowResult[self.workflowID] = Self.workflowDataResult(
            id: self.workflowID,
            gates: [
                .object(["type": .string("soft")]),
                .object(["type": .string("hard"), "entitlement_identifiers": .array([.string("pro")])])
            ]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedWorkflow(resolution)?.workflow.steps["step_1"]?.gating, .soft)
        XCTAssertEqual(
            Self.resolvedWorkflow(resolution)?.workflow.steps["step_2"]?.gating,
            .hard(entitlementIdentifiers: ["pro"])
        )
    }

    func testInvalidGatingOnTerminalOfferingDoesNotFallThroughToALaterRule() async throws {
        self.stubTwoRules(secondWorkflowID: "wf_later")
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            gating: .object(["type": .string("hard")])
        )
        var offeringsFetched = 0
        let resolver = self.makeResolver(offeringsProvider: {
            offeringsFetched += 1
            return self.offerings
        })

        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(Self.noActionReason(resolved.resolution), .configurationUnavailable)
        XCTAssertNil(resolved.checkpointRuleID)
        XCTAssertEqual(offeringsFetched, 0)
        XCTAssertFalse(self.workflowsProvider.invokedGetWorkflowParameters.contains("wf_later"))
    }

    /// The audience gate runs before the workflow body decides between presenting and handing back an
    /// offering, so a terminal-offering rule nobody matches must not hand back its offering either.
    func testAudienceGateAppliesToTerminalOfferingRulesToo() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)
        self.audiencesProvider.defaultRules = "false"

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .noMatch)
        XCTAssertNil(Self.resolvedOffering(resolution))
    }

    func testOfferingStepWithoutAnOfferingIdentifierResolvesConfigurationUnavailable() async throws {
        self.stubOfferingWorkflow(offeringID: nil)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testOfferingStepWithABlankOfferingIdentifierResolvesConfigurationUnavailable() async throws {
        self.stubOfferingWorkflow(offeringID: "   ")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testOfferingStepMixedWithAnotherStepResolvesConfigurationUnavailable() async throws {
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            extraSteps: ["step_2": WorkflowStep(id: "step_2", type: "screen", screenId: nil)]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testWorkflowWhoseInitialStepIsMissingResolvesConfigurationUnavailable() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID, initialStepID: "somewhere_else")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testUIWorkflowContainingAnOfferingStepResolvesConfigurationUnavailable() async throws {
        // Initial step is the screen step, so the offering step is an unreachable extra.
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            initialStepID: "step_2",
            extraSteps: ["step_2": WorkflowStep(id: "step_2", type: "screen", screenId: nil)]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    /// Prewarming reads its fonts from `uiConfig`, not from the workflow's screens, so a screenless
    /// offering workflow would still download every app font if it were scheduled here.
    func testTerminalOfferingWorkflowDoesNotScheduleAssetPrewarming() async throws {
        // Without this the assertion would pass vacuously: nothing prewarms below iOS 15.
        try requireWorkflowPrewarmingAvailability()

        let cache = MockPaywallCacheWarming()
        self.workflowManager = WorkflowManager(
            workflowsConfigProvider: self.workflowsProvider,
            paywallCache: cache,
            operationDispatcher: MockOperationDispatcher()
        )
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedOffering(resolution)?.identifier, self.offeringID)
        XCTAssertFalse(cache.invokedPrewarmWorkflowAssets)
    }

    func testResolvedWorkflowSchedulesAssetPrewarming() async throws {
        try requireWorkflowPrewarmingAvailability()

        let cache = MockPaywallCacheWarming()
        self.workflowManager = WorkflowManager(
            workflowsConfigProvider: self.workflowsProvider,
            paywallCache: cache,
            operationDispatcher: MockOperationDispatcher()
        )

        let resolution = try await self.resolve()

        XCTAssertNotNil(Self.resolvedWorkflow(resolution))
        XCTAssertEqual(cache.invokedPrewarmWorkflowAssetIDs, [self.workflowID])
    }

    func testTerminalOfferingStepTracksStepStartedThenCompletedSharingTheResolutionTraceID() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)

        let resolved = try await self.resolveCheckpoint()

        XCTAssertEqual(self.trackedEvents.count, 2)
        guard case let .stepStarted(_, started) = self.trackedEvents[0],
              case let .stepCompleted(_, completed) = self.trackedEvents[1] else {
            return XCTFail("Expected stepStarted then stepCompleted, got \(self.trackedEvents)")
        }
        XCTAssertEqual(started.workflowId, self.workflowID)
        XCTAssertEqual(started.stepId, "step_1")
        XCTAssertEqual(started.stepType, "offering")
        XCTAssertEqual(started.entryReason, "start")
        XCTAssertEqual(started.isFirstStep, true)
        XCTAssertEqual(started.isLastStep, true)
        XCTAssertEqual(completed.stepId, started.stepId)
        XCTAssertNil(completed.toStepId)
        XCTAssertEqual(started.traceId, resolved.traceID)
        XCTAssertEqual(completed.traceId, resolved.traceID)
    }

    func testTerminalOfferingStepWhoseOfferingIsUnavailableTracksStartedButNotCompleted() async throws {
        self.stubOfferingWorkflow(offeringID: "missing")

        let resolved = try await self.resolveCheckpoint(identifier: nil)

        XCTAssertEqual(self.trackedEvents.count, 1)
        guard case let .stepStarted(_, started) = self.trackedEvents[0] else {
            return XCTFail("Expected stepStarted, got \(self.trackedEvents)")
        }
        XCTAssertEqual(started.traceId, resolved.traceID)
    }

    func testTerminalOfferingStepEventsCarryTheBlobRefAndExperimentData() async throws {
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            workflowBlobRef: "blob-ref-1",
            experimentParams: ["experiment_id": .string("exp_abc"), "experiment_variant": .string("b")]
        )

        _ = try await self.resolve()

        XCTAssertEqual(self.trackedEvents.count, 2)
        for event in self.trackedEvents {
            XCTAssertEqual(event.data.workflowBlobRef, "blob-ref-1")
            XCTAssertEqual(event.data.experiment?.experimentId, "exp_abc")
            XCTAssertEqual(event.data.experiment?.experimentVariant, "b")
        }
    }

    func testTerminalOfferingStepEventsHaveNoExperimentDataWithoutABlobRef() async throws {
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            workflowBlobRef: nil,
            experimentParams: ["experiment_id": .string("exp_abc"), "experiment_variant": .string("b")]
        )

        _ = try await self.resolve()

        XCTAssertEqual(self.trackedEvents.count, 2)
        for event in self.trackedEvents {
            XCTAssertNil(event.data.workflowBlobRef)
            XCTAssertNil(event.data.experiment)
        }
    }

    func testTerminalOfferingPreservesFlowContextForCustomPaywallImpressions() async throws {
        let embeddedStepID = "wf_offering~exp~b~offering"
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            stepID: embeddedStepID,
            workflowBlobRef: "blob-ref-1"
        )

        let resolution = try await self.resolve()
        let offering = try XCTUnwrap(Self.resolvedOffering(resolution))
        let params = CustomPaywallImpressionParams(paywallId: "custom", offering: offering)
        let data = CustomPaywallEvent.Data(
            paywallId: params.paywallId,
            offeringId: params.offeringId,
            presentedOfferingContext: params.presentedOfferingContext
        )
        let encoded = try JSONEncoder.default.encode(data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        XCTAssertEqual(json["workflow_id"] as? String, self.workflowID)
        XCTAssertEqual(json["step_id"] as? String, embeddedStepID)
        XCTAssertEqual(json["blob_ref"] as? String, "blob-ref-1")
        XCTAssertNil(self.offering.presentedOfferingContext?.checkpointIdentifier)
        XCTAssertNil(self.offering.presentedOfferingContext?.workflowId)
    }

    func testStaleAttemptDiscardsItsStepEventsSoOnlyTheRetriedAnswerIsTracked() async throws {
        self.stubOfferingWorkflow(offeringID: self.offeringID)
        let fetchCount = Atomic<Int>(0)
        let resolver = self.makeResolver {
            fetchCount.modify { $0 += 1 }
            // The first attempt goes stale while its offering step is loading, after its events were built.
            if fetchCount.value == 1 {
                self.checkpointsProvider.configGeneration += 1
                self.audiencesProvider.configGeneration += 1
            }
            return self.offerings
        }

        let resolved = try await resolver.resolve(
            identifier: self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )

        XCTAssertEqual(fetchCount.value, 2)
        XCTAssertEqual(self.trackedEvents.count, 2)
        XCTAssertEqual(resolved.traceID, self.traceID)
        XCTAssertEqual(Set(self.trackedEvents.map(\.data.traceId)), [self.traceID])
    }

    func testTerminalOfferingStepWithoutAnOfferingIdentifierTracksNoStepEvents() async throws {
        self.stubOfferingWorkflow(offeringID: nil)

        _ = try await self.resolve()

        XCTAssertTrue(self.trackedEvents.isEmpty)
    }

    func testTerminalAdStepTracksStepStartedThenCompletedSharingTheResolutionTraceID() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob")

        let resolved = try await self.resolveCheckpoint()

        XCTAssertEqual(self.trackedEvents.count, 2)
        guard case let .stepStarted(_, started) = self.trackedEvents[0],
              case let .stepCompleted(_, completed) = self.trackedEvents[1] else {
            return XCTFail("Expected stepStarted then stepCompleted, got \(self.trackedEvents)")
        }
        XCTAssertEqual(started.stepType, "ad")
        XCTAssertEqual(started.entryReason, "start")
        XCTAssertEqual(started.isFirstStep, true)
        XCTAssertEqual(started.isLastStep, true)
        XCTAssertEqual(started.traceId, resolved.traceID)
        XCTAssertEqual(completed.traceId, resolved.traceID)
    }

    func testTerminalAdStepWithoutAnAdIdentifierTracksStartedButNotCompleted() async throws {
        self.stubAdWorkflow(adIdentifier: nil, mediator: "admob")

        _ = try await self.resolve()

        XCTAssertEqual(self.trackedEvents.count, 1)
        guard case .stepStarted = self.trackedEvents[0] else {
            return XCTFail("Expected stepStarted, got \(self.trackedEvents)")
        }
    }

    func testUIWorkflowResolutionSharesItsTraceIDWithTheHit() async throws {
        let resolved = try await self.resolveCheckpoint()

        let workflow = try XCTUnwrap(Self.resolvedWorkflow(resolved.resolution))
        XCTAssertEqual(workflow.traceId, resolved.traceID)
    }

    func testUIWorkflowResolutionTracksNoStepEvents() async throws {
        _ = try await self.resolve()

        XCTAssertTrue(self.trackedEvents.isEmpty)
    }

    /// An offering step renders nothing, so anything else it happens to carry is ignored rather than
    /// treated as unservable.
    func testOfferingStepAncillaryFieldsDoNotPreventResolution() async throws {
        self.stubOfferingWorkflow(
            offeringID: self.offeringID,
            screenID: "screen_1",
            triggers: [WorkflowTrigger(name: nil, type: .onPress, actionId: "action_1", componentId: "component_1")],
            triggerActions: ["action_1": .step(stepId: "step_1")]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedOffering(resolution)?.identifier, self.offeringID)
    }

    // MARK: - Terminal ad workflows

    func testTerminalAdWorkflowResolvesItsAdWithoutAWorkflowToPresent() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob")

        let resolution = try await self.resolve()

        let adStep = Self.resolvedAd(resolution)
        XCTAssertEqual(adStep?.adIdentifier, "ad_unit_1")
        XCTAssertEqual(adStep?.mediator, .adMob)
        XCTAssertEqual(adStep?.adFormat, .interstitial)
        XCTAssertNil(Self.resolvedWorkflow(resolution))
    }

    func testLowercaseWireMediatorResolvesToCanonicalMediatorName() async throws {
        // The backend serializes the mediator as `admob`; presenters match against `MediatorName.adMob`.
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob")

        let resolution = try await self.resolve()

        let mediator = Self.resolvedAd(resolution)?.mediator
        XCTAssertEqual(mediator, .adMob)
        XCTAssertEqual(mediator?.rawValue, MediatorName.adMob.rawValue)
    }

    func testCanonicallyCasedMediatorResolvesToCanonicalMediatorName() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: MediatorName.adMob.rawValue)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedAd(resolution)?.mediator, .adMob)
    }

    func testUnknownMediatorResolvesAsItsRawValue() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "Some_Future_Mediator")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedAd(resolution)?.mediator, MediatorName(rawValue: "Some_Future_Mediator"))
    }

    func testAdStepWithoutAnAdIdentifierResolvesConfigurationUnavailable() async throws {
        self.stubAdWorkflow(adIdentifier: nil, mediator: "admob")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testAdStepWithoutAMediatorResolvesConfigurationUnavailable() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: nil)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testAdStepFormatsResolveToCanonicalAdFormats() async throws {
        // The backend serializes the same raw values as core's `AdFormat` statics, so no normalization applies.
        let expectations: [(wire: String, format: AdFormat)] = [
            ("interstitial", .interstitial),
            ("rewarded", .rewarded),
            ("rewarded_interstitial", .rewardedInterstitial)
        ]

        for (wire, format) in expectations {
            self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob", adFormat: wire)

            let resolution = try await self.resolve()

            XCTAssertEqual(Self.resolvedAd(resolution)?.adFormat, format, "wire value '\(wire)'")
        }
    }

    func testUnknownAdFormatResolvesAsItsRawValue() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob", adFormat: "some_future_format")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.resolvedAd(resolution)?.adFormat, AdFormat(rawValue: "some_future_format"))
    }

    func testAdStepVerifiesRewardsUnlessVerificationIsNone() async throws {
        let expectations: [(wire: String?, rewardVerificationEnabled: Bool)] = [
            (nil, true),
            ("server_side", true),
            ("some_future_mode", true),
            ("none", false)
        ]

        for (wire, rewardVerificationEnabled) in expectations {
            self.stubAdWorkflow(
                adIdentifier: "ad_unit_1",
                mediator: "admob",
                adFormat: "rewarded",
                rewardVerification: wire
            )

            let resolution = try await self.resolve()

            XCTAssertEqual(
                Self.resolvedAd(resolution)?.rewardVerificationEnabled,
                rewardVerificationEnabled,
                "wire value '\(wire ?? "nil")'"
            )
        }
    }

    func testAdStepWithoutAnAdFormatResolvesConfigurationUnavailable() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob", adFormat: nil)

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testAdStepWithAnEmptyAdFormatResolvesConfigurationUnavailable() async throws {
        self.stubAdWorkflow(adIdentifier: "ad_unit_1", mediator: "admob", adFormat: "")

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testAdStepMixedWithAnotherStepResolvesConfigurationUnavailable() async throws {
        self.stubAdWorkflow(
            adIdentifier: "ad_unit_1",
            mediator: "admob",
            extraSteps: ["step_2": WorkflowStep(id: "step_2", type: "screen", screenId: nil)]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    func testUIWorkflowContainingAnAdStepResolvesConfigurationUnavailable() async throws {
        // Initial step is the screen step, so the ad step is an unreachable extra.
        self.stubAdWorkflow(
            adIdentifier: "ad_unit_1",
            mediator: "admob",
            initialStepID: "step_2",
            extraSteps: ["step_2": WorkflowStep(id: "step_2", type: "screen", screenId: nil)]
        )

        let resolution = try await self.resolve()

        XCTAssertEqual(Self.noActionReason(resolution), .configurationUnavailable)
    }

    private func stubAdWorkflow(
        adIdentifier: String?,
        mediator: String?,
        adFormat: String? = "interstitial",
        rewardVerification: String? = nil,
        initialStepID: String? = nil,
        extraSteps: [String: WorkflowStep] = [:]
    ) {
        let stepID = "step_1"
        var step = WorkflowStep(id: stepID, type: "ad", screenId: nil)
        var paramValues: [String: AnyDecodable] = [:]
        if let adIdentifier {
            paramValues["ad_identifier"] = .string(adIdentifier)
        }
        if let mediator {
            paramValues["mediator"] = .string(mediator)
        }
        if let adFormat {
            paramValues["ad_format"] = .string(adFormat)
        }
        if let rewardVerification {
            paramValues["reward_verification"] = .string(rewardVerification)
        }
        step.paramValues = paramValues

        var steps = extraSteps
        steps[stepID] = step

        self.workflowsProvider.stubbedGetWorkflowResult[self.workflowID] = WorkflowDataResult(
            workflow: PublishedWorkflow(
                id: self.workflowID,
                displayName: "Test",
                initialStepId: initialStepID ?? stepID,
                singleStepFallbackId: nil,
                steps: steps,
                screens: [:]
            ),
            uiConfig: .empty,
            enrolledVariants: nil
        )
    }

    private func stubOfferingWorkflow(
        offeringID: String?,
        stepID: String = "step_1",
        initialStepID: String? = nil,
        extraSteps: [String: WorkflowStep] = [:],
        screenID: String? = nil,
        triggers: [WorkflowTrigger] = [],
        triggerActions: [String: WorkflowTriggerAction] = [:],
        gating: AnyDecodable? = nil,
        workflowBlobRef: String? = nil,
        experimentParams: [String: AnyDecodable] = [:]
    ) {
        var step = WorkflowStep(
            id: stepID,
            type: "offering",
            screenId: screenID,
            triggers: triggers,
            triggerActions: triggerActions
        )
        if let offeringID {
            step.paramValues = ["offering": .object(["identifier": .string(offeringID)])]
        }
        step.paramValues["gating"] = gating
        step.paramValues.merge(experimentParams) { _, new in new }

        var steps = extraSteps
        steps[stepID] = step

        self.workflowsProvider.stubbedGetWorkflowResult[self.workflowID] = WorkflowDataResult(
            workflow: PublishedWorkflow(
                id: self.workflowID,
                displayName: "Test",
                initialStepId: initialStepID ?? stepID,
                singleStepFallbackId: nil,
                steps: steps,
                screens: [:]
            ),
            uiConfig: .empty,
            enrolledVariants: nil,
            workflowBlobRef: workflowBlobRef
        )
    }

    private func resolveCheckpoint(identifier: String? = nil) async throws -> ResolvedCheckpoint {
        try await self.makeResolver().resolve(
            identifier: identifier ?? self.checkpointIdentifier,
            params: self.params,
            traceID: self.traceID
        )
    }

    private func resolve(identifier: String? = nil) async throws -> CheckpointResolution {
        return try await self.resolveCheckpoint(identifier: identifier).resolution
    }

    private struct StubDeliveryHistory: CheckpointDeliveryAttemptProvider {
        func close() {}

        let countSourceAt: (Date) -> RulesEngine.EventCountSource?

        func attempt() -> CheckpointDeliveryAttempt {
            return .init(isCurrent: { true }, countSourceAt: self.countSourceAt, record: { _ in })
        }
    }

    private func makeResolver(
        offeringsProvider: (() async throws -> Offerings)? = nil,
        deliveryHistory: CheckpointDeliveryAttemptProvider? = nil,
        eventCountSourceAt: @escaping (Date) -> RulesEngine.EventCountSource? = { _ in nil },
        localRulesEvaluator: LocalRulesEvaluator = LocalRulesEvaluator(
            dimensionProviders: [],
            currentAppUserIDProvider: { "user" }
        )
    ) -> DefaultCheckpointWorkflowResolver {
        return DefaultCheckpointWorkflowResolver(
            checkpointsConfigProvider: self.checkpointsProvider,
            audiencesConfigProvider: self.audiencesProvider,
            localRulesEvaluator: localRulesEvaluator,
            workflowManager: self.workflowManager,
            offeringsProvider: offeringsProvider ?? { self.offerings },
            deliveryHistory: deliveryHistory ?? StubDeliveryHistory(countSourceAt: eventCountSourceAt),
            trackWorkflowEvent: { event in self.trackedEvents.append(event) }
        )
    }

    private static func noActionReason(_ resolution: CheckpointResolution) -> CheckpointResolutionReason? {
        guard case let .noAction(reason) = resolution else { return nil }
        return reason
    }

    private static func resolvedWorkflow(_ resolution: CheckpointResolution) -> ResolvedCheckpointWorkflow? {
        guard case let .matchedWorkflow(workflow) = resolution else { return nil }
        return workflow
    }

    private static func resolvedOffering(_ resolution: CheckpointResolution) -> Offering? {
        guard case let .matchedOffering(offering, _, _) = resolution else { return nil }
        return offering
    }

    private static func resolvedAd(_ resolution: CheckpointResolution) -> ResolvedAdStep? {
        guard case let .matchedAd(step) = resolution else { return nil }
        return step
    }

    private func rulesWithScheduledWorkflow(audienceID: String) throws -> CheckpointRuleSet {
        let payload = """
        {"rules":[
            {"audience_id":"\(audienceID)","workflow_id":"scheduled","schedule":{
                "start":"2026-12-10T12:00:00.123456Z","end":"2026-12-10T12:00:00.123458Z"
            }},
            {"audience_id":"audience","workflow_id":"\(self.workflowID)"}
        ]}
        """
        return try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(payload.utf8))
    }

    private static func rule(
        workflowID: String,
        audienceID: String = "audience",
        timingFrequencyPredicate: RulesEngine.Value? = nil,
        requiredFeatures: CheckpointRule.RequiredFeatures = .absent
    ) -> CheckpointRule {
        return CheckpointRule(id: "rule_\(workflowID)", audienceId: audienceID, workflowId: workflowID,
                              requiredFeatures: requiredFeatures, schedule: nil,
                              timingFrequencyPredicate: timingFrequencyPredicate)
    }

    private static func workflowDataResult(
        id: String,
        offeringID: String? = "default",
        gates: [AnyDecodable?] = [nil]
    ) -> WorkflowDataResult {
        var steps: [String: WorkflowStep] = [:]
        for (index, gate) in gates.enumerated() {
            var step = WorkflowStep(id: "step_\(index + 1)", type: "screen", screenId: nil)
            if let offeringID {
                step.paramValues = ["offering": .object(["identifier": .string(offeringID)])]
            }
            step.paramValues["gating"] = gate
            steps[step.id] = step
        }
        return WorkflowDataResult(
            workflow: PublishedWorkflow(
                id: id,
                displayName: "Test",
                initialStepId: "step_1",
                singleStepFallbackId: nil,
                steps: steps,
                screens: [:]
            ),
            uiConfig: .empty,
            enrolledVariants: nil
        )
    }

    private static func offering(id: String) -> Offering {
        let package = Package(
            identifier: "$rc_monthly",
            packageType: .monthly,
            storeProduct: StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "monthly")),
            offeringIdentifier: id,
            webCheckoutUrl: nil
        )
        return Offering(
            identifier: id,
            serverDescription: "Test offering",
            availablePackages: [package],
            webCheckoutUrl: nil
        )
    }

    private static func offerings(_ offerings: [Offering]) -> Offerings {
        let response = OfferingsResponse(
            currentOfferingId: nil,
            offerings: [],
            placements: nil,
            targeting: nil,
            uiConfig: nil
        )
        return Offerings(
            offerings: Dictionary(uniqueKeysWithValues: offerings.map { ($0.identifier, $0) }),
            currentOfferingID: nil,
            placements: nil,
            targeting: nil,
            contents: Offerings.Contents(response: response, httpResponseOriginalSource: .mainServer),
            loadedFromDiskCache: false
        )
    }

}

private final class MockAudiencesConfigProvider: AudiencesConfigProviderType {

    /// Every audience matches unless a test says otherwise, so rule ordering stays the subject of the
    /// tests that predate audience evaluation.
    var rulesByAudienceID: [String: String] = [:]
    var defaultRules: String? = "true" {
        didSet {
            for identifier in self.defaultAudienceIdentifiers {
                self.rulesByAudienceID[identifier] = self.defaultRules
            }
        }
    }
    var configGeneration = 0
    var configurationUnavailable = false
    var onConfiguration: (() -> Void)?
    private(set) var configurationRequestCount = 0
    private var defaultAudienceIdentifiers: Set<String> = ["audience"]

    init() {
        self.rulesByAudienceID["audience"] = "true"
    }

    func registerDefaultAudienceIdentifiers(_ identifiers: [String]) {
        self.defaultAudienceIdentifiers.formUnion(identifiers)
        for identifier in identifiers {
            self.rulesByAudienceID[identifier] = self.defaultRules
        }
    }

    func configuration() async throws -> AudienceConfigurationSnapshot? {
        self.configurationRequestCount += 1
        self.onConfiguration?()

        guard !self.configurationUnavailable else { return nil }

        return AudienceConfigurationSnapshot(
            audiences: Dictionary(uniqueKeysWithValues: self.rulesByAudienceID.map { identifier, rules in
                (identifier, Audience(id: identifier, rules: rules))
            }),
            configGeneration: self.configGeneration
        )
    }

    func isCurrent(_ snapshot: AudienceConfigurationSnapshot) -> Bool {
        return snapshot.configGeneration == self.configGeneration
    }

}

private struct FailingDimensionProvider: DimensionProvider {

    let name = "failing"

    func dimensions(at _: Date) async throws -> [String: DimensionValue] {
        throw FailingDimensionProviderError()
    }

}

private struct FailingDimensionProviderError: Error {}

private struct CancellingDimensionProvider: DimensionProvider {

    let name = "cancelling"

    func dimensions(at _: Date) async throws -> [String: DimensionValue] {
        throw CancellationError()
    }

}

private final class CallbackDimensionProvider: DimensionProvider, @unchecked Sendable {

    let name = "device"
    let callback: () -> Void

    init(callback: @escaping () -> Void) {
        self.callback = callback
    }

    func dimensions(at _: Date) async throws -> [String: DimensionValue] {
        self.callback()
        return [:]
    }

}

private struct CheckpointTestDimensionProvider: DimensionProvider {

    let name: String
    let dimensionsProvider: @MainActor @Sendable (Date) async throws -> [String: DimensionValue]

    func dimensions(at date: Date) async throws -> [String: DimensionValue] {
        return try await self.dimensionsProvider(date)
    }
}

private final class MockCheckpointsConfigProvider: CheckpointsConfigProviderType {

    var result: Result<CheckpointRuleSet?, CheckpointRulesProviderError> = .success(nil)
    var results: [Result<CheckpointRuleSet?, CheckpointRulesProviderError>] = []
    var error: Error?
    var configGeneration = 0
    var onRules: (() -> Void)?
    private(set) var requestedIdentifiers: [String] = []

    func rules(for identifier: String) async throws -> CheckpointRulesSnapshot? {
        self.requestedIdentifiers.append(identifier)
        if let error = self.error {
            throw error
        }
        let result = self.results.isEmpty ? self.result : self.results.removeFirst()
        let snapshot = try result.get().map {
            CheckpointRulesSnapshot(ruleSet: $0, configGeneration: self.configGeneration)
        }
        self.onRules?()
        return snapshot
    }

    func isCurrent(_ snapshot: CheckpointRulesSnapshot) -> Bool {
        return snapshot.configGeneration == self.configGeneration
    }

    func checkpointIds() async -> [String] {
        return []
    }

}

private extension CheckpointRuleSet {

    init(rules: [CheckpointRule]) {
        self.init(rules: rules, fallbackRules: .absent)
    }

}
