//
//  CheckpointsStrings.swift
//  RevenueCat
//
//  Created by Rick van der Linden.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.

import Foundation

enum CheckpointsStrings {

    case deliveryHistoryClosed
    case deliveryHistoryNotRemoved
    case deliveryNotRecorded
    case deliveryUserChanged
    case rulesNotEvaluated(checkpointID: String, reason: String)
    case resolutionRepeatedlyStale(identifier: String)
    case resolutionRetry(identifier: String)
    case ruleSkipped(reason: String)
    case unknownCheckpoint(identifier: String)
    case workflowRuleSkipped(workflowID: String, reason: String)

}

extension CheckpointsStrings: LogMessage {

    var description: String {
        switch self {
        case .deliveryHistoryClosed:
            return "Ignoring checkpoint presentation confirmation because the delivery history closed."
        case .deliveryHistoryNotRemoved:
            return "Could not remove the checkpoint delivery history of a previous App User ID."
        case .deliveryUserChanged:
            return "Ignoring checkpoint presentation confirmation because the App User ID changed."
        case .deliveryNotRecorded:
            return "Could not record the presented checkpoint rule in delivery history."
        case let .rulesNotEvaluated(checkpointID, reason):
            return "The rules for checkpoint '\(checkpointID)' could not be evaluated: \(reason)."
        case let .resolutionRepeatedlyStale(identifier):
            return "Remote configuration kept changing while resolving checkpoint '\(identifier)'."
        case let .resolutionRetry(identifier):
            return "Remote configuration changed while resolving checkpoint '\(identifier)'; resolving it again."
        case let .ruleSkipped(reason):
            return "Skipping malformed checkpoint rule: \(reason)."
        case let .unknownCheckpoint(identifier):
            return "Checkpoint '\(identifier)' is not configured in the dashboard."
        case let .workflowRuleSkipped(workflowID, reason):
            return "Skipping checkpoint rule for workflow '\(workflowID)': \(reason)."
        }
    }

    var category: String { return "checkpoints" }

}
