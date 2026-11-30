//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://opensource.org/licenses/MIT
//
//  EventBatch.swift
//

import Foundation

struct EventBatch<Event: Sendable>: Sendable {

    let events: [Event]

    /// The number of lines read, including lines that failed to decode.
    let consumedLineCount: Int

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    static func read(
        from handler: FileHandlerType,
        count: Int,
        decode: @Sendable (String) throws -> Event
    ) async throws -> Self {
        assert(count > 0, "Invalid count: \(count)")

        let lines = try await handler.readLines().prefix(count).extractValues()
        let events = lines.compactMap { try? decode($0) }
        return .init(events: events, consumedLineCount: lines.count)
    }

}
