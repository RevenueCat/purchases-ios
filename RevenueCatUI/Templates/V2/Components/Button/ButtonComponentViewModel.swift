//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ButtonComponentViewModel.swift
//
//  Created by Jay Shortway on 02/10/2024.
//

import Foundation
@_spi(Internal) import RevenueCat
#if !os(tvOS) // For Paywalls V2

typealias PresentedButtonPartial = PaywallComponent.PartialButtonComponent

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class ButtonComponentViewModel: OfferEligibilityVisibilityDependency {

    /// A mirror of ButtonComponent.Action, with the sole purpose of being able to change the type of urlLid parameters
    /// of some Destination's to actual URLs.
    enum Action {
        case restorePurchases
        case navigateTo(destination: Destination)
        case sheet(RevenueCat.PaywallComponent.ButtonComponent.Sheet?)
        case navigateBack
        case workflowTrigger
        case closeWorkflow
        case unknown
    }

    /// A mirror of ButtonComponent.Destination, with any urlLid parameters changed to be of the actual URL type. This
    /// allows us to verify the URLs exist and are properly formatted, before making them available to the view layer.
    /// This way the view layer doesn't need to handle this error scenario.
    enum Destination {
        case customerCenter
        case offerCodeRedemptionSheet
        case url(url: URL, method: PaywallComponent.ButtonComponent.URLMethod)
        case privacyPolicy(url: URL, method: PaywallComponent.ButtonComponent.URLMethod)
        case terms(url: URL, method: PaywallComponent.ButtonComponent.URLMethod)
        case webPaywallLink(url: URL, method: PaywallComponent.ButtonComponent.URLMethod)
        case unknown
    }

    let component: PaywallComponent.ButtonComponent
    let id: String?
    let localizationProvider: LocalizationProvider
    let action: Action
    let stackViewModel: StackComponentViewModel
    let sheetStackViewModel: StackComponentViewModel?
    let sheetPackageValidator: PackageValidator?

    private let componentVisible: Bool?
    private let announcesOwnContent: Bool
    let localizedBundle: Bundle
    private let uiConfigProvider: UIConfigProvider
    private let presentedOverrides: PresentedOverrides<PresentedButtonPartial>?
    let dependsOnOfferEligibility: Bool

    // swiftlint:disable:next cyclomatic_complexity
    init(
        component: PaywallComponent.ButtonComponent,
        localizationProvider: LocalizationProvider,
        offering: Offering,
        stackViewModel: StackComponentViewModel,
        sheetStackViewModel: StackComponentViewModel? = nil,
        sheetPackageValidator: PackageValidator? = nil,
        uiConfigProvider: UIConfigProvider,
        discardRules: Bool = false
    ) throws {
        self.component = component
        self.id = component.id
        self.localizationProvider = localizationProvider
        self.stackViewModel = stackViewModel
        self.sheetStackViewModel = sheetStackViewModel
        self.sheetPackageValidator = sheetPackageValidator
        self.componentVisible = component.visible
        self.uiConfigProvider = uiConfigProvider
        let presentedOverrides = component.overrides?.toPresentedOverrides(discardRules: discardRules)
        self.presentedOverrides = presentedOverrides
        self.dependsOnOfferEligibility = presentedOverrides?.contains(where: \.dependsOnOfferEligibility) ?? false

        let localizedStrings = localizationProvider.localizedStrings

        // Mapping ButtonComponent.Action to ButtonComponentViewModel.Action to verify that any passed-in urlLids exist
        // in localizedStrings:
        switch component.action {
        case .restorePurchases:
            self.action = .restorePurchases
        case .navigateTo(let destination):
            switch destination {
            case .customerCenter:
                self.action = .navigateTo(destination: .customerCenter)
            case .offerCode:
                self.action = .navigateTo(destination: .offerCodeRedemptionSheet)
            case .url(let urlLid, let method):
                self.action = .navigateTo(
                    destination: .url(url: try localizedStrings.urlFromLid(urlLid), method: method)
                )
            case .privacyPolicy(let urlLid, let method):
                self.action = .navigateTo(
                    destination: .privacyPolicy(url: try localizedStrings.urlFromLid(urlLid), method: method)
                )
            case .terms(let urlLid, let method):
                self.action = .navigateTo(
                    destination: .terms(url: try localizedStrings.urlFromLid(urlLid), method: method)
                )
            case .webPaywallLink(urlLid: let urlLid, method: let method):
                self.action = .navigateTo(
                    destination: .webPaywallLink(url: try localizedStrings.urlFromLid(urlLid), method: method)
                )
            case .unknown:
                self.action = .unknown
            case .sheet(let sheet):
                self.action = .sheet(sheet)
            }
        case .navigateBack:
            self.action = component.isCloseWorkflowAction ? .closeWorkflow : .navigateBack
        case .workflowTrigger:
            self.action = .workflowTrigger
        case .unknown:
            self.action = .unknown
        }

        // Both resolved once here: the stack walk is the expensive part, and looking up the
        // localized bundle repeatedly would repeat a path search on every render.
        self.announcesOwnContent = stackViewModel.containsAnnounceableContent
        self.localizedBundle = Localization.localizedBundle(localizationProvider.locale)
    }

    /// A screen reader label for buttons that announce nothing on their own, like an icon-only
    /// close button. `nil` when the button already announces something, or when the action's
    /// meaning is opaque to us.
    ///
    /// `dismissesPaywall` distinguishes the two things a `navigate_back` button can do: inside a
    /// workflow with somewhere to go back to it returns the user to the previous step, otherwise it
    /// dismisses. The caller resolves that, so the word matches where the tap actually leads.
    func derivedAccessibilityLabel(dismissesPaywall: Bool) -> String? {
        guard !self.announcesOwnContent else {
            return nil
        }

        let key: String?
        switch self.action {
        case .navigateBack:
            key = dismissesPaywall ? "Close" : "Go back"
        case .closeWorkflow:
            key = "Close"
        case .restorePurchases:
            key = "Restore purchases"
        case .navigateTo(.privacyPolicy):
            key = "Privacy policy"
        case .navigateTo(.terms):
            key = "Terms and conditions"
        case .navigateTo(.customerCenter):
            key = "Manage subscription"
        case .navigateTo(.offerCodeRedemptionSheet):
            key = "Redeem code"
        case .navigateTo(.url), .navigateTo(.webPaywallLink), .navigateTo(.unknown),
             .sheet, .workflowTrigger, .unknown:
            key = nil
        }

        guard let key else {
            return nil
        }

        return self.localizedBundle.localizedString(forKey: key, value: nil, table: nil)
    }

    var hasUnknownAction: Bool {
        switch self.action {
        case .navigateTo(destination: let destination):
            if case .offerCodeRedemptionSheet = destination {
#if os(iOS) && !targetEnvironment(macCatalyst)
                    return false
#else
                    return true
#endif
            } else {
                return false
            }
        case .workflowTrigger: return false
        case .unknown: return true
        default: return false
        }
    }

    func nativeNavigationRole(
        dismissesPaywall: Bool,
        useNativeIfPossible: Bool? = nil
    ) -> NativePaywallCloseCoordinator.Role? {
        guard useNativeIfPossible ?? self.component.useNativeIfPossible else { return nil }
        switch self.action {
        case .navigateBack: return dismissesPaywall ? .close : .back
        case .closeWorkflow: return .close
        default: return nil
        }
    }

    var isRestoreAction: Bool {
        switch self.action {
        case .restorePurchases:
            return true
        case .navigateTo:
            return false
        case .navigateBack:
            return false
        case .workflowTrigger:
            return false
        case .closeWorkflow:
            return false
        case .unknown:
            return false
        case .sheet:
            return false
        }
    }

    // swiftlint:disable:next function_parameter_count
    func visible(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        selectedPackageId: String?,
        customVariables: [String: CustomVariableValue],
        windowSize: CGSize? = nil
    ) -> Bool {
        self.partial(
            state: state, condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer, isEligibleForPromoOffer: isEligibleForPromoOffer,
            selectedPackageId: selectedPackageId, customVariables: customVariables, windowSize: windowSize
        )?.visible ?? self.componentVisible ?? true
    }

    // swiftlint:disable:next function_parameter_count
    func useNativeIfPossible(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        selectedPackageId: String?,
        customVariables: [String: CustomVariableValue],
        windowSize: CGSize? = nil
    ) -> Bool {
        self.partial(
            state: state, condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer, isEligibleForPromoOffer: isEligibleForPromoOffer,
            selectedPackageId: selectedPackageId, customVariables: customVariables, windowSize: windowSize
        )?.useNativeIfPossible ?? self.component.useNativeIfPossible
    }

    // swiftlint:disable:next function_parameter_count
    private func partial(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        selectedPackageId: String?,
        customVariables: [String: CustomVariableValue],
        windowSize: CGSize?
    ) -> PresentedButtonPartial? {
        let conditionContext = self.uiConfigProvider.conditionContext(
            selectedPackageId: selectedPackageId,
            customVariables: customVariables,
            windowSize: windowSize
        )

        return PresentedButtonPartial.buildPartial(
            state: state,
            condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: isEligibleForPromoOffer,
            conditionContext: conditionContext,
            with: self.presentedOverrides
        )
    }

}

