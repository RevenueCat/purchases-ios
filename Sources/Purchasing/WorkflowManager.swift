//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowManager.swift
//
//  Created by RevenueCat.

/// Starts asset prewarming for workflows selected by remote config without making offerings delivery wait for
/// workflow decoding, asset downloads, or web-bundle URL publish. Implementations may await the workflow body
/// data needed to enqueue that work; image/font/video warming and URL publish are fire-and-forget.
protocol WorkflowAssetPrewarmingType: Sendable {

    func schedulePrewarming(
        offerings: Offerings,
        additionalOfferingIDs: Set<String>,
        isStillTargeted: @escaping @Sendable (String) -> Bool
    ) async

}

/// The consumer-facing entry point for reading workflows. It stays as the seam the SDK calls (so
/// `Purchases` and its public API are unchanged), but it is now a thin adapter that reads from the
/// `/v1/config` layer through ``WorkflowsConfigProvider`` instead of calling a dedicated
/// `/v1/workflows` backend endpoint.
///
/// Freshness comes from the shared remote-config sync, not from a workflows-specific cache: there is
/// no stale-while-revalidate, no disk fallback, and no synchronous cache seed here anymore — a
/// workflow body is a shared, content-addressed blob resolved (and downloaded on demand, deduped) by
/// `RemoteConfigManager`.
///
/// Workflow asset prewarming has two entry paths:
///
/// - **Read path:** `getWorkflow` and `cachedWorkflow` already have a decoded workflow. They schedule its asset
///   prewarming while returning that same decoded value to the caller.
/// - **Body-data path:** ``schedulePrewarming(offerings:additionalOfferingIDs:isStillTargeted:)`` first caches raw body
///   data for prefetch, current and newly resolved workflows. It then transiently decodes those
///   workflows on a background worker to discover their web bundles and assets. That decode is never retained in
///   `LazyPublishedWorkflow`; the graph is released after those lightweight references are extracted.
///
/// Both paths use the same `PaywallCacheWarming` entry point, which deduplicates asset prewarming by workflow ID.
class WorkflowManager: WorkflowAssetPrewarmingType {

    private let workflowsConfigProvider: WorkflowsConfigProviderType
    private let prewarmingCoordinator: WorkflowPrewarmingCoordinator

    init(
        workflowsConfigProvider: WorkflowsConfigProviderType,
        paywallCache: PaywallCacheWarmingType?,
        operationDispatcher: OperationDispatcher,
        webBundleURLBatcher: WebBundleURLBatcherType = WebBundleURLBatcher.shared
    ) {
        self.workflowsConfigProvider = workflowsConfigProvider
        self.prewarmingCoordinator = .init(
            workflowsConfigProvider: workflowsConfigProvider,
            paywallCache: paywallCache,
            operationDispatcher: operationDispatcher,
            webBundleURLBatcher: webBundleURLBatcher
        )
    }

    /// Resolves `workflowId`, or throws the error explaining why it couldn't be resolved: genuinely
    /// missing, malformed, or missing its `ui_config`.
    func getWorkflow(workflowId: String) async throws -> WorkflowDataResult {
        let result = try await self.workflowData(workflowId: workflowId)
        self.scheduleAssetPrewarming(for: result)
        return result
    }

    /// Same resolution as ``getWorkflow(workflowId:)`` without scheduling asset prewarming, so a caller that
    /// may end up not presenting the workflow doesn't pay for its assets. Prewarming reads its fonts from
    /// `uiConfig` rather than from the workflow's screens, so it is not free even for a screenless workflow.
    /// Callers that go on to present the workflow call ``scheduleAssetPrewarming(for:)`` themselves.
    func workflowData(workflowId: String) async throws -> WorkflowDataResult {
        switch await self.workflowsConfigProvider.getWorkflow(workflowId: workflowId) {
        case let .success(result):
            return result
        case .failure(.notFound):
            throw BackendError.workflowNotFound(workflowId: workflowId)
        case .failure(.configurationUnavailable):
            throw WorkflowError.configurationUnavailable(workflowId: workflowId)
        case .failure(.cancelled):
            throw CancellationError()
        case let .failure(.decodingFailed(error)):
            throw BackendError.workflowDecodingFailed(workflowId: workflowId, error: error)
        case .failure(.uiConfigUnavailable):
            throw WorkflowError.uiConfigUnavailable(workflowId: workflowId)
        }
    }

    func workflowIds() async -> [String] {
        return await self.workflowsConfigProvider.workflowIds()
    }

    func workflowId(forOfferingId offeringId: String) async -> String? {
        return await self.workflowsConfigProvider.workflowId(forOfferingId: offeringId, retryOnMiss: false)
    }

    func cachedWorkflow(forOfferingId offeringId: String) -> WorkflowDataResult? {
        guard let result = self.workflowsConfigProvider.cachedWorkflow(forOfferingId: offeringId) else {
            return nil
        }

        self.scheduleAssetPrewarming(for: result)
        return result
    }

