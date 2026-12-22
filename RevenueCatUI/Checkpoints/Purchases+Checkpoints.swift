//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Purchases+Checkpoints.swift
//
//  Created by Rick van der Linden.
//

import Foundation
@_spi(Internal) import RevenueCat

#if os(iOS) && !targetEnvironment(macCatalyst)
import UIKit

@_spi(Experimental)
@available(iOS 15.0, *)
public extension Purchases {

    /// The custom presenter used when a checkpoint selects an offering.
    ///
    /// This presenter is used when the individual
    /// ``checkpoint(_:customVariables:presentationMode:paywallPresenter:errorPresenter:_:)`` call does not provide a
    /// `paywallPresenter` closure. A closure passed to a checkpoint call overrides this presenter for that call. Set
    /// this property to `nil` to use the default paywall presenter.
    @MainActor
    var paywallPresenter: PaywallPresenter? {
        get { return self.checkpointsManager.paywallPresenter }
        set { self.checkpointsManager.setPaywallPresenter(newValue) }
    }

    /// The custom presenter used when the SDK presents a checkpoint error, including failures before a flow is shown.
    ///
    /// This presenter is used when the individual
    /// ``checkpoint(_:customVariables:presentationMode:paywallPresenter:errorPresenter:_:)`` call does not provide an
    /// `errorPresenter` closure. A closure passed to a checkpoint call overrides this presenter for that call. When
    /// neither is set, the SDK handles error presentation by default. A checkpoint call made while another checkpoint
    /// flow owns presentation is ignored without invoking an error presenter.
    @MainActor
    var errorPresenter: ErrorPresenter? {
        get { return self.checkpointsManager.errorPresenter }
        set { self.checkpointsManager.setErrorPresenter(newValue) }
    }

    /// The presenter used when a checkpoint selects an ad step.
    ///
    /// Set this to let an ad mediator adapter register itself so a resolved checkpoint displays an ad
    /// automatically, with no per-checkpoint app code.
    @MainActor
    var adPresenter: AdPresenter? {
        get { return self.checkpointsManager.adPresenter }
        set { self.checkpointsManager.setAdPresenter(newValue) }
    }

