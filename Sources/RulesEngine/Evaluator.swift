//
//  Evaluator.swift
//
//  Created by Antonio Pallares.
//

import Foundation

extension RulesEngine {

    /// Top-level evaluator for JSON Logic predicates.
    ///
    /// Literals evaluate to themselves, arrays evaluate element-wise,
    /// single-key objects dispatch to an operator, multi-key objects are
    /// treated as literal data. Operators handle their own short-circuit /
    /// arity logic.
    ///
    /// Diagnostic warnings are routed through `RulesEngine.logger`.
    enum Evaluator {

        /// - Parameters:
        ///   - predicate: The inner `predicate` field of a rule artifact, already
        ///     parsed into a typed `Value` tree by the caller.
        ///   - variables: The resolved variable map — typically a nested object
        ///     mirroring the namespace hierarchy (`subscriber.*`, `session.*`,
        ///     etc.).
        /// - Returns: `true` when the predicate evaluates to a truthy value per
        ///   JSON Logic rules.
        static func evaluate(
            predicate: Value,
            variables: ObjectValue,
            eventCountSource: EventCountSource? = nil
        ) throws -> Bool {
            let scope = Scope(root: .object(variables), eventCountSource: eventCountSource)
            let result = try evaluateValue(predicate, vars: scope)
            return result.isTruthy
        }

        /// Recursive evaluator. Module-internal so operator implementations can
        /// call it for short-circuit / nested evaluation.
        static func evaluateValue(_ predicate: Value, vars: Scope) throws -> Value {
            switch predicate {
            case .null, .undefined, .bool, .int, .float, .string:
                return predicate

            case .array(let items):
                var evaluated: [Value] = []
                evaluated.reserveCapacity(items.count)
                for item in items {
                    evaluated.append(try evaluateValue(item, vars: vars))
                }
                return .array(evaluated)

            case .object(let map):
                if map.count == 1, let (operatorName, args) = map.first {
                    return try Operators.dispatch(op: operatorName, args: args, vars: vars)
                }
                return predicate
            }
        }
    }
}
