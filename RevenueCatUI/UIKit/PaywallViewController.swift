//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallViewController.swift
//
//  Created by Nacho Soto on 8/1/23.

// swiftlint:disable file_length

import SwiftUI

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

@_spi(Internal) import RevenueCat

import UIKit

/// A view controller for displaying the paywall for an `Offering`.
///
/// ## Exit Offer Support
///
/// This view controller sets itself as the `presentationController?.delegate` to intercept
/// swipe-to-dismiss gestures for exit offer support. When an exit offer is available and the user
/// attempts to dismiss without purchasing, the exit offer paywall will be presented instead.
///
/// Exit offers take priority over any existing presentation controller delegate. If you have an
/// existing delegate, it will be preserved and delegate methods will be forwarded to it only when
/// exit offers are not being handled.
///
/// - Important: If you need to set a custom `presentationController?.delegate` in a subclass,
///   do so **before** calling `super.viewWillAppear(_:)`. This ensures your delegate is captured
///   and forwarded. Setting it afterwards will override the exit offer handling, potentially
///   breaking exit offer support.
///
/// - Seealso: ``PaywallView`` for `SwiftUI`.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
@objc(RCPaywallViewController)
// swiftlint:disable:next type_body_length
public class PaywallViewController: UIViewController {

    private(set) var workflowDismissalReason: WorkflowDismissalReason = .close

    /// See ``PaywallViewControllerDelegate`` for receiving purchase events.
    @objc public final weak var delegate: PaywallViewControllerDelegate?

    /// Custom variables to be used in paywall text replacement.
    ///
    /// Variables are defined in the RevenueCat dashboard using the `{{ custom.key }}` syntax.
    ///
    /// Changes made after presentation update the displayed paywall in place.
    /// Invalid keys are ignored.
    ///
    /// ### Example
    /// ```swift
    /// let vc = PaywallViewController(offering: offering)
    /// vc.customVariables = [
    ///     "player_name": .string("John")
    /// ]
    /// present(vc, animated: true)
    /// ```
    public var customVariables: [String: CustomVariableValue] = [:] {
        didSet {
            self.customVariables = RevenueCat.CustomVariableKeyValidator.validateAndFilter(self.customVariables)
            if let hostingController = self.hostingController {
                hostingController.rootView.customVariables = self.customVariables
            }
        }
    }

    // MARK: - Objective-C Custom Variable Methods

    /// Sets a string custom variable value for the given key.
    /// - Parameters:
    ///   - value: The string value to set.
    ///   - key: The variable key (without the `custom.` prefix). Invalid keys are ignored.
    @objc public func setCustomVariable(_ value: String, forKey key: String) {
        self.customVariables[key] = .string(value)
    }

    /// Sets a numeric custom variable value for the given key.
    /// - Parameters:
    ///   - value: The numeric value to set.
    ///   - key: The variable key (without the `custom.` prefix). Invalid keys are ignored.
    @objc public func setCustomVariableNumber(_ value: Double, forKey key: String) {
        self.customVariables[key] = .number(value)
    }

    /// Sets a boolean custom variable value for the given key.
    /// - Parameters:
    ///   - value: The boolean value to set.
    ///   - key: The variable key (without the `custom.` prefix). Invalid keys are ignored.
    @objc public func setCustomVariableBool(_ value: Bool, forKey key: String) {
        self.customVariables[key] = .bool(value)
    }

