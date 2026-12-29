//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointsManagerTests.swift
//
//  Created by Rick van der Linden.
//

@_spi(Internal) @testable import RevenueCat
@_spi(Experimental) @_spi(Internal) @testable import RevenueCatUI
import XCTest
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

// swiftlint:disable file_length type_body_length

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointsManagerTests: TestCase {

    #if os(iOS) && !targetEnvironment(macCatalyst)
    func testStandardCheckpointWaitsForSceneAndRunsOncePerForeground() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let notifications = NotificationCenter()
        var now = Date(timeIntervalSince1970: 10_000)
        let launchDate = now
        var lastBackgroundDate: Date?
        var isSceneReady = false
        var hasEnteredBackground = false
        var hits = 0
        let firstCheck = self.expectation(description: "Initial check without a scene")
        let coldLaunch = self.expectation(description: "Cold launch")
        let duplicateActivation = self.expectation(description: "Duplicate activation")
        duplicateActivation.isInverted = true
        let foregroundReturn = self.expectation(description: "Return from background")
        let foregroundWithoutScene = self.expectation(description: "Return before a scene is ready")
        let coordinator = StandardCheckpointCoordinator(
            loadBackgroundDate: { lastBackgroundDate },
            saveBackgroundDate: { lastBackgroundDate = $0 },
            notificationCenter: notifications,
            isInBackground: false,
            isApplicationActive: { true },
            now: { now },
            presentationContext: {
                guard isSceneReady else {
                    if hasEnteredBackground {
                        foregroundWithoutScene.fulfill()
                    } else {
                        firstCheck.fulfill()
                    }
                    return nil
                }
                return PresentationContext(scene: scene)
            },
            onForeground: { foreground, context in
                XCTAssertTrue(context.scene === scene)
                hits += 1
                if hits == 1 {
                    XCTAssertTrue(foreground.startsSession)
                    XCTAssertEqual(foreground.date, launchDate)
                    coldLaunch.fulfill()
                } else if hasEnteredBackground {
                    XCTAssertFalse(foreground.startsSession)
                    XCTAssertEqual(foreground.date, lastBackgroundDate?.addingTimeInterval(1_799))
                    foregroundReturn.fulfill()
                } else {
                    duplicateActivation.fulfill()
                }
            }
        )
        defer { withExtendedLifetime(coordinator) {} }

        await self.fulfillment(of: [firstCheck], timeout: 1)
        XCTAssertEqual(hits, 0)
        now = now.addingTimeInterval(1)
        isSceneReady = true
        notifications.post(name: UIWindow.didBecomeKeyNotification, object: nil)
        await self.fulfillment(of: [coldLaunch], timeout: 1)

        notifications.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        notifications.post(name: UIScene.didActivateNotification, object: nil)
        await self.fulfillment(of: [duplicateActivation], timeout: 0.1)
        XCTAssertEqual(hits, 1)

        hasEnteredBackground = true
        isSceneReady = false
        notifications.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertEqual(lastBackgroundDate, now)
        now = now.addingTimeInterval(1_799)
        notifications.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        await self.fulfillment(of: [foregroundWithoutScene], timeout: 1)

        now = now.addingTimeInterval(60)
        isSceneReady = true
        notifications.post(name: UIWindow.didBecomeKeyNotification, object: nil)
        await self.fulfillment(of: [foregroundReturn], timeout: 1)
        XCTAssertEqual(hits, 2)
    }
    #endif

    func testInvocationEndReleasesListenerBeforeCallingBackAndIsIdempotent() {
        var listener: RecordingCheckpointListener? = .init()
        weak var retainedListener = listener
        var invocation: CheckpointInvocation?
        var endCount = 0
        invocation = CheckpointInvocation(identifier: "onboarding", params: .init(), listener: listener, onEnd: {
            endCount += 1
            XCTAssertNil(retainedListener)
            invocation?.end()
        })
        listener = nil

        XCTAssertNotNil(retainedListener)
        invocation?.end()
        invocation?.end()

        XCTAssertEqual(endCount, 1)
    }

    func testListenerReportsNormalCompletionWithInvocationContext() async throws {
        let listener = RecordingCheckpointListener()
        let info = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
        let manager = CheckpointsManager(
            appUserIDProvider: { "test-user" },
            resolveCheckpoint: { _, _ in .noAction(.noMatch) },
            customerInfoProvider: { info }
        )
        let params = CheckpointCallParams()
        _ = await manager.checkpointForCallback(identifier: "Onboarding", params: params, listener: listener)

        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.noMatch), .completed])
        for event in listener.events {
            XCTAssertEqual(event.context.traceID, params.traceID)
        }
    }

    func testListenerReportsInvalidIdentifierOnce() async {
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in .noAction(.noMatch) })
        let params = CheckpointCallParams(errorPresenter: { _, completion in completion.complete() })
        _ = await manager.checkpointForCallback(identifier: "!", params: params, listener: listener)

        XCTAssertEqual(listener.eventKinds, [.hit, .error])
        for event in listener.events {
            XCTAssertEqual(event.context.traceID, params.traceID)
        }
    }

    func testCancelledResolutionReportsErrorWithoutCompletion() async {
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in throw CancellationError() })
        var presentationCount = 0
        let params = CheckpointCallParams(errorPresenter: { _, completion in
            presentationCount += 1
            completion.complete()
        })
        let result = await manager.checkpointForCallback(identifier: "onboarding", params: params, listener: listener)

        guard case .suppressed = result else { return XCTFail("Expected cancellation to suppress onPassed") }
        XCTAssertEqual(presentationCount, 1)
        XCTAssertEqual(listener.eventKinds, [.hit, .error])
    }

    func testListenersReceiveOriginalContextAndResolutionBeforeCustomerInfo() async {
        let listener = RecordingCheckpointListener()
        var evaluationIdentifier: String?
        let manager = CheckpointsManager(
            appUserIDProvider: { "test-user" },
            resolveCheckpoint: { identifier, _ in
                evaluationIdentifier = identifier
                XCTAssertEqual(listener.eventKinds, [.hit])
                return .noAction(.noMatch)
            },
            customerInfoProvider: {
                XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.noMatch)])
                throw NSError(domain: "test", code: 1)
            }
        )
        manager.addCheckpointListener(listener)
        manager.addCheckpointListener(listener)
        let params = CheckpointCallParams(
            customVariables: ["valid": "value", "invalid-key": "ignored"],
            errorPresenter: { _, completion in completion.complete() }
        )
        _ = await manager.checkpointForCallback(identifier: "Onboarding", params: params, listener: listener)

        XCTAssertEqual(evaluationIdentifier, "onboarding")
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.noMatch), .error])
        for event in listener.events {
            XCTAssertEqual(event.context.identifier, "Onboarding")
            XCTAssertEqual(event.context.traceID, params.traceID)
            XCTAssertEqual(event.context.customVariables, ["valid": "value"])
        }
        manager.removeCheckpointListener(listener)
        _ = await manager.checkpointForCallback(identifier: "!", params: params, listener: listener)
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.noMatch), .error, .hit, .error])
        XCTAssertEqual(listener.events.suffix(2).map { $0.context.identifier }, ["!", "!"])
    }

    func testUnavailableConfigurationEmitsHitWithoutResolution() async {
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in .noAction(.configurationUnavailable) })
        manager.addCheckpointListener(listener)
        let params = CheckpointCallParams(errorPresenter: { _, completion in completion.complete() })

        _ = await manager.checkpointForCallback(identifier: "onboarding", params: params)

        XCTAssertEqual(listener.eventKinds, [.hit, .error])
        manager.removeCheckpointListener(listener)
        _ = await manager.checkpointForCallback(identifier: "onboarding", params: params)
        XCTAssertEqual(listener.eventKinds, [.hit, .error])
    }

    func testRemovalDuringHitAffectsNextEventButLocalListenerStillReceivesIt() async {
        let global = RecordingCheckpointListener()
        let local = RecordingCheckpointListener()
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in .noAction(.unknownCheckpoint) })
        manager.addCheckpointListener(global)
        manager.addCheckpointListener(local)
        global.onHit = {
            manager.removeCheckpointListener(global)
            manager.removeCheckpointListener(local)
        }
        let params = CheckpointCallParams(errorPresenter: { _, completion in completion.complete() })
        _ = await manager.checkpointForCallback(identifier: "onboarding", params: params, listener: local)

        XCTAssertEqual(global.eventKinds, [.hit])
        XCTAssertEqual(local.eventKinds, [.hit, .resolved(.unknownCheckpoint), .completed])
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    func testMatchedAdWithoutPresenterEndsSilentlyThroughCheckpointEntryPoint() async throws {
        let suiteName = "checkpoint-ad-end-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkpoint_ad_end")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let info = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
        let manager: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { "test-user" },
                resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
                customerInfoProvider: { info }
            )
        }
        let listener = RecordingCheckpointListener()
        let ended = expectation(description: "silent invocation ended")
        var endCount = 0
        var errorPresentationCount = 0
        var passed = false
        purchases.checkpoint(
            "onboarding",
            errorDialogFactory: { _, completion in
                errorPresentationCount += 1
                completion.complete(with: .suppress)
            },
            listener: listener,
            onInvocationEnd: {
                endCount += 1
                ended.fulfill()
            },
            { _ in passed = true }
        )
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.matchedAd)])
        XCTAssertEqual(endCount, 1)
        XCTAssertEqual(errorPresentationCount, 0)
        XCTAssertFalse(passed)
    }

    func testCancelledInvocationReportsErrorAndEndsThroughCheckpointEntryPoint() async throws {
        let suiteName = "checkpoint-cancel-end-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkpoint_cancel_end")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let manager: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(resolveCheckpoint: { _, _ in throw CancellationError() })
        }
        let listener = RecordingCheckpointListener()
        let ended = expectation(description: "cancelled invocation ended")
        var endCount = 0
        var errorPresentationCount = 0
        var passed = false
        purchases.checkpoint(
            "onboarding",
            errorDialogFactory: { _, completion in
                errorPresentationCount += 1
                completion.complete(with: .suppress)
            },
            listener: listener,
            onInvocationEnd: {
                endCount += 1
                ended.fulfill()
            },
            { _ in passed = true }
        )
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertEqual(listener.eventKinds, [.hit, .error])
        XCTAssertEqual(errorPresentationCount, 1)
        XCTAssertEqual(endCount, 1)
        XCTAssertFalse(passed)
    }

    func testInvocationEndFollowsPassedCallback() async throws {
        let suiteName = "checkpoint-completion-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkpoint_end")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let info = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
        let manager: CheckpointsManager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { "test-user" },
                resolveCheckpoint: { _, _ in .noAction(.noMatch) },
                customerInfoProvider: { info }
            )
        }
        let listener = RecordingCheckpointListener()
        let ended = expectation(description: "invocation ended")
        var passed = false
        purchases.checkpoint(
            "onboarding",
            errorDialogFactory: nil,
            listener: listener,
            onInvocationEnd: {
                XCTAssertTrue(passed)
                ended.fulfill()
            },
            { _ in
                XCTAssertEqual(listener.eventKinds, [.hit, .resolved(.noMatch), .completed])
                passed = true
            }
        )
        await fulfillment(of: [ended], timeout: 5)
    }

    func testPurchasesCheckpointAdapterTracksInvocationTraceID() async throws {
        let suiteName = "checkpoint-adapter-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = DangerousSettings(
            autoSyncPurchases: false,
            customEntitlementComputation: true,
            internalSettings: DangerousSettings.Internal.default,
            uiPreviewMode: true
        )
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkpoint_adapter")
            .with(appUserID: String("checkpoint-adapter-user"))
            .with(userDefaults: defaults)
            .with(dangerousSettings: settings))
        XCTAssertFalse(purchases.remoteConfigEnabled)
        let listener = CheckpointHitRecorder()
        purchases.eventsListener = listener
        let checkpointListener = RecordingCheckpointListener()
        let identifier = "checkpoint_adapter_trace"
        let errorPresented = expectation(description: "unavailable configuration error presented")
        purchases.checkpoint(
            identifier,
            errorPresenter: { _, completion in
                completion.complete()
                errorPresented.fulfill()
            },
            listener: checkpointListener,
            { _ in XCTFail("Expected unavailable configuration") }
        )
        await fulfillment(of: [errorPresented], timeout: 5)

        let hits = listener.hits.filter { $0.identifier == identifier }
        XCTAssertEqual(hits.count, 1)
        let traceID = try XCTUnwrap(hits.first?.traceID)
        XCTAssertEqual(checkpointListener.eventKinds, [.hit, .error])
        XCTAssertEqual(checkpointListener.events.map { $0.context.traceID }, [traceID, traceID])

        let ended = expectation(description: "unavailable configuration invocation ended")
        var passed = false
        purchases.checkpoint(
            "checkpoint_adapter_trace",
            errorDialogFactory: { _, completion in completion.complete(with: .suppress) },
            onInvocationEnd: { ended.fulfill() },
            { _ in passed = true }
        )
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertFalse(passed)
    }

    func testStandardCheckpointBacksOffUntilLatePresenterIsReadyWithoutAnotherNotification() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let coldLaunch = self.expectation(description: "Cold launch after the presenter becomes available")
        let expectedDelays: [UInt64] = [250_000_000, 500_000_000, 1_000_000_000, 2_000_000_000, 2_000_000_000]
        var delays: [UInt64] = []
        var hits = 0
        let coordinator = StandardCheckpointCoordinator(
            loadBackgroundDate: { nil },
            saveBackgroundDate: { _ in },
            notificationCenter: NotificationCenter(),
            isInBackground: false,
            isApplicationActive: { true },
            presentationContext: {
                delays.count >= expectedDelays.count ? PresentationContext(scene: scene) : nil
            },
            sleep: { delays.append($0) },
            onForeground: { _, _ in
                hits += 1
                coldLaunch.fulfill()
            }
        )
        defer { withExtendedLifetime(coordinator) {} }

        await self.fulfillment(of: [coldLaunch], timeout: 1)
        XCTAssertEqual(delays, expectedDelays)
        XCTAssertEqual(hits, 1)
    }

    func testStandardCheckpointCancelsRetryOnBackground() async {
        let notifications = NotificationCenter()
        let retryCancelled = self.expectation(description: "Background cancels the retry")
        var readinessChecks = 0
        let coordinator = StandardCheckpointCoordinator(
            loadBackgroundDate: { nil },
            saveBackgroundDate: { _ in },
            notificationCenter: notifications,
            isInBackground: false,
            isApplicationActive: { true },
            presentationContext: {
                readinessChecks += 1
                return nil
            },
            sleep: { _ in
                notifications.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
                XCTAssertTrue(Task.isCancelled)
                retryCancelled.fulfill()
            },
            onForeground: { _, _ in XCTFail("No presenter is available") }
        )
        defer { withExtendedLifetime(coordinator) {} }

        await self.fulfillment(of: [retryCancelled], timeout: 1)
        XCTAssertEqual(readinessChecks, 1)
    }

    func testStandardCheckpointChecksImmediatelyOnWindowNotificationDuringBackoff() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let notifications = NotificationCenter()
        let coldLaunch = self.expectation(description: "Presenter is ready after the window notification")
        var isPresenterReady = false
        let coordinator = StandardCheckpointCoordinator(
            loadBackgroundDate: { nil },
            saveBackgroundDate: { _ in },
            notificationCenter: notifications,
            isInBackground: false,
            isApplicationActive: { true },
            presentationContext: { isPresenterReady ? PresentationContext(scene: scene) : nil },
            sleep: { _ in
                isPresenterReady = true
                notifications.post(name: UIWindow.didBecomeKeyNotification, object: nil)
                XCTAssertTrue(Task.isCancelled)
            },
            onForeground: { _, _ in coldLaunch.fulfill() }
        )
        defer { withExtendedLifetime(coordinator) {} }

        await self.fulfillment(of: [coldLaunch], timeout: 1)
    }

    func testAutomaticCheckpointSkipsPresentationWhenSceneBecomesUnavailableDuringResolution() async throws {
        let resolutionStarted = self.expectation(description: "Checkpoint resolution started")
        var resumeResolution: CheckedContinuation<Void, Never>?
        var resolvedIdentifiers: [String] = []
        var canPresent = true
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                await withCheckedContinuation { continuation in
                    resumeResolution = continuation
                    resolutionStarted.fulfill()
                }
                resolvedIdentifiers.append(identifier)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )

        let checkpoint = Task {
            try? await manager.executeAutomaticCheckpoints(
                [.appSessionStarted],
                startingAppUserID: nil,
                makeParams: { _ in .init(checkpointType: .standard) }, canPresent: { canPresent }
            )
        }

        await self.fulfillment(of: [resolutionStarted], timeout: 1)
        canPresent = false
        let resume = try XCTUnwrap(resumeResolution)
        resume.resume()
        await checkpoint.value

        XCTAssertEqual(resolvedIdentifiers, ["$app_session_started"])
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testAutomaticCheckpointsSkipOldMatchWhenUserChangesDuringSessionResolution() async throws {
        let sessionResolutionStarted = self.expectation(description: "Session resolution started")
        let customerInfoReadStarted = self.expectation(description: "CustomerInfo read started")
        var resumeSession: CheckedContinuation<Void, Never>?
        var resumeCustomerInfo: CheckedContinuation<Void, Never>?
        var appUserID = "original-user"
        let presenter = MockWorkflowPresenter()
        let customerInfo = try Self.customerInfo(activeEntitlements: [])
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                XCTAssertEqual(appUserID, "original-user")
                if identifier == StandardCheckpointIdentifier.appSessionStarted.rawValue {
                    await withCheckedContinuation { continuation in
                        resumeSession = continuation
                        sessionResolutionStarted.fulfill()
                    }
                }
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            customerInfoProvider: {
                await withCheckedContinuation { continuation in
                    resumeCustomerInfo = continuation
                    customerInfoReadStarted.fulfill()
                }
                return customerInfo
            },
            currentAppUserID: { appUserID }
        )

        let batch = Task {
            try await manager.executeAutomaticCheckpoints(
                [.appForegrounded, .appSessionStarted],
                startingAppUserID: nil,
                makeParams: { _ in .init(checkpointType: .standard) }, canPresent: { true }
            )
        }
        await self.fulfillment(of: [sessionResolutionStarted, customerInfoReadStarted], timeout: 1)
        appUserID = "new-user"
        resumeSession?.resume()
        resumeCustomerInfo?.resume()
        try await batch.value

        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testAutomaticCheckpointPresentsPostFlowSyncErrorAfterCancellation() async throws {
        let syncError = NSError(domain: "sync", code: 1)
        let presentationStarted = self.expectation(description: "Paywall presentation started")
        var paywallCompletion: PaywallPresentationCompletion?
        var errors: [ErrorPresentationParams] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: { throw syncError }
        )
        let params = CheckpointCallParams(
            paywallPresenter: { _, completion in
                paywallCompletion = completion
                presentationStarted.fulfill()
            },
            errorPresenter: { params, completion in
                errors.append(params)
                completion.complete()
            },
            checkpointType: .standard
        )

        let checkpoint = Task {
            try? await manager.executeAutomaticCheckpoints(
                [.appSessionStarted],
                startingAppUserID: nil,
                makeParams: { _ in params }, canPresent: { true }
            )
        }
        await self.fulfillment(of: [presentationStarted], timeout: 1)
        let completePaywall = try XCTUnwrap(paywallCompletion)
        checkpoint.cancel()
        completePaywall(.continued)
        await checkpoint.value

        XCTAssertEqual(errors.map(\.kind), [.flowResultSyncFailed])
        XCTAssertEqual(errors.first?.error as NSError?, syncError)
    }

    func testAutomaticCheckpointPresentsOnlyPostFlowSynchronizationError() async throws {
        let syncError = NSError(domain: "sync", code: 1)
        let customerInfo = try Self.customerInfo(activeEntitlements: [])
        for failsBeforePresentation in [true, false] {
            let presenter = MockWorkflowPresenter()
            presenter.execution = .synchronizationFailed(syncError)
            let manager = CheckpointsManager(
                resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
                workflowPresenter: presenter,
                customerInfoProvider: {
                    if failsBeforePresentation { throw NSError(domain: "initial read", code: 2) }
                    return customerInfo
                }
            )
            let listener = RecordingCheckpointListener()
            manager.addCheckpointListener(listener)
            var errors: [ErrorPresentationParams] = []
            let params = CheckpointCallParams(
                errorPresenter: { params, completion in
                    errors.append(params)
                    completion.complete()
                },
                checkpointType: .standard
            )

            try? await manager.executeAutomaticCheckpoints(
                [.appSessionStarted],
                startingAppUserID: nil,
                makeParams: { _ in params }, canPresent: { true }
            )

            XCTAssertEqual(presenter.presentations.count, failsBeforePresentation ? 0 : 1)
            XCTAssertEqual(errors.map(\.kind), failsBeforePresentation ? [] : [.flowResultSyncFailed])
            XCTAssertEqual(errors.first?.error as NSError?, failsBeforePresentation ? nil : syncError)
            XCTAssertTrue(listener.events.isEmpty)
        }
    }

    func testSessionEligibilityOnRelaunchUsesPersistedBackgroundTimestamp() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let backgroundDate = Date(timeIntervalSince1970: 10_000)

        for (elapsed, startsSession) in [(1_799.0, false), (1_800.0, true)] {
            let foregroundDate = backgroundDate.addingTimeInterval(elapsed)
            let foregroundReached = self.expectation(description: "Launch after \(elapsed) seconds")
            let coordinator = StandardCheckpointCoordinator(
                loadBackgroundDate: { backgroundDate },
                saveBackgroundDate: { _ in XCTFail("Launch must leave the background timestamp intact") },
                notificationCenter: NotificationCenter(),
                isInBackground: false,
                isApplicationActive: { true },
                now: { foregroundDate },
                presentationContext: { PresentationContext(scene: scene) },
                onForeground: { foreground, _ in
                    XCTAssertEqual(foreground.date, foregroundDate)
                    XCTAssertEqual(foreground.startsSession, startsSession)
                    foregroundReached.fulfill()
                }
            )
            await self.fulfillment(of: [foregroundReached], timeout: 1)
            withExtendedLifetime(coordinator) {}
        }
    }

    func testAutomaticCheckpointsResolveBothWithSameContextAndPresentFirstMatch() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let date = Date(timeIntervalSince1970: 10_000)
        let presenter = MockWorkflowPresenter()
        presenter.execution = .completed(customerInfo: nil)
        var resolvedIdentifiers: [String] = []
        var traceIDs: [String] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                resolvedIdentifiers.append(identifier)
                traceIDs.append(params.traceID)
                XCTAssertEqual(params.coreParams.triggerDate, date)
                XCTAssertEqual(params.coreParams.expectedAppUserID, "test-user")
                XCTAssertEqual(params.checkpointType, .standard)
                XCTAssertTrue(params.presentationContext?.scene === scene)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )

        try await manager.executeAutomaticCheckpoints(
            [.appForegrounded, .appSessionStarted],
            startingAppUserID: nil,
            makeParams: { appUserID in
                .init(standardCheckpointAt: date, presentationContext: .init(scene: scene), appUserID: appUserID)
            },
            canPresent: { true }
        )

        XCTAssertEqual(resolvedIdentifiers.sorted(), ["$app_foregrounded", "$app_session_started"])
        XCTAssertEqual(Set(traceIDs).count, 2)
        XCTAssertEqual(presenter.presentations.map(\.checkpointIdentifier), ["$app_foregrounded"])
    }

    func testStandardCheckoutAcquiresBatchUserAfterValidatingOriginatingUser() async {
        await self.assertStandardCheckpointAcquiresBatchUser(
            event: .checkoutCancelled(isPaywallVisible: true),
            identifier: "$checkout_cancelled"
        )
    }

    func testStandardDismissalAcquiresBatchUserAfterValidatingOriginatingUser() async {
        await self.assertStandardCheckpointAcquiresBatchUser(
            event: .dismissed(source: .standalonePaywall, allowsPresentation: false),
            identifier: "$paywall_closed"
        )
    }

    private func assertStandardCheckpointAcquiresBatchUser(
        event: StandardCheckpointTrigger.Event,
        identifier: String
    ) async {
        var currentUserID = "originating-user"
        var resolvedIdentifiers: [String] = []
        var expectedUserIDs: [String?] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { resolvedIdentifier, params in
                resolvedIdentifiers.append(resolvedIdentifier)
                expectedUserIDs.append(params.coreParams.expectedAppUserID)
                return .noAction(.noMatch)
            },
            workflowPresenter: MockWorkflowPresenter(),
            currentAppUserID: {
                let observedUserID = currentUserID
                currentUserID = "batch-user"
                return observedUserID
            }
        )
        manager.startStandardCheckpoints(loadBackgroundDate: { nil }, saveBackgroundDate: { _ in })

        await manager.executeStandardCheckpoint(.init(
            date: Date(), appUserID: "originating-user", presentationContext: nil, event: event
        ), isPurchasesCurrent: { true })

        XCTAssertEqual(resolvedIdentifiers, [identifier])
        XCTAssertEqual(expectedUserIDs, ["batch-user"])
    }

    func testStandardForegroundUsesCapturedBatchUserWhenCurrentUserChanges() async {
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                XCTFail("Foreground must not create a new batch for the replacement user")
                return .noAction(.noMatch)
            },
            workflowPresenter: MockWorkflowPresenter(),
            currentAppUserID: { "replacement-user" }
        )
        manager.startStandardCheckpoints(loadBackgroundDate: { nil }, saveBackgroundDate: { _ in })

        await manager.executeStandardCheckpoint(.init(
            date: Date(), appUserID: "captured-user", presentationContext: nil, event: .foreground(startsSession: true)
        ), isPurchasesCurrent: nil)
    }

    func testStandardCheckpointEventsMapIdentifiersAndControlPresentation() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        typealias EventCase = (event: StandardCheckpointTrigger.Event, identifiers: [String], canPresent: Bool)
        let cases: [EventCase] = [
            (.foreground(startsSession: false), ["$app_foregrounded"], true),
            (.foreground(startsSession: true), ["$app_foregrounded", "$app_session_started"], true),
            (.checkoutCancelled(isPaywallVisible: false), ["$checkout_cancelled"], true),
            (.checkoutCancelled(isPaywallVisible: true), ["$checkout_cancelled"], false)
        ]
        let dismissalSources: [(StandardCheckpointTrigger.FlowDismissalSource, [String])] = [
            (.flow(fromPaywall: false), ["$flow_closed"]),
            (.flow(fromPaywall: true), ["$flow_closed", "$paywall_closed"]),
            (.standalonePaywall, ["$paywall_closed"])
        ]
        let dismissals: [EventCase] = dismissalSources.flatMap { source, identifiers in
            [false, true].map { canPresent in
                (.dismissed(source: source, allowsPresentation: canPresent), identifiers, canPresent)
            }
        }

        for (event, identifiers, canPresent) in cases + dismissals {
            await self.assertStandardCheckpointEvent(
                event, resolves: identifiers, presents: canPresent ? identifiers.first : nil, scene: scene
            )
        }
    }

    private func assertStandardCheckpointEvent(
        _ event: StandardCheckpointTrigger.Event,
        resolves identifiers: [String],
        presents expectedPresentation: String?,
        scene: UIWindowScene
    ) async {
        let presenter = MockWorkflowPresenter()
        var resolvedIdentifiers: [String] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                resolvedIdentifiers.append(identifier)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )
        let trigger = StandardCheckpointTrigger(
            date: Date(), appUserID: "test-user", presentationContext: PresentationContext(scene: scene),
            event: event
        )
        if case .foreground = event {
            await manager.executeStandardCheckpoint(trigger, isPurchasesCurrent: nil)
        } else {
            await manager.executeStandardCheckpoint(trigger, isPurchasesCurrent: { true })
        }

        XCTAssertEqual(trigger.checkpointIdentifiers.map(\.rawValue), identifiers)
        XCTAssertEqual(resolvedIdentifiers.sorted(), identifiers.sorted())
        XCTAssertEqual(presenter.presentations.count, expectedPresentation == nil ? 0 : 1)
        XCTAssertEqual(presenter.presentations.first?.checkpointIdentifier, expectedPresentation)
    }

    func testCheckoutCancellationResolvesWhileOriginatingPaywallPreventsPresentation() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let presenter = MockWorkflowPresenter()
        let date = Date(timeIntervalSince1970: 10_000)
        var resolvedIdentifiers: [String] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                guard identifier == StandardCheckpointIdentifier.checkoutCancelled.rawValue else {
                    return .noAction(.noMatch)
                }
                resolvedIdentifiers.append(identifier)
                XCTAssertEqual(params.checkpointType, .standard)
                XCTAssertEqual(params.coreParams.triggerDate, date)
                XCTAssertEqual(params.coreParams.expectedAppUserID, "test-user")
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            customerInfoProvider: {
                XCTFail("The visible paywall should prevent presentation work")
                throw CancellationError()
            }
        )

        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )
        await manager.executeStandardCheckpoint(.init(
            date: date,
            appUserID: "test-user",
            presentationContext: PresentationContext(scene: scene),
            event: .checkoutCancelled(isPaywallVisible: true)
        ), isPurchasesCurrent: { true })

        XCTAssertEqual(resolvedIdentifiers, ["$checkout_cancelled"])
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testCheckoutCancellationWithoutSourceSceneRecordsHitWithoutUsingAnotherScene() async throws {
        let suiteName = "checkout-no-scene-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        Purchases.clearSingleton()
        defer {
            Purchases.clearSingleton()
            defaults.removePersistentDomain(forName: suiteName)
        }
        let settings = DangerousSettings(
            autoSyncPurchases: false,
            customEntitlementComputation: true,
            internalSettings: DangerousSettings.Internal.default,
            uiPreviewMode: true
        )
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkout_no_scene")
            .with(userDefaults: defaults)
            .with(dangerousSettings: settings))
        let listener = CheckpointHitRecorder()
        purchases.eventsListener = listener
        var sceneChecks = 0
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                guard identifier == StandardCheckpointIdentifier.checkoutCancelled.rawValue else {
                    return .noAction(.noMatch)
                }
                XCTAssertNil(params.presentationContext)
                _ = try await purchases.resolveCheckpoint(
                    identifier: identifier, params: params.coreParams, traceID: params.traceID
                )
                // Supply a match to exercise the presentation gate without a configured workflow.
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            customerInfoProvider: {
                XCTFail("A checkout without a source scene should skip presentation work")
                throw CancellationError()
            },
            currentAppUserID: { purchases.appUserID }
        )
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil },
            saveBackgroundDate: { _ in },
            canPresentInScene: { _ in
                sceneChecks += 1
                return true
            }
        )
        await manager.executeStandardCheckpoint(.init(
            date: Date(),
            appUserID: purchases.appUserID,
            presentationContext: nil,
            event: .checkoutCancelled(isPaywallVisible: false)
        ), isPurchasesCurrent: { true })

        XCTAssertEqual(listener.hits.filter { $0.identifier == "$checkout_cancelled" }.count, 1)
        XCTAssertEqual(sceneChecks, 0)
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testCheckoutCancellationCannotPresentAfterPurchasesReplacementWithSameUser() async throws {
        let suiteName = "checkout-replaced-purchases-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            defaults.removePersistentDomain(forName: suiteName)
        }

        let appUserID = "checkout-user"
        let settings = DangerousSettings(uiPreviewMode: true)
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkout_original")
            .with(appUserID: appUserID)
            .with(userDefaults: defaults)
            .with(dangerousSettings: settings))
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let cancellation = StandardCheckpointTrigger(
            date: Date(),
            appUserID: purchases.appUserID,
            presentationContext: PresentationContext(scene: scene),
            event: .checkoutCancelled(isPaywallVisible: false)
        )
        let presenter = MockWorkflowPresenter()
        let resolutionStarted = expectation(description: "Checkout cancellation resolution started")
        var resumeResolution: CheckedContinuation<Void, Never>?
        var checkoutResolutions = 0
        let manager = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                resolveCheckpoint: { identifier, _ in
                    guard identifier == StandardCheckpointIdentifier.checkoutCancelled.rawValue else {
                        return .noAction(.noMatch)
                    }
                    checkoutResolutions += 1
                    if checkoutResolutions == 1 {
                        await withCheckedContinuation { continuation in
                            resumeResolution = continuation
                            resolutionStarted.fulfill()
                        }
                    }
                    return .matchedWorkflow(Self.workflow())
                },
                workflowPresenter: presenter,
                currentAppUserID: { [weak purchases] in purchases?.appUserID }
            )
        }
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )

        let checkout = Task { await purchases.reachStandardCheckpoint(cancellation) }
        await fulfillment(of: [resolutionStarted], timeout: 1)
        Purchases.clearSingleton()
        let replacement = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_checkout_replacement")
            .with(appUserID: appUserID)
            .with(userDefaults: defaults)
            .with(dangerousSettings: settings))
        XCTAssertFalse(purchases === replacement)
        XCTAssertEqual(purchases.appUserID, replacement.appUserID)
        try XCTUnwrap(resumeResolution).resume()
        await checkout.value
        XCTAssertTrue(presenter.presentations.isEmpty)

        await purchases.reachStandardCheckpoint(cancellation)
        XCTAssertEqual(checkoutResolutions, 1)
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testLateDismissalCallbacksFromPreviousPresentationDoNotAffectTheCurrentPresentation() {
        let bridge = PaywallPresentationBridge()
        let presentationA = bridge.workflowPresentationID
        var dismissedPresentations: [UUID] = []
        let stageA = {
            bridge.stageWorkflowDismissal(for: presentationA) { _ in dismissedPresentations.append(presentationA) }
        }
        let confirmA = { bridge.workflowDismissalDidComplete(for: presentationA) }

        bridge.beginWorkflowPresentation()
        let presentationB = bridge.workflowPresentationID
        stageA()
        bridge.stageWorkflowDismissal(for: presentationB) { _ in dismissedPresentations.append(presentationB) }
        confirmA()
        XCTAssertTrue(dismissedPresentations.isEmpty)

        bridge.workflowDismissalDidComplete(for: presentationB)
        XCTAssertEqual(dismissedPresentations, [presentationB])
    }

    func testConvertedExitOfferPreservesLateDismissalWithoutPresentation() {
        let bridge = PaywallPresentationBridge()
        let presentationID = bridge.workflowPresentationID
        bridge.workflowDismissalDidComplete(for: presentationID, allowsPresentation: false)
        bridge.workflowDismissalDidComplete(for: presentationID)
        var decisions: [Bool] = []
        bridge.stageSwiftUIWorkflowDismissal(for: presentationID) { decisions.append($0) }
        bridge.workflowDismissalDidComplete(for: presentationID)
        XCTAssertEqual(decisions, [false])
    }

    func testConvertedExitOfferRecordsBothOriginalHitsWithoutPresenting() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let presenter = MockWorkflowPresenter()
        var hits: [String] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                guard identifier == StandardCheckpointIdentifier.flowClosed.rawValue ||
                      identifier == StandardCheckpointIdentifier.paywallClosed.rawValue else {
                    return .noAction(.noMatch)
                }
                hits.append(identifier)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            customerInfoProvider: {
                XCTFail("A converted exit offer should skip presentation preparation")
                return try Self.customerInfo(activeEntitlements: [])
            }
        )
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )
        await manager.executeStandardCheckpoint(.init(
            date: Date(),
            appUserID: "test-user",
            presentationContext: PresentationContext(scene: scene),
            event: .dismissed(source: .flow(fromPaywall: true), allowsPresentation: false)
        ), isPurchasesCurrent: { true })

        XCTAssertEqual(hits.sorted(), ["$flow_closed", "$paywall_closed"])
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testFlowDismissedFromPaywallResolvesBothHitsAndPresentsFirstMatchAfterSlotRelease() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let context = PresentationContext(scene: scene)
        let dismissedAt = Date(timeIntervalSince1970: 10_000)
        let dismissed = StandardCheckpointTrigger(
            date: dismissedAt,
            appUserID: "test-user",
            presentationContext: context,
            event: .dismissed(source: .flow(fromPaywall: true), allowsPresentation: true)
        )
        let presenter = MockWorkflowPresenter()
        let originalPresented = self.expectation(description: "Original Flow presented")
        let followUpFinished = self.expectation(description: "Follow-up finished")
        let bridge = PaywallPresentationBridge()
        var resolvedIdentifiers: [String] = []
        var dismissalTraces: [String] = []
        var resumeOriginal: CheckedContinuation<Void, Never>?
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                let isDismissal = dismissed.checkpointIdentifiers.contains { $0.rawValue == identifier }
                guard identifier == "original" || isDismissal else {
                    return .noAction(.noMatch)
                }
                resolvedIdentifiers.append(identifier)
                if identifier != "original" {
                    dismissalTraces.append(params.traceID)
                    XCTAssertEqual(params.coreParams.triggerDate, dismissedAt)
                    XCTAssertEqual(params.coreParams.expectedAppUserID, "test-user")
                    XCTAssertEqual(params.checkpointType, .standard)
                    XCTAssertTrue(params.presentationContext?.windowScene === scene)
                }
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )
        presenter.beforeReturning = { request in
            guard request.checkpointIdentifier == "original" else { return }
            await withCheckedContinuation { continuation in
                resumeOriginal = continuation
                bridge.afterWorkflowPresentationSlotRelease = request.afterPresentationSlotRelease
                originalPresented.fulfill()
            }
        }

        let original = Task {
            try await manager.executeCheckpoint(identifier: "original", params: .init())
        }
        await self.fulfillment(of: [originalPresented], timeout: 1)
        let resume = try XCTUnwrap(resumeOriginal)
        bridge.stageWorkflowDismissal(for: bridge.workflowPresentationID) { _ in
            _ = Task<Void, Never> { @MainActor in
                await manager.executeStandardCheckpoint(dismissed, isPurchasesCurrent: { true })
                followUpFinished.fulfill()
            }
        }
        bridge.workflowDismissalDidComplete(for: bridge.workflowPresentationID)
        bridge.stageWorkflowDismissal(for: bridge.workflowPresentationID) { _ in
            XCTFail("Duplicate dismissal ran twice")
        }
        bridge.workflowDismissalDidComplete(for: bridge.workflowPresentationID)
        XCTAssertEqual(resolvedIdentifiers, ["original"])
        XCTAssertEqual(presenter.presentations.map(\.checkpointIdentifier), ["original"])

        resume.resume()
        _ = try await original.value
        await self.fulfillment(of: [followUpFinished], timeout: 1)
        XCTAssertEqual(resolvedIdentifiers.dropFirst().sorted(), ["$flow_closed", "$paywall_closed"])
        XCTAssertEqual(Set(dismissalTraces).count, 2)
        XCTAssertEqual(presenter.presentations.map(\.checkpointIdentifier), ["original", "$flow_closed"])
    }

    func testPaywallFlowDismissalWithoutAnOriginatingSceneRecordsBothStandardHitsBeforeRulesExist() async throws {
        let suiteName = "flow-close-no-scene-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        Purchases.clearSingleton()
        defer {
            Purchases.clearSingleton()
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = DangerousSettings(
            autoSyncPurchases: false,
            customEntitlementComputation: true,
            internalSettings: DangerousSettings.Internal.default,
            uiPreviewMode: true
        )
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_close_no_scene")
            .with(userDefaults: defaults)
            .with(dangerousSettings: settings))
        let listener = CheckpointHitRecorder()
        purchases.eventsListener = listener
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                guard identifier == StandardCheckpointIdentifier.flowClosed.rawValue ||
                      identifier == StandardCheckpointIdentifier.paywallClosed.rawValue else {
                    return .noAction(.noMatch)
                }
                XCTAssertNil(params.presentationContext)
                _ = try await purchases.resolveCheckpoint(
                    identifier: identifier, params: params.coreParams, traceID: params.traceID
                )
                // Supply a match to exercise the presentation gate without a configured workflow.
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            currentAppUserID: { purchases.appUserID }
        )
        manager.startStandardCheckpoints(
            loadBackgroundDate: { nil }, saveBackgroundDate: { _ in }, canPresentInScene: { _ in true }
        )

        await manager.executeStandardCheckpoint(.init(
            date: Date(),
            appUserID: purchases.appUserID,
            presentationContext: nil,
            event: .dismissed(source: .flow(fromPaywall: true), allowsPresentation: true)
        ), isPurchasesCurrent: { true })

        let hits = listener.hits.filter {
            $0.identifier == StandardCheckpointIdentifier.flowClosed.rawValue ||
                $0.identifier == StandardCheckpointIdentifier.paywallClosed.rawValue
        }
        XCTAssertEqual(hits.map(\.identifier).sorted(), ["$flow_closed", "$paywall_closed"])
        XCTAssertEqual(hits.map(\.checkpointType), ["standard", "standard"])
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testAutomaticCheckpointPassesStartingUserWhenUserChangesBeforeResolution() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        var appUserID = "user-a"
        var expectedUserIDs: [String?] = []
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, params in
                XCTAssertEqual(appUserID, "user-b")
                expectedUserIDs.append(params.coreParams.expectedAppUserID)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter,
            currentAppUserID: { appUserID }
        )

        try await manager.executeAutomaticCheckpoints(
            [.appForegrounded, .appSessionStarted],
            startingAppUserID: nil,
            makeParams: { startingAppUserID in
                appUserID = "user-b"
                return .init(
                    standardCheckpointAt: Date(timeIntervalSince1970: 10_000),
                    presentationContext: .init(scene: scene),
                    appUserID: startingAppUserID
                )
            },
            canPresent: { true }
        )

        XCTAssertEqual(expectedUserIDs, ["user-a"])
        XCTAssertTrue(presenter.presentations.isEmpty)
    }

    func testFasterSessionMatchWaitsForForegroundMatch() async throws {
        try await self.assertSecondaryResolvesFirst(
            primary: .appForegrounded,
            secondary: .appSessionStarted,
            resolvePrimary: { .matchedWorkflow(Self.workflow()) },
            expectedPresentation: .appForegrounded
        )
    }

    func testFasterPaywallMatchWaitsForFlowMatch() async throws {
        try await self.assertSecondaryResolvesFirst(
            primary: .flowClosed,
            secondary: .paywallClosed,
            resolvePrimary: { .matchedWorkflow(Self.workflow()) },
            expectedPresentation: .flowClosed
        )
    }

    func testFasterPaywallMatchPresentsWhenFlowDoesNotMatch() async throws {
        try await self.assertSecondaryResolvesFirst(
            primary: .flowClosed,
            secondary: .paywallClosed,
            resolvePrimary: { .noAction(.noMatch) },
            expectedPresentation: .paywallClosed
        )
    }

    func testFasterSessionMatchPresentsWhenForegroundResolutionFails() async throws {
        try await self.assertSecondaryResolvesFirst(
            primary: .appForegrounded,
            secondary: .appSessionStarted,
            resolvePrimary: { throw NSError(domain: "foreground", code: 1) },
            expectedPresentation: .appSessionStarted
        )
    }

    private func assertSecondaryResolvesFirst(
        primary: StandardCheckpointIdentifier,
        secondary: StandardCheckpointIdentifier,
        resolvePrimary: @escaping () throws -> CheckpointResolution,
        expectedPresentation: StandardCheckpointIdentifier
    ) async throws {
        let primaryStarted = self.expectation(description: "Primary resolution suspended")
        let secondaryResolved = self.expectation(description: "Secondary resolved independently")
        var resumePrimary: CheckedContinuation<Void, Never>?
        var traces: [String: String] = [:]
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, params in
                traces[identifier] = params.traceID
                if identifier == primary.rawValue {
                    await withCheckedContinuation { continuation in
                        resumePrimary = continuation
                        primaryStarted.fulfill()
                    }
                    return try resolvePrimary()
                }
                XCTAssertEqual(identifier, secondary.rawValue)
                secondaryResolved.fulfill()
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )

        let batch = Task {
            try await manager.executeAutomaticCheckpoints(
                [primary, secondary],
                startingAppUserID: nil,
                makeParams: { _ in .init(checkpointType: .standard) },
                canPresent: { true }
            )
        }
        await self.fulfillment(of: [primaryStarted, secondaryResolved], timeout: 2)
        XCTAssertTrue(presenter.presentations.isEmpty)
        XCTAssertEqual(Set(traces.values).count, 2)
        resumePrimary?.resume()
        try await batch.value
        XCTAssertEqual(presenter.presentations.map(\.checkpointIdentifier), [expectedPresentation.rawValue])
    }

    func testForegroundMatchPresentsWhileSessionResolutionIsSuspended() async throws {
        let sessionResolutionStarted = self.expectation(description: "Session resolution started")
        let foregroundPresented = self.expectation(description: "Foreground checkpoint presented")
        var resumeSession: CheckedContinuation<Void, Never>?
        var resolvedIdentifiers: [String] = []
        let presenter = MockWorkflowPresenter()
        presenter.onPresent = { request in
            if request.checkpointIdentifier == StandardCheckpointIdentifier.appForegrounded.rawValue {
                foregroundPresented.fulfill()
            }
        }
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                if identifier == StandardCheckpointIdentifier.appSessionStarted.rawValue {
                    await withCheckedContinuation { continuation in
                        resumeSession = continuation
                        sessionResolutionStarted.fulfill()
                    }
                }
                resolvedIdentifiers.append(identifier)
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: presenter
        )

        let batch = Task {
            try await manager.executeAutomaticCheckpoints(
                [.appForegrounded, .appSessionStarted],
                startingAppUserID: nil,
                makeParams: { _ in .init(checkpointType: .standard) }, canPresent: { true }
            )
        }
        await self.fulfillment(of: [sessionResolutionStarted, foregroundPresented], timeout: 1)
        XCTAssertEqual(resolvedIdentifiers, ["$app_foregrounded"])

        let resume = try XCTUnwrap(resumeSession)
        resume.resume()
        try await batch.value

        XCTAssertEqual(resolvedIdentifiers, ["$app_foregrounded", "$app_session_started"])
        XCTAssertEqual(presenter.presentations.map(\.checkpointIdentifier), ["$app_foregrounded"])
    }
    #endif

    func testCheckpointCallParamsConvertCustomVariableValuesForCoreResolution() {
        let params = CheckpointCallParams(customVariables: [
            "string": "value",
            "integer": 42,
            "double": 4.5,
            "boolean": true
        ])

        let expected: [String: RevenueCat.CheckpointValue] = [
            "string": .string("value"),
            "integer": .double(42),
            "double": .double(4.5),
            "boolean": .boolean(true)
        ]

        XCTAssertEqual(params.coreParams.customVariables, expected)
    }

    func testCheckpointCallParamsDropInvalidCustomVariableKeys() {
        let params = CheckpointCallParams(customVariables: [
            "valid_key": "value",
            "invalid-key": "value",
            "1valid": "value",
            "_valid": "value",
            "": "value"
        ])

        XCTAssertEqual(params.customVariables, [
            "valid_key": "value",
            "1valid": "value",
            "_valid": "value"
        ])
        XCTAssertEqual(params.coreParams.customVariables, [
            "valid_key": .string("value"),
            "1valid": .string("value"),
            "_valid": .string("value")
        ])
    }

    func testCheckpointCallParamsResolveDefaultPresentationModeToSheet() {
        XCTAssertEqual(CheckpointCallParams().presentationMode, .modalSheet)
        XCTAssertEqual(CheckpointCallParams(presentationMode: .default).presentationMode, .modalSheet)
        XCTAssertEqual(CheckpointCallParams(presentationMode: .modalFullScreen).presentationMode, .modalFullScreen)
    }

    #if canImport(UIKit) && !os(watchOS)
    func testCheckpointCallParamsKeepPresentationContext() throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)

        let params = CheckpointCallParams(presentationContext: .init(scene: scene))

        XCTAssertTrue(params.presentationContext?.scene === scene)
    }
    #endif

    func testErrorPresentationHandlerPrefersLocalPresenter() {
        let globalPresenter = MockErrorPresenter()
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        manager.errorPresenter = globalPresenter
        var localCallCount = 0
        var defaultCallCount = 0

        let handler = manager.errorPresentationHandler(
            for: .init(errorPresenter: { _, _ in localCallCount += 1 }),
            defaultHandler: {
                defaultCallCount += 1
                return { _, _ in }
            },
            dialogPresenterFactory: nil
        )
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(localCallCount, 1)
        XCTAssertEqual(globalPresenter.callCount, 0)
        XCTAssertEqual(defaultCallCount, 0)
    }

    func testErrorPresentationHandlerUsesGlobalPresenterWithoutLocalPresenter() {
        let globalPresenter = MockErrorPresenter()
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        manager.errorPresenter = globalPresenter
        var defaultCallCount = 0

        let handler = manager.errorPresentationHandler(
            for: .init(),
            defaultHandler: {
                defaultCallCount += 1
                return { _, _ in }
            },
            dialogPresenterFactory: nil
        )
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(globalPresenter.callCount, 1)
        XCTAssertEqual(defaultCallCount, 0)
    }

    func testErrorPresentationHandlerUsesDefaultWithoutCustomPresenter() {
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        var defaultCallCount = 0

        let handler = manager.errorPresentationHandler(
            for: .init(),
            defaultHandler: {
                return { _, _ in defaultCallCount += 1 }
            },
            dialogPresenterFactory: nil
        )
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(defaultCallCount, 1)
    }

    // Replacing the global presenter while a Flow is active affects its later errors.
    func testErrorPresentationHandlerUsesReplacementGlobalPresenterDuringActiveFlow() {
        let initialPresenter = MockErrorPresenter()
        let replacementPresenter = MockErrorPresenter()
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        manager.errorPresenter = initialPresenter
        var defaultCallCount = 0
        let handler = manager.errorPresentationHandler(
            for: .init(),
            defaultHandler: { return { _, _ in defaultCallCount += 1 } },
            dialogPresenterFactory: nil
        )

        manager.errorPresenter = replacementPresenter
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(initialPresenter.callCount, 0)
        XCTAssertEqual(replacementPresenter.callCount, 1)
        XCTAssertEqual(defaultCallCount, 0)
    }

    // Removing the global presenter while a Flow is active falls back to the SDK presenter.
    func testErrorPresentationHandlerUsesDefaultAfterRemovingGlobalPresenterDuringActiveFlow() {
        let initialPresenter = MockErrorPresenter()
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        manager.errorPresenter = initialPresenter
        var defaultCallCount = 0
        let handler = manager.errorPresentationHandler(
            for: .init(),
            defaultHandler: { return { _, _ in defaultCallCount += 1 } },
            dialogPresenterFactory: nil
        )

        manager.errorPresenter = nil
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(initialPresenter.callCount, 0)
        XCTAssertEqual(defaultCallCount, 1)
    }

    // A per-call presenter remains fixed when the global presenter changes.
    func testErrorPresentationHandlerKeepsLocalPresenterDuringActiveFlow() {
        let initialPresenter = MockErrorPresenter()
        let replacementPresenter = MockErrorPresenter()
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        manager.errorPresenter = initialPresenter
        var localCallCount = 0
        var defaultCallCount = 0
        let handler = manager.errorPresentationHandler(
            for: .init(errorPresenter: { _, _ in localCallCount += 1 }),
            defaultHandler: { return { _, _ in defaultCallCount += 1 } },
            dialogPresenterFactory: nil
        )

        manager.errorPresenter = replacementPresenter
        handler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(localCallCount, 1)
        XCTAssertEqual(initialPresenter.callCount, 0)
        XCTAssertEqual(replacementPresenter.callCount, 0)
        XCTAssertEqual(defaultCallCount, 0)
    }

    // Completing one error presentation must not re-enter the next presenter inline.
    func testErrorPresentationHandlersShareFIFOQueueAcrossCustomAndDefaultPresenters() async {
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }
        var presentationOrder: [String] = []
        var customCompletion: ErrorPresentationCompletion?
        let defaultPresented = self.expectation(description: "Default error presented")

        let customHandler = manager.errorPresentationHandler(
            for: .init(errorPresenter: { _, completion in
                presentationOrder.append("custom")
                customCompletion = completion
            }),
            defaultHandler: { XCTFail("Expected custom presenter"); return { _, _ in } },
            dialogPresenterFactory: nil
        )
        let defaultHandler = manager.errorPresentationHandler(
            for: .init(),
            defaultHandler: {
                return { _, _ in
                    presentationOrder.append("default")
                    defaultPresented.fulfill()
                }
            },
            dialogPresenterFactory: nil
        )

        customHandler(Self.errorPresentationParams, Self.errorPresentationCompletion)
        defaultHandler(Self.errorPresentationParams, Self.errorPresentationCompletion)

        XCTAssertEqual(presentationOrder, ["custom"])

        customCompletion?.complete()

        XCTAssertEqual(presentationOrder, ["custom"])
        await self.fulfillment(of: [defaultPresented], timeout: 1)
        XCTAssertEqual(presentationOrder, ["custom", "default"])
    }

    func testNoActionDoesNotPresentAnything() async throws {
        let manager = CheckpointsManager { _, _ in .noAction(.unknownCheckpoint) }

        let execution = try await manager.executeCheckpoint(
            identifier: "unknown_checkpoint",
            params: CheckpointCallParams(customVariables: ["name": "Rick"])
        )

        guard case .nothingPresented = execution else {
            return XCTFail("Expected nothing to be presented")
        }
    }

    func testAutomaticCheckpointSkipsCustomerInfoWhenNoActionIsResolved() async throws {
        var customerInfoReads = 0
        let manager = CheckpointsManager(
            appUserIDProvider: { "test-user" },
            resolveCheckpoint: { _, _ in .noAction(.noMatch) },
            customerInfoProvider: {
                customerInfoReads += 1
                return try Self.customerInfo(activeEntitlements: [])
            }
        )

        let execution = try await manager.executeCheckpoint(identifier: "app_foregrounded", params: .init())

        guard case .nothingPresented = execution else {
            return XCTFail("Expected nothing to be presented")
        }
        XCTAssertEqual(customerInfoReads, 0)
    }

    func testInvalidCustomVariableKeysDoNotReachResolution() async throws {
        var resolvedParams: CheckpointCallParams?
        let manager = CheckpointsManager { _, params in
            resolvedParams = params
            return .noAction(.noMatch)
        }

        _ = try await manager.executeCheckpoint(
            identifier: "test",
            params: CheckpointCallParams(customVariables: [
                "valid_key": "value",
                "invalid-key": "value"
            ])
        )

        XCTAssertEqual(resolvedParams?.customVariables, ["valid_key": "value"])
    }

    func testResolvedWorkflowProducesDismissedExecution() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(customerInfo: nil)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let customVariables: [String: CustomVariableValue] = [
            "name": "Rick",
            "attempt": 2,
            "enabled": true,
            "invalid-key": "not forwarded"
        ]
        let execution = try await manager.executeCheckpoint(
            identifier: "soft_paywall",
            params: .init(customVariables: customVariables)
        )

        guard case .completed(nil) = execution else {
            return XCTFail("Expected a dismissed presentation")
        }
        XCTAssertEqual(executor.presentations.map(\.workflow.workflow.id), ["workflow-id"])
        XCTAssertEqual(executor.presentations.first?.customVariables, [
            "name": "Rick",
            "attempt": 2,
            "enabled": true
        ])
        XCTAssertEqual(executor.presentations.first?.presentationMode, .modalSheet)
    }

    #if canImport(UIKit) && !os(tvOS) && !os(watchOS)
    func testDistinctInvocationTraceIdsReachTheWorkflowPresenter() async {
        var resolvedTraceIDs: [String] = []
        var presentedTraceIDs: [String] = []
        let presenter = WorkflowPresenter { request, _ in
            presentedTraceIDs.append(request.workflow.traceId)
            return false
        }
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, params in
                resolvedTraceIDs.append(params.traceID)
                return .matchedWorkflow(Self.workflow(traceID: params.traceID))
            },
            workflowPresenter: presenter
        )

        for _ in 0..<2 {
            let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())
            guard case .suppressed = result else {
                return XCTFail("Expected presentation without a context to suppress the callback")
            }
        }

        XCTAssertEqual(presentedTraceIDs, resolvedTraceIDs)
        XCTAssertEqual(Set(presentedTraceIDs).count, 2)
    }
    #endif

    func testResolvedWorkflowReceivesRequestedPresentationMode() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(customerInfo: nil)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        _ = try await manager.executeCheckpoint(
            identifier: "soft_paywall",
            params: .init(presentationMode: .modalFullScreen)
        )

        XCTAssertEqual(executor.presentations.first?.presentationMode, .modalFullScreen)
    }

    func testResolvedWorkflowReceivesInitialActiveEntitlements() async throws {
        let executor = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor,
            customerInfoProvider: {
                try Self.customerInfo(activeEntitlements: ["premium", "pro"])
            }
        )

        _ = try await manager.executeCheckpoint(identifier: "soft_paywall", params: .init())

        XCTAssertEqual(
            executor.presentations.first?.initialActiveEntitlementIdentifiers,
            ["premium", "pro"]
        )
    }

    func testCustomerInfoIsReadOnceAfterResolutionAndIsTheBaselineForPresentationAndResult() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(
            customerInfo: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        )
        var resolutionCompleted = false
        var customerInfoReadCount = 0
        var cachedCustomerInfoReadCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                resolutionCompleted = true
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: executor,
            customerInfoProvider: {
                XCTAssertTrue(resolutionCompleted)
                XCTAssertTrue(executor.presentations.isEmpty)
                customerInfoReadCount += 1
                return try Self.customerInfo(activeEntitlements: ["pro"])
            },
            cachedCustomerInfoProvider: {
                cachedCustomerInfoReadCount += 1
                return nil
            }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        XCTAssertEqual(customerInfoReadCount, 1)
        XCTAssertEqual(cachedCustomerInfoReadCount, 0)
        XCTAssertEqual(executor.presentations.first?.initialActiveEntitlementIdentifiers, ["pro"])
        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
    }

    func testCallbackCheckpointReturnsCompletedResultAfterWorkflowDismissal() async {
        let executor = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements, [])
    }

    func testDismissedWorkflowDeliversTheCachedCustomerInfoAndWhatItShowsAsObtained() async throws {
        let product = Self.storeProduct(identifier: "premium-product")
        let customerInfoBefore = try Self.customerInfo(activeEntitlements: ["pro"])
        let cachedCustomerInfo = try Self.customerInfo(
            activeEntitlements: ["premium", "pro"],
            purchaseDatesByProductId: ["premium-product": Date(timeIntervalSince1970: 10)]
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow(products: [product])) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { customerInfoBefore },
            cachedCustomerInfoProvider: { cachedCustomerInfo }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.customer, cachedCustomerInfo)
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts.map(\.product.productIdentifier), ["premium-product"])
        XCTAssertTrue(checkpointResult.hasEntitlement("premium"))
        XCTAssertTrue(checkpointResult.hasEntitlement("pro"))
    }

    func testDismissedWorkflowDeliversTheCustomerInfoReadBeforeWhenTheCacheIsEmpty() async throws {
        let customerInfoBefore = try Self.customerInfo(activeEntitlements: ["pro"])
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { customerInfoBefore },
            cachedCustomerInfoProvider: { nil }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.customer, customerInfoBefore)
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements, [])
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts, [])
        XCTAssertTrue(checkpointResult.hasEntitlement("pro"))
        XCTAssertFalse(checkpointResult.didObtainEntitlement("pro"))
    }

    func testPurchaseOutcomeCustomerInfoWinsOverTheCache() async throws {
        let purchasedCustomerInfo = try Self.customerInfo(activeEntitlements: ["premium"])
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(customerInfo: purchasedCustomerInfo)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor,
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: ["plus"]) }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.customer, purchasedCustomerInfo)
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
    }

    func testNoMatchDeliversTheCustomerInfoReadAfterResolution() async throws {
        let customerInfoBefore = try Self.customerInfo(activeEntitlements: ["pro"])
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .noAction(.noMatch) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { customerInfoBefore }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertNil(checkpointResult.flow)
        XCTAssertEqual(checkpointResult.customer, customerInfoBefore)
        XCTAssertTrue(checkpointResult.hasEntitlement("pro"))
        XCTAssertFalse(checkpointResult.didObtainEntitlement("pro"))
        XCTAssertFalse(checkpointResult.hasEntitlement("plus"))
    }

    func testHasEntitlementReadsTheDeliveredCustomerNotTheFlow() throws {
        let pro = try XCTUnwrap(Self.customerInfo(activeEntitlements: ["pro"]).entitlements.active["pro"])
        let result = CheckpointResult(
            flow: FlowResult(obtainedEntitlements: [ObtainedEntitlement(entitlementInfo: pro)], obtainedProducts: []),
            customer: try Self.customerInfo(activeEntitlements: [])
        )

        XCTAssertTrue(result.didObtainEntitlement("pro"))
        XCTAssertFalse(result.hasEntitlement("pro"))
    }

    func testCallbackCheckpointIsSuppressedWhenWorkflowBacksOut() async {
        let executor = MockWorkflowPresenter()
        executor.execution = .backedOut
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
    }

    func testCallbackCheckpointIsSuppressedWhenAnotherFlowIsBeingPresented() async {
        let executor = MockWorkflowPresenter()
        executor.error = CheckpointError.operationAlreadyInProgress
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
    }

    func testAppUserIDChangeDuringCustomerInfoReadSuppressesTheHit() async throws {
        let customer = try Self.customerInfo(activeEntitlements: [])
        let resolutions: [(resolution: CheckpointResolution, presents: Bool)] = [
            (.matchedWorkflow(Self.workflow()), true),
            (.matchedOffering(Self.offering(), traceID: "trace", onPresented: nil), true),
            (.noAction(.noMatch), false)
        ]
        for (index, (resolution, presents)) in resolutions.enumerated() {
            var appUserID = "Ana"
            var customerInfoReads = 0
            let readStarted = self.expectation(description: "Customer information requested after resolution")
            var resumeRead: CheckedContinuation<CustomerInfo, Never>?
            let workflowPresenter = MockWorkflowPresenter()
            let paywallPresenter = MockPaywallPresenter()
            let presenter = CheckpointPresenter(workflowPresenter: workflowPresenter,
                                                defaultPaywallPresenter: paywallPresenter,
                                                customerInfoSynchronizer: { customer })
            let manager = CheckpointsManager(
                appUserIDProvider: { appUserID },
                resolveCheckpoint: { _, _ in resolution },
                customerInfoProvider: {
                    customerInfoReads += 1
                    guard customerInfoReads == 1 else { return customer }
                    return await withCheckedContinuation { continuation in
                        resumeRead = continuation
                        readStarted.fulfill()
                    }
                },
                checkpointPresenter: presenter
            )

            let hit = Task { await manager.checkpointForCallback(identifier: "entry", params: .init()) }
            await self.fulfillment(of: [readStarted], timeout: 2)
            appUserID = "Bob"
            try XCTUnwrap(resumeRead).resume(returning: customer)

            guard case .suppressed = await hit.value else {
                return XCTFail("Expected Ana's hit to be suppressed after switching to Bob")
            }
            self.logger.verifyMessageWasLogged(
                Strings.checkpoint_suppressed_after_user_change(checkpointIdentifier: "entry"),
                level: .debug,
                // The logger keeps every message from this test, so each resolution adds one.
                expectedCount: index + 1
            )
            XCTAssertEqual(customerInfoReads, 1)
            XCTAssertTrue(workflowPresenter.presentations.isEmpty)
            XCTAssertEqual(paywallPresenter.callCount, 0)

            let freshHit = await manager.checkpointForCallback(identifier: "entry", params: .init())
            guard case .completed = freshHit else { return XCTFail("Expected Bob's hit to complete") }
            XCTAssertEqual(customerInfoReads, 2)
            XCTAssertEqual(workflowPresenter.presentations.count + paywallPresenter.callCount, presents ? 1 : 0)
        }
    }

    func testAppUserIDChangeDuringResolutionSuppressesTheHitWithoutAnError() async {
        var appUserID = "Ana"
        var customerInfoReads = 0
        var errorPresentations = 0
        let listener = RecordingCheckpointListener()
        let manager = CheckpointsManager(
            appUserIDProvider: { appUserID },
            resolveCheckpoint: { _, _ in
                // The resolver reports a user change as unavailable configuration.
                appUserID = "Bob"
                return .noAction(.configurationUnavailable)
            },
            customerInfoProvider: {
                customerInfoReads += 1
                return try Self.customerInfo(activeEntitlements: [])
            }
        )
        manager.addCheckpointListener(listener)
        let params = CheckpointCallParams(errorPresenter: { _, completion in
            errorPresentations += 1
            completion.complete()
        })

        let result = await manager.checkpointForCallback(identifier: "entry", params: params)

        guard case .suppressed = result else {
            return XCTFail("Expected Ana's hit to be suppressed after switching to Bob")
        }
        XCTAssertEqual(errorPresentations, 0)
        XCTAssertEqual(customerInfoReads, 0)
        XCTAssertEqual(listener.eventKinds, [.hit])
        self.logger.verifyMessageWasLogged(
            Strings.checkpoint_suppressed_after_user_change(checkpointIdentifier: "entry"),
            level: .debug
        )
        manager.removeCheckpointListener(listener)
    }

    #if os(iOS)
    func testHitThatWasResolvingWhenAnotherFlowAppearedCannotPresentAfterDismissal() async throws {
        let resolverStarted = self.expectation(description: "First hit is waiting for its rules")
        var resumeResolution: CheckedContinuation<Void, Never>?
        let executor = MockWorkflowPresenter()
        executor.onPresent = { presentation in
            let controller = try WorkflowPresenter().makePaywallViewController(for: presentation,
                                                                               gateController: .init())
            try XCTUnwrap(controller.checkpointFlowEventHandler)(Self.flowEvent(FlowEvent.EventTypes.flowStepStarted))
        }
        let manager = CheckpointsManager(resolveCheckpoint: { identifier, _ in
            if identifier == "delayed" {
                await withCheckedContinuation { continuation in
                    resumeResolution = continuation
                    resolverStarted.fulfill()
                }
            }
            return .matchedWorkflow(CheckpointTestFixtures.presentableWorkflow())
        }, workflowPresenter: executor)
        let delayed = Task { await manager.checkpointForCallback(identifier: "delayed", params: .init()) }
        await self.fulfillment(of: [resolverStarted], timeout: 2)
        _ = await manager.checkpointForCallback(identifier: "immediate", params: .init())
        resumeResolution?.resume()
        guard case .suppressed = await delayed.value else {
            return XCTFail("The delayed hit reused an answer selected before a delivery")
        }
        self.logger.verifyMessageWasLogged(
            Strings.checkpoint_suppressed_after_other_presentation(checkpointIdentifier: "delayed"),
            level: .debug
        )
        XCTAssertEqual(executor.presentations.count, 1)
    }

    func testCancelledOrFinishedCallCannotConfirmLateContent() async throws {
        let confirmations = Atomic(0)
        let workflow = CheckpointTestFixtures.presentableWorkflow { confirmations.modify { $0 += 1 } }
        let executor = MockWorkflowPresenter()
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in .matchedWorkflow(workflow) },
                                         workflowPresenter: executor)
        for cancel in [true, false] {
            let started = self.expectation(description: "Presenter holds the appearance callback")
            var report: (@MainActor () -> Void)?
            var finish: CheckedContinuation<Void, Never>?
            executor.onPresent = { presentation in
                let controller = try WorkflowPresenter().makePaywallViewController(for: presentation,
                                                                                   gateController: .init())
                let handler = try XCTUnwrap(controller.checkpointFlowEventHandler)
                report = { handler(Self.flowEvent(FlowEvent.EventTypes.flowStepStarted)) }
                await withCheckedContinuation { continuation in
                    finish = continuation
                    started.fulfill()
                }
            }
            let call = Task { await manager.checkpointForCallback(identifier: "entry", params: .init()) }
            await self.fulfillment(of: [started], timeout: 2)
            if cancel {
                call.cancel()
                report?()
            }
            finish?.resume()
            _ = await call.value
            report?()
            XCTAssertEqual(confirmations.value, 0)
        }
    }

    func testOfferingCapIsRecordedWhenItsPaywallImpressionIsTracked() async {
        for reportsLifecycleEvents in [true, false] {
            let recorded = Atomic(0)
            var recordedBeforeImpression: Int?
            // The SDK's own paywall presenter forwards the paywall's analytics events.
            let defaultPresenter = MockPaywallPresenter()
            defaultPresenter.onPresent = { params in
                params.onFlowEvent?(Self.flowEvent(FlowEvent.EventTypes.paywallClose))
                recordedBeforeImpression = recorded.value
                params.onFlowEvent?(Self.flowEvent(FlowEvent.EventTypes.paywallImpression))
                params.onFlowEvent?(Self.flowEvent(FlowEvent.EventTypes.paywallImpression))
            }
            let manager = CheckpointsManager(
                resolveCheckpoint: { _, _ in
                    .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: { recorded.modify { $0 += 1 } })
                },
                workflowPresenter: MockWorkflowPresenter(),
                defaultPaywallPresenter: defaultPresenter
            )

            if reportsLifecycleEvents {
                _ = await manager.checkpointForCallback(identifier: "entry", params: .init())
            } else {
                _ = try? await manager.executeCheckpoint(identifier: "entry", params: .init())
            }

            XCTAssertEqual(recordedBeforeImpression, 0)
            XCTAssertEqual(recorded.value, 1)
        }
    }

    func testOfferingCapIsRecordedWhenHandedToAnAppPresenter() async {
        for usesGlobalPresenter in [false, true] {
            let recorded = Atomic(0)
            var recordedAtHandoff: Int?
            let manager = CheckpointsManager(
                resolveCheckpoint: { _, _ in
                    .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: { recorded.modify { $0 += 1 } })
                },
                workflowPresenter: MockWorkflowPresenter()
            )
            // The app may show its own UI, so nothing is drawn or tracked before the offering counts.
            let handoff: PaywallPresentationHandler = { params, completion in
                recordedAtHandoff = recorded.value
                params.onFlowEvent?(Self.flowEvent(FlowEvent.EventTypes.paywallImpression))
                completion(.continued)
            }
            let params: CheckpointCallParams
            if usesGlobalPresenter {
                let presenter = MockPaywallPresenter()
                presenter.handler = handoff
                manager.setPaywallPresenter(presenter)
                params = .init()
            } else {
                params = .init(paywallPresenter: handoff)
            }

            _ = try? await manager.executeCheckpoint(identifier: "entry", params: params)

            XCTAssertEqual(recordedAtHandoff, 1)
            XCTAssertEqual(recorded.value, 1)
        }
    }

    func testOfferingIsNotCountedWhenAnotherFlowHoldsThePresentation() async throws {
        let recorded = Atomic(0)
        let workflowStarted = self.expectation(description: "A workflow holds the presentation")
        var finishWorkflow: CheckedContinuation<Void, Never>?
        let executor = MockWorkflowPresenter()
        executor.onPresent = { _ in
            await withCheckedContinuation { continuation in
                finishWorkflow = continuation
                workflowStarted.fulfill()
            }
        }
        var handoffs = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in
                identifier == "workflow"
                    ? .matchedWorkflow(Self.workflow())
                    : .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: {
                        recorded.modify { $0 += 1 }
                    })
            },
            workflowPresenter: executor
        )
        let workflow = Task { await manager.checkpointForCallback(identifier: "workflow", params: .init()) }
        await self.fulfillment(of: [workflowStarted], timeout: 2)

        let offering = await manager.checkpointForCallback(
            identifier: "offering",
            params: .init(paywallPresenter: { _, completion in
                handoffs += 1
                completion(.continued)
            })
        )
        try XCTUnwrap(finishWorkflow).resume()
        _ = await workflow.value

        guard case .suppressed = offering else { return XCTFail("Expected the blocked hit to be suppressed") }
        XCTAssertEqual(handoffs, 0)
        XCTAssertEqual(recorded.value, 0)
    }

    func testWorkflowCapIsRecordedWhenItsFirstStepStarts() async {
        let recorded = Atomic(0)
        var recordedBeforeStepStarted: Int?
        let executor = MockWorkflowPresenter()
        executor.onPresent = { presentation in
            let onFlowEvent = try XCTUnwrap(presentation.onFlowEvent)
            onFlowEvent(Self.flowEvent(FlowEvent.EventTypes.flowStepCompleted))
            recordedBeforeStepStarted = recorded.value
            onFlowEvent(Self.flowEvent(FlowEvent.EventTypes.flowStepStarted))
            onFlowEvent(Self.flowEvent(FlowEvent.EventTypes.flowStepStarted))
        }
        let workflow = CheckpointTestFixtures.presentableWorkflow { recorded.modify { $0 += 1 } }
        let manager = CheckpointsManager(resolveCheckpoint: { _, _ in .matchedWorkflow(workflow) },
                                         workflowPresenter: executor)

        _ = try? await manager.executeCheckpoint(identifier: "entry", params: .init())

        XCTAssertEqual(recordedBeforeStepStarted, 0)
        XCTAssertEqual(recorded.value, 1)
    }

    func testListenerReceivesInteractionsFromAWorkflow() async {
        let executor = MockWorkflowPresenter()
        executor.onPresent = { presentation in
            let onFlowEvent = try XCTUnwrap(presentation.onFlowEvent)
            onFlowEvent(Self.flowEvent(FlowEvent.EventTypes.flowStepStarted))
            onFlowEvent(Self.flowEvent(FlowEvent.EventTypes.flowComponentInteracted))
        }
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(CheckpointTestFixtures.presentableWorkflow {}) },
            workflowPresenter: executor
        )
        let listener = FlowEventRecordingListener()

        _ = await manager.checkpointForCallback(identifier: "entry", params: .init(), listener: listener)

        XCTAssertEqual(listener.eventTypes, [
            FlowEvent.EventTypes.flowStepStarted, FlowEvent.EventTypes.flowComponentInteracted
        ])
    }

    private final class FlowEventRecordingListener: CheckpointListener {

        private(set) var eventTypes: [String] = []

        func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent) {
            self.eventTypes.append(event.type.rawValue)
        }

    }

    private static func flowEvent(_ type: String) -> FlowEvent {
        return FlowEvent(rawProperties: [
            FlowEvent.Keys.eventType.name: type,
            FlowEvent.Keys.timestamp.name: UInt64(0)
        ])
    }
    #endif

    func testCallbackCheckpointIsSuppressedWithoutPresentingErrorWhenPresentationContextIsUnavailable() async {
        let workflowPresenter = MockWorkflowPresenter()
        workflowPresenter.error = CheckpointError.presentationContextUnavailable
        var errorPresentationCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: workflowPresenter
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: .init(errorPresenter: { _, completion in
                errorPresentationCount += 1
                completion.complete()
            })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(errorPresentationCount, 0)
    }

    func testUnmatchedCallbackCheckpointStillCompletesWhileAnotherFlowIsBeingPresented() async {
        let executor = MockWorkflowPresenter()
        executor.error = CheckpointError.operationAlreadyInProgress
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .noAction(.noMatch) },
            workflowPresenter: executor
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertNil(checkpointResult.flow)
        XCTAssertEqual(checkpointResult.customer, try Self.customerInfo(activeEntitlements: []))
        XCTAssertNil(checkpointResult.obtainedEntitlement("pro"))
        XCTAssertFalse(checkpointResult.didObtainEntitlement("pro"))
        XCTAssertNil(checkpointResult.obtainedProduct("pro-product"))
        XCTAssertFalse(checkpointResult.didObtainProduct("pro-product"))
        XCTAssertTrue(executor.presentations.isEmpty)
    }

    func testCallbackCheckpointIsSuppressedWhenWorkflowErrors() async {
        let executor = MockWorkflowPresenter()
        executor.execution = .failed
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case .suppressed = result else {
            return XCTFail("Expected the callback not to be invoked")
        }
    }

    func testCallbackCheckpointOnlyReturnsEntitlementsAbsentBeforeTheFlow() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(
            customerInfo: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor,
            customerInfoProvider: { try Self.customerInfo(activeEntitlements: ["pro"]) }
        )

        let result = await manager.checkpointForCallback(identifier: "purchase", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
    }

    func testCallbackCheckpointReturnsNoEntitlementsWhenAllWereAlreadyHeld() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(
            customerInfo: try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor,
            customerInfoProvider: {
                try Self.customerInfo(activeEntitlements: ["premium", "pro"])
            }
        )

        let result = await manager.checkpointForCallback(identifier: "purchase", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements, [])
    }

    func testCallbackCheckpointIsSuppressedWhenCustomerInfoCannotBeRead() async {
        let expectedError = NSError(domain: "test", code: 7)
        let executor = MockWorkflowPresenter()
        var resolutionCount = 0
        var presentedParams: ErrorPresentationParams?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                resolutionCount += 1
                return .matchedWorkflow(Self.workflow())
            },
            workflowPresenter: executor,
            customerInfoProvider: { throw expectedError }
        )

        let result = await manager.checkpointForCallback(
            identifier: "restore",
            params: .init(errorPresenter: { params, completion in
                presentedParams = params
                completion.complete()
            })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(resolutionCount, 1)
        XCTAssertTrue(executor.presentations.isEmpty)
        XCTAssertEqual(presentedParams?.error as NSError?, expectedError)
        XCTAssertEqual(presentedParams?.kind, .flowCouldNotBeShown)
        self.logger.verifyMessageWasLogged(
            "Checkpoint 'restore': the customer's information could not be read: " + expectedError.localizedDescription,
            level: .error
        )
    }

    func testNoMatchIsSuppressedWhenCustomerInfoCannotBeRead() async {
        let expectedError = NSError(domain: "test", code: 7)
        var presentedParams: ErrorPresentationParams?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .noAction(.noMatch) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { throw expectedError }
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: .init(errorPresenter: { params, completion in
                presentedParams = params
                completion.complete()
            })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(presentedParams?.error as NSError?, expectedError)
        XCTAssertEqual(presentedParams?.kind, .flowCouldNotBeShown)
    }

    func testUnknownCheckpointIsSuppressedWhenCustomerInfoCannotBeRead() async {
        let expectedError = NSError(domain: "test", code: 7)
        var presentedParams: ErrorPresentationParams?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .noAction(.unknownCheckpoint) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { throw expectedError }
        )

        let result = await manager.checkpointForCallback(
            identifier: "soft_paywall",
            params: .init(errorPresenter: { params, completion in
                presentedParams = params
                completion.complete()
            })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(presentedParams?.error as NSError?, expectedError)
        XCTAssertEqual(presentedParams?.kind, .flowCouldNotBeShown)
    }

    func testResolvedOfferingDoesNotReachThePaywallPresenterWhenCustomerInfoCannotBeRead() async {
        let expectedError = NSError(domain: "test", code: 7)
        var presentedParams: ErrorPresentationParams?
        var paywallPresentationCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { throw expectedError }
        )

        let result = await manager.checkpointForCallback(
            identifier: "onboarding",
            params: .init(
                paywallPresenter: { _, _ in paywallPresentationCount += 1 },
                errorPresenter: { params, completion in
                    presentedParams = params
                    completion.complete()
                }
            )
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(paywallPresentationCount, 0)
        XCTAssertEqual(presentedParams?.error as NSError?, expectedError)
        XCTAssertEqual(presentedParams?.kind, .flowCouldNotBeShown)
    }

    func testRunCheckpointRecordsBackOutWithoutChangingDismissedOutcome() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .backedOut
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let execution = try await manager.executeCheckpoint(identifier: "soft_paywall", params: .init())

        guard case .backedOut = execution else {
            return XCTFail("Expected a backed-out dismissed presentation")
        }
    }

    func testRunCheckpointReportsBackOutWithoutAnErrorPayload() async throws {
        let executor = MockWorkflowPresenter()
        executor.execution = .backedOut
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let execution = try await manager.executeCheckpoint(identifier: "soft_paywall", params: .init())

        guard case .backedOut = execution else {
            return XCTFail("Expected a backed-out outcome")
        }
    }

    func testRunCheckpointDoesNotMarkNormalDismissalAsBackedOut() async throws {
        let executor = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let execution = try await manager.executeCheckpoint(identifier: "soft_paywall", params: .init())

        guard case .completed = execution else {
            return XCTFail("Expected a completed checkpoint execution")
        }
    }

    func testResolvedOfferingUsesCallSitePaywallPresenter() async throws {
        let executor = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: executor,
            customerInfoSynchronizer: { try Self.customerInfo(activeEntitlements: []) }
        )
        var receivedParams: PaywallPresentationParams?
        let execution = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(
                customVariables: ["source": "test"],
                presentationMode: .modalFullScreen,
                paywallPresenter: { params, completion in
                    receivedParams = params
                    completion(.continued)
                }
            )
        )

        guard case .completed = execution else {
            return XCTFail("Expected a completed custom presentation")
        }
        XCTAssertEqual(receivedParams?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(receivedParams?.customVariables, ["source": "test"])
        XCTAssertEqual(receivedParams?.presentationMode, .modalFullScreen)
        XCTAssertEqual(receivedParams?.offering.identifier, "offering-id")
        XCTAssertTrue(executor.presentations.isEmpty)
    }

    func testCustomPaywallPresenterOwnerIsReleasedAfterCheckpoint() async throws {
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: { try Self.customerInfo(activeEntitlements: []) }
        )

        func runCheckpoint(owner: PaywallPresenterOwner, useErrorPresenter: Bool) async {
            let errorPresenter: ErrorPresentationHandler?
            if useErrorPresenter {
                errorPresenter = { _, completion in completion.complete() }
            } else {
                errorPresenter = nil
            }
            let params = CheckpointCallParams(
                paywallPresenter: { [owner] params, completion in
                    owner.params = params
                    completion(.continued)
                },
                errorPresenter: errorPresenter
            )
            let result = await manager.checkpointForCallback(
                identifier: "onboarding",
                params: params,
                listener: RecordingCheckpointListener()
            )
            guard case .completed = result else { return XCTFail("Expected a completed checkpoint") }
            XCTAssertNotNil(owner.params)
        }

        for useErrorPresenter in [true, false] {
            var owner: PaywallPresenterOwner? = PaywallPresenterOwner()
            weak var weakOwner = owner
            await runCheckpoint(owner: try XCTUnwrap(owner), useErrorPresenter: useErrorPresenter)
            owner = nil
            XCTAssertNil(weakOwner, "Presenter owner should be released after the checkpoint finishes")
        }
    }

    #if canImport(UIKit) && !os(watchOS)
    func testPresentationContextReachesWorkflowPresentation() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIScene)
        let context = PresentationContext(scene: scene)
        let presenter = MockWorkflowPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: presenter
        )

        _ = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(presentationContext: context)
        )

        XCTAssertTrue(presenter.presentations.first?.presentationContext?.scene === scene)
    }

    func testPresentationContextReachesPaywallPresentation() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let context = PresentationContext(scene: scene)
        var receivedParams: PaywallPresentationParams?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: { try Self.customerInfo(activeEntitlements: []) }
        )

        _ = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(
                paywallPresenter: { params, completion in
                    receivedParams = params
                    completion(.continued)
                },
                presentationContext: context
            )
        )

        #if os(iOS) && !targetEnvironment(macCatalyst)
        XCTAssertTrue(receivedParams?.windowScene === scene)
        #else
        XCTAssertTrue(receivedParams?.presentationContext?.windowScene === scene)
        #endif
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    func testPresentationContextReachesAdPresentation() async throws {
        let sceneClass = try XCTUnwrap(NSClassFromString("UIWindowScene") as? NSObject.Type)
        let scene = try XCTUnwrap(sceneClass.init() as? UIWindowScene)
        let presenter = MockAdPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        _ = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(presentationContext: .init(scene: scene))
        )

        XCTAssertTrue(presenter.receivedParams?.windowScene === scene)
    }
    #endif
    #endif

    func testCallSitePaywallPresenterOverridesGlobalPresenter() async throws {
        let global = MockPaywallPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.paywallPresenter = global
        var localCallCount = 0

        _ = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(paywallPresenter: { _, completion in
                localCallCount += 1
                completion(.continued)
            })
        )

        XCTAssertEqual(localCallCount, 1)
        XCTAssertEqual(global.callCount, 0)
    }

    func testResolvedOfferingUsesGlobalPaywallPresenter() async throws {
        let global = MockPaywallPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.paywallPresenter = global

        _ = try await manager.executeCheckpoint(identifier: "onboarding", params: .init())

        XCTAssertEqual(global.callCount, 1)
        XCTAssertEqual(global.receivedParams?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(global.receivedParams?.offering.identifier, "offering-id")
    }

    func testResolvedAdWithoutARegisteredPresenterPresentsNothing() async throws {
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )

        let execution = try await manager.executeCheckpoint(identifier: "onboarding", params: .init())

        guard case .nothingPresented = execution else {
            return XCTFail("Expected nothing to be presented")
        }
        self.logger.verifyMessageWasLogged(
            Strings.checkpoint_ad_step_without_ad_presenter(checkpointIdentifier: "onboarding"),
            level: .warn
        )
    }

    func testResolvedAdUsesRegisteredAdPresenter() async throws {
        let presenter = MockAdPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let execution = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(customVariables: ["source": "test"])
        )

        guard case .completed(customerInfo: .none) = execution else {
            return XCTFail("Expected a completed execution with no customer information of its own")
        }
        XCTAssertEqual(presenter.callCount, 1)
        XCTAssertEqual(presenter.receivedParams?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(presenter.receivedParams?.adIdentifier, "test-ad-identifier")
        XCTAssertEqual(presenter.receivedParams?.mediator, MediatorName(rawValue: "admob"))
        XCTAssertEqual(presenter.receivedParams?.adFormat, .interstitial)
        XCTAssertEqual(presenter.receivedParams?.rewardVerificationEnabled, true)
    }

    func testUnverifiedAdStepIsPresentedWithoutRewardVerification() async throws {
        let presenter = MockAdPresenter()
        let adStep = Self.adStep(adFormat: .rewarded, rewardVerificationEnabled: false)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(adStep) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        _ = try await manager.executeCheckpoint(identifier: "extra_life", params: .init())

        XCTAssertEqual(presenter.receivedParams?.rewardVerificationEnabled, false)
    }

    func testResolvedAdWithoutAnEarnedRewardBacksOut() async throws {
        let presenter = MockAdPresenter()
        presenter.result = .rewardNotEarned
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep(adFormat: .rewarded)) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let execution = try await manager.executeCheckpoint(identifier: "extra_life", params: .init())

        guard case .backedOut = execution else {
            return XCTFail("Expected the checkpoint to back out like a dismissed paywall")
        }
    }

    func testResolvedAdWithoutAnEarnedRewardDoesNotPassTheCheckpoint() async throws {
        let presenter = MockAdPresenter()
        presenter.result = .rewardNotEarned
        var errorPresentations = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep(adFormat: .rewarded)) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let result = await manager.checkpointForCallback(
            identifier: "extra_life",
            params: .init(errorPresenter: { _, completion in
                errorPresentations += 1
                completion.complete()
            })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected the callback to be suppressed")
        }
        XCTAssertEqual(errorPresentations, 0, "An unearned reward is not an error to present")
    }

    func testSequentialAdCheckpointsOfDifferentFormatsEachPresentAfterThePreviousCompletes() async throws {
        // Each checkpoint resolves to a different ad step; the presenter reports its result only after an async
        // hop, so a stale presentation slot would surface as operationAlreadyInProgress.
        let steps: [String: ResolvedAdStep] = [
            "level_complete": Self.adStep(adIdentifier: "interstitial-unit", adFormat: .interstitial),
            "extra_life": Self.adStep(adIdentifier: "rewarded-unit", adFormat: .rewarded),
            "next_level": Self.adStep(adIdentifier: "interstitial-unit-2", adFormat: .interstitial)
        ]
        let presenter = FormatAwareAdPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { identifier, _ in .matchedAd(try XCTUnwrap(steps[identifier])) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let first = try await manager.executeCheckpoint(identifier: "level_complete", params: .init())
        let second = try await manager.executeCheckpoint(identifier: "extra_life", params: .init())
        let third = try await manager.executeCheckpoint(identifier: "next_level", params: .init())

        XCTAssertTrue(Self.adWasShown(first))
        XCTAssertTrue(Self.adWasShown(second))
        XCTAssertTrue(Self.adWasShown(third))
        XCTAssertEqual(
            presenter.receivedParams.map(\.checkpointIdentifier),
            ["level_complete", "extra_life", "next_level"]
        )
        XCTAssertEqual(
            presenter.receivedParams.map(\.adFormat),
            [.interstitial, .rewarded, .interstitial]
        )
        XCTAssertEqual(
            presenter.receivedParams.map(\.adIdentifier),
            ["interstitial-unit", "rewarded-unit", "interstitial-unit-2"]
        )
    }

    func testAdCheckpointCanFollowOneWhosePresenterFailed() async throws {
        let presenter = FormatAwareAdPresenter()
        presenter.failNextPresentation = NSError(domain: "gma", code: 3)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let failed = try await manager.executeCheckpoint(
            identifier: "level_complete",
            params: .init(errorPresenter: { _, completion in completion.complete() })
        )
        let shown = try await manager.executeCheckpoint(identifier: "next_level", params: .init())

        guard case .failed = failed else {
            return XCTFail("Expected the first checkpoint to end on the failed ad")
        }
        XCTAssertTrue(Self.adWasShown(shown))
        XCTAssertEqual(presenter.receivedParams.count, 2)
    }

    func testResolvedAdThatCouldNotBeShownPresentsTheErrorAndFails() async throws {
        let expectedError = NSError(domain: "gma", code: 3)
        let presenter = MockAdPresenter()
        presenter.result = .failed(error: expectedError)
        var presentations: [ErrorPresentationParams] = []
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let execution = try await manager.executeCheckpoint(
            identifier: "onboarding",
            params: .init(
                customVariables: ["source": "test"],
                errorPresenter: { params, completion in
                    presentations.append(params)
                    completion.complete()
                }
            )
        )

        guard case .failed = execution else {
            return XCTFail("Expected a failed execution")
        }
        XCTAssertEqual(presentations.count, 1)
        XCTAssertEqual(presentations.first?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(presentations.first?.error as NSError?, expectedError)
        XCTAssertEqual(presentations.first?.kind, .flowCouldNotBeShown)
        XCTAssertEqual(presentations.first?.customVariables, ["source": "test"])
    }

    func testAdErrorPresentationKeepsThePresentationSlot() async throws {
        let errorPresented = self.expectation(description: "Ad error presentation starts")
        var errorCompletion: ErrorPresentationCompletion?
        let presenter = MockAdPresenter()
        presenter.result = .failed(error: NSError(domain: "gma", code: 3))
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let failing = Task {
            try await manager.executeCheckpoint(
                identifier: "level_complete",
                params: .init(errorPresenter: { _, completion in
                    errorCompletion = completion
                    errorPresented.fulfill()
                })
            )
        }
        await self.fulfillment(of: [errorPresented], timeout: 1)

        do {
            _ = try await manager.executeCheckpoint(identifier: "next_level", params: .init())
            XCTFail("Expected the error presentation to keep owning the slot")
        } catch {
            XCTAssertEqual((error as NSError).code, ErrorCode.operationAlreadyInProgressForProductError.rawValue)
        }

        errorCompletion?.complete()
        guard case .failed = try await failing.value else {
            return XCTFail("Expected a failed execution")
        }
        XCTAssertEqual(presenter.callCount, 1)
    }

    func testReplacedAdPresenterStaysAliveUntilItsPresentationCompletes() async throws {
        let presentationStarted = self.expectation(description: "Ad presentation starts")
        var adCompletion: AdPresentationCompletion?
        var presenter: MockAdPresenter? = MockAdPresenter()
        weak var weakPresenter = presenter
        presenter?.onPresent = { completion in
            adCompletion = completion
            presentationStarted.fulfill()
        }
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedAd(Self.adStep()) },
            workflowPresenter: MockWorkflowPresenter()
        )
        manager.adPresenter = presenter

        let execution = Task {
            try await manager.executeCheckpoint(identifier: "level_complete", params: .init())
        }
        await self.fulfillment(of: [presentationStarted], timeout: 1)

        manager.adPresenter = nil
        presenter = nil
        XCTAssertNotNil(weakPresenter, "The pending presentation should keep the presenter alive")

        adCompletion?(.shown)
        guard case .completed(customerInfo: .none) = try await execution.value else {
            return XCTFail("Expected a completed execution")
        }
        adCompletion = nil
        XCTAssertNil(weakPresenter, "The presenter should be released once its presentation completes")
    }

    func testGlobalPaywallPresenterIsCapturedBeforeCheckpointResolution() async throws {
        let resolutionStarted = self.expectation(description: "Checkpoint resolution starts")
        var resolutionContinuation: CheckedContinuation<CheckpointResolution, Never>?
        let initialPresenter = MockPaywallPresenter()
        let replacementPresenter = MockPaywallPresenter()
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                await withCheckedContinuation { continuation in
                    resolutionContinuation = continuation
                    resolutionStarted.fulfill()
                }
            }
        )
        manager.paywallPresenter = initialPresenter

        let checkpoint = Task {
            try await manager.executeCheckpoint(identifier: "onboarding", params: .init())
        }
        await self.fulfillment(of: [resolutionStarted], timeout: 1)
        manager.paywallPresenter = replacementPresenter
        resolutionContinuation?.resume(
            returning: .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil)
        )
        _ = try await checkpoint.value

        XCTAssertEqual(initialPresenter.callCount, 1)
        XCTAssertEqual(replacementPresenter.callCount, 0)
    }

    func testResolvedOfferingUsesDefaultPaywallPresenterWithoutAnOverride() async throws {
        let defaultPresenter = MockDefaultPaywallPresenter(result: .closed)
        var customerInfoSynchronizerCallCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            defaultPaywallPresenter: defaultPresenter,
            customerInfoSynchronizer: {
                customerInfoSynchronizerCallCount += 1
                return try Self.customerInfo(activeEntitlements: [])
            }
        )

        let execution = try await manager.executeCheckpoint(identifier: "onboarding", params: .init())

        guard case .completed = execution else {
            return XCTFail("Expected the default presenter to use the shared completion path")
        }
        XCTAssertEqual(defaultPresenter.receivedParams?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(defaultPresenter.receivedParams?.offering.identifier, "offering-id")
        XCTAssertEqual(customerInfoSynchronizerCallCount, 1)
    }

    func testDefaultOfferingPurchaseOrRestoreUsesTheEntitlementBaselineReadBeforeTheFlow() async throws {
        let terminalCustomerInfo = try Self.customerInfo(activeEntitlements: ["premium", "pro"])
        let defaultPresenter = MockDefaultPaywallPresenter(result: .continued)
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            defaultPaywallPresenter: defaultPresenter,
            customerInfoProvider: { try Self.customerInfo(activeEntitlements: ["pro"]) },
            customerInfoSynchronizer: { terminalCustomerInfo }
        )

        let result = await manager.checkpointForCallback(identifier: "restore", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
    }

    func testDefaultPaywallPresenterNavigatedBackSuppressesCheckpointCallback() async {
        var customerInfoSynchronizerCallCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            defaultPaywallPresenter: MockDefaultPaywallPresenter(result: .navigatedBack),
            customerInfoSynchronizer: {
                customerInfoSynchronizerCallCount += 1
                return try Self.customerInfo(activeEntitlements: [])
            }
        )

        let result = await manager.checkpointForCallback(identifier: "onboarding", params: .init())

        guard case .suppressed = result else {
            return XCTFail("Expected a backed-out default presentation to suppress the callback")
        }
        XCTAssertEqual(customerInfoSynchronizerCallCount, 0)
    }

    func testNavigatedBackSuppressesCheckpointCallback() async {
        var customerInfoSynchronizerCallCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: {
                customerInfoSynchronizerCallCount += 1
                return try Self.customerInfo(activeEntitlements: ["premium"])
            }
        )

        let result = await manager.checkpointForCallback(
            identifier: "onboarding",
            params: .init(paywallPresenter: { _, completion in completion(.navigatedBack) })
        )

        guard case .suppressed = result else {
            return XCTFail("Expected a backed-out presentation to suppress the callback")
        }
        XCTAssertEqual(customerInfoSynchronizerCallCount, 0)
    }

    func testContinueReturnsCustomerStateAndEverythingObtainedDuringTheFlow() async throws {
        let product = Self.storeProduct(identifier: "premium-product")
        let terminalCustomerInfo = try Self.customerInfo(
            activeEntitlements: ["premium", "pro"],
            purchaseDatesByProductId: ["premium-product": Date(timeIntervalSince1970: 10)]
        )
        var customerInfoSynchronizerCallCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                .matchedOffering(Self.offering(products: [product]), traceID: "trace_id", onPresented: nil)
            },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { try Self.customerInfo(activeEntitlements: ["pro"]) },
            customerInfoSynchronizer: {
                customerInfoSynchronizerCallCount += 1
                return terminalCustomerInfo
            }
        )

        let result = await manager.checkpointForCallback(
            identifier: "onboarding",
            params: .init(paywallPresenter: { _, completion in completion(.continued) })
        )

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        let flowResult = try XCTUnwrap(checkpointResult.flow)
        let obtainedEntitlement = try XCTUnwrap(flowResult.obtainedEntitlement("premium"))
        let obtainedProduct = try XCTUnwrap(flowResult.obtainedProduct("premium-product"))

        XCTAssertEqual(checkpointResult.customer, terminalCustomerInfo)
        XCTAssertEqual(flowResult.obtainedEntitlements, [obtainedEntitlement])
        XCTAssertEqual(obtainedEntitlement.entitlementInfo.identifier, "premium")
        XCTAssertEqual(flowResult.obtainedProducts, [obtainedProduct])
        XCTAssertEqual(obtainedProduct.product.productIdentifier, "premium-product")

        XCTAssertTrue(flowResult.didObtainEntitlement("premium"))
        XCTAssertFalse(flowResult.didObtainEntitlement("unknown"))
        XCTAssertTrue(flowResult.didObtainProduct("premium-product"))
        XCTAssertFalse(flowResult.didObtainProduct("unknown"))

        XCTAssertNil(flowResult.obtainedEntitlement("unknown"))
        XCTAssertNil(flowResult.obtainedProduct("unknown"))

        XCTAssertEqual(checkpointResult.obtainedEntitlement("premium"), obtainedEntitlement)
        XCTAssertNil(checkpointResult.obtainedEntitlement("unknown"))
        XCTAssertTrue(checkpointResult.didObtainEntitlement("premium"))
        XCTAssertFalse(checkpointResult.didObtainEntitlement("unknown"))
        XCTAssertEqual(checkpointResult.obtainedProduct("premium-product"), obtainedProduct)
        XCTAssertNil(checkpointResult.obtainedProduct("unknown"))
        XCTAssertTrue(checkpointResult.didObtainProduct("premium-product"))
        XCTAssertFalse(checkpointResult.didObtainProduct("unknown"))
        XCTAssertEqual(customerInfoSynchronizerCallCount, 1)
    }

    func testWorkflowCompletionReportsTheProductsItsOfferingsSold() async throws {
        let monthly = Self.storeProduct(identifier: "monthly")
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(
            customerInfo: try Self.customerInfo(
                activeEntitlements: ["pro"],
                purchaseDatesByProductId: [
                    "monthly": Date(timeIntervalSince1970: 10),
                    "lifetime": Date(timeIntervalSince1970: 10)
                ]
            )
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow(products: [monthly])) },
            workflowPresenter: executor,
            cachedCustomerInfoProvider: { try? Self.customerInfo(activeEntitlements: []) }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts.map(\.product.productIdentifier), ["monthly"])
        XCTAssertTrue(checkpointResult.didObtainProduct("monthly"))
        XCTAssertFalse(checkpointResult.didObtainProduct("lifetime"))
    }

    func testWorkflowCompletionExcludesProductsFromUnreferencedOfferings() async throws {
        let monthly = Self.storeProduct(identifier: "monthly")
        let unrelated = Self.storeProduct(identifier: "unrelated")
        let executor = MockWorkflowPresenter()
        executor.execution = .completed(
            customerInfo: try Self.customerInfo(
                activeEntitlements: ["pro"],
                purchaseDatesByProductId: [
                    "monthly": Date(timeIntervalSince1970: 10),
                    "unrelated": Date(timeIntervalSince1970: 10)
                ]
            )
        )
        let workflow = Self.workflow(
            products: [monthly], extraOfferings: [Self.offering(identifier: "other", products: [unrelated])]
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(workflow) },
            workflowPresenter: executor,
            customerInfoProvider: { try Self.customerInfo(activeEntitlements: []) }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts.map(\.product.productIdentifier), ["monthly"])
        XCTAssertFalse(checkpointResult.didObtainProduct("unrelated"))
    }

    func testDismissedWorkflowExcludesRestoredProductsFromUnreferencedOfferings() async throws {
        let unrelated = Self.storeProduct(identifier: "unrelated")
        let restoredCustomerInfo = try Self.customerInfo(
            activeEntitlements: ["other"],
            purchaseDatesByProductId: ["unrelated": Date(timeIntervalSince1970: 10)]
        )
        let workflow = Self.workflow(
            products: [Self.storeProduct(identifier: "monthly")],
            extraOfferings: [Self.offering(identifier: "other", products: [unrelated])]
        )
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(workflow) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { try Self.customerInfo(activeEntitlements: []) },
            cachedCustomerInfoProvider: { restoredCustomerInfo }
        )

        let result = await manager.checkpointForCallback(identifier: "soft_paywall", params: .init())

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.customer, restoredCustomerInfo)
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts, [])
        XCTAssertFalse(checkpointResult.didObtainProduct("unrelated"))
    }

    func testCustomerInfoSynchronizationFailurePresentsErrorThenReturnsTheLatestKnownCustomer() async throws {
        let expectedError = NSError(domain: "test", code: 42)
        let product = Self.storeProduct(identifier: "premium-product")
        let customerInfoBefore = try Self.customerInfo(activeEntitlements: ["pro"])
        let cachedCustomerInfo = try Self.customerInfo(
            activeEntitlements: ["premium", "pro"],
            purchaseDatesByProductId: ["premium-product": Date(timeIntervalSince1970: 10)]
        )
        let errorPresented = self.expectation(description: "Error is presented")
        var errorPresentationParams: ErrorPresentationParams?
        var errorPresentationCompletion: ErrorPresentationCompletion?
        var checkpointCompleted = false
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in
                .matchedOffering(Self.offering(products: [product]), traceID: "trace_id", onPresented: nil)
            },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoProvider: { customerInfoBefore },
            cachedCustomerInfoProvider: { cachedCustomerInfo },
            customerInfoSynchronizer: { throw expectedError }
        )

        let checkpoint = Task { @MainActor in
            let result = await manager.checkpointForCallback(
                identifier: "onboarding",
                params: .init(
                    paywallPresenter: { _, completion in completion(.continued) },
                    errorPresenter: { params, completion in
                        errorPresentationParams = params
                        errorPresentationCompletion = completion
                        errorPresented.fulfill()
                    }
                )
            )
            checkpointCompleted = true
            return result
        }

        await self.fulfillment(of: [errorPresented], timeout: 1)
        XCTAssertFalse(checkpointCompleted)
        XCTAssertEqual(errorPresentationParams?.checkpointIdentifier, "onboarding")
        XCTAssertEqual(errorPresentationParams?.error as NSError?, expectedError)
        XCTAssertEqual(errorPresentationParams?.kind, .flowResultSyncFailed)

        errorPresentationCompletion?.complete()
        errorPresentationCompletion?.complete()
        let result = await checkpoint.value

        guard case let .completed(checkpointResult) = result else {
            return XCTFail("Expected a completed callback")
        }
        XCTAssertEqual(checkpointResult.customer, cachedCustomerInfo)
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
        XCTAssertEqual(checkpointResult.flow?.obtainedProducts.map(\.product.productIdentifier), ["premium-product"])
        XCTAssertTrue(checkpointCompleted)
    }

    func testOnlyFirstPresenterCompletionSynchronizesCustomerInfo() async throws {
        let presentationStarted = self.expectation(description: "Custom presentation starts")
        let synchronizationStarted = self.expectation(description: "Customer info synchronization starts")
        var presenterCompletion: PaywallPresentationCompletion?
        var synchronizationContinuation: CheckedContinuation<CustomerInfo, Error>?
        var customerInfoSynchronizerCallCount = 0
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: {
                customerInfoSynchronizerCallCount += 1
                synchronizationStarted.fulfill()
                return try await withCheckedThrowingContinuation { continuation in
                    synchronizationContinuation = continuation
                }
            }
        )

        let checkpoint = Task {
            await manager.checkpointForCallback(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in
                    presenterCompletion = completion
                    presentationStarted.fulfill()
                })
            )
        }
        await self.fulfillment(of: [presentationStarted], timeout: 1)

        presenterCompletion?(.continued)
        await self.fulfillment(of: [synchronizationStarted], timeout: 1)
        presenterCompletion?(.continued)
        presenterCompletion?(.navigatedBack)

        XCTAssertEqual(customerInfoSynchronizerCallCount, 1)
        synchronizationContinuation?.resume(
            returning: try Self.customerInfo(activeEntitlements: ["premium"])
        )

        guard case let .completed(checkpointResult) = await checkpoint.value else {
            return XCTFail("Expected the first completion to finish the checkpoint")
        }
        XCTAssertEqual(checkpointResult.flow?.obtainedEntitlements.map(\.entitlementInfo.identifier), ["premium"])
    }

    func testStalePresenterCompletionCannotReleaseReplacementPresentation() async throws {
        let firstStarted = self.expectation(description: "First custom presentation starts")
        let replacementStarted = self.expectation(description: "Replacement custom presentation starts")
        var firstCompletion: PaywallPresentationCompletion?
        var replacementCompletion: PaywallPresentationCompletion?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: { try Self.customerInfo(activeEntitlements: []) }
        )

        let first = Task {
            try await manager.executeCheckpoint(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in
                    firstCompletion = completion
                    firstStarted.fulfill()
                })
            )
        }
        await self.fulfillment(of: [firstStarted], timeout: 1)
        firstCompletion?(.continued)
        _ = try await first.value

        let replacement = Task {
            try await manager.executeCheckpoint(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in
                    replacementCompletion = completion
                    replacementStarted.fulfill()
                })
            )
        }
        await self.fulfillment(of: [replacementStarted], timeout: 1)

        firstCompletion?(.navigatedBack)

        do {
            _ = try await manager.executeCheckpoint(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in completion(.navigatedBack) })
            )
            XCTFail("Expected the replacement presentation to keep owning the slot")
        } catch {
            XCTAssertEqual((error as NSError).code, ErrorCode.operationAlreadyInProgressForProductError.rawValue)
        }

        replacementCompletion?(.navigatedBack)
        guard case .backedOut = try await replacement.value else {
            return XCTFail("Expected the replacement presentation to back out")
        }
    }

    func testPresenterCompletionReleasesPresentationSlotBeforeSynchronizationCompletes() async throws {
        let presentationStarted = self.expectation(description: "Custom presentation starts")
        let synchronizationStarted = self.expectation(description: "Customer info synchronization starts")
        var presenterCompletion: PaywallPresentationCompletion?
        var synchronizationContinuation: CheckedContinuation<CustomerInfo, Error>?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedOffering(Self.offering(), traceID: "trace_id", onPresented: nil) },
            workflowPresenter: MockWorkflowPresenter(),
            customerInfoSynchronizer: {
                synchronizationStarted.fulfill()
                return try await withCheckedThrowingContinuation { continuation in
                    synchronizationContinuation = continuation
                }
            }
        )

        let firstCheckpoint = Task {
            try await manager.executeCheckpoint(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in
                    presenterCompletion = completion
                    presentationStarted.fulfill()
                })
            )
        }
        await self.fulfillment(of: [presentationStarted], timeout: 1)
        presenterCompletion?(.continued)
        await self.fulfillment(of: [synchronizationStarted], timeout: 1)

        let secondResult: Result<CheckpointPresentationOutcome, Error>
        do {
            secondResult = .success(try await manager.executeCheckpoint(
                identifier: "onboarding",
                params: .init(paywallPresenter: { _, completion in completion(.navigatedBack) })
            ))
        } catch {
            secondResult = .failure(error)
        }

        synchronizationContinuation?.resume(
            returning: try Self.customerInfo(activeEntitlements: ["premium"])
        )
        _ = try await firstCheckpoint.value

        guard case .success(.backedOut) = secondResult else {
            return XCTFail("Expected another checkpoint to present while customer information synchronizes")
        }
    }

    func testResolutionErrorIsForwarded() async {
        let expectedError = NSError(domain: "test", code: 42)
        let manager = CheckpointsManager { _, _ in throw expectedError }

        do {
            _ = try await manager.executeCheckpoint(identifier: "f0rc3_3rr0r", params: .init())
            XCTFail("Expected checkpoint to throw")
        } catch {
            XCTAssertEqual(error as NSError, expectedError)
        }

    }

    func testPresentationErrorIsPresentedAndReturnsFailed() async throws {
        let expectedError = NSError(domain: "test", code: 42)
        let executor = MockWorkflowPresenter()
        executor.error = expectedError
        var presentedError: (any Error)?
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let outcome = try await manager.executeCheckpoint(
            identifier: "soft_paywall",
            params: .init(errorPresenter: { params, completion in
                presentedError = params.error
                completion.complete()
            })
        )

        guard case .failed = outcome else {
            return XCTFail("Expected a failed presentation outcome")
        }
        XCTAssertEqual(presentedError as NSError?, expectedError)
    }

    func testWorkflowStartupErrorKeepsPresentationSlotUntilErrorPresentationCompletes() async throws {
        let expectedError = NSError(domain: "test", code: 42)
        let errorPresented = self.expectation(description: "Error is presented")
        var errorPresentationCompletion: ErrorPresentationCompletion?
        let executor = MockWorkflowPresenter()
        executor.error = expectedError
        let manager = CheckpointsManager(
            resolveCheckpoint: { _, _ in .matchedWorkflow(Self.workflow()) },
            workflowPresenter: executor
        )

        let firstCheckpoint = Task {
            await manager.checkpointForCallback(
                identifier: "soft_paywall",
                params: .init(errorPresenter: { _, completion in
                    errorPresentationCompletion = completion
                    errorPresented.fulfill()
                })
            )
        }
        await self.fulfillment(of: [errorPresented], timeout: 1)

        do {
            _ = try await manager.executeCheckpoint(identifier: "soft_paywall", params: .init())
            XCTFail("Expected the error presentation to keep owning the presentation slot")
        } catch {
            XCTAssertEqual(
                (error as NSError).code,
                ErrorCode.operationAlreadyInProgressForProductError.rawValue
            )
        }

        errorPresentationCompletion?.complete()
        guard case .suppressed = await firstCheckpoint.value else {
            return XCTFail("Expected the failed presentation to suppress the callback")
        }
    }

    func testValidCheckpointIdentifierReachesResolutionLowercased() async throws {
        var resolvedIdentifiers: [String] = []
        let manager = CheckpointsManager { identifier, _ in
            resolvedIdentifiers.append(identifier)
            return .noAction(.noMatch)
        }
        _ = try await manager.executeCheckpoint(identifier: " \tA-1_b\n", params: .init())

        XCTAssertEqual(resolvedIdentifiers, ["a-1_b"])
    }

    func testInvalidCheckpointIdentifierIsLoggedWithoutResolution() async throws {
        let invalidIdentifier = " checkout😀"
        var resolutionCount = 0
        let manager = CheckpointsManager { _, _ in
            resolutionCount += 1
            return .noAction(.noMatch)
        }
        let execution = try await manager.executeCheckpoint(identifier: invalidIdentifier, params: .init())

        guard case .nothingPresented = execution else {
            return XCTFail("Expected nothing to be presented")
        }

        XCTAssertEqual(resolutionCount, 0)
        self.logger.verifyMessageWasLogged(
            CheckpointIdentifierValidator.invalidIdentifierLogMessage(invalidIdentifier),
            level: .error
        )
    }

    private static func offering(identifier: String = "offering-id", products: [StoreProduct] = []) -> Offering {
        return Offering(
            identifier: identifier,
            serverDescription: "Test offering",
            availablePackages: products.map { product in
                Package(
                    identifier: product.productIdentifier,
                    packageType: .custom,
                    storeProduct: product,
                    offeringIdentifier: identifier,
                    webCheckoutUrl: nil
                )
            },
            webCheckoutUrl: nil
        )
    }

    fileprivate static func customerInfo(
        activeEntitlements: [String],
        purchaseDatesByProductId: [String: Date] = [:]
    ) throws -> CustomerInfo {
        let infos = Dictionary(uniqueKeysWithValues: activeEntitlements.map { identifier in
            (
                identifier,
                EntitlementInfo(
                    identifier: identifier,
                    isActive: true,
                    willRenew: true,
                    periodType: .normal,
                    latestPurchaseDate: Date(timeIntervalSince1970: 0),
                    expirationDate: Date(timeIntervalSince1970: 4_102_444_800),
                    store: .appStore,
                    productIdentifier: "\(identifier)-product",
                    isSandbox: true,
                    ownershipType: .purchased
                )
            )
        })

        return CustomerInfo(
            entitlements: EntitlementInfos(entitlements: infos),
            purchaseDatesByProductId: purchaseDatesByProductId,
            allPurchasedProductIds: Set(purchaseDatesByProductId.keys),
            requestDate: Date(timeIntervalSince1970: 0),
            firstSeen: Date(timeIntervalSince1970: 0),
            originalAppUserId: "test-user"
        )
    }

    private static func adStep(
        adIdentifier: String = "test-ad-identifier",
        adFormat: AdFormat = .interstitial,
        rewardVerificationEnabled: Bool = true
    ) -> ResolvedAdStep {
        return ResolvedAdStep(
            adIdentifier: adIdentifier,
            mediator: MediatorName(rawValue: "admob"),
            adFormat: adFormat,
            rewardVerificationEnabled: rewardVerificationEnabled
        )
    }

    /// A shown ad completes the checkpoint with no customer information of its own.
    private static func adWasShown(_ execution: CheckpointPresentationOutcome) -> Bool {
        guard case .completed(customerInfo: .none) = execution else { return false }
        return true
    }

    private static func storeProduct(identifier: String) -> StoreProduct {
        return TestStoreProduct(
            localizedTitle: identifier,
            price: 1.99,
            currencyCode: "USD",
            localizedPriceString: "$1.99",
            productIdentifier: identifier,
            productType: .nonConsumable,
            localizedDescription: identifier,
            locale: Locale(identifier: "en_US")
        ).toStoreProduct()
    }

    private static func workflow(
        products: [StoreProduct] = [],
        extraOfferings: [Offering] = [],
        traceID: String = UUID().uuidString
    ) -> ResolvedCheckpointWorkflow {
        let offering = Self.offering(products: products)
        var step = WorkflowStep(id: "step-id", type: "screen", screenId: nil)
        step.paramValues = ["offering_identifier": .string(offering.identifier)]
        return ResolvedCheckpointWorkflow(
            workflow: PublishedWorkflow(
                id: "workflow-id",
                displayName: "Test",
                initialStepId: "step-id",
                singleStepFallbackId: nil,
                steps: ["step-id": step],
                screens: [:]
            ),
            uiConfig: .empty,
            offerings: .preview(offerings: [offering] + extraOfferings),
            traceId: traceID
        )
    }

}

