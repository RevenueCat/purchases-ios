//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PackageSelectionUITests.swift
//
//  Created by RevenueCat on 8/18/26.

import XCTest

/// Package selection driven with real taps, which nothing else in the repo does. Cards rename
/// themselves when selected, so the selection is readable from the accessibility tree.
///
/// Area coverage, not proof of one change: these still pass with the page-scoped reconcile and the
/// reconcile marker disabled, since tab propagation alone gives the same selection here. Those two are
/// pinned by `MixedTabsDefaultPackageVisibilityTests`.
final class PackageSelectionUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        self.continueAfterFailure = false
    }

    func testSinglePackageCheckoutPurchasesTheDisplayedPlan() {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "icon_only_button"
        app.launch()

        let checkout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Continue for")).firstMatch
        XCTAssertTrue(checkout.waitForExistence(timeout: 10))
        self.assertPurchase("$rc_monthly", using: checkout, in: app)
    }

    /// The hidden default must never be the selection; the showing tab's own package owns it.
    func testHiddenDefaultIsNeverTheSelection() throws {
        let app = self.launchMixedTabs()

        XCTAssertTrue(
            app.buttons["Weekly selected"].waitForExistence(timeout: 10),
            "The showing tab's own package should be selected. \(Self.visibleLabels(in: app))"
        )
        XCTAssertFalse(
            app.buttons["Annual selected"].exists,
            "The hidden authored default must never be the selection."
        )
    }

    /// Switching tabs hands the selection to the tab now showing.
    func testSwitchingTabsSelectsThatTabsOwnDefault() throws {
        let app = self.launchMixedTabs()
        XCTAssertTrue(app.buttons["Weekly selected"].waitForExistence(timeout: 10))

        app.buttons["Lifetime tab"].tap()

        XCTAssertTrue(
            app.buttons["Lifetime selected"].waitForExistence(timeout: 5),
            "Tab 2's own default should be selected. \(Self.visibleLabels(in: app))"
        )
    }

    /// A real tap on a page card takes the selection off the tab.
    func testTappingAPageCardTakesTheSelection() throws {
        let app = self.launchMixedTabs()
        XCTAssertTrue(app.buttons["Weekly selected"].waitForExistence(timeout: 10))

        app.buttons["Monthly"].tap()

        XCTAssertTrue(
            app.buttons["Monthly selected"].waitForExistence(timeout: 5),
            "Tapping the page card should select it. \(Self.visibleLabels(in: app))"
        )
        XCTAssertFalse(app.buttons["Weekly selected"].exists)

        let checkout = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Continue for")).firstMatch
        self.assertPurchase("$rc_monthly", using: checkout, in: app)
    }

    /// After that tap, opening a tab still uses the tab's own default: the page package it replaces
    /// is not on offer there, so it cannot follow the user across.
    func testATappedPageCardDoesNotOutrankATabsOwnDefault() throws {
        let app = self.launchMixedTabs()
        XCTAssertTrue(app.buttons["Weekly selected"].waitForExistence(timeout: 10))

        app.buttons["Monthly"].tap()
        XCTAssertTrue(app.buttons["Monthly selected"].waitForExistence(timeout: 5))

        app.buttons["Lifetime tab"].tap()

        XCTAssertTrue(
            app.buttons["Lifetime selected"].waitForExistence(timeout: 5),
            "The tab's own default should win over the tapped page card. \(Self.visibleLabels(in: app))"
        )
    }

    func testHiddenTabsSelectsVisiblePagePackage() throws {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "hidden_tabs"
        app.launch()

        XCTAssertTrue(app.buttons["Monthly selected"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Weekly selected"].exists)
    }

    func testHidingTabsOnResizeRestoresVisiblePageSelection() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "responsive_tabs_visibility"
        app.launch()
        try XCTSkipUnless(app.frame.width < 700 && app.frame.height >= 700, "Rotation must cross 700 pt")
        XCTAssertTrue(app.buttons["Weekly selected"].waitForExistence(timeout: 10))

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Monthly selected"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Weekly selected"].exists)

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["Weekly selected"].waitForExistence(timeout: 10))
    }

    func testSheetSelectionSurvivesSwitchingPackageLessTabs() {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "tabs_and_shared_sheets"
        app.launch()
        XCTAssertTrue(app.staticTexts["Selected package: Monthly"].waitForExistence(timeout: 10))

        app.buttons["Annual plans"].tap()
        app.buttons["View annual plans"].tap()
        XCTAssertTrue(app.buttons["Close sheet"].waitForExistence(timeout: 5))
        app.buttons["Close sheet"].tap()
        XCTAssertTrue(app.staticTexts["Selected package: Annual"].waitForExistence(timeout: 5))
        let purchaseButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Purchase selected"))
            .firstMatch
        let annualPurchaseLabel = purchaseButton.label

        app.buttons["Overview"].tap()
        XCTAssertTrue(app.staticTexts["Selected package: Annual"].waitForExistence(timeout: 5))
        XCTAssertEqual(purchaseButton.label, annualPurchaseLabel)
        self.assertPurchase("$rc_annual", using: purchaseButton, in: app)

        app.buttons["Annual plans"].tap()
        XCTAssertTrue(app.staticTexts["Selected package: Annual"].waitForExistence(timeout: 5))
        XCTAssertEqual(purchaseButton.label, annualPurchaseLabel)
    }

    func testClosingInfoSheetKeepsOverviewPurchaseSelection() {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "tabs_and_shared_sheets"
        app.launch()
        XCTAssertTrue(app.staticTexts["Selected package: Monthly"].waitForExistence(timeout: 10))
        let purchaseButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Purchase selected"))
            .firstMatch
        let monthlyPurchaseLabel = purchaseButton.label

        app.buttons["Annual plans"].tap()
        XCTAssertTrue(app.staticTexts["Selected package: Annual"].waitForExistence(timeout: 5))
        app.buttons["Plan details"].tap()
        XCTAssertTrue(app.staticTexts["Annual plan details"].waitForExistence(timeout: 5))
        app.buttons["Close details"].tap()
        app.buttons["Overview"].tap()

        XCTAssertTrue(app.staticTexts["Selected package: Monthly"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(purchaseButton.label, monthlyPurchaseLabel)
        self.assertPurchase("$rc_monthly", using: purchaseButton, in: app)
    }

    private func assertPurchase(
        _ packageIdentifier: String,
        using button: XCUIElement,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        button.tap()
        let result = app.alerts["Purchase callback"]
        XCTAssertTrue(result.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        XCTAssertTrue(result.staticTexts[packageIdentifier].exists, result.debugDescription, file: file, line: line)
        result.buttons["OK"].tap()
    }

    private func launchMixedTabs() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_FIXTURE"] = "mixed_tabs_page_default"
        app.launch()
        return app
    }

    /// Cards are buttons, not static text: the card is tappable, so its label carries the text.
    private static func visibleLabels(in app: XCUIApplication) -> String {
        return "Card labels: \(app.buttons.allElementsBoundByIndex.prefix(12).map(\.label))"
    }

}
