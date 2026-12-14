//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointRulesTests.swift
//
//  Created by Facundo Menzella.

import Foundation
import Nimble
@testable import RevenueCat
import XCTest

/// Decodes the same checkpoint blob format used by the config provider.
final class CheckpointRulesTests: TestCase {

    // MARK: - Wire contract

    func testDecodesTheDocumentedExamplePayload() throws {
        let ruleSet = try Self.decode("""
        {
          "id": "chkpt_a1b2c3d4e5f6a7b8",
          "rules": [
            {
              "id": "chkptrule_1a2b3c4d5e6f7a8b",
              "audience_id": "aud_4412",
              "workflow_id": "wf-1"
            },
            {
              "id": "chkptrule_9z8y7x6w5v4u3t2s",
              "audience_id": "aud_4419",
              "workflow_id": "wf-2"
            }
          ]
        }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-1", "wf-2"]

        let first = try XCTUnwrap(ruleSet.rules.first)
        expect(first.id) == "chkptrule_1a2b3c4d5e6f7a8b"
        expect(first.audienceId) == "aud_4412"

        expect(ruleSet.rules.last?.audienceId) == "aud_4419"
    }

    func testRetainsAbsentMalformedAndCompiledTimingFrequencyPredicates() throws {
        let rules = try Self.decode("""
        {"rules":[
            {"audience_id":"a","workflow_id":"w"},
            {"audience_id":"a","workflow_id":"w","timing_frequency_predicate":null},
            {"audience_id":"a","workflow_id":"w","timing_frequency_predicate":"invalid"},
            {"audience_id":"a","workflow_id":"w","timing_frequency_predicate":{"rc.eventCount":[
                "rule_delivered","a","period",300
            ]}}
        ]}
        """).rules
        let count = try RulesEngine.Value.fromJSONString(
            #"{"rc.eventCount":["rule_delivered","a","period",300]}"#
        )
        XCTAssertEqual(rules.map(\.timingFrequencyPredicate), [nil, .null, .string("invalid"), count])
    }

    func testRetainsRequiredFeaturesAndMalformedMetadata() throws {
        let values = [
            ("", CheckpointRule.RequiredFeatures.absent),
            (#", "required_features":{"frequency_cap_v1":{"type":"stop"},"future_v1":{"type":"skip"}}"#,
             .valid(["frequency_cap_v1": .stop, "future_v1": .skip])),
            (#", "required_features":null"#, .invalid),
            (#", "required_features":[]"#, .invalid),
            (#", "required_features":{"future_v1":null}"#, .invalid),
            (#", "required_features":{"future_v1":{}}"#, .invalid),
            (#", "required_features":{"future_v1":{"type":"unknown"}}"#, .invalid),
            (#", "required_features":{"future_v1":{"type":1}}"#, .invalid)
        ]
        for (field, expected) in values {
            let rules = try Self.decode("""
            {"rules":[{"audience_id":"a","workflow_id":"first"\(field)}, \(Self.rule("second"))]}
            """).rules
            XCTAssertEqual(rules.map(\.workflowId), ["first", "second"], field)
            XCTAssertEqual(rules.first?.requiredFeatures, expected, field)
            XCTAssertEqual(rules.last?.requiredFeatures, .absent, field)
        }
    }

    func testRuleFallbackReferenceIsDecodedWithoutInvalidatingSiblings() throws {
        let rules = try Self.decode("""
        {"rules":[
            {"audience_id":"a","workflow_id":"first","required_features":{
                "future":{"type":"rule","rule_id":"target"}}},
            {"audience_id":"a","workflow_id":"second"}
        ]}
        """).rules
        XCTAssertEqual(rules.map(\.workflowId), ["first", "second"])
        XCTAssertEqual(rules[0].requiredFeatures, .valid(["future": .rule("target")]))
        XCTAssertEqual(rules[1].requiredFeatures, .absent)
    }

    func testMalformedRuleReferencesKeepTheSourceRuleInvalid() throws {
        let values = [#"{"type":"rule"}"#, #"{"type":"rule","rule_id":null}"#,
                      #"{"type":"rule","rule_id":1}"#, #"{"type":"rule","rule_id":""}"#]
        for value in values {
            let rules = try Self.decode("""
            {"rules":[{"audience_id":"a","workflow_id":"first",
            "required_features":{"future":\(value)}}, \(Self.rule("second"))]}
            """).rules
            XCTAssertEqual(rules.map(\.workflowId), ["first", "second"], value)
            XCTAssertEqual(rules[0].requiredFeatures, .invalid, value)
        }
    }

    func testFallbackRulesPreserveValidAndInvalidMaps() throws {
        let absent = try Self.decode(#"{"rules":[]}"#)
        XCTAssertEqual(absent.fallbackRules, .absent)
        let valid = try Self.decode("""
        {"rules":[\(Self.rule("normal"))], "fallback_rules":{
            "target":{"id":"source","audience_id":"a","workflow_id":"fallback"},
            "broken":null, "also_broken":{"audience_id":"a"}}}
        """)
        guard case let .valid(map) = valid.fallbackRules else { return XCTFail("Expected valid map") }
        XCTAssertEqual(valid.rules.map(\.workflowId), ["normal"])
        guard case let .valid(target) = map["target"] else { return XCTFail("Expected valid target") }
        XCTAssertEqual(target.id, "source")
        XCTAssertEqual(target.workflowId, "fallback")
        XCTAssertEqual(map["broken"], .invalid)
        XCTAssertEqual(map["also_broken"], .invalid)
        for value in ["null", "[]", "1"] {
            let decoded = try Self.decode("""
            {"rules":[\(Self.rule("normal"))],"fallback_rules":\(value)}
            """)
            XCTAssertEqual(decoded.rules.map(\.workflowId), ["normal"], value)
            XCTAssertEqual(decoded.fallbackRules, .invalid, value)
        }
        XCTAssertEqual(try Self.decode(#"{"fallback_rules":{}}"#).fallbackRules, .valid([:]))
    }

    func testDecodesEventCountModesWithTheirExpectedArguments() throws {
        let cases: [(String, RulesEngine.EventCountMode)] = [
            (#""period",300"#, .period(windowSeconds: 300)),
            (#""period",1.0"#, .period(windowSeconds: 1)),
            (#""ever""#, .ever),
            (#""session""#, .session)
        ]
        for (arguments, expectedMode) in cases {
            let ruleSet = try Self.decode("""
            {"rules":[{"audience_id":"a","workflow_id":"w","timing_frequency_predicate":{"rc.eventCount":[
                "rule_delivered","a",\(arguments)
            ]}}]}
            """)
            let predicate = try XCTUnwrap(ruleSet.rules.first?.timingFrequencyPredicate)
            let matches = try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { ruleID, mode in
                XCTAssertEqual(ruleID, "a")
                XCTAssertEqual(mode, expectedMode)
                return 1
            }
            XCTAssertTrue(matches)
        }
    }

    func testDecodesOptionalScheduleBounds() throws {
        let rules = try Self.decode("""
        {"rules":[
            {"audience_id":"a","workflow_id":"start-only","schedule":{"start":"2026-12-10T12:00:00.500Z"}},
            {"audience_id":"a","workflow_id":"end-only","schedule":{"end":"2026-12-10T12:00:00.500Z"}},
            {"audience_id":"a","workflow_id":"unscheduled"}
        ]}
        """).rules
        XCTAssertEqual(rules.map(\.workflowId), ["start-only", "end-only", "unscheduled"])

        let bound = try XCTUnwrap(ISO8601DateFormatter.default.date(from: "2026-12-10T12:00:00.500Z"))
        let before = bound.addingTimeInterval(-1)
        let after = bound.addingTimeInterval(1)
        let startOnly = try XCTUnwrap(rules[0].schedule)
        XCTAssertFalse(startOnly.contains(before))
        XCTAssertTrue(startOnly.contains(bound))
        XCTAssertTrue(startOnly.contains(after))
        let endOnly = try XCTUnwrap(rules[1].schedule)
        XCTAssertTrue(endOnly.contains(before))
        XCTAssertFalse(endOnly.contains(bound))
        XCTAssertFalse(endOnly.contains(after))
        XCTAssertNil(rules[2].schedule)
    }

    func testSkipsRulesWithMalformedSchedules() throws {
        let schedules = [
            "null",
            "[]",
            "{}",
            #"{"start":null}"#,
            #"{"start":"invalid","end":"2026-12-10T12:00:00Z"}"#,
            #"{"end":123}"#,
            #"{"start":"2026-12-10T12:00:00Zjunk"}"#,
            #"{"end":"2026-12-10T12:00:00.123456Zjunk"}"#,
            #"{"start":"2026-12-10T12:00:00Z\n"}"#,
            #"{"start":"2026-02-30T12:00:00Z"}"#,
            #"{"start":"2026-12-10T12:01:00Z","end":"2026-12-10T12:00:00Z"}"#,
            #"{"start":"2026-12-10T12:00:00Z","end":"2026-12-10T12:00:00Z"}"#
        ]
        for schedule in schedules {
            let rules = try Self.decode("""
            {"rules":[
                {"audience_id":"a","workflow_id":"invalid","schedule":\(schedule)},
                \(Self.rule("fallback"))
            ]}
            """).rules
            XCTAssertEqual(rules.map(\.workflowId), ["fallback"], schedule)
        }
    }

    func testDecodesACheckpointWithNoRules() throws {
        expect(try Self.decode(#"{ "id": "chkpt_abc" }"#).rules).to(beEmpty())
    }

    func testIgnoresUnknownFields() throws {
        let ruleSet = try Self.decode("""
        {
          "id": "chkpt_abc",
          "something_the_backend_added_later": true,
          "rules": [{ "audience_id": "aud_4412", "workflow_id": "wf-a", "state": "active", "frequency_cap": null }]
        }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-a"]
    }

    func testThrowsForAPayloadThatIsntAJSONObject() {
        expect { try Self.decode("not-json") }.to(throwError())
        expect { try Self.decode(#"["an", "array"]"#) }.to(throwError())
    }

    // MARK: - Ordering

    /// Rules are served in priority order, so decoding must not reorder them.
    func testPreservesTheServedRuleOrder() throws {
        let ruleSet = try Self.decode("""
        { "rules": [\(Self.rule("wf-c")), \(Self.rule("wf-a")), \(Self.rule("wf-b"))] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-c", "wf-a", "wf-b"]
    }

    // MARK: - Skipping malformed rules

    /// One bad rule shouldn't take out the whole checkpoint, and it shouldn't shift the others either.
    func testSkipsAMalformedRuleAndKeepsTheRest() throws {
        let ruleSet = try Self.decode("""
        { "rules": [\(Self.rule("wf-a")), { "audience_id": "aud_4412" }, \(Self.rule("wf-b"))] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-a", "wf-b"]
    }

    func testSkipsRulesMissingAnAudience() throws {
        let ruleSet = try Self.decode("""
        { "rules": [{ "workflow_id": "wf-no-audience" }, \(Self.rule("wf-valid"))] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-valid"]
    }

    func testSkipsRulesMissingAWorkflowId() throws {
        let ruleSet = try Self.decode("""
        { "rules": [{ "audience_id": "aud_4412" }, \(Self.rule("wf-valid"))] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-valid"]
    }

    /// An empty reference can't resolve to anything, so it's dropped at ingest like a missing one.
    func testSkipsRulesWithAnEmptyReference() throws {
        let ruleSet = try Self.decode("""
        { "rules": [
            { "audience_id": "aud_4412", "workflow_id": "" },
            { "audience_id": "", "workflow_id": "wf-no-audience" },
            \(Self.rule("wf-valid"))
        ] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-valid"]
    }

    func testSkipsRuleEntriesThatArentObjects() throws {
        let ruleSet = try Self.decode("""
        { "rules": ["not-a-rule", \(Self.rule("wf-valid"))] }
        """)

        expect(ruleSet.rules.map(\.workflowId)) == ["wf-valid"]
    }

    // MARK: - Helpers

    private static func decode(_ json: String) throws -> CheckpointRuleSet {
        return try JSONDecoder.default.decode(CheckpointRuleSet.self, from: Data(json.utf8))
    }

    private static func rule(_ workflowId: String) -> String {
        return #"{ "audience_id": "aud_4412", "workflow_id": "\#(workflowId)" }"#
    }

}
