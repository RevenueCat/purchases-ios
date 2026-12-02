//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  AdTracker.swift
//
//  Created by RevenueCat on 1/15/25.

import Foundation

// Ad tracking APIs are intentionally Swift-only.
/**
 Tracks ad-related events to RevenueCat.

 Use this class to report ad impressions, clicks, and revenue to RevenueCat alongside your subscription data.
 This enables comprehensive LTV tracking across subscriptions and ad monetization.

 ## Usage

 Access the ad tracker through the `Purchases` singleton:

 ```swift
 let adTracker = Purchases.shared.adTracker
 ```

 ## Example

 ```swift
 // Track an ad impression
 await Purchases.shared.adTracker.trackAdDisplayed(.init(
     networkName: "AdMob",
     mediatorName: .appLovin,
     placement: "home_screen",
     adUnitId: "ca-app-pub-123",
     impressionId: "impression-456"
 ))

 // Track ad revenue
 await Purchases.shared.adTracker.trackAdRevenue(.init(
     networkName: "AdMob",
     mediatorName: .appLovin,
     placement: "home_screen",
     adUnitId: "ca-app-pub-123",
     impressionId: "impression-456",
     revenueMicros: 1500000,  // $1.50
     currency: "USD",
     precision: .exact
 ))
 ```
 */
@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
public final class AdTracker: NSObject {

    private let eventsManager: EventsManagerType?
    private let enabled: Atomic<Bool>
    private let clock: ClockType
    private let operationDispatcher: OperationDispatcher

    init(
        eventsManager: EventsManagerType?,
        enabled: Bool,
        clock: ClockType = Clock.default,
        operationDispatcher: OperationDispatcher = .default
    ) {
        self.eventsManager = eventsManager
        self.enabled = .init(enabled)
        self.clock = clock
        self.operationDispatcher = operationDispatcher
        super.init()
    }

    /// Whether recording new RevenueCat ad events is enabled for this SDK instance.
    ///
    /// Events tracked while disabled are ignored. Events recorded before disabling are still sent.
    ///
    /// This setting persists across login and logout, but not app launches.
    /// Set the initial value at configure time with ``Configuration/Builder/with(adTrackingEnabled:)``.
    /// Purchases and ad presentation are unaffected.
    public var isEnabled: Bool {
        get { self.enabled.value }
        set { self.enabled.value = newValue }
    }

    /**
     Tracks when an ad fails to load.

     Call this method from your ad SDK's failure callback to report load failures to RevenueCat.
     Include the optional `mediatorErrorCode` if provided by the mediation SDK to aid debugging.

     - Parameter data: The failed to load ad event data, including optional `mediatorErrorCode`

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdFailedToLoad(.init(
         mediatorName: .appLovin,
         adFormat: .banner,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         mediatorErrorCode: 3
     ))
     ```
     */
    public func trackAdFailedToLoad(_ data: AdFailedToLoad) {
        self.trackAdFailedToLoad(data, captureMethod: .manual)
    }

