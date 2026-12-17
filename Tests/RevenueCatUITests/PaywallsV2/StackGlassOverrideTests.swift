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

    private static func glass(
        _ viewModel: StackComponentViewModel,
        selected: Bool
    ) -> GlassEffectModifier.GlassInfo? {
        viewModel.styles(
            state: selected ? .selected : .default,
            condition: .compact,
            isEligibleForIntroOffer: false,
            isEligibleForPromoOffer: false,
            selectedPackageId: nil,
            customVariables: [:],
            colorScheme: .light,
            isGlassAvailable: true
        ).glass
    }

}

#endif
