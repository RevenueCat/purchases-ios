//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallView.swift

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS)

#if RC_CPU_MEASUREMENT
@MainActor
private enum WorkflowNavigationCPU {
    static var start: (destination: String, ns: UInt64)?

    static func begin(destination: String) {
        precondition(Thread.isMainThread && self.start == nil)
        self.start = (destination, clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
    }

    static func end(destination: String?) {
        guard let start = self.start, start.destination == destination else { return }
        precondition(Thread.isMainThread)
        let elapsed = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start.ns
        self.start = nil
        FileHandle.standardOutput.write(Data("WORKFLOW_CPU_NS \(start.destination) \(elapsed)\n".utf8))
    }
}
#endif

struct WorkflowPageTransitionState<Page> {

    enum Direction {
        case forward
        case back
    }

    enum PageRole {
        case current
        case outgoing
    }

    private(set) var currentPage: Page?
    private(set) var outgoingPage: Page?
    private(set) var direction: Direction = .forward
    private(set) var progress: CGFloat = 1

    var isTransitioning: Bool {
        return self.outgoingPage != nil
    }

    init(currentPage: Page?) {
        self.currentPage = currentPage
    }

    mutating func beginTransition(to incomingPage: Page?, direction: Direction) {
        self.direction = direction

        guard let currentPage = self.currentPage,
              let incomingPage else {
            self.currentPage = incomingPage
            self.outgoingPage = nil
            self.progress = 1
            return
        }

        self.currentPage = incomingPage
        self.outgoingPage = currentPage
        self.progress = 0
    }

    mutating func advanceAnimation() {
        guard self.isTransitioning else {
            return
        }

        self.progress = 1
    }

    mutating func completeTransition() {
        self.outgoingPage = nil
        self.progress = 1
    }

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    func translation(
        for role: PageRole,
        geometry: WorkflowTransitionGeometry,
        isHidden: Bool = false
    ) -> WorkflowPageTranslation {
        let width = self.isTransitioning && !isHidden ? geometry.screenWidth : 0
        let distance = self.direction == .forward ? -width : width
        return WorkflowPageTranslation(
            startOffset: role == .current ? -distance : 0,
            distance: distance,
            progress: isHidden ? 1 : self.progress,
            displayScale: geometry.displayScale
        )
    }

    func zIndex(for role: PageRole) -> Double {
        guard self.isTransitioning else {
            return role == .current ? 0 : -1
        }

        switch role {
        case .current:
            return 0
        case .outgoing:
            return 1
        }
    }

    func headerButtonOpacity(for role: PageRole) -> CGFloat {
        return self.headerButtonOpacity(for: role, headerTransition: .replacing)
    }

    func headerButtonOpacity(for role: PageRole, headerTransition: WorkflowHeaderTransition) -> CGFloat {
        guard self.isTransitioning else {
            return role == .current ? 1 : 0
        }

        switch headerTransition.mode {
        case .none:
            return role == .current ? 1 : 0
        case .stable:
            return role == .current ? 1 : 0
        case .entering:
            return role == .current ? self.progress : 0
        case .leaving:
            return role == .outgoing ? 1 - self.progress : 0
        case .replacing:
            switch role {
            case .current:
                return self.progress
            case .outgoing:
                return 1 - self.progress
            }
        }
    }

}

struct WorkflowHeaderTransition {

    fileprivate enum Mode {
        case none
        case entering
        case leaving
        case replacing
        case stable
    }

    fileprivate static let replacing = Self(mode: .replacing)

    fileprivate let mode: Mode

    var shouldRenderOverlay: Bool {
        return self.mode != .none
    }

    init<Header: Equatable>(
        currentHeader: Header?,
        outgoingHeader: Header?
    ) {
        switch (currentHeader, outgoingHeader) {
        case (.none, .none):
            self.mode = .none
        case (.some, .none):
            self.mode = .entering
        case (.none, .some):
            self.mode = .leaving
        case let (.some(current), .some(outgoing)) where current == outgoing:
            self.mode = .stable
        case (.some, .some):
            self.mode = .replacing
        }
    }

    private init(mode: Mode) {
        self.mode = mode
    }

}

/// Screen bounds for workflow page transitions. The `GeometryReader` behind them sits inside the
/// safe area, so the clip mask and the slide distance both come from `screenWidth`. They have to
/// match: a wider mask shows the off-screen page, a narrower one cuts the page off early.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowTransitionGeometry {

    let size: CGSize
    let safeAreaInsets: EdgeInsets
    let displayScale: CGFloat

    /// The whole screen. `size.width` is only the safe-area box the pages lay out in.
    var screenWidth: CGFloat {
        return self.size.width + self.safeAreaInsets.leading + self.safeAreaInsets.trailing
    }

    /// Grows a mask from the safe-area box out to the whole screen. One value per edge, so it also
    /// works when the insets differ side to side, and in right-to-left layouts.
    var maskPadding: EdgeInsets {
        return EdgeInsets(
            top: -self.safeAreaInsets.top,
            leading: -self.safeAreaInsets.leading,
            bottom: -self.safeAreaInsets.bottom,
            trailing: -self.safeAreaInsets.trailing
        )
    }

}

