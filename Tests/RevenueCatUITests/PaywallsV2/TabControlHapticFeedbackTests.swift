//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TabControlHapticFeedbackTests.swift

@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

#if os(iOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class TabControlHapticFeedbackTests: TestCase {

    func testShouldTriggerHapticFeedback_whenTabChangesAndEnabled_returnsTrue() {
        XCTAssertTrue(
            TabControlButtonComponentView.shouldTriggerHapticFeedback(
                originTabId: "weekly",
                destinationTabId: "annual",
                hapticFeedbackEnabled: true
            )
        )
    }

    func testShouldTriggerHapticFeedback_whenTabUnchanged_returnsFalse() {
        XCTAssertFalse(
            TabControlButtonComponentView.shouldTriggerHapticFeedback(
                originTabId: "weekly",
                destinationTabId: "weekly",
                hapticFeedbackEnabled: true
            )
        )
    }

    func testShouldTriggerHapticFeedback_whenDisabled_returnsFalseEvenIfTabChanges() {
        XCTAssertFalse(
            TabControlButtonComponentView.shouldTriggerHapticFeedback(
                originTabId: "weekly",
                destinationTabId: "annual",
                hapticFeedbackEnabled: false
            )
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class TabControlInteractionTests: TestCase {

    func testTapOnAnotherTabIsLogged() throws {
        let interactions = try Self.interactions(from: "weekly", to: "annual")

        XCTAssertEqual(interactions.map(\.componentValue), ["annual"])
        XCTAssertEqual(interactions.map(\.originIndex), [0])
        XCTAssertEqual(interactions.map(\.destinationIndex), [1])
    }

    func testTapOnTheSelectedTabIsNotLogged() throws {
        XCTAssertTrue(try Self.interactions(from: "weekly", to: "weekly").isEmpty)
    }

    private static func interactions(
        from originTabId: String,
        to destinationTabId: String
    ) throws -> [PaywallEvent.ComponentInteractionData] {
        let context = TabControlContext(
            controlStackViewModel: try .init(
                component: .init(components: []),
                localizationProvider: .init(locale: .init(identifier: "en_US"), localizedStrings: [:]),
                colorScheme: .light
            ),
            tabIds: ["weekly", "annual"],
            defaultTabId: "weekly",
            name: "plans"
        )
        var interactions: [PaywallEvent.ComponentInteractionData] = []

        TabControlButtonComponentView.trackTabInteraction(
            context: context,
            originTabId: originTabId,
            destinationTabId: destinationTabId,
            interactionLogger: .init {
                interactions.append($0)
                return true
            }
        )

        return interactions
    }

}

#endif
