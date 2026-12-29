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

/// Receives events from checkpoint invocations on the main actor.
@_spi(Experimental)
@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public protocol CheckpointListener: AnyObject {

    /// Called when the SDK starts handling a checkpoint invocation.
    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit)
    /// Called when evaluation produces an outcome.
    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved)
    /// Called for lifecycle and interaction events from SDK-owned Flows.
    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent)
    /// Called with the checkpoint result before the passed callback.
    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted)
    /// Called when the SDK reports an error for the invocation.
    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError)

}

/// By default, each callback does nothing. Implement the callbacks you need.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public extension CheckpointListener {

    // The corresponding protocol requirements document each callback.
    // swiftlint:disable missing_docs
    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit) {}
    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved) {}
    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent) {}
    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted) {}
    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError) {}
    // swiftlint:enable missing_docs

}

/// The original invocation details shared by every event from a checkpoint.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct CheckpointContext: Sendable {

    /// The identifier supplied to the checkpoint call.
    public let identifier: String
    /// The SDK trace ID for this invocation.
    public let traceID: String
    /// The validated custom variables supplied to the checkpoint call.
    public let customVariables: [String: CustomVariableValue]

}

/// Event payloads delivered to a checkpoint listener.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public struct CheckpointListenerEvent {

    private init() {}

    /// A lifecycle or interaction event from an SDK-owned Flow.
    public struct FlowEvent {

        /// The checkpoint invocation that produced this event.
        public let checkpoint: CheckpointContext
        /// The event type reported by the presentation.
        public let type: EventType
        /// The subject of a recognized event.
        public let scope: Scope?
        /// The time recorded by the source event.
        public let timestamp: Date
        /// The source Flow identifier, when available.
        public let flowIdentifier: String?
        /// The source step identifier, when available.
        public let stepIdentifier: String?
        /// The source step type, when available.
        public let stepType: String?

        let timestampMilliseconds: UInt64
        private let source: RevenueCatUI.FlowEvent

        init?(checkpoint: CheckpointContext, source: RevenueCatUI.FlowEvent) {
            guard let sourceType = source.property(for: RevenueCatUI.FlowEvent.Keys.eventType),
                  sourceType != RevenueCatUI.FlowEvent.EventTypes.paywallImpression,
                  let timestamp = source.property(for: RevenueCatUI.FlowEvent.Keys.timestamp) else {
                return nil
            }
            self.checkpoint = checkpoint
            let isPaywallClose = sourceType == RevenueCatUI.FlowEvent.EventTypes.paywallClose
            let type = isPaywallClose ? EventType.flowClosed : EventType(rawValue: sourceType)
            self.type = type
            self.timestampMilliseconds = timestamp
            self.timestamp = Date(timeIntervalSince1970: TimeInterval(timestamp) / 1000)
            let flowIdentifier = source.property(for: RevenueCatUI.FlowEvent.Keys.flowId)
            self.flowIdentifier = flowIdentifier
            self.scope = isPaywallClose ? .paywall : type.scope(flowIdentifier: flowIdentifier)
            self.stepIdentifier = source.property(for: RevenueCatUI.FlowEvent.Keys.stepId)
            self.stepType = source.property(for: RevenueCatUI.FlowEvent.Keys.stepType)
            self.source = source
        }

        /// Returns source metadata when available. The invocation trace ID is on ``checkpoint``.
        public func property<Value>(for key: RevenueCatUI.FlowEvent.Key<Value>) -> Value? {
            guard key.name != RevenueCatUI.FlowEvent.Keys.traceId.name else { return nil }
            return self.source.property(for: key)
        }

        // swiftlint:disable nesting
        /// The subject of a lifecycle event.
        public struct Scope: Hashable, Sendable {

            private let name: String

            /// The event applies to the Flow or one of its steps.
            public static let flow = Self(name: "flow")
            /// The event applies to a paywall session.
            public static let paywall = Self(name: "paywall")

        }

        /// The event name, including names introduced in future SDK versions.
        public struct EventType: RawRepresentable, Hashable, Sendable {

            /// The event or outcome name.
            public let rawValue: String

            /// Creates a value from its underlying name.
            public init(rawValue: String) {
                self.rawValue = rawValue
            }

            /// A Flow step started.
            public static let flowStepStarted = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowStepStarted)
            /// A Flow step completed.
            public static let flowStepCompleted = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowStepCompleted)
            /// A Flow or paywall session closed. See the event's scope.
            public static let flowClosed = Self(rawValue: RevenueCatUI.FlowEvent.EventTypes.flowClose)
            /// The user interacted with a control. The event's scope is ``Scope/paywall`` outside a Flow.
            public static let flowComponentInteracted = Self(
                rawValue: RevenueCatUI.FlowEvent.EventTypes.flowComponentInteracted
            )

            fileprivate func scope(flowIdentifier: String?) -> Scope? {
                switch self {
                case .flowStepStarted, .flowStepCompleted, .flowClosed: return .flow
                case .flowComponentInteracted: return flowIdentifier == nil ? .paywall : .flow
                default: return nil
                }
            }

        }
        // swiftlint:enable nesting

    }

    /// The invocation produced a checkpoint result.
    public struct CheckpointCompleted {

        /// The checkpoint invocation that produced this event.
        public let checkpoint: CheckpointContext
        /// The result delivered to the checkpoint’s passed callback.
        public let result: CheckpointResult

    }

    /// The invocation reported a checkpoint error.
    public struct CheckpointError {

        /// The checkpoint invocation that produced this event.
        public let checkpoint: CheckpointContext
        /// The error reported by the SDK.
        public let error: any Error
        /// The category of the error.
        public let failureKind: CheckpointFailureKind

    }

    /// The SDK received a checkpoint invocation.
    public struct CheckpointHit {

        /// The checkpoint invocation that produced this event.
        public let checkpoint: CheckpointContext

    }

    /// The invocation produced an evaluation outcome.
    public struct CheckpointResolved {

        /// The checkpoint invocation that produced this event.
        public let checkpoint: CheckpointContext
        /// The result of checkpoint evaluation.
        public let outcome: Outcome

        // swiftlint:disable nesting
        /// The decision produced by checkpoint evaluation.
        public struct Outcome: RawRepresentable, Hashable, Sendable {

            /// The event or outcome name.
            public let rawValue: String

            /// Creates a value from its underlying name.
            public init(rawValue: String) {
                self.rawValue = rawValue
            }

            /// The checkpoint selected a Flow.
            public static let matchedFlow = Self(rawValue: "matched_flow")
            /// The checkpoint selected an offering.
            public static let matchedOffering = Self(rawValue: "matched_offering")
            /// The checkpoint selected an ad.
            public static let matchedAd = Self(rawValue: "matched_ad")
            /// Evaluation completed without a match.
            public static let noMatch = Self(rawValue: "no_match")
            /// The checkpoint identifier was absent from the configuration.
            public static let unknownCheckpoint = Self(rawValue: "unknown_checkpoint")

        }
        // swiftlint:enable nesting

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
    let normalizedIdentifier: String
    let params: CheckpointCallParams
    private(set) var listener: CheckpointListener?
    private(set) var hasEnded = false
    private var onEnd: (@MainActor () -> Void)?

    nonisolated init(identifier: String, params: CheckpointCallParams) {
        self.context = .init(identifier: identifier, traceID: params.traceID, customVariables: params.customVariables)
        self.normalizedIdentifier = CheckpointIdentifierValidator.normalize(identifier)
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
    let checkpointType: CheckpointType
    let triggerDate: Date?
    private let expectedAppUserID: String?

    convenience init(
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        presentationContext: PresentationContext?,
        checkpointType: CheckpointType = .custom
    ) {
        self.init(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorPresenter: errorPresenter,
            errorDialogFactory: errorDialogFactory,
            presentationContext: presentationContext,
            checkpointType: checkpointType,
            triggerDate: nil,
            expectedAppUserID: nil
        )
    }

    convenience init(standardCheckpointAt date: Date, presentationContext: PresentationContext?, appUserID: String) {
        self.init(
            customVariables: [:],
            presentationMode: .default,
            paywallPresenter: nil,
            errorPresenter: nil,
            errorDialogFactory: nil,
            presentationContext: presentationContext,
            checkpointType: .standard,
            triggerDate: date,
            expectedAppUserID: appUserID
        )
    }

    private init(
        customVariables: [String: CustomVariableValue],
        presentationMode: FlowPresentationMode,
        paywallPresenter: PaywallPresentationHandler?,
        errorPresenter: ErrorPresentationHandler?,
        errorDialogFactory: ErrorDialogFactory?,
        presentationContext: PresentationContext?,
        checkpointType: CheckpointType,
        triggerDate: Date?,
        expectedAppUserID: String?
    ) {
        self.customVariables = RevenueCat.CustomVariableKeyValidator.validateAndFilter(customVariables)
        self.presentationMode = presentationMode.resolved
        self.localPaywallPresentationHandler = paywallPresenter
        self.localErrorPresentationHandler = errorPresenter
        self.localErrorDialogFactory = errorDialogFactory
        self.presentationContext = presentationContext
        self.checkpointType = checkpointType
        self.triggerDate = triggerDate
        self.expectedAppUserID = expectedAppUserID
    }

    var coreParams: RevenueCat.CheckpointParams {
        return .init(
            customVariables: self.customVariables.mapValues(\.coreCheckpointValue),
            checkpointType: self.checkpointType,
            triggerDate: self.triggerDate,
            expectedAppUserID: self.expectedAppUserID
        )
    }

}
