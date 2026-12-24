//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPrewarmingCoordinator.swift
//
//  Created by Rick van der Linden on 11/3/26.

/// Coordinates workflow body caching, transient decoding, web-bundle publication, and asset prewarming.
final class WorkflowPrewarmingCoordinator: Sendable {

    private let workflowsConfigProvider: WorkflowsConfigProviderType
    private let paywallCache: PaywallCacheWarmingType?
    private let operationDispatcher: OperationDispatcher
    private let webBundleURLBatcher: WebBundleURLBatcherType
    private let webBundlePublicationTracker = WorkflowWebBundlePublicationTracker()
    private let backgroundPrewarmingLimiter = AsyncSemaphore(value: 1)

    init(
        workflowsConfigProvider: WorkflowsConfigProviderType,
        paywallCache: PaywallCacheWarmingType?,
        operationDispatcher: OperationDispatcher,
        webBundleURLBatcher: WebBundleURLBatcherType
    ) {
        self.workflowsConfigProvider = workflowsConfigProvider
        self.paywallCache = paywallCache
        self.operationDispatcher = operationDispatcher
        self.webBundleURLBatcher = webBundleURLBatcher
    }

    /// Ensures the provider has cached the selected workflows' raw body data before scheduling transient decoding,
    /// URL publication, and asset prewarming.
    /// Only body-data readiness is awaited; decoding and downloads never delay offerings delivery.
    func schedulePrewarming(
        offerings: Offerings,
        additionalOfferingIDs: Set<String> = [],
        isStillTargeted: @escaping @Sendable (String) -> Bool = { _ in true }
    ) async {
        let expectedGeneration = additionalOfferingIDs.isEmpty ? nil : self.workflowsConfigProvider.configGeneration
        let offeringIDs = [offerings.current?.identifier].compactMap { $0 } + additionalOfferingIDs.sorted()
        let workflowIDsReadyForPrewarming = await self.workflowsConfigProvider.cachePrefetchedWorkflowBodyData(
            includingOfferingIds: offeringIDs
        )

        // Normal cold starts can commit the first config while caching bodies. A recovered placement,
        // however, belongs to the specific config that just finished downloading.
        let generation = self.workflowsConfigProvider.configGeneration
        if let expectedGeneration, expectedGeneration != generation { return }
        self.operationDispatcher.dispatchOnWorkerThread { [weak self] in
            guard let self else { return }
            guard #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *) else { return }
            await self.backgroundPrewarmingLimiter.perform {
                guard self.workflowsConfigProvider.configGeneration == generation else { return }
                await self.prewarm(
                    offerings: offerings,
                    workflowIDsForAssetPrewarming: workflowIDsReadyForPrewarming,
                    isStillTargeted: isStillTargeted
                )
            }
        }
    }

    /// Publishes web-bundle URLs and pre-downloads assets from an already decoded workflow.
    func scheduleAssetPrewarming(for result: WorkflowDataResult) {
        guard #available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *), let paywallCache else { return }

        let webBundleURLBatcher = self.webBundleURLBatcher
        self.operationDispatcher.dispatchOnWorkerThread {
            await webBundleURLBatcher.publishWebBundles(in: result.workflow)
            await paywallCache.prewarmWorkflowAssets(workflow: result.workflow, uiConfig: result.uiConfig)
        }
    }

}

