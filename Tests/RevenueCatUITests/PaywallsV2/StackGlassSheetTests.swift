//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackGlassSheetTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

/// A glass button that opens a bottom sheet, with glass inside the sheet too.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class StackGlassSheetTests: TestCase {

    private static let glass = PaywallComponent.GlassEffect(style: .regular)

    func testGlassButtonThatOpensASheetKeepsItsGlassAndTheSheet() throws {
        let button = try Self.button(buttonGlass: Self.glass, sheetGlass: nil)

        expect(button.stackViewModel.hasGlassEffect) == GlassSupport.isAvailable
        guard case let .sheet(sheet) = button.action else {
            fail("Expected a sheet action, got \(button.action)")
            return
        }
        expect(sheet?.id) == "glass-sheet"
        expect(button.sheetStackViewModel).toNot(beNil())
    }

    func testGlassInsideTheSheetIsKept() throws {
        let button = try Self.button(buttonGlass: nil, sheetGlass: .init(style: .clear))
        let sheetStack = try XCTUnwrap(button.sheetStackViewModel)
        guard case let .stack(glassStack) = try XCTUnwrap(sheetStack.viewModels.first) else {
            fail("Expected a stack inside the sheet")
            return
        }

        expect(button.stackViewModel.hasGlassEffect) == false
        expect(glassStack.hasGlassEffect) == GlassSupport.isAvailable
        expect(Self.style(glassStack).glass) == .init(style: .clear, tint: nil)
        expect(Self.style(glassStack).backgroundStyle).to(beNil())
    }

    // MARK: - Helpers

    /// A button that opens a sheet. The sheet holds one stack with `sheetGlass`.
    private static func button(
        buttonGlass: PaywallComponent.GlassEffect?,
        sheetGlass: PaywallComponent.GlassEffect?
    ) throws -> ButtonComponentViewModel {
        let sheet = PaywallComponent.ButtonComponent.Sheet(
            id: "glass-sheet", name: "Glass sheet",
            stack: .init(components: [
                .stack(.init(components: [], backgroundColor: .init(light: .hex("#ffffff")), glassEffect: sheetGlass))
            ]),
            backgroundBlur: true, size: .init(width: .fill, height: .fit(nil))
        )
        let component = PaywallComponent.button(.init(
            action: .navigateTo(destination: .sheet(sheet: sheet)),
            stack: .init(components: [], backgroundColor: .init(light: .hex("#ffffff")), glassEffect: buttonGlass)
        ))
        let factory = ViewModelFactory()
        let viewModel = try factory.toViewModel(
            component: component,
            packageValidator: factory.packageValidator,
            offering: Offering(identifier: "default", serverDescription: "", availablePackages: [],
                               webCheckoutUrl: nil),
            localizationProvider: LocalizationProvider(locale: Locale(identifier: "en_US"), localizedStrings: [:]),
            uiConfigProvider: UIConfigProvider(uiConfig: PreviewUIConfig.make()),
            colorScheme: .light
        )
        guard case let .button(button) = viewModel else {
            return try XCTUnwrap(nil, "Expected a button view model, got \(viewModel)")
        }
        return button
    }

    private static func style(_ viewModel: StackComponentViewModel) -> StackComponentStyle {
        viewModel.styles(
            state: .default,
            condition: .compact,
            isEligibleForIntroOffer: false,
            isEligibleForPromoOffer: false,
            selectedPackageId: nil,
            customVariables: [:],
            colorScheme: .light,
            isGlassAvailable: true
        )
    }

}

#endif
