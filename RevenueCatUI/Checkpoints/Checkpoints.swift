//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Checkpoints.swift
//
//  Created by Rick van der Linden.
//

import Foundation
@_spi(Internal) import RevenueCat

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
protocol CheckpointListener: AnyObject {
    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit)
    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved)
    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent)
    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted)
    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError)
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension CheckpointListener {
    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit) {}
    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved) {}
    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent) {}
    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted) {}
    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError) {}
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct CheckpointContext {
    let identifier: String
    let traceID: String
    let customVariables: [String: CustomVariableValue]
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum CheckpointListenerEvent {
    struct FlowEvent {

        let checkpoint: CheckpointContext
        let type: EventType
        let timestamp: Date
        let timestampMilliseconds: UInt64
        let flowIdentifier: String?
        let stepIdentifier: String?
        let stepType: String?
        private let source: RevenueCatUI.FlowEvent

        init?(checkpoint: CheckpointContext, source: RevenueCatUI.FlowEvent) {
            guard let type = source.property(for: RevenueCatUI.FlowEvent.Keys.eventType),
                  let timestamp = source.property(for: RevenueCatUI.FlowEvent.Keys.timestamp) else {
                return nil
            }
            self.checkpoint = checkpoint
            self.type = EventType(rawValue: type)
            self.timestampMilliseconds = timestamp
            self.timestamp = Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
            self.flowIdentifier = source.property(for: RevenueCatUI.FlowEvent.Keys.flowId)
            self.stepIdentifier = source.property(for: RevenueCatUI.FlowEvent.Keys.stepId)
            self.stepType = source.property(for: RevenueCatUI.FlowEvent.Keys.stepType)
            self.source = source
        }

        func property<Value>(for key: RevenueCatUI.FlowEvent.Key<Value>) -> Value? {
            guard key.name != RevenueCatUI.FlowEvent.Keys.traceId.name else { return nil }
            return self.source.property(for: key)
        }

        // swiftlint:disable:next nesting
        struct EventType: RawRepresentable, Hashable, Sendable {

            let rawValue: String
            static let flowStepStarted = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowStepStarted)
            static let flowStepCompleted = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowStepCompleted)
            static let flowClose = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowClose)

        }

    }

    struct CheckpointCompleted {
        let checkpoint: CheckpointContext
        let result: CheckpointResult
    }

    struct CheckpointError {
        let checkpoint: CheckpointContext
        let error: any Error
        let failureKind: CheckpointFailureKind
    }

    struct CheckpointHit {
        let checkpoint: CheckpointContext
    }

    struct CheckpointResolved {
        let checkpoint: CheckpointContext
        let outcome: Outcome

        // The outcome belongs to the resolved event in the listener API.
        // swiftlint:disable:next nesting
        struct Outcome: RawRepresentable, Hashable, Sendable {
            let rawValue: String
            static let matchedFlow = Self(rawValue: "matched_flow")
            static let matchedOffering = Self(rawValue: "matched_offering")
            static let matchedAd = Self(rawValue: "matched_ad")
            static let noMatch = Self(rawValue: "no_match")
            static let unknownCheckpoint = Self(rawValue: "unknown_checkpoint")
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension CustomVariableValue {

    var coreCheckpointValue: RevenueCat.CheckpointValue {
        return self.map(
            string: { .string($0) },
            number: { .double($0) },
            boolean: { .boolean($0) }
        )
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointInvocation {

    let context: CheckpointContext
    let params: CheckpointCallParams
    private(set) var listener: CheckpointListener?
    private(set) var hasEnded = false
    private var onEnd: (@MainActor () -> Void)?

    nonisolated init(identifier: String, params: CheckpointCallParams) {
        self.context = .init(identifier: identifier, traceID: params.traceID, customVariables: params.customVariables)
        self.params = params
    }

    convenience init(
        identifier: String,
        params: CheckpointCallParams,
        listener: CheckpointListener?,
        onEnd: (@MainActor () -> Void)?
    ) {
        self.init(identifier: identifier, params: params)
        self.listener = listener
        self.onEnd = onEnd
    }

    func end() {
        guard !self.hasEnded else { return }
        self.hasEnded = true
        self.listener = nil
        let onEnd = self.onEnd
        self.onEnd = nil
        onEnd?()
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointCallParams: @unchecked Sendable {

    // These parameters are created at the checkpoint entry point, before validation.
    let traceID = UUID().uuidString
    let customVariables: [String: CustomVariableValue]
    let localPaywallPresentationHandler: PaywallPresentationHandler?
    let presentationMode: FlowPresentationMode
    let localErrorPresentationHandler: ErrorPresentationHandler?
    let localErrorDialogFactory: ErrorDialogFactory?
    let presentationContext: PresentationContext?

    init(
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        presentationContext: PresentationContext?
    ) {
        self.customVariables = RevenueCat.CustomVariableKeyValidator.validateAndFilter(customVariables)
        self.presentationMode = presentationMode.resolved
        self.localPaywallPresentationHandler = paywallPresenter
        self.localErrorPresentationHandler = errorPresenter
        self.localErrorDialogFactory = errorDialogFactory
        self.presentationContext = presentationContext
    }

    var coreParams: RevenueCat.CheckpointParams {
        return .init(customVariables: self.customVariables.mapValues(\.coreCheckpointValue))
    }

}
