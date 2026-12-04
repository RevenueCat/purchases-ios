//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ExternalFixtureUITests.swift
//

import XCTest

/// Tests the renderer that screenshot tools drive from outside the app: it renders the
/// paywall in the request it is given, says `snapshot-ready` once it is on screen, and says
/// `snapshot-failed` with the reason when the request cannot be rendered.
///
/// The sample request is a Letitopia test paywall exactly as the SDK receives it, with its
/// `ui_config` trimmed to English and no fonts.
final class ExternalFixtureUITests: XCTestCase {

    override func setUp() {
        super.setUp()
        self.continueAfterFailure = false
    }

    func testRendersTheRequestedPaywallAndSignalsReady() throws {
        let app = self.launch(request: "external_request_sample.json")

        XCTAssertTrue(
            app.descendants(matching: .any)["snapshot-ready"].waitForExistence(timeout: 15),
            "The renderer never signalled snapshot-ready."
        )
        XCTAssertFalse(app.descendants(matching: .any)["snapshot-failed"].exists)
        // The title and the price come from the request: the workflow's text and the made-up product.
        XCTAssertTrue(app.staticTexts["Get started at our lowest price"].exists)
        XCTAssertTrue(app.staticTexts["$9.99/mo"].firstMatch.exists)
    }

    func testABrokenRequestSignalsFailedWithTheReason() throws {
        let app = self.launch(request: "external_request_broken.json")

        let failure = app.staticTexts["snapshot-failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "The broken request did not signal snapshot-failed.")
        XCTAssertTrue(failure.label.contains("Could not decode workflow"), failure.label)
        XCTAssertFalse(app.descendants(matching: .any)["snapshot-ready"].exists)
    }

    func testANullValueSignalsFailedInsteadOfCrashing() throws {
        let app = self.launch(request: "external_request_null_workflow.json")

        let failure = app.staticTexts["snapshot-failed"]
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "A null value did not signal snapshot-failed.")
        XCTAssertTrue(failure.label.contains("Could not decode workflow"), failure.label)
        XCTAssertFalse(app.descendants(matching: .any)["snapshot-ready"].exists)
    }

    private func launch(request: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["PAYWALL_REQUEST"] = request
        app.launch()
        return app
    }

}
