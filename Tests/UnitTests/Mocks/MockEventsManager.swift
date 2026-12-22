//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockEventsManager.swift
//
//  Created by Nacho Soto on 9/6/23.

import Foundation
@_spi(Internal) @testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
actor MockEventsManager: EventsManagerType {

    nonisolated var eventsListener: EventsListener? {
        get { self._eventsListener.value }
        set { self._eventsListener.value = newValue }
    }
    private let _eventsListener = Atomic<EventsListener?>(nil)

    let invokedFlushAllEventsWithBackgroundTask: Atomic<Bool> = .init(false)
    let invokedFlushAllEventsCountWithBackgroundTask: Atomic<Int> = .init(0)

    nonisolated func flushAllEventsWithBackgroundTask(batchSize: Int) {
        invokedFlushAllEventsWithBackgroundTask.value = true
        invokedFlushAllEventsCountWithBackgroundTask.increment()
    }

    let invokedFlushFeatureEventsWithBackgroundTask: Atomic<Bool> = .init(false)
    let invokedFlushFeatureEventsCountWithBackgroundTask: Atomic<Int> = .init(0)

    nonisolated func flushFeatureEventsWithBackgroundTask(batchSize: Int) {
        invokedFlushFeatureEventsWithBackgroundTask.value = true
        invokedFlushFeatureEventsCountWithBackgroundTask.increment()
    }

    var trackedEvents: [FeatureEvent] = []
    var trackedEventPriorities: [TaskPriority] = []

    func track(featureEvent: FeatureEvent, expectedAppUserID: String?) async {
        self.trackedEvents.append(featureEvent)
        self.trackedEventPriorities.append(Task.currentPriority)
    }

    var invokedFlushFeatureEvents = false
    var invokedFlushFeatureEventsCount = 0

    func flushFeatureEvents(batchSize: Int) async throws -> Int {
        self.invokedFlushFeatureEvents = true
        self.invokedFlushFeatureEventsCount += 1
        return 0
    }

    var trackedAdEvents: [AdEvent] = []
    nonisolated let beforeTrackingAdEvent = Atomic<(@Sendable () async -> Void)?>(nil)

    func track(adEvent: AdEvent) async {
        await self.beforeTrackingAdEvent.value?()
        self.trackedAdEvents.append(adEvent)
    }

}
