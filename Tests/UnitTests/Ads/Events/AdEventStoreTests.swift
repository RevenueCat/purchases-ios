//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  AdEventStoreTests.swift
//
//  Created by RevenueCat on 1/21/25.

import Foundation
import Nimble
@_spi(Internal) @testable import RevenueCat
import XCTest

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class AdEventStoreTests: TestCase {

    private var handler: MockFileHandler!
    private var store: AdEventStore!

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.handler = .init()
        self.store = .init(handler: self.handler)
    }

    // - MARK: -

    func testCreateDefaultReturnsNonNil() throws {
        #if os(tvOS)
        // On tvOS, `DirectoryHelper.defaultPersistenceBaseUrl` resolves to `Library/Caches/`.
        // On some CI runs, creating the fixed `revenuecat/` subdirectory under `Library/Caches/`
        // fails with EIO (POSIX code 5). We haven't been able to reproduce this locally.
        // This is not tvOS-specific — the same error reproduces on iOS simulators when forced
        // to use `Library/Caches/` — but tvOS is the only platform that uses it in production.
        // Using a UUID-based subdirectory under `Library/Caches/` sidesteps the issue
        // while still exercising the same caches filesystem and code path.
        let store = AdEventStore.createDefault(
            persistenceDirectory: Self.uniqueCachesDirectory()
        )
        #else
        let store = AdEventStore.createDefault(persistenceDirectory: nil)
        #endif
        expect(store).toNot(beNil())
    }

    func testPersistsEventsAcrossInitialization() async throws {
        let container = Self.temporaryFolder()

        var store = try XCTUnwrap(AdEventStore.createDefault(
            persistenceDirectory: container
        ))

        await store.store(.randomDisplayedEvent())
        await self.verifyEventsInStore(store, expectedCount: 1)

        store = try XCTUnwrap(AdEventStore.createDefault(
            persistenceDirectory: container
        ))
        await self.verifyEventsInStore(store, expectedCount: 1)
    }

    // - MARK: store and fetch

    func testFetchWithEmptyStore() async {
        let batch = await self.store.fetch(1)
        expect(batch.events).to(beEmpty())
        expect(batch.consumedLineCount) == 0
    }

    func testFetchingLineWithError() async throws {
        try await self.handler.append(line: "this is not an event")

        let batch = await self.store.fetch(1)
        expect(batch.events).to(beEmpty())
        expect(batch.consumedLineCount) == 1
    }

    func testFetchingOnlyMalformedLines() async throws {
        try await self.handler.append(line: "this is not an event")
        try await self.handler.append(line: "this is not an event either")

        let batch = await self.store.fetch(10)
        expect(batch.events).to(beEmpty())
        expect(batch.consumedLineCount) == 2
    }

    func testStoreOneEvent() async throws {
        let event: StoredAdEvent = .randomDisplayedEvent()
        await self.store.store(event)

        let batch = await self.store.fetch(10)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 1
    }

    func testFetchEventsDoesNotRemoveEvents() async {
        await self.store.store(.randomDisplayedEvent())

        let eventsBeforeFetching = await self.store.fetch(1).events
        let eventsAfterFetching = await self.store.fetch(1).events

        expect(eventsBeforeFetching).toNot(beEmpty())
        expect(eventsAfterFetching).toNot(beEmpty())
    }

    func testStoreMultipleEvents() async throws {
        let event1: StoredAdEvent = .randomDisplayedEvent()
        let event2: StoredAdEvent = .randomDisplayedEvent()

        await self.store.store(event1)
        await self.store.store(event2)

        let events = await self.store.fetch(2).events
        expect(events) == [event1, event2]
    }

    func testFetchOnlySomeEvents() async throws {
        let event: StoredAdEvent = .randomDisplayedEvent()

        await self.store.store(event)
        await self.store.store(.randomDisplayedEvent())
        await self.store.store(.randomDisplayedEvent())

        let events = await self.store.fetch(1).events
        expect(events) == [event]
    }

    func testFetchEventsWithUnrecognizedLines() async throws {
        let event: StoredAdEvent = .randomDisplayedEvent()

        await self.store.store(event)
        try await self.handler.append(line: "not an event")
        await self.store.store(.randomDisplayedEvent())

        let batch = await self.store.fetch(2)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 2
    }

    func testFetchCountsEmptyLines() async throws {
        let event1: StoredAdEvent = .randomDisplayedEvent()
        let event2: StoredAdEvent = .randomDisplayedEvent()

        await self.store.store(event1)
        try await self.handler.append(line: "")
        await self.store.store(event2)

        let batch = await self.store.fetch(2)
        expect(batch.events) == [event1]
        expect(batch.consumedLineCount) == 2

        await self.store.clear(batch.consumedLineCount)

        let remainingEvents = await self.store.fetch(10).events
        expect(remainingEvents) == [event2]
    }

    func testFetchReadsEventWithLineSeparatorsAsOneLine() async throws {
        let event: StoredAdEvent = .randomDisplayedEvent(placement: "home\u{2028}screen\u{0085}")
        await self.store.store(event)

        let batch = await self.store.fetch(10)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 1
    }

    func testClearAfterFetchingEventWithLineSeparatorKeepsEventStoredAfterFetch() async throws {
        let event: StoredAdEvent = .randomDisplayedEvent(placement: "home\u{2028}screen")
        let nextEvent: StoredAdEvent = .randomDisplayedEvent()
        await self.store.store(event)

        let batch = await self.store.fetch(10)
        await self.store.store(nextEvent)
        await self.store.clear(batch.consumedLineCount)

        let remainingEvents = await self.store.fetch(10).events
        expect(remainingEvents) == [nextEvent]
    }

    // - MARK: clear events

    func testClearEmptyStore() async {
        await self.store.clear(1)

        let events = await self.store.fetch(1).events
        expect(events).to(beEmpty())
    }

    func testClearSingleEvent() async {
        let event: StoredAdEvent = .randomDisplayedEvent()

        await self.store.store(event)
        await self.store.clear(1)

        let events = await self.store.fetch(1).events
        expect(events).to(beEmpty())
    }

    func testClearOnlyOneEvent() async throws {
        let storedEvents: [StoredAdEvent] = [
            .randomDisplayedEvent(),
            .randomDisplayedEvent(),
            .randomDisplayedEvent()
        ]

        for event in storedEvents {
            await self.store.store(event)
        }

        await self.store.clear(1)

        let events = await self.store.fetch(storedEvents.count).events
        expect(events) == Array(storedEvents.dropFirst())
    }

    func testClearPreservesUnsentEventsWhenUTF8SpansReadChunks() async throws {
        let container = Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: container) }

        let handler = try FileHandler(container.appendingPathComponent("ad_event_store"))
        let store = AdEventStore(handler: handler)
        let date = Date(timeIntervalSince1970: 1_780_000_000)
        let sessionID = UUID()
        let batchSize = EventsManager.defaultEventBatchSize
        let events = try (0..<(batchSize + 2)).map { _ in
            let event = AdEvent.displayed(
                .init(date: date, captureMethod: .manual),
                .init(networkName: "GADMAdapterGoogleAdMobAds",
                      mediatorName: .adMob,
                      adFormat: .rewarded,
                      placement: "ホーム画面の動画広告から毎日のログインボーナスを受け取る",
                      adUnitId: "ca-app-pub-1234567890123456/1234567890",
                      impressionId: UUID().uuidString)
            )
            return try XCTUnwrap(StoredAdEvent(event: event, userID: "user-123", appSessionID: sessionID))
        }

        for event in events {
            await store.store(event)
        }

        let bytes = try await handler.readFile()
        let chunkSize = 4 * 1024
        // The localized placement spans the first read boundary regardless of JSON key order.
        let boundaryByte = try XCTUnwrap(bytes.dropFirst(chunkSize).first)
        XCTAssertEqual(boundaryByte & 0b1100_0000, 0b1000_0000, "Expected a UTF-8 continuation byte")

        let sentBatch = await store.fetch(batchSize)
        XCTAssertEqual(sentBatch.events, Array(events.prefix(batchSize)))

        await store.clear(sentBatch.consumedLineCount)

        let remainingEvents = await store.fetch(events.count).events
        XCTAssertEqual(remainingEvents, Array(events.dropFirst(batchSize)))
    }

    func testClearAllEvents() async {
        let count = 3

        for _ in 0..<count {
            await self.store.store(.randomDisplayedEvent())
        }

        await self.store.clear(count)

        let events = await self.store.fetch(count).events
        expect(events).to(beEmpty())
    }

    func testRemovingFirstLinesFailingClearsEntireFile() async {
        struct FakeError: Error {}

        await self.handler.setRemoveFirstLineError(FakeError())

        for _ in 0..<3 {
            await self.store.store(.randomDisplayedEvent())
        }

        await self.store.clear(1)

        let events = await self.store.fetch(3).events
        expect(events).to(beEmpty())

        expect(self.logger.messages).to(containElementSatisfying {
            $0.level == .error
        })
    }

    func testSizeLimitTriggersCleanup() async throws {
        let firstEvent: StoredAdEvent = .randomDisplayedEvent()
        await self.store.store(firstEvent)

        let events = await self.store.fetch(1).events
        expect(events) == [firstEvent]

        // Mock file size to exceed size limit to test cleanup behavior
        await self.handler.setMockedFileSizeInKB(2049)

        // Store another event, which should trigger cleanup of old events
        let secondEvent: StoredAdEvent = .randomDisplayedEvent()
        await self.store.store(secondEvent)

        // After cleanup, only the new event should remain
        let remainingEvents = await self.store.fetch(2).events
        expect(remainingEvents) == [secondEvent]

        // Verify cleanup was logged
        expect(self.logger.messages).to(containElementSatisfying {
            $0.level == .warn || $0.level == .info
        })
    }

}

