//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  EventsManager.swift
//
//  Created by Nacho Soto on 9/6/23.

import Foundation

#if os(iOS) || os(tvOS) || VISION_OS
import UIKit
#endif

/// Listener for receiving tracked feature events.
/// This is an internal debug API for monitoring events tracked by RevenueCatUI.
@_spi(Internal) public protocol EventsListener: AnyObject {
    /// Called when a feature event is tracked.
    /// - Parameter event: A dictionary representation of the tracked event.
    func onEventTracked(_ event: [String: Any])
}

protocol EventsManagerType: AnyObject {

    var eventsListener: EventsListener? { get set }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func track(featureEvent: FeatureEvent, expectedAppUserID: String?) async

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func track(adEvent: AdEvent) async

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func flushAllEventsWithBackgroundTask(batchSize: Int)

    /// - Throws: if posting feature events fails
    /// - Returns: the number of feature events posted
    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func flushFeatureEvents(batchSize: Int) async throws -> Int

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func flushFeatureEventsWithBackgroundTask(batchSize: Int)
}

extension EventsManagerType {

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func track(featureEvent: FeatureEvent) async {
        await self.track(featureEvent: featureEvent, expectedAppUserID: nil)
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
actor EventsManager: EventsManagerType {

    static let defaultEventBatchSize = 50
    static let maxBatchesPerFlush = 10

    private let internalAPI: InternalAPI
    private let userProvider: CurrentUserProvider
    private let store: FeatureEventStoreType
    private var appSessionID: UUID
    private let systemInfo: SystemInfo
    private let _eventsListener = Atomic<EventsListener?>(nil)

    nonisolated var eventsListener: EventsListener? {
        get { self._eventsListener.value }
        set { self._eventsListener.value = newValue }
    }

    private let adEventStore: AdEventStoreType?
    private var adFlushInProgress = false

    private var flushInProgress = false
    private var pendingPriorityFlush = false

    private let priorityFlushRateLimiter: RateLimiter

    init(
        internalAPI: InternalAPI,
        userProvider: CurrentUserProvider,
        store: FeatureEventStoreType,
        systemInfo: SystemInfo,
        appSessionID: UUID = SystemInfo.appSessionID,
        adEventStore: AdEventStoreType? = nil,
        priorityFlushRateLimiter: RateLimiter = .init(maxCalls: 5, period: 60)
    ) {
        self.internalAPI = internalAPI
        self.userProvider = userProvider
        self.store = store
        self.systemInfo = systemInfo
        self.appSessionID = appSessionID
        self.adEventStore = adEventStore
        self.priorityFlushRateLimiter = priorityFlushRateLimiter
    }

    func track(featureEvent: FeatureEvent, expectedAppUserID: String?) async {
        guard featureEvent.shouldStoreEvent else {
            return
        }

        let appUserID = self.userProvider.currentAppUserID
        if let expectedAppUserID, expectedAppUserID != appUserID { return }

        guard let event: StoredFeatureEvent = .init(event: featureEvent,
                                                    userID: appUserID,
                                                    feature: featureEvent.feature,
                                                    appSessionID: self.appSessionID,
                                                    eventDiscriminator: featureEvent.eventDiscriminator) else {
            Logger.error(Strings.paywalls.event_cannot_serialize)
            return
        }
        await self.store.store(event)
        self.eventsListener?.onEventTracked(featureEvent.toMap())

        if featureEvent.isPriorityEvent {
            await self.performPriorityFlush()
        }
    }

    func track(adEvent: AdEvent) async {
        guard let store = self.adEventStore else {
            Logger.warn(EventsManagerStrings.ad_event_tracking_disabled)
            return
        }

        guard let event: StoredAdEvent = .init(event: adEvent,
                                               userID: self.userProvider.currentAppUserID,
                                               appSessionID: self.appSessionID) else {
            Logger.error(EventsManagerStrings.ad_event_cannot_serialize)
            return
        }
        await store.store(event)
    }

    func flushAllEvents(batchSize: Int) async throws -> Int {
        let featureEventsFlushed = try await self.flushFeatureEventsInternal(batchSize: batchSize)

        let adEventsFlushed = try await self.flushAdEvents(count: batchSize)
        return featureEventsFlushed + adEventsFlushed
    }

    func flushFeatureEvents(batchSize: Int) async throws -> Int {
        return try await self.flushFeatureEventsInternal(batchSize: batchSize)
    }

    private static let flushAllEventsBackgroundTaskName = "com.revenuecat.flushAllEvents"
    private static let flushFeatureEventsBackgroundTaskName = "com.revenuecat.flushFeatureEvents"

    nonisolated func flushAllEventsWithBackgroundTask(batchSize: Int) {
        self.withBackgroundTask(name: Self.flushAllEventsBackgroundTaskName) {
            do {
                _ = try await self.flushAllEvents(batchSize: batchSize)
            } catch {
                Logger.error(Strings.paywalls.event_flush_failed(error))
            }
        }
    }

    nonisolated func flushFeatureEventsWithBackgroundTask(batchSize: Int) {
        self.withBackgroundTask(name: Self.flushFeatureEventsBackgroundTaskName) {
            do {
                _ = try await self.flushFeatureEvents(batchSize: batchSize)
            } catch {
                Logger.error(Strings.paywalls.event_flush_failed(error))
            }
        }
    }

}

// MARK: - Private Helpers

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension EventsManager {

    func flushFeatureEventsInternal(batchSize: Int) async throws -> Int {
        guard !self.flushInProgress else {
            Logger.debug(Strings.paywalls.event_flush_already_in_progress)
            return 0
        }
        self.flushInProgress = true

        let result: Int
        do {
            result = try await self.flushFeatureEventBatches(batchSize: batchSize)
        } catch {
            self.flushInProgress = false
            Task { await self.startPendingPriorityFlushIfNeeded() }
            throw error
        }
        self.flushInProgress = false

        Task { await self.startPendingPriorityFlushIfNeeded() }
        return result
    }

    /// Sends feature events in batches, returning the total number of events flushed.
    /// This method does not manage `flushInProgress` — callers are responsible for that.
    private func flushFeatureEventBatches(batchSize: Int) async throws -> Int {
        var totalFlushed = 0

        for _ in 0..<Self.maxBatchesPerFlush {
            let batch = await self.store.fetch(batchSize)

            guard batch.consumedLineCount > 0 else {
                if totalFlushed == 0 {
                    Logger.verbose(Strings.paywalls.event_flush_with_empty_store)
                }
                return totalFlushed
            }

            if !batch.events.isEmpty {
                Logger.verbose(Strings.paywalls.event_flush_starting(count: batch.events.count))

                do {
                    try await self.internalAPI.postFeatureEvents(events: batch.events)
                    Logger.debug(Strings.analytics.flush_events_success)
                } catch {
                    Logger.error(Strings.paywalls.event_sync_failed(error))

                    guard let backendError = error as? BackendError,
                          backendError.successfullySynced else {
                        throw error
                    }
                }
            } else {
                Logger.warn(EventsManagerStrings.feature_event_flush_discarding_malformed_rows(batch.consumedLineCount))
            }

            await self.store.clear(batch.consumedLineCount)
            totalFlushed += batch.events.count
        }

        return totalFlushed
    }

    func performPriorityFlush() async {
        self.pendingPriorityFlush = true

        guard !self.flushInProgress else {
            Logger.debug(EventsManagerStrings.priority_flush_queued)
            return
        }

        Task { await self.startPendingPriorityFlushIfNeeded() }
    }

    /// Starts pending priority flushes if the rate limiter allows.
    /// Manages `flushInProgress` internally so concurrent flushes are rejected.
    func startPendingPriorityFlushIfNeeded() async {
        while self.pendingPriorityFlush {
            guard !self.flushInProgress else { return }
            guard self.priorityFlushRateLimiter.shouldProceed() else {
                self.pendingPriorityFlush = false
                Logger.warn(EventsManagerStrings.priority_flush_rate_limited(
                    maxCalls: self.priorityFlushRateLimiter.maxCalls,
                    period: Int(self.priorityFlushRateLimiter.period)
                ))
                return
            }

            self.pendingPriorityFlush = false
            Logger.debug(EventsManagerStrings.priority_flush_draining)

            self.flushInProgress = true
            defer { self.flushInProgress = false }

            do {
                _ = try await self.flushFeatureEventBatches(batchSize: Self.defaultEventBatchSize)
            } catch {
                Logger.error(Strings.paywalls.event_flush_failed(error))
            }
        }
    }

    func flushAdEvents(count: Int) async throws -> Int {
        guard let store = self.adEventStore else {
            Logger.warn(EventsManagerStrings.ad_event_tracking_disabled)
            return 0
        }

        guard !self.adFlushInProgress else {
            Logger.debug(EventsManagerStrings.ad_event_flush_already_in_progress)
            return 0
        }
        self.adFlushInProgress = true
        defer { self.adFlushInProgress = false }

        let batch = await store.fetch(count)

        guard batch.consumedLineCount > 0 else {
            Logger.verbose(EventsManagerStrings.ad_event_flush_with_empty_store)
            return 0
        }

        guard !batch.events.isEmpty else {
            Logger.warn(EventsManagerStrings.ad_event_flush_discarding_malformed_rows(batch.consumedLineCount))
            await store.clear(batch.consumedLineCount)
            return 0
        }

        Logger.verbose(EventsManagerStrings.ad_event_flush_starting(batch.events.count))

        do {
            try await self.internalAPI.postAdEvents(events: batch.events)

            await store.clear(batch.consumedLineCount)
            Logger.debug(EventsManagerStrings.ad_events_flushed_successfully)

            return batch.events.count
        } catch {
            Logger.error(EventsManagerStrings.ad_event_sync_failed(error))

            if let backendError = error as? BackendError,
               backendError.successfullySynced {
                await store.clear(batch.consumedLineCount)
            }

            throw error
        }
    }

    nonisolated func withBackgroundTask(name: String, do work: @escaping () async -> Void) {
        #if compiler(>=6) && (os(iOS) || os(tvOS) || VISION_OS)
        let endBackgroundTask: (() -> Void)?
        if !self.systemInfo.isAppExtension {
            endBackgroundTask = Self.beginBackgroundTask(named: name)
        } else {
            endBackgroundTask = nil
        }
        #endif

        Task {
            await work()

            #if compiler(>=6) && (os(iOS) || os(tvOS) || VISION_OS)
            endBackgroundTask?()
            #endif
        }
    }
}

// MARK: - Private Helpers

#if compiler(>=6) && (os(iOS) || os(tvOS) || VISION_OS)
@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension EventsManager {

    /// Begins a background task synchronously and returns a closure to end it.
    /// This should be called BEFORE spawning async work to prevent the system from
    /// suspending the app before the task starts executing.
    ///
    /// - Parameter taskName: A name for the background task for debugging purposes.
    /// - Returns: A closure to end the background task, or `nil` if the task couldn't be started.
    static func beginBackgroundTask(named taskName: String) -> (@Sendable () -> Void)? {
        guard let application = SystemInfo.sharedUIApplication else {
            Logger.warn(EventsManagerStrings.background_task_unavailable)
            return nil
        }

        let backgroundTaskID: Atomic<UIBackgroundTaskIdentifier?> = .init(nil)
        backgroundTaskID.value   = application.beginBackgroundTask(withName: taskName) {
            Logger.warn(EventsManagerStrings.background_task_expired(taskName))
            if let taskID = backgroundTaskID.value {
                application.endBackgroundTask(taskID)
                backgroundTaskID.value = .invalid
            }
        }

        if backgroundTaskID.value == .invalid {
            Logger.warn(EventsManagerStrings.background_task_failed(taskName))
            return nil
        }

        Logger.debug(EventsManagerStrings.background_task_started(taskName))
        return {
            if let taskID = backgroundTaskID.value {
                application.endBackgroundTask(taskID)
            }
        }
    }

}
#endif
