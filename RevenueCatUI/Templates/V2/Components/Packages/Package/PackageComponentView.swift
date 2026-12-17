//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PackageComponentView.swift
//
//  Created by Josh Holtz on 9/27/24.

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PackageComponentView: View {

    @EnvironmentObject
    private var packageContext: PackageContext

    @EnvironmentObject
    private var introOfferEligibilityContext: IntroOfferEligibilityContext

    @EnvironmentObject
    private var paywallPromoOfferCache: PaywallPromoOfferCache

    @Environment(\.screenCondition)
    private var screenCondition

    @Environment(\.paywallWindowSize)
    private var paywallWindowSize

    @Environment(\.customPaywallVariables)
    private var customVariables

    @Environment(\.selectedPackageId)
    private var selectedPackageId

    let viewModel: PackageComponentViewModel
    let onDismiss: () -> Void

    private var packageViewState: ComponentViewState {
        // Gets selected package context from parent heirarchy
        guard let selectedPackage = packageContext.package,
                let package = viewModel.package else {
            return .default
        }

        return selectedPackage.identifier == package.identifier ? .selected : .default
    }

    var body: some View {
        let packageViewState = self.packageViewState
        let isEligibleForIntroOffer = self.introOfferEligibilityContext.isEligible(
            package: self.viewModel.package
        )
        let isEligibleForPromoOffer = self.paywallPromoOfferCache.isMostLikelyEligible(
            for: self.viewModel.package
        )

        if let package = self.viewModel.package,
           viewModel.visible(
               state: packageViewState,
               condition: screenCondition,
               isEligibleForIntroOffer: isEligibleForIntroOffer,
               isEligibleForPromoOffer: isEligibleForPromoOffer,
               selectedPackageId: selectedPackageId,
               customVariables: customVariables,
               windowSize: paywallWindowSize
           ) {
            StackComponentView(
                viewModel: self.viewModel.stackViewModel,
                onDismiss: self.onDismiss
            )
            .environment(\.paywallGlassInteractive, true)
            .redactedWhileOfferEligibilityLoads(
                self.viewModel,
                isEligibleForIntroOffer: isEligibleForIntroOffer,
                isEligibleForPromoOffer: isEligibleForPromoOffer
            ) { intro, promo in
                self.viewModel.visible(
                    state: packageViewState,
                    condition: self.screenCondition,
                    isEligibleForIntroOffer: intro,
                    isEligibleForPromoOffer: promo,
                    selectedPackageId: self.selectedPackageId,
                    customVariables: self.customVariables,
                    windowSize: self.paywallWindowSize
                )
            }
            .environment(\.componentViewState, packageViewState)
            .modifier(PackageContentContextModifier(
                package: package,
                variableContext: self.packageContext.variableContext
            ))
            .packageSelectorIfNeeded(
                packageContext: self.packageContext,
                package: package,
                componentName: self.viewModel.componentName,
                hasPurchaseButton: self.viewModel.hasPurchaseButton,
                hapticFeedbackEnabled: self.viewModel.hapticFeedbackEnabled
            )
            .glassButtonStyle(if: self.viewModel.stackViewModel.hasGlassEffect && !self.viewModel.hasPurchaseButton)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PackageContentContextModifier: ViewModifier {

    @StateObject
    private var packageContext: PackageContext

    let package: Package
    let variableContext: PackageContext.VariableContext

    init(package: Package, variableContext: PackageContext.VariableContext) {
        self.package = package
        self.variableContext = variableContext
        self._packageContext = StateObject(wrappedValue: PackageContext(
            package: package,
            variableContext: variableContext
        ))
    }

    func body(content: Content) -> some View {
        // Text descendants use this row's package while sharing the parent's pricing variables.
        content
            .environmentObject(self.packageContext)
            .onChangeOf(self.package) { package in
                self.packageContext.package = package
            }
            .onChangeOf(self.variableContext) { variableContext in
                self.packageContext.variableContext = variableContext
            }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension View {

    func packageSelectorIfNeeded(
        packageContext: PackageContext,
        package: Package,
        componentName: String?,
        hasPurchaseButton: Bool,
        hapticFeedbackEnabled: Bool
    ) -> some View {
        modifier(PackageSelectorIfNeeded(
            packageContext: packageContext,
            package: package,
            componentName: componentName,
            hasPurchaseButton: hasPurchaseButton,
            hapticFeedbackEnabled: hapticFeedbackEnabled
        ))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PackageSelectorIfNeeded: ViewModifier {

    @Environment(\.componentInteractionLogger)
    private var componentInteractionLogger
    @Environment(\.planSelectionDefaultPackage)
    private var planSelectionDefaultPackage
    @Environment(\.selectionHapticFeedback)
    private var hapticFeedback

    let packageContext: PackageContext
    let package: Package
    let componentName: String?
    let hasPurchaseButton: Bool
    let hapticFeedbackEnabled: Bool

    private var isSelected: Bool {
        return self.packageContext.package?.identifier == self.package.identifier
    }

    func body(content: Content) -> some View {
        if hasPurchaseButton {
            content
        } else {
            Button {
                // Updating package with same variable context
                // This will be needed when different sets of packages
                // in different tiers
                let origin = self.packageContext.package
                if origin?.identifier != self.package.identifier {
                    self.componentInteractionLogger(
                        .paywallPackageRowSelection(
                            componentName: self.componentName,
                            destination: self.package,
                            origin: origin,
                            defaultPackage: self.planSelectionDefaultPackage
                        )
                    )
                }
                if Self.shouldTriggerHapticFeedback(
                    origin: origin,
                    destination: self.package,
                    hapticFeedbackEnabled: self.hapticFeedbackEnabled
                ) {
                    self.hapticFeedback()
                }
                self.packageContext.update(
                    package: self.package,
                    variableContext: self.packageContext.variableContext
                )
            } label: {
                content
            }
            .accessibilityAddTraits(self.isSelected ? .isSelected : [])
            .onAppear {
                if hapticFeedbackEnabled {
                    self.hapticFeedback.prepare()
                }
            }
        }
    }

    static func shouldTriggerHapticFeedback(
        origin: Package?,
        destination: Package,
        hapticFeedbackEnabled: Bool
    ) -> Bool {
        return hapticFeedbackEnabled && origin?.identifier != destination.identifier
    }
}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PackageComponentView_Previews: PreviewProvider {

    static var package: Package {
        return .init(identifier: "weekly",
                     packageType: .weekly,
                     storeProduct: .init(sk1Product: .init()),
                     offeringIdentifier: "default",
                     webCheckoutUrl: nil)
    }

    @MainActor
    static let packageContext = PackageContext(
        package: nil,
        variableContext: .init()
    )
    @MainActor
    static let packageContextSelected = PackageContext(
        package: Self.package,
        variableContext: .init()
    )

    static var stack: PaywallComponent.StackComponent {
        return .init(
            components: [
                .text(.init(
                    text: "name",
                    fontWeight: .bold,
                    color: .init(light: .hex("#000000")),
                    padding: .zero,
                    margin: .zero,
                    overrides: [
                        .init(conditions: [
                            .selected
                        ], properties: .init(
                            color: .init(light: .hex("#ff0000"))
                        ))
                    ]
                )),
                .text(.init(
                    text: "detail",
                    color: .init(light: .hex("#000000")),
                    padding: .zero,
                    margin: .zero
                ))
            ],
            dimension: .vertical(.leading, .start),
            spacing: 0,
            backgroundColor: nil,
            padding: .init(top: 10,
                           bottom: 10,
                           leading: 20,
                           trailing: 20),
            margin: .init(top: 10,
                          bottom: 10,
                          leading: 10,
                          trailing: 10),
            border: .init(color: .init(light: .hex("#cccccc")), width: 2),
            overrides: [
                .init(conditions: [
                    .selected
                ], properties: .init(
                    border: .init(color: .init(light: .hex("#ff0000")), width: 2)
                ))
            ]
        )
    }

    static var previews: some View {
        // Package
        PackageComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    packageID: "weekly",
                    isSelectedByDefault: false,
                    applePromoOfferProductCode: nil,
                    stack: stack
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "name": .string("Weekly"),
                        "detail": .string("Get for $39.99/wk")
                    ]
                ),
                offering: .init(identifier: "default",
                                serverDescription: "",
                                availablePackages: [package],
                                webCheckoutUrl: nil),
                hasPurchaseButton: false,
                colorScheme: .light
            ), onDismiss: {}
        )
        .previewRequiredPaywallsV2Properties(
            packageContext: packageContext
        )
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Package")

        // Package - Selected
        PackageComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    packageID: "weekly",
                    isSelectedByDefault: false,
                    applePromoOfferProductCode: nil,
                    stack: stack
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "name": .string("Weekly"),
                        "detail": .string("Get for $39.99/wk")
                    ]
                ),
                offering: .init(identifier: "default",
                                serverDescription: "",
                                availablePackages: [package],
                                webCheckoutUrl: nil),
                hasPurchaseButton: false,
                colorScheme: .light
            ), onDismiss: {}
        )
        .previewRequiredPaywallsV2Properties(
            packageContext: packageContextSelected
        )
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Package - Selected")
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
fileprivate extension PackageComponentViewModel {

    convenience init(
        component: PaywallComponent.PackageComponent,
        localizationProvider: LocalizationProvider,
        offering: Offering,
        hasPurchaseButton: Bool,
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

        self.init(
            component: component,
            offering: offering,
            stackViewModel: stackViewModel,
            hasPurchaseButton: hasPurchaseButton,
            uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
        )
    }

}

#endif

#endif
