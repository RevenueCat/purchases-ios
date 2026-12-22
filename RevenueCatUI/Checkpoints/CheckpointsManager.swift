//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointsManager.swift
//
//  Created by Rick van der Linden.
//

// swiftlint:disable file_length

import Foundation
@_spi(Internal) import RevenueCat

/// Orchestrates checkpoint resolution and workflow execution.
@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointsManager {

    typealias AppUserIDProvider = @MainActor () -> String?
    typealias CustomerInfoSynchronizer = @MainActor () async throws -> CustomerInfo
    typealias CustomerInfoProvider = @MainActor () async throws -> CustomerInfo
    typealias CachedCustomerInfoProvider = @MainActor () -> CustomerInfo?
    typealias PreferredUILocaleProvider = @MainActor () -> String?
    typealias ProductEntitlementMappingProvider = @MainActor () -> [String: [String]]?

    private let appUserIDProvider: AppUserIDProvider
    private let resolveCheckpoint: (String, CheckpointCallParams) async throws -> CheckpointResolution
    private let customerInfoProvider: CustomerInfoProvider
    private let cachedCustomerInfoProvider: CachedCustomerInfoProvider
    private let preferredUILocaleProvider: PreferredUILocaleProvider
    private let checkpointPresenter: CheckpointPresenterType
    private let errorPresentationQueue = ErrorPresentationQueue()
    private var presentationGeneration: UInt64 = 0
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private var standardCheckpointCoordinator: StandardCheckpointCoordinator?
    #endif

    var paywallPresenter: PaywallPresenter?
    var errorPresenter: ErrorPresenter?
    var adPresenter: AdPresenter?
    private var listeners: [CheckpointListener] = []

    init(
        appUserIDProvider: @escaping AppUserIDProvider,
        resolveCheckpoint: @escaping (String, CheckpointCallParams) async throws -> CheckpointResolution,
        customerInfoProvider: @escaping CustomerInfoProvider,
        checkpointPresenter: CheckpointPresenterType? = nil,
        cachedCustomerInfoProvider: @escaping CachedCustomerInfoProvider = { nil },
        preferredUILocaleProvider: @escaping PreferredUILocaleProvider = { nil },
        customerInfoSynchronizer: @escaping CustomerInfoSynchronizer = { throw CancellationError() },
        productEntitlementMappingProvider: @escaping ProductEntitlementMappingProvider = { nil }
    ) {
        self.appUserIDProvider = appUserIDProvider
        self.resolveCheckpoint = resolveCheckpoint
        self.customerInfoProvider = customerInfoProvider
        self.cachedCustomerInfoProvider = cachedCustomerInfoProvider
        self.preferredUILocaleProvider = preferredUILocaleProvider
        self.checkpointPresenter = checkpointPresenter ?? CheckpointPresenter(
            workflowPresenter: WorkflowPresenter(productEntitlementMappingProvider: productEntitlementMappingProvider),
            cachedCustomerInfoProvider: cachedCustomerInfoProvider,
            customerInfoSynchronizer: customerInfoSynchronizer,
            productEntitlementMappingProvider: productEntitlementMappingProvider
        )
    }

    func setPaywallPresenter(_ presenter: PaywallPresenter?) {
        self.paywallPresenter = presenter
    }

    func setErrorPresenter(_ presenter: ErrorPresenter?) {
        self.errorPresenter = presenter
    }

    func setAdPresenter(_ presenter: AdPresenter?) {
        self.adPresenter = presenter
    }

    func addCheckpointListener(_ listener: CheckpointListener) {
        guard !self.listeners.contains(where: { $0 === listener }) else { return }
        self.listeners.append(listener)
    }

    func removeCheckpointListener(_ listener: CheckpointListener) {
        self.listeners.removeAll { $0 === listener }
    }

    func executeCheckpoint(
        identifier: String,
        params: CheckpointCallParams
    ) async throws -> CheckpointPresentationOutcome {
        return try await self.executeCheckpointWithContext(.init(identifier: identifier, params: params)).outcome
    }

    func checkpointForCallback(_ invocation: CheckpointInvocation) async -> CheckpointCallbackResult {
        self.notifyListeners(local: invocation.listener) {
            $0.onCheckpointHit(.init(checkpoint: invocation.context))
        }

        switch await self.checkpointOutcome(invocation) {
        case let .completed(result):
            self.notifyCompleted(result, invocation: invocation)
            return .completed(result)
        case .suppressed:
            return .suppressed
        case let .failed(error):
            await self.presentCheckpointError(
                error,
                invocation: invocation,
                kind: .flowCouldNotBeShown
            )
            return .suppressed
        case let .synchronizationFailed(error, fallback):
            await self.presentCheckpointError(
                error,
                invocation: invocation,
                kind: .flowResultSyncFailed
            )
            self.notifyCompleted(fallback, invocation: invocation)
            return .completed(fallback)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManager {

    private func resolveInvocation(_ invocation: CheckpointInvocation) async throws -> CheckpointResolution {
        return try await self.resolveCheckpoint(invocation.context.identifier.lowercased(), invocation.params)
    }

    private func executeCheckpointWithContext(
        _ invocation: CheckpointInvocation,
        canPresent: () -> Bool = { true }
    ) async throws -> CheckpointExecutionResult {
        let globalPaywallPresenter = self.paywallPresenter
        let identifier = invocation.context.identifier.lowercased()

        guard invocation.params.checkpointType == .standard || CheckpointIdentifierValidator.isValid(identifier) else {
            Logger.error(CheckpointIdentifierValidator.invalidIdentifierLogMessage(identifier))
            return .init(outcome: .nothingPresented)
        }

        let resolved = try await self.resolveForPresentation(invocation, skipsCustomerInfoForNoAction: true)
        guard let (resolution, customerInfoBefore) = resolved else { return .init(outcome: .nothingPresented) }
        try Task.checkCancellation()
        guard canPresent() else { return .init(outcome: .nothingPresented) }
        return try await self.executeCheckpoint(
            resolution: resolution,
            customerInfoBefore: customerInfoBefore,
            globalPaywallPresenter: globalPaywallPresenter,
            invocation: invocation,
            reportsLifecycleEvents: false
        )
    }

    private func executeCheckpoint(
        resolution: CheckpointResolution,
        customerInfoBefore: CustomerInfo,
        globalPaywallPresenter: PaywallPresenter?,
        invocation: CheckpointInvocation,
        reportsLifecycleEvents: Bool
    ) async throws -> CheckpointExecutionResult {
        let identifier = invocation.context.identifier.lowercased()
        let params = invocation.params
        let observedInvocation = reportsLifecycleEvents ? invocation : nil
        let errorPresentationHandler = self.errorPresentationHandler(for: params, invocation: observedInvocation)

        switch resolution {
        case let .matchedWorkflow(workflow):
            return try await self.presentWorkflow(
                workflow,
                invocation: invocation,
                customerInfoBefore: customerInfoBefore,
                errorPresentationHandler: errorPresentationHandler,
                observedInvocation: observedInvocation
            )
        case let .matchedOffering(offering, _, onPresented):
            return try await self.presentOffering(
                offering,
                onPresented: onPresented,
                invocation: invocation,
                globalPaywallPresenter: globalPaywallPresenter,
                observedInvocation: observedInvocation
            )
        case let .matchedAd(adStep):
            guard let adPresenter = self.adPresenter else {
                Logger.warning(Strings.checkpoint_ad_step_without_ad_presenter(checkpointIdentifier: identifier))
                return .init(outcome: .nothingPresented)
            }
            let request = AdPresentationRequest(
                params: .init(
                    checkpointIdentifier: identifier,
                    adIdentifier: adStep.adIdentifier,
                    mediator: adStep.mediator,
                    adFormat: adStep.adFormat,
                    rewardVerificationEnabled: adStep.rewardVerificationEnabled,
                    presentationContext: params.presentationContext
                ),
                customVariables: params.customVariables,
                errorPresentationHandler: errorPresentationHandler
            )
            return .init(outcome: try await self.checkpointPresenter.presentAd(request, adPresenter: adPresenter))
        case .noAction: return .init(outcome: .nothingPresented)
        }
    }

    private func checkpointOutcome(_ invocation: CheckpointInvocation) async -> CheckpointOutcome {
        let identifier = invocation.context.identifier.lowercased()
        let globalPaywallPresenter = self.paywallPresenter

        guard CheckpointIdentifierValidator.isValid(identifier) else {
            Logger.error(CheckpointIdentifierValidator.invalidIdentifierLogMessage(identifier))
            return .failed(CheckpointError.invalidIdentifier(identifier))
        }

        let resolved: (CheckpointResolution, CustomerInfo)?
        do {
            resolved = try await self.resolveForPresentation(invocation, reportsResolution: true)
        } catch CheckpointError.operationAlreadyInProgress {
            return .suppressed
        } catch {
            return .failed(error)
        }

        guard let (resolution, customerInfoBefore) = resolved else { return .suppressed }
        switch resolution {
        case .noAction(.configurationUnavailable):
            return .failed(CheckpointError.configurationUnavailable)
        case .noAction(.unknownCheckpoint), .noAction(.noMatch):
            return .completed(CheckpointResult(flow: nil, customer: customerInfoBefore))
        case .matchedWorkflow, .matchedOffering, .matchedAd:
            return await self.presentedOutcome(
                resolution: resolution,
                customerInfoBefore: customerInfoBefore,
                globalPaywallPresenter: globalPaywallPresenter,
                invocation: invocation
            )
        }
    }

    private func presentedOutcome(
        resolution: CheckpointResolution,
        customerInfoBefore: CustomerInfo,
        globalPaywallPresenter: PaywallPresenter?,
        invocation: CheckpointInvocation
    ) async -> CheckpointOutcome {
        do {
            let execution = try await self.executeCheckpoint(
                resolution: resolution,
                customerInfoBefore: customerInfoBefore,
                globalPaywallPresenter: globalPaywallPresenter,
                invocation: invocation,
                reportsLifecycleEvents: true
            )
            switch execution.outcome {
            case let .completed(customerInfo):
                return .completed(self.checkpointResult(
                    customerInfo: customerInfo,
                    customerInfoBefore: customerInfoBefore,
                    availableProducts: execution.availableProducts
                ))
            case let .synchronizationFailed(error):
                return .synchronizationFailed(error, fallback: self.checkpointResult(
                    customerInfo: nil,
                    customerInfoBefore: customerInfoBefore,
                    availableProducts: execution.availableProducts
                ))
            case .backedOut, .failed, .nothingPresented:
                return .suppressed
            }
        } catch CheckpointError.operationAlreadyInProgress,
                CheckpointError.presentationContextUnavailable {
            return .suppressed
        } catch {
            return .failed(error)
        }
    }

    /// Counts the presentation on the event analytics counts as presented, then forwards the event to listeners.
    private func flowEventHandler(
        confirming confirm: @escaping @MainActor @Sendable () -> Void,
        notifying invocation: CheckpointInvocation?
    ) -> @MainActor (FlowEvent) -> Void {
        let notify = invocation.map { self.flowEventHandler(for: $0) }
        return { event in
            switch event.property(for: FlowEvent.Keys.eventType) {
            case FlowEvent.EventTypes.paywallImpression, FlowEvent.EventTypes.flowStepStarted:
                confirm()
            default:
                break
            }
            notify?(event)
        }
    }

    private func flowEventHandler(for invocation: CheckpointInvocation) -> @MainActor (FlowEvent) -> Void {
        return { [weak self, weak invocation] source in
            guard let self,
                  let invocation,
                  !invocation.hasEnded,
                  let event = CheckpointListenerEvent.FlowEvent(checkpoint: invocation.context, source: source) else {
                return
            }
            self.notifyListeners(local: invocation.listener) { $0.onFlowEvent(event) }
        }
    }

    private func notifyCompleted(
        _ result: CheckpointResult,
        invocation: CheckpointInvocation
    ) {
        self.notifyListeners(local: invocation.listener) {
            $0.onCheckpointCompleted(.init(checkpoint: invocation.context, result: result))
        }
    }

    private func notifyResolution(
        _ resolution: CheckpointResolution,
        invocation: CheckpointInvocation
    ) {
        let outcome: CheckpointListenerEvent.CheckpointResolved.Outcome?
        switch resolution {
        case .matchedWorkflow: outcome = .matchedFlow
        case .matchedOffering: outcome = .matchedOffering
        case .matchedAd: outcome = .matchedAd
        case .noAction(.noMatch): outcome = .noMatch
        case .noAction(.unknownCheckpoint): outcome = .unknownCheckpoint
        case .noAction(.configurationUnavailable): outcome = nil
        }
        if let outcome {
            self.notifyListeners(local: invocation.listener) {
                $0.onCheckpointResolved(.init(checkpoint: invocation.context, outcome: outcome))
            }
        }
    }

    private func notifyListeners(
        local: CheckpointListener?,
        _ notify: (CheckpointListener) -> Void
    ) {
        let registered = self.listeners
        for listener in registered {
            notify(listener)
        }
        if let local, !registered.contains(where: { $0 === local }) {
            notify(local)
        }
    }

}

// MARK: - Presentation confirmation

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManager {

    func presentWorkflow(
        _ workflow: ResolvedCheckpointWorkflow,
        invocation: CheckpointInvocation,
        customerInfoBefore: CustomerInfo,
        errorPresentationHandler: @escaping ErrorPresentationHandler,
        observedInvocation: CheckpointInvocation?
    ) async throws -> CheckpointExecutionResult {
        let params = invocation.params
        let record: @Sendable () -> Void = { workflow.confirmPresentation() }
        let outcome = try await self.withPresentationConfirmation(record: record) { confirm in
            let presentation = WorkflowPresentationRequest(
                checkpointIdentifier: invocation.context.identifier.lowercased(),
                workflow: workflow,
                customVariables: params.customVariables,
                presentationMode: params.presentationMode,
                initialActiveEntitlementIdentifiers: customerInfoBefore.activeEntitlementIdentifiers,
                errorPresentationHandler: errorPresentationHandler,
                presentationContext: params.presentationContext,
                onFlowEvent: self.flowEventHandler(confirming: confirm, notifying: observedInvocation)
            )
            return try await self.checkpointPresenter.presentWorkflow(presentation)
        }
        return .init(
            outcome: outcome,
            availableProducts: workflow.presentedOfferings.flatMap(\.availablePackages).map(\.storeProduct)
        )
    }

    func resolveForPresentation(
        _ invocation: CheckpointInvocation,
        reportsResolution: Bool = false,
        skipsCustomerInfoForNoAction: Bool = false
    ) async throws -> (CheckpointResolution, CustomerInfo)? {
        let generation = self.presentationGeneration
        let appUserID = self.appUserIDProvider()
        let identifier = invocation.context.identifier.lowercased()
        let resolution = try await self.resolveInvocation(invocation)
        // The resolver reports a user change as unavailable configuration, so drop the hit before it shows an error.
        guard self.isCurrentUser(appUserID, identifier: identifier) else { return nil }
        // Listeners hear about the resolution even when the hit is suppressed afterwards.
        if reportsResolution { self.notifyResolution(resolution, invocation: invocation) }
        if skipsCustomerInfoForNoAction, case .noAction = resolution { return nil }
        let customer = try await self.customerInfoBefore(identifier: identifier)
        guard self.isCurrentUser(appUserID, identifier: identifier) else { return nil }
        switch resolution {
        case .matchedWorkflow, .matchedOffering, .matchedAd:
            // A different hit may have confirmed content and already dismissed while these reads suspended.
            guard generation == self.presentationGeneration else {
                Logger.debug(Strings.checkpoint_suppressed_after_other_presentation(checkpointIdentifier: identifier))
                throw CheckpointError.operationAlreadyInProgress
            }
        case .noAction:
            break
        }
        return (resolution, customer)
    }

    func isCurrentUser(_ appUserID: String?, identifier: String) -> Bool {
        guard appUserID == self.appUserIDProvider() else {
            Logger.debug(Strings.checkpoint_suppressed_after_user_change(checkpointIdentifier: identifier))
            return false
        }
        return true
    }

    func presentOffering(
        _ offering: Offering,
        onPresented: (@Sendable () -> Void)?,
        invocation: CheckpointInvocation,
        globalPaywallPresenter: PaywallPresenter?,
        observedInvocation: CheckpointInvocation?
    ) async throws -> CheckpointExecutionResult {
        let params = invocation.params
        let errorPresentationHandler = self.errorPresentationHandler(for: params, invocation: observedInvocation)
        let outcome = try await self.withPresentationConfirmation(record: onPresented) { confirm in
            try await self.checkpointPresenter.presentOffering(
                params: .init(
                    checkpointIdentifier: invocation.context.identifier.lowercased(),
                    customVariables: params.customVariables,
                    presentationMode: params.presentationMode,
                    offering: offering,
                    errorPresentationHandler: errorPresentationHandler,
                    presentationContext: params.presentationContext,
                    onFlowEvent: self.flowEventHandler(confirming: confirm, notifying: observedInvocation)
                ),
                globalPaywallPresenter: nil,
                localPaywallPresentationHandler: Self.countingHandoff(
                    to: params.localPaywallPresentationHandler, or: globalPaywallPresenter, confirm: confirm
                )
            )
        }
        return .init(outcome: outcome, availableProducts: offering.availablePackages.map(\.storeProduct))
    }

    /// An app presenter may show its own UI, so the offering counts when it is handed over.
    /// The presenter only calls the handler once it holds the presentation slot.
    static func countingHandoff(
        to localHandler: PaywallPresentationHandler?,
        or globalPresenter: PaywallPresenter?,
        confirm: @escaping @MainActor @Sendable () -> Void
    ) -> PaywallPresentationHandler? {
        guard let handler = localHandler ?? globalPresenter.map({ presenter in
            { presenter.present(params: $0, completion: $1) }
        }) else { return nil }
        return { params, completion in
            confirm()
            handler(params, completion)
        }
    }

    func withPresentationConfirmation(
        record: (@Sendable () -> Void)?,
        present: (@escaping @MainActor @Sendable () -> Void) async throws -> CheckpointPresentationOutcome
    ) async throws -> CheckpointPresentationOutcome {
        let confirmation = PendingPresentationConfirmation { [weak self] in
            self?.presentationGeneration += 1
            record?()
        }
        defer { _ = confirmation.take() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await present { confirmation.take()?() }
        } onCancel: {
            _ = confirmation.take()
        }
    }

}

/// Cancellation can race the main-actor appearance callback. Exactly one of them takes the confirmation.
private final class PendingPresentationConfirmation: @unchecked Sendable {

    private let lock = NSLock()
    private var callback: (@MainActor @Sendable () -> Void)?

    init(_ callback: @escaping @MainActor @Sendable () -> Void) {
        self.callback = callback
    }

    func take() -> (@MainActor @Sendable () -> Void)? {
        self.lock.lock()
        defer {
            self.callback = nil
            self.lock.unlock()
        }
        return self.callback
    }

}

// MARK: - Customer information and results

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManager {

    /// The customer's information read once the checkpoint is resolved and before anything is presented: cached
    /// when warm, fetched otherwise, so a run that goes on always has one to deliver and to compare against. It comes
    /// after resolving so the checkpoint hit is tracked either way, and so the resolver's own read has already
    /// warmed the cache for a configured checkpoint.
    private func customerInfoBefore(identifier: String) async throws -> CustomerInfo {
        do {
            return try await self.customerInfoProvider()
        } catch {
            Logger.error(
                "Checkpoint '\(identifier)': the customer's information could not be read: " +
                error.localizedDescription
            )
            throw error
        }
    }

    /// The result of a passed flow. Its customer is the information the flow itself produced (a purchase, a restore
    /// that granted access, or the sync after an app-owned paywall), else the latest cached copy (a restore that
    /// granted nothing new, or a web checkout, refreshed it without being an outcome), else `customerInfoBefore`,
    /// which the cache can only have lost to an identity change meanwhile. Whatever the outcome, what was obtained
    /// is read from that customer against `customerInfoBefore`.
    private func checkpointResult(
        customerInfo: CustomerInfo?,
        customerInfoBefore: CustomerInfo,
        availableProducts: [StoreProduct]
    ) -> CheckpointResult {
        let customer = customerInfo ?? self.cachedCustomerInfoProvider() ?? customerInfoBefore
        let obtainedEntitlements = customer
            .obtainedEntitlements(comparedTo: customerInfoBefore.activeEntitlementIdentifiers)
            .map(ObtainedEntitlement.init)
        let obtainedProducts = customer.obtainedProducts(comparedTo: customerInfoBefore, from: availableProducts)

        return CheckpointResult(
            flow: FlowResult(
                obtainedEntitlements: Set(obtainedEntitlements),
                obtainedProducts: Set(obtainedProducts)
            ),
            customer: customer
        )
    }

}

// MARK: - Error presentation handlers

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension CheckpointsManager {

    func errorPresentationHandler(
        for params: CheckpointCallParams,
        defaultHandler makeDefaultHandler: @escaping () -> ErrorPresentationHandler,
        dialogPresenterFactory: (@MainActor (CheckpointErrorDialog?) -> any ErrorPresenter)?
    ) -> ErrorPresentationHandler {
        if let localHandler = params.localErrorPresentationHandler {
            return { [errorPresentationQueue] params, completion in
                errorPresentationQueue.enqueue(
                    params: params,
                    handler: localHandler,
                    completion: completion
                )
            }
        }

        if let factory = params.localErrorDialogFactory {
            let presentationContext = params.presentationContext
            let makePresenter = dialogPresenterFactory ?? { [preferredUILocaleProvider, presentationContext] dialog in
                DefaultErrorPresenter.makePresenter(
                    for: dialog,
                    presentationContext: presentationContext,
                    preferredUILocaleProvider: preferredUILocaleProvider
                )
            }
            let handler = makeErrorDialogFactoryHandler(factory: factory, makePresenter: makePresenter)
            return { [errorPresentationQueue] params, completion in
                errorPresentationQueue.enqueue(params: params, handler: handler, completion: completion)
            }
        }

        var defaultHandler: ErrorPresentationHandler?
        return { [weak self, errorPresentationQueue] params, completion in
            let handler: ErrorPresentationHandler
            if let globalPresenter = self?.errorPresenter {
                handler = { params, completion in
                    globalPresenter.present(params: params, completion: completion)
                }
            } else {
                let resolvedDefaultHandler = defaultHandler ?? makeDefaultHandler()
                defaultHandler = resolvedDefaultHandler
                handler = resolvedDefaultHandler
            }

            errorPresentationQueue.enqueue(
                params: params,
                handler: handler,
                completion: completion
            )
        }
    }

    private func presentCheckpointError(
        _ error: any Error,
        invocation: CheckpointInvocation,
        kind: CheckpointFailureKind,
        reportsLifecycleEvents: Bool = true
    ) async {
        let identifier = invocation.context.identifier.lowercased()
        let params = invocation.params
        let errorPresentationHandler = self.errorPresentationHandler(
            for: params, invocation: reportsLifecycleEvents ? invocation : nil
        )

        await withCheckedContinuation { continuation in
            errorPresentationHandler(
                .init(
                    checkpointIdentifier: identifier,
                    error: error,
                    customVariables: params.customVariables,
                    kind: kind,
                    presentationContext: params.presentationContext
                ),
                .init { continuation.resume() }
            )
        }
    }

    private func errorPresentationHandler(
        for params: CheckpointCallParams,
        invocation: CheckpointInvocation?
    ) -> ErrorPresentationHandler {
        let handler = self.errorPresentationHandler(
            for: params,
            defaultHandler: { [presentationContext = params.presentationContext] in
                let preferredUILocaleProvider = self.preferredUILocaleProvider
                let presenter = DefaultErrorPresenter(
                    presentationContext: presentationContext,
                    preferredUILocaleProvider: preferredUILocaleProvider
                )
                return { params, completion in
                    presenter.present(params: params, completion: completion)
                }
            },
            dialogPresenterFactory: nil
        )
        guard let invocation else { return handler }
        return { [weak self, weak invocation] errorParams, completion in
            if let invocation, !invocation.hasEnded {
                self?.notifyListeners(local: invocation.listener) {
                    $0.onCheckpointError(.init(
                        checkpoint: invocation.context,
                        error: errorParams.error,
                        failureKind: errorParams.kind
                    ))
                }
            }
            handler(errorParams, completion)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct CheckpointExecutionResult {

    let outcome: CheckpointPresentationOutcome
    let availableProducts: [StoreProduct]

    init(outcome: CheckpointPresentationOutcome, availableProducts: [StoreProduct] = []) {
        self.outcome = outcome
        self.availableProducts = availableProducts
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum CheckpointCallbackResult {
    case completed(CheckpointResult)
    case suppressed
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private enum CheckpointOutcome {
    case completed(CheckpointResult)
    case suppressed
    case failed(any Error)
    /// The flow passed but its sync failed: `fallback` is delivered once the error has been presented.
    case synchronizationFailed(any Error, fallback: CheckpointResult)
}

#if os(iOS) && !targetEnvironment(macCatalyst)
@available(iOS 15.0, *)
extension CheckpointsManager {

    private struct StandardTriggerContext {

        let date: Date
        let appUserID: String
        let presentationContext: PresentationContext?

    }

    func startStandardCheckpoints(
        loadBackgroundDate: @escaping @MainActor () -> Date?,
        saveBackgroundDate: @escaping @MainActor (Date) -> Void,
        canPresentInScene: @escaping @MainActor (PresentationContext) -> Bool = { context in
            StandardCheckpointCoordinator.canPresent(in: context)
        }
    ) {
        guard self.standardCheckpointCoordinator == nil else { return }
        self.standardCheckpointCoordinator = StandardCheckpointCoordinator(
            loadBackgroundDate: loadBackgroundDate,
            saveBackgroundDate: saveBackgroundDate,
            onCheckoutCancelled: { [weak self] cancellation, isPurchasesCurrent in
                await self?.executeCheckoutCancellation(
                    cancellation, isPurchasesCurrent: isPurchasesCurrent, canPresentInScene: canPresentInScene
                )
            },
            onFlowDismissed: { [weak self] dismissal, isPurchasesCurrent in
                await self?.executeStandardCheckpoints(
                    dismissal.checkpointIdentifiers,
                    context: .init(
                        date: dismissal.date,
                        appUserID: dismissal.appUserID,
                        presentationContext: dismissal.presentationContext
                    ),
                    allowsPresentation: dismissal.allowsPresentation,
                    isPurchasesCurrent: isPurchasesCurrent,
                    canPresentInScene: canPresentInScene
                )
            },
            onForeground: { [weak self] foreground, scene in
                let identifiers: [StandardCheckpointIdentifier] = foreground.startsSession
                    ? [.appForegrounded, .appSessionStarted]
                    : [.appForegrounded]
                try? await self?.executeAutomaticCheckpoints(
                    identifiers,
                    makeParams: { appUserID in
                        CheckpointCallParams(
                            standardCheckpointAt: foreground.date, presentationContext: scene, appUserID: appUserID
                        )
                    },
                    canPresent: { canPresentInScene(scene) }
                )
            }
        )
    }

    func checkoutCancelled(
        _ cancellation: StandardCheckpointCoordinator.CheckoutCancellation,
        isPurchasesCurrent: @escaping @MainActor () -> Bool
    ) async {
        await self.standardCheckpointCoordinator?.checkoutCancelled(
            cancellation, isPurchasesCurrent: isPurchasesCurrent
        )
    }

    func flowDismissed(
        _ dismissal: StandardCheckpointCoordinator.FlowDismissal,
        isPurchasesCurrent: @escaping @MainActor () -> Bool
    ) async {
        await self.standardCheckpointCoordinator?.flowDismissed(dismissal, isPurchasesCurrent: isPurchasesCurrent)
    }

    func executeCheckoutCancellation(
        _ cancellation: StandardCheckpointCoordinator.CheckoutCancellation,
        isPurchasesCurrent: @escaping @MainActor () -> Bool,
        canPresentInScene: @escaping @MainActor (PresentationContext) -> Bool
    ) async {
        await self.executeStandardCheckpoints(
            [.checkoutCancelled],
            context: .init(
                date: cancellation.date,
                appUserID: cancellation.appUserID,
                presentationContext: cancellation.presentationContext
            ),
            allowsPresentation: !cancellation.isOriginatingPaywallVisible,
            isPurchasesCurrent: isPurchasesCurrent,
            canPresentInScene: canPresentInScene
        )
    }

    private func executeStandardCheckpoints(
        _ identifiers: [StandardCheckpointIdentifier],
        context: StandardTriggerContext,
        allowsPresentation: Bool,
        isPurchasesCurrent: @escaping @MainActor () -> Bool,
        canPresentInScene: @escaping @MainActor (PresentationContext) -> Bool
    ) async {
        guard isPurchasesCurrent(),
              self.appUserIDProvider() == context.appUserID else { return }
        let presentationContext = context.presentationContext
        // Every eligible trigger records a hit. Presentation also requires a valid originating scene.
        try? await self.executeAutomaticCheckpoints(
            identifiers,
            makeParams: { appUserID in
                CheckpointCallParams(
                    standardCheckpointAt: context.date,
                    presentationContext: presentationContext,
                    appUserID: appUserID
                )
            },
            allowsPresentation: allowsPresentation && presentationContext != nil,
            canPresent: {
                guard isPurchasesCurrent(), let presentationContext else { return false }
                return canPresentInScene(presentationContext)
            }
        )
    }

    func executeAutomaticCheckpoints(
        _ identifiers: [StandardCheckpointIdentifier],
        makeParams: (String) -> CheckpointCallParams,
        allowsPresentation: Bool = true,
        canPresent: @escaping @MainActor () -> Bool
    ) async throws {
        guard let appUserID = self.appUserIDProvider() else { return }
        let generation = self.presentationGeneration
        let selection = AutomaticCheckpointSelection()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (priority, identifier) in identifiers.enumerated() {
                try Task.checkCancellation()
                guard self.appUserIDProvider() == appUserID else { break }
                let invocation = CheckpointInvocation(identifier: identifier.rawValue, params: makeParams(appUserID))
                group.addTask { @MainActor in
                    // Resolution records each hit, even when another match already owns presentation.
                    let resolution = try? await self.resolveInvocation(invocation)
                    guard allowsPresentation,
                          let match = selection.record(
                              priority: priority,
                              invocation: invocation,
                              resolution: resolution
                          ) else { return }
                    try Task.checkCancellation()
                    try await self.presentAutomaticCheckpoint(
                        invocation: match.invocation,
                        resolution: match.resolution,
                        appUserID: appUserID,
                        generation: generation,
                        canPresent: canPresent
                    )
                }
            }
            try await group.waitForAll()
        }
    }

    private func presentAutomaticCheckpoint(
        invocation: CheckpointInvocation,
        resolution: CheckpointResolution,
        appUserID: String,
        generation: UInt64,
        canPresent: @MainActor () -> Bool
    ) async throws {
        guard self.appUserIDProvider() == appUserID else { return }
        let customerInfoBefore = try await self.customerInfoBefore(identifier: invocation.context.identifier)
        try Task.checkCancellation()
        guard self.appUserIDProvider() == appUserID,
              self.presentationGeneration == generation,
              canPresent() else { return }
        let execution = try await self.executeCheckpoint(
            resolution: resolution,
            customerInfoBefore: customerInfoBefore,
            globalPaywallPresenter: self.paywallPresenter,
            invocation: invocation,
            reportsLifecycleEvents: false
        )
        await self.presentAutomaticCheckpointSyncError(
            execution.outcome, invocation: invocation
        )
    }

    private func presentAutomaticCheckpointSyncError(
        _ outcome: CheckpointPresentationOutcome?,
        invocation: CheckpointInvocation
    ) async {
        // A flow that already presented can finish even if the foreground task was cancelled.
        guard case let .synchronizationFailed(error)? = outcome else { return }
        await self.presentCheckpointError(
            error,
            invocation: invocation,
            kind: .flowResultSyncFailed,
            reportsLifecycleEvents: false
        )
    }

}

/// Buffer faster secondary results until all higher priorities have declined.
@available(iOS 15.0, *)
@MainActor
private final class AutomaticCheckpointSelection {

    typealias Match = (invocation: CheckpointInvocation, resolution: CheckpointResolution)

    private var results: [Int: (invocation: CheckpointInvocation, resolution: CheckpointResolution?)] = [:]
    private var nextPriority = 0
    private var selected = false

    func record(
        priority: Int,
        invocation: CheckpointInvocation,
        resolution: CheckpointResolution?
    ) -> Match? {
        guard !self.selected else { return nil }
        self.results[priority] = (invocation, resolution)
        while let result = self.results.removeValue(forKey: self.nextPriority) {
            self.nextPriority += 1
            guard let resolution = result.resolution else { continue }
            if case .noAction = resolution { continue }
            self.selected = true
            return (result.invocation, resolution)
        }
        return nil
    }

}
#endif