private extension WorkflowPrewarmingCoordinator {

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarm(
        offerings: Offerings,
        workflowIDsForAssetPrewarming: [String],
        isStillTargeted: @Sendable (String) -> Bool
    ) async {
        let configGeneration = self.workflowsConfigProvider.configGeneration
        let assetWorkflowIDs = Set(workflowIDsForAssetPrewarming)
        var resolvedTargetWorkflowIDs: Set<String> = []
        var targetAssetPrewarmingRequests: [(String, WorkflowAssetPrewarmingRequest)] = []
        var webBundleBatches: [WebBundleScreenURLBatch] = []
        var publishedWorkflowIDs: [String] = []

        for offeringId in WebBundleURLBatcher.targetOfferingIds(from: offerings) {
            guard let workflowId = await self.workflowsConfigProvider.workflowId(
                forOfferingId: offeringId,
                retryOnMiss: false
            ) else { continue }
            // Record even removed targets so the remaining-workflows pass cannot start their downloads.
            guard resolvedTargetWorkflowIDs.insert(workflowId).inserted,
                  isStillTargeted(offeringId) else { continue }

            let shouldPrewarmAssets = assetWorkflowIDs.contains(workflowId)
                ? await self.shouldPrepareAssetPrewarming(for: workflowId)
                : false
            let shouldPublishWebBundles = await self.webBundlePublicationTracker.shouldPublish(
                workflowId,
                configGeneration: configGeneration
            )

            if let result = await self.decodeForPrewarming(
                workflowId,
                shouldPrewarmAssets: shouldPrewarmAssets,
                shouldPublishWebBundles: shouldPublishWebBundles
            ) {
                if shouldPublishWebBundles {
                    webBundleBatches.append(contentsOf: WebBundleURLBatcher.screenURLBatches(in: result.workflow))
                    publishedWorkflowIDs.append(workflowId)
                }
                if shouldPrewarmAssets, let paywallCache = self.paywallCache {
                    let request = await paywallCache.makeWorkflowAssetPrewarmingRequest(
                        workflow: result.workflow,
                        uiConfig: result.uiConfig
                    )
                    targetAssetPrewarmingRequests.append((offeringId, request))
                }
            }
        }

        guard self.workflowsConfigProvider.configGeneration == configGeneration else { return }
        await self.publishTargetWebBundles(
            webBundleBatches,
            workflowIDs: publishedWorkflowIDs,
            configGeneration: configGeneration
        )

        await self.prewarmTargetWorkflowAssets(targetAssetPrewarmingRequests, isStillTargeted: isStillTargeted)

        await self.prewarmRemainingAssetWorkflows(
            workflowIDsForAssetPrewarming,
            excluding: resolvedTargetWorkflowIDs
        )
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func publishTargetWebBundles(
        _ batches: [WebBundleScreenURLBatch],
        workflowIDs: [String],
        configGeneration: Int
    ) async {
        guard !workflowIDs.isEmpty else { return }

        await self.webBundleURLBatcher.publish(batches)
        for workflowId in workflowIDs {
            await self.webBundlePublicationTracker.recordPublication(
                workflowId,
                configGeneration: configGeneration
            )
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func decodeForPrewarming(
        _ workflowId: String,
        shouldPrewarmAssets: Bool,
        shouldPublishWebBundles: Bool
    ) async -> WorkflowDataResult? {
        guard shouldPrewarmAssets || shouldPublishWebBundles else { return nil }

        switch await self.workflowsConfigProvider.decodeCachedWorkflowForAssetPrewarming(workflowId: workflowId) {
        case let .success(result):
            return result
        case let .failure(error):
            self.logAssetPrewarmingFailure(ifNeeded: shouldPrewarmAssets, workflowId: workflowId, error: error)
            return nil
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmTargetWorkflowAssets(
        _ requests: [(String, WorkflowAssetPrewarmingRequest)],
        isStillTargeted: @Sendable (String) -> Bool
    ) async {
        guard let paywallCache else { return }

        // Earlier downloads in this batch may have taken long enough for placements to change.
        for (offeringID, request) in requests where isStillTargeted(offeringID) {
            guard let task = await paywallCache.startPrewarmingWorkflowAssets(request) else { continue }
            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmRemainingAssetWorkflows(
        _ workflowIDs: [String],
        excluding handledWorkflowIDs: Set<String>
    ) async {
        for workflowId in workflowIDs where !handledWorkflowIDs.contains(workflowId) {
            guard await self.shouldPrepareAssetPrewarming(for: workflowId) else { continue }
            guard let task = await self.decodeAndStartAssetPrewarming(workflowId) else { continue }

            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func decodeAndStartAssetPrewarming(_ workflowId: String) async -> Task<Void, Never>? {
        switch await self.workflowsConfigProvider.decodeCachedWorkflowForAssetPrewarming(workflowId: workflowId) {
        case let .success(result):
            return await self.paywallCache?.startPrewarmingWorkflowAssets(
                workflow: result.workflow,
                uiConfig: result.uiConfig
            )
        case let .failure(error):
            self.logAssetPrewarmingFailure(workflowId: workflowId, error: error)
            return nil
        }
    }

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func shouldPrepareAssetPrewarming(for workflowId: String) async -> Bool {
        guard let paywallCache else { return false }
        return !(await paywallCache.hasStartedPrewarmingWorkflowAssets(for: workflowId))
    }

    func logAssetPrewarmingFailure(workflowId: String, error: WorkflowResolutionError) {
        Logger.debug(Strings.paywalls.workflow_resolution_for_asset_prewarming_failed(
            workflowId: workflowId,
            error: error
        ))
    }

    func logAssetPrewarmingFailure(
        ifNeeded: Bool,
        workflowId: String,
        error: WorkflowResolutionError
    ) {
        guard ifNeeded else { return }
        self.logAssetPrewarmingFailure(workflowId: workflowId, error: error)
    }

}

/// Remembers which workflows already had their web-bundle URLs published for the current config.
private actor WorkflowWebBundlePublicationTracker {

    private var configGeneration: Int?
    private var publishedWorkflowIDs: Set<String> = []

    func shouldPublish(_ workflowId: String, configGeneration: Int) -> Bool {
        guard self.prepareForConfigGeneration(configGeneration),
              !self.publishedWorkflowIDs.contains(workflowId) else {
            return false
        }

        return true
    }

    func recordPublication(_ workflowId: String, configGeneration: Int) {
        guard self.configGeneration == configGeneration else { return }
        self.publishedWorkflowIDs.insert(workflowId)
    }

    private func prepareForConfigGeneration(_ configGeneration: Int) -> Bool {
        guard self.configGeneration.map({ configGeneration >= $0 }) ?? true else { return false }
        guard self.configGeneration != configGeneration else { return true }

        self.configGeneration = configGeneration
        self.publishedWorkflowIDs.removeAll()
        return true
    }

}
