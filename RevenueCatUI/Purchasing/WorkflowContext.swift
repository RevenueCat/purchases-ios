//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowContext.swift

import Foundation
@_spi(Internal) import RevenueCat

#if !os(tvOS)

/// Render-ready input for a workflow paywall. Built internally (from a backend fetch, a warm cache,
/// or `WorkflowPreview.makeContext` for injected data) and passed into ``PaywallView``; it has no
/// public initializer because callers never assemble it directly.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@_spi(Internal) public struct WorkflowContext: Sendable {
    let workflow: PublishedWorkflow
    let uiConfig: UIConfig
    /// Every step and exit offer lookup goes through this, so the developer-supplied offering is never bypassed.
    let offerings: WorkflowOfferings
    let initialOffering: Offering
    /// Preserved so every subsequent step's offering can carry the same placement/targeting metadata.
    let presentedOfferingContext: PresentedOfferingContext?
    /// Set only for a checkpoint-launched workflow invocation.
    let checkpointIdentifier: String?

    var entryCheckpointIdentifier: String? {
        self.checkpointIdentifier ?? self.presentedOfferingContext?.checkpointIdentifier
    }
    /// Package context from `singleStepFallbackId`, precomputed because it is stable for a workflow.
    let workflowPackageContext: WorkflowPackageContext?
    let workflowBlobRef: String?
    /// Set when a checkpoint started the workflow, so its events join the checkpoint hit.
    let traceId: String?

    init(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig,
        offerings: WorkflowOfferings,
        initialOffering: Offering,
        presentedOfferingContext: PresentedOfferingContext?,
        workflowBlobRef: String? = nil,
        traceId: String? = nil,
        checkpointIdentifier: String? = nil
    ) {
        self.workflowBlobRef = workflowBlobRef
        self.traceId = traceId
        self.workflow = workflow
        self.uiConfig = uiConfig
        self.offerings = offerings
        self.initialOffering = checkpointIdentifier.map {
            initialOffering.withPresentedCheckpointIdentifier($0, traceID: nil)
        }
            ?? initialOffering
        self.presentedOfferingContext = presentedOfferingContext
        self.checkpointIdentifier = checkpointIdentifier

        let workflowPackageContext = Self.workflowPackageContext(
            workflow: workflow,
            offerings: offerings,
            initialOffering: self.initialOffering,
            presentedOfferingContext: presentedOfferingContext,
            checkpointIdentifier: checkpointIdentifier
        )
        if let singleWorkflowStepFallbackId = workflow.singleStepFallbackId, workflowPackageContext == nil {
            Logger.warning(Strings.workflow_package_context_unresolvable(stepId: singleWorkflowStepFallbackId))
        }
        self.workflowPackageContext = workflowPackageContext
    }

    func offering(for offeringIdentifier: String?) -> Offering? {
        return Self.offering(
            for: offeringIdentifier,
            offerings: self.offerings,
            initialOffering: self.initialOffering,
            presentedOfferingContext: self.presentedOfferingContext,
            checkpointIdentifier: self.checkpointIdentifier
        )
    }

    /// The step ID from which the exit offer may be triggered.
    /// Used to guard against showing the exit offer when dismissing from a different step.
    var exitOfferTriggeringStepId: String? { exitOfferEntry?.triggeringStepId }

    /// The exit offer resolved synchronously from `offerings`.
    /// Non-nil only when an exit offer is configured and its offering is present in the loaded offerings bundle.
    var exitOfferOffering: Offering? {
        guard let entry = exitOfferEntry else { return nil }
        guard let offering = ExitOfferHelper.validExitOffer(
            offeringId: entry.offeringId,
            currentOfferingId: initialOffering.identifier,
            from: offerings
        ) else { return nil }
        return self.applyingPurchaseContext(to: offering)
    }

    /// Returns a `WorkflowExitOfferContext` if `stepId` is the exit-offer triggering step
    /// and the exit offer offering is present in the loaded offerings bundle.
    /// Evaluates `exitOfferEntry` once, avoiding the double traversal that would occur
    /// when reading `exitOfferTriggeringStepId` and `exitOfferOffering` separately.
    func exitOfferContext(forStepId stepId: String) -> WorkflowExitOfferContext? {
        guard let entry = exitOfferEntry,
              stepId == entry.triggeringStepId,
              let offering = ExitOfferHelper.validExitOffer(
                  offeringId: entry.offeringId,
                  currentOfferingId: initialOffering.identifier,
                  from: offerings
              ) else { return nil }
        return WorkflowExitOfferContext(exitOfferOffering: self.applyingPurchaseContext(to: offering))
    }

    /// Resolves the exit offer entry from `singleStepFallbackId`'s screen.
    /// Returns `nil` if `singleStepFallbackId` is absent or its screen has no exit offer configured.
    /// Mirrors Android's `dismissExitOffer` which also relies solely on `singleStepFallbackId`.
    private var exitOfferEntry: (offeringId: String, triggeringStepId: String)? {
        guard let stepId = workflow.singleStepFallbackId,
              let step = workflow.steps[stepId],
              let screenId = step.screenId,
              let screen = workflow.screens[screenId],
              let offeringId = screen.exitOffers?.dismiss?.offeringId else {
            return nil
        }
        return (offeringId: offeringId, triggeringStepId: stepId)
    }

    /// Returns the effective package context for `stepId`, preferring `preferredPackage` as the
    /// selection when that package is present in the step's available packages.
    ///
    /// Used for forward navigation carry-forward: when the user selected a package on a prior step,
    /// that selection should seed the next step when the package is available there.
    /// Falls back to the workflow-global default (`workflowPackageContext`) if `preferredPackage`
    /// is absent from the step. As a last resort (workflow has no `singleStepFallbackId`), returns
    /// the step's own authored default from `isSelectedByDefault`.
    func effectivePackageContext(for stepId: String, preferring preferredPackage: Package?) -> WorkflowPackageContext? {
        let wfContext = self.workflowPackageContext
        guard let base = self.packageContext(for: stepId) ?? wfContext else {
            return nil
        }

        guard let preferredPackage else {
            return base
        }

        if let matched = base.packages.first(where: { $0.identifier == preferredPackage.identifier }) {
            return .init(selectedPackage: matched,
                         packages: base.packages,
                         promoOfferCodesByPackageId: base.promoOfferCodesByPackageId)
        }

        if let wfDefault = wfContext?.selectedPackage,
           let matched = base.packages.first(where: { $0.identifier == wfDefault.identifier }) {
            return .init(selectedPackage: matched,
                         packages: base.packages,
                         promoOfferCodesByPackageId: base.promoOfferCodesByPackageId)
        }

        return base
    }

    /// Resolves the package context for any step by scanning its screen's components.
    /// Returns `nil` if the step, screen, or offering cannot be resolved, or if the step has no package components.
    func packageContext(for stepId: String) -> WorkflowPackageContext? {
        guard let step = self.workflow.steps[stepId],
              let screenId = step.screenId,
              let screen = self.workflow.screens[screenId],
              let offering = self.offering(for: step) else {
            return nil
        }

        return self.workflowPackageContext(for: screen, offering: offering)
    }

    private func workflowPackageContext(
        for screen: WorkflowScreen,
        offering: Offering
    ) -> WorkflowPackageContext? {
        let base = screen.componentsConfig.base
        return Self.workflowPackageContext(for: base, offering: offering)
    }

    private static func workflowPackageContext(
        workflow: PublishedWorkflow,
        offerings: WorkflowOfferings,
        initialOffering: Offering,
        presentedOfferingContext: PresentedOfferingContext?,
        checkpointIdentifier: String?
    ) -> WorkflowPackageContext? {
        guard let singleWorkflowStepFallbackId = workflow.singleStepFallbackId,
              let step = workflow.steps[singleWorkflowStepFallbackId],
              let screenId = step.screenId,
              let screen = workflow.screens[screenId],
              let offeringIdentifier = workflow.offeringIdentifier(for: step),
              let offering = Self.offering(
                  for: offeringIdentifier,
                  offerings: offerings,
                  initialOffering: initialOffering,
                  presentedOfferingContext: presentedOfferingContext,
                  checkpointIdentifier: checkpointIdentifier
              ) else {
            return nil
        }

        return Self.workflowPackageContext(for: screen.componentsConfig.base, offering: offering)
    }

    private static func workflowPackageContext(
        for base: PaywallComponentsData.PaywallComponentsConfig,
        offering: Offering
    ) -> WorkflowPackageContext? {
        let allComponents = (base.header?.stack.components ?? [])
            + base.stack.components
            + (base.stickyFooter?.stack.components ?? [])
        let packages = Self.collectPackages(in: allComponents, offering: offering)
        let pagePackages = packages.filter { !$0.isInSheet }
        let selectionCandidates = pagePackages.isEmpty ? packages : pagePackages

        guard let selectedPackage = selectionCandidates.first(where: { $0.isSelectedByDefault })?.package
                ?? selectionCandidates.first?.package else {
            return nil
        }

        let promoOfferCodes = packages.reduce(into: [String: String]()) { result, entry in
            if let code = entry.promoOfferCode, result[entry.package.identifier] == nil {
                result[entry.package.identifier] = code
            }
        }

        return .init(
            selectedPackage: selectedPackage,
            packages: packages.map(\.package),
            promoOfferCodesByPackageId: promoOfferCodes
        )
    }

    func offering(for step: WorkflowStep) -> Offering? {
        guard let offeringIdentifier = self.workflow.offeringIdentifier(for: step) else {
            return nil
        }
        return self.offering(for: offeringIdentifier)
    }

    /// Produces the offering that starts a workflow presentation. A content-only step has no base offering, so
    /// it uses a package-less placeholder while still carrying the screen components needed to enter the V2 path.
    static func renderingOffering(
        baseOffering: Offering?,
        paywallComponents: Offering.PaywallComponents
    ) -> Offering {
        guard let baseOffering else {
            return Self.contentOnlyOffering(with: paywallComponents)
        }

        return baseOffering.withPaywallComponents(paywallComponents)
    }

    private static func contentOnlyOffering(with paywallComponents: Offering.PaywallComponents) -> Offering {
        return Offering(
            identifier: "",
            serverDescription: "",
            availablePackages: [],
            webCheckoutUrl: nil
        ).withPaywallComponents(paywallComponents)
    }

    private struct CollectedPackage {

        let package: Package
        let isSelectedByDefault: Bool
        let promoOfferCode: String?
        let isInSheet: Bool

    }

    private static func collectPackages(
        in components: [PaywallComponent],
        offering: Offering,
        isInSheet: Bool = false
    ) -> [CollectedPackage] {
        return components.reduce(into: []) { result, component in
            switch component {
            case .package(let pkg):
                if let rcPackage = offering.package(identifier: pkg.packageID) {
                    result.append(.init(package: rcPackage,
                                        isSelectedByDefault: pkg.isSelectedByDefault,
                                        promoOfferCode: pkg.applePromoOfferProductCode,
                                        isInSheet: isInSheet))
                }
                result += Self.collectPackages(in: pkg.stack.components, offering: offering, isInSheet: isInSheet)
            case .button(let button):
                result += Self.collectPackages(in: button.stack.components, offering: offering, isInSheet: isInSheet)
                // Sheet plans contribute to pricing without overriding the page's initial selection.
                if case let .navigateTo(.sheet(sheet)) = button.action, let sheet {
                    result += Self.collectPackages(in: sheet.stack.components, offering: offering, isInSheet: true)
                }
            case .stack(let stack):
                result += Self.collectPackages(in: stack.components, offering: offering, isInSheet: isInSheet)
            case .tabs(let tabs):
                result += Self.collectPackages(
                    in: tabs.tabs.flatMap { $0.stack.components }, offering: offering, isInSheet: isInSheet)
            case .carousel(let carousel):
                result += Self.collectPackages(
                    in: carousel.pages.flatMap { $0.components }, offering: offering, isInSheet: isInSheet)
            default:
                break
            }
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension WorkflowContext {

    static func offering(
        for offeringIdentifier: String?,
        offerings: WorkflowOfferings,
        initialOffering: Offering,
        presentedOfferingContext: PresentedOfferingContext?,
        checkpointIdentifier: String?
    ) -> Offering? {
        guard let offeringIdentifier else { return nil }
        if initialOffering.identifier == offeringIdentifier { return initialOffering }
        guard let offering = offerings.offering(identifier: offeringIdentifier) else { return nil }

        return Self.applyingPurchaseContext(
            to: offering,
            presentedOfferingContext: presentedOfferingContext,
            checkpointIdentifier: checkpointIdentifier
        )
    }

    func applyingPurchaseContext(to offering: Offering) -> Offering {
        return Self.applyingPurchaseContext(
            to: offering,
            presentedOfferingContext: self.presentedOfferingContext,
            checkpointIdentifier: self.checkpointIdentifier
        )
    }

    static func applyingPurchaseContext(
        to offering: Offering,
        presentedOfferingContext: PresentedOfferingContext?,
        checkpointIdentifier: String?
    ) -> Offering {
        let contextualOffering = presentedOfferingContext.map(offering.withPresentedOfferingContext) ?? offering
        return checkpointIdentifier.map {
            contextualOffering.withPresentedCheckpointIdentifier($0, traceID: nil)
        } ?? contextualOffering
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowPackageContext: Sendable {
    let selectedPackage: Package
    let packages: [Package]
    /// Apple promo offer product code per package identifier, used to resolve `promo_offer_condition`
    /// on a workflow step that inherits this package set but hosts no package component of its own.
    let promoOfferCodesByPackageId: [String: String]

    init(
        selectedPackage: Package,
        packages: [Package],
        promoOfferCodesByPackageId: [String: String] = [:]
    ) {
        self.selectedPackage = selectedPackage
        self.packages = packages
        self.promoOfferCodesByPackageId = promoOfferCodesByPackageId
    }
}

#endif
