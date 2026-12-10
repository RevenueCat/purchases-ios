//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesRewardVerificationTests.swift
//
//  Created by RevenueCat on 4/21/26.
//

import Nimble
import XCTest

@_spi(Internal) @testable import RevenueCat

@MainActor
final class PurchasesRewardVerificationTests: BasePurchasesTests {

    private var mockAdsAPI: MockAdsAPI {
        get throws {
            return try XCTUnwrap(self.backend.adsAPI as? MockAdsAPI)
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.setupPurchases()
    }

    private func fetchRewardVerificationStatus(
        clientTransactionID: String,
        adUnitID: String?
    ) async throws -> RewardVerificationPollStatus {
        try await self.purchases.fetchRewardVerificationStatus(
            clientTransactionID: clientTransactionID,
            adUnitID: adUnitID,
            appUserID: self.identityManager.currentAppUserID
        )
    }

    /// Holds ad-event blocks so the test runs them in order with `invokeAllDispatchedAsyncWorkerThreadBlocks()`.
    /// Running them inline blocks a Swift concurrency thread, which deadlocks with a single-threaded
    /// cooperative pool (iOS 15/16 simulators).
    private func holdAdEventDispatches() {
        self.mockOperationDispatcher.shouldInvokeDispatchOnWorkerThreadBlock = false
    }

    private func pollRewardVerification(
        clientTransactionID: String,
        trackingMetadata: RewardedAdTrackingMetadata? = nil,
        poller: RewardVerification.Poller
    ) async -> RewardVerificationResult {
        await self.purchases.pollRewardVerification(
            clientTransactionID: clientTransactionID,
            trackingMetadata: trackingMetadata,
            poller: poller
        )
    }

    func testFetchRewardVerificationStatusMapsUnknownStatusToUnknown() async throws {
        let transactionID = "AABBCCDD-1111-2222-3333-444455556666"
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .unknown, customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(
            clientTransactionID: transactionID,
            adUnitID: nil
        )

        expect(status) == .unknown
        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusCount) == 1
        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusParameters?.appUserID)
            == self.identityManager.currentAppUserID
        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusParameters?.clientTransactionID) == transactionID
        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusParameters?.adUnitID).to(beNil())
    }

    func testFetchRewardVerificationStatusForwardsAdUnitID() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .pending, customerInfo: nil)
        )

        _ = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: "ad-unit")

        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusParameters?.adUnitID) == "ad-unit"
    }

    func testFetchRewardVerificationStatusRequestsGivenAppUserID() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .pending, customerInfo: nil)
        )

        _ = try await self.purchases.fetchRewardVerificationStatus(
            clientTransactionID: "tx-id",
            adUnitID: nil,
            appUserID: "other-user"
        )

        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusParameters?.appUserID) == "other-user"
    }

    func testFetchRewardVerificationStatusMapsVerifiedStatusWithVirtualCurrencyReward() async throws {
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 10))
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .verified(.virtualCurrency(reward)), customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .verified(.virtualCurrency(reward))
    }

    func testFetchRewardVerificationStatusMapsVerifiedStatusWithNoReward() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .verified(.noReward), customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .verified(.noReward)
    }

    func testFetchRewardVerificationStatusMapsVerifiedStatusWithUnsupportedReward() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .verified(.unsupportedReward), customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .verified(.unsupportedReward)
    }

    func testFetchRewardVerificationStatusMapsPendingStatus() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .pending, customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .pending
    }

    func testFetchRewardVerificationStatusMapsFailedStatus() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .failed(.init(reason: nil, message: nil)), customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .failed(reason: nil, message: nil)
    }

    func testFetchRewardVerificationStatusForwardsFailureReasonAndMessage() async throws {
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .failed(.init(
                reason: "no_access",
                message: "AdMob server-side reward verification is not enabled for this app."
            )), customerInfo: nil)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .failed(
            reason: "no_access",
            message: "AdMob server-side reward verification is not enabled for this app."
        )
    }

    func testFetchRewardVerificationStatusForwardsCustomerInfo() async throws {
        let reward = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let customerInfo = try Self.makeCustomerInfoWithEntitlement("pro")
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .verified(.entitlement(reward)), customerInfo: customerInfo)
        )

        let status = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)

        expect(status) == .verified(reward: .entitlement(reward), moreRewards: [], customerInfo: customerInfo)
    }

    func testFetchRewardVerificationStatusForwardsBackendError() async throws {
        let backendError: BackendError = .networkError(.offlineConnection())
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .failure(backendError)

        do {
            _ = try await self.fetchRewardVerificationStatus(clientTransactionID: "tx-id", adUnitID: nil)
            fail("Expected fetchRewardVerificationStatus to throw")
        } catch {
            expect(error).to(matchError(backendError))
        }
    }

}

