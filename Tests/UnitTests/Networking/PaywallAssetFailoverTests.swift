//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallAssetFailoverTests.swift

import Foundation
@testable import RevenueCat
import XCTest

final class PaywallAssetFailoverTests: TestCase {

    func testTimedOutSourceFallsBackToTheNextSource() async throws {
        let primary = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let backup = try XCTUnwrap(URL(string: "https://assets.8-lives-cat.io/image.heic"))

        let result = try await PaywallAssetFailover.performWithFailover(
            original: primary,
            candidates: [primary, backup],
            attempt: { url, _ -> URL in
                if url == primary { throw URLError(.timedOut) }
                return url
            }
        )

        XCTAssertEqual(result, backup)
    }

    func testOnlyTheLastSourceUsesTheSessionDefaultTimeout() async throws {
        let urls = try ["pawwalls.com", "8-lives-cat.io", "fastly.net"].map {
            try XCTUnwrap(URL(string: "https://assets.\($0)/image.heic"))
        }
        let timeouts = Atomic<[TimeInterval?]>([])

        let result = try await PaywallAssetFailover.performWithFailover(
            original: urls[0],
            candidates: urls,
            attemptTimeout: 3,
            attempt: { url, timeout -> URL in
                timeouts.modify { $0.append(timeout) }
                if url != urls[2] { throw URLError(.cannotConnectToHost) }
                return url
            }
        )

        XCTAssertEqual(result, urls[2])
        XCTAssertEqual(timeouts.value, [3, 3, nil])
    }

    func testNonRetryableErrorStopsWithoutTryingFallbacks() async throws {
        let primary = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))
        let backup = try XCTUnwrap(URL(string: "https://assets.8-lives-cat.io/image.heic"))
        let attempted = Atomic<[URL]>([])

        do {
            _ = try await PaywallAssetFailover.performWithFailover(
                original: primary,
                candidates: [primary, backup],
                isRetryable: { _ in false },
                attempt: { url, _ -> URL in
                    attempted.modify { $0.append(url) }
                    throw URLError(.cannotWriteToFile)
                }
            )
            XCTFail("Expected the non-retryable error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cannotWriteToFile)
        }

        XCTAssertEqual(attempted.value, [primary])
    }

    func testEmptyCandidatesFallBackToOriginalURL() async throws {
        let url = try XCTUnwrap(URL(string: "https://assets.pawwalls.com/image.heic"))

        let result = try await PaywallAssetFailover.performWithFailover(
            original: url,
            candidates: [],
            attempt: { url, _ in url }
        )

        XCTAssertEqual(result, url)
    }

}
