//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  GlassModifier.swift

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

enum GlassSupport {

    /// Liquid Glass is drawn only when both the compiler's SDK and the OS support it.
    /// Uses `#if compiler(>=6.2)` because the `Glass` type comes with the iOS 26 SDK, not with a Swift language mode.
    static var isAvailable: Bool {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *) {
            return true
        }
        #endif
        return false
    }

}

private struct PaywallGlassInteractiveKey: EnvironmentKey {
    static let defaultValue = false
}

private struct PaywallGlassAvailableKey: EnvironmentKey {
    static let defaultValue = GlassSupport.isAvailable
}

extension EnvironmentValues {

    /// `true` only for the root stack of a button, purchase button or package, so its glass reacts to touches.
    /// `StackComponentView` resets it to `false` for its children, so nested stacks are not interactive.
    var paywallGlassInteractive: Bool {
        get { self[PaywallGlassInteractiveKey.self] }
        set { self[PaywallGlassInteractiveKey.self] = newValue }
    }

    var paywallGlassAvailable: Bool {
        get { self[PaywallGlassAvailableKey.self] }
        set { self[PaywallGlassAvailableKey.self] = newValue }
    }

}

/// Draws Liquid Glass in `shape` on iOS 26 and later. On older systems it leaves the content unchanged.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct GlassEffectModifier: ViewModifier {

    struct GlassInfo: Equatable {
        let style: PaywallComponent.GlassEffect.Style
        let tint: DisplayableColorScheme?
    }

    let glass: GlassInfo?
    let shape: ShapeModifier.Shape
    let interactive: Bool

    @Environment(\.colorScheme)
    private var colorScheme

    func body(content: Content) -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *),
           let glass = self.glass,
           let shape = self.shape.glassEffectShape {
            content
                .glassEffect(self.makeGlass(glass), in: shape)
                // Glass replaces the fill, which made the whole stack react to taps.
                // On iOS 26 glass doesn't, so only the text of a glass card or button did.
                .contentShape(shape)
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if compiler(>=6.2) && os(iOS)
    @available(iOS 26.0, *)
    private func makeGlass(_ info: GlassInfo) -> Glass {
        var glass: Glass
        switch info.style {
        case .regular:
            glass = .regular
        case .clear:
            glass = .clear
        }
        // No tint means black at 0% opacity, which is the same as glass without a tint.
        if let tint = info.tint {
            glass = glass.tint(tint.toDynamicColor(with: self.colorScheme))
        }
        return glass.interactive(self.interactive)
    }
    #endif

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension ShapeModifier.Shape {

    /// The shape that glass is drawn in. A stack without a shape becomes a pill.
    /// Concave and convex shapes need the measured size, so they fall back to a rectangle.
    static func glassShape(for shape: ShapeModifier.Shape?) -> ShapeModifier.Shape {
        guard let shape else {
            return .pill
        }
        switch shape {
        case .concave, .convex:
            return .rectangle(nil)
        case .rectangle, .pill, .circle:
            return shape
        }
    }

    /// With an edge-to-edge badge at the top or bottom, the badge strip and the card share one outline,
    /// like the badge background does without glass. So the card's corners next to the strip are square.
    func squaringCorners(nextTo badge: PaywallComponent.Badge?) -> ShapeModifier.Shape {
        guard let badge, badge.style == .edgeToEdge else {
            return self
        }
        let radius = self.cornerRadius
        switch badge.alignment {
        case .top:
            return .rectangle(.init(topLeft: 0, topRight: 0,
                                    bottomLeft: radius.bottomLeft, bottomRight: radius.bottomRight))
        case .bottom:
            return .rectangle(.init(topLeft: radius.topLeft, topRight: radius.topRight,
                                    bottomLeft: 0, bottomRight: 0))
        default:
            return self
        }
    }

    /// A pill's radius is half its shorter side, which isn't known here. So its corners are marked as pill corners.
    private var cornerRadius: ShapeModifier.RadiusInfo {
        switch self {
        case .rectangle(let radiusInfo):
            return radiusInfo ?? .init(topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0)
        case .pill, .circle:
            let pill = ShapeModifier.RadiusInfo.pillCorner
            return .init(topLeft: pill, topRight: pill, bottomLeft: pill, bottomRight: pill)
        case .concave, .convex:
            return .init(topLeft: 0, topRight: 0, bottomLeft: 0, bottomRight: 0)
        }
    }

    #if compiler(>=6.2) && os(iOS)
    /// The shape passed to `glassEffect(_:in:)`. It uses SwiftUI's `AnyShape` around the concrete shape:
    /// with our `AnyInsettableShape`, the interactive press highlight is drawn as a capsule.
    @available(iOS 26.0, *)
    fileprivate var glassEffectShape: AnyShape? {
        switch self {
        case .rectangle(let radiusInfo?) where radiusInfo.hasPillCorner:
            return AnyShape(PillCornerRectangle(radiusInfo: radiusInfo))
        case .rectangle(let radiusInfo):
            return AnyShape(UnevenRoundedRectangle(
                topLeadingRadius: CGFloat(radiusInfo?.topLeft ?? 0),
                bottomLeadingRadius: CGFloat(radiusInfo?.bottomLeft ?? 0),
                bottomTrailingRadius: CGFloat(radiusInfo?.bottomRight ?? 0),
                topTrailingRadius: CGFloat(radiusInfo?.topRight ?? 0),
                style: .circular
            ))
        case .pill:
            return AnyShape(Capsule(style: .circular))
        case .circle:
            return AnyShape(Circle())
        case .concave, .convex:
            // `glassShape(for:)` turns these into rectangles before they get here.
            return nil
        }
    }
    #endif

}

/// A button style with no press feedback of its own: interactive glass gives the feedback.
/// The default style fades a pressed button, which would also fade the glass.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct GlassButtonStyle: ButtonStyle {

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

    func glassButtonStyle(if hasGlass: Bool) -> some View {
        self.applyIf(hasGlass) { view in
            view.buttonStyle(GlassButtonStyle())
        }
    }

    func paywallGlass(
        _ glass: GlassEffectModifier.GlassInfo?,
        shape: ShapeModifier.Shape,
        interactive: Bool
    ) -> some View {
        self.modifier(GlassEffectModifier(glass: glass, shape: shape, interactive: interactive))
    }

}

#if compiler(>=6.2) && os(iOS)
/// Tells glass the corners, so its press highlight keeps the card's shape instead of becoming a capsule.
@available(iOS 26.0, *)
extension PillCornerRectangle: RoundedRectangularShape {

    /// Like `Capsule`, pill corners are `.fixed(.infinity)` when the size isn't known yet.
    func corners(in size: CGSize?) -> RoundedRectangularShapeCorners? {
        let radii = self.radii(in: size)
        func corner(_ radius: CGFloat) -> Edge.Corner.Style {
            .fixed(max(0, radius - self.insetAmount))
        }
        return .init(topLeading: corner(radii.topLeft), topTrailing: corner(radii.topRight),
                     bottomLeading: corner(radii.bottomLeft), bottomTrailing: corner(radii.bottomRight))
    }

}
#endif

#endif
