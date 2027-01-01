//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallView.swift
//
//  Created by Nacho Soto.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS)

/// A SwiftUI view for displaying the paywall for an `Offering`.
///
/// ### Related Articles
/// [Documentation](https://rev.cat/paywalls)
@MainActor
@preconcurrency
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable, message: "RevenueCatUI does not support tvOS yet")
public struct PaywallView: View {

    private let presentation: PaywallPresentationView
    private let entryCheckpointIdentifier: String?

    /// Create a view to display the paywall in `Offerings.current`.
    ///
    /// - Parameter fonts: An optional ``PaywallFontProvider``.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    ///
    /// - Note: If loading the current `Offering` fails (if the user is offline, for example),
    /// an error will be displayed.
    /// - Warning: `Purchases` must have been configured prior to displaying it.
    /// If you want to handle that, you can use ``init(offering:)`` instead.
    @available(*, deprecated, message: "Use the initializer with performPurchaseWithContext instead.")
    public init(
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        performPurchase: PerformPurchase?,
        performRestore: PerformRestore? = nil
    ) {
        let purchaseHandler = PurchaseHandler.default(performPurchase: performPurchase, performRestore: performRestore)
        self.init(
            configuration: .init(
                fonts: fonts,
                displayCloseButton: displayCloseButton,
                purchaseHandler: purchaseHandler
            )
        )
    }

    /// Create a view to display the paywall in a given `Offering`.
    ///
    /// - Parameter offering: The `Offering` containing the desired paywall to display.
    /// - Parameter fonts: An optional `PaywallFontProvider`.
    /// - Parameter displayCloseButton: Set this to `true` to automatically include a close button.
    ///
    /// - Note: if `offering` does not have a current paywall (`hasPaywall == false`), or it fails to load
    /// due to invalid data, a default paywall will be displayed.
    /// - Note: Specifying this parameter means that it will ignore the offering configured in an active experiment.
    /// - Warning: `Purchases` must have been configured prior to displaying it.
    @available(*, deprecated, message: "Use the initializer with performPurchaseWithContext instead.")
    public init(
        offering: Offering,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        performPurchase: PerformPurchase?,
        performRestore: PerformRestore? = nil
    ) {
        let purchaseHandler = PurchaseHandler.default(performPurchase: performPurchase, performRestore: performRestore)

        self.init(
            configuration: .init(
                offering: offering,
                fonts: fonts,
                displayCloseButton: displayCloseButton,
                purchaseHandler: purchaseHandler
            )
        )
    }

    /// Create a view to display the paywall in `Offerings.current`.
    /// - Parameters:
    ///   - fonts: The font provider for the paywall.
    ///   - displayCloseButton: Whether to display a close button.
    ///   - performPurchaseWithContext: An optional callback responsible for applying the selected promotional offer.
    ///     Only used when `purchasesAreCompletedBy` is `.myApp`.
    ///   - performRestore: An optional callback that restores purchases. Only used when `purchasesAreCompletedBy`
    ///     is `.myApp`.
    /// - Note: If loading the current `Offering` fails (if the user is offline, for example),
    /// an error will be displayed.
    /// - Warning: `Purchases` must have been configured prior to displaying it.
    /// If you want to handle that, you can use ``init(offering:)`` instead.
    @_disfavoredOverload // Keep existing trailing-closure calls bound to the legacy initializer.
    public init(
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        performPurchaseWithContext: PerformPurchaseWithContext? = nil,
        performRestore: PerformRestore? = nil
    ) {
        self.init(configuration: .init(
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            purchaseHandler: .default(performRestore: performRestore,
                                      performPurchaseWithContext: performPurchaseWithContext)
        ))
    }

    /// Create a view to display the paywall in a given `Offering`.
    /// - Parameters:
    ///   - offering: The offering to display, overriding the current offering and experiment assignment.
    ///   - fonts: The font provider for the paywall.
    ///   - displayCloseButton: Whether to display a close button.
    ///   - performPurchaseWithContext: An optional callback responsible for applying the selected promotional offer.
    ///     Only used when `purchasesAreCompletedBy` is `.myApp`.
    ///   - performRestore: An optional callback that restores purchases. Only used when `purchasesAreCompletedBy`
    ///     is `.myApp`.
    /// - Note: If `offering` does not have a current paywall (`hasPaywall == false`), or it fails to load
    /// due to invalid data, a default paywall will be displayed.
    /// - Warning: `Purchases` must have been configured prior to displaying it.
    @_disfavoredOverload // Keep existing trailing-closure calls bound to the legacy initializer.
    public init(
        offering: Offering,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        performPurchaseWithContext: PerformPurchaseWithContext? = nil,
        performRestore: PerformRestore? = nil
    ) {
        self.init(configuration: .init(
            offering: offering,
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            purchaseHandler: .default(performRestore: performRestore,
                                      performPurchaseWithContext: performPurchaseWithContext)
        ))
    }

