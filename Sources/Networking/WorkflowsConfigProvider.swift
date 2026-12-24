//
//  WorkflowsConfigProvider.swift
//  RevenueCat
//
//  Created by RevenueCat.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.

// swiftlint:disable file_length

import Foundation

protocol WorkflowsConfigProviderType: Sendable {

    var configGeneration: Int { get }

    /// Presentation retries a missing mapping after an in-flight refresh. Other callers pass `false`.
    func workflowId(forOfferingId offeringId: String, retryOnMiss: Bool) async -> String?
    func workflowIds() async -> [String]
    func getWorkflow(workflowId: String) async -> Result<WorkflowDataResult, WorkflowResolutionError>
    func decodeCachedWorkflowForAssetPrewarming(
        workflowId: String
    ) async -> Result<WorkflowDataResult, WorkflowResolutionError>
    @discardableResult
    func cachePrefetchedWorkflowBodyData(includingOfferingId: String?) async -> [String]
    func cachedWorkflow(forOfferingId offeringId: String) -> WorkflowDataResult?

}

/// Why ``WorkflowsConfigProviderType/getWorkflow(workflowId:)`` couldn't resolve a workflow, so callers
/// can tell a genuinely missing workflow apart from a transient or malformed-data failure.
enum WorkflowResolutionError: Error, Equatable {

    /// No item for this `workflowId` exists in the synced `workflows` topic.
    case notFound

    /// The read was superseded by remote-config changes before it could complete consistently.
    case configurationUnavailable

    /// The read was cancelled before it could complete.
    case cancelled

    /// An item exists, but its body couldn't be decoded as a ``PublishedWorkflow``.
    case decodingFailed(NSError)

    /// The workflow itself resolved, but its `ui_config` couldn't be assembled.
    case uiConfigUnavailable

}

/// The topic-specific front door for workflows, reading through `RemoteConfigManager`'s `workflows`
/// topic instead of a dedicated `/v1/workflows` list+detail fetch. It knows only the `workflows` topic
/// name, that an item's offering id lives in its inline content under `offering_identifier`, and how to
/// parse a ``PublishedWorkflow``. Everything else is delegated to `RemoteConfigManager`.
///
/// Prefetched workflows—items marked `prefetch` plus the implicitly prefetched current offering's workflow—are
/// cached as raw body `Data`.
/// Normal reads decode and retain their result lazily. Asset prewarming instead uses a transient decode so it can
/// discover referenced assets without keeping every prefetched workflow's component graph in memory.
final class WorkflowsConfigProvider: WorkflowsConfigProviderType, @unchecked Sendable {

    typealias WorkflowDecoder = (Data) throws -> PublishedWorkflow

    private let manager: RemoteConfigManagerType
    private let uiConfigProvider: UiConfigProvider
    private let workflowDecoder: WorkflowDecoder

    /// The offeringId → workflowId map built from the last topic snapshot seen, keyed by that snapshot
    /// so a repeat call with an unchanged topic reuses it instead of rescanning every item's content.
    private let cachedOfferingIdMap: Atomic<(topic: RemoteConfiguration.ConfigTopic, map: [String: String])?> = nil

    private let prefetchedWorkflowsCache = GenerationGuardedCache<
        RemoteConfiguration.ConfigTopic,
        PrefetchedWorkflowCache
    >()

    private let timeoutScheduler: RefreshTimeoutScheduler

    var configGeneration: Int { self.manager.configGeneration }

    init(
        manager: RemoteConfigManagerType,
        uiConfigProvider: UiConfigProvider? = nil,
        timeoutScheduler: RefreshTimeoutScheduler = .live,
        workflowDecoder: @escaping WorkflowDecoder = WorkflowsConfigProvider.decodeWorkflow
    ) {
        self.manager = manager
        self.uiConfigProvider = uiConfigProvider ?? UiConfigProvider(manager: manager)
        self.timeoutScheduler = timeoutScheduler
        self.workflowDecoder = workflowDecoder
    }

