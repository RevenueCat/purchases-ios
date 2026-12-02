//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesAdEventsTests.swift
//
//  Created by RevenueCat on 1/8/25.

import Foundation
import Nimble
import StoreKit
import XCTest

@_spi(Internal) @testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class PurchasesAdEventsTests: BasePurchasesTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.setupPurchases()
        // Hold ad-event blocks and run them in order with `invokeAllDispatchedAsyncWorkerThreadBlocks()`.
        // Running them inline blocks a Swift concurrency thread, which deadlocks with a single-threaded
        // cooperative pool (iOS 15/16 simulators).
        self.mockOperationDispatcher.shouldInvokeDispatchOnWorkerThreadBlock = false
    }

    func testConcurrentAdTrackerAccessReturnsTheSameInstance() throws {
        let purchases = try XCTUnwrap(self.purchases)
        let trackers: Atomic<[AdTracker]> = .init([])

        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            let tracker = purchases.adTracker
            trackers.modify { $0.append(tracker) }
        }

        let results = trackers.value
        let tracker = try XCTUnwrap(results.first)
        expect(results).to(haveCount(100))
        expect(results.allSatisfy { $0 === tracker }) == true
        expect(purchases.adTracker) === tracker
    }

    func testTrackAdDisplayedCapturesDateBeforeReturning() async throws {
        let callDate = Date(timeIntervalSince1970: 1_000)
        let clock = TestClock(now: callDate)
        let dispatcher = MockOperationDispatcher()
        dispatcher.shouldInvokeDispatchOnWorkerThreadBlock = false
        let tracker = AdTracker(
            eventsManager: try self.mockEventsManager,
            enabled: true,
            clock: clock,
            operationDispatcher: dispatcher
        )
        let data = AdDisplayed.random()

        tracker.trackAdDisplayed(data)
        clock.advance(by: .seconds(60))
        await dispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()

        let events = try await self.mockEventsManager.trackedAdEvents
        expect(events).to(haveCount(1))
        expect(events.first?.creationData.date) == callDate
    }

    func testDisabledTrackerSuppressesManualAdapterAndRewardEventsUntilReenabled() async throws {
        let tracker = self.purchases.adTracker
        expect(tracker.isEnabled) == true
        tracker.isEnabled = false

        tracker.trackAdDisplayed(.random())
        tracker.trackAdDisplayed(.random(), captureMethod: .iosAdMobAdapter)
        tracker.trackRewardedAdPromptShown(.init(mediatorName: .adMob, adUnitId: "rewarded"))
        let verified = AdRewardVerified(networkName: nil,
                                        mediatorName: .adMob,
                                        adFormat: .rewarded,
                                        placement: nil,
                                        adUnitId: "rewarded",
                                        impressionId: "impression")
        tracker.trackAdRewardVerified(verified, captureMethod: .iosAdMobAdapter)

        tracker.isEnabled = true
        expect(tracker.isEnabled) == true
        let newEvent = AdDisplayed.random()
        tracker.trackAdDisplayed(newEvent)
        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))
        let events = try await self.mockEventsManager.trackedAdEvents
        guard case let .displayed(_, data) = events.first else {
            XCTFail("Expected the event recorded after re-enabling")
            return
        }
        expect(data.adUnitId) == newEvent.adUnitId
    }

    func testUnavailableEventsManagerPreservesRequestedRecordingFlag() {
        let tracker = AdTracker(eventsManager: nil, enabled: true)
        expect(tracker.isEnabled) == true

        tracker.isEnabled = false
        expect(tracker.isEnabled) == false

        tracker.trackAdDisplayed(.random())
        self.logger.verifyMessageWasNotLogged(EventsManagerStrings.ad_event_tracking_disabled, level: .warn)

        tracker.isEnabled = true
        expect(tracker.isEnabled) == true

        tracker.trackAdDisplayed(.random())
        self.logger.verifyMessageWasLogged(EventsManagerStrings.ad_event_tracking_disabled, level: .warn)
    }

    func testEventAcceptedBeforeDisablingFinishesRecordingWhileDisabled() async throws {
        self.mockOperationDispatcher.forwardToOriginalDispatchOnWorkerThread = true
        let started = expectation(description: "event entered the pipeline")
        let gate = MockAsyncGate()
        defer { gate.open() }
        try self.mockEventsManager.beforeTrackingAdEvent.value = {
            started.fulfill()
            await gate.wait()
        }
        let tracker = self.purchases.adTracker
        tracker.trackAdDisplayed(.random())
        await fulfillment(of: [started], timeout: 2)

        tracker.isEnabled = false
        gate.open()

        await expect { try await self.mockEventsManager.trackedAdEvents }.toEventually(haveCount(1))
        expect(tracker.isEnabled) == false
    }

    func testNewTrackerDoesNotRememberAnotherTrackersDisabledFlag() throws {
        self.purchases.adTracker.isEnabled = false

        let tracker = AdTracker(eventsManager: try self.mockEventsManager, enabled: true)

        expect(tracker.isEnabled) == true
    }

    func testTrackAdFailedToLoadStoresEvent() async throws {
        let failedData = AdFailedToLoad(
            mediatorName: .appLovin,
            adFormat: .banner,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            mediatorErrorCode: 3
        )

        self.purchases.adTracker.trackAdFailedToLoad(failedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .failedToLoad(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.failedToLoad but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .banner
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.mediatorErrorCode) == 3
    }

    func testTrackRewardedAdPromptShownStoresEvent() async throws {
        let promptShownData = AdRewardPromptShown(
            mediatorName: .appLovin,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123"
        )

        self.purchases.adTracker.trackRewardedAdPromptShown(promptShownData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardedAdPromptShown(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardedAdPromptShown but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
    }

    func testTrackRewardedAdPromptAcceptedStoresEvent() async throws {
        let promptAcceptedData = AdRewardPromptAccepted(
            mediatorName: .appLovin,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123"
        )

        self.purchases.adTracker.trackRewardedAdPromptAccepted(promptAcceptedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardedAdPromptAccepted(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardedAdPromptAccepted but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
    }

    func testTrackAdLoadedStoresEvent() async throws {
        let loadedData = AdLoaded(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .interstitial,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdLoaded(loadedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .loaded(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.loaded but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .interstitial
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
    }

    func testTrackAdDisplayedStoresEvent() async throws {
        let displayedData = AdDisplayed(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdDisplayed(displayedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .displayed(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.displayed but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
    }

    func testTrackAdOpenedStoresEvent() async throws {
        let openedData = AdOpened(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .native,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdOpened(openedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .opened(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.opened but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .native
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
    }

    func testTrackAdRevenueStoresEvent() async throws {
        let revenueData = AdRevenue(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .other,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123",
            revenueMicros: 1500000,
            currency: "USD",
            precision: .exact
        )

        self.purchases.adTracker.trackAdRevenue(revenueData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .revenue(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.revenue but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .appLovin
        expect(eventData.adFormat) == .other
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.revenueMicros) == 1500000
        expect(eventData.currency) == "USD"
        expect(eventData.precision) == .exact
    }

    func testTrackAdRewardEarnedUnverifiedStoresEvent() async throws {
        let data = AdRewardEarnedUnverified(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123",
            rewardVerificationEnabled: true
        )

        self.purchases.adTracker.trackAdRewardEarnedUnverified(data, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardEarnedUnverified(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardEarnedUnverified but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.rewardVerificationEnabled) == true
    }

    func testTrackAdRewardEarnedStoresEventWithoutRewardVerification() async throws {
        let data = AdRewardEarnedUnverified(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdRewardEarnedUnverified(data)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardEarnedUnverified(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardEarnedUnverified but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.rewardVerificationEnabled) == false
        expect(trackedEvents.first?.creationData.captureMethod) == .manual
    }

    func testTrackAdRewardVerifiedStoresEvent() async throws {
        let data = AdRewardVerified(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdRewardVerified(data, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardVerified(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardVerified but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
    }

    func testTrackAdRewardFailedToVerifyStoresEvent() async throws {
        let data = AdRewardFailedToVerify(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123",
            failureReason: .backendError(reason: nil)
        )

        self.purchases.adTracker.trackAdRewardFailedToVerify(data, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardFailedToVerify(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardFailedToVerify but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.failureReason) == .backendError(reason: nil)
    }

    func testTrackAdRewardGrantedStoresEvent() async throws {
        let data = AdRewardGranted(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123",
            reward: .virtualCurrency(code: "GOLD", amount: 100)
        )

        self.purchases.adTracker.trackAdRewardGranted(data, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents

        guard case let .rewardGranted(_, eventData) = trackedEvents.first else {
            fail("Expected AdEvent.rewardGranted but got \(String(describing: trackedEvents.first))")
            return
        }

        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.reward.kindRawValue) == "virtual_currency"
        expect(eventData.reward.virtualCurrency?.code) == "GOLD"
        expect(eventData.reward.virtualCurrency?.amount) == 100
    }

    // MARK: - Capture method

    func testPublicTrackingAPIStampsManualCaptureMethod() async throws {
        let displayedData = AdDisplayed(
            networkName: "AdMob",
            mediatorName: .appLovin,
            adFormat: .rewarded,
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        let promptShownData = AdRewardPromptShown(
            mediatorName: .appLovin,
            adUnitId: "ca-app-pub-123"
        )
        let promptAcceptedData = AdRewardPromptAccepted(
            mediatorName: .appLovin,
            adUnitId: "ca-app-pub-123"
        )

        self.purchases.adTracker.trackAdDisplayed(displayedData)
        self.purchases.adTracker.trackRewardedAdPromptShown(promptShownData)
        self.purchases.adTracker.trackRewardedAdPromptAccepted(promptAcceptedData)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(3))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents
        expect(trackedEvents.map(\.creationData.captureMethod)) == [.manual, .manual, .manual]
    }

    func testAdapterEntryPointStampsIOSAdMobAdapterCaptureMethod() async throws {
        let displayedData = AdDisplayed(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdDisplayed(displayedData, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents
        expect(trackedEvents.first?.creationData.captureMethod) == .iosAdMobAdapter
    }

    func testRewardTrackingStampsIOSAdMobAdapterCaptureMethod() async throws {
        let data = AdRewardVerified(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )

        self.purchases.adTracker.trackAdRewardVerified(data, captureMethod: .iosAdMobAdapter)

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(1))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents
        expect(trackedEvents.first?.creationData.captureMethod) == .iosAdMobAdapter
    }

}
