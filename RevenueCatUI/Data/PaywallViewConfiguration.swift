//
//  PaywallViewConfiguration.swift
//
//
//  Created by Nacho Soto on 1/19/24.
//

import Combine
import Foundation

@_spi(Internal) import RevenueCat
#if os(iOS) && !targetEnvironment(macCatalyst)
import UIKit
#endif

enum WorkflowPresentationErrorBehavior: Equatable {
    case endFlow
    case keepCurrentScreen
}

typealias WorkflowPresentationErrorHandler = (NSError, WorkflowPresentationErrorBehavior) -> Void

/// Parameters needed to configure a ``PaywallView``.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PaywallViewConfiguration {

    var content: Content
    var mode: PaywallViewMode
    var fonts: PaywallFontProvider

    /// This is a configuration value that is for V1 paywalls and the fallback paywall. V2 paywalls
    /// can have their own close buttons configured via the dashboard, so it's not used by the
    /// PaywallsV2View success path.
    var displayCloseButton: Bool
    var introEligibility: TrialOrIntroEligibilityChecker?
    var purchaseHandler: PurchaseHandler
    var promoOfferCache: PaywallPromoOfferCache?
    /// Whether the paywall presents purchase and restore errors instead of delegating presentation to its host.
    var displaysPurchaseAndRestoreErrors: Bool
    #if !os(tvOS)
    var presentationBridge = PaywallPresentationBridge()
    /// Receives a workflow configuration error and whether the current presentation can remain active.
    var workflowPresentationErrorHandler: WorkflowPresentationErrorHandler?
    /// A pre-built workflow context to seed directly (injection/preview path), bypassing the
    /// backend fetch. When set, `PaywallView` renders the workflow paywall immediately. Set by the
    /// `PaywallView(workflowContext:)` initializer; tvOS has no workflow paywall UI.
    var workflowContext: WorkflowContext?
    /// Set only for a checkpoint-launched workflow, which reports whether its gate lets the checkpoint pass.
    var checkpointGateController: CheckpointWorkflowGateController?

    var entryCheckpointIdentifier: String? {
        if let workflowContext = self.workflowContext { return workflowContext.entryCheckpointIdentifier }
        switch self.content {
        case .defaultOffering: return nil
        case let .offering(offering): return offering.presentedOfferingContext?.checkpointIdentifier
        case let .offeringIdentifier(_, context): return context?.checkpointIdentifier
        }
    }
    #endif

    init(
        content: Content,
        mode: PaywallViewMode = .default,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        purchaseHandler: PurchaseHandler,
        promoOfferCache: PaywallPromoOfferCache? = nil,
        displaysPurchaseAndRestoreErrors: Bool = true,
        workflowPresentationErrorHandler: WorkflowPresentationErrorHandler? = nil
    ) {
        self.content = content
        self.mode = mode
        self.fonts = fonts
        self.displayCloseButton = displayCloseButton
        self.introEligibility = introEligibility
        self.purchaseHandler = purchaseHandler
        self.promoOfferCache = promoOfferCache
        self.displaysPurchaseAndRestoreErrors = displaysPurchaseAndRestoreErrors
        #if !os(tvOS)
        self.workflowPresentationErrorHandler = workflowPresentationErrorHandler
        #endif

        PurchasesUIService.activateIfNeeded()
    }

}