// MARK: - Extensions

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension AdEventStoreTests {

    static func temporaryFolder() -> URL {
        return FileManager.default
            .temporaryDirectory
            .appendingPathComponent("ad_event_store_tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func verifyEventsInStore(
        _ store: AdEventStore,
        expectedCount: Int,
        file: FileString = #file,
        line: UInt = #line
    ) async {
        let events = await store.fetch(100).events

        expect(
            file: file,
            line: line,
            events
        ).to(haveCount(expectedCount))
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension AdEvent.CreationData {

    static func random() -> Self {
        return .init(
            id: .init(),
            date: .now.removingMilliseconds,
            captureMethod: .manual
        )
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension AdDisplayed {

    static func random() -> Self {
        return .random(placement: "home_screen")
    }

    static func random(placement: String) -> Self {
        return .init(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .banner,
            placement: placement,
            adUnitId: "ca-app-pub-\(UUID().uuidString)",
            impressionId: "impression-\(UUID().uuidString)"
        )
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension AdEvent {

    static func randomDisplayedEvent() -> Self {
        return .displayed(.random(), .random())
    }

    static func randomDisplayedEvent(placement: String) -> Self {
        return .displayed(.random(), .random(placement: placement))
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension StoredAdEvent {

    static func randomDisplayedEvent() -> Self {
        let event = AdEvent.randomDisplayedEvent()
        return .init(event: event,
                     userID: UUID().uuidString,
                     appSessionID: UUID())!
    }

    static func randomDisplayedEvent(placement: String) -> Self {
        return .init(event: AdEvent.randomDisplayedEvent(placement: placement),
                     userID: UUID().uuidString,
                     appSessionID: UUID())!
    }

}