extension PresentedButtonPartial: PresentedPartial {

    static func combine(
        _ base: PaywallComponent.PartialButtonComponent?,
        with other: PaywallComponent.PartialButtonComponent?
    ) -> Self {
        return .init(
            visible: other?.visible ?? base?.visible,
            useNativeIfPossible: other?.useNativeIfPossible ?? base?.useNativeIfPossible
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension ButtonComponentViewModel.Action {

    var paywallComponentInteractionValue: String {
        switch self {
        case .restorePurchases:
            return "restore_purchases"
        case .navigateBack:
            return "navigate_back"
        case .workflowTrigger:
            return "workflow"
        case .closeWorkflow:
            return "close_workflow"
        case .unknown:
            return "unknown"
        case .sheet:
            return "navigate_to_sheet"
        case .navigateTo(let destination):
            return destination.paywallComponentInteractionValue
        }
    }

    var paywallComponentInteractionURL: URL? {
        switch self {
        case .navigateTo(let destination):
            return destination.paywallComponentInteractionURL
        case .restorePurchases, .navigateBack, .workflowTrigger, .closeWorkflow, .unknown, .sheet:
            return nil
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension ButtonComponentViewModel.Destination {

    fileprivate var paywallComponentInteractionValue: String {
        switch self {
        case .customerCenter:
            return "navigate_to_customer_center"
        case .offerCodeRedemptionSheet:
            return "navigate_to_offer_code"
        case .url:
            return "navigate_to_url"
        case .privacyPolicy:
            return "navigate_to_privacy_policy"
        case .terms:
            return "navigate_to_terms"
        case .webPaywallLink:
            return "navigate_to_web_paywall_link"
        case .unknown:
            return "navigate_to_unknown"
        }
    }

    fileprivate var paywallComponentInteractionURL: URL? {
        switch self {
        case .url(let url, _), .privacyPolicy(let url, _), .terms(let url, _), .webPaywallLink(let url, _):
            return url
        case .customerCenter, .offerCodeRedemptionSheet, .unknown:
            return nil
        }
    }

}

#endif
