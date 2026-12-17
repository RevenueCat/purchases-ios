//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Shape.swift
//
//  Created by Josh Holtz on 9/30/24.

// swiftlint:disable nesting

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

// swiftlint:disable file_length
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct ShapeModifier: ViewModifier {

    struct BorderInfo: Hashable {

        let color: DisplayableColorScheme
        let width: CGFloat

        init(color: DisplayableColorScheme, width: Double) {
            self.color = color
            self.width = width
        }

    }

    enum Shape: Hashable {

        case rectangle(RadiusInfo?)
        case pill
        case circle
        case concave
        case convex

        private enum CodingKeys: String, CodingKey {
            case type
            case radius
        }

        private enum ShapeType: String, Codable {
            case rectangle
            case pill
            case circle
            case concave
            case convex
        }

        init(from decoder: Decoder) throws {
            do {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ShapeType.self, forKey: .type)

                switch type {
                case .rectangle:
                    let radius = try container.decodeIfPresent(RadiusInfo.self, forKey: .radius)
                    self = .rectangle(radius)
                case .pill:
                    self = .pill
                case .circle:
                    self = .circle
                case .concave:
                    self = .concave
                case .convex:
                    self = .convex
                }
            } catch {
                self = .rectangle(nil)
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .rectangle(let radius):
                try container.encode(ShapeType.rectangle, forKey: .type)
                try container.encodeIfPresent(radius, forKey: .radius)
            case .pill:
                try container.encode(ShapeType.pill, forKey: .type)
            case .circle:
                try container.encode(ShapeType.circle, forKey: .type)
            case .concave:
                try container.encode(ShapeType.concave, forKey: .type)
            case .convex:
                try container.encode(ShapeType.convex, forKey: .type)
            }
        }

    }

    struct RadiusInfo: Hashable, Codable {

        let topLeft: Double?
        let topRight: Double?
        let bottomLeft: Double?
        let bottomRight: Double?

    }

    var border: BorderInfo?
    var shape: Shape
    var background: BackgroundStyle?
    var clipInset: CGFloat
    var uiConfigProvider: UIConfigProvider?

    @Environment(\.colorScheme) var colorScheme

    init(border: BorderInfo?,
         shape: Shape?,
         background: BackgroundStyle?,
         clipInset: CGFloat = 0,
         uiConfigProvider: UIConfigProvider?
    ) {
        self.border = border
        self.shape = shape ?? .rectangle(nil)
        self.background = background
        self.clipInset = clipInset
        self.uiConfigProvider = uiConfigProvider
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch self.shape {
        case .circle, .pill, .rectangle:
            if let shape = self.shape.toInsettableShape() {
                let effectiveClipInset = self.border?.width ?? self.clipInset
                content
                    .backgroundStyle(background)
                // We want to clip only in case there is a non-Rectangle shape
                // or if there's a border
                    .applyIf(!shape.isRectangle() || border != nil || clipInset > 0) { view in
                        view
                            .clipShape(
                                // Adding inset to clip contents within the border
                                // Mainly to handle transparent borders not showing content
                                shape.inset(by: effectiveClipInset)
                            )
                    }
                // Place border on top of content
                    .applyIfLet(border) { view, border in
                        view.clipShape(shape).overlay {
                            border.color.toView(colorScheme: colorScheme)
                                .mask(shape.strokeBorder(Color.black, lineWidth: border.width))
                                .allowsHitTesting(false)
                        }
                    }
            }
        case .concave:
            content
                .modifier(ConcaveMaskModifier(curveHeightPercentage: 0.2, border: border))
        case .convex:
            content
                .modifier(ConvexMaskModifier(curveHeightPercentage: 0.2, border: border))
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct ConcaveMaskModifier: ViewModifier {

    let curveHeightPercentage: CGFloat
    let border: ShapeModifier.BorderInfo?

    @Environment(\.colorScheme) var colorScheme

    @State
    private var size: CGSize = .zero

    var shape: ConcaveShape {
        ConcaveShape(curveHeightPercentage: curveHeightPercentage, size: size)
    }

    func body(content: Content) -> some View {
        content
            .onSizeChange { self.size = $0 }
            .clipShape(shape)
            .applyIfLet(border) { view, border in
                view.overlay {
                    border.color.toView(colorScheme: colorScheme)
                        .mask(shape.strokeBorder(Color.black, lineWidth: border.width))
                        .allowsHitTesting(false)
                }
            }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private struct ConcaveShape: InsettableShape {
    var insetAmount: Double = 0.0

    let curveHeightPercentage: CGFloat
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)

        // Start at the top-left corner
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Top-right corner
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))

        // Bottom-right corner
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))

        // Create the upward-facing concave curve
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: rect.maxY - self.curveHeight)
        )

        // Bottom-left corner
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))

        path.closeSubpath()

        return path
    }

    private var curveHeight: CGFloat {
        // Calculate the curve height as a percentage of the view's height
        max(0, size.height * curveHeightPercentage)
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var newShape = self
        newShape.insetAmount += amount
        return newShape
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct ConvexMaskModifier: ViewModifier {

    let curveHeightPercentage: CGFloat
    let border: ShapeModifier.BorderInfo?

    @Environment(\.colorScheme) var colorScheme

    @State
    private var size: CGSize = .zero

    var shape: ConvexShape {
        ConvexShape(curveHeightPercentage: curveHeightPercentage, size: size)
    }

    func body(content: Content) -> some View {

        content
            .onSizeChange { self.size = $0 }
            .clipShape(shape)
            .applyIfLet(border) { view, border in
                view.overlay {
                    border.color.toView(colorScheme: colorScheme)
                        .mask(shape.strokeBorder(Color.black, lineWidth: border.width))
                        .allowsHitTesting(false)
                }
            }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, *)
private struct ConvexShape: InsettableShape {
    var insetAmount: Double = 0.0

    let curveHeightPercentage: CGFloat
    let size: CGSize

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)

        // Start at the top-left corner
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        // Top-right corner
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))

        // Bottom-right corner
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - curveHeight))

        // Create the concave curve
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - curveHeight),
            control: CGPoint(x: rect.midX, y: rect.maxY + curveHeight)
        )

        // Bottom-left corner
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - curveHeight))

        path.closeSubpath()

        return path
    }

    private var curveHeight: CGFloat {
        // Calculate the curve height as a percentage of the view's height
        max(0, size.height * curveHeightPercentage) / 2
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var newShape = self
        newShape.insetAmount += amount
        return newShape
    }

}