    /// Resolves `offeringId` to its workflow id via an offeringId → workflowId map built from the
    /// `workflows` topic's inline content, rebuilt only when the topic itself has changed.
    func workflowId(forOfferingId offeringId: String, retryOnMiss: Bool) async -> String? {
        guard retryOnMiss else {
            let policy: RemoteConfigReadPolicy = self.manager.hasInFlightRefresh ? .cachedOnly : .fetchIfNeeded
            let topic = await self.manager.topic(.workflows, policy: policy)
            return topic.flatMap { self.workflowId(forOfferingId: offeringId, in: $0) }
        }

        return await self.workflowIdBeforeDeadline(forOfferingId: offeringId)
    }

    private func workflowId(forOfferingId offeringId: String, in topic: RemoteConfiguration.ConfigTopic) -> String? {
        if let cached = self.cachedOfferingIdMap.value, cached.topic == topic {
            return cached.map[offeringId]
        }

        let map = self.buildOfferingIdMap(from: topic)
        self.cachedOfferingIdMap.set((topic: topic, map: map))
        return map[offeringId]
    }

    /// Every workflow in the `workflows` topic, including ones that claim no offering and so are
    /// unreachable through ``workflowId(forOfferingId:retryOnMiss:)``.
    func workflowIds() async -> [String] {
        return await self.manager.topic(.workflows)?.keys.sorted() ?? []
    }

    /// Resolves `workflowId` into a ``WorkflowDataResult``, or the specific ``WorkflowResolutionError``
    /// that prevented it: the item is unknown, its body can't be parsed, or `ui_config` isn't available.
    /// A workflow is only rendered with styling resolved from the `ui_config` topic, matching Android's
    /// `PaywallViewModel` failing the whole render when its concurrent `ui_config` fetch fails.
    ///
    /// `enrolled_variants` is not populated here: per-user A/B enrollment doesn't fit this shared,
    /// content-addressed read model and is being designed separately.
    ///
    /// Cache misses validate the workflow topic's generation after `ui_config` resolves, so an in-flight
    /// config change fails the resolution instead of returning a mixed-generation workflow/config pair.
    func getWorkflow(workflowId: String) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        do {
            return try await self.manager.readConsistent {
                await self.getWorkflowOnce(workflowId: workflowId)
            } ?? .failure(.notFound)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch RemoteConfigConsistencyError.stale {
            return .failure(.configurationUnavailable)
        } catch {
            return .failure(.notFound)
        }
    }

    private func getWorkflowOnce(workflowId: String) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        // Deliberately sequential, not `async let`: a miss or malformed body returns without paying for
        // `ui_config`. A cached-body hit decodes synchronously from in-memory bytes on the caller's thread.
        if let cached = self.cachedWorkflowResult(workflowId: workflowId) {
            return await self.makeWorkflowResult(cached.result, workflowBlobRef: cached.workflowBlobRef) {
                self.manager.configGeneration == cached.generation
            }
        }

        guard let snapshot = await self.manager.topicCacheSnapshot(.workflows),
              let item = snapshot.key[workflowId] else {
            return .failure(.notFound)
        }

