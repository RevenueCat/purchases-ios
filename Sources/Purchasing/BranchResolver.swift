//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  BranchResolver.swift
//
//  Created by RevenueCat.

import Foundation

/// Decides where a `branch` trigger action sends someone.
///
/// The return is not optional. There is always a `fallbackStepId`, so navigation is never blocked.
@_spi(Internal) public protocol BranchResolver: AnyObject {

    /// - Returns: the step the branch routes to.
    func resolve(
        _ branch: WorkflowBranch,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CheckpointValue]
    ) async -> WorkflowStepID

}

/// Every branch takes its fallback. Used when remote config is off, so no audience can be read.
@_spi(Internal) public final class DisabledBranchResolver: BranchResolver {

    /// Creates the resolver used while branching is unreleased.
    @_spi(Internal) public init() {}

    /// - Returns: the branch's `fallbackStepId`, always.
    @_spi(Internal) public func resolve(
        _ branch: WorkflowBranch,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CheckpointValue]
    ) async -> WorkflowStepID {
        return branch.fallbackStepId
    }

}

/// Resolves audiences in order and returns the first match.
final class DefaultBranchResolver: BranchResolver {

    /// Stands in for an audience we could not read. Thrown resolution would end the walk, and one
    /// unreadable audience must not stop a later one from winning, so it never matches instead.
    private static let neverMatches = #"{"==": [1, 0]}"#

    private let audiencesConfigProvider: AudiencesConfigProviderType
    private let localRulesEvaluator: LocalRulesEvaluator

    init(
        audiencesConfigProvider: AudiencesConfigProviderType,
        localRulesEvaluator: LocalRulesEvaluator
    ) {
        self.audiencesConfigProvider = audiencesConfigProvider
        self.localRulesEvaluator = localRulesEvaluator
    }

    func resolve(
        _ branch: WorkflowBranch,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CheckpointValue]
    ) async -> WorkflowStepID {
        guard !branch.routes.isEmpty else { return branch.fallbackStepId }

        do {
            return try await self.route(
                branch,
                entryCheckpointIdentifier: entryCheckpointIdentifier,
                customVariables: customVariables
            ) ?? branch.fallbackStepId
        } catch is CancellationError {
            // The step was left before this finished, so there is nothing to report.
            return branch.fallbackStepId
        } catch {
            Logger.error(Strings.remoteConfig.branchRoutedToFallback(reason: String(describing: error)))
            return branch.fallbackStepId
        }
    }

    /// The step the first matching audience picks, or `nil` when none matched.
    private func route(
        _ branch: WorkflowBranch,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CheckpointValue]
    ) async throws -> WorkflowStepID? {
        // One snapshot for the whole walk, so a config swap midway cannot mix two generations.
        guard let audiences = try await self.audiencesConfigProvider.configuration()?.audiences else {
            throw BranchResolutionError.noAudienceConfiguration
        }

        let unreadable = Atomic<[String]>([])
        let matched = try await self.localRulesEvaluator.match(
            in: branch.routes,
            customVariables: customVariables.mapValues(\.dimensionValue),
            entryCheckpointIdentifier: entryCheckpointIdentifier
        ) { route in
            guard let audience = audiences[route.audienceId] else {
                unreadable.modify { $0.append(route.audienceId) }
                return Self.neverMatches
            }
            return audience.rules
        }

        // Reported even when a later audience matched, otherwise a route that silently stopped firing
        // leaves no trace at all.
        if !unreadable.value.isEmpty {
            Logger.error(Strings.remoteConfig.branchRoutedToFallback(
                reason: String(describing: BranchResolutionError.unreadableAudiences(unreadable.value))
            ))
        }
        return matched?.stepId
    }

}

private enum BranchResolutionError: Error, CustomStringConvertible {

    case noAudienceConfiguration
    case unreadableAudiences([String])

    var description: String {
        switch self {
        case .noAudienceConfiguration:
            return "no audience configuration"
        case .unreadableAudiences(let identifiers):
            return "could not read \(identifiers.joined(separator: ", "))"
        }
    }

}
