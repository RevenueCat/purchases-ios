//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointPresenter.swift
//
//  Created by Rick van der Linden.
//

// swiftlint:disable file_length

import Foundation
@_spi(Internal) import RevenueCat

/// Owns and routes the single active checkpoint presentation.
@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointPresenter: CheckpointPresenterType {

    private let workflowPresenter: WorkflowPresenterType
    private let defaultPaywallPresenter: PaywallPresenter
    private let customerInfoSynchronizer: CheckpointsManager.CustomerInfoSynchronizer
    private let slot = CheckpointPresentationSlot()

    init(
        workflowPresenter: WorkflowPresenterType,
        cachedCustomerInfoProvider: @escaping CheckpointsManager.CachedCustomerInfoProvider = { nil },
        customerInfoSynchronizer: @escaping CheckpointsManager.CustomerInfoSynchronizer = { throw CancellationError() },
        productEntitlementMappingProvider: @escaping CheckpointsManager.ProductEntitlementMappingProvider = { nil }
    ) {
        self.workflowPresenter = workflowPresenter
        self.defaultPaywallPresenter = DefaultPaywallPresenter(
            cachedCustomerInfoProvider: cachedCustomerInfoProvider,
            productEntitlementMappingProvider: productEntitlementMappingProvider
        )
        self.customerInfoSynchronizer = customerInfoSynchronizer
    }

    init(
        workflowPresenter: WorkflowPresenterType,
        defaultPaywallPresenter: PaywallPresenter,
        customerInfoSynchronizer: @escaping CheckpointsManager.CustomerInfoSynchronizer = { throw CancellationError() }
    ) {
        self.workflowPresenter = workflowPresenter
        self.defaultPaywallPresenter = defaultPaywallPresenter
        self.customerInfoSynchronizer = customerInfoSynchronizer
    }

    func presentWorkflow(_ presentation: WorkflowPresentationRequest) async throws -> CheckpointPresentationOutcome {
        try Task.checkCancellation()
        guard let token = self.slot.claim() else {
            throw CheckpointError.operationAlreadyInProgress
        }
        // UIKit reports dismissal before the workflow continuation returns ownership of this slot.
        var dismissalWork: (@MainActor () -> Void)?
        defer {
            self.slot.release(token)
            dismissalWork?()
        }

        var presentation = presentation
        presentation.afterPresentationSlotRelease = { dismissalWork = $0 }
        do {
            return try await self.workflowPresenter.present(presentation)
        } catch CheckpointError.operationAlreadyInProgress {
            throw CheckpointError.operationAlreadyInProgress
        } catch CheckpointError.presentationContextUnavailable {
            throw CheckpointError.presentationContextUnavailable
        } catch {
            await self.presentStartupError(
                error,
                checkpointIdentifier: presentation.checkpointIdentifier,
                customVariables: presentation.customVariables,
                presentationContext: presentation.presentationContext,
                handler: presentation.errorPresentationHandler
            )
            return .failed
        }
    }

    private func presentStartupError(
        _ error: any Error,
        checkpointIdentifier: String,
        customVariables: [String: CustomVariableValue],
        presentationContext: PresentationContext?,
        handler: ErrorPresentationHandler
    ) async {
        await withCheckedContinuation { continuation in
            handler(
                .init(
                    checkpointIdentifier: checkpointIdentifier,
                    error: error,
                    customVariables: customVariables,
                    kind: .flowCouldNotBeShown,
                    presentationContext: presentationContext
                ),
                .init { continuation.resume() }
            )
        }
    }

    func presentOffering(
        params: PaywallPresentationParams,
        globalPaywallPresenter: PaywallPresenter?,
        localPaywallPresentationHandler: PaywallPresentationHandler?
    ) async throws -> CheckpointPresentationOutcome {
        guard let token = self.slot.claim() else {
            throw CheckpointError.operationAlreadyInProgress
        }
        defer { self.slot.release(token) }

        let presentationHandler: PaywallPresentationHandler
        if let localPaywallPresentationHandler {
            presentationHandler = localPaywallPresentationHandler
        } else if let paywallPresenter = globalPaywallPresenter {
            presentationHandler = { params, completion in
                paywallPresenter.present(params: params, completion: completion)
            }
        } else {
            presentationHandler = { [defaultPaywallPresenter] params, completion in
                defaultPaywallPresenter.present(params: params, completion: completion)
            }
        }

        let presentation = OfferingPresentation(
            slot: self.slot,
            token: token,
            customerInfoSynchronizer: self.customerInfoSynchronizer
        )
        var params = params
        params.afterPresentationSlotRelease = { [weak presentation] work in
            guard let presentation else {
                work()
                return
            }
            presentation.scheduleAfterSlotRelease(work)
        }
        return await presentation.present(params: params, presentationHandler: presentationHandler)
    }

    func presentAd(
        _ presentation: AdPresentationRequest,
        adPresenter: AdPresenter
    ) async throws -> CheckpointPresentationOutcome {
        guard let token = self.slot.claim() else {
            throw CheckpointError.operationAlreadyInProgress
        }
        defer { self.slot.release(token) }

        let result = await AdPresentation(slot: self.slot, token: token).present(
            params: presentation.params,
            presenter: adPresenter
        )
        switch result.kind {
        case .shown:
            // A verified reward refreshes the cached customer before the presenter completes, so the result
            // reads the cache like any flow that produced no customer of its own.
            return .completed(customerInfo: nil)
        case .rewardNotEarned:
            return .backedOut
        case let .failed(error):
            await self.presentStartupError(
                error,
                checkpointIdentifier: presentation.params.checkpointIdentifier,
                customVariables: presentation.customVariables,
                presentationContext: presentation.params.presentationContext,
                handler: presentation.errorPresentationHandler
            )
            return .failed
        }
    }

    /// Bridges an ad presenter's completion callback into the checkpoint lifecycle.
    @MainActor
    private final class AdPresentation {

        private let slot: CheckpointPresentationSlot
        private let token: CheckpointPresentationSlot.Token
        private var pendingContinuation: CheckedContinuation<AdPresentationResult, Never>?
        /// Keeps the presenter alive if `Purchases.adPresenter` is replaced mid-presentation.
        private var presenter: AdPresenter?

        init(slot: CheckpointPresentationSlot, token: CheckpointPresentationSlot.Token) {
            self.slot = slot
            self.token = token
        }

        func present(
            params: AdPresentationParams,
            presenter: AdPresenter
        ) async -> AdPresentationResult {
            return await withCheckedContinuation { continuation in
                self.pendingContinuation = continuation
                self.presenter = presenter
                presenter.present(params: params) { result in
                    self.completed(result)
                }
            }
        }

        private func completed(_ result: AdPresentationResult) {
            self.presenter = nil
            guard self.slot.contains(self.token),
                  let continuation = self.takeContinuation() else { return }
            continuation.resume(returning: result)
        }

        private func takeContinuation() -> CheckedContinuation<AdPresentationResult, Never>? {
            defer { self.pendingContinuation = nil }
            return self.pendingContinuation
        }

    }

    /// Bridges a paywall presenter's completion callback into the checkpoint lifecycle.
    @MainActor
    private final class OfferingPresentation {

        private let slot: CheckpointPresentationSlot
        private let token: CheckpointPresentationSlot.Token
        private let customerInfoSynchronizer: CheckpointsManager.CustomerInfoSynchronizer
        private var pendingContinuation: CheckedContinuation<CheckpointPresentationOutcome, Never>?
        private var hasReportedCompletion = false
        private var dismissalWork: (@MainActor () -> Void)?

        init(
            slot: CheckpointPresentationSlot,
            token: CheckpointPresentationSlot.Token,
            customerInfoSynchronizer: @escaping CheckpointsManager.CustomerInfoSynchronizer
        ) {
            self.slot = slot
            self.token = token
            self.customerInfoSynchronizer = customerInfoSynchronizer
        }

        func present(
            params: PaywallPresentationParams,
            presentationHandler: PaywallPresentationHandler
        ) async -> CheckpointPresentationOutcome {
            return await withCheckedContinuation { continuation in
                self.pendingContinuation = continuation
                presentationHandler(params) { [weak self] result in
                    self?.completed(result)
                }
            }
        }

        func scheduleAfterSlotRelease(_ work: @escaping @MainActor () -> Void) {
            if self.slot.contains(self.token) {
                self.dismissalWork = work
            } else {
                work()
            }
        }

        fileprivate func completed(_ result: PaywallPresentationResult) {
            guard self.slot.contains(self.token),
                  !self.hasReportedCompletion,
                  self.pendingContinuation != nil else { return }
            self.hasReportedCompletion = true
            self.slot.release(self.token)
            self.dismissalWork?()
            self.dismissalWork = nil

            if result == .failed {
                self.complete(execution: .failed)
            } else if result == .navigatedBack {
                self.complete(execution: .backedOut)
            } else {
                self.synchronizeCustomerInfo()
            }
        }

        private func synchronizeCustomerInfo() {
            Task { @MainActor [weak self] in
                guard let self else { return }

                do {
                    let customerInfo = try await self.customerInfoSynchronizer()
                    self.complete(execution: .completed(customerInfo: customerInfo))
                } catch {
                    Logger.error(error.localizedDescription)
                    self.complete(execution: .synchronizationFailed(error))
                }
            }
        }

        private func complete(execution: CheckpointPresentationOutcome) {
            guard let continuation = self.takeContinuation() else { return }
            continuation.resume(returning: execution)
        }

        private func takeContinuation() -> CheckedContinuation<CheckpointPresentationOutcome, Never>? {
            defer { self.pendingContinuation = nil }
            return self.pendingContinuation
        }

    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
protocol CheckpointPresenterType: AnyObject {

    func presentWorkflow(_ presentation: WorkflowPresentationRequest) async throws -> CheckpointPresentationOutcome

    func presentOffering(
        params: PaywallPresentationParams,
        globalPaywallPresenter: PaywallPresenter?,
        localPaywallPresentationHandler: PaywallPresentationHandler?
    ) async throws -> CheckpointPresentationOutcome

    func presentAd(
        _ presentation: AdPresentationRequest,
        adPresenter: AdPresenter
    ) async throws -> CheckpointPresentationOutcome

}

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)
import UIKit

@MainActor
@available(iOS 15.0, macOS 12.0, *)
final class DefaultPaywallPresenter: NSObject, PaywallPresenter, PaywallViewControllerDelegate {

    private let cachedCustomerInfoProvider: CheckpointsManager.CachedCustomerInfoProvider
    private let mappingProvider: CheckpointsManager.ProductEntitlementMappingProvider
    private let presentationViewControllerProvider: @MainActor () -> UIViewController?
    private var session: PresentationSession?

    init(
        cachedCustomerInfoProvider: @escaping CheckpointsManager.CachedCustomerInfoProvider = { nil },
        productEntitlementMappingProvider: @escaping CheckpointsManager.ProductEntitlementMappingProvider = { nil },
        presentationViewControllerProvider: @escaping @MainActor () -> UIViewController? = {
            UIApplication.extensionSafeApplication?.currentPresentationViewController
        }
    ) {
        self.cachedCustomerInfoProvider = cachedCustomerInfoProvider
        self.mappingProvider = productEntitlementMappingProvider
        self.presentationViewControllerProvider = presentationViewControllerProvider
    }

    private func finish(_ controller: PaywallViewController) {
        guard let session = self.takeSession() else { return }
        session.completion(Self.presentationResult(
            didPurchaseOrRestoreAccess: session.didPurchaseOrRestoreAccess,
            hasTerminalError: session.hasTerminalError,
            dismissalReason: controller.workflowDismissalReason
        ))
    }

    func presentationResult(dismissalReason: WorkflowDismissalReason) -> PaywallPresentationResult {
        return Self.presentationResult(
            didPurchaseOrRestoreAccess: self.session?.didPurchaseOrRestoreAccess == true,
            hasTerminalError: self.session?.hasTerminalError == true,
            dismissalReason: dismissalReason
        )
    }

    func prepareForPresentation(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion = { _ in },
        presentedViewController: PaywallViewController? = nil
    ) {
        self.session = PresentationSession(
            params: params,
            completion: completion,
            initialActiveEntitlementIdentifiers: self.cachedCustomerInfoProvider()?.activeEntitlementIdentifiers,
            presentedViewController: presentedViewController
        )
    }

    private func presentError(
        _ error: any Error,
        kind: CheckpointFailureKind,
        onCompletion: (@MainActor () -> Void)? = nil
    ) {
        guard let session = self.session,
              let handler = session.params.errorPresentationHandler else { return }
        let presentationID = UUID()
        session.activeErrorPresentationID = presentationID
        handler(
            .init(
                checkpointIdentifier: session.params.checkpointIdentifier,
                error: error,
                customVariables: session.params.customVariables,
                kind: kind,
                presentationContext: session.params.presentationContext
            ),
            .init { [weak self] in
                self?.handleErrorPresentationResult(
                    presentationID: presentationID,
                    onCompletion: onCompletion
                )
            }
        )
    }

    private func handleErrorPresentationResult(
        presentationID: UUID,
        onCompletion: (@MainActor () -> Void)?
    ) {
        guard let session = self.session,
              session.activeErrorPresentationID == presentationID else { return }
        session.activeErrorPresentationID = nil
        onCompletion?()
    }

    private func dismissAfterTerminalError() {
        guard let session = self.session else { return }
        session.hasTerminalError = true
        session.presentedViewController?.continueAfterCheckpointError()
    }

    func handleWorkflowPresentationError(
        _ error: NSError,
        behavior: WorkflowPresentationErrorBehavior
    ) {
        switch behavior {
        case .endFlow:
            self.presentError(
                error,
                kind: .flowCouldNotBeShown,
                onCompletion: { [weak self] in
                    self?.dismissAfterTerminalError()
                }
            )
        case .keepCurrentScreen:
            self.presentError(error, kind: .flowActionFailed)
        }
    }

    private func takeSession() -> PresentationSession? {
        defer { self.session = nil }
        return self.session
    }

    private static func presentationResult(
        didPurchaseOrRestoreAccess: Bool,
        hasTerminalError: Bool,
        dismissalReason: WorkflowDismissalReason
    ) -> PaywallPresentationResult {
        guard !didPurchaseOrRestoreAccess else { return .continued }
        guard !hasTerminalError else { return .failed }
        return dismissalReason == .navigatedBack ? .navigatedBack : .closed
    }

    #if compiler(>=5.9)
    nonisolated func paywallViewController(
        _ controller: PaywallViewController,
        didFinishPurchasingWith customerInfo: CustomerInfo,
        transaction: StoreTransaction?
    ) {
        MainActor.assumeIsolated {
            self.session?.activeErrorPresentationID = nil
            self.session?.didPurchaseOrRestoreAccess = true
        }
    }

    nonisolated func paywallViewController(
        _ controller: PaywallViewController,
        didFinishRestoringWith customerInfo: CustomerInfo
    ) {
        MainActor.assumeIsolated {
            self.didCompleteRestore(controller: controller, customerInfo: customerInfo)
        }
    }

    nonisolated func paywallViewControllerWasDismissed(_ controller: PaywallViewController) {
        MainActor.assumeIsolated { self.finish(controller) }
    }

    nonisolated func paywallViewController(
        _ controller: PaywallViewController,
        didFailPurchasingWith error: NSError
    ) {
        MainActor.assumeIsolated {
            guard !error.isPurchaseCancellation else { return }
            self.presentError(
                error,
                kind: .flowActionFailed
            )
        }
    }

    nonisolated func paywallViewController(
        _ controller: PaywallViewController,
        didFailRestoringWith error: NSError
    ) {
        MainActor.assumeIsolated {
            self.presentError(
                error,
                kind: .flowActionFailed
            )
        }
    }
    #else
    func paywallViewController(
        _ controller: PaywallViewController,
        didFinishPurchasingWith customerInfo: CustomerInfo,
        transaction: StoreTransaction?
    ) {
        self.session?.activeErrorPresentationID = nil
        self.session?.didPurchaseOrRestoreAccess = true
    }

    func paywallViewController(
        _ controller: PaywallViewController,
        didFinishRestoringWith customerInfo: CustomerInfo
    ) {
        self.didCompleteRestore(controller: controller, customerInfo: customerInfo)
    }

    func paywallViewControllerWasDismissed(_ controller: PaywallViewController) {
        self.finish(controller)
    }

    func paywallViewController(
        _ controller: PaywallViewController,
        didFailPurchasingWith error: NSError
    ) {
        guard !error.isPurchaseCancellation else { return }
        self.presentError(
            error,
            kind: .flowActionFailed
        )
    }

    func paywallViewController(
        _ controller: PaywallViewController,
        didFailRestoringWith error: NSError
    ) {
        self.presentError(
            error,
            kind: .flowActionFailed
        )
    }
    #endif

}

@available(iOS 15.0, macOS 12.0, *)
private extension DefaultPaywallPresenter {

    func didCompleteRestore(
        controller: PaywallViewController,
        customerInfo: CustomerInfo
    ) {
        guard let session = self.session,
              let offering = controller.displayedOffering else { return }
        // Read the mapping when restoring so a late cache fill is picked up. Missing mapping leaves the paywall open.
        guard customerInfo.grantsPresentedEntitlement(
            comparedTo: session.initialActiveEntitlementIdentifiers,
            presentedEntitlements: offering.entitlementsGrantedBy(self.mappingProvider())
        ) else { return }

        session.activeErrorPresentationID = nil
        session.didPurchaseOrRestoreAccess = true
        controller.completeAndDismiss()
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, *)
extension DefaultPaywallPresenter {

    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        guard self.session == nil else {
            Self.presentStartupError(
                .operationAlreadyInProgress,
                params: params,
                completion: completion
            )
            return
        }
        let presentationViewController: UIViewController?
        if let context = params.presentationContext {
            presentationViewController = context.presentationViewController
        } else {
            presentationViewController = self.presentationViewControllerProvider()
        }
        guard let presentationViewController else {
            Self.presentStartupError(
                .noPresentationContext,
                params: params,
                completion: completion
            )
            return
        }

        let controller = makeDefaultCheckpointPaywallViewController(
            params: params,
            workflowPresentationErrorHandler: { [weak self] error, behavior in
                self?.handleWorkflowPresentationError(error, behavior: behavior)
            }
        )
        controller.checkpointFlowEventHandler = params.onFlowEvent
        #if os(iOS) && !targetEnvironment(macCatalyst)
        controller.setAfterWorkflowPresentationSlotRelease(params.afterPresentationSlotRelease)
        #endif
        self.prepareForPresentation(
            params: params,
            completion: completion,
            presentedViewController: controller
        )
        controller.delegate = self
        controller.presentForCheckpoint(from: presentationViewController, mode: params.presentationMode)
        if controller.presentingViewController == nil, let session = self.takeSession() {
            Self.presentStartupError(
                .presentationFailed,
                params: session.params,
                completion: session.completion
            )
        }
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, *)
private final class PresentationSession {
    let params: PaywallPresentationParams
    let completion: PaywallPresentationCompletion
    let initialActiveEntitlementIdentifiers: Set<String>?
    weak var presentedViewController: PaywallViewController?
    var activeErrorPresentationID: UUID?
    var didPurchaseOrRestoreAccess = false
    var hasTerminalError = false

    init(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion,
        initialActiveEntitlementIdentifiers: Set<String>?,
        presentedViewController: PaywallViewController?
    ) {
        self.params = params
        self.completion = completion
        self.initialActiveEntitlementIdentifiers = initialActiveEntitlementIdentifiers
        self.presentedViewController = presentedViewController
    }
}

@MainActor
@available(iOS 15.0, macOS 12.0, *)
func makeDefaultCheckpointPaywallViewController(
    params: PaywallPresentationParams,
    workflowPresentationErrorHandler: WorkflowPresentationErrorHandler? = nil
) -> PaywallViewController {
    let controller = PaywallViewController(
        checkpointOffering: params.offering,
        customVariables: params.customVariables,
        displayCloseButton: true,
        workflowPresentationErrorHandler: workflowPresentationErrorHandler
    )
    controller.disableExitOffers()
    return controller
}
#else
@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class DefaultPaywallPresenter: PaywallPresenter {

    init(
        cachedCustomerInfoProvider _: @escaping CheckpointsManager.CachedCustomerInfoProvider = { nil },
        productEntitlementMappingProvider _: @escaping CheckpointsManager.ProductEntitlementMappingProvider = { nil }
    ) {}

    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        Self.presentStartupError(
            .presentationFailed,
            params: params,
            completion: completion
        )
    }
}
#endif

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension DefaultPaywallPresenter {

    static func presentStartupError(
        _ error: CheckpointError,
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        guard let handler = params.errorPresentationHandler else {
            completion(.failed)
            return
        }

        handler(
            .init(
                checkpointIdentifier: params.checkpointIdentifier,
                error: error,
                customVariables: params.customVariables,
                kind: .flowCouldNotBeShown,
                presentationContext: params.presentationContext
            ),
            .init { completion(.failed) }
        )
    }

}