        return await self.makeWorkflowResult(
            await self.fetchWorkflow(workflowId: workflowId),
            workflowBlobRef: item.blobRef
        ) {
            await self.manager.isCurrent(snapshot, for: .workflows)
        }
    }

    /// Decodes body data cached by ``cachePrefetchedWorkflowBodyData(includingOfferingId:)`` without retaining the
    /// decoded workflow. The result stays alive only while the asset warmer uses it; an eventual render decodes
    /// normally.
    func decodeCachedWorkflowForAssetPrewarming(
        workflowId: String
    ) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        return await self.readConsistent(
            { await self.decodeCachedWorkflowForAssetPrewarmingOnce(workflowId: workflowId) },
            fallback: .failure(.notFound)
        )
    }

    private func decodeCachedWorkflowForAssetPrewarmingOnce(
        workflowId: String
    ) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        guard let cached = self.cachedWorkflowResult(workflowId: workflowId, retainDecodedResult: false) else {
            return .failure(.notFound)
        }

        return await self.makeWorkflowResult(cached.result, workflowBlobRef: cached.workflowBlobRef) {
            self.manager.configGeneration == cached.generation
        }
    }

    /// Ensures raw body data is cached for workflows marked `prefetch` and for the current offering's workflow.
    ///
    /// This method never decodes a workflow. It returns only workflow IDs whose body data is available in the
    /// current config generation, with the included offering's workflow first so `WorkflowManager` can prioritize
    /// its assets. Missing bodies are omitted so one failed download does not prevent the remaining workflows from
    /// proceeding.
    func cachePrefetchedWorkflowBodyData(includingOfferingId: String?) async -> [String] {
        return await self.readConsistent(
            { await self.cachePrefetchedWorkflowBodyDataOnce(includingOfferingId: includingOfferingId) },
            fallback: []
        )
    }

    private func cachePrefetchedWorkflowBodyDataOnce(includingOfferingId: String?) async -> [String] {
        if let cache = self.currentWorkflowCache(),
           cache.containsPrefetchedWorkflowBodyData(includingOfferingId: includingOfferingId) {
            return cache.workflowIDsWhoseBodiesShouldBeCached(includingOfferingId: includingOfferingId)
        }
        guard let topic = await self.manager.awaitTopicAndPrefetchBlobsReady(.workflows) else { return [] }
        let snapshot = GenerationGuardedCacheSnapshot(
            generation: self.manager.configGeneration,
            key: topic
        )
        let offeringIdMap = self.buildOfferingIdMap(from: topic)
        let workflowBlobRefs = topic.compactMapValues(\.blobRef)
        let prefetchedWorkflowIds = topic.compactMap { workflowId, item in
            item.prefetch ? workflowId : nil
        }
        let orderedWorkflowIDsToPrefetch = workflowIDsToPrefetch(
            prefetchedWorkflowIds: prefetchedWorkflowIds,
            offeringIdMap: offeringIdMap,
            includingOfferingId: includingOfferingId
        )
        let workflowIDsWhoseBodiesShouldBeCached = Set(orderedWorkflowIDsToPrefetch)
        let cachedWorkflows = self.prefetchedWorkflowsCache.value(for: snapshot)?.workflows ?? [:]
        guard !workflowIDsWhoseBodiesShouldBeCached.isSubset(of: cachedWorkflows.keys) else {
            return orderedWorkflowIDsToPrefetch
        }

        // Keep only body bytes in memory here. `LazyPublishedWorkflow` performs and retains the decode
        // synchronously on first access, so caching body data doesn't build every workflow's component graph.
        let workflowIDsMissingBodyData = workflowIDsWhoseBodiesShouldBeCached.subtracting(cachedWorkflows.keys)
        let newWorkflowEntries = await self.readWorkflowBodyData(for: workflowIDsMissingBodyData)

        guard await self.manager.isCurrent(snapshot, for: .workflows) else {
            self.prefetchedWorkflowsCache.clearIfStale(currentGeneration: self.manager.configGeneration)
            return []
        }

        // Another concurrent cache operation may have populated more entries while the missing body data was read.
        // Preserve those entries (and any retained lazy decode results) when merging this result.
        let latestWorkflows = self.prefetchedWorkflowsCache.value(for: snapshot)?.workflows ?? cachedWorkflows
        let workflows = latestWorkflows.merging(newWorkflowEntries) { cached, _ in cached }
        self.prefetchedWorkflowsCache.store(
            .init(
                offeringIdMap: offeringIdMap,
                workflowBlobRefs: workflowBlobRefs,
                prefetchedWorkflowIds: prefetchedWorkflowIds,
                workflows: workflows
            ),
            for: snapshot
        )

        return orderedWorkflowIDsToPrefetch.filter { workflows[$0] != nil }
    }

    func cachedWorkflow(forOfferingId offeringId: String) -> WorkflowDataResult? {
        // The first frame runs on the main thread. A busy cache falls back to async loading.
        return self.manager.withCurrentConfigGeneration(waitForLock: false) { generation in
            guard let cache = self.currentWorkflowCache(currentGeneration: generation) else { return nil }
            let workflowId = self.resolvedWorkflowId(forOfferingId: offeringId, in: cache)
            guard let uiConfig = self.uiConfigProvider.cachedUiConfig(currentGeneration: generation),
                  case let .success(workflow)? = cache.workflows[workflowId]?.value() else {
                return nil
            }

            return WorkflowDataResult(
                workflow: workflow,
                uiConfig: uiConfig,
                enrolledVariants: nil,
                workflowBlobRef: cache.workflowBlobRefs[workflowId]
            )
        }
    }

    private func resolvedWorkflowId(forOfferingId offeringId: String, in cache: PrefetchedWorkflowCache) -> String {
        // Fall back to treating the input as a workflow id, matching the async resolution path.
        return cache.offeringIdMap[offeringId] ?? offeringId
    }

    private func fetchWorkflow(workflowId: String) async -> Result<PublishedWorkflow, WorkflowResolutionError> {
        do {
            guard let workflow = try await self.manager.blobData(
                for: .workflows, itemKey: workflowId, as: PublishedWorkflow.self
            ) else {
                return .failure(.notFound)
            }
            return .success(workflow)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            Logger.error(Strings.codable.decoding_error(error, PublishedWorkflow.self))
            return .failure(.decodingFailed(error as NSError))
        }
    }

    private func makeWorkflowResult(
        _ workflowResult: Result<PublishedWorkflow, WorkflowResolutionError>,
        workflowBlobRef: String?,
        isCurrent: () async -> Bool
    ) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        let workflow: PublishedWorkflow
        switch workflowResult {
        case let .success(value):
            workflow = value
        case let .failure(error):
            return .failure(error)
        }

        guard let uiConfig = await self.uiConfigProvider.getUiConfig() else {
            return .failure(.uiConfigUnavailable)
        }
        guard await isCurrent() else { return .failure(.notFound) }

        return .success(
            WorkflowDataResult(
                workflow: workflow,
                uiConfig: uiConfig,
                enrolledVariants: nil,
                workflowBlobRef: workflowBlobRef
            )
        )
    }

    private func cachedWorkflowResult(
        workflowId: String,
        retainDecodedResult: Bool = true
    ) -> (
        result: Result<PublishedWorkflow, WorkflowResolutionError>,
        workflowBlobRef: String?,
        generation: Int
    )? {
        return self.manager.withCurrentConfigGeneration { generation in
            guard let cache = self.currentWorkflowCache(currentGeneration: generation),
                  let workflow = cache.workflows[workflowId] else {
                return nil
            }
            let result = retainDecodedResult ? workflow.value() : workflow.transientValue()
            return (
                result: result,
                workflowBlobRef: cache.workflowBlobRefs[workflowId],
                generation: generation
            )
        }
    }

    private func currentWorkflowCache() -> PrefetchedWorkflowCache? {
        return self.manager.withCurrentConfigGeneration { generation in
            self.currentWorkflowCache(currentGeneration: generation)
        }
    }

    private func currentWorkflowCache(currentGeneration: Int) -> PrefetchedWorkflowCache? {
        return self.prefetchedWorkflowsCache.value(currentGeneration: currentGeneration)
    }

    private func readWorkflowBodyData(for workflowIds: Set<String>) async -> [String: LazyPublishedWorkflow] {
        await withTaskGroup(of: (String, Data?).self) { group in
            for workflowId in workflowIds {
                group.addTask {
                    return (workflowId, await self.manager.blobData(for: .workflows, itemKey: workflowId))
                }
            }

            var workflows: [String: LazyPublishedWorkflow] = [:]
            for await (workflowId, data) in group {
                if let data {
                    workflows[workflowId] = LazyPublishedWorkflow(
                        data: data,
                        decoder: self.workflowDecoder
                    )
                }
            }
            return workflows
        }
    }

    private static func decodeWorkflow(data: Data) throws -> PublishedWorkflow {
        return try JSONDecoder.default.decode(PublishedWorkflow.self, from: data)
    }

}

