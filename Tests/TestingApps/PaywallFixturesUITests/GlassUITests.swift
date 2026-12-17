//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  GlassUITests.swift

import XCTest

/// Glass buttons and package cards still work, with a sheet over them and with badges on them.
/// iOS 26 and later draw glass. Older iOS draws the same stacks with a fill.
final class GlassUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        self.continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait

        self.app = XCUIApplication()
        self.app.launchEnvironment["PAYWALL_FIXTURE"] = "glass_sheet_and_cards"
        self.app.launch()
        XCTAssertTrue(
            self.app.staticTexts["Glass behind the sheet"].waitForExistence(timeout: 30),
            self.app.debugDescription
        )
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        if #available(iOS 17.0, *) {
            XCUIDevice.shared.appearance = .light
        }
        super.tearDown()
    }

    func testGlassCardsAndSheetWorkInDarkMode() throws {
        guard #available(iOS 17.0, *) else {
            throw XCTSkip("Switching the appearance needs iOS 17")
        }
        XCUIDevice.shared.appearance = .dark
        // Relaunch, so the paywall starts in dark mode.
        self.app.terminate()
        self.app.launch()
        XCTAssertTrue(
            self.app.staticTexts["Glass behind the sheet"].waitForExistence(timeout: 30),
            self.app.debugDescription
        )

        self.tapEmptyArea(ofCardWithText: "Annual")
        XCTAssertTrue(self.card("Annual selected").waitForExistence(timeout: 5), self.app.debugDescription)
        self.assertBadge("Save 50%", isInside: self.card("Annual selected"))
        self.attachScreenshot(named: "Dark glass cards")

        self.tapEmptyArea(ofButtonWithText: "Open the glass sheet")
        XCTAssertTrue(
            self.app.staticTexts["Glass inside the sheet"].waitForExistence(timeout: 10),
            self.app.debugDescription
        )
        self.attachScreenshot(named: "Dark glass sheet")
    }

    func testGlassButtonOpensTheSheetWithGlassInside() throws {
        self.attachScreenshot(named: "Glass cards")

        self.app.buttons["Open the glass sheet"].tap()

        XCTAssertTrue(
            self.app.staticTexts["Glass inside the sheet"].waitForExistence(timeout: 10),
            self.app.debugDescription
        )
        XCTAssertTrue(self.app.buttons["Close the glass sheet"].isHittable)
        self.attachScreenshot(named: "Glass sheet")
    }

    func testGlassControlsWorkAfterTheSheetCloses() throws {
        self.app.buttons["Open the glass sheet"].tap()
        let closeButton = self.app.buttons["Close the glass sheet"]
        XCTAssertTrue(closeButton.waitForExistence(timeout: 10), self.app.debugDescription)

        closeButton.tap()

        XCTAssertTrue(self.app.staticTexts["Glass inside the sheet"].waitForNonExistence(timeout: 10))
        self.tapEmptyArea(ofCardWithText: "Annual")
        XCTAssertTrue(self.card("Annual selected").waitForExistence(timeout: 5), self.app.debugDescription)

        self.tapEmptyArea(ofButtonWithText: "Open the glass sheet")
        XCTAssertTrue(
            self.app.staticTexts["Glass inside the sheet"].waitForExistence(timeout: 10),
            self.app.debugDescription
        )
    }

    func testTappingGlassCardsSelectsThemAndKeepsBadgesInside() throws {
        // The first package starts selected.
        XCTAssertTrue(self.card("Monthly selected").waitForExistence(timeout: 5), self.app.debugDescription)

        self.tapEmptyArea(ofCardWithText: "Annual")
        XCTAssertTrue(self.card("Annual selected").waitForExistence(timeout: 5), self.app.debugDescription)
        XCTAssertTrue(self.card("Monthly").exists)
        self.assertBadge("Save 50%", isInside: self.card("Annual selected"))
        self.assertBadge("Best value", isInside: self.card("Monthly"))
        self.attachScreenshot(named: "Annual selected")

        self.tapEmptyArea(ofCardWithText: "Monthly")
        XCTAssertTrue(self.card("Monthly selected").waitForExistence(timeout: 5), self.app.debugDescription)
        XCTAssertTrue(self.card("Annual").exists)
        self.assertBadge("Best value", isInside: self.card("Monthly selected"))
        self.assertBadge("Save 50%", isInside: self.card("Annual"))
    }

    func testRegularAndClearGlassOverAnImageReactToTaps() {
        self.app.terminate()
        self.app.launchEnvironment["PAYWALL_FIXTURE"] = "glass_over_image"
        self.app.launch()
        // The first package starts selected. Tap each card away from its text.
        XCTAssertTrue(self.card("Regular glass selected").waitForExistence(timeout: 30), self.app.debugDescription)

        self.tapEmptyArea(of: self.card("Clear glass"))
        XCTAssertTrue(self.card("Clear glass selected").waitForExistence(timeout: 5), self.app.debugDescription)

        self.tapEmptyArea(of: self.card("Regular glass"))
        XCTAssertTrue(self.card("Regular glass selected").waitForExistence(timeout: 5), self.app.debugDescription)
        XCTAssertTrue(self.card("Clear glass").exists, self.app.debugDescription)
        self.attachScreenshot(named: "Regular and Clear glass over an image")
    }

    // MARK: - Helpers

    /// A package card, found by its own label. The badge text may be part of the label too.
    private func card(_ label: String) -> XCUIElement {
        let predicate = NSPredicate(format: "label == %@ OR label BEGINSWITH %@ OR label ENDSWITH %@",
                                    label, "\(label),", ", \(label)")
        return self.app.buttons.matching(predicate).firstMatch
    }

    /// Taps the card's empty lower-leading area, away from its text and badge.
    /// Glass drops the card's fill, and the whole card must still react to a tap.
    private func tapEmptyArea(ofCardWithText text: String) {
        let label = self.app.staticTexts[text]
        XCTAssertTrue(label.waitForExistence(timeout: 5), self.app.debugDescription)
        self.tap(x: self.app.frame.minX + 32, y: label.frame.minY + 60)
    }

    /// Taps the card's empty lower-leading area, away from its text.
    /// The point is relative to the screen and the card's top: on iOS 26 a glass card can
    /// report only its text's frame, and a tap inside that frame would pass without the fix.
    /// Use it for the glass over image cards: on iOS 27 their text is part of the card's label, not an element of its own.
    private func tapEmptyArea(of card: XCUIElement) {
        XCTAssertTrue(card.waitForExistence(timeout: 5), self.app.debugDescription)
        self.tap(x: self.app.frame.minX + 32, y: card.frame.minY + 100)
    }

    /// Taps the leading end of a full-width glass button, away from its text.
    /// The point is relative to the screen, not the button: on iOS 26 a glass button
    /// can report only its text's frame, and a tap there would pass without the fix.
    private func tapEmptyArea(ofButtonWithText text: String) {
        let button = self.app.buttons[text]
        XCTAssertTrue(button.waitForExistence(timeout: 5), self.app.debugDescription)
        self.tap(x: self.app.frame.minX + 40, y: button.frame.midY)
    }

    private func tap(x: CGFloat, y: CGFloat) {
        self.app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
    }

    private func assertBadge(_ text: String, isInside card: XCUIElement, file: StaticString = #filePath,
                             line: UInt = #line) {
        let badge = self.app.staticTexts[text]
        XCTAssertTrue(badge.waitForExistence(timeout: 5), self.app.debugDescription, file: file, line: line)
        XCTAssertTrue(card.frame.contains(badge.frame),
                      "Badge \(badge.frame) is outside its card \(card.frame)", file: file, line: line)
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        self.add(attachment)
    }

}
