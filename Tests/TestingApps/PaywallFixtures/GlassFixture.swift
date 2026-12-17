//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import Foundation
@_spi(Internal) import RevenueCat

extension PaywallFixture {

    /// Dark text on the light paywall, white text on the dark one.
    private static let glassTextColor = PaywallComponent.ColorScheme(light: .hex("#000000"), dark: .hex("#FFFFFF"))

    /// Glass package cards with badges, and a glass button that opens a sheet with more glass inside.
    /// iOS 26 and later draw glass. Older iOS draws each stack's fill instead.
    static func glassSheetAndCardsComponentsData() -> PaywallComponentsData {
        func text(_ lid: String) -> PaywallComponent {
            .text(.init(text: lid, color: Self.glassTextColor))
        }
        func glassButton(_ lid: String, action: PaywallComponent.ButtonComponent.Action) -> PaywallComponent {
            // No shape: glass draws a pill. Full width, so a test can tap its empty
            // leading end at a fixed point on screen.
            .button(.init(action: action, stack: .init(
                components: [text(lid)],
                size: .init(width: .fill, height: .fit(nil)),
                backgroundColor: .init(light: .hex("#ffffff")),
                padding: .init(top: 12, bottom: 12, leading: 20, trailing: 20),
                glassEffect: .init(style: .regular)
            )))
        }
        func badge(_ style: PaywallComponent.BadgeStyle,
                   _ alignment: PaywallComponent.TwoDimensionAlignment,
                   _ lid: String) -> PaywallComponent.Badge {
            .init(style: style, alignment: alignment, stack: .init(
                components: [text(lid)],
                size: .init(width: .fit(nil), height: .fit(nil)),
                backgroundColor: .init(light: .hex("#FFB800")),
                padding: .init(top: 4, bottom: 4, leading: 8, trailing: 8),
                shape: .rectangle(.init(topLeading: 8, topTrailing: 8, bottomLeading: 8, bottomTrailing: 8))
            ))
        }
        func glassCard(packageID: String, label: String, badge: PaywallComponent.Badge) -> PaywallComponent {
            .package(.init(
                packageID: packageID,
                isSelectedByDefault: false,
                applePromoOfferProductCode: nil,
                stack: .init(
                    components: [
                        .text(.init(
                            text: label,
                            color: Self.glassTextColor,
                            overrides: [.init(extendedConditions: [.selected],
                                              properties: .init(text: "\(label)_selected"))]
                        ))
                    ],
                    size: .init(width: .fill, height: .fixed(96)),
                    backgroundColor: .init(light: .hex("#ffffff")),
                    padding: .init(top: 16, bottom: 16, leading: 16, trailing: 16),
                    shape: .rectangle(.init(topLeading: 20, topTrailing: 20, bottomLeading: 20, bottomTrailing: 20)),
                    badge: badge,
                    glassEffect: .init(style: .regular),
                    // Selection changes the glass. It doesn't add or remove it.
                    overrides: [.init(extendedConditions: [.selected], properties: .init(
                        glassEffect: .init(style: .clear, tint: .init(light: .hex("#FFB80066")))
                    ))]
                )
            ))
        }
        let sheet = PaywallComponent.ButtonComponent.Sheet(
            id: "glass-sheet", name: "Glass sheet",
            stack: .init(
                components: [
                    .stack(.init(
                        components: [text("sheet_glass")],
                        size: .init(width: .fit(nil), height: .fit(nil)),
                        backgroundColor: .init(light: .hex("#ffffff")),
                        padding: .init(top: 16, bottom: 16, leading: 16, trailing: 16),
                        shape: .rectangle(.init(topLeading: 16, topTrailing: 16,
                                                bottomLeading: 16, bottomTrailing: 16)),
                        glassEffect: .init(style: .clear)
                    )),
                    glassButton("close", action: .navigateBack)
                ],
                size: .init(width: .fill, height: .fit(nil)),
                spacing: 16,
                backgroundColor: .init(light: .hex("#8EC5FF"), dark: .hex("#1C2B4A")),
                padding: .init(top: 32, bottom: 32, leading: 24, trailing: 24)
            ),
            backgroundBlur: true,
            size: .init(width: .fill, height: .fit(nil))
        )
        return .init(
            templateName: "fixture-glass-sheet-and-cards",
            assetBaseURL: URL(string: "https://assets.pawwalls.com")!,
            componentsConfig: .init(base: .init(
                stack: .init(
                    components: [
                        text("behind"),
                        glassCard(packageID: "$rc_monthly", label: "monthly",
                                  badge: badge(.edgeToEdge, .top, "monthly_badge")),
                        glassCard(packageID: "$rc_annual", label: "annual",
                                  badge: badge(.nested, .topTrailing, "annual_badge")),
                        glassButton("open", action: .navigateTo(destination: .sheet(sheet: sheet)))
                    ],
                    dimension: .vertical(.center, .start),
                    size: .init(width: .fill, height: .fill),
                    spacing: 24,
                    backgroundColor: .init(light: .hex("#4F8EF7"), dark: .hex("#0B1A33")),
                    padding: .init(top: 80, bottom: 24, leading: 16, trailing: 16)
                ),
                stickyFooter: nil,
                background: .color(.init(light: .hex("#4F8EF7"), dark: .hex("#0B1A33")))
            )),
            componentsLocalizations: ["en_US": [
                "behind": .string("Glass behind the sheet"),
                "monthly": .string("Monthly"), "monthly_selected": .string("Monthly selected"),
                "annual": .string("Annual"), "annual_selected": .string("Annual selected"),
                "monthly_badge": .string("Best value"), "annual_badge": .string("Save 50%"),
                "open": .string("Open the glass sheet"), "close": .string("Close the glass sheet"),
                "sheet_glass": .string("Glass inside the sheet")
            ]],
            revision: 1,
            defaultLocaleIdentifier: "en_US"
        )
    }

