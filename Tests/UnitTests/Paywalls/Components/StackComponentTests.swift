import Nimble
@_spi(Internal) @testable import RevenueCat
import XCTest

#if !os(tvOS) // For Paywalls V2

class StackComponentTests: TestCase {

    func testStack() throws {
        let jsonStack = """
        {
            "type": "stack",
            "dimension": {
                "type": "vertical",
                "alignment": "center",
                "distribution": "start"
            },
            "size": {
                "width": { "type": "fill" },
                "height": { "type": "fill" }
            },
            "padding": {
                "top": 0,
                "bottom": 0,
                "leading": 0,
                "trailing": 0
            },
            "margin": {
                "top": 0,
                "bottom": 0,
                "leading": 0,
                "trailing": 0
            },
            "components": []
        }
        """

        _ = try JSONDecoder.default.decode(
            PaywallComponent.StackComponent.self,
            from: jsonStack.data(using: .utf8)!
        )
    }

    func testStackWithBadge() throws {
        let jsonStack = """
        {
            "type": "stack",
            "dimension": {
                "type": "vertical",
                "alignment": "center",
                "distribution": "start"
            },
            "size": {
                "width": { "type": "fill" },
                "height": { "type": "fill" }
            },
            "padding": {
                "top": 0,
                "bottom": 0,
                "leading": 0,
                "trailing": 0
            },
            "margin": {
                "top": 0,
                "bottom": 0,
                "leading": 0,
                "trailing": 0
            },
            "components": [],
            "badge": {
                "alignment": "top",
                "stack": {
                    "background_color": {
                        "light": {
                            "type": "hex",
                            "value": "#11D483FF"
                        }
                    },
                    "background": {
                        "type": "color",
                        "value": {
                            "light": {
                                "type": "hex",
                                "value": "#11D483FF"
                            }
                        }
                    },
                    "badge": null,
                    "border": null,
                    "components": [
                        {
                            "background_color": null,
                            "color": {
                                "light": {
                                    "type": "hex",
                                    "value": "#000000"
                                }
                            },
                            "font_name": null,
                            "font_size": 14,
                            "font_weight": "regular",
                            "horizontal_alignment": "center",
                            "id": "7x9oXp0T5U",
                            "margin": {
                                "bottom": 0,
                                "leading": 0,
                                "top": 0,
                                "trailing": 0
                            },
                            "name": "",
                            "padding": {
                                "bottom": 0,
                                "leading": 0,
                                "top": 0,
                                "trailing": 0
                            },
                            "size": {
                                "height": {
                                    "type": "fit",
                                    "value": null
                                },
                                "width": {
                                    "type": "fit",
                                    "value": null
                                }
                            },
                            "text_lid": "tYSI61kmt9",
                            "type": "text"
                        }
                    ],
                    "dimension": {
                        "alignment": "center",
                        "distribution": "center",
                        "type": "vertical"
                    },
                    "id": "WMKBhff2YS",
                    "margin": {
                        "bottom": 0,
                        "leading": 0,
                        "top": 0,
                        "trailing": 0
                    },
                    "name": "",
                    "padding": {
                        "bottom": 4,
                        "leading": 8,
                        "top": 4,
                        "trailing": 8
                    },
                    "shadow": null,
                    "shape": {
                        "corners": {
                            "bottom_leading": 0,
                            "bottom_trailing": 0,
                            "top_leading": 0,
                            "top_trailing": 0
                        },
                        "type": "pill"
                    },
                    "size": {
                        "height": {
                            "type": "fit",
                            "value": null
                        },
                        "width": {
                            "type": "fill",
                            "value": null
                        }
                    },
                    "spacing": 0,
                    "type": "stack"
                },
                "style": "overlay"
            }
        }
        """

        let stack = try JSONDecoder.default.decode(
            PaywallComponent.StackComponent.self,
            from: jsonStack.data(using: .utf8)!
        )

        expect(stack).notTo(beNil())
        expect(stack.badge).notTo(beNil())
        expect(stack.badge?.stack.components.count).to(equal(1))
    }

    // MARK: - Glass effect

    func testStackWithoutGlassEffect() throws {
        let stack = try Self.decodeStack(glassEffect: nil)

        expect(stack.glassEffect).to(beNil())
    }