    /// Passes a checkpoint and calls `onPassed` when the app can continue past it.
    ///
    /// The callback receives a result with an optional flow result and the customer's information. The flow result is
    /// `nil` when the checkpoint had nothing to present: it is not configured, or no rule matched. A completed flow
    /// reports the entitlements and products obtained while it was presented. The customer's information is always
    /// included: synced with what they obtained when the flow ended with a purchase or restore, the latest known
    /// otherwise. If post-flow synchronization fails, the SDK presents the error before calling back with the latest
    /// known information. The callback is not called if the checkpoint could not be served (this includes the cases
    /// where the customer's information could not be read), if another checkpoint flow already owns presentation, or
    /// if the user backs out.
    /// - Parameters:
    ///   - identifier: The checkpoint identifier configured in the RevenueCat dashboard. It must start with a letter,
    ///     contain only ASCII letters, numbers, underscores, and hyphens, and be no more than 255 characters.
    ///     Identifiers are case-insensitive.
    ///   - customVariables: Values usable in checkpoint targeting rules, feature events, and the presented flow.
    ///   - presentationMode: How the SDK presents a matching workflow or its own paywall. Defaults to a sheet.
    ///   - paywallPresenter: A custom presenter used if this checkpoint selects an offering. This overrides the global
    ///     ``paywallPresenter`` for this call.
    ///   - errorPresenter: A custom presenter used when the SDK presents errors from this checkpoint, including
    ///     failures before a flow is presented. This overrides the global ``errorPresenter`` for this call.
    ///   - onPassed: Called on the main actor when the checkpoint passes.
    func checkpoint(
        _ identifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorPresenter: errorPresenter,
            errorDialogFactory: nil,
            presentationContext: nil
        )
        self.performCheckpoint(.init(identifier: identifier, params: params), onPassed: onPassed)
    }

    /// Starts a checkpoint and signals when its invocation has ended.
    @_spi(Internal)
    @MainActor
    func checkpoint(
        _ identifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        onInvocationEnd: @escaping @MainActor () -> Void,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorDialogFactory: errorDialogFactory,
            presentationContext: nil
        )
        self.performCheckpoint(
            .init(identifier: identifier, params: params, listener: nil, onEnd: onInvocationEnd),
            onPassed: onPassed
        )
    }

    /// Starts a checkpoint with an invocation listener and an internal end callback.
    /// - Parameters:
    ///   - identifier: The checkpoint identifier configured in the RevenueCat dashboard.
    ///   - customVariables: Values usable in checkpoint targeting rules, feature events, and the presented flow.
    ///   - presentationMode: How the SDK presents a matching workflow or its own paywall. Defaults to a sheet.
    ///   - paywallPresenter: A custom presenter used if this checkpoint selects an offering.
    ///   - errorDialogFactory: A factory for checkpoint error dialogs, overriding the global error presenter.
    ///   - listener: A listener for events from this checkpoint invocation.
    ///   - onInvocationEnd: Called on the main actor when the invocation ends, including silent exits.
    ///   - onPassed: Called on the main actor when the checkpoint passes, before `onInvocationEnd`.
    @_spi(Internal)
    @MainActor
    func checkpoint(
        _ identifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        listener: CheckpointListener,
        onInvocationEnd: @escaping @MainActor () -> Void,
        _ onPassed: @escaping @MainActor (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorDialogFactory: errorDialogFactory,
            presentationContext: nil
        )
        self.performCheckpoint(
            .init(identifier: identifier, params: params, listener: listener, onEnd: onInvocationEnd),
            onPassed: onPassed
        )
    }

    /// Passes a checkpoint and presents SDK-owned UI in a specific window scene.
    ///
    /// Use this overload in multi-window applications to keep checkpoint flows, paywalls, and errors in the scene
    /// associated with the interaction that triggered the checkpoint. Custom presenters receive the same scene
    /// through their presentation parameters and continue to own their UI.
    /// - Parameters:
    ///   - identifier: The checkpoint identifier configured in the RevenueCat dashboard.
    ///   - windowScene: The window scene in which SDK-owned checkpoint UI is presented.
    ///   - customVariables: Values usable in checkpoint targeting rules, feature events, and the presented flow.
    ///   - presentationMode: How the SDK presents a matching workflow or its own paywall. Defaults to a sheet.
    ///   - paywallPresenter: A custom presenter used if this checkpoint selects an offering.
    ///   - errorPresenter: A custom presenter used when the SDK presents errors from this checkpoint.
    ///   - onPassed: Called on the main actor when the checkpoint passes.
    func checkpoint(
        _ identifier: String,
        in windowScene: UIWindowScene,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorPresenter: errorPresenter,
            errorDialogFactory: nil,
            presentationContext: .init(scene: windowScene)
        )
        self.performCheckpoint(.init(identifier: identifier, params: params), onPassed: onPassed)
    }

}

/// Internal-only checkpoint entry point that supports a per-call ``ErrorDialogFactory``.
@_spi(Internal)
@available(iOS 15.0, *)
public extension Purchases {

    /// Passes a checkpoint and calls `onPassed` when the app can continue past it.
    ///
    /// Behaves like ``checkpoint(_:customVariables:presentationMode:paywallPresenter:errorPresenter:_:)``, but
    /// takes an `errorDialogFactory` for hybrid bridges. It overrides the global ``errorPresenter`` for this call.
    @MainActor
    func checkpoint(
        _ identifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorDialogFactory: errorDialogFactory,
            presentationContext: nil
        )
        self.performCheckpoint(.init(identifier: identifier, params: params), onPassed: onPassed)
    }

}

@available(iOS 15.0, *)
extension Purchases {

    @MainActor
    func startStandardCheckpoints() {
        guard self.remoteConfigEnabled else { return }
        self.checkpointsManager.startStandardCheckpoints(
            loadBackgroundDate: { [weak self] in self?.lastStandardCheckpointBackgroundDate },
            saveBackgroundDate: { [weak self] in self?.lastStandardCheckpointBackgroundDate = $0 }
        )
    }