    /// A Regular and a Clear glass card over a striped image, to compare how much each style shows
    /// through. The image ships with the app, so the fixture works offline.
    static func glassOverImageComponentsData() -> PaywallComponentsData {
        // swiftlint:disable:next force_unwrapping
        let imageURL = Bundle.main.url(forResource: "glass_background", withExtension: "png")!
        let image = PaywallComponent.ThemeImageUrls(light: .init(
            width: 390, height: 844, original: imageURL, heic: imageURL, heicLowRes: imageURL
        ))
        func glassCard(packageID: String, label: String, style: PaywallComponent.GlassEffect.Style) -> PaywallComponent {
            .package(.init(
                packageID: packageID,
                isSelectedByDefault: false,
                applePromoOfferProductCode: nil,
                stack: .init(
                    components: [.text(.init(
                        text: label,
                        color: Self.glassTextColor,
                        overrides: [.init(extendedConditions: [.selected],
                                          properties: .init(text: "\(label)_selected"))]
                    ))],
                    size: .init(width: .fill, height: .fixed(120)),
                    backgroundColor: .init(light: .hex("#ffffff")),
                    padding: .init(top: 16, bottom: 16, leading: 16, trailing: 16),
                    shape: .rectangle(.init(topLeading: 24, topTrailing: 24, bottomLeading: 24, bottomTrailing: 24)),
                    glassEffect: .init(style: style)
                )
            ))
        }
        return .init(
            templateName: "fixture-glass-over-image",
            assetBaseURL: URL(string: "https://assets.pawwalls.com")!,
            componentsConfig: .init(base: .init(
                stack: .init(
                    components: [
                        glassCard(packageID: "$rc_monthly", label: "regular", style: .regular),
                        glassCard(packageID: "$rc_annual", label: "clear", style: .clear)
                    ],
                    dimension: .vertical(.center, .center),
                    size: .init(width: .fill, height: .fill),
                    spacing: 24,
                    padding: .init(top: 24, bottom: 24, leading: 16, trailing: 16)
                ),
                stickyFooter: nil,
                background: .image(image, .fill, nil)
            )),
            componentsLocalizations: ["en_US": [
                "regular": .string("Regular glass"), "regular_selected": .string("Regular glass selected"),
                "clear": .string("Clear glass"), "clear_selected": .string("Clear glass selected")
            ]],
            revision: 1,
            defaultLocaleIdentifier: "en_US"
        )
    }

}