extension WorkflowsConfigProvider {

    /// Keep the monotonic clock and the queue that interprets its deadlines together.
    struct RefreshTimeoutScheduler: Sendable {
        let clock: ClockType
        let schedule: @Sendable (DispatchTime, @escaping @Sendable () -> Void) -> Void

        static let live = Self(clock: Clock.default) { deadline, action in
            DispatchQueue.global().asyncAfter(deadline: deadline, execute: action)
        }
    }

    private func workflowIdBeforeDeadline(forOfferingId offeringId: String) async -> String? {
        // Even the first cache read can block behind a write. End this reader at the deadline without
        // waiting for a blocked task to unwind or cancelling the shared refresh.
        let deadline = self.timeoutScheduler.clock.currentTime + Self.mappingRefreshTimeout
        let epoch = self.manager.cacheEpoch
        let result = AsyncStream<String> { continuation in
            let lookup = Task {
                defer { continuation.finish() }
                if let id = await self.presentationWorkflowId(forOfferingId: offeringId, epoch: epoch),
                   self.manager.cacheEpoch == epoch,
                   self.timeoutScheduler.clock.currentTime < deadline {
                    continuation.yield(id)
                }
            }
            continuation.onTermination = { _ in lookup.cancel() }
            self.timeoutScheduler.schedule(deadline) { continuation.finish() }
        }
        var iterator = result.makeAsyncIterator()
        return await iterator.next()
    }