// Type-erasing wrapper for InsettableShape protocol
struct AnyInsettableShape: InsettableShape {
    private var base: any InsettableShape

    init<S: InsettableShape>(_ shape: S) {
        self.base = shape
    }

    func path(in rect: CGRect) -> Path {
        base.path(in: rect)
    }

    func inset(by amount: CGFloat) -> AnyInsettableShape {
        var copy = self
        copy.base = copy.base.inset(by: amount)
        return copy
    }

    func isRectangle() -> Bool {
        base is Rectangle
    }
}

private extension InsettableShape {
    func eraseToAnyInsettableShape() -> AnyInsettableShape {
        AnyInsettableShape(self)
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension ShapeModifier.RadiusInfo {

    /// An infinite radius marks a corner as round as a pill's: half the shorter side, known only when drawn.
    static let pillCorner: Double = .infinity

    var hasPillCorner: Bool {
        [self.topLeft, self.topRight, self.bottomLeft, self.bottomRight].contains { $0?.isInfinite == true }
    }

}

/// A rounded rectangle whose `RadiusInfo.pillCorner` corners get half the shorter side of the rect it is drawn in.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PillCornerRectangle: InsettableShape {

    var radiusInfo: ShapeModifier.RadiusInfo
    var insetAmount: CGFloat = 0

    /// The radii for a shape of `size`, before the inset. Without a size, pill corners stay infinite.
    func radii(in size: CGSize?) -> (topLeft: CGFloat, topRight: CGFloat, bottomLeft: CGFloat, bottomRight: CGFloat) {
        let pill = size.map { min($0.width, $0.height) / 2 } ?? .infinity
        func resolve(_ radius: Double?) -> CGFloat {
            guard let radius else { return 0 }
            return radius.isInfinite ? pill : CGFloat(radius)
        }
        return (resolve(self.radiusInfo.topLeft), resolve(self.radiusInfo.topRight),
                resolve(self.radiusInfo.bottomLeft), resolve(self.radiusInfo.bottomRight))
    }

    func path(in rect: CGRect) -> Path {
        let radii = self.radii(in: rect.size)
        return BackportedUnevenRoundedRectangle(
            topLeft: radii.topLeft,
            topRight: radii.topRight,
            bottomLeft: radii.bottomLeft,
            bottomRight: radii.bottomRight,
            insetAmount: self.insetAmount
        ).path(in: rect)
    }

    func inset(by amount: CGFloat) -> PillCornerRectangle {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

}

// Substitute for UnevenRoundedRectangle which is only available on iOS 16+
private struct BackportedUnevenRoundedRectangle: InsettableShape {
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottomLeft: CGFloat
    var bottomRight: CGFloat
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = Path()

        // Adjust rect for insets
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)

        // Adjust corner radii for insets
        let adjustedTopLeft = max(0, topLeft - insetAmount)
        let adjustedTopRight = max(0, topRight - insetAmount)
        let adjustedBottomLeft = max(0, bottomLeft - insetAmount)
        let adjustedBottomRight = max(0, bottomRight - insetAmount)

        // Start from the top-left corner
        path.move(to: CGPoint(x: insetRect.minX + adjustedTopLeft, y: insetRect.minY))

        // Top edge and top-right corner
        path.addLine(to: CGPoint(x: insetRect.maxX - adjustedTopRight, y: insetRect.minY))
        path.addArc(center: CGPoint(x: insetRect.maxX - adjustedTopRight, y: insetRect.minY + adjustedTopRight),
                    radius: adjustedTopRight,
                    startAngle: .degrees(-90),
                    endAngle: .degrees(0),
                    clockwise: false)

        // Right edge and bottom-right corner
        path.addLine(to: CGPoint(x: insetRect.maxX, y: insetRect.maxY - adjustedBottomRight))
        path.addArc(center: CGPoint(x: insetRect.maxX - adjustedBottomRight, y: insetRect.maxY - adjustedBottomRight),
                    radius: adjustedBottomRight,
                    startAngle: .degrees(0),
                    endAngle: .degrees(90),
                    clockwise: false)

        // Bottom edge and bottom-left corner
        path.addLine(to: CGPoint(x: insetRect.minX + adjustedBottomLeft, y: insetRect.maxY))
        path.addArc(center: CGPoint(x: insetRect.minX + adjustedBottomLeft, y: insetRect.maxY - adjustedBottomLeft),
                    radius: adjustedBottomLeft,
                    startAngle: .degrees(90),
                    endAngle: .degrees(180),
                    clockwise: false)

        // Left edge and top-left corner
        path.addLine(to: CGPoint(x: insetRect.minX, y: insetRect.minY + adjustedTopLeft))
        path.addArc(center: CGPoint(x: insetRect.minX + adjustedTopLeft, y: insetRect.minY + adjustedTopLeft),
                    radius: adjustedTopLeft,
                    startAngle: .degrees(180),
                    endAngle: .degrees(270),
                    clockwise: false)

        return path
    }

    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {
    func shape(
        border: ShapeModifier.BorderInfo?,
        shape: ShapeModifier.Shape?,
        background: BackgroundStyle? = nil,
        clipInset: CGFloat = 0,
        uiConfigProvider: UIConfigProvider? = nil
    ) -> some View {
        self.modifier(
            ShapeModifier(
                border: border,
                shape: shape,
                background: background,
                clipInset: clipInset,
                uiConfigProvider: uiConfigProvider
            )
        )
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension ShapeModifier.Shape {
    func toInsettableShape(size: CGSize? = nil) -> (AnyInsettableShape)? {
        switch self {
        case .rectangle(let radiusInfo):
            return self.effectiveRectangleShape(radiusInfo: radiusInfo)
        case .circle:
            return Circle().eraseToAnyInsettableShape()
        case .pill:
            #if compiler(>=5.9)
            return Capsule(style: .circular).eraseToAnyInsettableShape()
            #else
            return Capsule().eraseToAnyInsettableShape()
            #endif
        case .concave:
            if let size = size {
                return ConcaveShape(curveHeightPercentage: 0.2, size: size).eraseToAnyInsettableShape()
            }
        case .convex:
            if let size = size {
                return ConvexShape(curveHeightPercentage: 0.2, size: size).eraseToAnyInsettableShape()
            }
        }
        return nil
    }

    private func effectiveRectangleShape(radiusInfo: ShapeModifier.RadiusInfo?) -> AnyInsettableShape {
        if let radiusInfo, radiusInfo.hasPillCorner {
            return PillCornerRectangle(radiusInfo: radiusInfo).eraseToAnyInsettableShape()
        }
        let topLeft = radiusInfo?.topLeft ?? 0
        let topRight = radiusInfo?.topRight ?? 0
        let bottomLeft = radiusInfo?.bottomLeft ?? 0
        let bottomRight = radiusInfo?.bottomRight ?? 0
        if  topLeft > 0 || topRight > 0 || bottomLeft > 0 || bottomRight > 0 {
            #if compiler(>=5.9)
            if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                return UnevenRoundedRectangle(
                    topLeadingRadius: topLeft,
                    bottomLeadingRadius: bottomLeft,
                    bottomTrailingRadius: bottomRight,
                    topTrailingRadius: topRight,
                    style: .circular
                ).eraseToAnyInsettableShape()
            } else {
                return BackportedUnevenRoundedRectangle(
                    topLeft: topLeft,
                    topRight: topRight,
                    bottomLeft: bottomLeft,
                    bottomRight: bottomRight
                ).eraseToAnyInsettableShape()
            }
            #else
            return BackportedUnevenRoundedRectangle(
                topLeft: topLeft,
                topRight: topRight,
                bottomLeft: bottomLeft,
                bottomRight: bottomRight
            ).eraseToAnyInsettableShape()
            #endif
        } else {
            return Rectangle().eraseToAnyInsettableShape()
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallComponent.MaskShape {

    var shape: ShapeModifier.Shape? {
        switch self {
        case .rectangle(let cornerRadiuses):
            let corners = cornerRadiuses.flatMap { cornerRadiuses in
                ShapeModifier.RadiusInfo(
                    topLeft: cornerRadiuses.topLeading ?? 0,
                    topRight: cornerRadiuses.topTrailing ?? 0,
                    bottomLeft: cornerRadiuses.bottomLeading ?? 0,
                    bottomRight: cornerRadiuses.bottomTrailing ?? 0
                )
            }
            return .rectangle(corners)
        case .circle:
            return .circle
        case .concave:
            return .concave
        case .convex:
            return .convex
        }
    }

}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct CornerBorder_Previews: PreviewProvider {

    static func previewName(shape: ShapeModifier.Shape? = nil,
                            border: ShapeModifier.BorderInfo? = nil,
                            shadow: ShadowModifier.ShadowInfo? = nil,
                            background: BackgroundStyle? = nil) -> String {
        var name: [String] = []
        switch shape {
        case .pill: name.append("Pill")
        case .circle: name.append("Circle")
        case .rectangle: name.append("Rectangle")
        case .none, .concave, .convex: break
        }

        if border != nil { name.append("Border") }
        if shadow != nil { name.append("Shadow") }

        switch background {
        case .color: name.append("Color")
        case .image: name.append("Image")
        case .video: name.append("Video")
        case .none: break
        }

        return name.joined(separator: " - ")
    }

    static let lightUrl = URL(string: "https://assets.pawwalls.com/954459_1701163461.jpg")!

    static var previews: some View {
        let shapes: [ShapeModifier.Shape?] = [
            .pill,
            .rectangle(.init(topLeft: 0, topRight: 5, bottomLeft: 10, bottomRight: 0)),
            nil
        ]

        let borders: [ShapeModifier.BorderInfo?] = [
            .init(color: .black, width: 1),
            nil
        ]

        let backgrounds: [BackgroundStyle?] = [
            .color(.init(light: .hex("#FFDE2180"))),
            .color(
                .init(
                    light: .linear(30, [
                        .init(color: "#000055", percent: 0),
                        .init(color: "#ffffff", percent: 100)
                    ])
                  )
             ),
            .image(.init(
                light: .init(
                    width: 750,
                    height: 530,
                    original: lightUrl,
                    heic: lightUrl,
                    heicLowRes: lightUrl
                )
            ), .fill, nil),
            nil
        ]

        let shadows: [ShadowModifier.ShadowInfo?] = [
            .init(color: .black, radius: 3, x: 2, y: 2),
            nil
        ]

        ForEach(backgrounds, id: \.self) { background in
            VStack {
                ForEach(shapes, id: \.self) { shape in
                    ForEach(borders, id: \.self) { border in
                        ForEach(shadows, id: \.self) { shadow in
                            VStack {
                                Text(previewName(shape: shape, border: border, shadow: shadow))
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 20)
                            }
                            .shape(border: border,
                                   shape: shape,
                                   background: background,
                                   uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
                            )
                            .shadow(shadow: shadow, shape: shape?.toInsettableShape())
                            .padding(5)
                        }
                    }
                }
            }
            .background(.blue)
            .previewLayout(.sizeThatFits)
            .previewDisplayName(previewName(background: background))
        }

        // Equal Radius - No Border
        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.yellow)
                .shape(
                    border: nil,
                    shape: .rectangle(.init(topLeft: 8,
                                            topRight: 8,
                                            bottomLeft: 8,
                                            bottomRight: 8)))
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Equal Radius - No Border")

        // No - Blue Border
        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.yellow)
                .shape(
                    border: .init(color: .blue,
                                  width: 4),
                    shape: nil)
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("No Right - Blue Border")

        // Top Left and Bottom Right Radius - No Border
        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.yellow)
                .shape(
                    border: nil,
                    shape: .rectangle(.init(topLeft: 8,
                                            topRight: 0,
                                            bottomLeft: 0,
                                            bottomRight: 8)))
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Top Left and Bottom Right Radius - No Border")

        // Equal Radius - Blue Border
        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.yellow)
                .shape(
                    border: .init(color: .blue,
                                  width: 6),
                    shape: .rectangle(.init(topLeft: 8,
                                            topRight: 8,
                                            bottomLeft: 8,
                                            bottomRight: 8)))
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Equal Radius - Blue Border")

        // Top Left and Bottom Right Radius - Blue Border
        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.yellow)
                .shape(
                    border: .init(color: .blue,
                                  width: 6),
                    shape: .rectangle(.init(topLeft: 8,
                                            topRight: 0,
                                            bottomLeft: 0,
                                            bottomRight: 8)))
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Top Left and Bottom Right - Blue Border")

        VStack {
            Text("Hello")
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
                .background(.white)
                .foregroundColor(.black)
                .shape(
                    border: .init(
                        color: .init(
                            light: .linear(125, [
                                .init(color: "#FF0000", percent: 0),
                                .init(color: "#0000FF", percent: 40),
                                .init(color: "#FFFFFF", percent: 90)
                            ])
                        ),
                        width: 6
                    ),
                    shape: .rectangle(.init(topLeft: 8,
                                            topRight: 0,
                                            bottomLeft: 0,
                                            bottomRight: 8)))
                .padding()
        }
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Gradient Border")
    }
}

extension DisplayableColorScheme {
    static let black: DisplayableColorScheme = DisplayableColorScheme(light: .hex("#000000"))
    static let blue: DisplayableColorScheme = DisplayableColorScheme(light: .hex("#0000FF"))
}

#endif

#endif