    // swiftlint:disable:next missing_docs
    @_spi(Internal) public init(
        offeringIdentifier: String,
        displayCloseButton: Bool = false
    ) {
        self.init(
            configuration: .init(
                content: .offeringIdentifier(offeringIdentifier, presentedOfferingContext: nil),
                displayCloseButton: displayCloseButton,
                purchaseHandler: .default()
            )
        )
    }

    // swiftlint:disable:next missing_docs
    @_spi(Internal) public init(
        offering: Offering,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        simulatePromoEligible: Bool = false,
        performPurchase: PerformPurchase? = nil,
        performRestore: PerformRestore? = nil
    ) {
        let purchaseHandler = PurchaseHandler.default(performPurchase: performPurchase, performRestore: performRestore)

        self.init(
            configuration: .init(
                offering: offering,
                fonts: fonts,
                displayCloseButton: displayCloseButton,
                introEligibility: introEligibility,
                purchaseHandler: purchaseHandler,
                promoOfferCache: .simulated(if: simulatePromoEligible)
            )
        )
    }

    /// Renders a workflow paywall from an injected ``WorkflowContext`` (built via
    /// `WorkflowPreview.makeContext`), bypassing the backend `/workflows` fetch. Used to preview
    /// dashboard workflows (including drafts) in a companion app.
    // swiftlint:disable:next missing_docs
    @_spi(Internal) public init(
        workflowContext: WorkflowContext,
        fonts: PaywallFontProvider = DefaultPaywallFontProvider(),
        displayCloseButton: Bool = false,
        introEligibility: TrialOrIntroEligibilityChecker? = nil,
        simulatePromoEligible: Bool = false,
        performPurchase: PerformPurchase? = nil,
        performRestore: PerformRestore? = nil
    ) {
        let purchaseHandler = PurchaseHandler.default(performPurchase: performPurchase, performRestore: performRestore)

        var configuration = PaywallViewConfiguration(
            content: .offering(workflowContext.initialOffering),
            mode: .fullScreen,
            fonts: fonts,
            displayCloseButton: displayCloseButton,
            introEligibility: introEligibility,
            purchaseHandler: purchaseHandler,
            promoOfferCache: .simulated(if: simulatePromoEligible)
        )
        configuration.workflowContext = workflowContext

        self.init(configuration: configuration)
    }

    init(configuration: PaywallViewConfiguration, paywallViewOwnsPurchaseHandler: Bool = true) {
        self.presentation = PaywallPresentationView(
            configuration: configuration, paywallViewOwnsPurchaseHandler: paywallViewOwnsPurchaseHandler
        )
        self.entryCheckpointIdentifier = configuration.entryCheckpointIdentifier
    }

    /// SwiftUI cancels the loading task when the paywall disappears. A dependency may still
    /// return a network error after dismissal, even if it did not throw CancellationError.
    static func loadingErrorToDisplay(_ error: Error) -> NSError? {
        guard !Task.isCancelled, !(error is CancellationError) else { return nil }
        return error as NSError
    }

