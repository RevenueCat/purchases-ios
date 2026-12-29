//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import XCTest

final class KeyboardSheetUITests: XCTestCase {

    @MainActor
    func testFooterAfterKeyboardDismissalAndRotation() throws {
        try self.verifyFooterAfterRotation(preloadView: false)
    }

    @MainActor
    func testFooterWhenViewLoadsBeforeSettingPageSheetStyle() throws {
        try self.verifyFooterAfterRotation(preloadView: true)
    }

    @MainActor
    private func verifyFooterAfterRotation(preloadView: Bool) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        self.continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original }
        device.orientation = .portrait

        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "keyboard_sheet"
        app.launchEnvironment["PRELOAD_PAYWALL_VIEW"] = preloadView ? "1" : "0"
        app.launch()
        let show = app.buttons["Present sheet"]
        let footer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue'")).firstMatch
        let keyboard = app.keyboards.firstMatch
        show.tap()
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.1))
        let end = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(footer.waitForNonExistence(timeout: 5))

        app.textFields["App input"].tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        device.orientation = .landscapeLeft
        app.buttons["End input"].tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        show.tap()
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        let actual = footer.frame.maxY
        XCTAssertTrue(footer.isHittable)

        app.terminate()
        app.launch()
        show.tap()
        XCTAssertTrue(footer.waitForExistence(timeout: 10))
        let expected = footer.frame.maxY
        XCTAssertEqual(actual, expected, accuracy: 1)

        let field = app.textFields["Sheet input"]
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThanOrEqual(field.frame.maxY, footer.frame.minY)
        XCTAssertTrue(footer.isHittable)
        XCTAssertLessThanOrEqual(footer.frame.maxY, keyboard.frame.minY)
    }

}
