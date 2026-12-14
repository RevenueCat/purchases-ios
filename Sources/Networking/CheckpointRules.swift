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

    let fallbackRules: FallbackRules

    enum FallbackRules: Equatable, Sendable {
        case absent
        case valid([String: FallbackRule])
        case invalid
    }

    enum FallbackRule: Equatable, Sendable {
        case valid(CheckpointRule)
        case invalid
    }

    init(rules: [CheckpointRule], fallbackRules: FallbackRules) {
        self.rules = rules
        self.fallbackRules = fallbackRules
    }

}

struct CheckpointRule: Equatable, Sendable {

    let id: String?
    /// Reference to the targeted audience, whose predicate arrives in a separate topic. Required, so a rule
    /// can never end up targeting everyone by omission.
    let audienceId: String
    let workflowId: String
    let requiredFeatures: RequiredFeatures
    let schedule: CheckpointRuleSchedule?

    /// Omission leaves the rule uncapped. Explicit null stays invalid until its audience matches.
    let timingFrequencyPredicate: RulesEngine.Value?

    enum RequiredFeatures: Equatable, Sendable {

        case absent
        case valid([String: Fallback])
        case invalid

    }

    enum Fallback: Equatable, Sendable {

        case skip
        case stop
        case ignore
        case rule(String)

    }

}

private struct RequiredFeature: Decodable {

    let type: CheckpointRule.Fallback

    private enum CodingKeys: String, CodingKey {
        case type
        case ruleId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "skip": self.type = .skip
        case "stop": self.type = .stop
        case "ignore": self.type = .ignore
        case "rule":
            let id = try container.decode(String.self, forKey: .ruleId)
            guard !id.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .ruleId, in: container,
                                                       debugDescription: "Rule fallback ID is empty")
            }
            self.type = .rule(id)
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container,
                                                   debugDescription: "Unknown fallback type")
        }
    }

}

struct CheckpointRuleSchedule: Equatable, Sendable {

    private let start: Date?
    private let end: Date?

    func contains(_ date: Date) -> Bool {
        return (self.start.map { $0 <= date } ?? true) && (self.end.map { date < $0 } ?? true)
    }

}

// MARK: - Decodable

extension CheckpointRuleSet: Decodable {

    private enum CodingKeys: String, CodingKey {
        case rules
        case fallbackRules
    }

    /// A rule the SDK can't make sense of is skipped rather than failing the checkpoint, so one bad rule
    /// can't take out the rest.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.rules = (try container.decodeIfPresent([SkippableRule].self, forKey: .rules) ?? [])
            .compactMap(\.rule)
        if container.contains(.fallbackRules) {
            if let rules = try? container.decode([String: DecodedFallbackRule].self, forKey: .fallbackRules) {
                self.fallbackRules = .valid(rules.mapValues(\.value))
            } else {
                self.fallbackRules = .invalid
            }
        } else {
            self.fallbackRules = .absent
        }
    }

}

extension CheckpointRule: Decodable {

    private enum CodingKeys: String, CodingKey {
        case id
        case audienceId
        case workflowId
        case requiredFeatures
        case schedule
        case timingFrequencyPredicate
    }

    /// An empty reference is treated the same as a missing one: it can't resolve to anything, so the rule is
    /// better dropped at ingest than left to fail later.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.audienceId = try container.decode(String.self, forKey: .audienceId)
        self.workflowId = try container.decode(String.self, forKey: .workflowId)
        if container.contains(.requiredFeatures) {
            if let features = try? container.decode([String: RequiredFeature].self, forKey: .requiredFeatures) {
                self.requiredFeatures = .valid(features.mapValues(\.type))
            } else {
                self.requiredFeatures = .invalid
            }
        } else {
            self.requiredFeatures = .absent
        }
        self.schedule = container.contains(.schedule) ? try container.decode(
            CheckpointRuleSchedule.self, forKey: .schedule
        ) : nil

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

extension CheckpointRuleSchedule: Decodable {

    private enum CodingKeys: String, CodingKey {
        case start
        case end
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try Self.decodeBound(.start, from: container)
        let end = try Self.decodeBound(.end, from: container)

        guard start != nil || end != nil else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: container.codingPath,
                debugDescription: "Checkpoint rule schedule requires at least one bound"
            ))
        }

        if let start, let end, start >= end {
            throw DecodingError.dataCorruptedError(
                forKey: .end,
                in: container,
                debugDescription: "Checkpoint rule schedule end must follow the start"
            )
        }

        self.start = start
        self.end = end
    }

    private static func decodeBound(
        _ key: CodingKeys,
        from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> Date? {
        guard container.contains(key) else { return nil }

        let timestamp = try container.decode(String.self, forKey: key)
        guard let date = Self.parseTimestamp(timestamp) else {
            throw DecodingError.dataCorruptedError(
                forKey: key,
                in: container,
                debugDescription: "Expected a UTC schedule timestamp with up to six fractional digits"
            )
        }
        return date
    }

    private static func parseTimestamp(_ timestamp: String) -> Date? {
        let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,6})?Z\z"#
        guard timestamp.range(of: pattern, options: .regularExpression) != nil else { return nil }

        let wholeSeconds = "\(timestamp.prefix(19))Z"
        let fraction = timestamp.dropFirst(19).dropLast()
        let formatter = JSONDecoder.iso8601WithoutFractionalSeconds
        guard let date = formatter.date(from: wholeSeconds),
              formatter.string(from: date) == wholeSeconds,
              let fractionalSeconds = Double("0\(fraction)") else { return nil }

        // Foundation's ISO8601 formatter truncates fractional seconds to milliseconds.
        return date.addingTimeInterval(fractionalSeconds)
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

/// Preserve malformed entries so a later lookup can fail closed without losing valid siblings.
private struct DecodedFallbackRule: Decodable {

    let value: CheckpointRuleSet.FallbackRule

    init(from decoder: Decoder) throws {
        if let rule = try? CheckpointRule(from: decoder) {
            self.value = .valid(rule)
        } else {
            self.value = .invalid
        }
    }

}