    @MainActor
    func checkoutCancelled(_ cancellation: StandardCheckpointCoordinator.CheckoutCancellation) async {
        guard self.isCurrentInstance, self.remoteConfigEnabled else { return }
        self.startStandardCheckpoints()
        await self.checkpointsManager.checkoutCancelled(cancellation) { [weak self] in
            return self?.isCurrentInstance == true
        }
    }

    @MainActor
    func flowDismissed(_ dismissal: StandardCheckpointCoordinator.FlowDismissal) async {
        guard self.isCurrentInstance, self.remoteConfigEnabled else { return }
        self.startStandardCheckpoints()
        await self.checkpointsManager.flowDismissed(dismissal) { [weak self] in
            return self?.isCurrentInstance == true
        }
    }

}

@available(iOS 15.0, *)
private extension Purchases {

    func performCheckpoint(
        _ invocation: CheckpointInvocation,
        onPassed: @escaping @MainActor (CheckpointResult) -> Void
    ) {
        _ = Task<Void, Never> { @MainActor in
            defer { invocation.end() }

            switch await self.checkpointsManager.checkpointForCallback(invocation) {
            case let .completed(result): onPassed(result)
            case .suppressed: break
            }
        }
    }

}

@_spi(Experimental)
@available(iOS 15.0, *)
public extension Purchases {

    /// Observes checkpoint invocations for this instance. The SDK retains the listener until it is removed.
    @MainActor
    func addCheckpointListener(_ listener: CheckpointListener) {
        self.checkpointsManager.addCheckpointListener(listener)
    }

    /// Stops sending checkpoint events to a registered listener.
    @MainActor
    func removeCheckpointListener(_ listener: CheckpointListener) {
        self.checkpointsManager.removeCheckpointListener(listener)
    }

    /// Starts a checkpoint with a listener for this invocation.
    @MainActor
    func checkpoint(
        _ identifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        listener: CheckpointListener,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorPresenter: errorPresenter,
            errorDialogFactory: nil,
            presentationContext: nil
        )
        self.performCheckpoint(
            .init(identifier: identifier, params: params, listener: listener, onEnd: nil),
            onPassed: onPassed
        )
    }

    /// Starts a checkpoint with a listener for this invocation.
    @MainActor
    func checkpoint(
        _ identifier: String,
        in windowScene: UIWindowScene,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        listener: CheckpointListener,
        _ onPassed: @escaping (CheckpointResult) -> Void
    ) {
        let params = CheckpointCallParams(
            customVariables: customVariables,
            presentationMode: presentationMode,
            paywallPresenter: paywallPresenter,
            errorPresenter: errorPresenter,
            errorDialogFactory: nil,
            presentationContext: .init(scene: windowScene)
        )
        self.performCheckpoint(
            .init(identifier: identifier, params: params, listener: listener, onEnd: nil),
            onPassed: onPassed
        )
    }

}

@available(iOS 15.0, *)
private extension Purchases {

    @MainActor
    var checkpointsManager: CheckpointsManager {
        return self.getOrCreateCheckpointsManager {
            self.createCheckpointsManager()
        }
    }

    @MainActor
    func createCheckpointsManager() -> CheckpointsManager {
        return CheckpointsManager(
            appUserIDProvider: { [weak self] in self?.appUserID },
            resolveCheckpoint: { [weak self] identifier, params in
                guard let self else {
                    throw CancellationError()
                }

                return try await self.resolveCheckpoint(
                    identifier: identifier,
                    params: params.coreParams,
                    traceID: params.traceID
                )
            },
            customerInfoProvider: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.customerInfo(fetchPolicy: .cachedOrFetched)
            },
            cachedCustomerInfoProvider: { [weak self] in self?.cachedCustomerInfo },
            preferredUILocaleProvider: { [weak self] in self?.preferredLocaleOverride },
            customerInfoSynchronizer: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await self.syncPurchases()
            },
            productEntitlementMappingProvider: { [weak self] in self?.cachedProductEntitlementMapping }
        )
    }

}

#endif
