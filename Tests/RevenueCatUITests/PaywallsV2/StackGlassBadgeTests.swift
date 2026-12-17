//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackGlassBadgeTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

/// A "Best value" badge on a glass card: the badge is clipped to the glass shape,
/// and only the badge is clipped, so the glass can grow when it's pressed.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class StackGlassBadgeTests: TestCase {

    private static let corners = PaywallComponent.CornerRadiuses(topLeading: 20, topTrailing: 20,
                                                                 bottomLeading: 20, bottomTrailing: 20)

    func testNestedBadgeIsClippedToTheGlassShape() throws {
        let style = Self.style(badge: Self.badge(.nested, .topTrailing))
        let badge = try XCTUnwrap(style.badge)

        expect(badge.stackUsesGlassInsteadOfFill) == true
        expect(badge.stackShape) == style.shape
        expect(badge.stackShape) == .rectangle(.init(topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20))
    }

    func testOverlaidBadgeKnowsTheStackHasGlass() throws {
        let style = Self.style(badge: Self.badge(.overlaid, .top))
        let badge = try XCTUnwrap(style.badge)

        expect(badge.stackUsesGlassInsteadOfFill) == true
        expect(badge.stackShape) == style.shape
    }

    func testEdgeToEdgeTopBadgeSharesTheCardOutline() throws {
        let style = Self.style(badge: Self.badge(.edgeToEdge, .top))
        let badge = try XCTUnwrap(style.badge)

        expect(badge.stackUsesGlassInsteadOfFill) == true
        expect(badge.stackShape) == style.shape
        expect(style.shape) == .rectangle(.init(topLeft: 0, topRight: 0, bottomLeft: 20, bottomRight: 20))
    }

    func testEdgeToEdgeCornerBadgeIsClippedToTheGlassShape() throws {
        let style = Self.style(badge: Self.badge(.edgeToEdge, .topLeading))
        let badge = try XCTUnwrap(style.badge)

        expect(badge.stackUsesGlassInsteadOfFill) == true
        expect(badge.stackShape) == .rectangle(.init(topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20))
    }

    /// The card drops its fill for glass. The badge keeps its own colour.
    func testBadgeKeepsItsFillOnAGlassCard() throws {
        for badgeStyle in [PaywallComponent.BadgeStyle.nested, .overlaid, .edgeToEdge] {
            let style = Self.style(badge: Self.badge(badgeStyle, .top))

            expect(style.backgroundStyle).to(beNil())
            expect(try XCTUnwrap(style.badge).backgroundStyle).toNot(beNil())
        }
    }

    func testGlassCardWithoutShapeClipsTheBadgeToAPill() throws {
        let style = Self.style(badge: Self.badge(.nested, .topTrailing), shape: nil)

        expect(try XCTUnwrap(style.badge).stackShape) == .pill
    }

    func testWithoutGlassSupportBadgeClipsTheWholeCard() throws {
        let style = Self.style(badge: Self.badge(.nested, .topTrailing), isGlassAvailable: false)
        let badge = try XCTUnwrap(style.badge)

        expect(badge.stackUsesGlassInsteadOfFill) == false
        expect(badge.stackShape) == .rectangle(.init(topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 20))
    }

    // MARK: - Helpers

    private static func badge(
        _ style: PaywallComponent.BadgeStyle,
        _ alignment: PaywallComponent.TwoDimensionAlignment
    ) -> PaywallComponent.Badge {
        return .init(style: style, alignment: alignment, stack: .init(
            components: [],
            backgroundColor: .init(light: .hex("#FFB800")),
            padding: .init(top: 4, bottom: 4, leading: 8, trailing: 8)
        ))
    }

    private static func style(
        badge: PaywallComponent.Badge,
        shape: PaywallComponent.Shape? = .rectangle(StackGlassBadgeTests.corners),
        isGlassAvailable: Bool = true
    ) -> StackComponentStyle {
        let viewModel = StackComponentViewModel(
            component: .init(
                components: [],
                backgroundColor: .init(light: .hex("#ffffff")),
                shape: shape,
                badge: badge,
                glassEffect: .init(style: .regular)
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
