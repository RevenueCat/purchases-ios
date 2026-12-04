//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallComponentPropertyTypes.swift
//
//  Created by James Borthwick on 2024-08-29.
// swiftlint:disable missing_docs file_length

import Foundation

@_spi(Internal) public extension PaywallComponent {

    struct ThemeImageUrls: Codable, Sendable, Hashable, Equatable {

        public init(light: ImageUrls, dark: ImageUrls? = nil) {
            self.light = light
            self.dark = dark
        }

        public let light: ImageUrls
        public let dark: ImageUrls?

    }

    struct ImageUrls: Codable, Sendable, Hashable, Equatable {

        public init(width: Int, height: Int, original: URL, heic: URL, heicLowRes: URL) {
            self.width = width
            self.height = height
            self.original = original
            self.heic = heic
            self.heicLowRes = heicLowRes
        }

        public private(set) var width: Int
        public private(set) var height: Int
        public let original: URL
        public let heic: URL
        public let heicLowRes: URL

        @IgnoreDecodeErrors<URL?> private var webpLowRes: URL?

        /// The preferred low-resolution image to request on a cache miss.
        @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
        public var placeholderURL: URL {
            #if os(iOS)
            guard let candidate = self.webpLowRes,
                  candidate.isHTTPSWithHost else {
                return self.heicLowRes
            }

            return candidate
            #else
            return self.heicLowRes
            #endif
        }

        /// The previous placeholder to reuse only when it is already cached.
        @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
        public var cachedAlternativeURL: URL? {
            self.placeholderURL == self.heicLowRes ? nil : self.heicLowRes
        }

        /// Uses the video's display dimensions while preserving all source URLs.
        public func resized(width: Int, height: Int) -> Self {
            var result = self
            result.width = width
            result.height = height
            return result
        }
    }

    struct ThemeVideoUrls: Codable, Sendable, Hashable, Equatable {

        public init(light: VideoUrls, dark: VideoUrls? = nil) {
            self.light = light
            self.dark = dark
        }

        public let light: VideoUrls
        public let dark: VideoUrls?

    }

    struct VideoUrls: Codable, Sendable, Hashable, Equatable {

        public let width: Int
        public let height: Int
        public let url: URL
        public let checksum: Checksum?
        public let urlLowRes: URL?
        public let checksumLowRes: Checksum?

        public init(
            width: Int,
            height: Int,
            url: URL,
            checksum: Checksum?,
            urlLowRes: URL?,
            checksumLowRes: Checksum?
        ) {
            self.width = width
            self.height = height
            self.url = url
            self.checksum = checksum
            self.urlLowRes = urlLowRes
            self.checksumLowRes = checksumLowRes
        }

    }

    struct GradientPoint: Codable, Sendable, Hashable, Equatable {

        public let color: ColorHex
        public let percent: Int

        public init(color: ColorHex, percent: Int) {
            self.color = color
            self.percent = percent
        }

    }

    struct ColorScheme: Codable, Sendable, Hashable, Equatable {

        public init(light: ColorInfo, dark: ColorInfo? = nil) {
            self.light = light
            self.dark = dark
        }

        public let light: ColorInfo
        public let dark: ColorInfo?

    }

    enum ColorInfo: Codable, Sendable, Hashable {

        case hex(ColorHex)
        case alias(String)
        case linear(Int, [GradientPoint])
        case radial([GradientPoint])

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .hex(let hex):
                try container.encode(ColorInfoTypes.hex.rawValue, forKey: .type)
                try container.encode(hex, forKey: .value)
            case .alias(let alias):
                try container.encode(ColorInfoTypes.alias.rawValue, forKey: .type)
                try container.encode(alias, forKey: .value)
            case .linear(let degrees, let points):
                try container.encode(ColorInfoTypes.linear.rawValue, forKey: .type)
                try container.encode(degrees, forKey: .degrees)
                try container.encode(points, forKey: .points)
            case .radial(let points):
                try container.encode(ColorInfoTypes.radial.rawValue, forKey: .type)
                try container.encode(points, forKey: .points)
            }
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let type = try container.decode(ColorInfoTypes.self, forKey: .type)

            switch type {
            case .hex:
                let value = try container.decode(ColorHex.self, forKey: .value)
                self = .hex(value)
            case .alias:
                let value = try container.decode(String.self, forKey: .value)
                self = .alias(value)
            case .linear:
                let points = try container.decode([GradientPoint].self, forKey: .points)
                let degrees = try container.decode(Int.self, forKey: .degrees)
                self = .linear(degrees, points)
            case .radial:
                let points = try container.decode([GradientPoint].self, forKey: .points)
                self = .radial(points)
            }
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {

            case type
            case value
            case degrees
            case points

        }

