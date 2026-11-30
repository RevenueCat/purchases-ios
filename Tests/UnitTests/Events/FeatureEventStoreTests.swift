//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  FeatureEventStoreTests.swift
//
//  Created by Nacho Soto on 9/5/23.

import Foundation
import Nimble
@_spi(Internal) @testable import RevenueCat
import XCTest

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class FeatureEventStoreTests: TestCase {

    private var handler: MockFileHandler!
    private var store: FeatureEventStore!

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
        let store = FeatureEventStore.createDefault(
            persistenceDirectory: Self.uniqueCachesDirectory()
        )
        #else
        let store = FeatureEventStore.createDefault(persistenceDirectory: nil)
        #endif
        expect(store).toNot(beNil())
    }

    func testPersistsEventsAcrossInitialization() async throws {
        let container = Self.temporaryFolder()

        var store = try XCTUnwrap(FeatureEventStore.createDefault(
            persistenceDirectory: container
        ))

        await store.store(.randomImpressionEvent())
        await self.verifyEventsInStore(store, expectedCount: 1)

        store = try XCTUnwrap(FeatureEventStore.createDefault(
            persistenceDirectory: container
        ))
        await self.verifyEventsInStore(store, expectedCount: 1)
    }

    func testCreateDefaultRemovesDocumentsContainer() async throws {
        let applicationSupport = Self.temporaryFolder()
        let documents = Self.temporaryFolder()

        // 1. Initialize store with documents directory:
        var store = try XCTUnwrap(FeatureEventStore.createDefault(persistenceDirectory: documents))

        // 2. Store event
        await store.store(.randomImpressionEvent())
        await self.verifyEventsInStore(store, expectedCount: 1)

        // 3. Initialize store with new directories
        store = try XCTUnwrap(FeatureEventStore.createDefault(
            persistenceDirectory: applicationSupport,
            documentsDirectory: documents
        ))
        await self.verifyEventsInStore(store, expectedCount: 0)

        // 4. Verify events were removed
        store = try XCTUnwrap(FeatureEventStore.createDefault(persistenceDirectory: documents))
        await self.verifyEventsInStore(store, expectedCount: 0)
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
        let event: StoredFeatureEvent = .randomImpressionEvent()
        await self.store.store(event)

        let batch = await self.store.fetch(2)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 1
    }

    func testFetchEventsDoesNotRemoveEvents() async {
        await self.store.store(.randomImpressionEvent())

        let eventsBeforeFetching = await self.store.fetch(1).events
        let eventsAfterFetching = await self.store.fetch(1).events

        expect(eventsBeforeFetching).toNot(beEmpty())
        expect(eventsAfterFetching).toNot(beEmpty())
    }

    func testStoreMultipleEvents() async throws {
        let event1: StoredFeatureEvent = .randomImpressionEvent()
        let event2: StoredFeatureEvent = .randomImpressionEvent()

        await self.store.store(event1)
        await self.store.store(event2)

        let events = await self.store.fetch(2).events
        expect(events) == [event1, event2]
    }

    func testFetchOnlySomeEvents() async throws {
        let event: StoredFeatureEvent = .randomImpressionEvent()

        await self.store.store(event)
        await self.store.store(.randomImpressionEvent())
        await self.store.store(.randomImpressionEvent())

        let events = await self.store.fetch(1).events
        expect(events) == [event]
    }

    func testFetchEventsWithUnrecognizedLines() async throws {
        let event: StoredFeatureEvent = .randomImpressionEvent()

        await self.store.store(event)
        try await self.handler.append(line: "not an event")
        await self.store.store(.randomImpressionEvent())

        let batch = await self.store.fetch(2)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 2
    }

    func testFetchCountsEmptyLines() async throws {
        let event1: StoredFeatureEvent = .randomImpressionEvent()
        let event2: StoredFeatureEvent = .randomImpressionEvent()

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
        let event: StoredFeatureEvent = .randomImpressionEvent(userID: "user\u{2028}id\u{0085}")
        await self.store.store(event)

        let batch = await self.store.fetch(10)
        expect(batch.events) == [event]
        expect(batch.consumedLineCount) == 1
    }

    func testClearAfterFetchingEventWithLineSeparatorKeepsEventStoredAfterFetch() async throws {
        let event: StoredFeatureEvent = .randomImpressionEvent(userID: "user\u{2028}id")
        let nextEvent: StoredFeatureEvent = .randomImpressionEvent()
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
        let event: StoredFeatureEvent = .randomImpressionEvent()

        await self.store.store(event)
        await self.store.clear(1)

        let events = await self.store.fetch(1).events
        expect(events).to(beEmpty())
    }

    func testClearOnlyOneEvent() async throws {
        let storedEvents: [StoredFeatureEvent] = [
            .randomImpressionEvent(),
            .randomImpressionEvent(),
            .randomImpressionEvent()
        ]

        for event in storedEvents {
            await self.store.store(event)
        }

        await self.store.clear(1)

        let events = await self.store.fetch(storedEvents.count).events
        expect(events) == Array(storedEvents.dropFirst())
    }

    func testClearAllEvents() async {
        let count = 3

        for _ in 0..<count {
            await self.store.store(.randomImpressionEvent())
        }

        await self.store.clear(count)

        let events = await self.store.fetch(count).events
        expect(events).to(beEmpty())
    }

    func testRemovingFirstLinesFailingClearsEntireFile() async {
        struct FakeError: Error {}

        await self.handler.setRemoveFirstLineError(FakeError())

        for _ in 0..<3 {
            await self.store.store(.randomImpressionEvent())
        }

        await self.store.clear(1)

        let events = await self.store.fetch(3).events
        expect(events).to(beEmpty())

        expect(self.logger.messages).to(containElementSatisfying {
            $0.level == .error
        })
    }

    func testAppendingLineFailureLogsError() async {
        struct FakeError: Error {}

        await self.handler.setAppendLineError(FakeError())

        await self.store.store(.randomImpressionEvent())

        expect(self.logger.messages).to(containElementSatisfying {
            $0.message.contains("Error storing event: ")
        })
    }

    // - MARK: size limit tests

    func testSizeLimitCausesOldEventsToBeDropped() async {
        // Store 60 events first
        for _ in 0..<60 {
            await self.store.store(.randomImpressionEvent())
        }

        // Mock file size to be over the limit (2048 KB)
        await self.handler.setMockedFileSizeInKB(2100)

        // Store one more event, which should trigger cleanup
        await self.store.store(.randomImpressionEvent())

        // Reset mocked size to reflect actual file size after cleanup
        await self.handler.setMockedFileSizeInKB(nil)

        // Should have cleared 50 events, leaving 11 (60 - 50 + 1)
        let events = await self.store.fetch(100).events
        expect(events).to(haveCount(11))
    }

    func testSizeLimitLogsWarning() async {
        // Mock file size to be over the limit
        await self.handler.setMockedFileSizeInKB(2100)

        // Store an event, which should trigger size check and log warning
        await self.store.store(.randomImpressionEvent())

        expect(self.logger.messages).to(containElementSatisfying {
            $0.level == .warn && $0.message.contains("size limit reached")
        })
    }

    func testNoCleanupWhenBelowSizeLimit() async {
        // Store some events - file will naturally be below 2048 KB limit
        for _ in 0..<10 {
            await self.store.store(.randomImpressionEvent())
        }

        // Store one more event
        await self.store.store(.randomImpressionEvent())

        // Should still have all 11 events (no cleanup occurred)
        let events = await self.store.fetch(100).events
        expect(events).to(haveCount(11))

        // Should not log warning
        expect(self.logger.messages).toNot(containElementSatisfying {
            $0.level == .warn && $0.message.contains("size limit reached")
        })
    }

    func testSizeLimitKeepsLatest11Events() async {
        // Store 60 events and keep track of them
        var allEvents: [StoredFeatureEvent] = []
        for _ in 0..<60 {
            let event = StoredFeatureEvent.randomImpressionEvent()
            allEvents.append(event)
            await self.store.store(event)
        }

        // Mock file size to be over the limit (2048 KB)
        await self.handler.setMockedFileSizeInKB(2100)

        // Store one more event, which should trigger cleanup
        let finalEvent = StoredFeatureEvent.randomImpressionEvent()
        allEvents.append(finalEvent)
        await self.store.store(finalEvent)

        // Reset mocked size to reflect actual file size after cleanup
        await self.handler.setMockedFileSizeInKB(nil)

        // Fetch remaining events
        let remainingEvents = await self.store.fetch(100).events

        // Should have the latest 11 events (last 10 from original 60 + the final event)
        let expectedEvents = Array(allEvents.suffix(11))
        expect(remainingEvents) == expectedEvents
    }

}