/// Both pages animate the same progress. Snap the shared movement before adding the starting
/// position so floating-point rounding cannot pull the two masks a pixel apart.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowPageTranslation: GeometryEffect {

    let startOffset: CGFloat
    let distance: CGFloat
    var progress: CGFloat
    let displayScale: CGFloat

    var animatableData: CGFloat {
        get { self.progress }
        set { self.progress = newValue }
    }

    var offset: CGFloat {
        let movement = (self.distance * self.progress * self.displayScale).rounded() / self.displayScale
        return self.startOffset + movement
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        return ProjectionTransform(CGAffineTransform(translationX: self.offset, y: 0))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum WorkflowPresentationState {
    case active
    case displayingError(error: NSError, behavior: WorkflowPresentationErrorBehavior)
    // The alert clears its error before dismissing, but the presentation must remain failed so
    // an exit offer cannot be restored during dismissal.
    case failureReported

    var error: NSError? {
        guard case let .displayingError(error, _) = self else { return nil }
        return error
    }

    var errorBehavior: WorkflowPresentationErrorBehavior? {
        guard case let .displayingError(_, behavior) = self else { return nil }
        return behavior
    }

    var hasFailed: Bool {
        switch self {
        case .active, .displayingError(_, .keepCurrentScreen):
            return false
        case .displayingError(_, .endFlow), .failureReported:
            return true
        }
    }

    var canReportPresentationError: Bool {
        guard case .failureReported = self else { return true }
        return false
    }

    mutating func updateError(_ error: NSError?) {
        switch (self, error) {
        case let (.displayingError(_, behavior), error?):
            self = .displayingError(error: error, behavior: behavior)
        case (_, let error?):
            self = .displayingError(error: error, behavior: .endFlow)
        case (.displayingError(_, .endFlow), nil):
            self = .failureReported
        case (.displayingError(_, .keepCurrentScreen), nil):
            self = .active
        case (.active, nil), (.failureReported, nil):
            break
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct WorkflowPaywallView: View {

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.workflowExitOfferOfferingBinding) private var exitOfferOfferingBinding
    @Environment(\.workflowCompletedInSessionBinding) private var workflowCompletedInSessionBinding
    @Environment(\.workflowDismissalObserver) private var workflowDismissalObserver

    enum DismissalAction: Equatable {
        case dismissWorkflow(WorkflowDismissalReason)
        case navigateBack
    }

    private final class PageActions: ObservableObject {

        var view: WorkflowPaywallView?

        lazy var onDismiss: () -> Void = { [weak self] in
            self?.view?.handleDismiss()
        }

        lazy var closeWorkflow: () -> Void = { [weak self] in
            self?.view?.closeWorkflow()
        }

        lazy var triggerAction: (String) -> Bool = { [weak self] componentId in
            guard let view = self?.view else { return false }
            return view.handleTriggeredNavigation(componentId: componentId) { [weak self] in
                _ = self?.triggerAction(componentId)
            }
        }

        lazy var navigateBack: () -> Void = { [weak self] in
            self?.view?.handleDismiss(dismissalReason: .navigatedBack)
        }

        lazy var failedToLoadFont: UIConfigProvider.FailedToLoadFont = { [weak self] fontConfig in
            self?.view?.purchaseHandler.failedToLoadFont(fontConfig)
        }

    }

    // Own the callbacks outside their target view, so retaining the target cannot retain the owner.
    private struct PageActionsHost<Content: View>: View {

        @StateObject private var actions = PageActions()
        let content: (PageActions) -> Content

        var body: some View {
            self.content(self.actions)
        }

    }

    private enum PresentationLifecycle {

        case active
        case hidden
        case ended

        mutating func hide() {
            if self == .active { self = .hidden }
        }

    }

    private enum Constants {
        static let transitionDuration: Double = 0.25
        static let transitionStartDelayNanoseconds: UInt64 = 16_000_000
    }

    private let context: WorkflowContext
    private let purchaseHandler: PurchaseHandler
    private let introEligibilityChecker: TrialOrIntroEligibilityChecker
    private let showZeroDecimalPlacePrices: Bool
    private let displayCloseButton: Bool
    private let onDismiss: () -> Void
    private let onPresentationError: WorkflowPresentationErrorHandler?
    private let checkpointGateController: CheckpointWorkflowGateController?

    @StateObject private var presentationBridge: PaywallPresentationBridge

    @Environment(\.nativePaywallCloseCoordinator) private var nativeButtonCoordinator

    private let customVariables: [String: CustomVariableValue]
    @StateObject private var navigator: WorkflowNavigator
    /// One paywall state store per workflow presentation: all screens read and write the same
    /// store, so values survive screen navigation and reset only when the presentation ends
    /// (this view, and with it the `@StateObject`, is torn down). Seeded from every screen's
    /// declarations: `PaywallsV2View` suppresses its own store inside a workflow, so nothing else
    /// seeds this one.
    @StateObject private var stateStore: PaywallStateStore
    // Held via PromoOfferCacheOwner so this view owns one cache shared across all workflow pages
    // without subscribing to its @Published changes: body only forwards the cache to children.
    // Observing it directly would re-render the whole page ForEach + header overlay on each update.
    @StateObject private var promoOfferCacheOwner: PromoOfferCacheOwner
    @State private var presentationState: WorkflowPresentationState
    /// Owns the per-impression workflow step event state machine (trace id, fire-once flags, gating).
    /// Created in `init`, so a new presentation (new view identity) yields a fresh `traceId`, unless a
    /// checkpoint passed the one its hit carries. Its sequence/gating is unit tested in
    /// `WorkflowStepEventCoordinatorTests`.
    @State private var stepEventCoordinator: WorkflowStepEventCoordinator
    @State private var transitionState: WorkflowPageTransitionState<RenderedPage>
    @State private var activeTransitionID: UUID?
    @State private var hasCompletedWorkflowInSession = false
    /// Every step the user has seen, in first-seen order. Each page is kept mounted so its subtree,
    /// and the state it owns (a tab/toggle selection, the `PackageContext` that `PaywallsV2View`
    /// mutates by reference), survives navigating away and back. Also the per-step page cache:
    /// revisiting a step reuses its existing instance, preserving its SwiftUI identity.
    @State private var seenPages: [RenderedPage]
    /// Placeholder render of the initial branch's fallback screen, shown while `initialTrigger` resolves
    /// and dropped as soon as the routed step's real page is built.
    @State private var skeletonPage: RenderedPage?
    /// Whether a checkpoint's enforced initial gate has not been checked yet, so its page stays unrendered.
    @State private var isAwaitingEntryGate: Bool
    @State private var pendingOperationCompletion: WorkflowOperationCompletion = .none
    @State private var presentationLifecycle: PresentationLifecycle = .active

    init(
        context: WorkflowContext,
        customVariables: [String: CustomVariableValue] = [:],
        purchaseHandler: PurchaseHandler,
        introEligibilityChecker: TrialOrIntroEligibilityChecker,
        showZeroDecimalPlacePrices: Bool,
        displayCloseButton: Bool,
        promoOfferCache: PaywallPromoOfferCache?,
        onDismiss: @escaping () -> Void,
        presentationBridge: PaywallPresentationBridge = PaywallPresentationBridge(),
        onPresentationError: WorkflowPresentationErrorHandler? = nil,
        checkpointGateController: CheckpointWorkflowGateController? = nil
    ) {
        self.context = context
        self.purchaseHandler = purchaseHandler
        self.introEligibilityChecker = introEligibilityChecker
        self.showZeroDecimalPlacePrices = showZeroDecimalPlacePrices
        self.displayCloseButton = displayCloseButton
        self.onDismiss = onDismiss
        self._presentationBridge = .init(wrappedValue: presentationBridge)
        self.onPresentationError = onPresentationError
        self.checkpointGateController = checkpointGateController
        self._isAwaitingEntryGate = .init(
            initialValue: checkpointGateController != nil
                && context.workflow.initialBranch == nil
                && context.workflow.steps[context.workflow.initialStepId]?.gating?.isEnforced == true
        )
        self.customVariables = customVariables
        self._navigator = .init(wrappedValue: WorkflowNavigator(
            workflow: context.workflow,
            entryCheckpointIdentifier: context.entryCheckpointIdentifier,
            customVariables: customVariables,
            resolveBranch: purchaseHandler.resolveBranch
        ))
        self._stateStore = .init(
            wrappedValue: PaywallStateStore(declarations: Self.mergedStateDeclarations(in: context.workflow))
        )
        self._promoOfferCacheOwner = .init(wrappedValue: PromoOfferCacheOwner(
            cache: promoOfferCache ?? PaywallPromoOfferCache(
                subscriptionHistoryTracker: purchaseHandler.subscriptionHistoryTracker
            )
        ))
        let initialStepId = context.workflow.initialStepId
        var initialPresentationError: NSError?
        var initialPage: RenderedPage?
        var skeletonPage: RenderedPage?

        func page(showCloseButton: Bool, skeleton: Bool) -> RenderedPage? {
            return Self.renderedPage(
                from: context,
                stepId: initialStepId,
                showCloseButton: showCloseButton,
                introEligibilityChecker: introEligibilityChecker,
                packageInput: Self.buildPackageInput(
                    stepId: initialStepId,
                    context: context,
                    preferredPackage: nil,
                    showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
                ),
                skeleton: skeleton
            )
        }

        if context.workflow.initialBranch != nil {
            // The placeholder is not interactive, so a close button on it would not respond.
            skeletonPage = page(showCloseButton: false, skeleton: true)
        } else {
            initialPresentationError = Self.presentationError(for: initialStepId, in: context)
            initialPage = initialPresentationError == nil
                ? page(showCloseButton: displayCloseButton, skeleton: false)
                : nil
            if checkpointGateController != nil,
               context.workflow.steps[initialStepId]?.gating?.isEnforced == true {
                skeletonPage = page(showCloseButton: false, skeleton: true)
            }
        }
        self._skeletonPage = .init(wrappedValue: skeletonPage)
        self._presentationState = .init(
            initialValue: initialPresentationError.map {
                .displayingError(error: $0, behavior: .endFlow)
            } ?? .active
        )
        self._stepEventCoordinator = .init(
            wrappedValue: WorkflowStepEventCoordinator(
                workflow: context.workflow,
                traceId: context.traceId ?? UUID().uuidString,
                workflowBlobRef: context.workflowBlobRef,
                sink: { [purchaseHandler] event in purchaseHandler.track(event) }
            )
        )
        self._seenPages = .init(wrappedValue: initialPage.map { [$0] } ?? [])
        self._transitionState = .init(wrappedValue: .init(currentPage: initialPage))
    }

    /// Whether the first step is audience-routed, so nothing can be rendered until `initialTrigger` lands.
    private var resolvesInitialStep: Bool {
        return self.context.workflow.initialBranch != nil
    }

    /// Merged across all screens so a key declared on a screen the user has not reached yet is
    /// already seeded; sorted by id so a key two screens declare differently resolves the same way
    /// every time.
    static func mergedStateDeclarations(
        in workflow: PublishedWorkflow
    ) -> [String: PaywallComponent.StateDeclaration] {
        var merged: [String: PaywallComponent.StateDeclaration] = [:]
        for (_, screen) in workflow.screens.sorted(by: { $0.key < $1.key }) {
            merged.merge(screen.stateDeclarations ?? [:]) { first, _ in first }
        }
        return merged
    }

    var body: some View {
        PageActionsHost { pageActions in
            self.workflowBody(pageActions: pageActions)
        }
    }

    private func workflowBody(pageActions: PageActions) -> some View {
        let presentationID = self.presentationBridge.workflowPresentationID
        // Refresh the target without publishing a change to any of the mounted pages.
        pageActions.view = self

        return GeometryReader { proxy in
            let geometry = WorkflowTransitionGeometry(
                size: proxy.size,
                safeAreaInsets: proxy.safeAreaInsets,
                displayScale: self.displayScale
            )
            ZStack {
                // Render every seen page keyed by its stable per-step snapshot ID so SwiftUI
                // preserves each subtree's identity (and the state it owns) across navigation.
                // The current and outgoing pages animate; the rest stay mounted but hidden
                // off-screen, non-interactive.
                if !self.isAwaitingEntryGate {
                    ForEach(self.seenPages) { page in
                        self.seenPageView(for: page, geometry: geometry, pageActions: pageActions)
                    }
                }

                if let skeletonPage = self.skeletonPage {
                    self.skeletonPageView(for: skeletonPage, geometry: geometry, pageActions: pageActions)
                }

                self.workflowHeaderOverlay(geometry: geometry, pageActions: pageActions)
                    .zIndex(2)

            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Window size for window size condition evaluation (e.g. the
            // workflow header, which renders outside PaywallsV2View's own
            // measurement).
            .environment(\.paywallWindowSize, proxy.size)
            .transitionClipMask(geometry: geometry)
        }
        .allowsHitTesting(!self.transitionState.isTransitioning && !self.presentationState.hasFailed)
        .environment(\.nativePaywallInteractionEnabled,
                     !self.transitionState.isTransitioning && !self.presentationState.hasFailed)
        .workflowTransitionAnimationCompletion(
            progress: self.transitionState.progress,
            activeTransitionID: self.activeTransitionID,
            completion: self.finishTransition
        )
        .task(id: self.activeTransitionID) {
            guard let activeTransitionID = self.activeTransitionID else {
                return
            }

            await self.animateTransition(id: activeTransitionID)
        }
        .modifier(DisplayedOfferingRegistrationModifier(
            bridge: self.presentationBridge,
            offering: { self.transitionState.currentPage?.content.offering }
        ))
        // Re-emitted on every step change because navigator is @StateObject with @Published
        // currentStepId. The exit offer is resolved synchronously from the context's offerings on the
        // triggering step; when the user navigates away the value becomes nil, clearing
        // exitOfferOffering.
        .preference(
            key: WorkflowExitOfferPreferenceKey.self,
            value: self.currentExitOfferContext
        )
        // Write the exit offer directly via the binding injected by PresentingPaywallModifier.
        // This is more reliable than the preference key when the workflow is inside a sheet,
        // since preferences don't always propagate across presentation boundaries.
        // Must use exitOfferContext(for:currentStepId:), not context.exitOfferOffering, because
        // exitOfferOffering is not step-aware — it is non-nil for any step whenever configured.
        #if os(iOS) && !targetEnvironment(macCatalyst)
        .modifier(PresentationContextModifier(
            onWindowChange: { window, _ in
                if let scene = window?.windowScene {
                    self.presentationBridge.workflowSourceScene = scene
                }
            },
            onDismiss: self.presentationBridge.isHostedByPaywallViewController
                || self.presentationBridge.defersWorkflowDismissalConfirmation
                ? nil
                : self.presentationBridge.workflowDismissalConfirmation(for: presentationID)
        ))
        #endif
        .onAppear {
            self.handleAppear(pageActions: pageActions, presentationID: presentationID)
        }
        .onChangeOf(presentationID) { presentationID in
            guard self.presentationLifecycle == .active else { return }
            self.registerWorkflowCallbacks(presentationID: presentationID)
        }
        // This catches dismissal paths that do not pass through a workflow failure: close button,
        // post-purchase auto-dismiss, swipe-to-dismiss on a sheet, and programmatic parent dismiss.
        // Natural completion and late configuration failure track the same lifecycle before requesting dismissal
        // or showing an error; the coordinator's fire-once guards prevent duplicate events when this hook runs later.
        .onChangeOf(self.transitionState.currentPage?.id) { pageID in
            self.nativeButtonCoordinator?.activatePage(pageID)
        }
        .task(id: self.nativeButtonCoordinator.map(ObjectIdentifier.init)) {
            // Activate after SwiftUI connects the page state, including a host attached later.
            self.nativeButtonCoordinator?.activatePage(self.transitionState.currentPage?.id)
        }
        .onDisappear {
            guard presentationID == self.presentationBridge.workflowPresentationID else { return }
            pageActions.view = nil
            self.presentationLifecycle.hide()
            self.navigator.cancelDeferredBranchTrigger()
            self.checkpointGateController?.cancelEntry()
            self.nativeButtonCoordinator?.activatePage(nil)
            self.trackWorkflowDismissal(presentationID: presentationID)
            self.presentationBridge.workflowDidDisappear(presentationID: presentationID)
        }
        .onChangeOf(self.presentationBridge.hasPendingBackNavigationRequest) { isPending in
            guard isPending else { return }
            self.handlePendingBackNavigationRequest()
        }
        .onChangeOf(self.customVariables) { variables in
            self.navigator.updateCustomVariables(variables)
        }
        .onChangeOf(self.navigator.currentStepId) { _ in
            self.syncExitOfferBinding()
        }
        .task {
            guard self.resolvesInitialStep else { return }
            await self.navigator.waitForInitialStep()
            guard !Task.isCancelled else { return }
            self.startInitialStep()
        }
        // Workflow-level injection: every page (current, outgoing, and hidden-but-mounted) shares
        // this presentation session's state store. PaywallsV2View only creates its own store when
        // no store was injected from above (i.e. standalone presentation).
        .environment(\.paywallStateStore, self.stateStore)
        // Republish the shared store's snapshot to the whole workflow subtree. This view observes
        // `stateStore` via `@StateObject`, so a state update re-runs this body and refreshes the
        // values every page reads when re-resolving `state` conditions.
        .environment(\.paywallStateValues, self.stateStore.values)
        .environment(\.paywallStateDefaults, self.stateStore.defaults)
        // The external presenter owns the error, so don't show the built-in alert too.
        .displayError(
            self.onPresentationError == nil ? self.workflowPresentationError : .constant(nil),
            localeOverride: self.purchaseHandler.preferredLocaleOverride,
            onDismiss: {
                if self.presentationState.hasFailed {
                    self.onDismiss()
                }
            }
        )
        .modifier(PaywallURLEventsModifier(purchaseHandler: self.purchaseHandler))
        .onReceive(self.purchaseHandler.$actionTypeInProgress.dropFirst()) { action in
            self.handlePurchaseActionChange(action)
        }
        .onReceive(self.purchaseHandler.$sessionPurchaseResult.dropFirst()) { result in
            self.handleSessionPurchaseResult(result)
        }
        .onReceive(self.purchaseHandler.$restoredCustomerInfo.dropFirst()) { restoreResult in
            self.handleRestoredCustomerInfo(restoreResult)
        }
        .onChangeOf(self.pendingOperationCompletion) { completion in
            self.completeOperationAfterCallbacks(completion)
        }
    }

    // MARK: - Helpers

    private var displayedPages: [DisplayedPage] {
        return [
            self.transitionState.outgoingPage.map { .init(role: .outgoing, page: $0) },
            self.transitionState.currentPage.map { .init(role: .current, page: $0) }
        ]
        .compactMap { $0 }
    }

    private var headerTransition: WorkflowHeaderTransition {
        return .init(
            currentHeader: self.transitionState.currentPage?.headerComponent,
            outgoingHeader: self.transitionState.outgoingPage?.headerComponent
        )
    }

    private var shouldRenderWorkflowHeaderOverlay: Bool {
        return self.transitionState.isTransitioning && self.headerTransition.shouldRenderOverlay
    }

    @ViewBuilder
    private func skeletonPageView(
        for page: RenderedPage,
        geometry: WorkflowTransitionGeometry,
        pageActions: PageActions
    ) -> some View {
        #if !os(tvOS)
        self.pageView(for: page, isActive: false, pageActions: pageActions)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .transitionClipMask(geometry: geometry)
            .redacted(reason: .placeholder)
            .environment(\.workflowSkeletonShimmerEnabled, true)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .zIndex(1)
        #endif
    }

    @ViewBuilder
    private func seenPageView(
        for page: RenderedPage,
        geometry: WorkflowTransitionGeometry,
        pageActions: PageActions
    ) -> some View {
        // current and outgoing animate; every other seen page stays mounted but hidden off-screen
        // so its state is preserved until the user returns to it.
        let isCurrent = page.id == self.transitionState.currentPage?.id
        let isOutgoing = page.id == self.transitionState.outgoingPage?.id
        let isHidden = !isCurrent && !isOutgoing
        let transitionRole: WorkflowPageTransitionState<RenderedPage>.PageRole =
            isOutgoing ? .outgoing : .current
        let translation = self.transitionState.translation(
            for: transitionRole,
            geometry: geometry,
            isHidden: isHidden
        )

        self.pageView(for: page, isActive: isCurrent, pageActions: pageActions)
            .environment(\.nativePaywallPageID, page.id)
            .environment(
                \.workflowRenderingContext,
                WorkflowRenderingContext(
                    pageTransition: .init(
                        pageOffset: translation.offset,
                        headerButtonOpacity: isHidden
                            ? 0
                            : self.transitionState.headerButtonOpacity(
                                for: transitionRole,
                                headerTransition: self.headerTransition
                            ),
                        // Hidden pages are not part of the animation; only the current/outgoing
                        // pair should see the transition flag so they don't react to it off-screen.
                        isTransitioning: isHidden ? false : self.transitionState.isTransitioning
                    ),
                    pageHeaderSuppressed: self.shouldRenderWorkflowHeaderOverlay,
                    canNavigateBack: self.navigator.canNavigateBack
                )
            )
            .workflowPageSlide(geometry: geometry, translation: translation, isHidden: isHidden)
            .zIndex(isHidden ? -1 : self.transitionState.zIndex(for: transitionRole))
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
    }

    private func pageView(for page: RenderedPage, isActive: Bool, pageActions: PageActions) -> some View {
        PaywallsV2View(
            paywallComponents: page.content.paywallComponents,
            offering: page.content.renderingOffering,
            purchaseHandler: self.purchaseHandler,
            introEligibilityChecker: self.introEligibilityChecker,
            showZeroDecimalPlacePrices: self.showZeroDecimalPlacePrices,
            workflowDefaultPackage: page.effectiveWorkflowPackageContext?.selectedPackage,
            workflowPackages: page.effectiveWorkflowPackageContext?.packages,
            workflowPromoOfferProductCodes: page.effectiveWorkflowPackageContext?.promoOfferCodesByPackageId,
            displayCloseButton: page.showCloseButton,
            onDismiss: pageActions.onDismiss,
            closeWorkflowAction: pageActions.closeWorkflow,
            failedToLoadFont: pageActions.failedToLoadFont,
            colorScheme: self.colorScheme,
            promoOfferCache: self.promoOfferCacheOwner.cache,
            introEligibilityContext: page.introOfferEligibilityContext,
            selectedPackageContextOverride: page.packageContext,
            // Drives per-visit paywall_viewed / paywall_close: this page is the current workflow step.
            isActiveWorkflowPage: isActive,
            // Gates paywall events: steps tagged as paywalls report; untagged steps fall back to the
            // single-step-fallback rule.
            workflowScreenType: page.screenType,
            // Workflow purchase attribution, orthogonal to the screen_type gate.
            workflowId: self.context.workflow.id,
            stepId: page.stepId,
            workflowStepType: page.stepType,
            traceId: self.stepEventCoordinator.traceId,
            flowEventNames: .init(flowName: self.context.workflow.displayName, screenName: page.screenName),
            isWorkflowSingleStepFallback: page.isSingleStepFallback
        )
        .environment(\.workflowPackageContext, page.effectiveWorkflowPackageContext)
        .environment(\.workflowTriggerAction, pageActions.triggerAction)
        .environment(\.workflowNavigateBackHandler, pageActions.navigateBack)
    }

    @ViewBuilder
    private func workflowHeaderOverlay(geometry: WorkflowTransitionGeometry, pageActions: PageActions) -> some View {
        if self.shouldRenderWorkflowHeaderOverlay {
            ZStack(alignment: .top) {
                ForEach(self.displayedPages) { displayedPage in
                    if displayedPage.page.headerComponent != nil {
                        WorkflowHeaderOverlayPageView(
                            page: displayedPage.page,
                            purchaseHandler: self.purchaseHandler,
                            introEligibilityChecker: self.introEligibilityChecker,
                            introOfferEligibilityContext: displayedPage.page.introOfferEligibilityContext,
                            paywallPromoOfferCache: self.promoOfferCacheOwner.cache,
                            showZeroDecimalPlacePrices: self.showZeroDecimalPlacePrices,
                            onDismiss: pageActions.onDismiss,
                            closeWorkflowAction: pageActions.closeWorkflow,
                            failedToLoadFont: pageActions.failedToLoadFont,
                            colorScheme: self.colorScheme,
                            horizontalSizeClass: self.horizontalSizeClass,
                            headerOpacity: self.transitionState.headerButtonOpacity(
                                for: displayedPage.role,
                                headerTransition: self.headerTransition
                            ),
                            canNavigateBack: self.navigator.canNavigateBack
                        )
                        .zIndex(displayedPage.role == .current ? 1 : 0)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .transitionClipMask(geometry: geometry)
            .environment(\.safeAreaInsets, geometry.safeAreaInsets)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }

    private func closeWorkflow() {
        guard self.presentationLifecycle != .ended else { return }
        self.presentationLifecycle = .ended
        self.navigator.cancelDeferredBranchTrigger()
        self.checkpointGateController?.cancelPendingWork()
        self.onDismiss()
    }

    private func handleDismiss(dismissalReason: WorkflowDismissalReason = .close) {
        guard !self.transitionState.isTransitioning, self.presentationLifecycle == .active else {
            return
        }

        self.navigator.cancelDeferredBranchTrigger()
        self.checkpointGateController?.cancelEntry()
        let hasUnresolvedGate = self.checkpointGateController?.hasUnresolvedGate ?? false
        switch Self.dismissalAction(
            canNavigateBack: self.navigator.canNavigateBack,
            hasPurchasedInSession: self.purchaseHandler.hasPurchasedInSession,
            hasUnresolvedGate: hasUnresolvedGate,
            dismissalReason: dismissalReason
        ) {
        case let .dismissWorkflow(reason):
            if self.purchaseHandler.hasPurchasedInSession && !hasUnresolvedGate {
                self.completeAndDismiss()
                return
            }
            if reason == .navigatedBack {
                self.workflowDismissalObserver?(.navigatedBack)
            }
            self.closeWorkflow()
        case .navigateBack:
            let fromStep = self.navigator.currentStep
            guard let destination = self.navigator.backNavigationDestination else {
                return
            }
            self.enterThroughGate(step: destination.step) {
                guard Self.presentationError(for: destination.step.id, in: self.context) == nil,
                      let page = self.renderedPageForBackNavigation(stepId: destination.step.id) else {
                    self.failWorkflowPresentation(for: destination.step.id)
                    return
                }

                self.navigator.navigateBack()
                self.stepEventCoordinator.trackTransition(
                    from: fromStep,
                    to: destination.step,
                    renderedPageIsNil: false,
                    entryReason: .back
                )
                self.startTransition(to: page, direction: .back)
            }
        }
    }

    /// `nil` until a step is on screen: while the initial branch resolves, `currentStepId` is only the
    /// fallback and its exit offer belongs to a screen the user may never reach.
    private var currentExitOfferContext: WorkflowExitOfferContext? {
        guard !self.presentationState.hasFailed, self.transitionState.currentPage != nil else {
            return nil
        }
        return Self.exitOfferContext(for: self.context, currentStepId: self.navigator.currentStepId)
    }

    private func handlePendingBackNavigationRequest() {
        guard self.presentationBridge.takePendingBackNavigationRequest(
            isTransitioning: self.transitionState.isTransitioning
        ) else {
            return
        }

        self.presentationState = .active
        self.handleDismiss(dismissalReason: .navigatedBack)
    }

    private func handleAppear(pageActions: PageActions, presentationID: UUID) {
        guard self.presentationLifecycle != .ended, !self.hasCompletedWorkflowInSession else { return }
        self.presentationLifecycle = .active
        pageActions.view = self
        self.registerWorkflowCallbacks(presentationID: presentationID)
        switch self.presentationState {
        case .displayingError(_, .endFlow):
            self.exitOfferOfferingBinding.wrappedValue = nil
            self.reportPresentationError(for: self.navigator.currentStepId)
            return
        case .failureReported:
            self.exitOfferOfferingBinding.wrappedValue = nil
            return
        case .active, .displayingError(_, .keepCurrentScreen):
            break
        }
        let deferredCompletion = self.checkpointGateController?.applyDeferredOperation() ?? .none
        if deferredCompletion != .none {
            self.pendingOperationCompletion = deferredCompletion
        }
        if self.checkpointGateController?.status == .passed {
            self.pendingOperationCompletion = .completeGate
            self.completeOperationAfterCallbacks(.completeGate)
            return
        }
        if self.pendingOperationCompletion != .none {
            self.completeOperationAfterCallbacks(self.pendingOperationCompletion)
            return
        }
        if self.resolvesInitialStep, self.transitionState.currentPage == nil {
            self.checkpointGateController?.markInitialBranchPending()
        }
        guard self.resolvesEntryGate() else { return }
        self.syncExitOfferBinding()
        self.stepEventCoordinator.trackInitialStep(
            self.navigator.currentStep,
            hasRenderedPage: self.transitionState.currentPage != nil
        )
    }

    private func handlePurchaseActionChange(_ action: PurchaseHandler.ActionType?) {
        guard action != nil else { return }
        self.pendingOperationCompletion = .none
        self.checkpointGateController?.beginOperation(appUserID: self.purchaseHandler.appUserID)
    }

    private func handleSessionPurchaseResult(_ result: PaywallPurchaseResult?) {
        guard case let .purchased(_, customerInfo)? = result else { return }
        self.completeCheckpointOperation(customerInfo: customerInfo, isPurchase: true)
    }

    private func handleRestoredCustomerInfo(_ restoreResult: PurchaseHandler.RestoreResult?) {
        guard let restoreResult else { return }
        self.completeCheckpointOperation(customerInfo: restoreResult.customerInfo, isPurchase: false)
    }

    private func syncExitOfferBinding() {
        self.exitOfferOfferingBinding.wrappedValue = self.currentExitOfferContext?.exitOfferOffering
    }

    // MARK: - Workflow step event tracking

    // Emission state and gating (trace id, fire-once, "only if a page rendered") live in
    // `WorkflowStepEventCoordinator`, unit tested in `WorkflowStepEventCoordinatorTests`. The view only
    // forwards its lifecycle/navigation signals to the coordinator: initial step on `onAppear`, forward/back
    // in the navigation handlers, and terminal completion on `onDisappear`. UIKit can also signal
    // dismissal through the presentation bridge before notifying its delegate.

    static func exitOfferContext(
        for context: WorkflowContext,
        currentStepId: String
    ) -> WorkflowExitOfferContext? {
        return context.exitOfferContext(forStepId: currentStepId)
    }

    private func completeAndDismiss() {
        guard self.presentationLifecycle == .active,
              self.checkpointGateController?.hasUnresolvedGate != true else { return }
        self.purchaseHandler.markPaywallCompleted()
        self.hasCompletedWorkflowInSession = true
        self.workflowCompletedInSessionBinding.wrappedValue = true
        // Enqueue terminal analytics before the host observes dismissal.
        self.trackCurrentWorkflowLeft()
        self.closeWorkflow()
    }

    /// Finishes the current step and, unless purchase or restore completed this presentation, records
    /// workflow abandonment. Called on natural completion, when the paywall goes away, and when a reached
    /// step is found to be unservable.
    @discardableResult
    private func trackCurrentWorkflowLeft() -> Bool {
        let hasRenderedPage = self.transitionState.currentPage != nil
        let completedInSession = self.completedInSession
        self.stepEventCoordinator.trackTerminalCompletion(
            currentStep: self.navigator.currentStep,
            hasRenderedPage: hasRenderedPage
        )
        self.stepEventCoordinator.trackAbandonment(
            currentStep: self.navigator.currentStep,
            hasRenderedPage: hasRenderedPage,
            hasCompletedInSession: completedInSession
        )
        return completedInSession
    }

    private var completedInSession: Bool {
        return Self.hasCompletedInSession(
            hasPurchasedInSession: self.purchaseHandler.hasPurchasedInSession,
            hasCompletedWorkflowInSession: self.hasCompletedWorkflowInSession ||
                self.workflowCompletedInSessionBinding.wrappedValue,
            hasUnresolvedGate: self.checkpointGateController?.hasUnresolvedGate ?? false
        )
    }

    private func registerWorkflowCallbacks(presentationID: UUID) {
        self.presentationBridge.workflowDidAppear(
            presentationID: presentationID, onCompletion: self.completeAndDismiss
        ) {
            self.trackCurrentWorkflowLeft()
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if self.presentationBridge.isHostedByPaywallViewController {
            self.presentationBridge.registerWorkflowDismissalSource(for: presentationID) {
                self.currentWorkflowDismissalSource
            }
        }
        #endif
    }

    private func trackWorkflowDismissal(presentationID: UUID) {
        guard presentationID == self.presentationBridge.workflowPresentationID else { return }
        self.trackCurrentWorkflowLeft()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if let source = self.currentWorkflowDismissalSource,
           let work = self.purchaseHandler.makeFlowDismissalHandler(
               presentationContext: self.presentationBridge.workflowSourceScene.map { PresentationContext(scene: $0) },
               source: source
           ) {
            self.presentationBridge.stageSwiftUIWorkflowDismissal(for: presentationID, work)
        }
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private var currentWorkflowDismissalSource: StandardCheckpointCoordinator.FlowDismissalSource? {
        guard !self.completedInSession, !self.presentationState.hasFailed,
              let page = self.transitionState.currentPage else { return nil }
        return .flow(fromPaywall: PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: page.screenType,
            isSingleStepFallback: page.isSingleStepFallback
        ))
    }
    #endif

    /// Whether the workflow reached a natural completion (so dismissing it is not an abandonment).
    /// Purchase state is kept as a fallback, while restore-driven completion comes from the presenter
    /// only when restore actually dismisses the workflow.
    static func hasCompletedInSession(
        hasPurchasedInSession: Bool,
        hasCompletedWorkflowInSession: Bool,
        hasUnresolvedGate: Bool = false
    ) -> Bool {
        return !hasUnresolvedGate && (hasPurchasedInSession || hasCompletedWorkflowInSession)
    }

    static func dismissalAction(
        canNavigateBack: Bool,
        hasPurchasedInSession: Bool,
        hasUnresolvedGate: Bool = false,
        dismissalReason: WorkflowDismissalReason = .close
    ) -> DismissalAction {
        // After a purchase, always close the whole workflow regardless of back stack —
        // navigating back to a previous step post-purchase would be confusing and
        // could allow the user to purchase again. A purchase that left a gate unresolved completed nothing.
        let hasCompletedPurchase = hasPurchasedInSession && !hasUnresolvedGate
        guard canNavigateBack, !hasCompletedPurchase else {
            let reason: WorkflowDismissalReason = hasUnresolvedGate ? .navigatedBack : dismissalReason
            return .dismissWorkflow(hasCompletedPurchase ? .close : reason)
        }

        return .navigateBack
    }

    func handleTriggeredNavigation(componentId: String, retryAfterRefresh: (() -> Void)? = nil) -> Bool {
        guard !self.transitionState.isTransitioning else {
            return false
        }

        let fromStep = self.navigator.currentStep
        let canNavigate = self.presentationLifecycle == .active
            && self.checkpointGateController?.entryTask == nil
            && !(fromStep.map { self.checkpointGateController?.blocksForwardNavigation(step: $0) == true } ?? false)
        if canNavigate, let retryAfterRefresh,
           self.navigator.deferBranchTriggerIfRefreshing(componentId: componentId, perform: retryAfterRefresh) {
            return true
        }

        // Resolve and validate the destination before mutating the navigator. A malformed reached
        // step is a configuration error, not a transition to an empty workflow page.
        guard let destination = self.navigator.triggerActionDestination(componentId: componentId) else {
            return false
        }

        // Consume workflow triggers while a read is pending, leaving ordinary back actions available.
        guard canNavigate else { return true }
        self.navigator.cancelDeferredBranchTrigger()

        #if RC_CPU_MEASUREMENT
        WorkflowNavigationCPU.begin(destination: destination.step.id)
        #endif
        self.enterThroughGate(step: destination.step) {
            self.navigateForward(to: destination, from: fromStep)
        }
        return true
    }

    private func navigateForward(to destination: WorkflowForwardNavigationDestination, from fromStep: WorkflowStep?) {
        guard Self.presentationError(for: destination.step.id, in: self.context) == nil else {
            self.failWorkflowPresentation(for: destination.step.id)
            return
        }

        guard let page = self.renderedPageForForwardNavigation(
            stepId: destination.step.id,
            canNavigateBack: destination.canNavigateBackAfterNavigation,
            carryForwardPackage: self.transitionState.currentPage?.packageContext.package
        ) else {
            self.failWorkflowPresentation(for: destination.step.id)
            return
        }

        guard let nextStep = self.navigator.navigateForward(to: destination.step.id) else {
            return
        }

        self.stepEventCoordinator.trackTransition(
            from: fromStep,
            to: nextStep,
            renderedPageIsNil: false,
            entryReason: .forward
        )
        self.startTransition(to: page, direction: .forward)
    }

    private func startTransition(
        to page: RenderedPage?,
        direction: WorkflowPageTransitionState<RenderedPage>.Direction
    ) {
        if let page, !self.seenPages.contains(where: { $0.stepId == page.stepId }) {
            self.seenPages.append(page)
        }
        self.transitionState.beginTransition(to: page, direction: direction)

        guard self.transitionState.isTransitioning else {
            self.activeTransitionID = nil
            return
        }

        let transitionID = UUID()
        self.activeTransitionID = transitionID
    }

    @MainActor
    private func animateTransition(id transitionID: UUID) async {
        guard self.activeTransitionID == transitionID,
              self.transitionState.isTransitioning else {
            return
        }

        guard !self.reduceMotion else {
            self.transitionState.advanceAnimation()
            self.finishTransition(id: transitionID)
            return
        }

        do {
            // SwiftUI needs one committed frame with both page snapshots at their
            // initial offsets. Starting the animation from the tap handler can skip
            // straight to the final offset, leaving only child component transitions visible.
            try await Task.sleep(nanoseconds: Constants.transitionStartDelayNanoseconds)
        } catch {
            return
        }

        guard self.activeTransitionID == transitionID else {
            return
        }

        withAnimation(.easeInOut(duration: Constants.transitionDuration)) {
            self.transitionState.advanceAnimation()
        }
    }

    private func finishTransition(id: UUID) {
        guard self.activeTransitionID == id else {
            return
        }

        self.transitionState.completeTransition()
        #if RC_CPU_MEASUREMENT
        WorkflowNavigationCPU.end(destination: self.transitionState.currentPage?.stepId)
        #endif
        self.activeTransitionID = nil
        self.handlePendingBackNavigationRequest()
    }

    private static func renderedPage(
        from context: WorkflowContext,
        stepId: String,
        showCloseButton: Bool,
        introEligibilityChecker: TrialOrIntroEligibilityChecker,
        packageInput: RenderedPagePackageInput,
        skeleton: Bool = false
    ) -> RenderedPage? {
        guard let step = context.workflow.steps[stepId],
              let screenId = step.screenId,
              let screen = context.workflow.screens[screenId] else {
            return nil
        }

        var paywallComponents = WorkflowScreenMapper.toPaywallComponents(
            screen: screen,
            uiConfig: context.uiConfig,
            paywallId: screenId
        )
        #if !os(tvOS)
        if skeleton {
            paywallComponents = .init(
                uiConfig: paywallComponents.uiConfig,
                data: WorkflowSkeleton.transform(
                    paywallComponents.data,
                    colors: paywallComponents.uiConfig.app.colors
                )
            )
        }
        #endif
        return .init(
            stepId: stepId,
            content: .init(
                paywallComponents: paywallComponents,
                baseOffering: context.offering(for: step)
            ),
            stepType: step.type,
            screenType: step.stepScreenType,
            screenName: screen.name,
            isSingleStepFallback: stepId == context.workflow.singleStepFallbackId,
            headerComponent: screen.componentsConfig.base.header,
            showCloseButton: showCloseButton,
            introOfferEligibilityContext: .init(introEligibilityChecker: introEligibilityChecker),
            packageContext: packageInput.packageContext,
            effectiveWorkflowPackageContext: packageInput.effectiveWorkflowPackageContext
        )
    }

    /// A reached step must have a screen, and any offering it declares must be available, before it is made
    /// current. Steps without an offering are valid content-only pages. This preserves the current page while
    /// presenting a configuration error instead of replacing it with a blank view.
    static func presentationError(for stepId: String, in context: WorkflowContext) -> NSError? {
        guard let step = context.workflow.steps[stepId] else {
            return WorkflowPresentationError.stepNotFound(
                stepID: stepId,
                workflowID: context.workflow.id
            ) as NSError
        }
        guard let screenId = step.screenId else {
            return WorkflowPresentationError.missingScreenIdentifier(
                stepID: step.id,
                workflowID: context.workflow.id
            ) as NSError
        }
        guard context.workflow.screens[screenId] != nil else {
            return WorkflowPresentationError.screenNotFound(
                screenID: screenId,
                workflowID: context.workflow.id
            ) as NSError
        }
        guard let offeringIdentifier = context.workflow.offeringIdentifier(for: step) else {
            return nil
        }
        guard context.offering(for: step) != nil else {
            return WorkflowPresentationError.offeringNotFound(
                offeringID: offeringIdentifier,
                stepID: step.id,
                workflowID: context.workflow.id
            ) as NSError
        }

        return nil
    }

    static func buildPackageInput(
        stepId: String,
        context: WorkflowContext,
        preferredPackage: Package?,
        showZeroDecimalPlacePrices: Bool
    ) -> RenderedPagePackageInput {
        let effective = context.effectivePackageContext(for: stepId, preferring: preferredPackage)

        guard let effective else {
            return .init(
                packageContext: .init(
                    package: nil,
                    variableContext: .init(packages: [], showZeroDecimalPlacePrices: showZeroDecimalPlacePrices)
                ),
                effectiveWorkflowPackageContext: nil
            )
        }

        return .init(
            packageContext: .init(
                package: effective.selectedPackage,
                variableContext: .init(
                    packages: effective.packages,
                    showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
                )
            ),
            effectiveWorkflowPackageContext: effective
        )
    }

    private func renderedPageForBackNavigation(stepId: String) -> RenderedPage? {
        // Back navigation always targets a previously-seen step, so its page is already mounted.
        // Returning that same instance keeps its subtree (and the state it owns) intact.
        guard let seenPage = self.seenPages.first(where: { $0.stepId == stepId }) else {
            return nil
        }

        return seenPage
    }

    private func renderedPageForForwardNavigation(
        stepId: String,
        canNavigateBack: Bool,
        carryForwardPackage: Package?
    ) -> RenderedPage? {
        // Revisiting a seen step reuses its existing page so SwiftUI keeps the subtree (and the
        // state it owns, e.g. a tab/toggle selection) instead of rebuilding it.
        if let seenPage = self.seenPages.first(where: { $0.stepId == stepId }) {
            return seenPage
        }

        return Self.renderedPage(
            from: self.context,
            stepId: stepId,
            showCloseButton: !canNavigateBack && self.displayCloseButton,
            introEligibilityChecker: self.introEligibilityChecker,
            packageInput: Self.buildPackageInput(
                stepId: stepId,
                context: self.context,
                preferredPackage: carryForwardPackage,
                showZeroDecimalPlacePrices: self.showZeroDecimalPlacePrices
            )
        )
    }

    /// Builds the first page from `initialTrigger`, replacing the skeleton. `.task` re-runs when the
    /// view reappears but the back stack survives, so building twice would leave `seenPages` holding
    /// only this step and break back navigation.
    private func startInitialStep() {
        guard self.presentationLifecycle == .active,
              !self.hasCompletedWorkflowInSession,
              self.transitionState.currentPage == nil,
              !self.presentationState.hasFailed else { return }

        let stepId = self.navigator.currentStepId
        guard let step = self.navigator.currentStep else { return }
        self.enterThroughGate(step: step) {
            self.renderInitialStep(stepId: stepId)
        }
    }

    private func renderInitialStep(stepId: String) {
        self.skeletonPage = nil
        guard Self.presentationError(for: stepId, in: self.context) == nil,
              let page = self.renderedPageForForwardNavigation(
                  stepId: stepId,
                  canNavigateBack: false,
                  carryForwardPackage: nil
              ) else {
            self.failWorkflowPresentation(for: stepId)
            return
        }

        self.seenPages = [page]
        self.transitionState = .init(currentPage: page)
        self.syncExitOfferBinding()
        self.stepEventCoordinator.trackInitialStep(self.navigator.currentStep, hasRenderedPage: true)
    }

    // MARK: - Checkpoint gate

    /// Keeps the initial page hidden until its gate read finishes.
    private func resolvesEntryGate() -> Bool {
        guard self.isAwaitingEntryGate, let step = self.navigator.currentStep else { return true }
        guard self.checkpointGateController?.entryTask == nil else { return false }
        self.enterThroughGate(step: step) {
            self.isAwaitingEntryGate = false
            self.skeletonPage = nil
            self.syncExitOfferBinding()
            self.stepEventCoordinator.trackInitialStep(step, hasRenderedPage: true)
        }
        return false
    }

    /// Marks passage blocked synchronously, then reads entitlements for this visit and this identity.
    private func enterThroughGate(step: WorkflowStep, enter: @escaping @MainActor () -> Void) {
        guard let controller = self.checkpointGateController else {
            enter()
            return
        }
        controller.enter(
            step: step,
            customerInfo: { try await self.purchaseHandler.customerInfo() },
            appUserID: { self.purchaseHandler.appUserID },
            canApplyResult: { self.presentationLifecycle == .active },
            completion: { decision in
                if decision == .passed {
                    if self.isAwaitingEntryGate {
                        self.seenPages = []
                        self.transitionState = .init(currentPage: nil)
                    }
                    self.completeCheckpointGate()
                } else {
                    enter()
                }
            }
        )
    }

    private func completeOperationAfterCallbacks(_ completion: WorkflowOperationCompletion) {
        guard completion != .none else { return }
        // Schedule from the view update, after purchase/restore preferences can reach host callbacks.
        DispatchQueue.main.async {
            guard self.presentationLifecycle == .active,
                  self.pendingOperationCompletion == completion,
                  self.checkpointGateController?.hasUnresolvedGate != true else { return }
            self.pendingOperationCompletion = .none
            switch completion {
            case .none:
                break
            case .dismissWorkflow:
                self.handleDismiss()
            case .completeGate:
                self.completeCheckpointGate()
            }
        }
    }

    private func completeCheckpointGate() {
        guard self.presentationLifecycle == .active else { return }
        self.isAwaitingEntryGate = false
        self.skeletonPage = nil
        self.completeAndDismiss()
    }

    private func completeCheckpointOperation(customerInfo: CustomerInfo, isPurchase: Bool) {
        guard self.presentationLifecycle != .ended else { return }
        self.pendingOperationCompletion = self.checkpointGateController?.completeOperation(
            customerInfo: customerInfo,
            appUserID: self.purchaseHandler.appUserID,
            isPresentationHidden: self.presentationLifecycle == .hidden,
            isPurchase: isPurchase
        ) ?? (isPurchase ? .dismissWorkflow : .none)
    }

    private func failWorkflowPresentation(for stepId: String) {
        let error = Self.presentationError(for: stepId, in: self.context) ?? ErrorCode.configurationError as NSError
        let behavior: WorkflowPresentationErrorBehavior = self.transitionState.currentPage == nil
            ? .endFlow
            : .keepCurrentScreen
        switch behavior {
        case .endFlow:
            guard self.presentationState.canReportPresentationError else { return }
            self.trackCurrentWorkflowLeft()
            self.exitOfferOfferingBinding.wrappedValue = nil
        case .keepCurrentScreen:
            break
        }
        self.reportPresentationError(error, for: stepId, behavior: behavior)
    }

    private var workflowPresentationError: Binding<NSError?> {
        return .init(
            get: { self.presentationState.error },
            set: { error in
                self.presentationState.updateError(error)
            }
        )
    }

    private func reportPresentationError(for stepId: String) {
        guard let error = self.presentationState.error,
              let behavior = self.presentationState.errorBehavior else { return }

        self.reportPresentationError(error, for: stepId, behavior: behavior)
    }

    private func reportPresentationError(
        _ error: NSError,
        for stepId: String,
        behavior: WorkflowPresentationErrorBehavior
    ) {
        let message = Strings.workflow_paywall_invalid_state(
            currentStepId: stepId,
            screenId: self.context.workflow.steps[stepId]?.screenId
        )
        Logger.error("\(message): \(error.localizedDescription)")
        if let onPresentationError = self.onPresentationError {
            if behavior == .endFlow {
                self.presentationState = .failureReported
            }
            onPresentationError(error, behavior)
        } else {
            self.presentationState = .displayingError(error: error, behavior: behavior)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct RenderedPage: Identifiable {
    let id = UUID()
    let stepId: String
    let content: CurrentStepContent
    let stepType: String
    /// The step's `screen_type` classification (`nil` when the backend did not tag it). Drives whether
    /// this page reports paywall events. See `PaywallsV2View.shouldTrackPaywallEvents`.
    let screenType: [String]?
    let screenName: String?
    /// Whether this step is the workflow's `singleStepFallbackId`. Only used to gate paywall events on
    /// untagged steps (`nil` `screenType`), restoring the structural fallback-step-only rule.
    let isSingleStepFallback: Bool
    let headerComponent: PaywallComponent.HeaderComponent?
    let showCloseButton: Bool
    /// Page-scoped so late async eligibility checks cannot overwrite another workflow step.
    let introOfferEligibilityContext: IntroOfferEligibilityContext
    let packageContext: PackageContext
    let effectiveWorkflowPackageContext: WorkflowPackageContext?
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct DisplayedPage: Identifiable {
    let role: WorkflowPageTransitionState<RenderedPage>.PageRole
    let page: RenderedPage

    var id: UUID { self.page.id }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct CurrentStepContent {

    let paywallComponents: Offering.PaywallComponents
    let offering: Offering?
    /// Rendering requires an offering even for content-only screens, which use a package-less placeholder.
    let renderingOffering: Offering

    init(paywallComponents: Offering.PaywallComponents, baseOffering: Offering?) {
        let renderingOffering = WorkflowContext.renderingOffering(
            baseOffering: baseOffering, paywallComponents: paywallComponents
        )
        self.paywallComponents = paywallComponents
        self.offering = baseOffering.map { _ in renderingOffering }
        self.renderingOffering = renderingOffering
    }

}

/// A workflow configuration problem presented to the customer. Its code stays compatible with the SDK
/// configuration error.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private enum WorkflowPresentationError: Error {

    case stepNotFound(stepID: String, workflowID: String)
    case missingScreenIdentifier(stepID: String, workflowID: String)
    case screenNotFound(screenID: String, workflowID: String)
    case offeringNotFound(offeringID: String, stepID: String, workflowID: String)

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPresentationError: CustomNSError {

    static let errorDomain = ErrorCode.errorDomain
    var errorCode: Int { return ErrorCode.configurationError.rawValue }

    var errorUserInfo: [String: Any] {
        return [NSLocalizedDescriptionKey: self.description]
    }

    private var description: String {
        switch self {
        case let .stepNotFound(stepID, workflowID):
            return "Step '\(stepID)' not found in workflow '\(workflowID)'."
        case let .missingScreenIdentifier(stepID, workflowID):
            return "Step '\(stepID)' has no screen_id in workflow '\(workflowID)'."
        case let .screenNotFound(screenID, workflowID):
            return "Screen '\(screenID)' not found in workflow '\(workflowID)'."
        case let .offeringNotFound(offeringID, stepID, workflowID):
            return "Offering '\(offeringID)' not found for step '\(stepID)' of workflow '\(workflowID)'. " +
                "The offering is either missing from the offerings response, or was dropped because none of " +
                "its packages resolved to a product fetched from the store. Check the logs for a " +
                "\"No packages could be found for offering\" log message."
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class WorkflowHeaderOverlayStateManager: ObservableObject {
    let state: Result<PaywallState, Error>

    init(state: Result<PaywallState, Error>) {
        self.state = state
    }
}

/// Rebuilds a full `PaywallState` purely to render the page's header in the transition overlay.
/// This is heavier than reusing the page's own state, but it only lives for the duration of a
/// page transition, so the cost is bounded and not on the steady-state render path.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct WorkflowHeaderOverlayPageView: View {

    @StateObject private var stateManager: WorkflowHeaderOverlayStateManager

    @Environment(\.paywallWindowSize)
    private var paywallWindowSize

    @Environment(\.customPaywallVariables)
    private var customVariables

    private let page: RenderedPage
    private let purchaseHandler: PurchaseHandler
    private let introOfferEligibilityContext: IntroOfferEligibilityContext
    private let paywallPromoOfferCache: PaywallPromoOfferCache
    private let uiConfigProvider: UIConfigProvider
    private let onDismiss: () -> Void
    private let closeWorkflowAction: () -> Void
    private let horizontalSizeClass: UserInterfaceSizeClass?
    private let headerOpacity: CGFloat
    private let canNavigateBack: Bool

    init(
        page: RenderedPage,
        purchaseHandler: PurchaseHandler,
        introEligibilityChecker: TrialOrIntroEligibilityChecker,
        introOfferEligibilityContext: IntroOfferEligibilityContext,
        paywallPromoOfferCache: PaywallPromoOfferCache,
        showZeroDecimalPlacePrices: Bool,
        onDismiss: @escaping () -> Void,
        closeWorkflowAction: @escaping () -> Void,
        failedToLoadFont: @escaping UIConfigProvider.FailedToLoadFont,
        colorScheme: ColorScheme,
        horizontalSizeClass: UserInterfaceSizeClass?,
        headerOpacity: CGFloat,
        canNavigateBack: Bool
    ) {
        let paywallComponents = page.content.paywallComponents
        let uiConfigProvider = UIConfigProvider(
            uiConfig: paywallComponents.uiConfig,
            failedToLoadFont: failedToLoadFont,
            automaticallyScaleFontSize: paywallComponents.data.automaticallyScaleFontSize
        )

        self.page = page
        self.purchaseHandler = purchaseHandler
        self.introOfferEligibilityContext = introOfferEligibilityContext
        self.paywallPromoOfferCache = paywallPromoOfferCache
        self.uiConfigProvider = uiConfigProvider
        self.onDismiss = onDismiss
        self.closeWorkflowAction = closeWorkflowAction
        self.horizontalSizeClass = horizontalSizeClass
        self.headerOpacity = headerOpacity
        self.canNavigateBack = canNavigateBack
        self._stateManager = .init(
            wrappedValue: .init(
                state: PaywallsV2View.createPaywallState(
                    componentsConfig: paywallComponents.data.componentsConfig.base,
                    componentsLocalizations: paywallComponents.data.componentsLocalizations,
                    componentsVideoLocalizations: paywallComponents.data.componentsVideoLocalizations,
                    preferredLocales: purchaseHandler.preferredLocales,
                    defaultLocale: paywallComponents.data.defaultLocale,
                    storefrontCountryCode: purchaseHandler.configuredStoreEnvironment.storeFrontCountryCode,
                    preferredLocaleOverride: purchaseHandler.preferredLocaleOverrideIdentifier,
                    uiConfigProvider: uiConfigProvider,
                    offering: page.content.renderingOffering,
                    introEligibilityChecker: introEligibilityChecker,
                    showZeroDecimalPlacePrices: showZeroDecimalPlacePrices,
                    colorScheme: colorScheme
                )
            )
        )
    }

    var body: some View {
        switch self.stateManager.state {
        case .success(let paywallState):
            self.headerView(paywallState: paywallState)
        case .failure:
            EmptyView()
        }
    }

    @ViewBuilder
    private func headerView(paywallState: PaywallState) -> some View {
        if let headerViewModel = paywallState.rootViewModel.headerViewModel {
            let contentLocale = paywallState.rootViewModel.localizationProvider.locale
            let defaultPackage = PaywallsV2View.effectiveDefaultPackage(
                pageDefaultPackage: paywallState.viewModelFactory.packageValidator.defaultSelectedPackage(
                    in: PackageSelectionContext(
                        condition: ScreenCondition.from(self.horizontalSizeClass),
                        customVariables: self.customVariables,
                        windowSize: self.paywallWindowSize,
                        isEligibleForIntroOffer: { [introOfferEligibilityContext] in
                            introOfferEligibilityContext.isEligible(package: $0)
                        },
                        isEligibleForPromoOffer: { [paywallPromoOfferCache] in
                            paywallPromoOfferCache.isMostLikelyEligible(for: $0)
                        }
                    )
                ),
                workflowDefaultPackage: self.page.effectiveWorkflowPackageContext?.selectedPackage
            )

            HeaderComponentView(
                viewModel: headerViewModel,
                onDismiss: self.onDismiss
            )
            .fixedSize(horizontal: false, vertical: true)
            .fixMacButtons()
            .frame(maxWidth: .infinity, alignment: .top)
            .opacity(self.headerOpacity)
            .environment(\.nativePaywallButtonRegistrationEnabled, false)
            .environment(\.locale, contentLocale)
            .environment(\.layoutDirection, contentLocale.swiftUILayoutDirection)
            .environment(\.screenCondition, ScreenCondition.from(self.horizontalSizeClass))
            .environment(\.selectedPackageId, self.page.packageContext.package?.identifier)
            .environment(\.planSelectionDefaultPackage, defaultPackage)
            .environment(\.workflowPackageContext, self.page.effectiveWorkflowPackageContext)
            .environment(\.closeWorkflowAction, self.closeWorkflowAction)
            .environment(
                \.workflowRenderingContext,
                WorkflowRenderingContext(
                    pageTransition: .init(pageOffset: 0, headerButtonOpacity: 1, isTransitioning: true),
                    canNavigateBack: self.canNavigateBack
                )
            )
            .environmentObject(self.purchaseHandler)
            .environmentObject(self.introOfferEligibilityContext)
            .environmentObject(self.paywallPromoOfferCache)
            .environmentObject(self.page.packageContext)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RenderedPagePackageInput {
    let packageContext: PackageContext
    let effectiveWorkflowPackageContext: WorkflowPackageContext?
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

    func workflowPageSlide(
        geometry: WorkflowTransitionGeometry,
        translation: WorkflowPageTranslation,
        isHidden: Bool
    ) -> some View {
        self.frame(width: geometry.size.width, height: geometry.size.height)
            .transitionClipMask(geometry: geometry)
            .opacity(isHidden ? 0 : 1)
            // Sliding off screen must not change the page's safe area.
            .modifier(translation.ignoredByLayout())
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension View {

    // Clips transitions to the screen, but still lets page backgrounds paint into the safe areas. A
    // plain `.clipped()` would cut those off and show whatever is behind the paywall.
    func transitionClipMask(geometry: WorkflowTransitionGeometry) -> some View {
        self.mask {
            Rectangle()
                .padding(geometry.maskPadding)
        }
    }

    func workflowTransitionAnimationCompletion(
        progress: CGFloat,
        activeTransitionID: UUID?,
        completion: @escaping (UUID) -> Void
    ) -> some View {
        self.modifier(
            WorkflowAnimationCompletionModifier(
                progress: progress,
                activeTransitionID: activeTransitionID,
                completion: completion
            )
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct WorkflowAnimationCompletionModifier: AnimatableModifier {

    // SwiftUI sets transitionState.progress to 1 immediately when the animation starts, but the
    // rendered value reaches 1 only after interpolation completes. Keep the outgoing page alive
    // until this animatable modifier observes the rendered progress finish; using a fixed delay
    // can race with animation timing and drop the outgoing subtree early, which causes flashes.
    var progress: CGFloat
    let activeTransitionID: UUID?
    let completion: (UUID) -> Void

    var animatableData: CGFloat {
        get { self.progress }
        set {
            self.progress = newValue
            self.notifyCompletionIfFinished()
        }
    }

    func body(content: Content) -> some View {
        content
    }

    private func notifyCompletionIfFinished() {
        guard self.progress >= 1,
              let activeTransitionID = self.activeTransitionID else {
            return
        }

        let completion = self.completion
        DispatchQueue.main.async {
            completion(activeTransitionID)
        }
    }

}

#endif
