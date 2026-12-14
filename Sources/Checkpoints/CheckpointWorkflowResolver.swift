//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointWorkflowResolver.swift
//
//  Created by Rick van der Linden.
//

// swiftlint:disable file_length

import Foundation

// swiftlint:disable file_length

/// The result of resolving a checkpoint against RevenueCat configuration.
@_spi(Internal) public enum CheckpointResolution {

    /// A workflow was selected for the checkpoint.
    case matchedWorkflow(ResolvedCheckpointWorkflow)
    /// An offering was selected for the checkpoint, with no RevenueCat-managed UI to present. The app
    /// decides whether and how to use it. `traceID` identifies the hit, and the offering's packages carry it too.
    /// `onPresented` records the hit's delivery when RevenueCatUI shows the offering's paywall.
    case matchedOffering(Offering, traceID: String, onPresented: (@Sendable () -> Void)?)
    /// An ad was selected for the checkpoint, with no RevenueCat-managed UI to present. A registered
    /// ad presenter decides how to show it.
    case matchedAd(ResolvedAdStep)
    /// No workflow should run for the checkpoint.
    case noAction(CheckpointResolutionReason)

}

/// The reason that checkpoint resolution selected no workflow.
@_spi(Internal) public enum CheckpointResolutionReason: Sendable {

    /// No targeting rule matched.
    case noMatch
    /// Checkpoint configuration could not be loaded.
    case configurationUnavailable
    /// The checkpoint identifier is not configured.
    case unknownCheckpoint

}

/// A ``CheckpointResolution`` together with the rule that produced it. The rule id only attributes the hit
/// event, so it travels here rather than on ``CheckpointResolution``, which RevenueCatUI consumes.
struct ResolvedCheckpoint {

    let resolution: CheckpointResolution
    let checkpointRuleID: String?
    /// The invocation's trace ID, shared by the hit and any resulting workflow or purchase.
    let traceID: String

    init(noAction reason: CheckpointResolutionReason, traceID: String) {
        self.init(.noAction(reason), checkpointRuleID: nil, traceID: traceID)
    }

    init(_ resolution: CheckpointResolution, checkpointRuleID: String?, traceID: String) {
        self.resolution = resolution
        self.checkpointRuleID = checkpointRuleID
        self.traceID = traceID
    }

    /// Reports `rule` only when it was actually served.
    init(_ resolution: CheckpointResolution, servedBy rule: CheckpointRule, traceID: String) {
        switch resolution {
        case .matchedWorkflow, .matchedOffering, .matchedAd:
            self.init(resolution, checkpointRuleID: rule.id, traceID: traceID)

        case .noAction:
            self.init(resolution, checkpointRuleID: nil, traceID: traceID)
        }
    }

}

/// Resolves a checkpoint to the workflow that should run, or the reason no workflow should run.
protocol CheckpointWorkflowResolver: AnyObject {

    func close()

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint

}

extension CheckpointWorkflowResolver {

    func close() {}

}

final class DisabledCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        return .init(noAction: .configurationUnavailable, traceID: traceID)
    }

}

/// Resolves checkpoints through the ordered rules served by the `checkpoint_rules` remote-config topic, taking
/// the first eligible rule whose audience and optional timing/frequency predicate match.
///
/// The matched rule's workflow body is read first, because its shape decides what else the rule needs: a
/// workflow whose only step is a terminal `offering` step is handed back to the app as an offering, with
/// nothing presented, while every other workflow fetches the complete offerings bundle and resolves each
/// screen step only when it is reached.
///
/// The match is final either way. A matched rule that turns out to be unservable resolves to
/// ``CheckpointResolutionReason/configurationUnavailable`` instead of falling through to a rule this
/// customer wasn't the first choice for.
final class DefaultCheckpointWorkflowResolver: CheckpointWorkflowResolver {