// MARK: - pollRewardVerification

extension PurchasesRewardVerificationTests {

    private func makeStubPoller(statuses: [RewardVerificationPollStatus]) -> RewardVerification.Poller {
        makePoller(statusPoller: StubStatusPoller(statuses: statuses), sleeper: RecordingSleeper())
    }

    func testPollRewardVerificationReturnsVerifiedWithVirtualCurrencyReward() async throws {
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 3))
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result.verifiedReward) == .virtualCurrency(reward)
    }

    func testPollRewardVerificationReturnsVerifiedWithNoReward() async {
        let poller = self.makeStubPoller(statuses: [.verified(.noReward)])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result) == .verified(.noReward)
    }

    func testPollRewardVerificationReturnsVerifiedWithUnsupportedReward() async {
        let poller = self.makeStubPoller(statuses: [.verified(.unsupportedReward)])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result) == .verified(.unsupportedReward)
    }

    func testPollRewardVerificationReturnsFailed() async {
        let poller = self.makeStubPoller(statuses: [.failed(reason: nil, message: nil)])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result) == .failed
    }

    func testPollRewardVerificationInvalidatesVirtualCurrenciesCacheOnVirtualCurrencyReward() async throws {
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 4))
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 1
    }

    func testPollRewardVerificationDoesNotInvalidateCacheOnNoReward() async {
        let poller = self.makeStubPoller(statuses: [.verified(.noReward)])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 0
    }

    func testPollRewardVerificationDoesNotInvalidateCacheOnUnsupportedReward() async {
        let poller = self.makeStubPoller(statuses: [.verified(.unsupportedReward)])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 0
    }

    func testPollRewardVerificationDoesNotInvalidateCacheOnFailed() async {
        let poller = self.makeStubPoller(statuses: [.failed(reason: nil, message: nil)])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 0
    }

    func testPollRewardVerificationDoesNotFetchCustomerInfoOnEntitlementRewardWithoutCustomerInfo() async throws {
        let reward = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let before = self.backend.getCustomerInfoCallCount
        let poller = self.makeStubPoller(statuses: [.verified(.entitlement(reward))])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result.verifiedReward) == .entitlement(reward)
        expect(self.backend.getCustomerInfoCallCount) == before
        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 0
    }

    func testPollRewardVerificationCachesEmbeddedCustomerInfoOnEntitlementRewardWithoutFetching() async throws {
        let reward = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let customerInfo = try Self.makeCustomerInfoWithEntitlement("pro")
        let before = self.backend.getCustomerInfoCallCount
        let poller = self.makeStubPoller(statuses: [
            .verified(reward: .entitlement(reward), moreRewards: [], customerInfo: customerInfo)
        ])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result.verifiedReward) == .entitlement(reward)
        expect(self.backend.getCustomerInfoCallCount) == before
        expect(try self.customerInfoManager.cachedCustomerInfo(appUserID: self.identityManager.currentAppUserID))
            == customerInfo
        await expect(self.purchasesDelegate.customerInfo).toEventually(equal(customerInfo))
        expect(self.purchasesDelegate.customerInfo?.entitlements["pro"]).toNot(beNil())
    }

    func testPollRewardVerificationMultiGrantCachesEmbeddedCustomerInfoWithoutFetching() async throws {
        let virtualCurrency = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 5))
        let entitlement = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let customerInfo = try Self.makeCustomerInfoWithEntitlement("pro")
        let before = self.backend.getCustomerInfoCallCount
        let poller = self.makeStubPoller(statuses: [
            .verified(reward: .virtualCurrency(virtualCurrency),
                      moreRewards: [.entitlement(entitlement)],
                      customerInfo: customerInfo)
        ])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(result.moreRewards) == [.entitlement(entitlement)]
        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 1
        expect(self.backend.getCustomerInfoCallCount) == before
        await expect(self.purchasesDelegate.customerInfo).toEventually(equal(customerInfo))
    }

    private static func makeCustomerInfoWithEntitlement(_ identifier: String) throws -> CustomerInfo {
        return try CustomerInfo(data: [
            "request_date": "2026-05-16T12:00:00Z",
            "subscriber": [
                "first_seen": "2026-05-16T12:00:00Z",
                "original_app_user_id": BasePurchasesTests.appUserID,
                "other_purchases": [:] as [String: Any],
                "subscriptions": [
                    "rc_ad_\(identifier)": [
                        "purchase_date": "2026-05-16T12:00:00Z",
                        "expires_date": "2026-06-16T12:00:00Z",
                        "period_type": "normal",
                        "store": "promotional"
                    ]
                ],
                "entitlements": [
                    identifier: [
                        "product_identifier": "rc_ad_\(identifier)",
                        "purchase_date": "2026-05-16T12:00:00Z",
                        "expires_date": "2026-06-16T12:00:00Z"
                    ]
                ]
            ] as [String: Any]
        ])
    }

    func testPollRewardVerificationDoesNotFetchCustomerInfoOnVirtualCurrencyReward() async throws {
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 4))
        let before = self.backend.getCustomerInfoCallCount
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.backend.getCustomerInfoCallCount) == before
    }

    func testPollRewardVerificationMultiGrantInvalidatesVCCacheWithoutFetchingCustomerInfo() async throws {
        let virtualCurrency = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 5))
        let entitlement = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let before = self.backend.getCustomerInfoCallCount
        let poller = self.makeStubPoller(statuses: [
            .verified(reward: .virtualCurrency(virtualCurrency),
                      moreRewards: [.entitlement(entitlement)],
                      customerInfo: nil)
        ])

        let result = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 1
        expect(self.backend.getCustomerInfoCallCount) == before
        expect(result.verifiedReward) == .virtualCurrency(virtualCurrency)
        expect(result.moreRewards) == [.entitlement(entitlement)]
    }

    func testPollRewardVerificationCachesEmbeddedCustomerInfoUnderUserPolledFor() async throws {
        let reward = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let customerInfo = try Self.makeCustomerInfoWithEntitlement("pro")
        let originalAppUserID = self.identityManager.currentAppUserID
        let newAppUserID = "other-user"
        let identityManager = try XCTUnwrap(self.identityManager)
        let statusPoller = UserSwitchingStatusPoller(statuses: [
            .pending,
            .verified(reward: .entitlement(reward), moreRewards: [], customerInfo: customerInfo)
        ]) { identityManager.mockAppUserID = newAppUserID }
        let poller = makePoller(statusPoller: statusPoller, sleeper: RecordingSleeper())

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        expect(statusPoller.receivedAppUserIDs) == [originalAppUserID, originalAppUserID]
        expect(try self.customerInfoManager.cachedCustomerInfo(appUserID: originalAppUserID)) == customerInfo
        expect(try self.customerInfoManager.cachedCustomerInfo(appUserID: newAppUserID)).to(beNil())
        await expect(self.purchasesDelegate.customerInfo).toNever(equal(customerInfo), until: .milliseconds(200))
    }

}

