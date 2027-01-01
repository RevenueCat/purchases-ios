//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ButtonComponentView.swift
//
//  Created by Jay Shortway on 02/10/2024.

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ButtonComponentView: View {
    @Environment(\.nativePaywallCloseEnabled) private var nativeCloseEnabled
    @Environment(\.nativePaywallRegistrationOnly) private var registrationOnly
    @Environment(\.openURL) private var openURL
    @Environment(\.openSheet) private var openSheet
    @Environment(\.restoreInitiatedAction)
    private var restoreInitiatedAction: RestoreInitiatedAction?
    @Environment(\.offerCodeRedemptionInitiatedAction)
    private var offerCodeRedemptionInitiatedAction: OfferCodeRedemptionInitiatedAction?
    @State private var inAppBrowserURL: URL?
    @State private var showCustomerCenter = false
    @State private var offerCodeRedemptionSheet = false
    @State private var showingWebPaywallLinkAlert = false
    @State private var showingPurchaseUnavailableAlert = false

    @EnvironmentObject
    private var purchaseHandler: PurchaseHandler

    @EnvironmentObject
    private var packageContext: PackageContext

    @EnvironmentObject
    private var introOfferEligibilityContext: IntroOfferEligibilityContext

    @EnvironmentObject
    private var paywallPromoOfferCache: PaywallPromoOfferCache

    @Environment(\.componentViewState)
    private var componentViewState

    @Environment(\.screenCondition)
    private var screenCondition

    @Environment(\.paywallWindowSize)
    private var paywallWindowSize

    @Environment(\.customPaywallVariables)
    private var customVariables

    @Environment(\.selectedPackageId)
    private var selectedPackageId

    @Environment(\.componentInteractionLogger) var componentInteractionLogger
    @Environment(\.urlOpenedNotifier) private var urlOpenedNotifier
    @Environment(\.workflowTriggerAction) private var workflowTriggerAction
    @Environment(\.closeWorkflowAction) private var closeWorkflowAction
    @Environment(\.workflowNavigateBackHandler) private var workflowNavigateBackHandler
    @Environment(\.workflowRenderingContext) private var workflowRenderingContext

    private let viewModel: ButtonComponentViewModel
    private let onDismiss: () -> Void

    internal init(viewModel: ButtonComponentViewModel,
                  onDismiss: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
    }

    /// Show activity indicator only if restore action in purchase handler
    var showActivityIndicatorOverContent: Bool {
        return Self.shouldShowActivityIndicator(
            isRestoreAction: self.viewModel.isRestoreAction,
            for: self.purchaseHandler.actionTypeInProgress
        )
    }

    static func shouldShowActivityIndicator(
        isRestoreAction: Bool,
        for actionType: PurchaseHandler.ActionType?
    ) -> Bool {
        guard isRestoreAction, let actionType else {
            return false
        }

        switch actionType {
        case .purchase, .pendingPurchaseContinuation, .externalPurchasePreparation:
            return false
        case .restore, .pendingRestoreContinuation:
            return true
        }
    }

    /// Disable for any type of purchase handler action
    var shouldBeDisabled: Bool {
        return self.viewModel.isRestoreAction && self.purchaseHandler.actionInProgress
    }

    var body: some View {
        let isEligibleForIntroOffer = self.introOfferEligibilityContext.isEligible(
            package: self.packageContext.package
        )
        let isEligibleForPromoOffer = self.paywallPromoOfferCache.isMostLikelyEligible(
            for: self.packageContext.package
        )

        if !self.viewModel.hasUnknownAction,
           self.viewModel.visible(
               state: self.componentViewState,
               condition: self.screenCondition,
               isEligibleForIntroOffer: isEligibleForIntroOffer,
               isEligibleForPromoOffer: isEligibleForPromoOffer,
               selectedPackageId: self.selectedPackageId,
               customVariables: self.customVariables,
               windowSize: self.paywallWindowSize
           ) {
            NativePaywallCloseButton(
                enabled: self.nativeCloseEnabled
                    && self.resolvedNativeNavigationRole != nil,
                accessibilityLabel: self.viewModel.localizedBundle.localizedString(
                    forKey: self.nativeNavigationRole == .back ? "Go back" : "Close", value: nil, table: nil
                ),
                role: self.nativeNavigationRole,
                isWorkflowClose: self.viewModel.component.isCloseWorkflowAction,
                componentIdentifier: ObjectIdentifier(self.viewModel),
                interactionEnabled: !self.purchaseHandler.actionInProgress,
                registrationDelayMilliseconds: self.viewModel.component.transition?.animation?.msDelay ?? 0,
                action: {
                    guard !self.purchaseHandler.actionInProgress else { return }
                    try await self.performAction()
                },
                content: { self.configuredButton }
            )
        } else if self.registrationOnly {
            // A hidden sibling needs no space, but must not be mistaken for a native toolbar action.
            Color.clear.frame(width: 0, height: 0)
                .preference(key: NativePaywallInvisibleButtonsKey.self, value: [ObjectIdentifier(self.viewModel)])
        }
    }

    private var nativeNavigationRole: NativePaywallCloseCoordinator.Role {
        self.resolvedNativeNavigationRole ?? .close
    }

    private var resolvedNativeNavigationRole: NativePaywallCloseCoordinator.Role? {
        self.viewModel.nativeNavigationRole(
            dismissesPaywall: self.dismissesPaywall,
            useNativeIfPossible: self.viewModel.useNativeIfPossible(
                state: self.componentViewState,
                condition: self.screenCondition,
                isEligibleForIntroOffer: self.introOfferEligibilityContext.isEligible(
                    package: self.packageContext.package
                ),
                isEligibleForPromoOffer: self.paywallPromoOfferCache.isMostLikelyEligible(
                    for: self.packageContext.package
                ),
                selectedPackageId: self.selectedPackageId,
                customVariables: self.customVariables,
                windowSize: self.paywallWindowSize
            )
        )
    }

    private var configuredButton: some View {
        let isEligibleForIntroOffer = self.introOfferEligibilityContext.isEligible(
            package: self.packageContext.package
        )
        let isEligibleForPromoOffer = self.paywallPromoOfferCache.isMostLikelyEligible(
            for: self.packageContext.package
        )

        return AsyncButton {
            try await performAction()
        } label: {
            StackComponentView(
                viewModel: self.viewModel.stackViewModel,
                onDismiss: self.onDismiss,
                showActivityIndicatorOverContent: self.showActivityIndicatorOverContent
            )
            .environment(\.paywallGlassInteractive, true)
            .redactedWhileOfferEligibilityLoads(
                self.viewModel,
                isEligibleForIntroOffer: isEligibleForIntroOffer,
                isEligibleForPromoOffer: isEligibleForPromoOffer
            ) { intro, promo in
                self.viewModel.visible(
                    state: self.componentViewState,
                    condition: self.screenCondition,
                    isEligibleForIntroOffer: intro,
                    isEligibleForPromoOffer: promo,
                    selectedPackageId: self.selectedPackageId,
                    customVariables: self.customVariables,
                    windowSize: self.paywallWindowSize
                )
            }
        }
        .glassButtonStyle(if: self.viewModel.stackViewModel.hasGlassEffect)
        .applyIfLet(self.derivedAccessibilityLabel, apply: { view, label in
            view.accessibilityLabel(label)
        })
        .withTransition(viewModel.component.transition)
        .disabled(self.shouldBeDisabled)
        .opacity(self.shouldBeDisabled ? 0.35 : 1.0)
        .offset(x: self.workflowRenderingContext.isHeader ? -self.headerPageOffset : 0)
        .opacity(self.workflowRenderingContext.isHeader ? self.headerButtonOpacity : 1)
        .purchaseUnavailableAlert(isPresented: self.$showingPurchaseUnavailableAlert,
                                  localizedBundle: self.viewModel.localizedBundle)
        #if canImport(SafariServices) && canImport(UIKit)
        .sheet(isPresented: .isNotNil(self.$inAppBrowserURL)) {
            let url = self.inAppBrowserURL!
            SafariView(url: url)
                // Reported here rather than when the URL is assigned, so the listener only hears about
                // in-app browser opens that actually made it on screen.
                .onAppear { self.urlOpenedNotifier(url) }
        }
        #if os(iOS)
        .applyIf(self.viewModel.opensCustomerCenter, apply: { view in
            view.presentCustomerCenter(
                isPresented: self.$showCustomerCenter,
                purchaseHandler: self.purchaseHandler,
                onDismiss: {
                    self.showCustomerCenter = false
                }
            )
        })
        #endif
        #endif
    }

    /// Resolved through the same `dismissalAction` the tap itself goes through, so the announced
    /// word cannot drift from where the button actually leads.
    private var dismissesPaywall: Bool {
        let dismissal = WorkflowPaywallView.dismissalAction(
            canNavigateBack: self.workflowRenderingContext.canNavigateBack,
            hasPurchasedInSession: self.purchaseHandler.hasPurchasedInSession
        )

        let dismissesWorkflow: Bool
        if case .dismissWorkflow = dismissal {
            dismissesWorkflow = true
        } else {
            dismissesWorkflow = false
        }

        return dismissesWorkflow
    }

    private var derivedAccessibilityLabel: String? {
        self.viewModel.derivedAccessibilityLabel(dismissesPaywall: self.dismissesPaywall)
    }

    private var headerPageOffset: CGFloat {
        return self.workflowRenderingContext.pageTransition.pageOffset
    }

    private var headerButtonOpacity: CGFloat {
        return self.workflowRenderingContext.pageTransition.headerButtonOpacity
    }

    private func performAction() async throws {
        // Intentionally track before branching so .unknown actions are surfaced as diagnostic telemetry.
        // Events with componentValue == "unknown" should be excluded from product funnel analytics.
        // Note: .workflowTrigger actions send only a flow event, before the workflow changes step.
        guard !Self.trackInteractionAndTriggerWorkflow(
            viewModel: self.viewModel,
            triggerWorkflow: self.workflowTriggerAction,
            interactionLogger: self.componentInteractionLogger
        ) else { return }

        switch viewModel.action {
        case .restorePurchases:
            try await restorePurchases()
        case .navigateTo(let destination):
            try await navigateTo(destination: destination)
        case .navigateBack:
            self.navigateBack()
        case .closeWorkflow:
            self.closeWorkflow()
        case .workflowTrigger:
            Logger.warning(
                Strings.paywall_workflow_trigger_not_handled(componentName: self.viewModel.component.name)
            )
        case .unknown:
            Logger.warning(
                Strings.paywall_unknown_button_action_tracked_for_diagnostics(
                    componentName: self.viewModel.component.name,
                    actionValue: self.viewModel.action.paywallComponentInteractionValue
                )
            )
        case .sheet(let sheet):
            if let sheet, let sheetStackViewModel = self.viewModel.sheetStackViewModel {
                let sheetViewModel = SheetViewModel(
                    sheet: sheet,
                    sheetStackViewModel: sheetStackViewModel,
                    packageValidator: self.viewModel.sheetPackageValidator
                )
                openSheet(sheetViewModel)
            }
        }
    }

    private func navigateBack() {
        if let workflowNavigateBackHandler {
            workflowNavigateBackHandler()
        } else {
            onDismiss()
        }
    }

    private func closeWorkflow() {
        if let closeWorkflowAction {
            closeWorkflowAction()
        } else {
            Logger.warning(
                Strings.paywall_close_workflow_action_not_handled(componentName: self.viewModel.component.name)
            )
        }
    }

    /// - Returns: whether the workflow consumed the tap.
    static func trackInteractionAndTriggerWorkflow(
        viewModel: ButtonComponentViewModel,
        triggerWorkflow: ((String) -> Bool)?,
        interactionLogger: ComponentInteractionLogger
    ) -> Bool {
        let interaction = PaywallEvent.ComponentInteractionData.paywallNonPurchaseButtonAction(
            componentName: viewModel.component.name,
            componentValue: viewModel.action.paywallComponentInteractionValue,
            componentURL: viewModel.action.paywallComponentInteractionURL
        )
        let isWorkflowTrigger: Bool
        if case .workflowTrigger = viewModel.action {
            isWorkflowTrigger = true
        } else {
            isWorkflowTrigger = false
        }

        if isWorkflowTrigger {
            interactionLogger.sendFlowEventOnly(interaction)
        }
        if let id = viewModel.id, let triggerWorkflow, triggerWorkflow(id) {
            return true
        }
        if !isWorkflowTrigger {
            interactionLogger(interaction)
        }
        return false
    }

    private func restorePurchases() async throws {
        guard !self.purchaseHandler.actionInProgress else { return }

        if let interceptor = self.restoreInitiatedAction {
            Logger.debug(Strings.restore_purchases_gate_start)
            let result = await self.purchaseHandler.withPendingRestoreContinuation {
                await withCheckedContinuation { continuation in
                    interceptor(resume: ResumeAction { shouldProceed in
                        Logger.debug(Strings.restore_purchases_gate_finish(with: shouldProceed))
                        continuation.resume(returning: shouldProceed)
                    })
                }
            }
            guard result else { return }
        }

        Logger.debug(Strings.restoring_purchases)

        let (customerInfo, success) = try await self.purchaseHandler.restorePurchases()
        if success {
            Logger.debug(Strings.restored_purchases)
        } else {
            Logger.debug(Strings.restore_purchases_with_empty_result)
        }

        self.purchaseHandler.setRestored(customerInfo, success: success)
    }

    private func navigateTo(destination: ButtonComponentViewModel.Destination) async throws {
        switch destination {
        case .customerCenter:
            guard !purchaseHandler.isCustomerCenterPreview else { return }
            self.showCustomerCenter = true
        case .offerCodeRedemptionSheet:
            Task {
                await self.openCodeRedemptionSheet()
            }
        case .url(let url, let method),
                .privacyPolicy(let url, let method),
                .terms(let url, let method):
            if purchaseHandler.isCustomerCenterPreview {
                self.openURL(url)
                return
            }
            Browser.navigateTo(url: url,
                               method: method,
                               openURL: self.openURL,
                               inAppBrowserURL: self.$inAppBrowserURL,
                               onURLOpened: self.urlOpenedNotifier.callAsFunction)
        case .unknown:
            break
        case .webPaywallLink(url: let url, method: let method):
            try await self.openWebPaywallLink(url: url, method: method)
        }
    }

    private func openCodeRedemptionSheet() async {
        guard !purchaseHandler.isCustomerCenterPreview else { return }
        // Check if there's an offer code redemption interceptor
        if let interceptor = self.offerCodeRedemptionInitiatedAction {
            // Wait for the interceptor to call resume before proceeding
            let result = await self.purchaseHandler.withPendingPurchaseContinuation {
                await withCheckedContinuation { continuation in
                    interceptor(resume: ResumeAction { shouldProceed in
                        continuation.resume(returning: shouldProceed)
                    })
                }
            }
            guard result else { return }
        }

#if os(iOS) && !targetEnvironment(macCatalyst)
        // Call the method only if available
        Purchases.shared.presentCodeRedemptionSheet()
#else
        // Handle the case for unsupported platforms (e.g., watchOS, macOS)
        print("presentCodeRedemptionSheet is unavailable on this platform")
#endif
    }

    @MainActor
    private func openWebPaywallLink(url: URL, method: PaywallComponent.ButtonComponent.URLMethod) async throws {
        guard !self.purchaseHandler.actionInProgress else {
            return
        }

        if purchaseHandler.isCustomerCenterPreview {
            if try await purchaseHandler.performCustomerCenterPreviewCheckout(url: url) {
                self.onDismiss()
            }
            return
        }

        switch await ExternalPurchaseLink.action(for: url, method: method, purchaseHandler: self.purchaseHandler) {
        case let .open(url):
            self.open(webPaywallLink: url)
        case .tellCustomerThePurchaseIsUnavailable:
            self.showingPurchaseUnavailableAlert = true
        case .nothing:
            break
        }
    }

    @MainActor
    private func open(webPaywallLink url: URL) {
        self.purchaseHandler.invalidateCustomerInfoCache()
#if os(watchOS)
        // watchOS doesn't support openURL with a completion handler, so we're just opening the URL.
        openURL(url)
#else
        openURL(url) { success in
            if success {
                Logger.debug(Strings.successfully_opened_url_external_browser(url.absoluteString))
            } else {
                Logger.error(Strings.failed_to_open_url_external_browser(url.absoluteString))
            }
        }
#endif
        self.purchaseHandler.signalWebCheckoutOpened()
        onDismiss()
    }
}

