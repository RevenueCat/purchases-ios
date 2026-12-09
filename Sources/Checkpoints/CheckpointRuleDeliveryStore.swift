//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

import Foundation
#if compiler(>=6.0)
internal import SQLite3
#else
@_implementationOnly import SQLite3
#endif

/// Stores checkpoint deliveries in SQLite and counts them by rule
/// for a time window, an app session, or the full history.
final class CheckpointRuleDeliveryStore {

    private let database: OpaquePointer
    private let lock = Lock()
    private let sql: Statements

    init(databaseURL: URL) throws {
        self.sql = try Statements.cached.get()
        var handle: OpaquePointer?
        let result = sqlite3_open(databaseURL.path, &handle)
        guard result == SQLITE_OK, let database = handle else {
            let error = DatabaseError(handle, code: result)
            sqlite3_close(handle)
            throw error
        }

        for statement in [self.sql.createEvents, self.sql.createIndex] {
            let result = sqlite3_exec(database, statement, nil, nil, nil)
            guard result == SQLITE_OK else {
                let error = DatabaseError(database, code: result)
                sqlite3_close(database)
                throw error
            }
        }
        self.database = database
    }

    deinit {
        sqlite3_close(self.database)
    }

    func recordDelivery(ruleID: String, timestampMillis: Int64, appSessionID: UUID) throws {
        try self.recordEvent(eventType: "rule_delivered", name: ruleID, timestampMillis: timestampMillis,
                             properties: nil, appSessionID: appSessionID)
    }

    func recordEvent(
        eventType: String,
        name: String,
        timestampMillis: Int64,
        properties: [String: AnyDecodable]?,
        appSessionID: UUID
    ) throws {
        let json = try properties.map { properties in
            let data = try JSONEncoder().encode(properties)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            return text
        }
        try self.withStatement(self.sql.record) { statement in
            try self.bind(eventType, at: 1, to: statement)
            try self.bind(name, at: 2, to: statement)
            try self.check(sqlite3_bind_int64(statement, 3, timestampMillis))
            if let json = json {
                try self.bind(json, at: 4, to: statement)
            } else {
                try self.check(sqlite3_bind_null(statement, 4))
            }
            try self.bind(appSessionID.uuidString, at: 5, to: statement)
            try self.check(sqlite3_step(statement), expecting: SQLITE_DONE)
        }
    }

    func countDeliveriesInWindow(ruleID: String, cutoffMillis: Int64, evaluationMillis: Int64) throws -> Int64 {
        return try self.withStatement(self.sql.count) { statement in
            try self.bind(ruleID, at: 1, to: statement)
            try self.check(sqlite3_bind_int64(statement, 2, cutoffMillis))
            try self.check(sqlite3_bind_int64(statement, 3, evaluationMillis))
            try self.check(sqlite3_step(statement), expecting: SQLITE_ROW)
            return sqlite3_column_int64(statement, 0)
        }
    }

    func countDeliveriesInSession(
        ruleID: String,
        appSessionID: UUID,
        evaluationMillis: Int64
    ) throws -> Int64 {
        return try self.withStatement(self.sql.countInSession) { statement in
            try self.bind(ruleID, at: 1, to: statement)
            try self.bind(appSessionID.uuidString, at: 2, to: statement)
            try self.check(sqlite3_bind_int64(statement, 3, evaluationMillis))
            try self.check(sqlite3_step(statement), expecting: SQLITE_ROW)
            return sqlite3_column_int64(statement, 0)
        }
    }

    func countDeliveriesEver(ruleID: String, evaluationMillis: Int64) throws -> Int64 {
        return try self.withStatement(self.sql.countEver) { statement in
            try self.bind(ruleID, at: 1, to: statement)
            try self.check(sqlite3_bind_int64(statement, 2, evaluationMillis))
            try self.check(sqlite3_step(statement), expecting: SQLITE_ROW)
            return sqlite3_column_int64(statement, 0)
        }
    }

}

private extension CheckpointRuleDeliveryStore {

    struct Statements {

        static let cached = Result { try Self() }

        let createEvents: String
        let createIndex: String
        let record: String
        let count: String
        let countInSession: String
        let countEver: String

        private init() throws {
            #if SWIFT_PACKAGE
            let bundle = Bundle.module
            #elseif COCOAPODS
            let framework = Bundle(for: CheckpointRuleDeliveryStore.self)
            let candidates = [framework, Bundle.main]
            guard let bundle = candidates.lazy.compactMap({
                $0.url(forResource: "RevenueCat", withExtension: "bundle").flatMap(Bundle.init(url:))
            }).first else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "RevenueCat.bundle"])
            }
            #else
            let bundle = Bundle(for: CheckpointRuleDeliveryStore.self)
            #endif

            func load(_ name: String) throws -> String {
                let directory = "checkpoints/sql"
                guard let url = bundle.url(forResource: name, withExtension: "sql", subdirectory: directory) else {
                    throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "\(directory)/\(name).sql"])
                }
                return try String(contentsOf: url, encoding: .utf8)
            }

            self.createEvents = try load("create_events")
            self.createIndex = try load("create_events_index")
            self.record = try load("record_event")
            self.count = try load("count_rule_deliveries")
            self.countInSession = try load("count_rule_deliveries_in_session")
            self.countEver = try load("count_rule_deliveries_ever")
        }

    }

    struct DatabaseError: LocalizedError {

        let code: Int32
        let message: String

        init(_ database: OpaquePointer?, code: Int32) {
            self.code = code
            self.message = String(cString: sqlite3_errmsg(database))
        }

        var errorDescription: String? { "SQLite error \(self.code): \(self.message)" }

    }

    func check(_ result: Int32, expecting expected: Int32 = SQLITE_OK) throws {
        guard result == expected else { throw DatabaseError(self.database, code: result) }
    }

    func bind(_ value: String, at index: Int32, to statement: OpaquePointer?) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        try self.check(sqlite3_bind_text64(statement, index, value, UInt64(value.utf8.count),
                                           transient, UInt8(SQLITE_UTF8)))
    }

    func withStatement<T>(_ sql: String, perform: (OpaquePointer?) throws -> T) throws -> T {
        try self.lock.perform {
            var statement: OpaquePointer?
            try self.check(sqlite3_prepare_v2(self.database, sql, -1, &statement, nil))
            defer { sqlite3_finalize(statement) }
            return try perform(statement)
        }
    }

}