    private let checkpointsConfigProvider: CheckpointsConfigProviderType
    private let audiencesConfigProvider: AudiencesConfigProviderType
    private let deliveryHistory: CheckpointDeliveryAttemptProvider
    private let localRulesEvaluator: LocalRulesEvaluator
    private let workflowManager: WorkflowManager
    private let offeringsProvider: () async throws -> Offerings
    private let trackWorkflowEvent: (WorkflowEvent) async -> Void

    init(
        checkpointsConfigProvider: CheckpointsConfigProviderType,
        audiencesConfigProvider: AudiencesConfigProviderType,
        localRulesEvaluator: LocalRulesEvaluator,
        workflowManager: WorkflowManager,
        offeringsProvider: @escaping () async throws -> Offerings,
        deliveryHistory: CheckpointDeliveryAttemptProvider,
        trackWorkflowEvent: @escaping (WorkflowEvent) async -> Void
    ) {
        self.checkpointsConfigProvider = checkpointsConfigProvider
        self.audiencesConfigProvider = audiencesConfigProvider
        self.deliveryHistory = deliveryHistory
        self.localRulesEvaluator = localRulesEvaluator
        self.workflowManager = workflowManager
        self.offeringsProvider = offeringsProvider
        self.trackWorkflowEvent = trackWorkflowEvent
    }

    func close() {
        self.deliveryHistory.close()
    }

    func resolve(identifier: String, params: CheckpointParams, traceID: String) async throws -> ResolvedCheckpoint {
        #if DEBUG
        // Debug-only simulated error for testers. Config-backed resolution has no natural throwing case yet.
        if identifier == Self.simulatedErrorCheckpointIdentifier {
            throw ErrorUtils.configurationError(
                message: "Simulated error: checkpoint workflow not presentable."
            )
        }
        #endif

        let attempt = self.deliveryHistory.attempt()
        for retry in 0...1 {
            if retry == 1 { Logger.verbose(Strings.checkpoints.resolutionRetry(identifier: identifier)) }
            let resolved = try await self.attemptResolveConfiguredWorkflow(
                identifier: identifier,
                params: params,
                traceID: traceID,
                attempt: attempt
            )
            // A config refresh can be retried. The hit belongs to the identity that initiated it.
            guard attempt.isCurrent() else { return .init(noAction: .configurationUnavailable, traceID: traceID) }
            if let resolved { return resolved }
        }
        Logger.error(Strings.checkpoints.resolutionRepeatedlyStale(identifier: identifier))
        return .init(noAction: .configurationUnavailable, traceID: traceID)
    }