#if os(iOS)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension ButtonComponentViewModel {

    var opensCustomerCenter: Bool {
        guard case .navigateTo(destination: .customerCenter) = self.action else {
            return false
        }

        return true
    }

}
#endif

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ButtonComponentView_Previews: PreviewProvider {

    static var previews: some View {
        // swiftlint:disable force_try
        let localizationProvider = LocalizationProvider(
            locale: Locale.current,
            localizedStrings: [
                "buttonText": PaywallComponentsData.LocalizationData.string("Do something")
            ]
        )
        let offering = Offering(
            identifier: "",
            serverDescription: "",
            availablePackages: [],
            webCheckoutUrl: nil
        )

        // Default: button renders normally
        VStack {
            ButtonComponentView(
                viewModel: try! .init(
                    component: .init(
                        action: .navigateBack,
                        stack: .init(
                            components: [
                                PaywallComponent.text(
                                    PaywallComponent.TextComponent(
                                        text: "buttonText",
                                        color: .init(light: .hex("#000000"))
                                    )
                                )
                            ],
                            backgroundColor: nil
                        )
                    ),
                    localizationProvider: localizationProvider,
                    offering: offering,
                    colorScheme: .light
                ),
                onDismiss: { }
            )
        }
        .previewRequiredPaywallsV2Properties()
        .environmentObject(PurchaseHandler.default())
        .previewLayout(.fixed(width: 400, height: 100))
        .previewDisplayName("Default")

        // visible=true vs visible=false side by side
        VStack(spacing: 16) {
            HStack {
                Text("visible=true →").font(.caption).frame(width: 120, alignment: .trailing)
                ButtonComponentView(
                    viewModel: try! .init(
                        component: .init(
                            visible: true,
                            action: .navigateBack,
                            stack: .init(
                                components: [
                                    PaywallComponent.text(
                                        PaywallComponent.TextComponent(
                                            text: "buttonText",
                                            color: .init(light: .hex("#000000"))
                                        )
                                    )
                                ],
                                backgroundColor: nil
                            )
                        ),
                        localizationProvider: localizationProvider,
                        offering: offering,
                        colorScheme: .light
                    ),
                    onDismiss: { }
                )
            }
            HStack {
                Text("visible=false →").font(.caption).frame(width: 120, alignment: .trailing)
                ButtonComponentView(
                    viewModel: try! .init(
                        component: .init(
                            visible: false,
                            action: .navigateBack,
                            stack: .init(
                                components: [
                                    PaywallComponent.text(
                                        PaywallComponent.TextComponent(
                                            text: "buttonText",
                                            color: .init(light: .hex("#000000"))
                                        )
                                    )
                                ],
                                backgroundColor: nil
                            )
                        ),
                        localizationProvider: localizationProvider,
                        offering: offering,
                        colorScheme: .light
                    ),
                    onDismiss: { }
                )
                Spacer()
                Text("(hidden)").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding()
        .previewRequiredPaywallsV2Properties()
        .environmentObject(PurchaseHandler.default())
        .previewLayout(.fixed(width: 400, height: 120))
        .previewDisplayName("visible=true vs visible=false")

        // Override: hide when selected — show default (visible) vs selected (hidden)
        let selectedOverrideComponent = PaywallComponent.ButtonComponent(
            action: .navigateBack,
            stack: .init(
                components: [
                    PaywallComponent.text(
                        PaywallComponent.TextComponent(
                            text: "buttonText",
                            color: .init(light: .hex("#000000"))
                        )
                    )
                ],
                backgroundColor: nil
            ),
            overrides: [
                .init(conditions: [.selected], properties: .init(visible: false))
            ]
        )
        VStack(spacing: 16) {
            HStack {
                Text("state=default →").font(.caption).frame(width: 120, alignment: .trailing)
                ButtonComponentView(
                    viewModel: try! .init(
                        component: selectedOverrideComponent,
                        localizationProvider: localizationProvider,
                        offering: offering,
                        colorScheme: .light
                    ),
                    onDismiss: { }
                )
                .environment(\.componentViewState, .default)
            }
            HStack {
                Text("state=selected →").font(.caption).frame(width: 120, alignment: .trailing)
                ButtonComponentView(
                    viewModel: try! .init(
                        component: selectedOverrideComponent,
                        localizationProvider: localizationProvider,
                        offering: offering,
                        colorScheme: .light
                    ),
                    onDismiss: { }
                )
                .environment(\.componentViewState, .selected)
                Spacer()
                Text("(hidden)").font(.caption).foregroundColor(.secondary)
            }
        }
        .padding()
        .previewRequiredPaywallsV2Properties()
        .environmentObject(PurchaseHandler.default())
        .previewLayout(.fixed(width: 400, height: 120))
        .previewDisplayName("Override: hide when selected")
        // swiftlint:enable force_try
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
fileprivate extension ButtonComponentViewModel {

    convenience init(
        component: PaywallComponent.ButtonComponent,
        localizationProvider: LocalizationProvider,
        offering: Offering,
        colorScheme: ColorScheme
    ) throws {
        let factory = ViewModelFactory()
        let stackViewModel = try factory.toStackViewModel(
            component: component.stack,
            packageValidator: factory.packageValidator,
            purchaseButtonCollector: nil,
            localizationProvider: localizationProvider,
            uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
            offering: offering,
            colorScheme: colorScheme
        )

        try self.init(
            component: component,
            localizationProvider: localizationProvider,
            offering: offering,
            stackViewModel: stackViewModel,
            uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
        )
    }

}

#endif

#endif