#if os(iOS) && !targetEnvironment(macCatalyst)
@MainActor
@available(iOS 15.0, *)
private func verifyCheckpointCallForms(
    purchases: Purchases,
    scene: UIWindowScene,
    listener: CheckpointListener
) {
    purchases.checkpoint("onboarding") { _ in }
    purchases.checkpoint("onboarding", listener: listener) { _ in }
    purchases.checkpoint("onboarding", in: scene) { _ in }
    purchases.checkpoint("onboarding", in: scene, listener: listener) { _ in }
}
#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension CheckpointsManager {

    func checkpointForCallback(
        identifier: String,
        params: CheckpointCallParams,
        listener: CheckpointListener? = nil
    ) async -> CheckpointCallbackResult {
        let invocation = CheckpointInvocation(identifier: identifier, params: params, listener: listener, onEnd: nil)
        defer { invocation.end() }
        return await self.checkpointForCallback(invocation)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManagerTests {

    static var errorPresentationParams: ErrorPresentationParams {
        return .init(
            checkpointIdentifier: "test_checkpoint",
            error: NSError(domain: "test", code: 1),
            customVariables: [:],
            kind: .flowActionFailed,
            presentationContext: nil
        )
    }

    static var errorPresentationCompletion: ErrorPresentationCompletion {
        return .init {}
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension CheckpointsManager {

    convenience init(
        resolveCheckpoint: @escaping (String, CheckpointCallParams) async throws -> CheckpointResolution
    ) {
        self.init(
            appUserIDProvider: { "test-user" },
            resolveCheckpoint: resolveCheckpoint,
            customerInfoProvider: { try CheckpointsManagerTests.customerInfo(activeEntitlements: []) }
        )
    }

    convenience init(
        resolveCheckpoint: @escaping (String, CheckpointCallParams) async throws -> CheckpointResolution,
        workflowPresenter: WorkflowPresenterType,
        defaultPaywallPresenter: PaywallPresenter? = nil,
        customerInfoProvider: @escaping CustomerInfoProvider = {
            try CheckpointsManagerTests.customerInfo(activeEntitlements: [])
        },
        cachedCustomerInfoProvider: @escaping @MainActor () -> CustomerInfo? = { nil },
        customerInfoSynchronizer: @escaping CustomerInfoSynchronizer = { throw CancellationError() },
        currentAppUserID: @escaping @MainActor () -> String? = { "test-user" }
    ) {
        let checkpointPresenter: CheckpointPresenter
        if let defaultPaywallPresenter {
            checkpointPresenter = CheckpointPresenter(
                workflowPresenter: workflowPresenter,
                defaultPaywallPresenter: defaultPaywallPresenter,
                customerInfoSynchronizer: customerInfoSynchronizer
            )
        } else {
            checkpointPresenter = CheckpointPresenter(
                workflowPresenter: workflowPresenter,
                cachedCustomerInfoProvider: cachedCustomerInfoProvider,
                customerInfoSynchronizer: customerInfoSynchronizer
            )
        }
        self.init(
            appUserIDProvider: currentAppUserID,
            resolveCheckpoint: resolveCheckpoint,
            customerInfoProvider: customerInfoProvider,
            checkpointPresenter: checkpointPresenter,
            cachedCustomerInfoProvider: cachedCustomerInfoProvider
        )
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MockWorkflowPresenter: WorkflowPresenterType {

    var onPresent: ((WorkflowPresentationRequest) async throws -> Void)?
    var execution: CheckpointPresentationOutcome = .completed(customerInfo: nil)
    var error: Error?
    var beforeReturning: ((WorkflowPresentationRequest) async -> Void)?
    private(set) var presentations: [WorkflowPresentationRequest] = []

    func present(
        _ presentation: WorkflowPresentationRequest
    ) async throws -> CheckpointPresentationOutcome {
        self.presentations.append(presentation)
        try await self.onPresent?(presentation)
        await self.beforeReturning?(presentation)
        if let error {
            throw error
        }
        return self.execution
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MockPaywallPresenter: PaywallPresenter {

    private(set) var callCount = 0
    private(set) var receivedParams: PaywallPresentationParams?
    /// Runs before the presentation completes with `.continued`.
    var onPresent: ((PaywallPresentationParams) -> Void)?
    /// Replaces the default completion when set.
    var handler: PaywallPresentationHandler?

    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        self.callCount += 1
        self.receivedParams = params
        if let handler = self.handler { return handler(params, completion) }
        self.onPresent?(params)
        completion(.continued)
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class PaywallPresenterOwner {

    var params: PaywallPresentationParams?

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MockErrorPresenter: ErrorPresenter {

    private(set) var callCount = 0

    func present(params: ErrorPresentationParams, completion: ErrorPresentationCompletion) {
        self.callCount += 1
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MockAdPresenter: AdPresenter {

    private(set) var callCount = 0
    private(set) var receivedParams: AdPresentationParams?
    var result: AdPresentationResult = .shown
    /// When set, the presentation stays pending and the completion is handed over instead of being called.
    var onPresent: ((@escaping AdPresentationCompletion) -> Void)?

    func present(
        params: AdPresentationParams,
        completion: @escaping AdPresentationCompletion
    ) {
        self.callCount += 1
        self.receivedParams = params
        if let onPresent = self.onPresent {
            onPresent(completion)
        } else {
            completion(self.result)
        }
    }

}

/// Completes asynchronously, like a real presenter would.
@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class FormatAwareAdPresenter: AdPresenter {

    private(set) var receivedParams: [AdPresentationParams] = []
    var failNextPresentation: NSError?

    func present(
        params: AdPresentationParams,
        completion: @escaping AdPresentationCompletion
    ) {
        self.receivedParams.append(params)
        let error = self.failNextPresentation
        self.failNextPresentation = nil

        Task { @MainActor in
            await Task.yield()
            if let error {
                completion(.failed(error: error))
            } else {
                completion(.shown)
            }
        }
    }

}

@MainActor
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MockDefaultPaywallPresenter: PaywallPresenter {

    let result: PaywallPresentationResult?
    var onPresent: (() -> Void)?
    private(set) var receivedParams: PaywallPresentationParams?

    init(result: PaywallPresentationResult?) {
        self.result = result
    }

    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        self.receivedParams = params
        self.onPresent?()
        if let result {
            completion(result)
        }
    }
}