// MARK: - Extensions

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension FeatureEventStoreTests {

    static func temporaryFolder() -> URL {
        return FileManager.default
            .temporaryDirectory
            .appendingPathComponent("paywall_event_store_tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    func verifyEventsInStore(
        _ store: FeatureEventStore,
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
extension PaywallEvent.CreationData {

    static func random() -> Self {
        return .init(
            id: .init(),
            date: .now.removingMilliseconds
        )
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension PaywallEvent.Data {

    static func random() -> Self {
        return .init(
            paywallIdentifier: "test_paywall_id",
            offeringIdentifier: "offering",
            paywallRevision: Int.random(in: 0..<100),
            sessionID: .init(),
            displayMode: PaywallViewMode.allCases.randomElement()!,
            localeIdentifier: "es_ES",
            darkMode: Bool.random(),
            source: nil
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension PaywallEvent {

    static func randomImpressionEvent() -> Self {
        return .impression(.random(), .random())
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension StoredFeatureEvent {

    static func randomImpressionEvent() -> Self {
        return .randomImpressionEvent(userID: UUID().uuidString)
    }

    static func randomImpressionEvent(userID: String) -> Self {
        let event = PaywallEvent.randomImpressionEvent()
        return .init(event: event,
                     userID: userID,
                     feature: .paywalls,
                     appSessionID: UUID(),
                     eventDiscriminator: "impression")!
    }

}
