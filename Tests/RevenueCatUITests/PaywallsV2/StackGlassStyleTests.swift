//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackGlassStyleTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

/// What a stack with glass resolves to, with and without glass support.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class StackGlassStyleTests: TestCase {

    private static let glass = PaywallComponent.GlassEffect(style: .clear)

    func testGlassDropsFillBorderAndShadow() {
        let style = Self.style(glassEffect: Self.glass, shape: .rectangle(nil), isGlassAvailable: true)

        expect(style.glass) == .init(style: .clear, tint: nil)
        expect(style.backgroundStyle).to(beNil())
        expect(style.border).to(beNil())
        expect(style.shadow).to(beNil())
    }

    func testWithoutGlassSupportKeepsFillBorderShadowAndShape() {
        let style = Self.style(glassEffect: Self.glass, shape: nil, isGlassAvailable: false)

        expect(style.glass).to(beNil())
        expect(style.backgroundStyle).toNot(beNil())
        expect(style.border).toNot(beNil())
        expect(style.shadow).toNot(beNil())
        expect(style.shape).to(beNil())
    }

    func testStackWithoutGlassIsUnchanged() {
        let style = Self.style(glassEffect: nil, shape: nil, isGlassAvailable: true)

        expect(style.glass).to(beNil())
        expect(style.backgroundStyle).toNot(beNil())
        expect(style.shape).to(beNil())
    }

    func testGlassWithoutShapeIsAPill() {
        let style = Self.style(glassEffect: Self.glass, shape: nil, isGlassAvailable: true)

        expect(style.shape) == .pill
    }

    func testGlassKeepsRectangleCorners() {
        let corners = PaywallComponent.CornerRadiuses(topLeading: 28, topTrailing: 28,
                                                      bottomLeading: 4, bottomTrailing: 4)
        let style = Self.style(glassEffect: Self.glass, shape: .rectangle(corners), isGlassAvailable: true)

        expect(style.shape) == .rectangle(.init(topLeft: 28, topRight: 28, bottomLeft: 4, bottomRight: 4))
    }

    func testGlassOnPillStaysAPill() {
        expect(Self.style(glassEffect: Self.glass, shape: .pill, isGlassAvailable: true).shape) == .pill
    }

    /// Stacks can't be concave or convex in the JSON, but the shape type allows it.
    func testGlassShapeFallsBackToRectangleForConcaveAndConvex() {
        expect(ShapeModifier.Shape.glassShape(for: .concave)) == .rectangle(nil)
        expect(ShapeModifier.Shape.glassShape(for: .convex)) == .rectangle(nil)
        expect(ShapeModifier.Shape.glassShape(for: .circle)) == .circle
    }

    func testGlassSupportMatchesTheOS() {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *) {
            expect(GlassSupport.isAvailable) == true
            return
        }
        #endif
        expect(GlassSupport.isAvailable) == false
    }

    func testEdgeToEdgeTopBadgeSquaresTheCardCornersNextToIt() {
        let card = ShapeModifier.Shape.rectangle(.init(topLeft: 16, topRight: 16, bottomLeft: 8, bottomRight: 8))

        expect(card.squaringCorners(nextTo: Self.badge(.edgeToEdge, .top)))
            == .rectangle(.init(topLeft: 0, topRight: 0, bottomLeft: 8, bottomRight: 8))
        expect(card.squaringCorners(nextTo: Self.badge(.edgeToEdge, .bottom)))
            == .rectangle(.init(topLeft: 16, topRight: 16, bottomLeft: 0, bottomRight: 0))
    }

    func testOtherBadgesKeepTheCardShape() {
        let card = ShapeModifier.Shape.rectangle(.init(topLeft: 16, topRight: 16, bottomLeft: 8, bottomRight: 8))

        expect(card.squaringCorners(nextTo: nil)) == card
        expect(card.squaringCorners(nextTo: Self.badge(.overlaid, .top))) == card
        expect(card.squaringCorners(nextTo: Self.badge(.nested, .top))) == card
        expect(card.squaringCorners(nextTo: Self.badge(.edgeToEdge, .topLeading))) == card
    }

    func testPillCardKeepsRoundEndsAwayFromTheBadge() {
        guard case let .rectangle(radius) = ShapeModifier.Shape.pill
            .squaringCorners(nextTo: Self.badge(.edgeToEdge, .top)) else {
            fail("Expected a rectangle")
            return
        }
        expect(radius?.topLeft) == 0
        expect(radius?.topRight) == 0
        expect(radius?.bottomLeft) == ShapeModifier.RadiusInfo.pillCorner
        expect(radius?.bottomRight) == ShapeModifier.RadiusInfo.pillCorner
    }

    func testPillCornersAreHalfTheShorterSide() {
        let shape = PillCornerRectangle(radiusInfo: .init(topLeft: 0, topRight: 8,
                                                          bottomLeft: ShapeModifier.RadiusInfo.pillCorner,
                                                          bottomRight: ShapeModifier.RadiusInfo.pillCorner))
        let radii = shape.radii(in: CGSize(width: 300, height: 80))
        expect(radii.topLeft) == 0
        expect(radii.topRight) == 8
        expect(radii.bottomLeft) == 40
        expect(radii.bottomRight) == 40
    }

    func testPillCornersStayInfiniteWithoutASize() {
        let shape = PillCornerRectangle(radiusInfo: .init(topLeft: 0, topRight: 8,
                                                          bottomLeft: ShapeModifier.RadiusInfo.pillCorner,
                                                          bottomRight: ShapeModifier.RadiusInfo.pillCorner))
        let radii = shape.radii(in: nil)
        expect(radii.topLeft) == 0
        expect(radii.topRight) == 8
        expect(radii.bottomLeft) == .infinity
        expect(radii.bottomRight) == .infinity
    }

    func testTintFollowsLightAndDarkMode() throws {
        let tint = PaywallComponent.ColorScheme(light: .hex("#FF000066"), dark: .hex("#0000FF66"))
        let glass = try XCTUnwrap(Self.style(glassEffect: .init(style: .regular, tint: tint),
                                             shape: nil, isGlassAvailable: true).glass)
        let resolvedTint = try XCTUnwrap(glass.tint)

        expect(resolvedTint.toDynamicColor(with: .light)) == Color(red: 1, green: 0, blue: 0, opacity: 0x66 / 255)
        expect(resolvedTint.toDynamicColor(with: .dark)) == Color(red: 0, green: 0, blue: 1, opacity: 0x66 / 255)
    }

    func testLightOnlyTintIsUsedInDarkMode() throws {
        let tint = PaywallComponent.ColorScheme(light: .hex("#FF000066"))
        let glass = try XCTUnwrap(Self.style(glassEffect: .init(style: .clear, tint: tint),
                                             shape: nil, isGlassAvailable: true).glass)
        let resolvedTint = try XCTUnwrap(glass.tint)

        expect(resolvedTint.toDynamicColor(with: .dark)) == resolvedTint.toDynamicColor(with: .light)
    }

    func testGlassWrapperIsRemovedWithPromotedNativeButtonsOnlyWithoutGlassSupport() throws {
        expect(try Self.wrapper(glassEffect: nil).nativeButtonContainerIdentifiers).toNot(beNil())
        let glassWrapper = try Self.wrapper(glassEffect: Self.glass)
        expect(glassWrapper.nativeButtonContainerIdentifiers == nil) == GlassSupport.isAvailable
    }

    // MARK: - Helpers

    private static func badge(
        _ style: PaywallComponent.BadgeStyle,
        _ alignment: PaywallComponent.TwoDimensionAlignment
    ) -> PaywallComponent.Badge {
        return .init(style: style, alignment: alignment, stack: .init(components: []))
    }

    /// A stack that holds only a native-capable close button.
    private static func wrapper(glassEffect: PaywallComponent.GlassEffect?) throws -> StackComponentViewModel {
        let button = PaywallComponent.button(.init(
            action: .navigateBack,
            stack: .init(components: [.text(.init(text: "close", color: .init(light: .hex("#000000"))))]),
            useNativeIfPossible: true
        ))
        let factory = ViewModelFactory()
        guard case .stack(let viewModel) = try factory.toViewModel(
            component: .stack(.init(components: [button], glassEffect: glassEffect)),
            packageValidator: factory.packageValidator,
            offering: Offering(identifier: "test", serverDescription: "", availablePackages: [], webCheckoutUrl: nil),
            localizationProvider: LocalizationProvider(locale: Locale(identifier: "en_US"),
                                                       localizedStrings: ["close": .string("Close")]),
            uiConfigProvider: UIConfigProvider(uiConfig: PreviewUIConfig.make()),
            colorScheme: .light
        ) else {
            throw XCTSkip("Expected a .stack view model")
        }
        return viewModel
    }

    private static func style(
        glassEffect: PaywallComponent.GlassEffect?,
        shape: PaywallComponent.Shape?,
        isGlassAvailable: Bool
    ) -> StackComponentStyle {
        let viewModel = StackComponentViewModel(
            component: .init(
                components: [],
                backgroundColor: .init(light: .hex("#ffffff")),
                shape: shape,
                border: .init(color: .init(light: .hex("#0074F3")), width: 2),
                shadow: .init(color: .init(light: .hex("#00000080")), radius: 4, x: 0, y: 4),
                glassEffect: glassEffect
            ),
            viewModels: [],
            badgeViewModels: [],
            uiConfigProvider: UIConfigProvider(uiConfig: PreviewUIConfig.make())
        )
        return viewModel.styles(
            state: .default,
            condition: .compact,
            isEligibleForIntroOffer: false,
            isEligibleForPromoOffer: false,
            selectedPackageId: nil,
            customVariables: [:],
            colorScheme: .light,
            isGlassAvailable: isGlassAvailable
        )
    }

}

#endif
