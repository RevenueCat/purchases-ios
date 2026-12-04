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

    typealias CustomerInfoSynchronizer = @MainActor () async throws -> CustomerInfo
    typealias CustomerInfoProvider = @MainActor () async throws -> CustomerInfo
    typealias CachedCustomerInfoProvider = @MainActor () -> CustomerInfo?
    typealias PreferredUILocaleProvider = @MainActor () -> String?
    typealias ProductEntitlementMappingProvider = @MainActor () -> [String: [String]]?

    private let resolveCheckpoint: (String, CheckpointCallParams) async throws -> CheckpointResolution
    private let customerInfoProvider: CustomerInfoProvider
    private let cachedCustomerInfoProvider: CachedCustomerInfoProvider
    private let preferredUILocaleProvider: PreferredUILocaleProvider
    private let checkpointPresenter: CheckpointPresenterType
    private let errorPresentationQueue = ErrorPresentationQueue()
    var paywallPresenter: PaywallPresenter?
    var errorPresenter: ErrorPresenter?
    var adPresenter: AdPresenter?
    private var listeners: [CheckpointListener] = []

    init(
        resolveCheckpoint: @escaping (String, CheckpointCallParams) async throws -> CheckpointResolution,
        customerInfoProvider: @escaping CustomerInfoProvider,
        checkpointPresenter: CheckpointPresenterType? = nil,
        cachedCustomerInfoProvider: @escaping CachedCustomerInfoProvider = { nil },
        preferredUILocaleProvider: @escaping PreferredUILocaleProvider = { nil },
        customerInfoSynchronizer: @escaping CustomerInfoSynchronizer = { throw CancellationError() },
        productEntitlementMappingProvider: @escaping ProductEntitlementMappingProvider = { nil }
    ) {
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
        return try await self.executeCheckpointWithContext(identifier: identifier, params: params).outcome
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

    private func executeCheckpointWithContext(
        identifier: String,
        params: CheckpointCallParams
    ) async throws -> CheckpointExecutionResult {
        let globalPaywallPresenter = self.paywallPresenter
        let identifier = identifier.lowercased()

        guard CheckpointIdentifierValidator.isValid(identifier) else {
            Logger.error(CheckpointIdentifierValidator.invalidIdentifierLogMessage(identifier))
            return .init(outcome: .nothingPresented)
        }

        let resolution = try await self.resolveCheckpoint(identifier, params)
        let customerInfoBefore = try await self.customerInfoBefore(identifier: identifier)
        return try await self.executeCheckpoint(
            resolution: resolution,
            customerInfoBefore: customerInfoBefore,
            globalPaywallPresenter: globalPaywallPresenter,
            invocation: .init(identifier: identifier, params: params),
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
                onFlowEvent: observedInvocation.map { self.flowEventHandler(for: $0) }
            )
        case let .matchedOffering(offering, _):
            return .init(
                outcome: try await self.checkpointPresenter.presentOffering(
                    params: .init(
                        checkpointIdentifier: identifier,
                        customVariables: params.customVariables,
                        presentationMode: params.presentationMode,
                        offering: offering,
                        errorPresentationHandler: errorPresentationHandler,
                        presentationContext: params.presentationContext,
                        onFlowEvent: observedInvocation.map { self.flowEventHandler(for: $0) }
                    ),
                    globalPaywallPresenter: globalPaywallPresenter,
                    localPaywallPresentationHandler: params.localPaywallPresentationHandler
                ),
                availableProducts: offering.availablePackages.map(\.storeProduct)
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

    private func presentWorkflow(
        _ workflow: ResolvedCheckpointWorkflow,
        invocation: CheckpointInvocation,
        customerInfoBefore: CustomerInfo,
        errorPresentationHandler: @escaping ErrorPresentationHandler,
        onFlowEvent: (@MainActor (FlowEvent) -> Void)?
    ) async throws -> CheckpointExecutionResult {
        let params = invocation.params
        let presentation = WorkflowPresentationRequest(
            checkpointIdentifier: invocation.context.identifier.lowercased(),
            workflow: workflow,
            customVariables: params.customVariables,
            presentationMode: params.presentationMode,
            initialActiveEntitlementIdentifiers: customerInfoBefore.activeEntitlementIdentifiers,
            errorPresentationHandler: errorPresentationHandler,
            presentationContext: params.presentationContext,
            onFlowEvent: onFlowEvent
        )
        return .init(
            outcome: try await self.checkpointPresenter.presentWorkflow(presentation),
            availableProducts: workflow.presentedOfferings.flatMap(\.availablePackages).map(\.storeProduct)
        )
    }

    private func checkpointOutcome(_ invocation: CheckpointInvocation) async -> CheckpointOutcome {
        let identifier = invocation.context.identifier.lowercased()
        let params = invocation.params
        let globalPaywallPresenter = self.paywallPresenter

        guard CheckpointIdentifierValidator.isValid(identifier) else {
            Logger.error(CheckpointIdentifierValidator.invalidIdentifierLogMessage(identifier))
            return .failed(CheckpointError.invalidIdentifier(identifier))
        }

        let resolution: CheckpointResolution
        do {
            resolution = try await self.resolveCheckpoint(identifier, params)
        } catch {
            return .failed(error)
        }

        self.notifyResolution(resolution, invocation: invocation)

        let customerInfoBefore: CustomerInfo
        do {
            customerInfoBefore = try await self.customerInfoBefore(identifier: identifier)
        } catch {
            return .failed(error)
        }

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
        kind: CheckpointFailureKind
    ) async {
        let identifier = invocation.context.identifier.lowercased()
        let params = invocation.params
        let errorPresentationHandler = self.errorPresentationHandler(for: params, invocation: invocation)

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
