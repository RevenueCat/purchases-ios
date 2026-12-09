//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

#if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
import SQLite3
import XCTest

@testable import RevenueCat

final class CheckpointRuleDeliveryStoreTests: TestCase {

    private let appSessionID = UUID()

    func testPortableDeliveryCounts() throws {
        // Copied from purchases-android_internal at 24247970a until the shared fixture is exported.
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "delivery_count_cases", withExtension: "json"))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let fixture = try decoder.decode(Fixture.self, from: Data(contentsOf: url))
        for example in fixture.cases {
            let url = self.temporaryDatabaseURL()
            let store = try CheckpointRuleDeliveryStore(databaseURL: url)
            for delivery in example.deliveries {
                try store.recordDelivery(
                    ruleID: delivery.ruleId,
                    timestampMillis: delivery.timestampMs,
                    appSessionID: self.appSessionID
                )
            }
            let count = try store.countDeliveriesInWindow(ruleID: fixture.query.ruleId,
                                                          cutoffMillis: fixture.query.fromMs,
                                                          evaluationMillis: fixture.query.throughMs)
            XCTAssertEqual(count, example.expected, example.name)
        }
    }

    func testReopenedStoreCountsPersistedDelivery() throws {
        let url = self.temporaryDatabaseURL()
        let ruleID = "rule's id"
        do {
            let store = try CheckpointRuleDeliveryStore(databaseURL: url)
            try store.recordDelivery(ruleID: ruleID, timestampMillis: 101, appSessionID: self.appSessionID)
        }
        let reopened = try CheckpointRuleDeliveryStore(databaseURL: url)
        let count = try reopened.countDeliveriesInWindow(ruleID: ruleID, cutoffMillis: 101, evaluationMillis: 101)
        XCTAssertEqual(count, 1)
    }

    func testNullPropertiesAndEventTypeIsolation() throws {
        let url = self.temporaryDatabaseURL()
        let store = try CheckpointRuleDeliveryStore(databaseURL: url)
        try store.recordDelivery(ruleID: "A", timestampMillis: 101, appSessionID: self.appSessionID)

        let properties: [String: AnyDecodable] = ["placement": .string("user's offer"), "page": .int(2)]
        try store.recordEvent(eventType: "paywall_viewed", name: "A", timestampMillis: 101,
                              properties: properties, appSessionID: self.appSessionID)

        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        XCTAssertEqual(sqlite3_open(url.path, &database), SQLITE_OK)
        let query = "SELECT event_type, timestamp_ms, properties FROM events WHERE name = 'A' ORDER BY rowid"
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_prepare_v2(database, query, -1, &statement, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(String(cString: try XCTUnwrap(sqlite3_column_text(statement, 0))), "rule_delivered")
        XCTAssertEqual(sqlite3_column_type(statement, 2), SQLITE_NULL)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
        XCTAssertEqual(String(cString: try XCTUnwrap(sqlite3_column_text(statement, 0))), "paywall_viewed")
        XCTAssertEqual(sqlite3_column_int64(statement, 1), 101)
        let json = String(cString: try XCTUnwrap(sqlite3_column_text(statement, 2)))
        XCTAssertEqual(try JSONDecoder().decode([String: AnyDecodable].self, from: Data(json.utf8)), properties)
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        XCTAssertEqual(try store.countDeliveriesInWindow(ruleID: "A", cutoffMillis: 100, evaluationMillis: 101), 1)
    }

    func testSessionAndEverCounts() throws {
        let store = try CheckpointRuleDeliveryStore(databaseURL: self.temporaryDatabaseURL())
        let firstSession = UUID()
        let secondSession = UUID()
        try store.recordDelivery(ruleID: "A", timestampMillis: 100, appSessionID: firstSession)
        try store.recordDelivery(ruleID: "A", timestampMillis: 200, appSessionID: firstSession)
        try store.recordDelivery(ruleID: "A", timestampMillis: 300, appSessionID: secondSession)
        try store.recordDelivery(ruleID: "B", timestampMillis: 200, appSessionID: firstSession)

        XCTAssertEqual(
            try store.countDeliveriesInSession(ruleID: "A", appSessionID: firstSession, evaluationMillis: 250),
            2
        )
        XCTAssertEqual(
            try store.countDeliveriesInSession(ruleID: "A", appSessionID: secondSession, evaluationMillis: 250),
            0
        )
        XCTAssertEqual(try store.countDeliveriesEver(ruleID: "A", evaluationMillis: 250), 2)
        XCTAssertEqual(try store.countDeliveriesEver(ruleID: "A", evaluationMillis: 300), 3)
    }

    private func temporaryDatabaseURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

}

private struct Fixture: Decodable {

    struct Query: Decodable {

        let ruleId: String
        let fromMs: Int64
        let throughMs: Int64

    }

    struct Delivery: Decodable {

        let ruleId: String
        let timestampMs: Int64

    }

    struct Example: Decodable {

        let name: String
        let deliveries: [Delivery]
        let expected: Int64

    }

    let query: Query
    let cases: [Example]

}
#endif