    private func presentationWorkflowId(forOfferingId offeringId: String, epoch: Int) async -> String? {
        // A write can start during the read. Only use the cached mapping if it still belongs to this config.
        let generation = self.manager.configGeneration
        guard !Task.isCancelled else { return nil }
        if let topic = await self.manager.topic(.workflows, policy: .cachedOnly),
           let id = self.workflowId(forOfferingId: offeringId, in: topic),
           self.manager.configGeneration == generation {
            return id
        }

        guard !Task.isCancelled else { return nil }
        // Wait once. A later commit can invalidate the mapping while we read it, so retry only the
        // local lookup within the original presentation deadline.
        await self.manager.waitForInFlightRefresh(epoch: epoch, expectedGeneration: generation)
        return try? await self.manager.readConsistent {
            guard self.manager.cacheEpoch == epoch,
                  let topic = await self.manager.topic(.workflows, policy: .cachedOnly) else {
                return nil
            }
            return self.workflowId(forOfferingId: offeringId, in: topic)
        }
    }

    private static let offeringIdentifierKey = "offering_identifier"
    private static let mappingRefreshTimeout: TimeInterval = 5

    private static func unmappedIDs(_ ids: Set<String>, in topic: RemoteConfiguration.ConfigTopic) -> Set<String> {
        var missing = ids
        for item in topic.values {
            guard case let .string(id)? = item.content[Self.offeringIdentifierKey] else { continue }
            missing.remove(id)
            if missing.isEmpty { break }
        }
        return missing
    }

    enum MappingCheck {
        case useReadinessGate
        case initialSync(offeringIDs: Set<String>)
        case missing(generation: Int, offeringIDs: Set<String>)
        case superseded
    }

    private static let maxMappingReads = 3

    /// Checks the saved workflow mappings without a network request.
    /// Retries up to twice if the config generation changes during a read.
    ///
    /// - Parameters:
    ///   - offeringIds: The offerings that require a workflow.
    ///   - expectedEpoch: The cache epoch captured at the start of the offerings request.
    ///   - manager: The remote config manager that supplies the saved mappings.
    /// - Returns: The mapping status, or `.superseded` if the account changes,
    ///   the task is cancelled, or the config changes on every attempt.
    static func checkWorkflowMappings(
        forOfferingIds offeringIds: Set<String>,
        expectedEpoch: Int,
        manager: RemoteConfigManagerType
    ) async -> MappingCheck {
        guard !offeringIds.isEmpty else { return .useReadinessGate }
        for _ in 0..<Self.maxMappingReads {
            let generation = manager.configGeneration
            guard !Task.isCancelled,
                  manager.cacheEpoch == expectedEpoch else { return .superseded }
            let topic = await manager.topic(.workflows, policy: .cachedOnly)
            let hasConfig = topic == nil ? await manager.hasCommittedConfig() : true
            guard !Task.isCancelled else { return .superseded }
            guard generation == manager.configGeneration else { continue }
            guard hasConfig else {
                return manager.hasInFlightRefresh ? .initialSync(offeringIDs: offeringIds) : .useReadinessGate
            }
            let missing = topic.map { Self.unmappedIDs(offeringIds, in: $0) } ?? offeringIds
            guard !missing.isEmpty else { return .useReadinessGate }
            return .missing(generation: generation, offeringIDs: missing)
        }
        return .superseded
    }