#if !os(tvOS)
/// Shares presentation state between the UIKit controller and its SwiftUI paywall.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PaywallPresentationBridge: ObservableObject {

    @Published private(set) var hasPendingBackNavigationRequest = false
    private var offeringProvider: (id: UUID, read: @MainActor () -> Offering?)?
    private var workflowCompletionHandler: (@MainActor () -> Void)?
    private var workflowDismissalHandler: (@MainActor () -> Void)?

    @MainActor @Published private(set) var workflowPresentationID = UUID()

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private enum DismissalPresentationDecision {

        case pending
        case allowed
        case suppressed

    }

    @MainActor weak var workflowSourceScene: UIWindowScene?
    @MainActor var isHostedByPaywallViewController = false
    @MainActor var isExitOffer = false
    @MainActor var defersWorkflowDismissalConfirmation = false
    @MainActor var afterWorkflowPresentationSlotRelease: (@MainActor (@escaping @MainActor () -> Void) -> Void)?
    @MainActor
    private var workflowDismissalSource: (@MainActor () -> StandardCheckpointCoordinator.FlowDismissalSource?)?
    @MainActor private var pendingWorkflowDismissal: (@MainActor (Bool) -> Void)?
    @MainActor private var dismissalPresentationDecision: DismissalPresentationDecision = .pending
    @MainActor private var didCompleteWorkflowDismissal = false

    @MainActor
    func beginWorkflowPresentation() {
        self.clearRenderedWorkflowDismissalSource()
        self.workflowPresentationID = UUID()
        self.resetUnconfirmedWorkflowDismissal(for: self.workflowPresentationID)
        self.didCompleteWorkflowDismissal = false
    }

    @MainActor
    func resetUnconfirmedWorkflowDismissal(for presentationID: UUID) {
        guard presentationID == self.workflowPresentationID else { return }
        self.pendingWorkflowDismissal = nil
        self.dismissalPresentationDecision = .pending
    }

    @MainActor
    func registerWorkflowDismissalSource(
        for presentationID: UUID,
        _ source: @escaping @MainActor () -> StandardCheckpointCoordinator.FlowDismissalSource?
    ) {
        guard presentationID == self.workflowPresentationID else { return }
        self.workflowDismissalSource = source
    }

    @MainActor
    func clearRenderedWorkflowDismissalSource() {
        self.workflowDismissalSource = nil
    }

    @MainActor
    func displayedWorkflowDismissalSource() -> StandardCheckpointCoordinator.FlowDismissalSource? {
        if let source = self.workflowDismissalSource {
            return source()
        }
        return self.hasActiveWorkflow || self.displayedOffering == nil ? nil : .standalonePaywall
    }

    @MainActor
    func stageSwiftUIWorkflowDismissal(for presentationID: UUID, _ work: @escaping @MainActor (Bool) -> Void) {
        guard !self.isHostedByPaywallViewController else { return }
        self.stageWorkflowDismissal(for: presentationID, work)
    }

    @MainActor
    func stageWorkflowDismissal(for presentationID: UUID, _ work: @escaping @MainActor (Bool) -> Void) {
        guard presentationID == self.workflowPresentationID,
              !self.isExitOffer,
              !self.didCompleteWorkflowDismissal,
              self.pendingWorkflowDismissal == nil else { return }
        self.pendingWorkflowDismissal = work
        self.commitWorkflowDismissalIfReady()
    }

    @MainActor
    func workflowDismissalDidComplete(for presentationID: UUID, allowsPresentation: Bool = true) {
        guard presentationID == self.workflowPresentationID,
              self.dismissalPresentationDecision == .pending else { return }
        self.dismissalPresentationDecision = allowsPresentation ? .allowed : .suppressed
        self.commitWorkflowDismissalIfReady()
    }

    @MainActor
    func discardWorkflowDismissal(for presentationID: UUID) {
        guard presentationID == self.workflowPresentationID else { return }
        self.resetUnconfirmedWorkflowDismissal(for: presentationID)
        self.didCompleteWorkflowDismissal = true
    }

    @MainActor
    func workflowDismissalConfirmation(for presentationID: UUID) -> @MainActor () -> Void {
        return { self.workflowDismissalDidComplete(for: presentationID) }
    }

    @MainActor
    private func commitWorkflowDismissalIfReady() {
        // The host can confirm dismissal before SwiftUI calls onDisappear.
        guard self.dismissalPresentationDecision != .pending,
              let dismissal = self.pendingWorkflowDismissal else { return }
        let allowsPresentation = self.dismissalPresentationDecision == .allowed
        let work = { @MainActor in dismissal(allowsPresentation) }
        self.pendingWorkflowDismissal = nil
        self.didCompleteWorkflowDismissal = true
        if let afterRelease = self.afterWorkflowPresentationSlotRelease {
            afterRelease(work)
        } else {
            work()
        }
    }
    #endif

    var hasActiveWorkflow: Bool { self.workflowCompletionHandler != nil }

    @MainActor
    var displayedOffering: Offering? {
        return self.offeringProvider?.read()
    }

    func paywallDidAppear(id: UUID, offering: @escaping @MainActor () -> Offering?) {
        self.offeringProvider = (id, offering)
    }

    func paywallDidDisappear(id: UUID) {
        // A replacement may already own the getter when an outgoing view disappears.
        guard self.offeringProvider?.id == id else { return }
        self.offeringProvider = nil
    }

    @MainActor
    func workflowDidAppear(presentationID: UUID,
                           onCompletion: @escaping @MainActor () -> Void,
                           onDismissal: @escaping @MainActor () -> Void) {
        guard presentationID == self.workflowPresentationID else { return }
        self.workflowCompletionHandler = onCompletion
        self.workflowDismissalHandler = onDismissal
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // A covered Flow can reappear without having been dismissed.
        if !self.isHostedByPaywallViewController {
            self.resetUnconfirmedWorkflowDismissal(for: presentationID)
        }
        #endif
    }

    @MainActor
    func trackWorkflowDismissal() {
        self.workflowDismissalHandler?()
    }

    @MainActor
    @discardableResult
    func completeAndDismiss() -> Bool {
        guard let handler = self.workflowCompletionHandler else { return false }
        handler()
        return true
    }

    @MainActor
    func workflowDidDisappear(presentationID: UUID) {
        guard presentationID == self.workflowPresentationID else { return }
        self.workflowCompletionHandler = nil
        self.workflowDismissalHandler = nil
        self.hasPendingBackNavigationRequest = false
    }

    @discardableResult
    func navigateBack() -> Bool {
        guard self.hasActiveWorkflow else { return false }
        self.hasPendingBackNavigationRequest = true
        return true
    }

    func takePendingBackNavigationRequest(isTransitioning: Bool) -> Bool {
        guard !isTransitioning,
              self.hasPendingBackNavigationRequest else {
            return false
        }

        self.hasPendingBackNavigationRequest = false
        return true
    }

}
#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallViewConfiguration {

    /// Offering selection for the paywall.
    enum Content {

        case defaultOffering
        case offering(Offering)
        case offeringIdentifier(String, presentedOfferingContext: PresentedOfferingContext?)

        /// The developer-supplied `Offering` instance, when the caller passed one directly.
        var passedOffering: Offering? {
            if case let .offering(offering) = self {
                return offering
            }
            return nil
        }

    }

}

// MARK: -

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallViewConfiguration {

    init(
        offering: Offering? = nil,
        mode: PaywallViewMode = .default,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        purchaseHandler: PurchaseHandler = PurchaseHandler.default(),
        promoOfferCache: PaywallPromoOfferCache? = nil
    ) {
        let handler = purchaseHandler

        self.init(
            content: .optionalOffering(offering),
            mode: mode,
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            introEligibility: introEligibility,
            purchaseHandler: handler,
            promoOfferCache: promoOfferCache
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallViewConfiguration.Content {

    /// - Returns: `Content.offering` or `Content.defaultOffering` if `nil`.
    static func optionalOffering(_ offering: Offering?) -> Self {
        return offering.map(Self.offering) ?? .defaultOffering
    }

}