    private final var shouldBlockTouchEvents: Bool
    private final var dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)?

    private var configuration: PaywallViewConfiguration {
        didSet {
            // Overriding the configuration requires re-creating the `HostingViewController`.
            // This is used by some Hybrid SDKs that require modifying the content after creation.
            self.hostingController = self.createHostingController()
        }
    }

    // MARK: - Exit Offer State

    /// The prefetched exit offer, loaded while the main paywall is showing.
    private var exitOfferOffering: Offering?

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private final var confirmDismissalBeforeExitOffer: (@MainActor (Bool) -> Void)?
    private final var exitOfferConverted = false
    #endif

    /// Whether this controller resolves and presents exit offers.
    private var shouldDisplayExitOffers = true

    /// Whether the embedded workflow paywall has reported its own exit offer at least once
    /// (even a `nil` one) for the current render, so a slower legacy `prefetchExitOffer` knows
    /// not to overwrite it.
    private var hasReceivedWorkflowExitOfferUpdate: Bool = false

    // MARK: - Testing Hooks

    /// Settable in tests to simulate remote config being enabled without a build flag.
    var remoteConfigEnabledForTesting: Bool?

    /// Whether remote config (and, with it, paywall workflows) is enabled.
    private var remoteConfigEnabled: Bool {
        return self.remoteConfigEnabledForTesting ?? self.purchaseHandler.remoteConfigEnabled
    }

    var exitOfferOfferingForTesting: Offering? { self.exitOfferOffering }

    var workflowContextForTesting: WorkflowContext? { self.configuration.workflowContext }

    var hostingControllerForTesting: UIViewController? { self.hostingController }

    var displayedCustomVariablesForTesting: [String: CustomVariableValue]? {
        return self.hostingController?.rootView.customVariables
    }

    var presentationBridgeForTesting: PaywallPresentationBridge {
        return self.configuration.presentationBridge
    }

    func simulateWorkflowExitOfferUpdate(_ offering: Offering?) {
        self.updateWorkflowExitOffer(offering)
    }

    func simulateOfferingBasedExitOfferPrefetchResult(_ offering: Offering?) {
        self.applyOfferingBasedExitOffer(offering)
    }

    func simulateWorkflowPresentationError(
        _ error: NSError,
        behavior: WorkflowPresentationErrorBehavior
    ) {
        self.configuration.workflowPresentationErrorHandler?(error, behavior)
    }

    private let checkpointPresenterViewsHiddenFromAccessibility = NSHashTable<UIView>.weakObjects()

    func presentForCheckpoint(from presenter: UIViewController, mode: FlowPresentationMode) {
        self.modalPresentationStyle = mode.modalPresentationStyle
        if self.modalPresentationStyle == .overFullScreen {
            // Match the window visible through a transparent .fullScreen paywall.
            // Keep the backdrop opaque so the presenting view cannot show through.
            let windowColor = presenter.viewIfLoaded?.window?.backgroundColor
            self.view.backgroundColor = UIColor { traits in
                guard let color = windowColor?.resolvedColor(with: traits), color.cgColor.alpha == 1 else {
                    return .black
                }
                return color
            }
            self.modalPresentationCapturesStatusBarAppearance = true
        }
        presenter.present(self, animated: true)

        guard self.modalPresentationStyle == .overFullScreen else { return }

        // A sheet and the screen behind it can both remain in the accessibility tree.
        var coveredController = self.presentingViewController
        while let controller = coveredController {
            if let presenterView = controller.viewIfLoaded,
               !presenterView.accessibilityElementsHidden,
               !self.view.isDescendant(of: presenterView) {
                presenterView.accessibilityElementsHidden = true
                self.checkpointPresenterViewsHiddenFromAccessibility.add(presenterView)
            }
            coveredController = controller.presentingViewController
        }
    }

    func continueAfterCheckpointError() {
        self.dismiss(animated: true)
    }

    /// Prevents this controller from resolving or presenting exit offers.
    func disableExitOffers() {
        self.shouldDisplayExitOffers = false
        self.exitOfferOffering = nil
    }

    /// Whether we're currently showing an exit offer (to prevent multiple presentations).
    private var isShowingExitOffer: Bool = false

    /// Whether we're dismissing to show an exit offer (skip dismissal notification).
    private var isDismissingForExitOffer: Bool = false

    /// The original presentation controller delegate, if one was set before we took over.
    /// We forward all delegate calls to this after handling our exit offer logic.
    private weak var originalPresentationControllerDelegate: UIAdaptivePresentationControllerDelegate?

    private var purchaseHandler: PurchaseHandler {
        return configuration.purchaseHandler
    }

    @MainActor
    var checkpointFlowEventHandler: (@MainActor (FlowEvent) -> Void)? {
        get { self.purchaseHandler.checkpointFlowEventHandler }
        set { self.purchaseHandler.checkpointFlowEventHandler = newValue }
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    final func setAfterWorkflowPresentationSlotRelease(
        _ schedule: (@MainActor (@escaping @MainActor () -> Void) -> Void)?
    ) {
        self.configuration.presentationBridge.afterWorkflowPresentationSlotRelease = schedule
    }
    #endif

    /// The offering on the currently rendered paywall, or nil while no offering is displayed.
    var displayedOffering: Offering? {
        return self.configuration.presentationBridge.displayedOffering
    }

    func completeAndDismiss() {
        if !self.configuration.presentationBridge.completeAndDismiss() {
            self.purchaseHandler.markPaywallCompleted()
            self.dismiss(animated: true)
        }
    }

    /// The promo offer cache, shared with exit offer paywall to avoid race conditions.
    private var promoOfferCache: PaywallPromoOfferCache

    /// Initialize a `PaywallViewController` with an optional `Offering`.
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// `Offerings.current` will be used by default.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    /// - Parameter shouldBlockTouchEvents: Whether to intercept all touch events propagated through this VC
    /// - Parameter dismissRequestedHandler: If this is not set, the paywall will close itself automatically
    /// after a successful purchase. Otherwise use this handler to handle dismissals of the paywall
    @objc
    public convenience init(
        offering: Offering? = nil,
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(
            offering: offering,
            fonts: DefaultPaywallFontProvider(),
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    #if !os(tvOS)
    internal convenience init(
        checkpointOffering offering: Offering,
        customVariables: [String: CustomVariableValue],
        displayCloseButton: Bool,
        workflowPresentationErrorHandler: WorkflowPresentationErrorHandler?
    ) {
        self.init(
            content: .optionalOffering(offering),
            fonts: DefaultPaywallFontProvider(),
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: false,
            performPurchase: nil,
            performRestore: nil,
            dismissRequestedHandler: nil
        )

        var configuration = self.configuration
        self.customVariables = customVariables
        configuration.displaysPurchaseAndRestoreErrors = false
        configuration.workflowPresentationErrorHandler = workflowPresentationErrorHandler
        // Assign custom variables first because this builds the hosting controller.
        self.configuration = configuration
    }

    /// Creates a paywall view controller from a pre-built workflow context.
    internal convenience init(
        workflowContext: WorkflowContext,
        customVariables: [String: CustomVariableValue] = [:],
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        performPurchase: PerformPurchase? = nil,
        performRestore: PerformRestore? = nil,
        purchaseHandler: PurchaseHandler? = nil,
        workflowPresentationErrorHandler: WorkflowPresentationErrorHandler? = nil,
        checkpointGateController: CheckpointWorkflowGateController? = nil
    ) {
        self.init(
            content: .offering(workflowContext.initialOffering),
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: false,
            performPurchase: performPurchase,
            performRestore: performRestore,
            dismissRequestedHandler: nil
        )

        var configuration = self.configuration
        configuration.introEligibility = introEligibility
        configuration.purchaseHandler = purchaseHandler ?? configuration.purchaseHandler
        self.customVariables = customVariables
        configuration.workflowContext = workflowContext
        configuration.displaysPurchaseAndRestoreErrors = false
        configuration.workflowPresentationErrorHandler = workflowPresentationErrorHandler
        configuration.checkpointGateController = checkpointGateController
        // Assign custom variables first because this builds the hosting controller.
        self.configuration = configuration
    }
    #endif

    /// Initialize a `PaywallViewController` with an optional `Offering` and ``PaywallFontProvider``.
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// `Offerings.current` will be used by default.
    /// - Parameter fonts: A ``PaywallFontProvider``.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    /// - Parameter performPurchase: Closure to perform a purchase action. Only used when `Purchases`
    /// has been configured with `.with(purchasesAreCompletedBy: .myApp)`.
    /// - Parameter performRestore: Closure to perform a restore action. Only used when `Purchases`
    /// has been configured with `.with(purchasesAreCompletedBy: .myApp)`.
    /// - Parameter shouldBlockTouchEvents: Whether to intercept all touch events propagated through this VC.
    /// - Parameter dismissRequestedHandler: If this is not set, the paywall will close itself automatically
    /// after a successful purchase. Otherwise use this handler to handle dismissals of the paywall.
    @available(*, deprecated, message: "Use the initializer with performPurchaseWithContext instead.")
    public convenience init(
        offering: Offering? = nil,
        fonts: PaywallFontProvider,
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        performPurchase: PerformPurchase?,
        performRestore: PerformRestore? = nil,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(
            content: .optionalOffering(offering),
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            performPurchase: performPurchase,
            performRestore: performRestore,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    /// Objective-C compatible initializer that accepts a ``PaywallPurchaseHandler`` for custom
    /// purchase and restore logic.
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// `Offerings.current` will be used by default.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    /// - Parameter shouldBlockTouchEvents: Whether to intercept all touch events propagated through this VC.
    /// - Parameter purchaseHandler: An object implementing ``PaywallPurchaseHandler`` for custom
    /// purchase and restore logic. Only used when `Purchases` has been configured with
    /// `.with(purchasesAreCompletedBy: .myApp)`.
    /// - Parameter dismissRequestedHandler: If this is not set, the paywall will close itself automatically
    /// after a successful purchase. Otherwise use this handler to handle dismissals of the paywall.
    @available(*, deprecated, message: "Use the initializer with purchaseHandlerWithContext instead.")
    @objc
    public convenience init(
        offering: Offering? = nil,
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        purchaseHandler: PaywallPurchaseHandler?,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        let bridged = Self.bridgePurchaseHandler(purchaseHandler)
        self.init(
            content: .optionalOffering(offering),
            fonts: DefaultPaywallFontProvider(),
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            performPurchase: bridged.performPurchase,
            performRestore: bridged.performRestore,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    /// Creates a paywall with optional custom purchase logic that receives the selected promotional offer.
    /// - Parameters:
    ///   - offering: The offering to display, or `nil` to use the current offering.
    ///   - fonts: The font provider for the paywall.
    ///   - displayCloseButton: Whether to display a close button.
    ///   - shouldBlockTouchEvents: Whether to intercept touches propagated through this controller.
    ///   - performPurchaseWithContext: An optional callback responsible for applying the selected offer.
    ///   - performRestore: The callback that restores purchases.
    ///   - dismissRequestedHandler: Called when the paywall requests dismissal.
    @_disfavoredOverload // Keep existing trailing-closure calls bound to the legacy initializer.
    public convenience init(
        offering: Offering? = nil,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        performPurchaseWithContext: PerformPurchaseWithContext? = nil,
        performRestore: PerformRestore? = nil,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(content: .optionalOffering(offering), fonts: fonts,
                  displayCloseButton: displayCloseButton, shouldBlockTouchEvents: shouldBlockTouchEvents,
                  performPurchase: nil, performRestore: performRestore,
                  performPurchaseWithContext: performPurchaseWithContext,
                  dismissRequestedHandler: dismissRequestedHandler)
    }

    /// Creates a paywall with an Objective-C compatible handler that receives the selected offer.
    /// - Parameters:
    ///   - offering: The offering to display, or `nil` to use the current offering.
    ///   - displayCloseButton: Whether to display a close button.
    ///   - shouldBlockTouchEvents: Whether to intercept touches propagated through this controller.
    ///   - purchaseHandlerWithContext: The app-defined purchase and restore handler.
    ///   - dismissRequestedHandler: Called when the paywall requests dismissal.
    @objc
    public convenience init(
        offering: Offering? = nil,
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        purchaseHandlerWithContext: PaywallPurchaseHandlerWithContext,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        let bridged = Self.bridgePurchaseHandlerWithContext(purchaseHandlerWithContext)
        self.init(offering: offering, displayCloseButton: displayCloseButton,
                  shouldBlockTouchEvents: shouldBlockTouchEvents,
                  performPurchaseWithContext: bridged.performPurchaseWithContext,
                  performRestore: bridged.performRestore,
                  dismissRequestedHandler: dismissRequestedHandler)
    }

    /// Initialize a `PaywallViewController` with an offering identifier.
    /// - Parameter offeringIdentifier: The identifier for the offering with paywall to display.
    /// - Parameter fonts: A ``PaywallFontProvider``.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    /// - Parameter shouldBlockTouchEvents: Whether to intercept all touch events propagated through this VC
    /// - Parameter dismissRequestedHandler: If this is not set, the paywall will close itself automatically
    /// after a successful purchase. Otherwise use this handler to handle dismissals of the paywall
    @available(*, deprecated, message: "use init with Offering instead")
    public convenience init(
        offeringIdentifier: String,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(
            content: .offeringIdentifier(offeringIdentifier, presentedOfferingContext: nil),
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            performPurchase: nil,
            performRestore: nil,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    /// Initialize a `PaywallViewController` with an offering identifier.
    /// - Parameter offeringIdentifier: The identifier for the offering with paywall to display.
    /// - Parameter presentedOfferingContext: Information about how the offering is presented.
    /// - Parameter fonts: A ``PaywallFontProvider``.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    /// - Parameter shouldBlockTouchEvents: Whether to intercept all touch events propagated through this VC
    /// - Parameter performPurchase: Closure to perform a purchase action. Only used when `Purchases`
    /// has been configured with `.with(purchasesAreCompletedBy: .myApp)`.
    /// - Parameter performRestore: Closure to perform a restore action only used when `Purchases`
    /// has been configured with `.with(purchasesAreCompletedBy: .myApp)`.
    /// - Parameter dismissRequestedHandler: If this is not set, the paywall will close itself automatically
    /// after a successful purchase. Otherwise use this handler to handle dismissals of the paywall
    @_spi(Internal)
    public convenience init(
        offeringIdentifier: String,
        presentedOfferingContext: PresentedOfferingContext,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        performPurchase: PerformPurchase? = nil,
        performRestore: PerformRestore? = nil,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(
            content: .offeringIdentifier(offeringIdentifier, presentedOfferingContext: presentedOfferingContext),
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            performPurchase: performPurchase,
            performRestore: performRestore,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    /// Creates a paywall for an offering identifier with custom purchase logic that receives the selected offer.
    /// - Parameters:
    ///   - offeringIdentifier: The identifier of the offering to display.
    ///   - presentedOfferingContext: The context from which the offering was presented.
    ///   - fonts: The font provider for the paywall.
    ///   - displayCloseButton: Whether to display a close button.
    ///   - shouldBlockTouchEvents: Whether to intercept touches propagated through this controller.
    ///   - performPurchaseWithContext: The callback responsible for applying the selected promotional offer.
    ///   - performRestore: The callback that restores purchases.
    ///   - dismissRequestedHandler: Called when the paywall requests dismissal.
    @_disfavoredOverload // Keep existing trailing-closure calls bound to the legacy initializer.
    @_spi(Internal)
    public convenience init(
        offeringIdentifier: String,
        presentedOfferingContext: PresentedOfferingContext,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        shouldBlockTouchEvents: Bool = false,
        performPurchaseWithContext: PerformPurchaseWithContext?,
        performRestore: PerformRestore? = nil,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)? = nil
    ) {
        self.init(
            content: .offeringIdentifier(offeringIdentifier, presentedOfferingContext: presentedOfferingContext),
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            shouldBlockTouchEvents: shouldBlockTouchEvents,
            performPurchase: nil,
            performRestore: performRestore,
            performPurchaseWithContext: performPurchaseWithContext,
            dismissRequestedHandler: dismissRequestedHandler
        )
    }

    init(
        content: PaywallViewConfiguration.Content,
        fonts: PaywallFontProvider,
        displayCloseButton: Bool,
        shouldBlockTouchEvents: Bool,
        performPurchase: PerformPurchase?,
        performRestore: PerformRestore?,
        performPurchaseWithContext: PerformPurchaseWithContext? = nil,
        dismissRequestedHandler: ((_ controller: PaywallViewController) -> Void)?,
        promoOfferCache: PaywallPromoOfferCache? = nil
    ) {
        self.shouldBlockTouchEvents = shouldBlockTouchEvents
        self.dismissRequestedHandler = dismissRequestedHandler
        let handler = PurchaseHandler.default(performPurchase: performPurchase,
                                              performRestore: performRestore,
                                              performPurchaseWithContext: performPurchaseWithContext)

        self.promoOfferCache = promoOfferCache ?? PaywallPromoOfferCache(
            subscriptionHistoryTracker: handler.subscriptionHistoryTracker
        )

        self.configuration = .init(
            content: content,
            mode: Self.mode,
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            purchaseHandler: handler,
            promoOfferCache: self.promoOfferCache
        )

        super.init(nibName: nil, bundle: nil)
    }

    // swiftlint:disable:next missing_docs
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        if self.hostingController == nil {
            self.hostingController = self.createHostingController()
        }

        // Prefetch exit offer
        Task { @MainActor in
            await self.prefetchExitOffer()
        }
    }

    #if os(iOS)
    private let nativeCloseOwner = NativePaywallUIKitOwner()
    #endif

    public override func viewWillAppear(_ animated: Bool) {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let bridge = self.configuration.presentationBridge
        if self.isBeingPresented || self.isMovingToParent {
            bridge.beginWorkflowPresentation()
        } else {
            // A cover or cancelled dismissal keeps the same presentation ID.
            bridge.resetUnconfirmedWorkflowDismissal(for: bridge.workflowPresentationID)
        }
        #endif
        #if os(iOS)
        self.updateKeyboardLayout()
        self.nativeCloseOwner.prepare(controller: self)
        #endif
        super.viewWillAppear(animated)

        guard self.shouldDisplayExitOffers else { return }

        // Set ourselves as the presentation controller delegate to intercept swipe-to-dismiss
        // for exit offer support. We store any existing delegate to forward calls to it.
        // Important: Only capture the original delegate if it's not self to prevent infinite recursion
        // when delegate methods forward to originalPresentationControllerDelegate.
        // This can happen in hybrid SDK scenarios (Flutter, React Native) where viewWillAppear
        // is called multiple times or the delegate is already set to self.
        let existingDelegate = self.presentationController?.delegate
        if existingDelegate !== self {
            self.originalPresentationControllerDelegate = existingDelegate
        }
        self.presentationController?.delegate = self
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    public override func viewWillDisappear(_ animated: Bool) {
        // Stage before SwiftUI clears the rendered paywall data. A child controller's `viewWillDisappear` is too late:
        // UIKit has already reset `isMovingFromParent` by then.
        self.stageUIKitWorkflowDismissal()
        super.viewWillDisappear(animated)
    }
    #endif

    public override func viewDidDisappear(_ animated: Bool) {
        if self.isBeingDismissed {
            for presenterView in self.checkpointPresenterViewsHiddenFromAccessibility.allObjects {
                presenterView.accessibilityElementsHidden = false
            }
            self.checkpointPresenterViewsHiddenFromAccessibility.removeAllObjects()
        }

        if self.isBeingDismissed && !self.isDismissingForExitOffer {
            self.configuration.presentationBridge.trackWorkflowDismissal()
            #if os(iOS) && !targetEnvironment(macCatalyst)
            self.confirmWorkflowDismissal()
            #endif
            _ = self.purchaseHandler.trackPaywallClose()
            self.purchaseHandler.resetForNewSession()

            // EventNotifier enqueues callbacks on this same queue. Give the delegate the events
            // before notifying it of dismissal, when presentation-scoped listeners are released.
            DispatchQueue.main.async {
                self.delegate?.paywallViewControllerWasDismissed?(self)
            }
        } else if self.isBeingDismissed || self.isMovingFromParent {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            self.configuration.presentationBridge.trackWorkflowDismissal()
            if !self.isDismissingForExitOffer {
                self.confirmWorkflowDismissal()
            }
            #endif
        }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if self.isBeingDismissed || self.isMovingFromParent {
            self.configuration.presentationBridge.clearRenderedWorkflowDismissalSource()
        }
        #endif
        super.viewDidDisappear(animated)
    }

    /// - Warning: For internal use only
    @objc(updateWithOffering:)
    public func update(with offering: Offering) {
        // Replacing the offering invalidates the previous workflow's exit offer; the rebuilt
        // paywall re-emits its own.
        self.resetExitOfferStateForNewContent()
        self.configuration.content = .offering(offering)
    }

    /// - Warning: For internal use only
    @available(*, deprecated, message: "use init with Offering instead")
    @objc(updateWithOfferingIdentifier:)
    public func update(with offeringIdentifier: String) {
        self.resetExitOfferStateForNewContent()
        self.configuration.content = .offeringIdentifier(offeringIdentifier, presentedOfferingContext: nil)
    }

    /// - Warning: For internal use only
    @_spi(Internal)
    @objc(updateWithOfferingIdentifier:presentedOfferingContext:)
    public func update(with offeringIdentifier: String, presentedOfferingContext: PresentedOfferingContext?) {
        self.resetExitOfferStateForNewContent()
        self.configuration.content = .offeringIdentifier(offeringIdentifier,
                                                         presentedOfferingContext: presentedOfferingContext)
    }

    /// - Warning: For internal use only
    @objc(updateWithDisplayCloseButton:)
    public func update(with displayCloseButton: Bool) {
        self.configuration.displayCloseButton = displayCloseButton
    }

    /// - Warning: For internal use only
    @objc(updateFontWithFontName:)
    public func updateFont(with fontName: String) {
        self.configuration.fonts = CustomPaywallFontProvider(fontName: fontName)
    }

    // Overriding touches conditionally to deal with https://github.com/RevenueCat/purchases-flutter/issues/1023
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !shouldBlockTouchEvents {
            super.touchesBegan(touches, with: event)
        }
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !shouldBlockTouchEvents {
            super.touchesMoved(touches, with: event)
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !shouldBlockTouchEvents {
            super.touchesEnded(touches, with: event)
        }
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !shouldBlockTouchEvents {
            super.touchesCancelled(touches, with: event)
        }
    }

    // MARK: - Internal

    class var mode: PaywallViewMode {
        return .fullScreen
    }

    // MARK: - Exit Offer Handling

    /// Prefetches the exit offer for the current offering.
    ///
    /// Always runs, even when workflows are enabled: the embedded workflow paywall normally supplies
    /// its own exit offer via `updateWorkflowExitOffer`, making this redundant, but `PaywallViewController`
    /// can't know ahead of time whether `resolvePaywallViewData` will fall back to the legacy (non-workflow)
    /// paywall on a workflow-fetch failure, and that fallback still needs an exit offer.
    @MainActor
    private func prefetchExitOffer() async {
        guard self.shouldDisplayExitOffers else { return }
        guard let offering = await self.purchaseHandler.resolveOffering(for: self.configuration.content) else {
            return
        }
        let exitOffer = await ExitOfferHelper.fetchValidExitOffer(for: offering)
        self.applyOfferingBasedExitOffer(exitOffer)
    }

    /// Writes an offering-based exit offer, unless the embedded workflow paywall has already
    /// reported its own (even a `nil` one) for the current render. A plain `exitOfferOffering == nil`
    /// check can't tell "nothing has set this yet" apart from "the workflow deliberately has no exit
    /// offer for this step," so this uses a separate flag instead of the value itself.
    ///
    /// Known limitation: `prefetchExitOffer` is only ever started once, from `viewDidLoad`. If
    /// `update(with:)` swaps in different content while that prefetch is still in flight, this can
    /// still apply an offer fetched for the offering being replaced. Closing that gap properly needs
    /// exit-offer resolution to key off the single resolved paywall render instead of a separate,
    /// independently-timed prefetch; tracked as a follow-up rather than solved here.
    private func applyOfferingBasedExitOffer(_ offering: Offering?) {
        guard self.shouldDisplayExitOffers else { return }
        guard !self.hasReceivedWorkflowExitOfferUpdate else { return }
        self.exitOfferOffering = offering
    }

    /// Clears stale exit-offer state before `update(with:)` swaps in new content. This is a fresh
    /// render, not a report from the embedded workflow paywall, so it resets
    /// `hasReceivedWorkflowExitOfferUpdate` rather than setting it: the new content may resolve to
    /// the legacy path (or a workflow-fetch fallback), and `prefetchExitOffer` must still be free to
    /// write once it resolves.
    private func resetExitOfferStateForNewContent() {
        guard self.remoteConfigEnabled else { return }
        self.exitOfferOffering = nil
        self.hasReceivedWorkflowExitOfferUpdate = false
    }

    /// Feeds the embedded workflow paywall's exit offer into `exitOfferOffering` so swipe/close can
    /// surface it. Render-dependent, so verified manually like `prefetchExitOffer`.
    private func updateWorkflowExitOffer(_ offering: Offering?) {
        guard self.shouldDisplayExitOffers else { return }
        // The offering-based prefetch owns the offer when workflows are off; leave it alone.
        guard self.remoteConfigEnabled else { return }

        self.hasReceivedWorkflowExitOfferUpdate = true

        // Keep the offer once we're presenting it, even if a late nil arrives mid-dismiss.
        guard offering != nil || !self.isShowingExitOffer else { return }

        self.exitOfferOffering = offering
    }

    /// Handles dismissal requests, checking for exit offers before calling the original handler.
    private func handleDismissalRequest() {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        self.recordPaywallCompletionIfNeeded()
        #endif
        // If purchased, dismiss immediately without showing exit offer
        guard !self.purchaseHandler.hasPurchasedInSession else {
            _ = self.purchaseHandler.trackPaywallClose()
            self.purchaseHandler.resetForNewSession()
            self.dismissPaywall()
            return
        }

        // Show exit offer if available
        if let exitOffering = self.exitOfferOffering, !self.isShowingExitOffer {
            self.presentExitOffer(for: exitOffering)
        } else {
            _ = self.purchaseHandler.trackPaywallClose()
            self.purchaseHandler.resetForNewSession()
            self.dismissPaywall()
        }
    }

    /// Dismisses the paywall, either via the handler or directly.
    private func dismissPaywall() {
        if let handler = self.dismissRequestedHandler {
            handler(self)
        } else {
            self.dismiss(animated: true)
        }
    }

    /// Dismissal handling for the exit-offer controller. The SDK presents that controller itself, so it
    /// also dismisses it: the host's handler was written for the paywall the host presented, and one that
    /// dismisses its own captured controller instead of the one it is handed would strand the exit offer
    /// on screen. The handler is still called afterwards so existing close callbacks keep firing.
    static func exitOfferDismissRequestedHandler(
        originalHandler: ((PaywallViewController) -> Void)?
    ) -> (PaywallViewController) -> Void {
        return { controller in
            controller.dismiss(animated: true)
            originalHandler?(controller)
        }
    }

    /// Presents the exit offer paywall as a sheet.
    private func presentExitOffer(for offering: Offering) {
        Logger.debug(Strings.presentingExitOffer(offering.identifier))

        self.isShowingExitOffer = true

        // Capture the presenting view controller and other needed state before dismissing
        guard let presenter = self.presentingViewController else {
            // No presenter, just dismiss normally
            _ = self.purchaseHandler.trackPaywallClose()
            self.purchaseHandler.resetForNewSession()
            self.dismissPaywall()
            return
        }

        // Capture state we need after self is dismissed
        let originalDelegate = self.delegate
        let originalDismissHandler = self.dismissRequestedHandler
        let fonts = self.configuration.fonts
        let shouldBlock = self.shouldBlockTouchEvents
        let performPurchaseWithContext = self.purchaseHandler.performPurchaseWithContext
        let performRestore = self.purchaseHandler.performRestore
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let confirmWorkflowDismissal = self.takeWorkflowDismissalConfirmation()
        #endif

        // Mark that we're dismissing to show exit offer (skip dismissal notification)
        self.isDismissingForExitOffer = true

        // Dismiss the main paywall first
        self.dismiss(animated: true) { [weak self, weak presenter] in
            guard let self else {
                #if os(iOS) && !targetEnvironment(macCatalyst)
                confirmWorkflowDismissal(true)
                #endif
                return
            }

            self.configuration.presentationBridge.trackWorkflowDismissal()
            _ = self.purchaseHandler.trackPaywallClose()

            let exitOfferVC = PaywallViewController(
                content: .offering(offering),
                fonts: fonts,
                displayCloseButton: true,
                shouldBlockTouchEvents: shouldBlock,
                performPurchase: nil,
                performRestore: performRestore,
                performPurchaseWithContext: performPurchaseWithContext,
                dismissRequestedHandler: Self.exitOfferDismissRequestedHandler(
                    originalHandler: originalDismissHandler
                ),
                promoOfferCache: self.promoOfferCache
            )

            #if os(iOS) && !targetEnvironment(macCatalyst)
            exitOfferVC.confirmDismissalBeforeExitOffer = confirmWorkflowDismissal
            exitOfferVC.configuration.presentationBridge.isExitOffer = true
            #endif

            // Flow callbacks are already queued on main. Deliver them before the
            // handoff moves the presentation-scoped listener to the exit offer.
            DispatchQueue.main.async {
                self.presentExitOfferController(exitOfferVC, from: presenter, delegate: originalDelegate,
                                                offeringIdentifier: offering.identifier)
            }
        }
    }

    private final func presentExitOfferController(
        _ controller: PaywallViewController,
        from presenter: UIViewController?,
        delegate: PaywallViewControllerDelegate?,
        offeringIdentifier: String
    ) {
        guard let presenter,
              presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else {
            // A close callback can replace the presenter or present another modal.
            // Resolve the original dismissal while it still owns the listener.
            self.purchaseHandler.resetForNewSession()
            delegate?.paywallViewControllerWasDismissed?(self)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            controller.confirmWorkflowDismissal()
            #endif
            return
        }

        self.purchaseHandler.trackExitOffer(exitOfferType: .dismiss, exitOfferingIdentifier: offeringIdentifier)
        controller.delegate = delegate
        // Let the original delegate associate the replacement with its result tracking.
        controller.delegate?.paywallViewController?(self, willPresentExitOfferController: controller)
        presenter.present(controller, animated: true)
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if controller.presentingViewController == nil {
            controller.confirmWorkflowDismissal()
        }
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    private final func stageUIKitWorkflowDismissal() {
        guard self.isBeingDismissed || self.isMovingFromParent else { return }
        let bridge = self.configuration.presentationBridge
        let presentationID = bridge.workflowPresentationID
        self.recordPaywallCompletionIfNeeded()
        guard self.configuration.mode.isFullScreen,
              let source = bridge.displayedWorkflowDismissalSource(),
              let work = self.purchaseHandler.makeFlowDismissalHandler(
                  presentationContext: (self.viewIfLoaded?.window?.windowScene ?? bridge.workflowSourceScene).map {
                      PresentationContext(scene: $0)
                  },
                  source: source
              ) else { return }
        bridge.stageWorkflowDismissal(for: presentationID, work)
    }

    private final func confirmWorkflowDismissal() {
        self.takeWorkflowDismissalConfirmation()(true)
    }

    /// Carries the original Flow's bridge through the exit offer without retaining its controller.
    private final func takeWorkflowDismissalConfirmation() -> @MainActor (Bool) -> Void {
        self.recordPaywallCompletionIfNeeded()
        let previousConfirmation = self.confirmDismissalBeforeExitOffer
        self.confirmDismissalBeforeExitOffer = nil
        let bridge = self.configuration.presentationBridge
        let presentationID = bridge.workflowPresentationID
        let converted = self.exitOfferConverted
        self.exitOfferConverted = false
        return { allowsPresentation in
            previousConfirmation?(allowsPresentation && !converted)
            bridge.workflowDismissalDidComplete(for: presentationID, allowsPresentation: allowsPresentation)
        }
    }

    private final func recordPaywallCompletionIfNeeded() {
        if self.purchaseHandler.hasCompletedPaywallInSession {
            // Remember conversion before the purchase handler resets for the next presentation.
            self.exitOfferConverted = self.confirmDismissalBeforeExitOffer != nil
            let bridge = self.configuration.presentationBridge
            bridge.discardWorkflowDismissal(for: bridge.workflowPresentationID)
        }
    }
    #endif

    // MARK: - Private

    private weak var hostingBottomConstraint: NSLayoutConstraint?

    #if os(iOS)
    private func updateKeyboardLayout() {
        guard #available(iOS 27.0, *),
              UIDevice.current.userInterfaceIdiom == .pad,
              self.configuration.mode.isFullScreen,
              let controller = self.hostingController else { return }

        // SwiftUI can retain a hidden keyboard's inset after rotation.
        let isPageSheet = self.modalPresentationStyle == .pageSheet
        let regions: SafeAreaRegions = isPageSheet ? .container : .all
        guard controller.safeAreaRegions != regions else { return }

        controller.safeAreaRegions = regions
        self.view.keyboardLayoutGuide.usesBottomSafeArea = !isPageSheet
        let anchor = isPageSheet ? self.view.keyboardLayoutGuide.topAnchor : self.view.bottomAnchor
        self.hostingBottomConstraint?.isActive = false
        let bottom = controller.view.bottomAnchor.constraint(equalTo: anchor)
        bottom.isActive = true
        self.hostingBottomConstraint = bottom
    }
    #endif

    private var hostingController: UIHostingController<PaywallContainerView>? {
        willSet {
            guard let oldController = self.hostingController else { return }

            oldController.willMove(toParent: nil)
            oldController.view.removeFromSuperview()
            oldController.removeFromParent()
        }

        didSet {
            guard let newController = self.hostingController else { return }

            self.addChild(newController)

            self.view.subviews.forEach { $0.removeFromSuperview() }

            self.view.addSubview(newController.view)
            newController.didMove(toParent: self)

            let bottom = newController.view.bottomAnchor.constraint(equalTo: self.view.bottomAnchor)
            self.hostingBottomConstraint = bottom
            NSLayoutConstraint.activate([
                newController.view.topAnchor.constraint(equalTo: self.view.topAnchor),
                bottom,
                newController.view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
                newController.view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor)
            ])
            #if os(iOS)
            self.updateKeyboardLayout()
            #endif
        }
    }

}

// MARK: - UIAdaptivePresentationControllerDelegate
//
// PaywallViewController sets itself as the presentationController's delegate in viewWillAppear
// to intercept swipe-to-dismiss gestures for exit offer support. Any existing delegate is stored
// and calls are forwarded to it when we're not handling exit offers.
//
// Note on `presentationControllerShouldDismiss`:
// - Exit offers have priority. If an exit offer is available (and no purchase happened), we
//   return `false` to block the swipe dismiss. This triggers `presentationControllerDidAttemptToDismiss`,
//   where we present the exit offer paywall.
// - If no exit offer, we check if the original delegate wants to block dismiss and respect that.

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
extension PaywallViewController: UIAdaptivePresentationControllerDelegate {

    // swiftlint:disable:next missing_docs
    public func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        // Exit offer has priority - block dismiss to show exit offer if available and no purchase happened.
        // This will trigger `presentationControllerDidAttemptToDismiss` where we present the exit offer.
        if self.exitOfferOffering != nil && !self.purchaseHandler.hasPurchasedInSession {
            return false
        }

        // Check if original delegate wants to block dismiss - if so, respect that.
        // Safety check: ensure originalPresentationControllerDelegate is not self to prevent infinite recursion.
        if let originalDelegate = self.originalPresentationControllerDelegate, originalDelegate !== self {
            if originalDelegate.presentationControllerShouldDismiss?(presentationController) == false {
                return false
            }
        }

        return true
    }

    // swiftlint:disable:next missing_docs
    public func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        // Exit offer has priority - if we blocked for exit offer, handle it ourselves
        if self.exitOfferOffering != nil && !self.purchaseHandler.hasPurchasedInSession {
            self.handleDismissalRequest()
        } else if let originalDelegate = self.originalPresentationControllerDelegate, originalDelegate !== self {
            // Original delegate blocked - let them handle it
            originalDelegate.presentationControllerDidAttemptToDismiss?(presentationController)
        }
    }

    // swiftlint:disable:next missing_docs
    public func presentationControllerWillDismiss(_ presentationController: UIPresentationController) {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        self.recordPaywallCompletionIfNeeded()
        #endif
        // Dismissal is happening (we allowed it) - clean up
        _ = self.purchaseHandler.trackPaywallClose()
        self.purchaseHandler.resetForNewSession()

        // Forward to original delegate (with safety check to prevent recursion)
        if let originalDelegate = self.originalPresentationControllerDelegate, originalDelegate !== self {
            originalDelegate.presentationControllerWillDismiss?(presentationController)
        }
    }

    // swiftlint:disable:next missing_docs
    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        // Forward to original delegate (with safety check to prevent recursion)
        if let originalDelegate = self.originalPresentationControllerDelegate, originalDelegate !== self {
            originalDelegate.presentationControllerDidDismiss?(presentationController)
        }
    }

}

// MARK: - PaywallViewControllerDelegate

/// Delegate for ``PaywallViewController``.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
@objc(RCPaywallViewControllerDelegate)
public protocol PaywallViewControllerDelegate: AnyObject {

    /// Notifies that a purchase has started in a ``PaywallViewController``.
    @objc(paywallViewControllerDidStartPurchase:)
    optional func paywallViewControllerDidStartPurchase(_ controller: PaywallViewController)

    /// Notifies that a purchase has started in a ``PaywallViewController``.
    @objc(paywallViewController:didStartPurchaseWithPackage:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didStartPurchaseWith package: Package)

    /// Notifies that a purchase has completed in a ``PaywallViewController``.
    @objc(paywallViewController:didFinishPurchasingWithCustomerInfo:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didFinishPurchasingWith customerInfo: CustomerInfo)

    /// Notifies that a purchase has completed in a ``PaywallViewController``.
    @objc(paywallViewController:didFinishPurchasingWithCustomerInfo:transaction:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didFinishPurchasingWith customerInfo: CustomerInfo,
                                        transaction: StoreTransaction?)

    /// Notifies that a purchase has been cancelled in a ``PaywallViewController``.
    @objc(paywallViewControllerDidCancelPurchase:)
    optional func paywallViewControllerDidCancelPurchase(_ controller: PaywallViewController)

    /// Notifies that the user tapped a web checkout CTA and left the app to complete payment externally.
    @objc(paywallViewControllerDidOpenWebCheckout:)
    optional func paywallViewControllerDidOpenWebCheckout(_ controller: PaywallViewController)

    /// Notifies that a ``PaywallViewController`` successfully opened a URL, either from a button with a URL
    /// destination or from a link inside a text component.
    ///
    /// Not called for web checkout URLs. Use ``paywallViewControllerDidOpenWebCheckout(_:)`` for those.
    @objc(paywallViewController:didOpenURL:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didOpenURL url: URL)

    /// Notifies that the user interacted with a paywall control.
    @objc(paywallViewController:didTrackInteraction:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didTrackInteraction event: PaywallInteractionEvent)

    /// Notifies that the user started or completed a flow step, closed the flow, or interacted with a control
    /// on any step, or that a paywall step was shown or closed.
    @objc(paywallViewController:didTrackFlowEvent:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didTrackFlowEvent event: FlowEvent)

    /// Notifies that the purchase operation has failed in a ``PaywallViewController``.
    @objc(paywallViewController:didFailPurchasingWithError:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didFailPurchasingWith error: NSError)

    /// Notifies that a restore has started in a ``PaywallViewController``.
    @objc(paywallViewControllerDidStartRestore:)
    optional func paywallViewControllerDidStartRestore(_ controller: PaywallViewController)

    /// Notifies that the restore operation has completed in a ``PaywallViewController``.
    ///
    /// - Warning: Receiving a ``CustomerInfo``does not imply that the user has any entitlements,
    /// simply that the process was successful. You must verify the ``CustomerInfo/entitlements``
    /// to confirm that they are active.
    @objc(paywallViewController:didFinishRestoringWithCustomerInfo:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didFinishRestoringWith customerInfo: CustomerInfo)

    /// Notifies that the restore operation has failed in a ``PaywallViewController``.
    @objc(paywallViewController:didFailRestoringWithError:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didFailRestoringWith error: NSError)

    /// Notifies that the ``PaywallViewController`` was dismissed.
    @objc(paywallViewControllerWasDismissed:)
    optional func paywallViewControllerWasDismissed(_ controller: PaywallViewController)

    /// For internal use only.
    @objc(paywallViewController:didChangeSizeTo:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didChangeSizeTo size: CGSize)

    /// Notifies that an exit offer paywall is about to be presented.
    /// - Parameters:
    ///   - controller: The original ``PaywallViewController`` that was dismissed.
    ///   - exitOfferController: The new ``PaywallViewController`` that will present the exit offer.
    /// - Note: This is called after the original controller is dismissed and before the exit offer is presented.
    ///         Use this to associate the exit offer controller with the original controller for result tracking.
    @objc(paywallViewController:willPresentExitOfferController:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        willPresentExitOfferController exitOfferController: PaywallViewController)

    /// Notifies that a purchase is about to be initiated, before the payment sheet is displayed.
    /// This allows the delegate to gate the purchase flow (e.g., requiring authentication).
    /// The `resume` closure **must** be called to either proceed (`true`) or cancel (`false`) the purchase.
    @objc(paywallViewController:didInitiatePurchaseWithPackage:resume:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didInitiatePurchaseWith package: Package,
                                        resume: @escaping (Bool) -> Void)

    /// Notifies that a restore is about to be initiated.
    /// This allows the delegate to gate the restore flow (e.g., requiring authentication).
    /// The `resume` closure **must** be called to either proceed (`true`) or cancel (`false`) the restore.
    @objc(paywallViewController:didInitiateRestoreWithResume:)
    optional func paywallViewController(_ controller: PaywallViewController,
                                        didInitiateRestoreWith resume: @escaping (Bool) -> Void)

}

// MARK: - Private

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private extension PaywallViewController {

    // swiftlint:disable:next function_body_length
    func createHostingController() -> UIHostingController<PaywallContainerView> {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        self.configuration.presentationBridge.isHostedByPaywallViewController = true
        self.configuration.presentationBridge.clearRenderedWorkflowDismissalSource()
        #endif
        // Always route close button through exit offer handling
        let onRequestedDismissal: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.handleDismissalRequest()
        }

        // Bridges the embedded paywall's workflow exit offer into `exitOfferOffering`.
        // The embedded `WorkflowPaywallView` only ever writes through this binding, so the
        // getter is unused in practice; it stays because `Binding` requires one and the
        // SwiftUI presentation path injects a real two-way binding into the same env key.
        let workflowExitOfferBinding = Binding<Offering?>(
            get: { [weak self] in self?.exitOfferOffering },
            set: { [weak self] offering in self?.updateWorkflowExitOffer(offering) }
        )

        var container = PaywallContainerView(
            configuration: self.configuration,
            customVariables: self.customVariables,
            purchaseStarted: { [weak self] package in
                guard let self else { return }
                self.delegate?.paywallViewControllerDidStartPurchase?(self)
                self.delegate?.paywallViewController?(self, didStartPurchaseWith: package)
            },
            purchaseCompleted: { [weak self] transaction, customerInfo in
                guard let self else { return }
                self.delegate?.paywallViewController?(self, didFinishPurchasingWith: customerInfo)
                self.delegate?.paywallViewController?(self,
                                                      didFinishPurchasingWith: customerInfo,
                                                      transaction: transaction)
            },
            purchaseCancelled: { [weak self] in
                guard let self else { return }
                self.delegate?.paywallViewControllerDidCancelPurchase?(self)
            },
            webCheckoutOpened: { [weak self] in
                guard let self else { return }
                self.delegate?.paywallViewControllerDidOpenWebCheckout?(self)
            },
            urlOpened: { [weak self] url in
                self?.notifyDelegateURLOpened(url)
            },
            interaction: { [weak self] event in
                self?.notifyDelegateInteraction(event)
            },
            flowEvent: { [weak self] event in
                self?.notifyDelegateFlowEvent(event)
            },
            restoreCompleted: { [weak self] customerInfo in
                guard let self else { return }
                self.delegate?.paywallViewController?(self, didFinishRestoringWith: customerInfo)
            },
            purchaseFailure: { [weak self] error in
                guard let self else { return }
                self.delegate?.paywallViewController?(self, didFailPurchasingWith: error)
            },
            restoreStarted: { [weak self] in
                guard let self else { return }
                self.delegate?.paywallViewControllerDidStartRestore?(self)
            },
            restoreFailure: { [weak self] error in
                guard let self else { return }
                self.delegate?.paywallViewController?(self, didFailRestoringWith: error)
            },
            requestedDismissal: onRequestedDismissal,
            onWorkflowDismissal: { [weak self] reason in
                self?.workflowDismissalReason = reason
            },
            onSizeChange: { [weak self] in
                guard let self else { return }
                self.delegate?.paywallViewController?(self, didChangeSizeTo: $0)
            },
            purchaseInitiated: self.createPurchaseInitiatedHandler(),
            restoreInitiated: self.createRestoreInitiatedHandler(),
            workflowExitOfferBinding: workflowExitOfferBinding
        )

        #if os(iOS)
        container.nativeCloseOwner = self.nativeCloseOwner
        #endif
        let controller = UIHostingController(rootView: container)

        // make the background of the container clear so that if there are cutouts, they don't get
        // overridden by the hostingController's view's background.
        controller.view.backgroundColor = .clear
        controller.view.translatesAutoresizingMaskIntoConstraints = false

        return controller
    }

    /// Extracted from the `urlOpened` handler so that closure needs no `guard`, keeping
    /// `createHostingController`'s cyclomatic complexity within the linter's limit.
    private func notifyDelegateURLOpened(_ url: URL) {
        self.delegate?.paywallViewController?(self, didOpenURL: url)
    }

    private func notifyDelegateInteraction(_ event: PaywallInteractionEvent) {
        self.delegate?.paywallViewController?(self, didTrackInteraction: event)
    }

    private func notifyDelegateFlowEvent(_ event: FlowEvent) {
        self.delegate?.paywallViewController?(self, didTrackFlowEvent: event)
    }

    private func createPurchaseInitiatedHandler() -> (Package, @escaping (Bool) -> Void) -> Void {
        return { [weak self] package, resume in
            guard let self else {
                resume(true)
                return
            }
            self.delegate?.paywallViewController?(self, didInitiatePurchaseWith: package, resume: resume)
                ?? resume(true)
        }
    }

    private func createRestoreInitiatedHandler() -> (@escaping (Bool) -> Void) -> Void {
        return { [weak self] resume in
            guard let self else {
                resume(true)
                return
            }
            self.delegate?.paywallViewController?(self, didInitiateRestoreWith: resume)
                ?? resume(true)
        }
    }

}

// MARK: - PaywallPurchaseHandler

/// Objective-C compatible protocol for handling custom purchase and restore logic.
///
/// Implement this protocol to provide custom purchase and restore behavior when `Purchases`
/// has been configured with `.with(purchasesAreCompletedBy: .myApp)`.
///
/// Pass an instance to the ``PaywallViewController`` or ``PaywallFooterViewController``
/// initializer via the `purchaseHandler` parameter.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
@objc(RCPaywallPurchaseHandler)
public protocol PaywallPurchaseHandler {

    /// Performs a purchase for the given package.
    /// - Parameters:
    ///   - package: The `Package` to purchase.
    ///   - completion: Must be called when the purchase completes.
    ///     - `userCancelled`: `true` if the user cancelled the purchase; otherwise, `false`.
    ///     - `error`: An optional error that occurred during the purchase, or `nil` if none.
    @objc func performPurchase(
        for package: Package,
        completion: @escaping (_ userCancelled: Bool, _ error: Error?) -> Void
    )

    /// Performs a restore operation.
    /// - Parameter completion: Must be called when the restore completes.
    ///   - `success`: `true` if the restore succeeded; otherwise, `false`.
    ///   - `error`: An optional error that occurred during the restore, or `nil` if none.
    @objc func performRestore(
        completion: @escaping (_ success: Bool, _ error: Error?) -> Void
    )

}

/// An Objective-C compatible custom purchase handler that receives the paywall's selected offer.
/// Use the `purchaseHandlerWithContext` initializer of ``PaywallViewController`` or ``PaywallFooterViewController``.
/// Purchase and restore methods are called on the main actor.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
@MainActor
@objc(RCPaywallPurchaseHandlerWithContext)
public protocol PaywallPurchaseHandlerWithContext {

    /// Completes a purchase using the package and promotional offer in `context`.
    /// - Parameters:
    ///   - context: The package and optional signed promotional offer selected by the paywall.
    ///   - completion: Must be called when the purchase completes.
    ///     - `userCancelled`: `true` if the user cancelled the purchase; otherwise, `false`.
    ///     - `error`: An optional error that occurred during the purchase, or `nil` if none.
    @objc func performPurchase(
        with context: PaywallPurchaseContext,
        completion: @escaping (_ userCancelled: Bool, _ error: Error?) -> Void
    )

    /// Performs a restore operation.
    /// - Parameter completion: Must be called when the restore completes.
    ///   - `success`: `true` if the restore succeeded; otherwise, `false`.
    ///   - `error`: An optional error that occurred during the restore, or `nil` if none.
    @objc func performRestore(
        completion: @escaping (_ success: Bool, _ error: Error?) -> Void
    )

}

// MARK: - ObjC bridging

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
extension PaywallViewController {

    static func bridgePurchaseHandlerWithContext(
        _ handler: PaywallPurchaseHandlerWithContext
    ) -> (performPurchaseWithContext: PerformPurchaseWithContext, performRestore: PerformRestore) {
        let purchase: PerformPurchaseWithContext = { context in
            await withCheckedContinuation { continuation in
                handler.performPurchase(with: context) { userCancelled, error in
                    continuation.resume(returning: (userCancelled, error))
                }
            }
        }
        let restore: PerformRestore = {
            await withCheckedContinuation { continuation in
                handler.performRestore { success, error in
                    continuation.resume(returning: (success, error))
                }
            }
        }
        return (purchase, restore)
    }

    static func bridgePurchaseHandler(
        _ handler: PaywallPurchaseHandler?
    ) -> (performPurchase: PerformPurchase?, performRestore: PerformRestore?) {
        guard let handler else { return (nil, nil) }
        let purchase: PerformPurchase = { package in
            await withCheckedContinuation { continuation in
                handler.performPurchase(for: package) { userCancelled, error in
                    continuation.resume(returning: (userCancelled, error))
                }
            }
        }
        let restore: PerformRestore = {
            await withCheckedContinuation { continuation in
                handler.performRestore { success, error in
                    continuation.resume(returning: (success, error))
                }
            }
        }
        return (purchase, restore)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private struct PaywallContainerView: View {

    var configuration: PaywallViewConfiguration
    var customVariables: [String: CustomVariableValue]

    let purchaseStarted: PurchaseOfPackageStartedHandler
    let purchaseCompleted: PurchaseCompletedHandler
    let purchaseCancelled: PurchaseCancelledHandler
    let webCheckoutOpened: WebCheckoutOpenedHandler
    let urlOpened: URLOpenedHandler
    let interaction: PaywallInteractionHandler
    let flowEvent: FlowEventHandler
    let restoreCompleted: PurchaseOrRestoreCompletedHandler
    let purchaseFailure: PurchaseFailureHandler
    let restoreStarted: RestoreStartedHandler
    let restoreFailure: PurchaseFailureHandler
    let requestedDismissal: () -> Void
    let onWorkflowDismissal: (WorkflowDismissalReason) -> Void

    let onSizeChange: (CGSize) -> Void

    let purchaseInitiated: (Package, @escaping (Bool) -> Void) -> Void
    let restoreInitiated: (@escaping (Bool) -> Void) -> Void

    /// Receives the workflow exit offer from the embedded paywall (binding + preference below).
    let workflowExitOfferBinding: Binding<Offering?>

    #if os(iOS)
    @ObservedObject var nativeCloseOwner = NativePaywallUIKitOwner()
    #endif

    @ViewBuilder var body: some View {
        #if os(iOS)
        self.paywall.environment(
            \.nativePaywallNavigationContext, self.nativeCloseOwner.context ?? .uiKit(self.nativeCloseOwner)
        )
        #else
        self.paywall
        #endif
    }

    private var paywall: some View {
        PaywallView(configuration: self.configuration)
            .customPaywallVariables(self.customVariables)
            .onPurchaseStarted(self.purchaseStarted)
            .onPurchaseCompleted(self.purchaseCompleted)
            .onPurchaseCancelled(self.purchaseCancelled)
            .onWebCheckoutOpened(self.webCheckoutOpened)
            .onURLOpened(self.urlOpened)
            .onPaywallInteraction(self.interaction)
            .onFlowEvent(self.flowEvent)
            .onPurchaseFailure(self.purchaseFailure)
            .onRestoreStarted(self.restoreStarted)
            .onRestoreCompleted(self.restoreCompleted)
            .onRestoreFailure(self.restoreFailure)
            .onSizeChange(self.onSizeChange)
            .onRequestedDismissal(self.requestedDismissal)
            .environment(\.workflowDismissalObserver, self.onWorkflowDismissal)
            .onPurchaseInitiated { package, resumeAction in
                self.purchaseInitiated(package) { shouldProceed in
                    Task { @MainActor in
                        resumeAction(shouldProceed: shouldProceed)
                    }
                }
            }
            .onRestoreInitiated { resumeAction in
                self.restoreInitiated { shouldProceed in
                    Task { @MainActor in
                        resumeAction(shouldProceed: shouldProceed)
                    }
                }
            }
            // Binding is the reliable path; preference is a set-only fallback. Both feed `exitOfferOffering`.
            .environment(\.workflowExitOfferOfferingBinding, self.workflowExitOfferBinding)
            .onPreferenceChange(WorkflowExitOfferPreferenceKey.self) { context in
                // Only forward a non-nil offer. Clears are owned by the direct binding
                // (WorkflowPaywallView.syncExitOfferBinding fires on step change), so a nil here is
                // either redundant or a transient default emitted while the host rebuilds (e.g. on
                // update(with:displayCloseButton:) / updateFont). Forwarding it would momentarily drop
                // a still-valid exit offer.
                guard let offering = context?.exitOfferOffering else { return }
                self.workflowExitOfferBinding.wrappedValue = offering
            }
    }

}

#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {
    @ViewBuilder func applyIf<Content: View>(_ condition: Bool, apply: (Self) -> Content) -> some View {
        if condition {
            apply(self)
        } else {
            self
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {
    @ViewBuilder func applyIfLet<T, Content: View>(_ value: T?, apply: (Self, T) -> Content) -> some View {
        if let value = value {
            apply(self, value)
        } else {
            self
        }
    }
}

// swiftlint:enable file_length
