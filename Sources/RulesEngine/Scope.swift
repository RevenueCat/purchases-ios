//
//  Scope.swift
//
//  Created by Antonio Pallares.
//

import Foundation

extension RulesEngine {

    enum EventCountMode: Equatable, Sendable {

        case period(windowSeconds: Int64)
        case session
        case ever

    }

    typealias EventCountSource = (_ ruleID: String, _ mode: EventCountMode) throws -> Int64

    /// Evaluation scope pairing the active data (`current`) with the predicate's
    /// original root. Iteration operators rebind `current` to each item while
    /// preserving `root` for custom operators that need top-level data inside
    /// nested predicates.
    struct Scope {

        /// Data the enclosing expression reads from. Iteration operators replace this with the current item.
        let current: Value
        /// Data the predicate started with, never replaced.
        let root: Value
        /// Names bound by enclosing `rc.let` calls. Unlike `current`, these
        /// survive iteration, which is what lets an inner predicate still see
        /// a value captured outside the loop.
        let bindings: ObjectValue

        let eventCountSource: EventCountSource?

        init(root: Value, eventCountSource: EventCountSource? = nil) {
            self.eventCountSource = eventCountSource
            self.root = root
            self.current = root
            self.bindings = ObjectValue()
        }

        func scoped(to current: Value) -> Scope {
            Scope(current: current, root: root, bindings: bindings, eventCountSource: self.eventCountSource)
        }

        /// Adds names visible from here down. An inner `rc.let` reusing a name
        /// shadows the outer one.
        func binding(_ names: ObjectValue) -> Scope {
            var merged = bindings
            for (name, value) in names {
                merged[name] = value
            }
            return Scope(current: current, root: root, bindings: merged, eventCountSource: self.eventCountSource)
        }

        private init(current: Value, root: Value, bindings: ObjectValue, eventCountSource: EventCountSource?) {
            self.eventCountSource = eventCountSource
            self.current = current
            self.root = root
            self.bindings = bindings
        }
    }
}