    // A resolution attempt has several distinct terminal states plus the stale sentinel (`nil`).
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func attemptResolveConfiguredWorkflow(
        identifier: String,
        params: CheckpointParams,
        traceID: String,
        attempt: CheckpointDeliveryAttempt
    ) async throws -> ResolvedCheckpoint? {
        let rulesSnapshot: CheckpointRulesSnapshot
        do {
            guard let snapshot = try await self.checkpointsConfigProvider.rules(for: identifier) else {
                Logger.info(Strings.checkpoints.unknownCheckpoint(identifier: identifier))
                return .init(noAction: .unknownCheckpoint, traceID: traceID)
            }
            rulesSnapshot = snapshot
        } catch let error as CancellationError {
            throw error
        } catch CheckpointRulesProviderError.stale {
            return nil
        } catch {
            return .init(noAction: .configurationUnavailable, traceID: traceID)
        }

        // Reuse the same date for schedule eligibility and local rule evaluation.
        let evaluationDate = self.localRulesEvaluator.currentDate
        let eligibleRules = rulesSnapshot.ruleSet.rules.filter { $0.schedule?.contains(evaluationDate) ?? true }
        guard self.checkpointsConfigProvider.isCurrent(rulesSnapshot) else { return nil }
        guard !eligibleRules.isEmpty else {
            return .init(noAction: .noMatch, traceID: traceID)
        }

        let audienceConfiguration: AudienceConfigurationSnapshot
        do {
            guard let configuration = try await self.audiencesConfigProvider.configuration() else {
                guard self.checkpointsConfigProvider.isCurrent(rulesSnapshot) else { return nil }
                return .init(noAction: .configurationUnavailable, traceID: traceID)
            }
            audienceConfiguration = configuration
        } catch let error as CancellationError {
            throw error
        } catch {
            guard self.checkpointsConfigProvider.isCurrent(rulesSnapshot) else { return nil }
            Logger.error(Strings.checkpoints.rulesNotEvaluated(
                checkpointID: identifier,
                reason: "\(error)"
            ))
            return .init(noAction: .configurationUnavailable, traceID: traceID)
        }

        guard attempt.isCurrent(), self.isCurrent(rulesSnapshot, audienceConfiguration) else {
            return nil
        }

        let ruleEvaluation = try await self.evaluateRules(
            for: identifier,
            eligible: (eligibleRules, evaluationDate, rulesSnapshot.ruleSet),
            params: params,
            audienceConfiguration: audienceConfiguration,
            attempt: attempt
        )
        guard attempt.isCurrent(), self.isCurrent(rulesSnapshot, audienceConfiguration) else {
            return nil
        }

        let rule: CheckpointRule?
        switch ruleEvaluation {
        case let .completed(matchedRule):
            rule = matchedRule
        case let .unavailable(error):
            // Only return `noMatch` when audience evaluation succeeds and no rule matches. If evaluation fails,
            // the SDK can't determine whether the app user matches, so treat the checkpoint configuration as
            // unavailable.
            Logger.error(Strings.checkpoints.rulesNotEvaluated(
                checkpointID: identifier,
                reason: "\(error)"
            ))
            return .init(noAction: .configurationUnavailable, traceID: traceID)
        }

        // The offering mapping is resolved per branch now, since only a UI workflow needs it.
        guard let rule else { return .init(noAction: .noMatch, traceID: traceID) }

        let (resolution, stepEvents) = try await self.resolve(
            rule,
            attempt: attempt,
            checkpointIdentifier: identifier,
            traceID: traceID
        )
        guard attempt.isCurrent(), self.isCurrent(rulesSnapshot, audienceConfiguration) else {
            return nil
        }

        // Held back until the result is known to be current, so a stale attempt that gets retried emits nothing.
        for event in stepEvents {
            await self.trackWorkflowEvent(event)
        }

        return .init(resolution, servedBy: rule, traceID: traceID)
    }

    private func isCurrent(
        _ rulesSnapshot: CheckpointRulesSnapshot,
        _ audienceConfiguration: AudienceConfigurationSnapshot
    ) -> Bool {
        return rulesSnapshot.configGeneration == audienceConfiguration.configGeneration
            && self.checkpointsConfigProvider.isCurrent(rulesSnapshot)
            && self.audiencesConfigProvider.isCurrent(audienceConfiguration)
    }

    func loadOfferings() async -> Offerings? {
        do {
            return try await self.offeringsProvider()
        } catch {
            Logger.error(error.localizedDescription)
            return nil
        }
    }

    private func resolve(
        _ rule: CheckpointRule,
        attempt: CheckpointDeliveryAttempt,
        checkpointIdentifier: String,
        traceID: String
    ) async throws -> (resolution: CheckpointResolution, stepEvents: [WorkflowEvent]) {
        // Deliberately the non-prewarming read: an offering workflow renders nothing, and prewarming takes
        // its fonts from `uiConfig` rather than from the workflow's screens, so it isn't free here.
        let workflowData: WorkflowDataResult
        do {
            workflowData = try await self.workflowManager.workflowData(workflowId: rule.workflowId)
        } catch let error as CancellationError {
            throw error
        } catch {
            return (Self.unservable(rule, reason: error.localizedDescription), [])
        }

        let workflow = workflowData.workflow
        guard let initialStep = workflow.steps[workflow.initialStepId] else {
            return (Self.unservable(rule, reason: "its initial step was not found"), [])
        }
        if let step = workflow.steps.values.first(where: { $0.gating == .invalid }) {
            return (Self.unservable(rule, reason: "step '\(step.id)' has invalid gating"), [])
        }

        let onPresented: (@Sendable () -> Void)? = rule.id.map { ruleID in
            { @Sendable in attempt.recordPresentation(for: ruleID) }
        }
        if initialStep.isOfferingStep {
            return await self.resolveOfferingStep(
                rule, in: workflowData, checkpointIdentifier: checkpointIdentifier,
                traceID: traceID, onPresented: onPresented
            )
        }

        if initialStep.type == Self.adStepType {
            return await self.resolveAdStep(rule, step: initialStep, in: workflowData, traceID: traceID)
        }

        if workflow.steps.values.contains(where: \.isOfferingStep) {
            return (Self.unservable(rule, reason: "a UI workflow cannot contain offering steps"), [])
        }

        if workflow.steps.values.contains(where: { $0.type == Self.adStepType }) {
            return (Self.unservable(rule, reason: "a UI workflow cannot contain ad steps"), [])
        }

        return (await self.resolveWorkflow(workflowData: workflowData, traceID: traceID,
                                           onPresented: onPresented), [])
    }