        // swiftlint:disable:next nesting
        private enum ColorInfoTypes: String, Decodable {

            case hex
            case alias
            case linear
            case radial

        }

    }

    enum Shape: Codable, Sendable, Hashable, Equatable {

        case rectangle(CornerRadiuses?)
        case pill

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .rectangle(let corners):
                try container.encode(ShapeType.rectangle.rawValue, forKey: .type)
                try container.encodeIfPresent(corners, forKey: .corners)
            case .pill:
                try container.encode(ShapeType.pill.rawValue, forKey: .type)
            }
        }

        public init(from decoder: Decoder) throws {
            do {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ShapeType.self, forKey: .type)

                switch type {
                case .rectangle:
                    let value: CornerRadiuses? = try container.decodeIfPresent(CornerRadiuses.self, forKey: .corners)
                    self = .rectangle(value)
                case .pill:
                    self = .pill
                }
            } catch {
                self = .rectangle(nil)
            }
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {

            case type
            case corners

        }

        // swiftlint:disable:next nesting
        private enum ShapeType: String, Decodable {

            case rectangle
            case pill

        }

    }

    enum IconBackgroundShape: Codable, Sendable, Hashable, Equatable {

        case rectangle(CornerRadiuses?)
        case circle

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .rectangle(let corners):
                try container.encode(ShapeType.rectangle.rawValue, forKey: .type)
                try container.encodeIfPresent(corners, forKey: .corners)
            case .circle:
                try container.encode(ShapeType.circle.rawValue, forKey: .type)
            }
        }

        public init(from decoder: Decoder) throws {
            do {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ShapeType.self, forKey: .type)

                switch type {
                case .rectangle:
                    let value: CornerRadiuses? = try container.decodeIfPresent(CornerRadiuses.self, forKey: .corners)
                    self = .rectangle(value)
                case .circle:
                    self = .circle
                }
            } catch {
                self = .rectangle(nil)
            }
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {

            case type
            case corners

        }

        // swiftlint:disable:next nesting
        private enum ShapeType: String, Decodable {

            case rectangle
            case circle

        }

    }

    enum MaskShape: Codable, Sendable, Hashable, Equatable {

        case rectangle(CornerRadiuses?)
        case circle
        case concave
        case convex

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case .rectangle(let corners):
                try container.encodeIfPresent(MaskShapeType.rectangle.rawValue, forKey: .type)
                try container.encode(corners, forKey: .corners)
            case .circle:
                try container.encode(MaskShapeType.circle.rawValue, forKey: .type)
            case .concave:
                try container.encode(MaskShapeType.concave.rawValue, forKey: .type)
            case .convex:
                try container.encode(MaskShapeType.convex.rawValue, forKey: .type)
            }
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)

            do {
                let type = try container.decode(MaskShapeType.self, forKey: .type)

                switch type {
                case .rectangle:
                    let value: CornerRadiuses? = try container.decodeIfPresent(CornerRadiuses.self, forKey: .corners)
                    self = .rectangle(value)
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

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {

            case type
            case corners

        }

        // swiftlint:disable:next nesting
        private enum MaskShapeType: String, Decodable {

            case rectangle
            case circle
            case concave
            case convex

        }

    }

    struct Padding: Codable, Sendable, Hashable, Equatable {

        public init(top: Double?,
                    bottom: Double?,
                    leading: Double?,
                    trailing: Double?) {
            self.top = top
            self.bottom = bottom
            self.leading = leading
            self.trailing = trailing
        }

        public let top: Double?
        public let bottom: Double?
        public let leading: Double?
        public let trailing: Double?

        public static let `default` = Padding(top: 10, bottom: 10, leading: 20, trailing: 20)
        public static let zero = Padding(top: 0, bottom: 0, leading: 0, trailing: 0)

    }

    struct CornerRadiuses: Codable, Sendable, Hashable, Equatable {

        public init(topLeading: Double?,
                    topTrailing: Double?,
                    bottomLeading: Double?,
                    bottomTrailing: Double?) {
            self.topLeading = topLeading
            self.topTrailing = topTrailing
            self.bottomLeading = bottomLeading
            self.bottomTrailing = bottomTrailing
        }

        public let topLeading: Double?
        public let topTrailing: Double?
        public let bottomLeading: Double?
        public let bottomTrailing: Double?

        public static let `default` = CornerRadiuses(topLeading: 0,
                                                     topTrailing: 0,
                                                     bottomLeading: 0,
                                                     bottomTrailing: 0)
        public static let zero = CornerRadiuses(topLeading: 0,
                                                topTrailing: 0,
                                                bottomLeading: 0,
                                                bottomTrailing: 0)

    }

    struct Size: Codable, Sendable, Hashable, Equatable {

        public let width: SizeConstraint
        public let height: SizeConstraint

        public init(width: PaywallComponent.SizeConstraint, height: PaywallComponent.SizeConstraint) {
            self.width = width
            self.height = height
        }

    }

    enum SizeConstraint: Codable, Sendable, Hashable {

        // optional default size to show during loading and initial content size calculations
        case fit(UInt?)
        case fill(MinMax)
        case fixed(UInt)

        // Only used for button sheet for now
        case relative(Double, MinMax = .null)

        /// Preserves the existing `.fill` syntax while allowing constrained fill values.
        public static var fill: Self { .fill(.null) }

        public var isFill: Bool {
            if case .fill = self {
                return true
            }

            return false
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)

            switch self {
            case let .fit(value):
                try container.encode(SizeConstraintType.fit.rawValue, forKey: .type)
                if let value {
                    try container.encode(value, forKey: .default)
                }
            case let .fill(minMax):
                try container.encode(SizeConstraintType.fill.rawValue, forKey: .type)
                try container.encodeIfPresent(minMax.min, forKey: .min)
                try container.encodeIfPresent(minMax.max, forKey: .max)
            case let .fixed(value):
                try container.encode(SizeConstraintType.fixed.rawValue, forKey: .type)
                try container.encode(value, forKey: .value)
            case let .relative(value, minMax):
                try container.encodeIfPresent(minMax.min, forKey: .min)
                try container.encodeIfPresent(minMax.max, forKey: .max)
                try container.encode(SizeConstraintType.relative.rawValue, forKey: .type)
                try container.encode(value, forKey: .value)
            }
        }

        public init(from decoder: Decoder) throws {
            do {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let minMax = (try? MinMax(from: decoder)) ?? .null
                let type = try container.decode(SizeConstraintType.self, forKey: .type)

                switch type {
                case .fit:
                    // Fit sizes content to its intrinsic size; min/max are intentionally not applied.
                    let value = try container.decodeIfPresent(UInt.self, forKey: .default)
                    self = .fit(value)
                case .fill:
                    self = .fill(minMax)
                case .fixed:
                    let value = try container.decode(UInt.self, forKey: .value)
                    self = .fixed(value)
                case .relative:
                    let value = try container.decode(Double.self, forKey: .value)
                    self = .relative(value, minMax)
                }
            } catch {
                self = .fit(nil)
            }
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {

            case type
            case value
            case `default`
            case min
            case max
        }

        // swiftlint:disable:next nesting
        private enum SizeConstraintType: String, Decodable {

            case fit
            case fill
            case fixed
            case relative

        }

        public static func == (lhs: SizeConstraint, rhs: SizeConstraint) -> Bool {
            switch (lhs, rhs) {
            case let (.fit(left), .fit(right)):
                return left == right
            case let (.fill(left), .fill(right)):
                return left == right
            case let (.fixed(left), .fixed(right)):
                return left == right
            case let (.relative(leftValue, leftMinMax), .relative(rightValue, rightMinMax)):
                return leftValue == rightValue && leftMinMax == rightMinMax
            default:
                return false
            }
        }

    }

    enum FlexDistribution: String, Codable, Sendable, Hashable, Equatable {

        case start
        case center
        case end
        case spaceBetween = "space_between"
        case spaceAround = "space_around"
        case spaceEvenly = "space_evenly"

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = FlexDistribution(rawValue: rawValue) ?? .start
        }

    }

    enum HorizontalAlignment: String, Codable, Sendable, Hashable, Equatable {

        case leading
        case center
        case trailing

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = HorizontalAlignment(rawValue: rawValue) ?? .leading
        }

    }

    enum VerticalAlignment: String, Codable, Sendable, Hashable, Equatable {

        case top
        case center
        case bottom

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = VerticalAlignment(rawValue: rawValue) ?? .top
        }

    }

    enum TwoDimensionAlignment: String, Codable, Sendable, Hashable, Equatable {

        case center
        case leading
        case trailing
        case top
        case bottom
        case topLeading = "top_leading"
        case topTrailing = "top_trailing"
        case bottomLeading = "bottom_leading"
        case bottomTrailing = "bottom_trailing"

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = TwoDimensionAlignment(rawValue: rawValue) ?? .top
        }

    }

    enum FontWeight: String, Codable, Sendable, Hashable, Equatable {

        case extraLight = "extra_light"
        case thin
        case light
        case regular
        case medium
        case semibold
        case bold
        case extraBold = "extra_bold"
        case black

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = FontWeight(rawValue: rawValue) ?? .regular
        }

    }

    enum FontSize: String, Codable, Sendable, Hashable, Equatable {

        case headingXXL = "heading_xxl"
        case headingXL = "heading_xl"
        case headingL = "heading_l"
        case headingM = "heading_m"
        case headingS = "heading_s"
        case headingXS = "heading_xs"
        case bodyXL = "body_xl"
        case bodyL = "body_l"
        case bodyM = "body_m"
        case bodyS = "body_s"

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = FontSize(rawValue: rawValue) ?? .bodyM
        }

    }

    enum FitMode: String, Codable, Sendable, Hashable, Equatable {

        case fit
        case fill

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = FitMode(rawValue: rawValue) ?? .fit
        }

    }

    struct Shadow: Codable, Sendable, Hashable, Equatable {

        public let color: ColorScheme
        public let radius: CGFloat
        // swiftlint:disable:next identifier_name
        public let x: CGFloat
        // swiftlint:disable:next identifier_name
        public let y: CGFloat

        // swiftlint:disable:next identifier_name
        public init(color: ColorScheme, radius: CGFloat, x: CGFloat, y: CGFloat) {
            self.color = color
            self.radius = radius
            self.x = x
            self.y = y
        }

    }

    enum BadgeStyle: String, Codable, Sendable, Hashable, Equatable {

        case edgeToEdge = "edge_to_edge"
        case overlaid = "overlay"
        case nested = "nested"

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let rawValue = try container.decode(String.self)
            self = BadgeStyle(rawValue: rawValue) ?? .overlaid
        }

    }

    final class Badge: Codable, Sendable, Hashable, Equatable {

        public let style: BadgeStyle
        public let alignment: TwoDimensionAlignment
        public let stack: StackComponent

        public init(style: BadgeStyle, alignment: TwoDimensionAlignment, stack: StackComponent) {
            self.style = style
            self.alignment = alignment
            self.stack = stack
        }

        public static func == (lhs: Badge, rhs: Badge) -> Bool {
            return lhs.style == rhs.style &&
                   lhs.alignment == rhs.alignment &&
                   lhs.stack == rhs.stack
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(style)
            hasher.combine(alignment)
            hasher.combine(stack)
        }

    }

    /// Liquid Glass drawn on a stack's `shape`.
    struct GlassEffect: Codable, Sendable, Hashable, Equatable {

        // swiftlint:disable:next nesting
        @_spi(Internal) public enum Style: String, Codable, Sendable, Hashable, Equatable {
            case regular
            case clear

            public init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                let rawValue = try? container.decode(String.self)
                // Unknown styles decode as `regular`, so new styles don't break older SDKs.
                self = Style(rawValue: rawValue ?? "") ?? .regular
            }
        }

        public let style: Style
        public let tint: ColorScheme?

        @_spi(Internal) public init(style: Style, tint: ColorScheme? = nil) {
            self.style = style
            self.tint = tint
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            // A missing style decodes as `regular`, like an unknown one.
            self.style = try container.decodeIfPresent(Style.self, forKey: .style) ?? .regular
            self.tint = Self.decodeSolidTint(from: container)
        }

        /// Only solid tints are supported. A gradient or invalid tint is dropped, and the glass is kept.
        private static func decodeSolidTint(from container: KeyedDecodingContainer<CodingKeys>) -> ColorScheme? {
            let tint: ColorScheme?
            do {
                tint = try container.decodeIfPresent(ColorScheme.self, forKey: .tint)
            } catch {
                Logger.warn(Strings.paywalls.invalid_glass_effect_tint(error))
                return nil
            }

            guard let tint else { return nil }
            guard Self.isSolid(tint.light), tint.dark.map(Self.isSolid) ?? true else {
                Logger.warn(Strings.paywalls.glass_effect_tint_not_solid)
                return nil
            }
            return tint
        }

        private static func isSolid(_ color: ColorInfo) -> Bool {
            switch color {
            case .hex, .alias:
                return true
            case .linear, .radial:
                return false
            }
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {
            case style
            case tint
        }

    }

}

extension KeyedDecodingContainer {

    /// A `glass_effect` that fails to decode becomes `nil` instead of failing the whole paywall.
    /// Used by the synthesized `Decodable` of every component with an optional `GlassEffect`.
    func decodeIfPresent(
        _ type: PaywallComponent.GlassEffect.Type,
        forKey key: Key
    ) -> PaywallComponent.GlassEffect? {
        return self.decode(IgnoreDecodeErrors<PaywallComponent.GlassEffect?>.self, forKey: key).wrappedValue
    }

}

@_spi(Internal) public struct MinMax: Codable, Hashable, Sendable {
    public let min: UInt?
    public let max: UInt?

    public init(min: UInt?, max: UInt?) {
        self.min = min
        self.max = max
    }

    public static let null = MinMax(min: nil, max: nil)
}
