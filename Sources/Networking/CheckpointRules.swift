//
//  CheckpointRules.swift
//  RevenueCat
//
//  Created by Facundo Menzella.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.

import Foundation

/// One checkpoint's rules, which decide whether it resolves to a workflow. Parsed only, not evaluated.
struct CheckpointRuleSet: Equatable, Sendable {

    /// Served in priority order, first match wins. Never re-sorted here.
    let rules: [CheckpointRule]

    init(rules: [CheckpointRule]) {
        self.rules = rules
    }

}

struct CheckpointRule: Equatable, Sendable {

    let id: String?
    /// Reference to the targeted audience, whose predicate arrives in a separate topic. Required, so a rule
    /// can never end up targeting everyone by omission.
    let audienceId: String
    let workflowId: String

    /// Omission leaves the rule uncapped. Explicit null stays invalid until its audience matches.
    let timingFrequencyPredicate: RulesEngine.Value?

}

// MARK: - Decodable

extension CheckpointRuleSet: Decodable {

    private enum CodingKeys: String, CodingKey {
        case rules
    }

    /// A rule the SDK can't make sense of is skipped rather than failing the checkpoint, so one bad rule
    /// can't take out the rest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.rules = (try container.decodeIfPresent([SkippableRule].self, forKey: .rules) ?? [])
            .compactMap(\.rule)
    }

}

extension CheckpointRule: Decodable {

    private enum CodingKeys: String, CodingKey {
        case id
        case audienceId
        case workflowId
        case timingFrequencyPredicate
    }

    /// An empty reference is treated the same as a missing one: it can't resolve to anything, so the rule is
    /// better dropped at ingest than left to fail later.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.audienceId = try container.decode(String.self, forKey: .audienceId)
        self.workflowId = try container.decode(String.self, forKey: .workflowId)

        if container.contains(.timingFrequencyPredicate) {
            // Keep an unreadable predicate invalid until its audience matches.
            self.timingFrequencyPredicate = (try? container.decode(RulesEngine.Value.self,
                                                                   forKey: .timingFrequencyPredicate)) ?? .null
        } else {
            self.timingFrequencyPredicate = nil
        }

        for (key, value) in [(CodingKeys.audienceId, self.audienceId), (.workflowId, self.workflowId)]
        where value.isEmpty {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "'\(key.rawValue)' is empty"
            )
        }
    }

}

/// Turns a rule that fails to decode into `nil` instead of failing its enclosing array.
private struct SkippableRule: Decodable {

    let rule: CheckpointRule?

    init(from decoder: Decoder) throws {
        do {
            self.rule = try CheckpointRule(from: decoder)
        } catch {
            Logger.warn(Strings.checkpoints.ruleSkipped(reason: "\(error)"))
            self.rule = nil
        }
    }

}
