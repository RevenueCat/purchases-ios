//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockWorkflowsConfigProvider.swift
//
//  Created by RevenueCat.

import Foundation
@_spi(Internal) @testable import RevenueCat

final class MockWorkflowsConfigProvider: WorkflowsConfigProviderType, @unchecked Sendable {

    var configGeneration = 0

    var stubbedWorkflowIdForOfferingId: [String: String] = [:]
    private(set) var invokedWorkflowIdForOfferingIdParameters: [String] = []

    func workflowId(forOfferingId offeringId: String, retryOnMiss: Bool) async -> String? {
        self.invokedWorkflowIdForOfferingIdParameters.append(offeringId)
        return self.stubbedWorkflowIdForOfferingId[offeringId]
    }

    var stubbedWorkflowIds: [String] = []

    func workflowIds() async -> [String] {
        return self.stubbedWorkflowIds
    }

    var stubbedGetWorkflowResult: [String: WorkflowDataResult] = [:]
    var stubbedGetWorkflowError: [String: WorkflowResolutionError] = [:]
    private(set) var invokedGetWorkflowParameters: [String] = []

    func getWorkflow(workflowId: String) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        self.invokedGetWorkflowParameters.append(workflowId)
        return self.workflowResult(workflowId: workflowId)
    }

    private(set) var invokedDecodeCachedWorkflowForAssetPrewarmingParameters: [String] = []

    func decodeCachedWorkflowForAssetPrewarming(
        workflowId: String
    ) async -> Result<WorkflowDataResult, WorkflowResolutionError> {
        self.invokedDecodeCachedWorkflowForAssetPrewarmingParameters.append(workflowId)
        return self.workflowResult(workflowId: workflowId)
    }

    private func workflowResult(workflowId: String) -> Result<WorkflowDataResult, WorkflowResolutionError> {
        if let error = self.stubbedGetWorkflowError[workflowId] {
            return .failure(error)
        }
        if let result = self.stubbedGetWorkflowResult[workflowId] {
            return .success(result)
        }
        return .failure(.notFound)
    }

    private(set) var invokedCachePrefetchedWorkflowBodyDataCount = 0
    private(set) var invokedCachePrefetchedWorkflowBodyDataParameters: [String?] = []
    var stubbedWorkflowIDsWithCachedBodyData: [String] = []

    func cachePrefetchedWorkflowBodyData(includingOfferingIds: [String]) async -> [String] {
        self.invokedCachePrefetchedWorkflowBodyDataCount += 1
        self.invokedCachePrefetchedWorkflowBodyDataParameters.append(includingOfferingIds.first)
        return self.stubbedWorkflowIDsWithCachedBodyData
    }

    var stubbedCachedWorkflowResult: [String: WorkflowDataResult] = [:]
    private(set) var invokedCachedWorkflowParameters: [String] = []

    func cachedWorkflow(forOfferingId offeringId: String) -> WorkflowDataResult? {
        self.invokedCachedWorkflowParameters.append(offeringId)
        return self.stubbedCachedWorkflowResult[offeringId]
    }

}

final class MockWorkflowAssetPrewarmer: WorkflowAssetPrewarmingType, @unchecked Sendable {

    private let scheduled: Atomic<[String?]> = .init([])
    var invokedPrefetchedAssetPrewarmingParameters: [String?] { self.scheduled.value }
    var onSchedule: (@Sendable (Set<String>) async -> Void)?
    let isStillTargeted: Atomic<(@Sendable (String) -> Bool)?> = nil

    func schedulePrewarming(
        offerings: Offerings,
        additionalOfferingIDs: Set<String>,
        isStillTargeted: @escaping @Sendable (String) -> Bool
    ) async {
        self.isStillTargeted.set(isStillTargeted)
        self.scheduled.modify { $0.append(offerings.current?.identifier) }
        await self.onSchedule?(additionalOfferingIDs)
    }

}