private final class UserSwitchingStatusPoller: RewardVerificationStatusPolling, @unchecked Sendable {

    private var statuses: [RewardVerificationPollStatus]
    private let onPoll: () -> Void
    private(set) var receivedAppUserIDs: [String] = []

    init(statuses: [RewardVerificationPollStatus], onPoll: @escaping () -> Void) {
        self.statuses = statuses
        self.onPoll = onPoll
    }

    func pollStatus(clientTransactionID: String, appUserID: String) async throws -> RewardVerificationPollStatus {
        self.receivedAppUserIDs.append(appUserID)
        self.onPoll()
        return self.statuses.removeFirst()
    }

}

// MARK: - pollRewardVerification tracking

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension PurchasesRewardVerificationTests {

    private func makeTrackingMetadata() -> RewardedAdTrackingMetadata {
        .init(
            networkName: "AdMob",
            mediatorName: .adMob,
            adFormat: .rewarded,
            placement: "home_screen",
            adUnitId: "ca-app-pub-123",
            impressionId: "impression-123"
        )
    }

    func testPublicRewardVerificationContinuesWithoutAnalyticsWhileAdTrackingIsDisabled() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 3))
        try self.mockAdsAPI.stubbedGetRewardVerificationStatusResult = .success(
            .init(status: .verified(.virtualCurrency(reward)), customerInfo: nil)
        )
        self.purchases.adTracker.isEnabled = false

        let result = await self.purchases.pollRewardVerification(
            clientTransactionID: "tx-disabled-tracking",
            trackingMetadata: self.makeTrackingMetadata()
        )

        expect(result.verifiedReward) == .virtualCurrency(reward)
        expect(try self.mockAdsAPI.invokedGetRewardVerificationStatusCount) == 1
        expect(self.mockVirtualCurrencyManager.invalidateVirtualCurrenciesCacheCallCount) == 1
        await expect { try await self.mockEventsManager.trackedAdEvents.count }
            .toNever(beGreaterThan(0), until: .milliseconds(100))
    }

    func testPollRewardVerificationWithNilTrackingMetadataTracksNothing() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 3))
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        _ = await self.pollRewardVerification(clientTransactionID: "tx-1", poller: poller)

        await expect { try await self.mockEventsManager.trackedAdEvents }.toEventually(beEmpty())
    }

    func testPollRewardVerificationTracksEarnedUnverifiedEvent() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 3))
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        _ = await self.pollRewardVerification(
            clientTransactionID: "tx-1",
            trackingMetadata: self.makeTrackingMetadata(),
            poller: poller
        )

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(3))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents // earned, verified, granted
        guard case let .rewardEarnedUnverified(_, eventData) = trackedEvents.first else {
            return fail("Expected AdEvent.rewardEarnedUnverified but got \(String(describing: trackedEvents.first))")
        }
        expect(eventData.networkName) == "AdMob"
        expect(eventData.mediatorName) == .adMob
        expect(eventData.adFormat) == .rewarded
        expect(eventData.placement) == "home_screen"
        expect(eventData.adUnitId) == "ca-app-pub-123"
        expect(eventData.impressionId) == "impression-123"
        expect(eventData.rewardVerificationEnabled) == true
    }

    func testPollRewardVerificationTracksVerifiedAndGrantedEventsOnVirtualCurrencyReward() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let reward = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 3))
        let poller = self.makeStubPoller(statuses: [.verified(.virtualCurrency(reward))])

        _ = await self.pollRewardVerification(
            clientTransactionID: "tx-1",
            trackingMetadata: self.makeTrackingMetadata(),
            poller: poller
        )

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(3))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents // earned, verified, granted
        guard case .rewardVerified = trackedEvents[1] else {
            return fail("Expected AdEvent.rewardVerified but got \(trackedEvents[1])")
        }

        guard case let .rewardGranted(_, grantedData) = trackedEvents[2] else {
            return fail("Expected AdEvent.rewardGranted but got \(trackedEvents[2])")
        }
        expect(grantedData.reward.virtualCurrency?.code) == "coins"
    }

    func testPollRewardVerificationDoesNotTrackGrantedEventOnNoReward() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let poller = self.makeStubPoller(statuses: [.verified(.noReward)])

        _ = await self.pollRewardVerification(
            clientTransactionID: "tx-1",
            trackingMetadata: self.makeTrackingMetadata(),
            poller: poller
        )

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(2))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents // earned, verified — no granted
        expect(trackedEvents.contains { if case .rewardGranted = $0 { return true }; return false }) == false
    }

    func testPollRewardVerificationTracksOneGrantedEventPerRewardOnMultiGrant() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let virtualCurrency = try XCTUnwrap(VirtualCurrencyReward(code: "coins", amount: 5))
        let entitlement = try XCTUnwrap(EntitlementReward(identifier: "pro", expiresAt: Date()))
        let poller = self.makeStubPoller(statuses: [
            .verified(reward: .virtualCurrency(virtualCurrency),
                      moreRewards: [.entitlement(entitlement)],
                      customerInfo: nil)
        ])

        _ = await self.pollRewardVerification(
            clientTransactionID: "tx-1",
            trackingMetadata: self.makeTrackingMetadata(),
            poller: poller
        )

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(4))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents
        let grantedEvents = trackedEvents.compactMap { event -> AdRewardGranted? in
            guard case let .rewardGranted(_, data) = event else { return nil }
            return data
        }
        expect(grantedEvents.count) == 2
        let grantedRewards = grantedEvents.map(\.reward)
        expect(grantedRewards).to(contain(.virtualCurrency(virtualCurrency)))
        expect(grantedRewards).to(contain(.entitlement(entitlement)))
    }

    func testPollRewardVerificationTracksFailedToVerifyEvent() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let poller = self.makeStubPoller(statuses: [.failed(reason: "no_reward_rule", message: "nope")])

        _ = await self.pollRewardVerification(
            clientTransactionID: "tx-1",
            trackingMetadata: self.makeTrackingMetadata(),
            poller: poller
        )

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(2))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents // earned, failed-to-verify
        guard case let .rewardFailedToVerify(_, failedData) = trackedEvents[1] else {
            return fail("Expected AdEvent.rewardFailedToVerify but got \(trackedEvents[1])")
        }
        expect(failedData.failureReason) == .backendError(reason: "no_reward_rule")
    }

    func testPollRewardVerificationTracksCancellation() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        self.holdAdEventDispatches()
        let poller = self.makeStubPoller(statuses: [.pending, .verified(.noReward)])

        let task = Task {
            await self.pollRewardVerification(
                clientTransactionID: "tx-1",
                trackingMetadata: self.makeTrackingMetadata(),
                poller: poller
            )
        }
        task.cancel()
        _ = await task.value

        await self.mockOperationDispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()
        await expect { try await self.mockEventsManager.trackedAdEvents }.to(haveCount(2))

        let trackedEvents = try await self.mockEventsManager.trackedAdEvents // earned, failed-to-verify
        guard case let .rewardFailedToVerify(_, failedData) = trackedEvents[1] else {
            return fail("Expected AdEvent.rewardFailedToVerify but got \(trackedEvents[1])")
        }
        expect(failedData.failureReason) == .cancelled
    }

}