    private func resolveWorkflow(
        workflowData: WorkflowDataResult,
        traceID: String,
        onPresented: (@Sendable () -> Void)?
    ) async -> CheckpointResolution {
        guard let offerings = await self.loadOfferings() else {
            return .noAction(.configurationUnavailable)
        }

        self.workflowManager.scheduleAssetPrewarming(for: workflowData)

        return .matchedWorkflow(
            ResolvedCheckpointWorkflow(
                workflow: workflowData.workflow,
                uiConfig: workflowData.uiConfig,
                offerings: offerings,
                workflowBlobRef: workflowData.workflowBlobRef,
                traceId: traceID,
                onPresented: onPresented
            )
        )
    }

    @discardableResult
    static func unservable(_ rule: CheckpointRule, reason: String) -> CheckpointResolution {
        Logger.warn(Strings.checkpoints.workflowRuleSkipped(
            workflowID: rule.workflowId,
            reason: reason
        ))
        return .noAction(.configurationUnavailable)
    }

    #if DEBUG
    private static let simulatedErrorCheckpointIdentifier = "f0rc3_3rr0r"
    #endif
}
/// An audience referenced by a checkpoint rule that the SDK couldn't read, so the rule can't be evaluated.
private struct AudienceUnavailableError: Error, CustomStringConvertible {
    let audienceID: String
    var description: String {
        return "audience '\(self.audienceID)' could not be read"
    }
}
private struct UnsupportedRequirementStop: Error {}

private enum RequirementDecision {
    case invalid, stop, skip, rule(String)
}

private enum AudienceRuleEvaluation {
    case completed(CheckpointRule?)
    case unavailable(any Error)
}

private extension DefaultCheckpointWorkflowResolver {

    static let frequencyCapFeature = "frequency_cap_v1"
    static let supportedFeatures: Set<String> = [frequencyCapFeature]

