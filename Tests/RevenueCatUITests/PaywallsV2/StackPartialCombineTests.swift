//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackPartialCombineTests.swift
//

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

#if !os(tvOS)

/// `combine` must forward every property of a stack partial, or overrides of that property are dropped.
/// The fixture sets every property, so a property added later without a value in the fixture fails too.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class StackPartialCombineTests: TestCase {

    func testFixtureSetsEveryProperty() {
        expect(Self.nilProperties(of: Self.allPropertiesSet)).to(beEmpty())
    }

    func testCombineForwardsEveryPropertyOfBase() {
        let combined = PresentedStackPartial.combine(Self.allPropertiesSet, with: nil)

        expect(Self.nilProperties(of: combined)).to(beEmpty())
        expect(combined) == Self.allPropertiesSet
    }

    func testCombineForwardsEveryPropertyOfOverride() {
        let combined = PresentedStackPartial.combine(nil, with: Self.allPropertiesSet)

        expect(Self.nilProperties(of: combined)).to(beEmpty())
        expect(combined) == Self.allPropertiesSet
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension StackPartialCombineTests {

    static let allPropertiesSet = PresentedStackPartial(
        name: "stack",
        visible: false,
        dimension: .horizontal(.top, .end),
        size: .init(width: .fixed(100), height: .fit(nil)),
        spacing: 8,
        backgroundColor: .init(light: .hex("#FF0000")),
        background: .color(.init(light: .hex("#00FF00"))),
        padding: .init(top: 1, bottom: 2, leading: 3, trailing: 4),
        margin: .init(top: 5, bottom: 6, leading: 7, trailing: 8),
        shape: .pill,
        border: .init(color: .init(light: .hex("#000000")), width: 2),
        shadow: .init(color: .init(light: .hex("#000000")), radius: 4, x: 0, y: 2),
        overflow: .scroll,
        glassEffect: .init(style: .clear, tint: .init(light: .hex("#00000066"))),
        badge: .init(style: .overlaid, alignment: .top, stack: .init(components: []))
    )

    /// The names of the stored properties of `partial` that are `nil`.
    static func nilProperties(of partial: PresentedStackPartial) -> [String] {
        return Mirror(reflecting: partial).children.compactMap { child in
            let value = Mirror(reflecting: child.value)
            let isNil = value.displayStyle == .optional && value.children.isEmpty
            return isNil ? child.label : nil
        }
    }

}

#endif
