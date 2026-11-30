//
//  RulesEngineEvaluateTests.swift
//
//  Created by Antonio Pallares.
//

// Swift Testing is only available with the Xcode 16+ toolchain
#if compiler(>=5.9)
#if canImport(Testing)

import Testing

@testable import RevenueCat

@Suite("RulesEngine.evaluate")
struct RulesEngineEvaluateTests {

    @Test
    func nestedCountUsesTheEnclosingEvaluationSource() throws {
        let predicate = try RulesEngine.Value.fromJSONString(#"""
            {"rc.let":[{"rule":"a"},{"some":[["a"],{"===":[
                {"rc.eventCount":["rule_delivered",{"var":"rule"},"period",300]},1
            ]}]}]}
            """#)
        let matches = try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { rule, mode in
            #expect(rule == "a")
            #expect(mode == .period(windowSeconds: 300))
            return 1
        }
        #expect(matches)
        #expect(throws: RulesEngine.EvaluationError.unknown(message: "rc.eventCount source unavailable")) {
            try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:])
        }
    }

    @Test(arguments: [
        ([Int64](), true), ([0], false), ([300], false), ([301], true), ([-1], true),
        ([600, 86400], false), ([600, 86401], true)
    ])
    func combinedCaps(ages: [Int64], expected: Bool) throws {
        let predicate = try RulesEngine.Value.fromJSONString(#"""
            {"and":[{"===":[{"rc.eventCount":[
                "rule_delivered","a","period",300
            ]},0]},{"<":[{"rc.eventCount":[
                "rule_delivered","a","period",86400
            ]},2]}]}
            """#)
        let matches = try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { _, mode in
            guard case .period(let window) = mode else {
                Issue.record("Expected period mode")
                return 0
            }
            return Int64(ages.filter { (0...window).contains($0) }.count)
        }
        #expect(matches == expected)
    }

    @Test(arguments: [
        #"["private-value","a","period",1]"#,
        #"["rule_delivered"," ","period",1]"#,
        #"["rule_delivered","a","period"]"#,
        #"["rule_delivered","a","period",0]"#,
        #"["rule_delivered","a","period",-1]"#,
        #"["rule_delivered","a","period",1.5]"#,
        #"["rule_delivered","a","period","1"]"#,
        #"["rule_delivered","a","session",1]"#,
        #"["rule_delivered","a","ever",1]"#,
        #"["rule_delivered","a","unknown"]"#,
        #"["rule_delivered","a",1]"#,
        #"["rule_delivered","a","period",1,2]"#,
        "[]"
    ])
    func invalidArgumentsFailBeforeReadingHistory(arguments: String) throws {
        let predicate = try RulesEngine.Value.fromJSONString("{\"rc.eventCount\":\(arguments)}")
        do {
            _ = try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { _, _ in
                Issue.record("Invalid arguments reached the count source")
                return 0
            }
            Issue.record("Expected invalid arguments to fail")
        } catch let error as RulesEngine.EvaluationError {
            guard case .typeMismatch = error else {
                Issue.record("Expected a type mismatch")
                return
            }
            #expect(!error.description.contains("private-value"))
        }
    }

    @Test
    func sessionAndEverModesReachTheCountSource() throws {
        let predicate = try RulesEngine.Value.fromJSONString(#"""
            {"and":[
                {"===":[{"rc.eventCount":["rule_delivered","a","session"]},1]},
                {"===":[{"rc.eventCount":["rule_delivered","a","ever"]},2]}
            ]}
            """#)
        var receivedModes: [RulesEngine.EventCountMode] = []
        let matches = try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { _, mode in
            receivedModes.append(mode)
            return mode == .session ? 1 : 2
        }
        #expect(matches)
        #expect(receivedModes == [.session, .ever])
    }

    @Test
    func failedReadAndCancellationPropagateThroughZeroComparison() throws {
        let predicate = try RulesEngine.Value.fromJSONString(
            #"{"===":[{"rc.eventCount":["rule_delivered","a","ever"]},0]}"#
        )
        #expect(throws: RulesEngine.EvaluationError.unknown(message: "rc.eventCount read failed")) {
            try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { _, _ in
                throw RulesEngine.EvaluationError.unknown(message: "private-value")
            }
        }
        #expect(throws: CancellationError.self) {
            try RulesEngine.Evaluator.evaluate(predicate: predicate, variables: [:]) { _, _ in
                throw CancellationError()
            }
        }
    }

    @Test
    func evaluatesTruthyPredicate() throws {
        let result = RulesEngine.evaluate(predicate: "true", variables: [:])
        #expect(try result.get() == true)
    }

    @Test
    func evaluatesFalsyPredicate() throws {
        let result = RulesEngine.evaluate(predicate: "false", variables: [:])
        #expect(try result.get() == false)
    }

    @Test
    func evaluatesPredicateAgainstVariables() throws {
        let result = RulesEngine.evaluate(
            predicate: #"{"==":[{"var":"x"},1]}"#,
            variables: ["x": .int(1)]
        )
        #expect(try result.get() == true)
    }

    @Test
    func malformedJSONReturnsParseFailure() {
        let result = RulesEngine.evaluate(predicate: "{not json", variables: [:])
        guard case .failure(.parse) = result else {
            Issue.record("expected .failure(.parse), got \(result)")
            return
        }
    }

    @Test
    func unsupportedOperatorReturnsFailure() {
        let result = RulesEngine.evaluate(predicate: #"{"nope":[]}"#, variables: [:])
        guard case .failure(.unsupportedOperator) = result else {
            Issue.record("expected .failure(.unsupportedOperator), got \(result)")
            return
        }
    }
}

#endif
#endif
