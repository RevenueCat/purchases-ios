//
//  CustomOperators.swift
//
//  Created by Antonio Pallares.
//

import Foundation

extension RulesEngine {

    /// RevenueCat-specific JSON Logic operators.
    ///
    /// Operators here are namespaced under `rc.` so they cannot collide with a
    /// future standard JSON Logic operator.
    enum CustomOperators {

        // swiftlint:disable:next cyclomatic_complexity
        static func dispatch(
            op operatorName: String,
            args: Value,
            vars: Scope
        ) throws -> Value {
            switch operatorName {
            case "rc.eventCount":
                return try Self.eventCount(args: args, vars: vars)
            case "rc.entries":
                return try EntriesOperators.opEntries(args: args, vars: vars)
            case "rc.fromEntries":
                return try EntriesOperators.opFromEntries(args: args, vars: vars)

            case "rc.let":
                return try LetOperator.opLet(args: args, vars: vars)

            case "rc.lower":
                return try CaseOperators.opLower(args: args, vars: vars)
            case "rc.upper":
                return try CaseOperators.opUpper(args: args, vars: vars)

            case "rc.regexExtract":
                return try RegexOperators.opRegexExtract(args: args, vars: vars)
            case "rc.regexMatch":
                return try RegexOperators.opRegexMatch(args: args, vars: vars)
            case "rc.regexReplace":
                return try RegexOperators.opRegexReplace(args: args, vars: vars)

            case "rc.rootVar":
                return try RootVarOperator.opRootVar(args: args, vars: vars)

            case "rc.semverCompare":
                return try SemverOperator.opSemverCompare(args: args, vars: vars)

            case "rc.slice":
                return try SliceOperator.opSlice(args: args, vars: vars)

            case "rc.sortBy":
                return try SortByOperator.opSortBy(args: args, vars: vars)

            case "rc.split":
                return try SplitOperator.opSplit(args: args, vars: vars)

            default:
                throw EvaluationError.unsupportedOperator(name: operatorName)
            }
        }
    }
}

private extension RulesEngine.CustomOperators {

    static func eventCount(args: RulesEngine.Value, vars: RulesEngine.Scope) throws -> RulesEngine.Value {
        let arguments = RulesEngine.Operators.argsAsList(args)
        try RulesEngine.Operators.checkArity(arguments.count, allowed: [3, 4], operatorName: "rc.eventCount")
        let eventType = try RulesEngine.Evaluator.evaluateValue(arguments[0], vars: vars)
        guard eventType == .string("rule_delivered") else {
            throw RulesEngine.EvaluationError.typeMismatch(message: "rc.eventCount expected event type rule_delivered")
        }
        let rule = try RulesEngine.Evaluator.evaluateValue(arguments[1], vars: vars)
        guard case .string(let ruleID) = rule,
              !ruleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RulesEngine.EvaluationError.typeMismatch(message: "rc.eventCount expected a non-empty rule ID")
        }
        let mode = try Self.eventCountMode(from: arguments, vars: vars)
        guard let source = vars.eventCountSource else {
            throw RulesEngine.EvaluationError.unknown(message: "rc.eventCount source unavailable")
        }
        do {
            return .int(try source(ruleID, mode))
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            throw RulesEngine.EvaluationError.unknown(message: "rc.eventCount read failed")
        }
    }

    static func eventCountMode(
        from arguments: [RulesEngine.Value],
        vars: RulesEngine.Scope
    ) throws -> RulesEngine.EventCountMode {
        let value = try RulesEngine.Evaluator.evaluateValue(arguments[2], vars: vars)
        guard case .string(let mode) = value else {
            throw RulesEngine.EvaluationError.typeMismatch(message: "rc.eventCount expected a string mode")
        }
        switch mode {
        case "period":
            guard arguments.count == 4 else {
                throw RulesEngine.EvaluationError.typeMismatch(
                    message: "rc.eventCount period mode expected a window argument"
                )
            }
            let value = try RulesEngine.Evaluator.evaluateValue(arguments[3], vars: vars)
            guard case .int(let window) = value,
                  window > 0 else {
                throw RulesEngine.EvaluationError.typeMismatch(
                    message: "rc.eventCount period mode expected a positive integer window"
                )
            }
            return .period(windowSeconds: window)
        case "session":
            guard arguments.count == 3 else {
                throw RulesEngine.EvaluationError.typeMismatch(
                    message: "rc.eventCount session mode does not accept a window"
                )
            }
            return .session
        case "ever":
            guard arguments.count == 3 else {
                throw RulesEngine.EvaluationError.typeMismatch(
                    message: "rc.eventCount ever mode does not accept a window"
                )
            }
            return .ever
        default:
            throw RulesEngine.EvaluationError.typeMismatch(message: "rc.eventCount expected a supported mode")
        }
    }

}
