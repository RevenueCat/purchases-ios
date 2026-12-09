//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowNavigator.swift

import Combine
@_spi(Internal) import RevenueCat

#if !os(tvOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowBackNavigationDestination {
    let step: WorkflowStep
    let canNavigateBackAfterNavigation: Bool
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowForwardNavigationDestination {
    let step: WorkflowStep
    let canNavigateBackAfterNavigation: Bool
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
final class WorkflowNavigator: ObservableObject {

    @Published private(set) var currentStepId: String
    private let workflow: PublishedWorkflow
    private var backStack: [String] = []
    private let branchResolver: WorkflowStepBranchResolver
    private var initialStepTask: Task<Void, Never>?

    convenience init(
        workflow: PublishedWorkflow,
        resolveBranch: @escaping @Sendable (WorkflowBranch) async -> WorkflowStepID = { $0.fallbackStepId }
    ) {
        self.init(workflow: workflow, entryCheckpointIdentifier: nil, customVariables: [:]) { branch, _, _ in
            await resolveBranch(branch)
        }
    }

    init(
        workflow: PublishedWorkflow,
        entryCheckpointIdentifier: String?,
        customVariables: [String: CustomVariableValue],
        resolveBranch: @escaping PurchaseHandler.ResolveBranch
    ) {
        self.workflow = workflow
        let entryVariables = customVariables.mapValues(\.coreCheckpointValue)
        self.branchResolver = WorkflowStepBranchResolver(customVariables: entryVariables) { branch, variables in
            await resolveBranch(branch, entryCheckpointIdentifier, variables)
        }
        self.currentStepId = workflow.initialStepId

        guard let initialBranch = workflow.initialBranch else {
            self.branchResolver.resolve(self.currentStep)
            return
        }
        self.initialStepTask = Task { [weak self] in
            let stepId = await resolveBranch(initialBranch, entryCheckpointIdentifier, entryVariables)
            guard !Task.isCancelled else { return }
            self?.enterInitialStep(stepId)
        }
    }

    /// A route the workflow does not have is ignored, leaving `currentStepId` on `initialStepId`,
    /// which is this branch's fallback.
    private func enterInitialStep(_ stepId: WorkflowStepID) {
        self.initialStepTask = nil
        if self.workflow.steps[stepId] != nil {
            self.currentStepId = stepId
        }
        self.branchResolver.resolve(self.currentStep)
    }

    deinit {
        self.initialStepTask?.cancel()
    }

    /// The one resolve the UI waits on: there is nothing to render until the first step is known.
    func waitForInitialStep() async {
        await self.initialStepTask?.value
    }

    func updateCustomVariables(_ customVariables: [String: CustomVariableValue]) {
        self.branchResolver.customVariables = customVariables.mapValues(\.coreCheckpointValue)
        // The entry decision uses the launch values. The first screen's branches use the latest values.
        if self.initialStepTask == nil {
            self.branchResolver.resolve(self.currentStep, isRefresh: true)
        }
    }

    func deferBranchTriggerIfRefreshing(componentId: String, perform: @escaping () -> Void) -> Bool {
        guard self.branchResolver.isRefreshing,
              let actionID = self.actionID(for: componentId, triggerType: .onPress),
              case .branch? = self.currentStep?.stepTriggerActions[actionID] else { return false }

        if self.branchResolver.pendingTrigger == nil {
            self.branchResolver.pendingTrigger = perform
        }
        return true
    }

    func cancelDeferredBranchTrigger() {
        self.branchResolver.pendingTrigger = nil
    }

    /// Tests only. Nothing in the UI waits for a step's own branches to resolve.
    func waitForBranchResolution() async {
        await self.branchResolver.waitForResolution()
    }

    var currentStep: WorkflowStep? {
        return workflow.steps[currentStepId]
    }

    var canNavigateBack: Bool {
        return !backStack.isEmpty
    }

    var backNavigationDestination: WorkflowBackNavigationDestination? {
        guard let previousStepId = backStack.last,
              let previousStep = workflow.steps[previousStepId] else {
            return nil
        }

        return .init(
            step: previousStep,
            canNavigateBackAfterNavigation: backStack.count > 1
        )
    }

    @discardableResult
    func triggerAction(componentId: String, triggerType: WorkflowTriggerType = .onPress) -> WorkflowStep? {
        guard let nextStep = self.triggerActionDestination(componentId: componentId, triggerType: triggerType) else {
            return nil
        }

        return self.navigateForward(to: nextStep.step.id)
    }

    /// Navigates to the destination whose gate was checked.
    @discardableResult
    func navigateForward(to stepId: WorkflowStepID) -> WorkflowStep? {
        guard let step = self.workflow.steps[stepId] else { return nil }
        self.backStack.append(self.currentStepId)
        self.currentStepId = step.id
        self.branchResolver.resolve(self.currentStep)
        return step
    }

    /// Resolves the step targeted by an action without changing the current step or back stack.
    /// Callers that need to ensure the target can be rendered should use this before `triggerAction`.
    func triggerActionDestination(
        componentId: String,
        triggerType: WorkflowTriggerType = .onPress
    ) -> WorkflowForwardNavigationDestination? {
        guard let step = currentStep,
              let actionId = self.actionID(for: componentId, triggerType: triggerType),
              let stepId = self.nextStepId(for: step.stepTriggerActions[actionId], actionId: actionId),
              let nextStep = workflow.steps[stepId] else {
            return nil
        }

        return .init(
            step: nextStep,
            canNavigateBackAfterNavigation: true
        )
    }

    private func actionID(for componentId: String, triggerType: WorkflowTriggerType) -> WorkflowActionID? {
        return self.currentStep?.stepTriggers.first {
            $0.componentId == componentId && $0.type == triggerType
        }?.actionId
    }

    @discardableResult
    func navigateBack() -> WorkflowStep? {
        guard let previousStepId = backStack.popLast() else {
            return nil
        }
        currentStepId = previousStepId
        self.branchResolver.resolve(self.currentStep)
        return workflow.steps[previousStepId]
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowNavigator {

    /// If the branch has not been resolved, pick the fallback.
    func nextStepId(for action: WorkflowTriggerAction?, actionId: String) -> String? {
        switch action {
        case .step(let stepId):
            return stepId
        case .branch(let branch):
            guard let routed = self.branchResolver.route(for: actionId), self.workflow.steps[routed] != nil else {
                return branch.fallbackStepId
            }
            return routed
        case .unknown, nil:
            return nil
        }
    }

}

/// Where each of a step's `branch` actions routes. Cleared when the step is left, so every visit
/// routes on its own answer.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
private final class WorkflowStepBranchResolver {

    var customVariables: [String: CheckpointValue]
    private(set) var isRefreshing = false
    var pendingTrigger: (() -> Void)?
    private let resolveBranch: @Sendable (WorkflowBranch, [String: CheckpointValue]) async -> WorkflowStepID
    private var routes: [WorkflowActionID: WorkflowStepID] = [:]
    private var task: Task<Void, Never>?

    init(
        customVariables: [String: CheckpointValue],
        resolveBranch: @escaping @Sendable (WorkflowBranch, [String: CheckpointValue]) async -> WorkflowStepID
    ) {
        self.customVariables = customVariables
        self.resolveBranch = resolveBranch
    }

    deinit {
        self.task?.cancel()
    }

    /// Starts a new resolution. A tap queued during a refresh belongs to this visit to the step.
    func resolve(_ step: WorkflowStep?, isRefresh: Bool = false) {
        self.routes = [:]
        self.task?.cancel()
        self.task = nil
        self.isRefreshing = false
        if !isRefresh {
            self.pendingTrigger = nil
        }

        guard let step, step.hasBranchAction else { return }
        self.isRefreshing = isRefresh
        self.task = Task { [weak self, resolveBranch, customVariables] in
            var resolved: [WorkflowActionID: WorkflowStepID] = [:]
            for (actionId, action) in step.stepTriggerActions {
                guard !Task.isCancelled else { return }
                guard case .branch(let branch) = action else { continue }
                resolved[actionId] = await resolveBranch(branch, customVariables)
            }
            // Enough on its own: cancel() precedes the step change and this block never suspends.
            guard !Task.isCancelled, let self else { return }
            self.routes = resolved
            self.isRefreshing = false
            let trigger = self.pendingTrigger
            self.pendingTrigger = nil
            trigger?()
        }
    }

    func route(for actionId: WorkflowActionID) -> WorkflowStepID? {
        return self.routes[actionId]
    }

    /// Tests only. Nothing in the UI waits for a step's branches.
    func waitForResolution() async {
        await self.task?.value
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PublishedWorkflow {

    /// The branch that has to route the first step before anything can render.
    var initialBranch: WorkflowBranch? {
        guard case .branch(let branch) = self.initialTrigger else { return nil }
        return branch
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension WorkflowStep {

    var hasBranchAction: Bool {
        return self.stepTriggerActions.values.contains { action in
            if case .branch = action { return true }
            return false
        }
    }

}

#endif