    func testStackWithRegularGlassEffect() throws {
        let stack = try Self.decodeStack(glassEffect: #"{ "style": "regular" }"#)

        expect(stack.glassEffect) == .init(style: .regular, tint: nil)
    }

    func testStackWithClearGlassEffect() throws {
        let stack = try Self.decodeStack(glassEffect: #"{ "style": "clear" }"#)

        expect(stack.glassEffect) == .init(style: .clear, tint: nil)
    }

    func testStackWithGlassEffectTint() throws {
        let stack = try Self.decodeStack(glassEffect: """
        {
            "style": "regular",
            "tint": {
                "light": { "type": "hex", "value": "#1F6FEB66" }
            }
        }
        """)

        expect(stack.glassEffect) == .init(
            style: .regular,
            tint: .init(light: .hex("#1F6FEB66"))
        )
    }

    func testStackWithGlassEffectLightAndDarkTint() throws {
        let stack = try Self.decodeStack(glassEffect: """
        {
            "style": "clear",
            "tint": {
                "light": { "type": "hex", "value": "#1F6FEB66" },
                "dark": { "type": "alias", "value": "primary" }
            }
        }
        """)

        expect(stack.glassEffect) == .init(
            style: .clear,
            tint: .init(light: .hex("#1F6FEB66"), dark: .alias("primary"))
        )
    }

    func testStackWithNullGlassEffect() throws {
        let stack = try Self.decodeStack(glassEffect: "null")

        expect(stack.glassEffect).to(beNil())
    }

    // MARK: - Invalid glass effect

    func testStackWithGlassEffectMissingStyleDecodesAsRegular() throws {
        let stack = try Self.decodeStack(glassEffect: """
        {
            "tint": {
                "light": { "type": "hex", "value": "#1F6FEB66" }
            }
        }
        """)

        expect(stack.glassEffect) == .init(style: .regular, tint: .init(light: .hex("#1F6FEB66")))
    }

    func testStackWithGlassEffectNullStyleDecodesAsRegular() throws {
        let stack = try Self.decodeStack(glassEffect: #"{ "style": null }"#)

        expect(stack.glassEffect) == .init(style: .regular, tint: nil)
    }

    func testStackWithInvalidGlassEffectTintIgnoresTint() throws {
        let stack = try Self.decodeStack(glassEffect: """
        { "style": "clear", "tint": { "light": { "type": "unknown" } } }
        """)

        expect(stack.glassEffect) == .init(style: .clear, tint: nil)
    }

    func testStackWithNonObjectGlassEffectIgnoresGlassEffect() throws {
        let stack = try Self.decodeStack(glassEffect: #""regular""#)

        expect(stack.glassEffect).to(beNil())
    }

    func testPartialStackWithInvalidGlassEffectIgnoresGlassEffect() throws {
        let partial = try JSONDecoder.default.decode(
            PaywallComponent.PartialStackComponent.self,
            from: Data(#"{ "visible": false, "glass_effect": "regular" }"#.utf8)
        )

        expect(partial.visible) == false
        expect(partial.glassEffect).to(beNil())
    }

    // MARK: - Glass effect overrides

    // Overrides can only change the glass of a stack that already has glass. Applying that rule is
    // done when the override is merged for rendering; decoding keeps the override as it is.
    func testStackWithGlassEffectChangedInOverride() throws {
        let stack = try Self.decodeStack(glassEffect: #"{ "style": "regular" }"#, overrides: """
        [
            {
                "conditions": [{ "type": "selected" }],
                "properties": {
                    "glass_effect": {
                        "style": "clear",
                        "tint": { "light": { "type": "hex", "value": "#00000066" } }
                    }
                }
            }
        ]
        """)

        expect(stack.glassEffect) == .init(style: .regular)

        let override = try XCTUnwrap(stack.overrides?.first)
        expect(override.conditions) == [.selected]
        expect(override.properties.glassEffect) == .init(style: .clear, tint: .init(light: .hex("#00000066")))
        expect(override.properties.visible).to(beNil())
    }

    // MARK: - Gradient tint

    // Only solid tints are supported. A gradient tint is dropped, and the glass is kept.
    func testStackWithGradientGlassEffectTintIgnoresTint() throws {
        let stack = try Self.decodeStack(glassEffect: """
        {
            "style": "regular",
            "tint": {
                "light": {
                    "type": "linear",
                    "degrees": 90,
                    "points": [
                        { "color": "#1F6FEB66", "percent": 0 },
                        { "color": "#FF000066", "percent": 100 }
                    ]
                }
            }
        }
        """)

        expect(stack.glassEffect) == .init(style: .regular, tint: nil)
    }

    func testStackWithGradientDarkGlassEffectTintIgnoresTint() throws {
        let stack = try Self.decodeStack(glassEffect: """
        {
            "style": "clear",
            "tint": {
                "light": { "type": "hex", "value": "#1F6FEB66" },
                "dark": {
                    "type": "radial",
                    "points": [
                        { "color": "#1F6FEB66", "percent": 0 },
                        { "color": "#FF000066", "percent": 100 }
                    ]
                }
            }
        }
        """)

        expect(stack.glassEffect) == .init(style: .clear, tint: nil)
    }
}

private extension StackComponentTests {

    /// Decodes a minimal stack. Each argument is the raw JSON of its key, or `nil` to leave the key out.
    static func decodeStack(
        glassEffect: String?,
        overrides: String? = nil
    ) throws -> PaywallComponent.StackComponent {
        let glassEffectEntry = glassEffect.map { #""glass_effect": \#($0),"# } ?? ""
        let overridesEntry = overrides.map { #""overrides": \#($0),"# } ?? ""
        let jsonStack = """
        {
            "type": "stack",
            \(glassEffectEntry)
            \(overridesEntry)
            "dimension": {
                "type": "vertical",
                "alignment": "center",
                "distribution": "start"
            },
            "size": {
                "width": { "type": "fill" },
                "height": { "type": "fill" }
            },
            "padding": { "top": 0, "bottom": 0, "leading": 0, "trailing": 0 },
            "margin": { "top": 0, "bottom": 0, "leading": 0, "trailing": 0 },
            "components": []
        }
        """

        return try JSONDecoder.default.decode(
            PaywallComponent.StackComponent.self,
            from: jsonStack.data(using: .utf8)!
        )
    }

}

#endif
