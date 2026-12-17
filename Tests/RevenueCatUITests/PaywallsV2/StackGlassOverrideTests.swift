//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackGlassOverrideTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

/// Overrides only change glass, they never add it.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class StackGlassOverrideTests: TestCase {

    private static let red: PaywallComponent.ColorScheme = .init(light: .hex("#ff000080"))
    private static let blue: PaywallComponent.ColorScheme = .init(light: .hex("#0000ff80"))

    func testOverrideDoesNotAddGlassToStackWithoutGlass() {
        let viewModel = Self.viewModel(base: nil, overrides: [.init(style: .clear, tint: Self.red)])

        expect(Self.glass(viewModel, selected: true)).to(beNil())
    }

    func testStackWithGlassKeepsItWhenOverrideDoesNotMatch() {
        let viewModel = Self.viewModel(base: .init(style: .regular, tint: Self.red),
                                       overrides: [.init(style: .clear)])

        expect(Self.glass(viewModel, selected: false)) == .init(style: .regular, tint: Self.displayable(Self.red))
    }

    func testOverrideWithoutTintChangesStyleAndKeepsBaseTint() {
        let viewModel = Self.viewModel(base: .init(style: .regular, tint: Self.red),
                                       overrides: [.init(style: .clear)])

        expect(Self.glass(viewModel, selected: true)) == .init(style: .clear, tint: Self.displayable(Self.red))
    }

    func testOverrideTintWins() {
        let viewModel = Self.viewModel(base: .init(style: .regular, tint: Self.red),
                                       overrides: [.init(style: .regular, tint: Self.blue)])

        expect(Self.glass(viewModel, selected: true)) == .init(style: .regular, tint: Self.displayable(Self.blue))
    }

    func testOverrideAddsTintToGlassWithoutTint() {
        let viewModel = Self.viewModel(base: .init(style: .clear),
                                       overrides: [.init(style: .clear, tint: Self.blue)])

        expect(Self.glass(viewModel, selected: true)) == .init(style: .clear, tint: Self.displayable(Self.blue))
    }

    func testLaterOverrideWithoutTintKeepsEarlierOverrideTint() {
        let viewModel = Self.viewModel(base: .init(style: .regular, tint: Self.red),
                                       overrides: [.init(style: .regular, tint: Self.blue), .init(style: .clear)])

        expect(Self.glass(viewModel, selected: true)) == .init(style: .clear, tint: Self.displayable(Self.blue))
    }

    func testOverrideWithoutGlassEffectKeepsBaseGlass() {
        let viewModel = Self.viewModel(base: .init(style: .clear, tint: Self.red), overrides: [nil])

        expect(Self.glass(viewModel, selected: true)) == .init(style: .clear, tint: Self.displayable(Self.red))
    }

    func testHasGlassEffectComesFromTheBaseStack() {
        expect(Self.viewModel(base: nil, overrides: [.init(style: .clear)]).hasGlassEffect) == false
        expect(Self.viewModel(base: .init(style: .clear), overrides: [nil]).hasGlassEffect) == GlassSupport.isAvailable
    }

    // MARK: - Overrides on some states only

    func testIntroOfferOverrideChangesGlassOnlyWhenEligible() {
        let viewModel = Self.viewModel(base: .init(style: .regular), conditions: [.introOffer],
                                       properties: .init(glassEffect: .init(style: .clear, tint: Self.red)))

        expect(Self.style(viewModel, introOffer: false).glass) == .init(style: .regular, tint: nil)
        expect(Self.style(viewModel, introOffer: true).glass) == .init(style: .clear, tint: Self.displayable(Self.red))
    }

    func testSelectedOverrideCannotBringBackFillBorderOrShadow() {
        let viewModel = Self.viewModel(base: .init(style: .regular), conditions: [.selected], properties: .init(
            backgroundColor: Self.red,
            border: .init(color: Self.blue, width: 2),
            shadow: .init(color: Self.blue, radius: 4, x: 0, y: 4)
        ))

        let selected = Self.style(viewModel, selected: true)
        expect(selected.glass).toNot(beNil())
        expect(selected.backgroundStyle).to(beNil())
        expect(selected.border).to(beNil())
        expect(selected.shadow).to(beNil())
    }

    func testSelectedOverrideShapeChangesGlassShapeOnlyWhenSelected() {
        let corners = PaywallComponent.CornerRadiuses(topLeading: 12, topTrailing: 12,
                                                      bottomLeading: 12, bottomTrailing: 12)
        let viewModel = Self.viewModel(base: .init(style: .regular), conditions: [.selected],
                                       properties: .init(shape: .rectangle(corners)))

        expect(Self.style(viewModel, selected: false).shape) == .pill
        expect(Self.style(viewModel, selected: true).shape)
            == .rectangle(.init(topLeft: 12, topRight: 12, bottomLeft: 12, bottomRight: 12))
    }

    /// Glass only in an override: the stack keeps its fill, border and shadow in every state.
    func testGlassOnlyInOverrideKeepsFillBorderAndShadowWhenSelected() {
        let viewModel = Self.viewModel(base: nil, conditions: [.selected],
                                       properties: .init(glassEffect: .init(style: .clear)),
                                       decorated: true)

        for selected in [false, true] {
            let style = Self.style(viewModel, selected: selected)
            expect(style.glass).to(beNil())
            expect(style.backgroundStyle).toNot(beNil())
            expect(style.border).toNot(beNil())
            expect(style.shadow).toNot(beNil())
        }
    }

    // MARK: - Helpers

    private static func displayable(_ color: PaywallComponent.ColorScheme) -> DisplayableColorScheme {
        color.asDisplayable(uiConfigProvider: Self.uiConfigProvider)
    }

    private static let uiConfigProvider = UIConfigProvider(uiConfig: PreviewUIConfig.make())

    /// Each override matches the selected state. A `nil` override sets other properties but no glass.
    private static func viewModel(
        base: PaywallComponent.GlassEffect?,
        overrides: [PaywallComponent.GlassEffect?]
    ) -> StackComponentViewModel {
        return StackComponentViewModel(
            component: .init(
                components: [],
                glassEffect: base,
                overrides: overrides.map { glassEffect in
                    .init(conditions: [.selected],
                          properties: PaywallComponent.PartialStackComponent(spacing: 4, glassEffect: glassEffect))
                }
            ),
            viewModels: [],
            badgeViewModels: [],
            uiConfigProvider: Self.uiConfigProvider
        )
    }

    /// One override with `conditions`. A `decorated` stack has a fill, border and shadow.
    private static func viewModel(
        base: PaywallComponent.GlassEffect?,
        conditions: [PaywallComponent.Condition],
        properties: PaywallComponent.PartialStackComponent,
        decorated: Bool = false
    ) -> StackComponentViewModel {
        return StackComponentViewModel(
            component: .init(
                components: [],
                backgroundColor: decorated ? Self.red : nil,
                border: decorated ? .init(color: Self.blue, width: 2) : nil,
                shadow: decorated ? .init(color: Self.blue, radius: 4, x: 0, y: 4) : nil,
                glassEffect: base,
                overrides: [.init(conditions: conditions, properties: properties)]
            ),
            viewModels: [],
            badgeViewModels: [],
            uiConfigProvider: Self.uiConfigProvider
        )
    }

    private static func glass(
        _ viewModel: StackComponentViewModel,
        selected: Bool
    ) -> GlassEffectModifier.GlassInfo? {
        Self.style(viewModel, selected: selected).glass
    }

    private static func style(
        _ viewModel: StackComponentViewModel,
        selected: Bool = false,
        introOffer: Bool = false
    ) -> StackComponentStyle {
        viewModel.styles(
            state: selected ? .selected : .default,
            condition: .compact,
            isEligibleForIntroOffer: introOffer,
            isEligibleForPromoOffer: false,
            selectedPackageId: nil,
            customVariables: [:],
            colorScheme: .light,
            isGlassAvailable: true
        )
    }

}

#endif