    func evaluateRules(
        for identifier: String,
        eligible: (rules: [CheckpointRule], date: Date, ruleSet: CheckpointRuleSet),
        params: CheckpointParams,
        audienceConfiguration: AudienceConfigurationSnapshot,
        attempt: CheckpointDeliveryAttempt
    ) async throws -> AudienceRuleEvaluation {
        func evaluateFallbackTarget(_ id: String, source: CheckpointRule, snapshot: DimensionSnapshot)
            async throws -> CheckpointRule? {
            guard case let .valid(fallbackRules) = eligible.ruleSet.fallbackRules,
                  case let .valid(target) = fallbackRules[id],
                  let sourceID = source.id, !sourceID.isEmpty, target.id == sourceID else {
                throw UnsupportedRequirementStop()
            }
            let decision = Self.requirementFallback(target)
            switch decision {
            case .invalid, .rule: throw UnsupportedRequirementStop()
            case .stop, .skip, nil: break
            }
            guard target.schedule?.contains(snapshot.evaluationDate) ?? true else { return nil }
            return try await self.localRulesEvaluator.match(
                in: [target], snapshot: snapshot,
                additionalCondition: { target, snapshot in
                    try await self.evaluateCondition(target, decision: decision, snapshot: snapshot, attempt: attempt)
                }, predicate: { target in
                    try Self.audiencePredicate(for: target, in: audienceConfiguration)
                }
            )
        }

        do {
            let rule = try await self.localRulesEvaluator.match(
                in: eligible.rules,
                // Already filtered to valid keys by `DimensionResolver`, which exposes them under `custom.*`.
                customVariables: params.customVariables.mapValues(\.dimensionValue),
                entryCheckpointIdentifier: nil,
                evaluationDate: eligible.date,
                logPrefix: "[Checkpoint '\(identifier)'] ",
                additionalCondition: { rule, snapshot in
                    let decision = Self.requirementFallback(rule)
                    if case let .rule(id) = decision {
                        return try await evaluateFallbackTarget(id, source: rule, snapshot: snapshot)
                    }
                    return try await self.evaluateCondition(rule, decision: decision, snapshot: snapshot,
                                                            attempt: attempt)
                },
                predicate: { rule in
                    try Self.audiencePredicate(for: rule, in: audienceConfiguration)
                }
            )
            return .completed(rule)
        } catch let error as CancellationError {
            throw error
        } catch {
            return .unavailable(error)
        }
    }

    private func evaluateCondition(
        _ rule: CheckpointRule,
        decision: RequirementDecision?,
        snapshot: DimensionSnapshot,
        attempt: CheckpointDeliveryAttempt
    ) async throws -> CheckpointRule? {
        switch decision {
        case .invalid, .stop, .rule: throw UnsupportedRequirementStop()
        case .skip: return nil
        case nil: break
        }
        return try await self.matchesTimingFrequencyPredicate(rule, snapshot: snapshot, attempt: attempt) ? rule : nil
    }

    private static func audiencePredicate(
        for rule: CheckpointRule, in configuration: AudienceConfigurationSnapshot
    ) throws -> String {
        guard let audience = configuration.audiences[rule.audienceId] else {
            throw AudienceUnavailableError(audienceID: rule.audienceId)
        }
        return audience.rules
    }

    static func requirementFallback(_ rule: CheckpointRule) -> RequirementDecision? {
        switch rule.requiredFeatures {
        case .absent:
            return nil
        case .invalid:
            return .invalid
        case let .valid(features):
            let unsupported = features.filter { !Self.supportedFeatures.contains($0.key) }
            if unsupported.values.contains(.stop) { return .stop }
            if unsupported.values.contains(.skip) { return .skip }
            let targets = Set(unsupported.values.compactMap { fallback -> String? in
                if case let .rule(id) = fallback { return id }
                return nil
            })
            guard targets.count <= 1 else { return .invalid }
            if let target = targets.first { return .rule(target) }
            return nil
        }
    }

    private static func validateTimingFrequencyPredicateShape(_ predicate: RulesEngine.Value) throws {
        guard case .object(let expression) = predicate, expression.count == 1 else {
            throw RulesEngine.EvaluationError.typeMismatch(
                message: "timing_frequency_predicate expected one operator"
            )
        }
    }

    func matchesTimingFrequencyPredicate(
        _ rule: CheckpointRule,
        snapshot: DimensionSnapshot,
        attempt: CheckpointDeliveryAttempt
    ) async throws -> Bool {
        guard let predicate = rule.timingFrequencyPredicate else { return true }
        try Self.validateTimingFrequencyPredicateShape(predicate)
        do {
            return try await attempt.evaluate(predicate, snapshot: snapshot)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch is DeliveryHistoryUnavailableError {
            throw RulesEngine.EvaluationError.unknown(
                message: "timing_frequency_predicate could not read the delivery history"
            )
        } catch {
            // Operator diagnostics may include evaluated arguments from customer dimensions.
            throw RulesEngine.EvaluationError.unknown(message: "timing_frequency_predicate is invalid")
        }
    }

}
