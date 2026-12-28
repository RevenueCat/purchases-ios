//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointIdentifierValidatorTests.swift
//
//  Created by Rick van der Linden.
//

@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import XCTest

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointIdentifierValidatorTests: TestCase {

    func testValidCheckpointIdentifiers() {
        let validIdentifiers = [
            "a",
            "Z",
            "checkout",
            "checkout_123",
            "checkout-complete",
            "A-1_b",
            "1checkout",
            "_checkout",
            "-checkout",
            " \tchec\u{212A}out\n",
            " " + String(repeating: "1", count: 255) + " "
        ]

        for identifier in validIdentifiers {
            XCTAssertTrue(
                CheckpointIdentifierValidator.isValid(CheckpointIdentifierValidator.normalize(identifier)),
                "Expected '\(identifier)' to be valid"
            )
        }
    }

    func testInvalidCheckpointIdentifiers() {
        let invalidIdentifiers = [
            "",
            " \t\n",
            "check out",
            "check\nout",
            "check.out",
            "chéckout",
            "\u{200B}checkout",
            "checkout😀",
            " " + String(repeating: "1", count: 256) + " "
        ]

        for identifier in invalidIdentifiers {
            XCTAssertFalse(
                CheckpointIdentifierValidator.isValid(CheckpointIdentifierValidator.normalize(identifier)),
                "Expected '\(identifier)' to be invalid"
            )
        }
    }

}