    func getWorkflow(forOfferingId offeringId: String) async throws -> WorkflowDataResult {
        let workflowId = try await self.resolveWorkflowID(forOfferingId: offeringId, retryOnMiss: false)
        return try await self.getWorkflow(workflowId: workflowId)
    }

    /// Only a missing mapping allows the default paywall. Failures loading a mapped workflow still surface.
    func resolveWorkflowID(forOfferingId offeringId: String, retryOnMiss: Bool) async throws -> String {
        let workflowId = await self.workflowsConfigProvider.workflowId(
            forOfferingId: offeringId,
            retryOnMiss: retryOnMiss
        )
        try Task.checkCancellation()
        guard let workflowId else {
            throw BackendError.offeringHasNoWorkflow(offeringId: offeringId)
        }
        return workflowId
    }

    /// Caches workflow bodies before scheduling web bundle publication and asset prewarming.
    ///
    /// The current offering's workflow takes priority, followed by other targeted and
    /// prefetched workflows. Decoding and asset downloads run in the background.
    ///
    /// - Parameters:
    ///   - offerings: The offerings used to identify the current and targeted workflows.
    ///   - additionalOfferingIDs: Offering IDs to preload even if their workflows
    ///     are not marked for prefetch.
    ///   - isStillTargeted: Checks whether an offering is still targeted before
    ///     starting its asset downloads.
    func schedulePrewarming(
        offerings: Offerings,
        additionalOfferingIDs: Set<String> = [],
        isStillTargeted: @escaping @Sendable (String) -> Bool = { _ in true }
    ) async {
        await self.prewarmingCoordinator.schedulePrewarming(
            offerings: offerings,
            additionalOfferingIDs: additionalOfferingIDs,
            isStillTargeted: isStillTargeted
        )
    }

}

extension WorkflowManager {

    /// Fire-and-forget web-bundle URL publish, then image/video/font pre-download. URLs go out first so
    /// present-path cache warming does not wait on downloads when this is the first time the workflow is seen.
    /// Remote config's own blob prefetch only covers the workflow's JSON body, not the assets it references.
    func scheduleAssetPrewarming(for result: WorkflowDataResult) {
        self.prewarmingCoordinator.scheduleAssetPrewarming(for: result)
    }

}

// @unchecked because:
// - Class is not `final` (it's mocked). This implicitly makes subclasses `Sendable` even if they're not thread-safe.
extension WorkflowManager: @unchecked Sendable {}

extension WorkflowStep {

    /// The offering this step presents, from `param_values.offering.identifier`, or from the legacy
    /// flat `param_values.offering_identifier` value when the nested value is absent.
    var offeringIdentifier: String? {
        let nestedIdentifier: AnyDecodable?
        if case let .object(offering)? = self.paramValues["offering"] {
            nestedIdentifier = offering["identifier"]
        } else {
            nestedIdentifier = nil
        }

        guard case let .string(identifier)? = nestedIdentifier ?? self.paramValues["offering_identifier"],
              identifier.isNotEmpty else {
            return nil
        }
        return identifier
    }

}

extension PublishedWorkflow {

    /// Uses the selected screen as the preview entry point if the workflow contains it.
    @_spi(Internal) public func startingPreview(at stepID: String?) -> Self {
        guard let stepID, let screenID = self.steps[stepID]?.screenId, self.screens[screenID] != nil else {
            return self
        }

        return Self(
            id: self.id,
            displayName: self.displayName,
            initialStepId: stepID,
            initialTrigger: nil,
            singleStepFallbackId: self.singleStepFallbackId,
            steps: self.steps,
            screens: self.screens,
            contentMaxWidth: self.contentMaxWidth,
            metadata: self.metadata
        )
    }

    /// The offering a screen step presents: its own offering, or the offering configured on its screen.
    @_spi(Internal) public func offeringIdentifier(for step: WorkflowStep) -> String? {
        return step.offeringIdentifier ?? step.screenId.flatMap { self.screens[$0]?.offeringIdentifier }
    }

}

extension BackendError {

    /// Whether this error signals that an offering has no workflow attached (as opposed to a mapped
    /// workflow that failed to resolve, or a config outage, which must surface).
    var isOfferingWithoutWorkflow: Bool {
        guard case let .unexpectedBackendResponse(response, _, _) = self,
              case .offeringHasNoWorkflow = response else {
            return false
        }
        return true
    }

}

extension Error {

    /// SPI bridge so RevenueCatUI's paywall fallback can detect the no-workflow case without seeing the
    /// internal `BackendError` type. Forwards to ``BackendError/isOfferingWithoutWorkflow``.
    @_spi(Internal) public var isOfferingWithoutWorkflowError: Bool {
        (self as? BackendError)?.isOfferingWithoutWorkflow ?? false
    }

}