    private func readConsistent<Value>(
        _ operation: () async -> Value?,
        fallback: @autoclosure () -> Value
    ) async -> Value {
        return (try? await self.manager.readConsistent(operation)) ?? fallback()
    }

    /// Builds the offeringId → workflowId map in a stable pass over `topic`. A duplicate `offeringId`
    /// across items signals a backend issue and is logged once per rebuild; the last workflow id wins
    /// without relying on Swift dictionary iteration order.
    private func buildOfferingIdMap(from topic: RemoteConfiguration.ConfigTopic) -> [String: String] {
        var map: [String: String] = [:]
        var duplicateOfferingIds: Set<String> = []

        for workflowId in topic.keys.sorted() {
            guard let item = topic[workflowId] else { continue }
            guard case let .string(offeringId)? = item.content[Self.offeringIdentifierKey] else { continue }

            if map[offeringId] != nil {
                duplicateOfferingIds.insert(offeringId)
            }
            map[offeringId] = workflowId
        }

        for offeringId in duplicateOfferingIds.sorted() {
            Logger.warn(Strings.backendError.duplicate_offering_id_in_workflows(offeringId: offeringId))
        }

        return map
    }

}

private func workflowIDsToPrefetch(
    prefetchedWorkflowIds: [String],
    offeringIdMap: [String: String],
    includingOfferingId: String?
) -> [String] {
    guard let includingOfferingId,
          let includedWorkflowId = offeringIdMap[includingOfferingId] else {
        return prefetchedWorkflowIds
    }

    return [includedWorkflowId] + prefetchedWorkflowIds.filter { $0 != includedWorkflowId }
}

private struct PrefetchedWorkflowCache {
    let offeringIdMap: [String: String]
    let workflowBlobRefs: [String: String]
    let prefetchedWorkflowIds: [String]
    let workflows: [String: LazyPublishedWorkflow]

    func containsPrefetchedWorkflowBodyData(includingOfferingId: String?) -> Bool {
        return Set(self.workflowIDsWhoseBodiesShouldBeCached(includingOfferingId: includingOfferingId))
            .isSubset(of: self.workflows.keys)
    }

    func workflowIDsWhoseBodiesShouldBeCached(includingOfferingId: String?) -> [String] {
        return workflowIDsToPrefetch(
            prefetchedWorkflowIds: self.prefetchedWorkflowIds,
            offeringIdMap: self.offeringIdMap,
            includingOfferingId: includingOfferingId
        )
    }
}

/// Retains raw workflow bytes until first use. ``value()`` then atomically retains either the decoded
/// workflow or its decoding failure; ``transientValue()`` decodes without retaining, for asset prewarming.
/// This keeps cached-body reads synchronous without eagerly building every workflow graph.
private final class LazyPublishedWorkflow {

    private enum State {
        case data(Data)
        case decoded(Result<PublishedWorkflow, WorkflowResolutionError>)
    }

    private let decoder: WorkflowsConfigProvider.WorkflowDecoder
    private let state: Atomic<State>

    init(data: Data, decoder: @escaping WorkflowsConfigProvider.WorkflowDecoder) {
        self.decoder = decoder
        self.state = .init(.data(data))
    }

    func value() -> Result<PublishedWorkflow, WorkflowResolutionError> {
        return self.state.modify { state in
            switch state {
            case let .decoded(result):
                return result
            case let .data(data):
                let result = self.decode(data)
                state = .decoded(result)
                return result
            }
        }
    }

    /// Decodes raw bytes without changing the cached state. If a real read already retained a decoded value,
    /// reuse it; otherwise release this temporary graph after its caller finishes prewarming assets.
    func transientValue() -> Result<PublishedWorkflow, WorkflowResolutionError> {
        return self.state.modify { state in
            switch state {
            case let .decoded(result):
                return result
            case let .data(data):
                return self.decode(data)
            }
        }
    }

    private func decode(_ data: Data) -> Result<PublishedWorkflow, WorkflowResolutionError> {
        do {
            return .success(try self.decoder(data))
        } catch {
            Logger.error(Strings.codable.decoding_error(error, PublishedWorkflow.self))
            return .failure(.decodingFailed(error as NSError))
        }
    }

}

extension LazyPublishedWorkflow: @unchecked Sendable {}