// MARK: - generateRewardVerificationToken

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
extension PurchasesRewardVerificationTests {

    func testGenerateRewardVerificationTokenReturnsValidUUID() {
        let token = self.purchases.generateRewardVerificationToken(impressionId: "imp-1")
        expect(UUID(uuidString: token.clientTransactionID)).toNot(beNil())
    }

    func testGenerateRewardVerificationTokenCustomDataContainsExpectedFields() throws {
        let impressionId = "imp-123"
        let token = self.purchases.generateRewardVerificationToken(impressionId: impressionId)

        let data = try XCTUnwrap(token.customData.data(using: .utf8))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        expect(json["impression_id"] as? String) == impressionId
        expect(json["client_transaction_id"] as? String) == token.clientTransactionID
        expect((json["api_key"] as? String)?.isEmpty) == false
    }

    func testGenerateRewardVerificationTokenMatchesAdEventEnvironment() throws {
        struct TokenCustomData: Decodable {

            let impressionId: String
            let isSandbox: Bool
            let isDebug: Bool

        }

        let sessions: [(name: String, isSandbox: Bool, isDebug: Bool, usesTestStore: Bool)] = [
            ("Production", false, false, false),
            ("Debug", false, true, false),
            ("Sandbox release", true, false, false),
            ("Test Store release", false, false, true)
        ]
        let trackingMetadata = self.makeTrackingMetadata()
        let eventData = AdRewardEarnedUnverified(
            networkName: trackingMetadata.networkName,
            mediatorName: trackingMetadata.mediatorName,
            adFormat: trackingMetadata.adFormat,
            placement: trackingMetadata.placement,
            adUnitId: trackingMetadata.adUnitId,
            impressionId: trackingMetadata.impressionId,
            rewardVerificationEnabled: true
        )
        let event = AdEvent.rewardEarnedUnverified(.init(captureMethod: .iosAdMobAdapter), eventData)
        let storedEvent = try XCTUnwrap(StoredAdEvent(event: event,
                                                      userID: self.identityManager.currentAppUserID,
                                                      appSessionID: UUID()))
        let request = HTTPRequest(method: .post(AdEventsRequest(events: [storedEvent])), path: .postAdEvents)

        for session in sessions {
            let apiKeyValidationResult: Configuration.APIKeyValidationResult = session.usesTestStore
                ? .simulatedStore
                : .validApplePlatform
            self.systemInfo.stubbedIsSandbox = session.isSandbox
            self.systemInfo.stubbedIsDebugBuild = session.isDebug
            self.systemInfo.stubbedApiKeyValidationResult = apiKeyValidationResult

            let token = self.purchases.generateRewardVerificationToken(impressionId: eventData.impressionId)
            let customData = try JSONDecoder.default.decode(TokenCustomData.self, from: Data(token.customData.utf8))

            let headers = request.headers(with: [:],
                                          defaultHeaders: self.httpClient.defaultHeaders,
                                          verificationMode: .disabled,
                                          internalSettings: self.systemInfo.dangerousSettings.internalSettings)

            XCTAssertEqual(customData.impressionId, eventData.impressionId, session.name)
            XCTAssertEqual(customData.isSandbox, session.isSandbox || session.usesTestStore, session.name)
            XCTAssertEqual(customData.isDebug, session.isDebug, session.name)
            XCTAssertEqual(headers["X-Is-Sandbox"], "\(customData.isSandbox)", session.name)
            XCTAssertEqual(headers["X-Is-Debug-Build"], "\(customData.isDebug)", session.name)
        }
    }

    func testGenerateRewardVerificationTokenCustomDataHasSortedKeys() {
        let token = self.purchases.generateRewardVerificationToken(impressionId: "imp-789")
        expect(token.customData.hasPrefix("{\"api_key\":")) == true
    }

    func testGenerateRewardVerificationTokenReturnsCurrentAppUserID() {
        let token = self.purchases.generateRewardVerificationToken(impressionId: "imp-1")
        expect(token.appUserID) == self.identityManager.currentAppUserID
    }

    func testGenerateRewardVerificationTokenGeneratesUniqueTransactionIds() {
        let first = self.purchases.generateRewardVerificationToken(impressionId: "imp-1")
        let second = self.purchases.generateRewardVerificationToken(impressionId: "imp-1")
        expect(first.clientTransactionID) != second.clientTransactionID
    }

}