    /// Adapter entry point that stamps the event's `capture_method`.
    @_spi(Internal) public func trackAdFailedToLoad(_ data: AdFailedToLoad, captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.failedToLoad(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when the app prompts the user to watch a rewarded ad.

     Call this method when your UI presents a rewarded ad prompt, such as a "Watch an ad to earn coins" button.
     This event is rewarded-only and manual-only: official RevenueCat adapters never emit it,
     because only the app knows when the prompt is presented.

     - Parameter data: The rewarded ad prompt shown event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackRewardedAdPromptShown(.init(
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123"
     ))
     ```
     */
    public func trackRewardedAdPromptShown(_ data: AdRewardPromptShown) {
        self.track(AdEvent.rewardedAdPromptShown(.init(date: self.clock.now, captureMethod: .manual), data))
    }

    /**
     Tracks when the user accepts a rewarded ad prompt.

     Call this method when the user accepts a rewarded ad prompt, such as tapping a "Watch an ad to earn coins" button.
     This event is rewarded-only and manual-only: official RevenueCat adapters never emit it,
     because only the app knows when the prompt is accepted.

     - Parameter data: The rewarded ad prompt accepted event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackRewardedAdPromptAccepted(.init(
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123"
     ))
     ```
     */
    public func trackRewardedAdPromptAccepted(_ data: AdRewardPromptAccepted) {
        self.track(AdEvent.rewardedAdPromptAccepted(.init(date: self.clock.now, captureMethod: .manual), data))
    }

    /**
     Tracks when an ad successfully loads.

     Call this method from your ad SDK's load callback to report successful ad loads to RevenueCat.
     Tracking load events helps correlate mediation performance with revenue and impressions.

     - Parameter data: The loaded ad event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdLoaded(.init(
         networkName: "AdMob",
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         impressionId: "impression-456"
     ))
     ```
     */
    public func trackAdLoaded(_ data: AdLoaded) {
        self.trackAdLoaded(data, captureMethod: .manual)
    }

    /// Adapter entry point that stamps the event's `capture_method`.
    @_spi(Internal) public func trackAdLoaded(_ data: AdLoaded, captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.loaded(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when an ad impression is displayed.

     Call this method from your ad SDK's impression callback to report ad displays to RevenueCat.
     This enables RevenueCat to track ad impressions alongside your subscription revenue.

     - Parameter data: The displayed ad event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdDisplayed(.init(
         networkName: "AdMob",
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         impressionId: "impression-456"
     ))
     ```
     */
    public func trackAdDisplayed(_ data: AdDisplayed) {
        self.trackAdDisplayed(data, captureMethod: .manual)
    }

    /// Adapter entry point that stamps the event's `capture_method`.
    @_spi(Internal) public func trackAdDisplayed(_ data: AdDisplayed, captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.displayed(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when an ad is opened or clicked.

     Call this method from your ad SDK's click callback to report ad interactions to RevenueCat.

     - Parameter data: The opened/clicked ad event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdOpened(.init(
         networkName: "AdMob",
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         impressionId: "impression-456"
     ))
     ```
     */
    public func trackAdOpened(_ data: AdOpened) {
        self.trackAdOpened(data, captureMethod: .manual)
    }

    /// Adapter entry point that stamps the event's `capture_method`.
    @_spi(Internal) public func trackAdOpened(_ data: AdOpened, captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.opened(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks ad revenue from an impression.

     Call this method from your ad SDK's revenue callback to report ad revenue to RevenueCat.
     This enables comprehensive LTV tracking across subscriptions and ad monetization.

     - Parameter data: The ad revenue data including amount, currency, and precision

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdRevenue(.init(
         networkName: "AdMob",
         mediatorName: .appLovin,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         impressionId: "impression-456",
         revenueMicros: 1500000,  // $1.50
         currency: "USD",
         precision: .exact
     ))
     ```
     */
    public func trackAdRevenue(_ data: AdRevenue) {
        self.trackAdRevenue(data, captureMethod: .manual)
    }

    /// Adapter entry point that stamps the event's `capture_method`.
    @_spi(Internal) public func trackAdRevenue(_ data: AdRevenue, captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.revenue(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when an ad SDK reports that the user earned a reward.

     Use this method for manual rewarded ad integrations that don't use RevenueCat reward verification.
     If you use RevenueCat reward verification, the SDK tracks this event automatically when
     ``Purchases/pollRewardVerification(clientTransactionID:trackingMetadata:)`` starts.

     - Parameter data: The earned reward event data

     ## Example:
     ```swift
     Purchases.shared.adTracker.trackAdRewardEarnedUnverified(.init(
         networkName: "AdMob",
         mediatorName: .adMob,
         adFormat: .rewarded,
         placement: "home_screen",
         adUnitId: "ca-app-pub-123",
         impressionId: "impression-456"
     ))
     ```
     */
    public func trackAdRewardEarnedUnverified(_ data: AdRewardEarnedUnverified) {
        self.trackAdRewardEarnedUnverified(data, captureMethod: .manual)
    }

    /**
     Tracks when the ad SDK reports a user-earned reward, before server-side verification has completed.

     - Parameter data: The earned (unverified) reward event data
     */
    @_spi(Internal) public func trackAdRewardEarnedUnverified(_ data: AdRewardEarnedUnverified,
                                                              captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.rewardEarnedUnverified(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when server-side verification confirms the reward delivered by the ad SDK.

     - Parameter data: The verified reward event data
     */
    @_spi(Internal) public func trackAdRewardVerified(_ data: AdRewardVerified,
                                                      captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.rewardVerified(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks when server-side reward verification terminally fails.

     - Parameter data: The failed-to-verify reward event data
     */
    @_spi(Internal) public func trackAdRewardFailedToVerify(_ data: AdRewardFailedToVerify,
                                                            captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.rewardFailedToVerify(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

    /**
     Tracks a single reward grant resulting from successful server-side verification.

     - Parameter data: The reward-granted event data
     */
    @_spi(Internal) public func trackAdRewardGranted(_ data: AdRewardGranted,
                                                     captureMethod: AdEventCaptureMethod) {
        self.track(AdEvent.rewardGranted(.init(date: self.clock.now, captureMethod: captureMethod), data))
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension AdTracker {

    func track(_ event: AdEvent) {
        guard self.isEnabled else {
            Logger.verbose(EventsManagerStrings.ad_event_recording_disabled)
            return
        }
        guard let eventsManager = self.eventsManager else {
            Logger.warn(EventsManagerStrings.ad_event_tracking_disabled)
            return
        }
        self.operationDispatcher.dispatchOnWorkerThread(priority: Task.currentPriority) {
            await eventsManager.track(adEvent: event)
        }
    }

}