    // swiftlint:disable:next missing_docs
    public var body: some View {
        // The same offering can open from different checkpoints. A new entry checkpoint needs a fresh navigator.
        self.presentation.id(self.entryCheckpointIdentifier)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
private struct PaywallPresentationView: View {

    @Environment(\.customPaywallVariables) private var customVariables

    private let contentToDisplay: PaywallViewConfiguration.Content
    private let mode: PaywallViewMode
    private let fonts: PaywallFontProvider
    private let displayCloseButton: Bool
    private let paywallViewOwnsPurchaseHandler: Bool
    @StateObject
    private var internalPurchaseHandler: PurchaseHandler

    @ObservedObject
    private var externalPurchaseHandler: PurchaseHandler

    private var purchaseHandler: PurchaseHandler {
        paywallViewOwnsPurchaseHandler ? internalPurchaseHandler : externalPurchaseHandler
    }

    @StateObject
    private var introEligibility: TrialOrIntroEligibilityChecker

    @State
    private var offering: Offering?

    @State
    private var workflowContext: WorkflowContext?

    @State
    private var workflowError: Error?

    @State
    private var error: NSError?

    private var promoOfferCache: PaywallPromoOfferCache?

    private var displaysPurchaseAndRestoreErrors: Bool

    private var workflowPresentationErrorHandler: WorkflowPresentationErrorHandler?

    @StateObject
    private var presentationBridge: PaywallPresentationBridge

    private var checkpointGateController: CheckpointWorkflowGateController?

    private var initializationError: NSError?

    @Environment(\.onRequestedDismissal)
    private var onRequestedDismissal: (() -> Void)?

    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.colorScheme)
    private var colorScheme

    init(configuration: PaywallViewConfiguration, paywallViewOwnsPurchaseHandler: Bool) {
        self.paywallViewOwnsPurchaseHandler = paywallViewOwnsPurchaseHandler
        if paywallViewOwnsPurchaseHandler {
            self._internalPurchaseHandler = .init(wrappedValue: configuration.purchaseHandler)
            self.externalPurchaseHandler = configuration.purchaseHandler
        } else {
            // this is unused and is only present to fulfill the need to have an object assigned
            // to a @StateObject
            self._internalPurchaseHandler = .init(wrappedValue: PurchaseHandler.default())
            self.externalPurchaseHandler = configuration.purchaseHandler
        }

        self._introEligibility = .init(wrappedValue: configuration.introEligibility ?? .default())

        if let workflowContext = configuration.workflowContext {
            self._workflowContext = .init(initialValue: workflowContext)
            self._offering = .init(initialValue: workflowContext.initialOffering)
        } else {
            let initialPaywallViewData = configuration.purchaseHandler.cachedInitialPaywallViewData(
                for: configuration.content
            )
            self._workflowContext = .init(initialValue: initialPaywallViewData?.workflowContext)
            self._offering = .init(initialValue: initialPaywallViewData?.offering)
        }

        self.contentToDisplay = configuration.content
        self.mode = configuration.mode
        self.fonts = configuration.fonts
        self.displayCloseButton = configuration.displayCloseButton
        self.promoOfferCache = configuration.promoOfferCache
        self.displaysPurchaseAndRestoreErrors = configuration.displaysPurchaseAndRestoreErrors
        self.workflowPresentationErrorHandler = configuration.workflowPresentationErrorHandler
        self._presentationBridge = .init(wrappedValue: configuration.presentationBridge)
        self.checkpointGateController = configuration.checkpointGateController

        self.initializationError = Self.checkForConfigurationConsistency(purchaseHandler: configuration.purchaseHandler)
    }

    private static func checkForConfigurationConsistency(purchaseHandler: PurchaseHandler) -> NSError? {
        switch purchaseHandler.purchasesAreCompletedBy {
        case .myApp:
            if purchaseHandler.performPurchaseWithContext == nil || purchaseHandler.performRestore == nil {
                let missingBlocks: String
                if purchaseHandler.performPurchaseWithContext == nil && purchaseHandler.performRestore == nil {
                    missingBlocks = "performPurchaseWithContext and performRestore are"
                } else if purchaseHandler.performPurchaseWithContext == nil {
                    missingBlocks = "performPurchaseWithContext is"
                } else {
                    missingBlocks = "performRestore is"
                }

                let error = PaywallError.performPurchaseAndRestoreHandlersNotDefined(
                    missingBlocks: missingBlocks
                ) as NSError
                Logger.error(error)

                return error
            }
        case .revenueCat:
            if purchaseHandler.performPurchaseWithContext != nil || purchaseHandler.performRestore != nil {
                Logger.warning(PaywallError.purchaseAndRestoreDefinedForRevenueCat)
            }
        }

        return nil
    }

    var body: some View {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let presentationID = self.presentationBridge.workflowPresentationID
        #endif
        return self.content
            .environment(\.asyncButtonDisplaysErrors, self.displaysPurchaseAndRestoreErrors)
            .displayError(self.$error) {
                guard let onRequestedDismissal = self.onRequestedDismissal else {
                    self.dismiss()
                    return
                }
                onRequestedDismissal()
            }
            // If the parent view uses refreshable, it can be inherited by the paywall view
            // and pulling down in the paywall would execute the parent's refreshable action
            .refreshableDisabled()
            .modifier(PaywallURLEventsModifier(purchaseHandler: self.purchaseHandler))
            .modifier(PaywallFlowEventsModifier(purchaseHandler: self.purchaseHandler))
            // Publish outside SDK-owned navigation, which consumes preferences from its content.
            .preference(key: PurchaseInProgressPreferenceKey.self,
                        value: self.purchaseHandler.packageBeingPurchased)
            .preference(key: PurchasedResultPreferenceKey.self,
                        value: .init(
                            data: self.purchaseHandler.sessionPurchaseResult,
                            diffKey: self.purchaseHandler.sessionPurchaseResult == .cancelled ?
                            self.purchaseHandler.consecutiveCancellationRequestID : nil
                        ))
            .preference(key: RestoredCustomerInfoPreferenceKey.self,
                        value: self.purchaseHandler.restoredCustomerInfo)
            .preference(key: RestoreInProgressPreferenceKey.self,
                        value: self.purchaseHandler.restoreInProgress)
            .preference(key: PurchaseErrorPreferenceKey.self,
                        value: self.purchaseHandler.purchaseError as NSError?)
            .preference(key: RestoreErrorPreferenceKey.self,
                        value: self.purchaseHandler.restoreError as NSError?)
            #if os(iOS) && !targetEnvironment(macCatalyst)
            .modifier(PresentationContextModifier(
                onWindowChange: { window, owner in
                    self.purchaseHandler.updatePresentationWindow(window, reportedBy: owner)
                    if let scene = window?.windowScene {
                        self.presentationBridge.workflowSourceScene = scene
                    }
                },
                onDismiss: self.workflowContext == nil && !self.presentationBridge.isHostedByPaywallViewController
                    && !self.presentationBridge.defersWorkflowDismissalConfirmation
                    ? self.presentationBridge.workflowDismissalConfirmation(for: presentationID)
                    : nil
            ))
            .onAppear {
                if self.workflowContext == nil && !self.presentationBridge.isHostedByPaywallViewController {
                    self.presentationBridge.resetUnconfirmedWorkflowDismissal(for: presentationID)
                }
            }
            .onDisappear {
                self.stageStandalonePaywallDismissal(presentationID: presentationID)
            }
            #else
            .modifier(PresentationContextModifier(purchaseHandler: self.purchaseHandler))
            #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @MainActor
    private func stageStandalonePaywallDismissal(presentationID: UUID) {
        guard self.mode.isFullScreen,
              self.workflowContext == nil,
              !self.purchaseHandler.hasCompletedPaywallInSession,
              self.initializationError == nil,
              self.introEligibility.isConfigured,
              self.purchaseHandler.isConfigured,
              self.offering != nil,
              let work = self.purchaseHandler.makeFlowDismissalHandler(
                presentationContext: self.presentationBridge.workflowSourceScene.map {
                    PresentationContext(scene: $0)
                },
                source: .standalonePaywall
              ) else { return }
        self.presentationBridge.stageSwiftUIWorkflowDismissal(for: presentationID, work)
    }
    #endif

    @MainActor
    @ViewBuilder
    private var content: some View {
        VStack { // Necessary to work around FB12674350 and FB12787354
            if let error = self.initializationError {
                DebugErrorView(error.localizedDescription, releaseBehavior: .fatalError)
            } else if self.introEligibility.isConfigured, self.purchaseHandler.isConfigured {
                if let offering = self.offering {
                    self.paywallView(for: offering,
                                     workflowContext: self.workflowContext,
                                     fonts: self.fonts,
                                     checker: self.introEligibility,
                                     purchaseHandler: self.purchaseHandler)
                    .transition(Self.transition)
                } else {
                    // Loading state using the default paywall view
                    DefaultPaywallView(
                        handler: purchaseHandler,
                        offering: MockData.loadingOffering,
                        isFooterPaywall: mode != .fullScreen
                    )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .redacted(reason: .placeholder)
                        .transition(Self.transition)
                        .task {
                            do {
                                guard Purchases.isConfigured else {
                                    throw PaywallError.purchasesNotConfigured
                                }

                                let paywallData = try await self.loadPaywallData()
                                guard !Task.isCancelled else { return }
                                self.offering = paywallData.offering
                                self.workflowContext = paywallData.workflowContext
                                self.workflowError = paywallData.workflowError
                            } catch {
                                guard let alert = PaywallView.loadingErrorToDisplay(error) else { return }
                                self.error = alert
                            }
                        }
                }
            } else {
                DebugErrorView("Purchases has not been configured.", releaseBehavior: .fatalError)
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
private extension PaywallPresentationView {

    func showZeroDecimalPlacePrices(countries: [String]?) -> Bool {
        if let countries, let currentCountry = purchaseHandler.configuredStoreEnvironment.storeFrontCountryCode {
            return countries.contains(currentCountry)
        } else {
            return false
        }
    }

//    var paywallPromoOfferCache: PaywallPromoOfferCache {
//        if Purchases.isConfigured, let cache = Purchases.shared.paywallPromoOfferCache as? PaywallPromoOfferCache {
//            return cache
//        } else {
//            return self.defaultPaywallPromoOfferCache
//        }
//    }

    @ViewBuilder
    // swiftlint:disable:next function_body_length
    func paywallView(
        for offering: Offering,
        workflowContext: WorkflowContext?,
        fonts: PaywallFontProvider,
        checker: TrialOrIntroEligibilityChecker,
        purchaseHandler: PurchaseHandler
    ) -> some View {

        if let paywallComponents = offering.internalPaywallComponents {
            // For V2 paywalls, prefer zeroDecimalPlaceCountries from paywallComponents
            let zeroDecimalPlaceCountries = paywallComponents.data.zeroDecimalPlaceCountries
            let showZeroDecimalPlacePrices = self.showZeroDecimalPlacePrices(
                countries: zeroDecimalPlaceCountries.isEmpty
                    ? offering.paywall?.zeroDecimalPlaceCountries
                    : zeroDecimalPlaceCountries
            )

            // For fallback view or footer
            let paywall: PaywallData = .createDefault(with: offering.availablePackages,
                                                      locale: purchaseHandler.preferredLocaleOverride ?? .current)

            switch self.mode {
            // Show the default/fallback paywall for Paywalls V2 footer views
            #if !os(macOS)
            case .footer, .condensedFooter:
                LoadedOfferingPaywallView(
                    offering: offering,
                    paywall: paywall,
                    template: PaywallData.defaultTemplate,
                    mode: self.mode,
                    fonts: fonts,
                    displayCloseButton: self.displayCloseButton,
                    introEligibility: checker,
                    purchaseHandler: purchaseHandler,
                    locale: purchaseHandler.preferredLocaleOverride ?? .current,
                    showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
                )
                .modifier(DisplayedOfferingRegistrationModifier(
                    bridge: self.presentationBridge, offering: { self.offering }
                ))
            #endif
            // Show the actually V2 paywall for full screen
            case .fullScreen:
                if let workflowContext {
                    WorkflowPaywallView(
                        context: workflowContext,
                        customVariables: self.customVariables,
                        purchaseHandler: purchaseHandler,
                        introEligibilityChecker: checker,
                        showZeroDecimalPlacePrices: showZeroDecimalPlacePrices,
                        displayCloseButton: self.displayCloseButton,
                        promoOfferCache: self.promoOfferCache,
                        onDismiss: self.dismissRequested,
                        presentationBridge: self.presentationBridge,
                        onPresentationError: self.workflowPresentationErrorHandler,
                        checkpointGateController: self.checkpointGateController
                    )
                    .modifier(NativePaywallNavigationModifier(
                        paywallComponents: paywallComponents, workflowContext: workflowContext
                    ))
                } else {
                    PaywallsV2View(
                        paywallComponents: paywallComponents,
                        offering: offering,
                        purchaseHandler: purchaseHandler,
                        introEligibilityChecker: checker,
                        showZeroDecimalPlacePrices: showZeroDecimalPlacePrices,
                        displayCloseButton: self.displayCloseButton,
                        onDismiss: self.dismissRequested,
                        failedToLoadFont: self.failedToLoadFont,
                        colorScheme: colorScheme,
                        promoOfferCache: self.promoOfferCache
                    )
                    .modifier(DisplayedOfferingRegistrationModifier(
                        bridge: self.presentationBridge, offering: { self.offering }
                    ))
                    .modifier(NativePaywallNavigationModifier(
                        paywallComponents: paywallComponents, workflowContext: workflowContext
                    ))
                }
            }
        } else {
            let showZeroDecimalPlacePrices = self.showZeroDecimalPlacePrices(
                countries: offering.paywall?.zeroDecimalPlaceCountries
            )

            let (paywall, displayedLocale, template, error) = offering.validatedPaywall(
                locale: purchaseHandler.preferredLocaleOverride ?? .current
            )

            LoadedOfferingPaywallView(
                offering: offering,
                paywall: paywall,
                template: template,
                mode: self.mode,
                fonts: fonts,
                displayCloseButton: self.displayCloseButton
                    || (self.workflowError != nil && self.mode.isFullScreen),
                introEligibility: checker,
                purchaseHandler: purchaseHandler,
                locale: displayedLocale,
                showZeroDecimalPlacePrices: showZeroDecimalPlacePrices,
                error: self.workflowError.map {
                    .workflowFailedToLoad(
                        offeringIdentifier: offering.identifier,
                        reason: String(describing: $0)
                    )
                } ?? error
            )
            .modifier(DisplayedOfferingRegistrationModifier(
                bridge: self.presentationBridge, offering: { self.offering }
            ))
        }
    }

    // MARK: - Transition

    static let transition: AnyTransition = .opacity.animation(Constants.defaultAnimation)

    func loadPaywallData() async throws -> PurchaseHandler.ResolvedPaywallViewData {
        return try await self.purchaseHandler.resolvePaywallViewData(for: self.contentToDisplay)
    }

    func dismissRequested() {
        guard let onRequestedDismissal = self.onRequestedDismissal else {
            self.dismiss()
            return
        }
        onRequestedDismissal()
    }

    func failedToLoadFont(_ fontConfig: UIConfig.FontsConfig) {
        purchaseHandler.failedToLoadFont(fontConfig)
    }

}

// MARK: -

/// Exposes this view's current offering through the presentation bridge while it is visible.
/// Clears only this view's registration when it disappears.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
struct DisplayedOfferingRegistrationModifier: ViewModifier {

    private let bridge: PaywallPresentationBridge
    private let offering: @MainActor () -> Offering?
    @State private var registrationID = UUID()

    init(bridge: PaywallPresentationBridge, offering: @escaping @MainActor () -> Offering?) {
        self.bridge = bridge
        self.offering = offering
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                self.bridge.paywallDidAppear(id: self.registrationID, offering: self.offering)
            }
            .onDisappear {
                self.bridge.paywallDidDisappear(id: self.registrationID)
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(tvOS, unavailable)
struct LoadedOfferingPaywallView: View {

    private let offering: Offering
    private let paywall: PaywallData
    private let template: PaywallTemplate
    private let mode: PaywallViewMode
    private let fonts: PaywallFontProvider
    private let displayCloseButton: Bool
    private let showZeroDecimalPlacePrices: Bool
    private let error: Offering.PaywallValidationError?

    @StateObject
    private var introEligibility: IntroEligibilityViewModel
    @ObservedObject
    private var purchaseHandler: PurchaseHandler

    private var locale: Locale

    @Environment(\.onRequestedDismissal)
    private var onRequestedDismissal: (() -> Void)?

    @Environment(\.paywallInteractionNotifier)
    private var paywallInteractionNotifier

    @Environment(\.colorScheme)
    private var colorScheme

    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.paywallSource)
    private var paywallSource

    @State
    private var paywallSessionID: PaywallEvent.SessionID = .init()

    init(
        offering: Offering,
        paywall: PaywallData,
        template: PaywallTemplate,
        mode: PaywallViewMode,
        fonts: PaywallFontProvider,
        displayCloseButton: Bool,
        introEligibility: TrialOrIntroEligibilityChecker,
        purchaseHandler: PurchaseHandler,
        locale: Locale,
        showZeroDecimalPlacePrices: Bool,
        error: Offering.PaywallValidationError? = nil
    ) {
        self.offering = offering
        self.paywall = paywall
        self.template = template
        self.mode = mode
        self.fonts = fonts
        self.displayCloseButton = displayCloseButton
        self._introEligibility = .init(wrappedValue: {
            #if DEBUG
            if let resolve = introEligibility.snapshotEligibility,
               case let .success(configuration) = paywall.configuration(
                   for: offering,
                   template: template,
                   mode: mode,
                   fonts: fonts,
                   locale: locale,
                   showZeroDecimalPlacePrices: showZeroDecimalPlacePrices
               ) {
                return IntroEligibilityViewModel(
                    introEligibilityChecker: introEligibility,
                    snapshotPackages: configuration.packages,
                    resolve: resolve
                )
            }
            #endif
            return IntroEligibilityViewModel(introEligibilityChecker: introEligibility)
        }())
        self._purchaseHandler = .init(initialValue: purchaseHandler)
        self.locale = locale
        self.showZeroDecimalPlacePrices = showZeroDecimalPlacePrices
        self.error = error
    }

    var body: some View {
        // Note: preferences need to be applied after `.toolbar` call
        self.content
            .preference(key: PurchaseInProgressPreferenceKey.self,
                        value: self.purchaseHandler.packageBeingPurchased)
            .preference(key: PurchasedResultPreferenceKey.self,
                        value: .init(
                            data: self.purchaseHandler.sessionPurchaseResult,
                            diffKey: self.purchaseHandler.sessionPurchaseResult == .cancelled ?
                            self.purchaseHandler.consecutiveCancellationRequestID : nil
                        ))
            .preference(key: RestoredCustomerInfoPreferenceKey.self,
                        value: self.purchaseHandler.restoredCustomerInfo)
            .preference(key: RestoreInProgressPreferenceKey.self,
                        value: self.purchaseHandler.restoreInProgress)
            .preference(key: PurchaseErrorPreferenceKey.self,
                        value: self.purchaseHandler.purchaseError as NSError?)
            .preference(key: RestoreErrorPreferenceKey.self,
                        value: self.purchaseHandler.restoreError as NSError?)
    }

    @ViewBuilder
    private func paywallView(withConfig configuration: Result<TemplateViewConfiguration, any Error>) -> some View {
        if let error {
            DefaultPaywallView(
                handler: purchaseHandler,
                warning: .from(error: error),
                offering: offering,
                isFooterPaywall: mode != .fullScreen
            )
        } else {
            self.paywall
                .createView(
                    for: self.offering,
                    template: self.template,
                    configuration: configuration,
                    introEligibility: self.introEligibility,
                    mode: self.mode,
                    purchaseHandler: purchaseHandler
                )
        }
    }

    @ViewBuilder
    private var content: some View {
        let configuration = self.paywall.configuration(
            for: self.offering,
            template: self.template,
            mode: self.mode,
            fonts: self.fonts,
            locale: self.locale,
            showZeroDecimalPlacePrices: self.showZeroDecimalPlacePrices
        )
        let view = paywallView(withConfig: configuration)
            .environment(\.locale, self.locale)
            .environment(\.layoutDirection, self.locale.swiftUILayoutDirection)
            .environmentObject(self.introEligibility)
            .environment(
                \.componentInteractionLogger,
                self.purchaseHandler.componentInteractionLogger(sessionID: self.paywallSessionID,
                                                                flowStep: nil,
                                                                onInteraction: self.paywallInteractionNotifier)
            )
            .environmentObject(self.purchaseHandler)
            .disabled(self.purchaseHandler.actionInProgress)
            .onAppear {
                if error != nil {
                    self.purchaseHandler.trackPaywallImpression(self.createEventData(forDefaultPaywall: true))
                } else {
                    switch configuration {
                    case .success:
                        self.purchaseHandler.trackPaywallImpression(self.createEventData(forDefaultPaywall: false))
                    case .failure:
                        self.purchaseHandler.trackPaywallImpression(self.createEventData(forDefaultPaywall: true))
                    }
                }
            }
            .onDisappear { self.purchaseHandler.trackPaywallClose() }
            .onChangeOf(self.purchaseHandler.hasPurchasedInSession) { hasPurchased in
                guard hasPurchased else { return }

                self.dismissAfterPurchaseCompletionCallbacks()
            }

        if self.displayCloseButton {
            NavigationView {
                // Prevents navigation bar from being showing as translucent
                if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                    view
                        .toolbar {
                            self.makeToolbar(
                                color: self.getCloseButtonColor(configuration: configuration)
                            )
                        }
                    #if !os(macOS)
                        .toolbarBackground(.hidden, for: .navigationBar)
                    #endif
                } else {
                    view
                        .toolbar {
                            self.makeToolbar(
                                color: self.getCloseButtonColor(configuration: configuration)
                            )
                        }
                }
            }
            #if !os(macOS)
            .navigationViewStyle(.stack)
            #endif
        } else {
            view
        }
    }

    private func createEventData(forDefaultPaywall: Bool) -> PaywallEvent.Data {
        return .init(
            offering: self.offering,
            paywall: forDefaultPaywall ? self.paywall.toDefaultPaywallData() : self.paywall,
            sessionID: self.paywallSessionID,
            displayMode: self.mode,
            locale: .current,
            darkMode: self.colorScheme == .dark,
            source: self.paywallSource
        )
    }

    private func getCloseButtonColor(configuration: Result<TemplateViewConfiguration, Error>) -> Color? {
        switch configuration {
        case .success(let configuration):
            return configuration.colors.closeButtonColor
        case .failure:
            return nil
        }
    }

    private func dismissAfterPurchaseCompletionCallbacks() {
        // Defer dismissal so purchase completion preferences propagate to parent modifiers first.
        DispatchQueue.main.async {
            guard self.purchaseHandler.hasPurchasedInSession else { return }

            guard let onRequestedDismissal = self.onRequestedDismissal else {
                if self.mode.isFullScreen {
                    Logger.debug(Strings.dismissing_paywall)
                    self.dismiss()
                }
                return
            }

            onRequestedDismissal()
        }
    }

    private func makeToolbar(color: Color?) -> some ToolbarContent {
        ToolbarItem(placement: .destructiveAction) {
            Button {
                guard let onRequestedDismissal = self.onRequestedDismissal else {
                    self.dismiss()
                    return
                }
                onRequestedDismissal()
            } label: {
                Image(systemName: "xmark")
                    .foregroundColor(color)
            }
            .disabled(self.purchaseHandler.actionInProgress)
            .opacity(
                self.purchaseHandler.actionInProgress
                ? Constants.purchaseInProgressButtonOpacity
                : 1
            )
            .accessibilityLabel("Dismiss")
            .accessibilityIdentifier("paywall_close_button")
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension PaywallData {
    func toDefaultPaywallData() -> PaywallData {
        PaywallData(
            id: self.id,
            templateName: PaywallData.defaultTemplate.rawValue,
            config: self.config,
            localization: self.localizedConfiguration ?? .init(title: "", callToAction: ""),
            assetBaseURL: PaywallData.defaultTemplateBaseURL,
            revision: PaywallData.revisionID,
            locale: .current
        )
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(macOS, unavailable)
@available(tvOS, unavailable)
private extension LoadedOfferingPaywallView {

    struct DisplayedPaywall: Equatable {
        var offeringIdentifier: String
        var paywallTemplate: String
        var revision: Int

        init(offering: Offering, paywall: PaywallData) {
            self.offeringIdentifier = offering.identifier
            self.paywallTemplate = paywall.templateName
            self.revision = paywall.revision
        }
    }

}

// MARK: -

// swiftlint:disable file_length

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(macOS, unavailable)
@available(tvOS, unavailable)
struct PaywallView_Previews: PreviewProvider {

    static var previews: some View {
        ForEach(Self.offerings, id: \.self) { offering in
            ForEach(Self.modes, id: \.self) { mode in
                PaywallView(
                    configuration: .init(
                        offering: offering,
                        mode: mode,
                        introEligibility: PreviewHelpers.introEligibilityChecker,
                        purchaseHandler: PreviewHelpers.makePurchaseHandler()
                    )
                )
                .previewLayout(mode.layout)
                .previewDisplayName("\(offering.paywall?.templateName ?? "")-\(mode)")
            }
        }
    }

    private static let offerings: [Offering] = [
        TestData.offeringWithIntroOffer,
        TestData.offeringWithMultiPackagePaywall,
        TestData.offeringWithSinglePackageFeaturesPaywall,
        TestData.offeringWithMultiPackageHorizontalPaywall,
        TestData.offeringWithTemplate5Paywall
    ]

    private static let modes: [PaywallViewMode] = [
        .fullScreen
    ]

    private static let colors: PaywallData.Configuration.ColorInformation = .init(
        light: TestData.lightColors,
        dark: TestData.darkColors
    )

}

// MARK: - Localization previews

/// Regression previews for RTL layout direction when a locale override is active.
/// When the system locale is LTR (e.g. English) but `overridePreferredUILocale` is set to an RTL
/// language, the paywall must render with RTL layout — not just RTL strings.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(macOS, unavailable)
@available(tvOS, unavailable)
struct PaywallLocalizationPreviews: PreviewProvider {

    static var previews: some View {
        Self.paywall(locale: "es_ES", offering: Self.spanishOffering)
            .previewDisplayName("Spanish (LTR)")
        Self.paywall(locale: "he-IL", offering: Self.hebrewOffering)
            .previewDisplayName("Hebrew (RTL)")
        Self.paywall(locale: "ar", offering: Self.arabicOffering)
            .previewDisplayName("Arabic (RTL)")
    }

    private static func paywall(locale: String, offering: Offering) -> some View {
        PaywallView(
            configuration: .init(
                offering: offering,
                mode: .fullScreen,
                introEligibility: PreviewHelpers.introEligibilityChecker,
                purchaseHandler: .mock(preferredLocaleOverride: locale)
            )
        )
        .previewLayout(.device)
    }

    private static func makeOffering(
        localization: PaywallData.LocalizedConfiguration,
        locale: String
    ) -> Offering {
        return Offering(
            identifier: "offering",
            serverDescription: "Offering",
            metadata: [:],
            paywall: .init(
                templateName: PaywallTemplate.template2.rawValue,
                config: .init(
                    packages: [PackageType.weekly.identifier,
                               PackageType.annual.identifier,
                               PackageType.monthly.identifier],
                    images: TestData.images,
                    colors: .init(
                        light: TestData.lightColors,
                        dark: TestData.lightColors
                    ),
                    // swiftlint:disable:next force_unwrapping
                    termsOfServiceURL: URL(string: "https://revenuecat.com/tos")!,
                    // swiftlint:disable:next force_unwrapping
                    privacyURL: URL(string: "https://revenuecat.com/tos")!
                ),
                localization: localization,
                assetBaseURL: TestData.paywallAssetBaseURL,
                locale: Locale(identifier: locale)
            ),
            availablePackages: [TestData.weeklyPackage,
                                TestData.monthlyPackage,
                                TestData.annualPackage],
            webCheckoutUrl: nil
        )
    }

    private static let spanishOffering = makeOffering(localization: .init(
        title: "Despierta la curiosidad de tu hijo",
        subtitle: "Accede a todo nuestro contenido educativo, confiado por miles de padres.",
        callToAction: "Comprar",
        offerDetails: "€9,99 al mes",
        features: []
    ), locale: "es_ES")

    private static let hebrewOffering = makeOffering(localization: .init(
        title: "עוררו את הסקרנות של ילדכם",
        subtitle: "גישה לכל התוכן החינוכי שלנו, בו בוטחים אלפי הורים.",
        callToAction: "לרכישה",
        offerDetails: "₪39.99 לחודש",
        features: []
    ), locale: "he-IL")

    private static let arabicOffering = makeOffering(localization: .init(
        title: "أيقظ فضول طفلك",
        subtitle: "استمتع بجميع محتوياتنا التعليمية، التي يثق بها آلاف الآباء.",
        callToAction: "اشترِ الآن",
        offerDetails: "9.99 $ شهريًا",
        features: []
    ), locale: "ar")

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private extension PaywallViewMode {

    var layout: PreviewLayout {
        switch self {
        case .fullScreen: return .device
        case .footer, .condensedFooter: return .sizeThatFits
        }
    }

}

#endif

#endif
