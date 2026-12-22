//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallViewTests.swift

import AVFoundation
import AVKit
import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class WorkflowPaywallViewTests: TestCase, WorkflowPaywallTestFixtures {

#if os(iOS)
    @MainActor
    func testCarouselPausesAndResumesWithWorkflowPage() async throws {
        let uiConfig = UIConfigProvider(uiConfig: PreviewUIConfig.make())
        let pages = Array(repeating: PaywallComponent.StackComponent(components: []), count: 3)
        let carousel = CarouselComponentViewModel(
            localizationProvider: .init(locale: .current, localizedStrings: [:]),
            uiConfigProvider: uiConfig,
            component: .init(pages: pages, loop: true, autoAdvance: .init(
                msTimePerPage: 150, msTransitionTime: 0, transitionType: .slide
            )),
            pageStackViewModels: pages.map {
                StackComponentViewModel(component: $0, viewModels: [], badgeViewModels: [], uiConfigProvider: uiConfig)
            }
        )
        let view = CarouselComponentView(viewModel: carousel, onDismiss: {})
            .environmentObject(PackageContext(package: nil, variableContext: .init(packages: [])))
            .environmentObject(IntroOfferEligibilityContext(introEligibilityChecker: BaseSnapshotTest.eligibleChecker))
            .environmentObject(PaywallPromoOfferCache(subscriptionHistoryTracker: SubscriptionHistoryTracker()))
        let controller = UIHostingController(rootView: view.environment(\.isPaywallPageActive, true))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        await expect(carousel.lastVisiblePageIndex).toEventually(equal(1))
        controller.rootView = view.environment(\.isPaywallPageActive, false)
        controller.view.layoutIfNeeded()
        let pausedPage = try XCTUnwrap(carousel.lastVisiblePageIndex)
        await expect(carousel.lastVisiblePageIndex).toAlways(equal(pausedPage), until: .milliseconds(500))

        controller.rootView = view.environment(\.isPaywallPageActive, true)
        await expect(carousel.lastVisiblePageIndex).toEventuallyNot(equal(pausedPage))
    }

    @MainActor
    func testVideoWithoutControlsPausesAndResumesWithWorkflowPage() async throws {
        try await self.assertVideoPausesAndResumesWithWorkflowPage(showControls: false)
    }

    @MainActor
    func testVideoWithControlsPausesAndResumesWithWorkflowPage() async throws {
        try await self.assertVideoPausesAndResumesWithWorkflowPage(showControls: true)
    }

    @MainActor
    func testLoopingVideoWithControlsStaysPausedOnInactiveWorkflowPage() async throws {
        try await self.assertVideoPausesAndResumesWithWorkflowPage(showControls: true, loop: true)
    }

    @MainActor
    func testLoopingVideoWithoutControlsStaysPausedOnInactiveWorkflowPage() async throws {
        try await self.assertVideoPausesAndResumesWithWorkflowPage(showControls: false, loop: true)
    }

    @MainActor
    private func withVideoPaywall(
        showControls: Bool,
        loop: Bool = false,
        body: (UIHostingController<AnyView>, UIWindow, WorkflowPageActivation, AVPlayer) async throws -> Void
    ) async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("workflow-video-\(UUID().uuidString).mp4")
        try await Self.writePlaybackTestVideo(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var screenJSON = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(Self.makeScreenJSON().utf8)
        ) as? [String: Any])
        var config = try XCTUnwrap(screenJSON["components_config"] as? [String: Any])
        var base = try XCTUnwrap(config["base"] as? [String: Any])
        var stack = try XCTUnwrap(base["stack"] as? [String: Any])
        stack["components"] = [[
            "type": "video", "id": "video", "auto_play": true,
            "mute_audio": false, "loop": loop, "show_controls": showControls,
            "source": ["light": ["url": url.absoluteString, "width": 32, "height": 32]],
            "size": ["width": ["type": "fixed", "value": 100],
                     "height": ["type": "fixed", "value": 100]],
            "fit_mode": "fit", "margin": [:], "padding": [:]
        ]] as [[String: Any]]
        base["stack"] = stack
        config["base"] = base
        screenJSON["components_config"] = config
        let context = try Self.makeContext(
            singleStepFallbackId: nil,
            initialScreenJSON: XCTUnwrap(String(
                data: JSONSerialization.data(withJSONObject: screenJSON),
                encoding: .utf8
            ))
        )
        let screen = try XCTUnwrap(context.workflow.screens["screen_initial"])
        let activation = WorkflowPageActivation(isActive: true)
        let view = WorkflowPageActivationHost(
            activation: activation,
            paywallComponents: WorkflowScreenMapper.toPaywallComponents(screen: screen, uiConfig: context.uiConfig),
            offering: context.initialOffering,
            purchaseHandler: .mock(),
            traceId: "video-reproduction"
        )
        let controller = UIHostingController(rootView: AnyView(view))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        await expect(Self.player(in: controller)?.rate).toEventually(equal(1), timeout: .seconds(8))
        let videoPlayer = try XCTUnwrap(Self.player(in: controller))
        XCTAssertFalse(videoPlayer.isMuted)
        await videoPlayer.seek(to: CMTime(seconds: 5, preferredTimescale: 600))
        try await body(controller, window, activation, videoPlayer)
    }

    @MainActor
    func testVideoWithControlsPausesWhenRetainedPaywallDisappears() async throws {
        for loop in [false, true] {
            try await self.assertVideoPausesWhenRetainedPaywallDisappears(showControls: true, loop: loop)
        }
    }

    @MainActor
    func testVideoWithoutControlsPausesWhenRetainedPaywallDisappears() async throws {
        for loop in [false, true] {
            try await self.assertVideoPausesWhenRetainedPaywallDisappears(showControls: false, loop: loop)
        }
    }

    @MainActor
    private func assertVideoPausesWhenRetainedPaywallDisappears(showControls: Bool, loop: Bool) async throws {
        try await self.withVideoPaywall(
            showControls: showControls,
            loop: loop
        ) { controller, window, _, videoPlayer in
            window.rootViewController = UIViewController()
            await expect(videoPlayer.rate).toEventually(equal(0), timeout: .seconds(2))
            let pausedTime = videoPlayer.currentTime().seconds
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            await expect(videoPlayer.rate).toAlways(equal(0), until: .milliseconds(200))

            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification,
                                            object: videoPlayer.currentItem)
            XCTAssertEqual(videoPlayer.rate, 0)

            window.rootViewController = controller
            await expect(videoPlayer.rate).toEventually(equal(1), timeout: .seconds(2))
            XCTAssertTrue(Self.player(in: controller) === videoPlayer)
            if !loop {
                XCTAssertGreaterThanOrEqual(videoPlayer.currentTime().seconds, pausedTime)
            }

            videoPlayer.pause()
            window.rootViewController = UIViewController()
            await Task.yield()
            window.rootViewController = controller
            await expect(videoPlayer.rate).toAlways(equal(0), until: .milliseconds(200))
        }
    }

    @MainActor
    private func assertVideoPausesAndResumesWithWorkflowPage(showControls: Bool, loop: Bool = false) async throws {
        try await self.withVideoPaywall(
            showControls: showControls,
            loop: loop
        ) { controller, _, activation, videoPlayer in
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            activation.isActive = false
            await expect(videoPlayer.rate).toEventually(equal(0), timeout: .seconds(2))
            let pausedTime = videoPlayer.currentTime().seconds
            NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
            XCTAssertEqual(videoPlayer.rate, 0)
            activation.isActive = true
            await expect(videoPlayer.rate).toEventually(equal(1), timeout: .seconds(2))
            XCTAssertTrue(Self.player(in: controller) === videoPlayer)
            XCTAssertGreaterThanOrEqual(videoPlayer.currentTime().seconds, pausedTime)
            videoPlayer.pause()
            activation.isActive = false
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            activation.isActive = true
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(videoPlayer.rate, 0)
            activation.isActive = false
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            NotificationCenter.default.post(name: AVPlayerItem.didPlayToEndTimeNotification,
                                            object: videoPlayer.currentItem)
            XCTAssertEqual(videoPlayer.rate, 0)
            activation.isActive = true
            await expect(videoPlayer.rate).toAlways(equal(0), until: .milliseconds(200))
            videoPlayer.play()
            await expect(videoPlayer.rate).toEventually(equal(1), timeout: .seconds(2))
            controller.rootView = AnyView(EmptyView())
            await expect(videoPlayer.rate).toEventually(equal(0), timeout: .seconds(2))
        }
    }

    @MainActor
    private static func player(in controller: UIViewController) -> AVPlayer? {
        if let player = (controller as? AVPlayerViewController)?.player { return player }
        return controller.children.compactMap { player(in: $0) }.first ?? player(in: controller.view.layer)
    }

    @MainActor
    private static func player(in layer: CALayer) -> AVPlayer? {
        if let player = (layer as? AVPlayerLayer)?.player { return player }
        return layer.sublayers?.compactMap { player(in: $0) }.first
    }

    @MainActor
    private static func writePlaybackTestVideo(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 32,
            AVVideoHeightKey: 32
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 32, 32, kCVPixelFormatType_32ARGB, nil, &buffer),
                       kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        memset(CVPixelBufferGetBaseAddress(pixelBuffer), 0, CVPixelBufferGetDataSize(pixelBuffer))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        for seconds in [0, 30] {
            await expect(input.isReadyForMoreMediaData).toEventually(beTrue())
            let time = CMTime(seconds: Double(seconds), preferredTimescale: 1)
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: time))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

#endif

    func testDismissalActionDismissesWorkflowAfterPurchaseEvenWhenBackNavigationIsAvailable() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: true,
            hasPurchasedInSession: true
        )

        expect(action) == .dismissWorkflow(.close)
    }

    func testDismissalActionNavigatesBackWhenPurchaseHasNotCompleted() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: true,
            hasPurchasedInSession: false
        )

        expect(action) == .navigateBack
    }

    func testDismissalActionDismissesWorkflowAtRootStep() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: false,
            hasPurchasedInSession: false
        )

        expect(action) == .dismissWorkflow(.close)
    }

    func testDismissalActionDismissesWorkflowAtRootStepAfterPurchase() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: false,
            hasPurchasedInSession: true
        )

        expect(action) == .dismissWorkflow(.close)
    }

    func testDismissalActionNavigatesWithinWorkflowWhenNavigatingBackFromADeeperStep() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: true,
            hasPurchasedInSession: false,
            dismissalReason: .navigatedBack
        )

        expect(action) == .navigateBack
    }

    func testDismissalActionDismissesAsNavigatedBackAtInitialStep() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: false,
            hasPurchasedInSession: false,
            dismissalReason: .navigatedBack
        )

        expect(action) == .dismissWorkflow(.navigatedBack)
    }

    func testDismissalActionDismissesNormallyAfterPurchaseWhenNavigatingBackFromInitialStep() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: false,
            hasPurchasedInSession: true,
            dismissalReason: .navigatedBack
        )

        expect(action) == .dismissWorkflow(.close)
    }

    func testHasCompletedInSessionTrueAfterPurchase() {
        expect(WorkflowPaywallView.hasCompletedInSession(
            hasPurchasedInSession: true,
            hasCompletedWorkflowInSession: false
        )) == true
    }

    func testHasCompletedInSessionTrueAfterWorkflowCompletionSignal() {
        expect(WorkflowPaywallView.hasCompletedInSession(
            hasPurchasedInSession: false,
            hasCompletedWorkflowInSession: true
        )) == true
    }

    func testHasCompletedInSessionFalseAfterRestoreWithoutCompletionSignal() {
        // Raw restore success is not enough to complete a workflow. The presenter marks completion
        // only when restore actually dismisses the paywall.
        expect(WorkflowPaywallView.hasCompletedInSession(
            hasPurchasedInSession: false,
            hasCompletedWorkflowInSession: false
        )) == false
    }

    func testHasCompletedInSessionFalseWhenNeitherPurchasedNorRestored() {
        // Plain dismissal with nothing restored is an abandonment.
        expect(WorkflowPaywallView.hasCompletedInSession(
            hasPurchasedInSession: false,
            hasCompletedWorkflowInSession: false
        )) == false
    }

    func testPresentationErrorForInitialStepWithUnavailableOffering() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: nil,
            initialScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )

        let error = WorkflowPaywallView.presentationError(
            for: context.workflow.initialStepId,
            in: context
        )

        expect(error?.code) == ErrorCode.configurationError.rawValue
        expect(error?.localizedDescription) == Self.offeringNotFoundMessage(stepID: "step_initial")
    }

    func testPresentationErrorForReachedSecondStepWithUnavailableOffering() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )

        let error = WorkflowPaywallView.presentationError(for: "step_terminal", in: context)

        expect(error?.code) == ErrorCode.configurationError.rawValue
        expect(error?.localizedDescription) == Self.offeringNotFoundMessage(stepID: "step_terminal")
    }

    func testPresentationErrorForReachedStepWithoutScreen() throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)

        // `step_placeholder` models a trigger target whose screen cannot be resolved. It must be
        // rejected before the navigator moves away from the currently-rendered initial step.
        let error = WorkflowPaywallView.presentationError(for: "step_placeholder", in: context)

        expect(error?.code) == ErrorCode.configurationError.rawValue
        expect(error?.localizedDescription) == "Step 'step_placeholder' has no screen_id in workflow 'wf_test'."
    }

    func testPresentationErrorIsNilForRenderableInitialStep() throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)

        expect(WorkflowPaywallView.presentationError(for: context.workflow.initialStepId, in: context)).to(beNil())
    }

    // Dismissing a built-in navigation error restores the active workflow state.
    func testDismissingBuiltInNavigationErrorKeepsWorkflowActive() {
        var state = WorkflowPresentationState.displayingError(
            error: ErrorCode.configurationError as NSError,
            behavior: .keepCurrentScreen
        )

        state.updateError(nil)

        expect(state.error).to(beNil())
        expect(state.hasFailed) == false
    }

    // Dismissing a built-in terminal error leaves the workflow marked as failed.
    func testDismissingBuiltInTerminalErrorKeepsWorkflowFailed() {
        var state = WorkflowPresentationState.displayingError(
            error: ErrorCode.configurationError as NSError,
            behavior: .endFlow
        )

        state.updateError(nil)

        expect(state.error).to(beNil())
        expect(state.hasFailed) == true
    }

    func testWorkflowPackageOverridePrefersWorkflowValueOverPageDefault() {
        let defaultPackage = PaywallsV2View.effectiveDefaultPackage(
            pageDefaultPackage: TestData.monthlyPackage,
            workflowDefaultPackage: TestData.annualPackage
        )

        expect(defaultPackage?.identifier) == TestData.annualPackage.identifier
    }

}

// MARK: - workflowPackageContext tests

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    func testWorkflowPackageContextReturnsNilWhenNoFallbackStepId() throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        expect(context.workflowPackageContext).to(beNil())
    }

    func testWorkflowPackageContextReturnsNilWhenSingleStepFallbackIdPointsToMissingStep() throws {
        let context = try Self.makeContext(singleStepFallbackId: "nonexistent_step")
        expect(context.workflowPackageContext).to(beNil())
    }

    func testWorkflowPackageContextReturnsIsSelectedByDefaultPackage() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [
                (id: "$rc_monthly", isDefault: false),
                (id: "$rc_annual", isDefault: true)
            ]
        )
        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_annual"
        expect(context.workflowPackageContext?.packages.map(\.identifier)) == ["$rc_monthly", "$rc_annual"]
    }

    func testWorkflowPackageContextReturnsFirstPackageWhenNoneIsDefault() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [
                (id: "$rc_monthly", isDefault: false),
                (id: "$rc_annual", isDefault: false)
            ]
        )
        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_monthly"
        expect(context.workflowPackageContext?.packages.map(\.identifier)) == ["$rc_monthly", "$rc_annual"]
    }

    func testWorkflowPackageContextReturnsNilForPackagelessWorkflowStep() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: []
        )
        expect(context.workflowPackageContext).to(beNil())
    }

    func testWorkflowPackageContextReturnsDefaultPackageInsideStickyFooter() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            terminalScreenJSON: Self.makeStickyFooterScreenJSON(
                packages: [(id: "$rc_annual", isDefault: true)],
                offeringId: "offering_test"
            )
        )

        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_annual"
        expect(context.workflowPackageContext?.packages.map(\.identifier)) == ["$rc_annual"]
    }

    func testWorkflowPackageContextReturnsDefaultPackageInsideTabsCarousel() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            terminalScreenJSON: Self.makeTabsCarouselScreenJSON(
                packageID: "$rc_weekly",
                offeringId: "offering_test"
            )
        )

        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_weekly"
        expect(context.workflowPackageContext?.packages.map(\.identifier)) == ["$rc_weekly"]
    }

    func testPageWorkflowPackageContextUsesScreenPackagesInsteadOfFallbackPackages() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_monthly", isDefault: true)],
            initialScreenJSON: Self.makeScreenJSON(
                packages: [(id: "$rc_annual", isDefault: true)],
                offeringId: "offering_test"
            )
        )
        let pagePackageContext = context.packageContext(for: "step_initial")

        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_monthly"
        expect(pagePackageContext?.selectedPackage.identifier) == "$rc_annual"
        expect(pagePackageContext?.packages.map(\.identifier)) == ["$rc_annual"]
    }

    func testPageWorkflowPackageContextReturnsNilForPackagelessScreen() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_monthly", isDefault: true)]
        )

        expect(context.workflowPackageContext?.selectedPackage.identifier) == "$rc_monthly"
        expect(context.packageContext(for: "step_initial")).to(beNil())
    }

}

// MARK: - packageContext(for:) via WorkflowContext

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    func testPackageContextForStepWithOwnPackagesReturnsStepLocalPackages() throws {
        // Package-bearing step: step has its own package components.
        // packageContext(for:) must return the step's own packages, not the workflow fallback.
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_monthly", isDefault: false), (id: "$rc_annual", isDefault: true)]
        )

        // step_terminal has the terminal screen with $rc_annual as default
        let result = context.packageContext(for: "step_terminal")

        expect(result?.selectedPackage.identifier) == "$rc_annual"
        expect(result?.packages.map(\.identifier)) == ["$rc_monthly", "$rc_annual"]
    }

    func testPackageContextForPackagelessStepReturnsNil() throws {
        // Packageless step: step_initial has no package components.
        // packageContext(for:) must return nil so callers can fall back to the workflow context.
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_annual", isDefault: true)]
        )

        // step_initial uses screen_initial which has no packages
        let result = context.packageContext(for: "step_initial")

        expect(result).to(beNil())
    }

    func testPackageContextForMissingStepReturnsNil() throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)

        expect(context.packageContext(for: "nonexistent_step")).to(beNil())
    }

}

// MARK: - Step package context cache

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    func testPackageContextRemainsReferenceType() {
        func requiresReferenceType<T: AnyObject>(_: T.Type) {}

        requiresReferenceType(PackageContext.self)
    }

    func testCachedPackageContextMutationsPropagateThroughReference() {
        let cached = PackageContext(
            package: TestData.monthlyPackage,
            variableContext: .init(packages: [TestData.monthlyPackage, TestData.annualPackage])
        )
        let stepCache: [String: PackageContext] = ["step_terminal": cached]

        cached.package = TestData.annualPackage

        expect(stepCache["step_terminal"]?.package?.identifier) == TestData.annualPackage.identifier
    }

    /// Verifies that `buildPackageInput` carries the user's current selection forward when
    /// the preferred package exists in the next step's available packages.
    /// This is the forward-navigation path: user picks annual on step 1, navigates to step 2
    /// which also offers annual — step 2 should pre-select annual, not fall back to its own default.
    func testBuildPackageInputCarriesForwardPreferredPackageWhenAvailableInStep() throws {
        // step_terminal has annual (default) and monthly.
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_annual", isDefault: true), (id: "$rc_monthly", isDefault: false)]
        )
        let monthly = try XCTUnwrap(
            context.packageContext(for: "step_terminal")?.packages.first { $0.identifier == "$rc_monthly" }
        )

        let packageInput = WorkflowPaywallView.buildPackageInput(
            stepId: "step_terminal",
            context: context,
            preferredPackage: monthly,
            showZeroDecimalPlacePrices: false
        )

        expect(packageInput.packageContext.package?.identifier) == "$rc_monthly"
        expect(packageInput.effectiveWorkflowPackageContext?.selectedPackage.identifier) == "$rc_monthly"
        expect(packageInput.packageContext.variableContext.mostExpensivePricePerMonth).toNot(beNil())
    }

    /// Verifies that once a step's `PackageContext` is cached, subsequent navigations to that step
    /// reuse the cached instance (preserving any user mutations) rather than re-applying carry-forward.
    ///
    /// Scenario: user navigates step1 → step2 (annual carried forward), selects monthly on step2,
    /// returns to step1, then navigates forward to step2 again.
    /// Step2 must show monthly (the user's own previous selection), not annual (the new carry-forward).
    /// `WorkflowPaywallView.renderedPageForForwardNavigation` implements this via the cache-hit path that skips
    /// `buildPackageInput` entirely when the step already has a `PackageContext` in `stepPackageContexts`.
    ///
    /// This also guards that `PackageContext` is a reference type: the mutation at line
    /// `cachedCtx.package = monthly` must be visible through `stepCache` for the cache to work.
    func testCachedStepContextTakesPrecedenceOverCarryForwardOnRevisit() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            workflowPackages: [(id: "$rc_annual", isDefault: true), (id: "$rc_monthly", isDefault: false)]
        )
        let annual = try XCTUnwrap(
            context.packageContext(for: "step_terminal")?.packages.first { $0.identifier == "$rc_annual" }
        )
        let monthly = try XCTUnwrap(
            context.packageContext(for: "step_terminal")?.packages.first { $0.identifier == "$rc_monthly" }
        )

        // First forward navigation: annual carried forward → step gets annual.
        let cachedInput = WorkflowPaywallView.buildPackageInput(
            stepId: "step_terminal",
            context: context,
            preferredPackage: annual,
            showZeroDecimalPlacePrices: false
        )
        let cachedCtx = cachedInput.packageContext
        expect(cachedCtx.package?.identifier) == annual.identifier

        // User selects monthly on the step (mutation through the reference stored in stepPackageContexts).
        cachedCtx.package = monthly

        // Simulate the per-step cache that WorkflowPaywallView maintains.
        let stepCache: [String: PackageContext] = ["step_terminal": cachedCtx]

        // Second forward navigation would carry annual again — but the step is already cached.
        // WorkflowPaywallView.renderedPageForForwardNavigation takes the cache-hit path and skips buildPackageInput.
        // Demonstrate the divergence: carry-forward would produce annual, cache has monthly.
        let wouldBeWithCarryForward = WorkflowPaywallView.buildPackageInput(
            stepId: "step_terminal",
            context: context,
            preferredPackage: annual,
            showZeroDecimalPlacePrices: false
        )

        // Cache-hit path: user's own selection (monthly) is preserved.
        expect(stepCache["step_terminal"]?.package?.identifier) == monthly.identifier
        // Cache-miss path would have produced annual — confirming cache hit takes precedence.
        expect(wouldBeWithCarryForward.packageContext.package?.identifier) == annual.identifier
    }

    /// Verifies that `buildPackageInput` returns an empty `PackageContext` for a step that
    /// has no package components and no workflow fallback (nil `effectivePackageContext`).
    func testBuildPackageInputReturnsEmptyContextForPackagelessStepWithNoFallback() throws {
        // No singleStepFallbackId → no global workflow package context.
        let context = try Self.makeContext(singleStepFallbackId: nil)

        let packageInput = WorkflowPaywallView.buildPackageInput(
            stepId: "step_initial",
            context: context,
            preferredPackage: nil,
            showZeroDecimalPlacePrices: false
        )

        expect(packageInput.packageContext.package).to(beNil())
        expect(packageInput.effectiveWorkflowPackageContext).to(beNil())
        expect(packageInput.packageContext.variableContext.mostExpensivePricePerMonth).to(beNil())
    }

}

// MARK: - variableContext population tests

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    func testWorkflowPackageContextPopulatesVariableContextForPricingVariables() async throws {
        // A packageless screen starts with an empty variableContext.
        // Before the fix, only `package` was set from workflowPackageContext;
        // `variableContext` stayed empty, so {{ product.relative_discount }} always resolved to "".
        let packageContext = PackageContext(
            package: nil,
            variableContext: .init(packages: [], showZeroDecimalPlacePrices: true)
        )
        expect(packageContext.variableContext.mostExpensivePricePerMonth).to(beNil())

        // Verify that calling update() with a WorkflowPackageContext populates both fields.
        let package = TestData.monthlyPackage
        let workflowCtx = WorkflowPackageContext(selectedPackage: package, packages: [package])
        await packageContext.update(
            package: workflowCtx.selectedPackage,
            variableContext: .init(
                packages: workflowCtx.packages,
                showZeroDecimalPlacePrices: true
            )
        )

        // Both package and variableContext must be set for all price variables to resolve correctly.
        expect(packageContext.package?.identifier) == package.identifier
        expect(packageContext.variableContext.mostExpensivePricePerMonth).toNot(beNil())
    }

    // MARK: - State declarations

    func testMergedStateDeclarationsCollectsEveryScreenAndKeepsTheFirstDuplicate() throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialScreenJSON: Self.makeScreenJSON(extraKeysJSON: """
            "state_declarations": {
                "on_initial": { "type": "boolean", "default": true },
                "shared": { "type": "string", "default": "from_initial" }
            }
            """),
            terminalScreenJSON: Self.makeScreenJSON(extraKeysJSON: """
            "state_declarations": {
                "on_terminal": { "type": "string", "default": "annual" },
                "shared": { "type": "string", "default": "from_terminal" }
            }
            """)
        )

        let merged = WorkflowPaywallView.mergedStateDeclarations(in: context.workflow)

        expect(merged.keys).to(contain("on_initial", "on_terminal"))
        expect(merged["on_terminal"]?.defaultValue) == .string("annual")
        // Screens merge in id order, so `screen_initial` wins over `screen_terminal`.
        expect(merged["shared"]?.defaultValue) == .string("from_initial")
    }

    func testMergedStateDeclarationsIsEmptyWhenNoScreenDeclaresState() throws {
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")

        expect(WorkflowPaywallView.mergedStateDeclarations(in: context.workflow)).to(beEmpty())
    }

}

// MARK: - Helpers for workflowPackageContext tests

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension WorkflowPaywallViewTests {

    static func offeringNotFoundMessage(stepID: String) -> String {
        return "Offering 'missing_offering' not found for step '\(stepID)' of workflow 'wf_test'. " +
            "The offering is either missing from the offerings response, or was dropped because none of " +
            "its packages resolved to a product fetched from the store. Check the logs for a " +
            "\"No packages could be found for offering\" log message."
    }

    static func makeStickyFooterScreenJSON(
        packages: [PackageSpec],
        offeringId: String
    ) -> String {
        let componentsJSON = packages.map { packageComponentJSON(id: $0.id, isDefault: $0.isDefault) }
            .joined(separator: ",")

        return """
        {
            "template_name": "template_v2",
            "asset_base_url": "https://assets.pawwalls.com",
            "revision": 1,
            "default_locale": "en_US",
            "components_localizations": {},
            "offering_identifier": "\(offeringId)",
            "components_config": {
                "base": {
                    "stack": \(stackJSON(components: "[]")),
                    "sticky_footer": {
                        "type": "sticky_footer",
                        "stack": \(stackJSON(components: "[\(componentsJSON)]"))
                    },
                    "background": {
                        "type": "color",
                        "value": { "light": { "type": "hex", "value": "#220000ff" } }
                    }
                }
            }
        }
        """
    }

    static func makeTabsCarouselScreenJSON(
        packageID: String,
        offeringId: String
    ) -> String {
        let packageJSON = packageComponentJSON(id: packageID, isDefault: true)
        let tabControlComponentsJSON = """
        [
            {
                "type": "tab_control_button",
                "tab_id": "tab_1",
                "stack": \(stackJSON(components: "[]"))
            }
        ]
        """
        let tabControlStackJSON = stackJSON(components: tabControlComponentsJSON)
        let tabStackJSON = stackJSON(components: """
        [
            {
                "type": "carousel",
                "page_alignment": "center",
                "page_spacing": 0,
                "page_peek": 20,
                "initial_page_index": 0,
                "loop": false,
                "pages": [
                    \(stackJSON(components: "[\(packageJSON)]"))
                ]
            }
        ]
        """)
        let rootStackJSON = stackJSON(components: """
        [
            {
                "type": "tabs",
                "control": {
                    "type": "buttons",
                    "stack": \(tabControlStackJSON)
                },
                "tabs": [
                    {
                        "id": "tab_1",
                        "stack": \(tabStackJSON)
                    }
                ],
                "default_tab_id": "tab_1",
                "visible": true,
                "size": {
                    "width": { "type": "fill" },
                    "height": { "type": "fill" }
                },
                "padding": {},
                "margin": {}
            }
        ]
        """)

        return """
        {
            "template_name": "template_v2",
            "asset_base_url": "https://assets.pawwalls.com",
            "revision": 1,
            "default_locale": "en_US",
            "components_localizations": {},
            "offering_identifier": "\(offeringId)",
            "components_config": {
                "base": {
                    "stack": \(rootStackJSON),
                    "background": {
                        "type": "color",
                        "value": { "light": { "type": "hex", "value": "#220000ff" } }
                    }
                }
            }
        }
        """
    }

}

// MARK: - exitOfferContext tests

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    #if !os(watchOS) && !os(macOS)
    @MainActor
    func testExternallyHandledPresentationErrorDoesNotAlsoPresentWorkflowAlert() async throws {
        let context = try Self.makeContext(
            singleStepFallbackId: nil,
            initialScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )
        var reportedError: NSError?
        var reportedBehavior: WorkflowPresentationErrorBehavior?
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {},
            onPresentationError: { error, behavior in
                reportedError = error
                reportedBehavior = behavior
            }
        )
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        await expect(reportedError?.code).toEventually(equal(ErrorCode.configurationError.rawValue))
        expect(reportedBehavior) == .endFlow
        await expect(controller.presentedViewController).toEventually(beNil())
    }

    @MainActor
    func testInvalidNavigationDestinationKeepsCurrentScreenAndReportsActionFailure() throws {
        let componentId = "continue_button"
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialStepJSON: Self.workflowStepJSON(
                id: "step_initial",
                screenId: "screen_initial",
                componentId: componentId
            ),
            terminalScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )
        var reportedErrors: [NSError] = []
        var reportedBehaviors: [WorkflowPresentationErrorBehavior] = []
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {},
            onPresentationError: { error, behavior in
                reportedErrors.append(error)
                reportedBehaviors.append(behavior)
            }
        )

        XCTAssertTrue(view.handleTriggeredNavigation(componentId: componentId))
        expect(reportedErrors.first?.code) == ErrorCode.configurationError.rawValue
        expect(reportedBehaviors) == [.keepCurrentScreen]

        // The failed destination did not advance or invalidate the current screen.
        XCTAssertTrue(view.handleTriggeredNavigation(componentId: componentId))
        expect(reportedBehaviors) == [.keepCurrentScreen, .keepCurrentScreen]
    }

    @MainActor
    func testInitialPresentationErrorClearsConfiguredExitOffer() async throws {
        let exitOffering = Offering(
            identifier: "exit_offering_a",
            serverDescription: "Exit offering",
            metadata: [:],
            paywall: nil,
            availablePackages: [],
            webCheckoutUrl: nil
        )
        let initialScreenJSON = String(Self.makeScreenJSON(offeringId: "missing_offering").dropLast()) + """
        , "exit_offers": { "dismiss": { "offering_id": "exit_offering_a" } }
        }
        """
        let context = try Self.makeContext(
            singleStepFallbackId: "step_initial",
            initialScreenJSON: initialScreenJSON,
            extraOfferings: [exitOffering]
        )
        let exitOffer = OfferingBox(exitOffering)
        let exitOfferBinding = Binding<Offering?>(
            get: { exitOffer.offering },
            set: { exitOffer.offering = $0 }
        )
        var reportedError: NSError?
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {},
            onPresentationError: { error, _ in reportedError = error }
        )
        .environment(\.workflowExitOfferOfferingBinding, exitOfferBinding)

        let dispose = try view.addToHierarchy()
        defer { dispose() }

        await expect(exitOffer.offering).toEventually(beNil(), timeout: .seconds(3))
        await expect(reportedError?.code).toEventually(equal(ErrorCode.configurationError.rawValue))
        let expectedMessage = Strings.workflow_paywall_invalid_state(
            currentStepId: "step_initial",
            screenId: "screen_initial"
        )
        let expectedLog = "\(expectedMessage): \(Self.offeringNotFoundMessage(stepID: "step_initial"))"
        self.logger.verifyMessageWasLogged(
            expectedLog,
            level: .error,
            expectedCount: 1
        )
    }

    /// The impression names the screen that actually rendered, so it is the one signal that
    /// distinguishes "the page was built from the route" from "only the navigator routed".
    @MainActor
    func testTheFirstPageIsBuiltFromTheStepTheInitialTriggerPicked() async throws {
        let routedOffering = Offering(
            identifier: "routed_offering",
            serverDescription: "Routed offering",
            availablePackages: [Self.makePackage(identifier: TestData.annualPackage.identifier,
                                                 offeringId: "routed_offering")],
            webCheckoutUrl: nil
        )
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialRouteStepId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: routedOffering.identifier),
            extraOfferings: [routedOffering],
            entryCheckpointIdentifier: "settings"
        )
        let offeringProvider = PaywallPresentationBridge()
        let branchResolution: Atomic<CheckedContinuation<WorkflowStepID, Never>?> = .init(nil)
        let events: Atomic<[PaywallEvent]> = .init([])
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(
                resolveBranch: { _, entryCheckpointIdentifier, _ in
                    guard entryCheckpointIdentifier == "settings" else { return "step_initial" }
                    return await withCheckedContinuation { continuation in
                        branchResolution.modify { $0 = continuation }
                    }
                },
                trackEvent: { event in events.modify { $0.append(event) } }
            ),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {},
            presentationBridge: offeringProvider
        )

        var dispose: (() -> Void)? = try view.addToHierarchy()
        defer { dispose?() }

        await expect(branchResolution.value).toEventuallyNot(beNil(), timeout: .seconds(3))
        expect(offeringProvider.displayedOffering).to(beNil())
        branchResolution.value?.resume(returning: "step_terminal")

        await expect(events.value.compactMap { $0.data.paywallIdentifier })
            .toEventually(equal(["screen_terminal"]), timeout: .seconds(3))
        expect(offeringProvider.displayedOffering?.identifier) == routedOffering.identifier
        expect(offeringProvider.displayedOffering?.internalPaywallComponents?.data.id) == "screen_terminal"

        dispose?()
        dispose = nil
        await expect(offeringProvider.displayedOffering).toEventually(beNil())
    }

    @MainActor
    func testDisplayedOfferingFollowsRenderedForwardAndBackNavigation() async throws {
        let nextOffering = Offering(
            identifier: "next_offering", serverDescription: "Next", availablePackages: [], webCheckoutUrl: nil
        )
        let context = try Self.makeNavigationContext(
            nextOffering: nextOffering,
            actionJSON: """
                { "type": "branch", "routes": [{"audience_id": "aud_a", "step_id": "step_terminal"}],
                  "fallback_step_id": "step_initial" }
                """,
            entryCheckpointIdentifier: "settings"
        )
        let resolvedCheckpoints: Atomic<[String?]> = .init([])
        let provider = PaywallPresentationBridge()
        let coordinator = NativePaywallCloseCoordinator()
        let view = WorkflowPaywallView(
            context: context,
            customVariables: ["is_member": .bool(true)],
            purchaseHandler: .mock(resolveBranch: { branch, checkpoint, variables in
                resolvedCheckpoints.modify { $0.append(checkpoint) }
                return checkpoint == "settings" && variables["is_member"] == .boolean(true)
                    ? "step_terminal" : branch.fallbackStepId
            }),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: {}, presentationBridge: provider
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        let dispose = try view.addToHierarchy()
        defer { dispose() }
        expect(provider.displayedOffering?.identifier) == context.initialOffering.identifier
        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())

        await expect(resolvedCheckpoints.value).toEventually(equal(["settings"]))
        let action = try XCTUnwrap(coordinator.action(for: .close))
        try await action.perform()
        await expect(provider.displayedOffering?.identifier).toEventually(equal(nextOffering.identifier))
        expect(provider.displayedOffering?.internalPaywallComponents?.data.id) == "screen_terminal"

        expect(provider.navigateBack()) == true
        await expect(provider.displayedOffering?.identifier).toEventually(equal(context.initialOffering.identifier))
        expect(provider.displayedOffering?.internalPaywallComponents?.data.id) == "screen_initial"

        await expect(resolvedCheckpoints.value).toEventually(equal(["settings", "settings"]))
    }

    #if !targetEnvironment(macCatalyst)
    @MainActor
    func testPoppingHostedUIKitFlowRecordsFlowClosed() async throws {
        try await self.assertHostedUIKitFlowRecordsDismissal(usesExitOffer: false)
    }

    @MainActor
    func testHostedUIKitFlowRecordsFlowClosedAfterExitOfferDismissal() async throws {
        try await self.assertHostedUIKitFlowRecordsDismissal(usesExitOffer: true)
    }

    @MainActor
    private func assertHostedUIKitFlowRecordsDismissal(usesExitOffer: Bool) async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let suiteName = "standard-uikit-flow-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_uikit_flow_closed")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))

        let root = UIViewController()
        let host = UINavigationController(rootViewController: root)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        let hit = self.expectation(description: "Dismissed UIKit Flow checkpoint hit")
        var hits = 0
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { identifier, params in
                    if identifier == "$flow_closed" {
                        hits += 1
                        XCTAssertNil(host.presentedViewController)
                        XCTAssertTrue(host.topViewController === root)
                        XCTAssertTrue(params.presentationContext?.windowScene === scene)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let fixture = try Self.makeGatedContext()
        let flow = PaywallViewController(
            workflowContext: try WorkflowPreview.makeContext(
                workflow: fixture.workflow, offerings: [fixture.initialOffering], uiConfig: fixture.uiConfig
            ),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: PurchaseHandler(purchases: purchases)
        )

        if usesExitOffer {
            await host.present(flow, animated: false)
            await expect(flow.presentationBridgeForTesting.hasActiveWorkflow).toEventually(beTrue())
            flow.remoteConfigEnabledForTesting = true
            flow.simulateWorkflowExitOfferUpdate(Offering(
                identifier: "exit", serverDescription: "Exit", availablePackages: [], webCheckoutUrl: nil
            ))
            flow.presentationControllerDidAttemptToDismiss(try XCTUnwrap(flow.presentationController))
            await expect(host.presentedViewController).toEventuallyNot(beIdenticalTo(flow))
            await expect(host.presentedViewController).toEventually(beAKindOf(PaywallViewController.self))
            let exitOffer = try XCTUnwrap(host.presentedViewController as? PaywallViewController)
            XCTAssertFalse(exitOffer === flow)
            await expect(exitOffer.isBeingPresented).toEventually(beFalse())
            await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))
            await host.dismiss(animated: true)
            await expect(host.presentedViewController).toEventually(beNil())
        } else {
            host.pushViewController(flow, animated: false)
            await expect(flow.presentationBridgeForTesting.hasActiveWorkflow).toEventually(beTrue())
            XCTAssertTrue(host.popViewController(animated: true) === flow)
        }
        await self.fulfillment(of: [hit], timeout: 3)
        await expect(hits).toAlways(equal(1), until: .milliseconds(200))
    }

    @MainActor
    func testCoveringHostedSwiftUIFlowDoesNotFireFlowClosedUntilItIsDismissed() async throws {
        try await self.assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: true)
    }

    @MainActor
    func testCoveringStandaloneSwiftUIPaywallDoesNotFirePaywallClosedUntilItIsDismissed() async throws {
        try await self.assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: false)
    }

    @MainActor
    private func assertCoveringHostedSwiftUIContentWaitsForDismissal(usesFlow: Bool) async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let context = try Self.makeGatedContext()
        let suiteName = "standard-flow-cover-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_cover")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))

        let host = UIViewController()
        let window = UIWindow(windowScene: scene)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }

        let identifier = usesFlow ? "$flow_closed" : "$paywall_closed"
        let hit = self.expectation(description: "Dismissed content checkpoint hit")
        var hits = 0
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { resolvedIdentifier, _ in
                    if resolvedIdentifier == identifier {
                        hits += 1
                        XCTAssertNil(host.presentedViewController)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let bridge = PaywallPresentationBridge()
        var appearances = 0
        var disappearances = 0
        let handler = PurchaseHandler(purchases: purchases)
        var configuration = PaywallViewConfiguration(
            content: .offering(TestData.offeringWithMultiPackagePaywall),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: handler
        )
        configuration.presentationBridge = bridge
        let paywall = PaywallView(configuration: configuration)
        let view = Group {
            if usesFlow {
                WorkflowPaywallView(
                    context: context,
                    purchaseHandler: handler,
                    introEligibilityChecker: .producing(eligibility: .eligible),
                    showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
                    onDismiss: {}, presentationBridge: bridge
                )
            } else {
                paywall
            }
        }
        .onAppear { appearances += 1 }
        .onDisappear { disappearances += 1 }
        let flowHost = UIHostingController(rootView: view)
        flowHost.modalPresentationStyle = .fullScreen
        await host.present(flowHost, animated: false)
        await expect(bridge.displayedOffering).toEventuallyNot(beNil())

        let cover = UIViewController()
        cover.modalPresentationStyle = .fullScreen
        await flowHost.present(cover, animated: false)
        await expect(disappearances).toEventually(equal(1))
        await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))

        await cover.dismiss(animated: false)
        await expect(appearances).toEventually(equal(2))
        await expect(hits).toNever(beGreaterThan(0), until: .milliseconds(200))

        await flowHost.dismiss(animated: true)
        await self.fulfillment(of: [hit], timeout: 3)
        XCTAssertEqual(hits, 1)
        await expect(hits).toNever(beGreaterThan(1), until: .milliseconds(200))
    }

    @MainActor
    func testDirectFlowRecordsOneCloseOnlyAfterLeavingTheFlow() async throws {
        try XCTSkipIf(UIApplication.shared.connectedScenes.isEmpty, "Requires UnitTestsHostApp")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let context = try Self.makeNavigationContext(
            nextOffering: Offering(
                identifier: "next_offering", serverDescription: "Next", availablePackages: [], webCheckoutUrl: nil
            ),
            actionJSON: """
                { "type": "branch", "routes": [{"audience_id": "aud_a", "step_id": "step_terminal"}],
                  "fallback_step_id": "step_terminal" }
                """
        )
        let suiteName = "standard-flow-dismissal-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_closed")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let hit = self.expectation(description: "Direct Flow dismissal hit")
        hit.assertForOverFulfill = true
        var identifiers: [String] = []
        _ = purchases.getOrCreateCheckpointsManager {
            CheckpointsManager(
                appUserIDProvider: { [weak purchases] in purchases?.appUserID },
                resolveCheckpoint: { identifier, params in
                    if identifier == "$flow_closed" || identifier == "$paywall_closed" {
                        identifiers.append(identifier)
                        XCTAssertEqual(params.coreParams.expectedAppUserID, purchases.appUserID)
                        hit.fulfill()
                    }
                    return .noAction(.noMatch)
                },
                customerInfoProvider: { throw CancellationError() }
            )
        }
        let bridge = PaywallPresentationBridge()
        let coordinator = NativePaywallCloseCoordinator()
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: PurchaseHandler(purchases: purchases),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: {}, presentationBridge: bridge
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKeyAndVisible()
        }
        let controller = UIHostingController(rootView: view)
        controller.modalPresentationStyle = .fullScreen
        await host.present(controller, animated: false)

        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())
        let action = try XCTUnwrap(coordinator.action(for: .close))
        try await action.perform()
        await expect(bridge.displayedOffering?.internalPaywallComponents?.data.id)
            .toEventually(equal("screen_terminal"))
        XCTAssertTrue(bridge.navigateBack())
        await expect(bridge.displayedOffering?.internalPaywallComponents?.data.id).toEventually(equal("screen_initial"))
        XCTAssertTrue(identifiers.isEmpty)

        await host.dismiss(animated: true)
        await self.fulfillment(of: [hit], timeout: 3)
        bridge.workflowDismissalDidComplete(for: bridge.workflowPresentationID)
        XCTAssertEqual(identifiers, ["$flow_closed"])
    }
    #endif

    @MainActor
    func testMountedPaywallRefreshesBranchResolutionWhenCustomVariablesChange() async throws {
        let nextOffering = Offering(
            identifier: "next_offering", serverDescription: "Next", availablePackages: [], webCheckoutUrl: nil
        )
        let fixture = try Self.makeNavigationContext(
            nextOffering: nextOffering,
            actionJSON: """
                { "type": "branch", "routes": [{"audience_id": "aud_a", "step_id": "step_terminal"}],
                  "fallback_step_id": "step_initial" }
                """
        )
        let context = try PurchaseHandler.makeWorkflowContext(
            workflow: fixture.workflow, uiConfig: fixture.uiConfig, allOfferings: fixture.offerings.offerings,
            presentedOfferingContext: nil, developerProvidedOffering: nil, checkpointIdentifier: "settings"
        )
        let resolvedMembership: Atomic<[CheckpointValue?]> = .init([])
        var configuration = PaywallViewConfiguration(
            offering: context.initialOffering, introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: .mock(resolveBranch: { branch, checkpoint, variables in
                let membership = variables["is_member"]
                resolvedMembership.modify { $0.append(membership) }
                return checkpoint == "settings" && membership == .boolean(true)
                    ? "step_terminal" : branch.fallbackStepId
            })
        )
        configuration.workflowContext = context
        let provider = configuration.presentationBridge
        func paywall(isMember: Bool) -> some View {
            PaywallView(configuration: configuration)
                .customPaywallVariables(["is_member": .bool(isMember)])
        }
        let controller = UIHostingController(rootView: paywall(isMember: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        await expect(provider.displayedOffering?.identifier).toEventually(equal(context.initialOffering.identifier))
        await expect(resolvedMembership.value).toEventually(equal([.boolean(false)]))

        controller.rootView = paywall(isMember: true)
        await expect(resolvedMembership.value).toEventually(equal([.boolean(false), .boolean(true)]))
    }

    @MainActor
    func testBranchTapWaitsForVariablesToRefresh() async throws {
        let nextOffering = Offering(
            identifier: "refreshed", serverDescription: "Refreshed", availablePackages: [], webCheckoutUrl: nil
        )
        let context = try Self.makeNavigationContext(
            nextOffering: nextOffering,
            actionJSON: """
                { "type": "branch", "routes": [{"audience_id": "aud_a", "step_id": "step_terminal"}],
                  "fallback_step_id": "step_initial" }
                """
        )
        let pendingResolutions: Atomic<[CheckedContinuation<Void, Never>]> = .init([])
        let coordinator = NativePaywallCloseCoordinator()
        let provider = PaywallPresentationBridge()
        let handler = PurchaseHandler.mock(resolveBranch: { _, _, variables in
            if variables["updated"] == .boolean(true) {
                await withCheckedContinuation { continuation in
                    pendingResolutions.modify { $0.append(continuation) }
                }
            }
            return "step_terminal"
        })

        func paywall(updated: Bool) -> some View {
            WorkflowPaywallView(
                context: context, customVariables: ["updated": .bool(updated)], purchaseHandler: handler,
                introEligibilityChecker: .producing(eligibility: .eligible),
                showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
                onDismiss: {}, presentationBridge: provider
            )
            .environment(\.nativePaywallCloseEnabled, true)
            .environment(\.nativePaywallCloseCoordinator, coordinator)
        }

        let controller = UIHostingController(rootView: paywall(updated: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            pendingResolutions.getAndSet([]).forEach { $0.resume() }
        }

        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())
        controller.rootView = paywall(updated: true)
        await expect(pendingResolutions.value.count).toEventually(equal(1))

        let action = try XCTUnwrap(coordinator.action(for: .close))
        try await action.perform()
        expect(provider.displayedOffering?.internalPaywallComponents?.data.id) == "screen_initial"

        pendingResolutions.getAndSet([]).forEach { $0.resume() }
        await expect(provider.displayedOffering?.identifier).toEventually(equal(nextOffering.identifier))
    }

    @MainActor
    func testFailedNavigationKeepsTheRenderedOffering() async throws {
        let unavailable = Offering(
            identifier: "unavailable", serverDescription: "Unavailable", availablePackages: [], webCheckoutUrl: nil
        )
        let original = try Self.makeNavigationContext(nextOffering: unavailable)
        let context = WorkflowContext(
            workflow: original.workflow, uiConfig: original.uiConfig,
            offerings: .init(
                offerings: .preview(offerings: [original.initialOffering]), developerProvidedOffering: nil
            ),
            initialOffering: original.initialOffering, presentedOfferingContext: nil
        )
        let bridge = PaywallPresentationBridge()
        let coordinator = NativePaywallCloseCoordinator()
        var reportedBehavior: WorkflowPresentationErrorBehavior?
        let view = WorkflowPaywallView(
            context: context, purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: { XCTFail("Invalid navigation must keep the current screen") },
            presentationBridge: bridge, onPresentationError: { _, behavior in reportedBehavior = behavior }
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        let dispose = try view.addToHierarchy()
        defer { dispose() }
        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())
        let action = try XCTUnwrap(coordinator.action(for: .close))

        try await action.perform()

        expect(reportedBehavior) == .keepCurrentScreen
        expect(bridge.displayedOffering?.identifier) == original.initialOffering.identifier
        expect(bridge.displayedOffering?.internalPaywallComponents?.data.id) == "screen_initial"
    }

    @MainActor
    func testCompletionDismissesFromADeeperStepInsteadOfNavigatingBack() async throws {
        let nextOffering = Offering(
            identifier: "next_offering", serverDescription: "Next", availablePackages: [], webCheckoutUrl: nil
        )
        let context = try Self.makeNavigationContext(nextOffering: nextOffering)
        let bridge = PaywallPresentationBridge()
        let coordinator = NativePaywallCloseCoordinator()
        var dismissalCount = 0
        let view = WorkflowPaywallView(
            context: context, purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: { dismissalCount += 1 }, presentationBridge: bridge
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        let dispose = try view.addToHierarchy()
        defer { dispose() }
        await expect(coordinator.action(for: .close)).toEventuallyNot(beNil())

        let action = try XCTUnwrap(coordinator.action(for: .close))
        try await action.perform()
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(nextOffering.identifier))

        expect(bridge.completeAndDismiss()) == true

        expect(dismissalCount) == 1
        expect(bridge.displayedOffering?.identifier) == nextOffering.identifier
    }

    @MainActor
    func testStandaloneDisplayedOfferingUsesResolvedSelectionAndClearsOnDisappear() async throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        let offering = context.initialOffering
        let resolvedContext = try PurchaseHandler.makeWorkflowContext(
            workflow: context.workflow,
            uiConfig: context.uiConfig,
            allOfferings: context.offerings.offerings,
            presentedOfferingContext: nil,
            developerProvidedOffering: nil
        )
        let (purchases, handler) = Self.makeEventRecordingPurchaseHandler(paywallEvents: .init([]))
        purchases.cachedOfferings = .preview(offerings: [offering], currentOfferingID: offering.identifier)
        let selections: [PaywallViewConfiguration.Content] = [
            .defaultOffering,
            .offeringIdentifier(offering.identifier, presentedOfferingContext: nil),
            .offering(resolvedContext.initialOffering)
        ]
        for selection in selections {
            let configuration = PaywallViewConfiguration(
                content: selection,
                introEligibility: .producing(eligibility: .eligible),
                purchaseHandler: handler
            )
            let provider = configuration.presentationBridge
            expect(provider.displayedOffering).to(beNil())

            var dispose: (() -> Void)? = try PaywallView(configuration: configuration).addToHierarchy()
            defer { dispose?() }
            await expect(provider.displayedOffering?.identifier).toEventually(equal(offering.identifier))
            let displayedPackages = provider.displayedOffering?.availablePackages.map(\.identifier)
            expect(displayedPackages) == offering.availablePackages.map(\.identifier)
            expect(provider.hasActiveWorkflow) == false
            XCTAssertEqual(provider.displayedOffering?.internalPaywallComponents?.data.id,
                           selection.passedOffering?.internalPaywallComponents?.data.id)

            dispose?()
            dispose = nil
            await expect(provider.displayedOffering).toEventually(beNil())
        }
    }

    @MainActor
    func testDisappearingStandalonePaywallDoesNotClearItsReplacementOffering() async throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        let firstOffering = context.initialOffering
        let replacementOffering = Offering(
            identifier: "replacement", serverDescription: "Replacement",
            availablePackages: firstOffering.availablePackages, webCheckoutUrl: nil
        )
        let bridge = PaywallPresentationBridge()
        var first = PaywallViewConfiguration(
            offering: firstOffering, introEligibility: .producing(eligibility: .eligible), purchaseHandler: .mock()
        )
        var replacement = PaywallViewConfiguration(
            offering: replacementOffering,
            introEligibility: .producing(eligibility: .eligible), purchaseHandler: .mock()
        )
        first.presentationBridge = bridge
        replacement.presentationBridge = bridge
        var firstDidDisappear = false
        var disposeFirst: (() -> Void)? = try PaywallView(configuration: first)
            .onDisappear { firstDidDisappear = true }
            .addToHierarchy()
        defer { disposeFirst?() }
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(firstOffering.identifier))
        var disposeReplacement: (() -> Void)? = try PaywallView(configuration: replacement).addToHierarchy()
        defer { disposeReplacement?() }
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(replacementOffering.identifier))

        disposeFirst?()
        disposeFirst = nil
        await expect(firstDidDisappear).toEventually(beTrue())

        expect(bridge.displayedOffering?.identifier) == replacementOffering.identifier
        disposeReplacement?()
        disposeReplacement = nil
        await expect(bridge.displayedOffering).toEventually(beNil())
    }

    @MainActor
    func testDisappearingWorkflowDoesNotClearItsReplacementPaywallOffering() async throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        let replacementOffering = Offering(
            identifier: "replacement", serverDescription: "Replacement",
            availablePackages: context.initialOffering.availablePackages, webCheckoutUrl: nil
        )
        let bridge = PaywallPresentationBridge()
        let workflow = WorkflowPaywallView(
            context: context, purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: {}, presentationBridge: bridge
        )
        var replacement = PaywallViewConfiguration(
            offering: replacementOffering,
            introEligibility: .producing(eligibility: .eligible), purchaseHandler: .mock()
        )
        replacement.presentationBridge = bridge
        var workflowDidDisappear = false
        var disposeWorkflow: (() -> Void)? = try workflow
            .onDisappear { workflowDidDisappear = true }
            .addToHierarchy()
        defer { disposeWorkflow?() }
        expect(bridge.displayedOffering?.identifier) == context.initialOffering.identifier
        var disposeReplacement: (() -> Void)? = try PaywallView(configuration: replacement).addToHierarchy()
        defer { disposeReplacement?() }
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(replacementOffering.identifier))

        disposeWorkflow?()
        disposeWorkflow = nil
        await expect(workflowDidDisappear).toEventually(beTrue())

        expect(bridge.displayedOffering?.identifier) == replacementOffering.identifier
        disposeReplacement?()
        disposeReplacement = nil
        await expect(bridge.displayedOffering).toEventually(beNil())
    }

    @MainActor
    func testInjectedPaywallReportsRenderedOfferingInsteadOfInitialOffering() async throws {
        let offering = Offering(
            identifier: "routed_offering", serverDescription: "Routed", availablePackages: [], webCheckoutUrl: nil
        )
        let rawContext = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialRouteStepId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: offering.identifier),
            extraOfferings: [offering]
        )
        let entryOffering = rawContext.initialOffering.withPresentedCheckpointIdentifier("settings", traceID: "hit")
        let context = try PurchaseHandler.makeWorkflowContext(
            workflow: rawContext.workflow,
            uiConfig: rawContext.uiConfig,
            allOfferings: rawContext.offerings.offerings,
            presentedOfferingContext: entryOffering.presentedOfferingContext,
            developerProvidedOffering: entryOffering
        )
        let controller = PaywallViewController(
            workflowContext: context,
            customVariables: ["level": .number(3)],
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: .mock(resolveBranch: { _, checkpoint, variables in
                checkpoint == "settings" && variables["level"] == .double(3) ? "step_terminal" : "step_initial"
            })
        )
        let provider = controller.presentationBridgeForTesting
        expect(provider.displayedOffering).to(beNil())
        expect(context.initialOffering.identifier).notTo(equal(offering.identifier))

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        await expect(provider.displayedOffering?.identifier).toEventually(equal(offering.identifier))
        expect(provider.displayedOffering?.internalPaywallComponents?.data.id) == "screen_terminal"
    }

    @MainActor
    func testMountedPaywallRoutesAgainWhenItsEntryCheckpointChanges() async throws {
        let routed = Offering(identifier: "routed", serverDescription: "", availablePackages: [], webCheckoutUrl: nil)
        let raw = try Self.makeContext(
            singleStepFallbackId: "step_terminal", initialRouteStepId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: routed.identifier), extraOfferings: [routed]
        )
        let bridge = PaywallPresentationBridge()
        let handler = PurchaseHandler.mock(resolveBranch: { _, checkpoint, _ in
            checkpoint == "profile" ? "step_initial" : "step_terminal"
        })
        func paywall(_ checkpoint: String?) throws -> PaywallView {
            let offering = checkpoint.map { raw.initialOffering.withPresentedCheckpointIdentifier($0, traceID: nil) }
                ?? raw.initialOffering
            let context = try PurchaseHandler.makeWorkflowContext(
                workflow: raw.workflow, uiConfig: raw.uiConfig, allOfferings: raw.offerings.offerings,
                presentedOfferingContext: offering.presentedOfferingContext, developerProvidedOffering: offering
            )
            var config = PaywallViewConfiguration(
                content: .offering(offering), introEligibility: .producing(eligibility: .eligible),
                purchaseHandler: handler
            )
            config.workflowContext = context
            config.presentationBridge = bridge
            return PaywallView(configuration: config)
        }

        let controller = try UIHostingController(rootView: paywall("settings"))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(routed.identifier))

        controller.rootView = try paywall("profile")
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(raw.initialOffering.identifier))
        controller.rootView = try paywall(nil)
        await expect(bridge.displayedOffering?.identifier).toEventually(equal(routed.identifier))
    }

    @MainActor
    func testWorkflowFooterReportsTheOfferingItsFallbackDisplays() async throws {
        let rawContext = try Self.makeContext(singleStepFallbackId: nil)
        let context = try PurchaseHandler.makeWorkflowContext(
            workflow: rawContext.workflow,
            uiConfig: rawContext.uiConfig,
            allOfferings: rawContext.offerings.offerings,
            presentedOfferingContext: nil,
            developerProvidedOffering: nil
        )
        for mode in [PaywallViewMode.footer, .condensedFooter] {
            var configuration = PaywallViewConfiguration(
                content: .offering(context.initialOffering),
                mode: mode,
                introEligibility: .producing(eligibility: .eligible),
                purchaseHandler: .mock()
            )
            configuration.workflowContext = context
            let provider = configuration.presentationBridge
            var dispose: (() -> Void)? = try PaywallView(configuration: configuration).addToHierarchy()
            defer { dispose?() }

            expect(configuration.presentationBridge.hasActiveWorkflow) == false
            await expect(provider.displayedOffering?.identifier).toEventually(equal(context.initialOffering.identifier))
            let displayedProducts = provider.displayedOffering?.availablePackages.map(\.storeProduct.id)
            expect(displayedProducts) == context.initialOffering.availablePackages.map(\.storeProduct.id)

            dispose?()
            dispose = nil
            await expect(provider.displayedOffering).toEventually(beNil())
        }
    }

    @MainActor
    func testWorkflowContextWithoutComponentsReportsTheStandaloneFallbackOffering() async throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        var configuration = PaywallViewConfiguration(
            content: .offering(context.initialOffering),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: .mock()
        )
        configuration.workflowContext = context
        let provider = configuration.presentationBridge
        let dispose = try PaywallView(configuration: configuration).addToHierarchy()
        defer { dispose() }

        expect(context.initialOffering.internalPaywallComponents).to(beNil())
        expect(configuration.presentationBridge.hasActiveWorkflow) == false
        await expect(provider.displayedOffering?.identifier).toEventually(equal(context.initialOffering.identifier))
    }

    @MainActor
    func testRebuildingPaywallDoesNotRetainItsPurchaseHandlerAfterDismissal() async throws {
        let context = try Self.makeContext(singleStepFallbackId: nil)
        let activation = WorkflowPageActivation(isActive: true)
        var handler: PurchaseHandler? = .mock()
        weak var releasedHandler = handler
        var didRebuild = false
        var dispose: (() -> Void)? = try DisplayedOfferingRebuildHost(
            activation: activation,
            offering: context.initialOffering,
            purchaseHandler: try XCTUnwrap(handler),
            didRebuild: { didRebuild = true }
        ).addToHierarchy()
        defer { dispose?() }
        handler = nil

        activation.isActive = false
        await expect(didRebuild).toEventually(beTrue())
        dispose?()
        dispose = nil

        await expect(releasedHandler).toEventually(beNil())
    }

    @MainActor
    func testRebuildingEmbeddedWorkflowReleasesItsPurchaseHandlerAfterDismissal() async throws {
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var handler: PurchaseHandler? = .mock()
        weak var releasedHandler = handler
        var didRestore = false
        var dispose: (() -> Void)? = try WorkflowPurchaseObserver(
            purchaseHandler: try XCTUnwrap(handler), context: context
        )
        .onRestoreCompleted { _ in didRestore = true }
        .addToHierarchy()
        defer { dispose?() }
        handler = nil

        releasedHandler?.setRestored(TestData.customerInfo, success: false)
        await expect(didRestore).toEventually(beTrue())
        dispose?()
        dispose = nil

        await expect(releasedHandler).toEventually(beNil())
    }

    @MainActor
    func testContentOnlyPaywallDoesNotReportTheInitialOffering() async throws {
        let screenJSON = Self.makeScreenJSON()
            .replacingOccurrences(of: "\"offering_identifier\": \"offering_test\",", with: "")
        let rawContext = try Self.makeContext(singleStepFallbackId: nil, initialScreenJSON: screenJSON)
        let context = try PurchaseHandler.makeWorkflowContext(
            workflow: rawContext.workflow,
            uiConfig: rawContext.uiConfig,
            allOfferings: rawContext.offerings.offerings,
            presentedOfferingContext: nil,
            developerProvidedOffering: nil
        )
        var configuration = PaywallViewConfiguration(
            content: .offering(context.initialOffering),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: .mock()
        )
        configuration.workflowContext = context
        let dispose = try PaywallView(configuration: configuration).addToHierarchy()
        defer { dispose() }

        expect(configuration.presentationBridge.hasActiveWorkflow) == true
        expect(configuration.presentationBridge.displayedOffering).to(beNil())
    }

    /// A routed step that cannot render reports against the routed step, not the fallback.
    @MainActor
    func testAnUnrenderableRoutedFirstStepReportsThatStep() async throws {
        let bridge = PaywallPresentationBridge()
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialRouteStepId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(resolveBranch: { _, _, _ in "step_terminal" }),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {},
            presentationBridge: bridge
        )
        let dispose = try view.addToHierarchy()
        defer { dispose() }

        await expect(self.logger.messages).toEventuallyNot(beEmpty(), timeout: .seconds(3))
        expect(bridge.displayedOffering).to(beNil())
        let expectedMessage = Strings.workflow_paywall_invalid_state(
            currentStepId: "step_terminal",
            screenId: "screen_terminal"
        )
        self.logger.verifyMessageWasLogged(
            "\(expectedMessage): \(Self.offeringNotFoundMessage(stepID: "step_terminal"))",
            level: .error,
            expectedCount: 1
        )
    }

    @MainActor
    func testInvalidSecondScreenLogsOnce() async throws {
        let context = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialStepId: "step_terminal",
            terminalScreenJSON: Self.makeScreenJSON(offeringId: "missing_offering")
        )
        let view = WorkflowPaywallView(
            context: context,
            purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {}
        )
        let dispose = try view.addToHierarchy()
        defer { dispose() }

        await expect(self.logger.messages).toEventuallyNot(beEmpty(), timeout: .seconds(3))
        let expectedMessage = Strings.workflow_paywall_invalid_state(
            currentStepId: "step_terminal",
            screenId: "screen_terminal"
        )
        let expectedLog = "\(expectedMessage): \(Self.offeringNotFoundMessage(stepID: "step_terminal"))"
        self.logger.verifyMessageWasLogged(
            expectedLog,
            level: .error,
            expectedCount: 1
        )
    }

    #endif

    func testExitOfferOfferingIsNotStepAware() throws {
        // context.exitOfferOffering returns non-nil whenever the exit offer is configured,
        // regardless of which step is current. The binding must therefore use
        // exitOfferContext(for:currentStepId:) so it is nil on non-triggering steps.
        let context = try Self.makeContextWithExitOffer(
            singleStepFallbackId: "step_terminal",
            exitOfferOfferingId: "exit_offering_a"
        )

        expect(context.exitOfferOffering).toNot(beNil())
        expect(WorkflowPaywallView.exitOfferContext(for: context, currentStepId: "step_initial")).to(beNil())
    }

    func testExitOfferContextReturnsNilWhenNotOnTriggeringStep() throws {
        let context = try Self.makeContextWithExitOffer(
            singleStepFallbackId: "step_terminal",
            exitOfferOfferingId: "exit_offering_a"
        )

        // step_initial != step_terminal → no exit offer
        let result = WorkflowPaywallView.exitOfferContext(for: context, currentStepId: "step_initial")

        expect(result).to(beNil())
    }

    func testExitOfferContextReturnsNilWhenNoExitOfferConfigured() throws {
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")

        let result = WorkflowPaywallView.exitOfferContext(for: context, currentStepId: "step_terminal")

        expect(result).to(beNil())
    }

    func testExitOfferContextReturnsContextWhenOnTriggeringStep() throws {
        let context = try Self.makeContextWithExitOffer(
            singleStepFallbackId: "step_terminal",
            exitOfferOfferingId: "exit_offering_a"
        )

        let result = WorkflowPaywallView.exitOfferContext(for: context, currentStepId: "step_terminal")

        expect(result?.exitOfferOffering.identifier) == "exit_offering_a"
    }

    private static func makeContextWithExitOffer(
        singleStepFallbackId: String,
        exitOfferOfferingId: String
    ) throws -> WorkflowContext {
        let offeringId = "offering_test"
        let baseJSON = Self.makeScreenJSON(packages: [], offeringId: offeringId)
        let screenJSON = String(baseJSON.dropLast()) + """
        , "exit_offers": { "dismiss": { "offering_id": "\(exitOfferOfferingId)" } }
        }
        """
        let exitOffering = Offering(
            identifier: exitOfferOfferingId,
            serverDescription: "Exit offering",
            metadata: [:],
            paywall: nil,
            availablePackages: [],
            webCheckoutUrl: nil
        )
        return try Self.makeContext(
            singleStepFallbackId: singleStepFallbackId,
            terminalScreenJSON: screenJSON,
            extraOfferings: [exitOffering]
        )
    }

}

#if !os(watchOS) && !os(macOS)

// MARK: - Callback tests (single step)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    @MainActor
    func testOnPurchaseStartedFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var packageBeingPurchased: Package?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseStarted { packageBeingPurchased = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(packageBeingPurchased).toEventuallyNot(beNil())
    }

    @MainActor
    func testOnPurchaseCompletedFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var customerInfo: CustomerInfo?

        // WorkflowPaywallView stores purchaseHandler as a plain `let` (no @ObservedObject),
        // so it relies on a parent observer to trigger re-renders when purchase state changes.
        // This wrapper mirrors what PaywallView does in production.
        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseCompleted { customerInfo = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(customerInfo).toEventually(be(TestData.customerInfo))
    }

    @MainActor
    func testOnWebCheckoutOpenedFiredInWorkflow() throws {
        // The workflow owns event delivery above its retained V2 pages.
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var fireCount = 0

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onWebCheckoutOpened { fireCount += 1 }
            .addToHierarchy()

        purchaseHandler.signalWebCheckoutOpened()

        expect(fireCount).toEventually(equal(1))
    }

    @MainActor
    func testURLEventsSurviveImmediateResetInNestedWorkflowPaywall() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var configuration = PaywallViewConfiguration(
            offering: context.initialOffering,
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: purchaseHandler
        )
        configuration.workflowContext = context
        let urls: Atomic<[URL]> = .init([])
        let checkoutCount: Atomic<Int> = .init(0)
        let view = PaywallView(configuration: configuration)
            .onURLOpened { url in urls.modify { $0.append(url) } }
            .onWebCheckoutOpened { checkoutCount.modify { $0 += 1 } }
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let url = URL(string: "https://revenuecat.com/terms")!
        purchaseHandler.signalURLOpened(url)
        purchaseHandler.signalWebCheckoutOpened()
        purchaseHandler.resetForNewSession()
        purchaseHandler.signalURLOpened(url)
        purchaseHandler.signalWebCheckoutOpened()

        expect(urls.value) == [url, url]
        expect(checkoutCount.value) == 2
    }

    @MainActor
    func testOnPurchaseCancelledFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .cancelling()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var cancelled = false

        let dispose = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseCancelled { cancelled = true }
            .addToHierarchy()

        defer { dispose() }

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(cancelled).toEventually(beTrue())
    }

    @MainActor
    func testOnPurchaseFailureFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .failing(Self.failureError)
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var error: NSError?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseFailure { error = $0 }
            .addToHierarchy()

        Task {
            _ = try? await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(error).toEventually(matchError(Self.failureError))
    }

    @MainActor
    func testOnRestoreStartedFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var started = false

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreStarted { started = true }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.restorePurchases()
        }

        expect(started).toEventually(beTrue())
    }

    @MainActor
    func testOnRestoreCompletedFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var customerInfo: CustomerInfo?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreCompleted { customerInfo = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.restorePurchases()
            purchaseHandler.setRestored(TestData.customerInfo, success: false)
        }

        expect(customerInfo).toEventually(be(TestData.customerInfo))
    }

    @MainActor
    func testOnRestoreFailureFiredInWorkflow() throws {
        let purchaseHandler: PurchaseHandler = .failing(Self.failureError)
        let context = try Self.makeContext(singleStepFallbackId: "step_terminal")
        var error: NSError?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreFailure { error = $0 }
            .addToHierarchy()

        Task {
            _ = try? await purchaseHandler.restorePurchases()
        }

        expect(error).toEventually(matchError(Self.failureError))
    }

    private static let failureError: Error = ErrorCode.storeProblemError

}

// MARK: - Callback tests (non-initial step)
// These tests verify that purchase/restore callbacks fire when the workflow renders
// a non-initial step. WorkflowPaywallView uses a shared purchaseHandler across all
// steps — these tests confirm the callbacks are wired correctly regardless of step
// position. Navigation behavior itself is tested in WorkflowNavigator unit tests.

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    @MainActor
    func testOnPurchaseStartedFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        // Start the workflow on step_b (a non-initial step) to verify callbacks
        // are wired on any step, not just the first one.
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var packageBeingPurchased: Package?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseStarted { packageBeingPurchased = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(packageBeingPurchased).toEventuallyNot(beNil())
    }

    @MainActor
    func testOnPurchaseCompletedFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var customerInfo: CustomerInfo?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseCompleted { customerInfo = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(customerInfo).toEventually(be(TestData.customerInfo))
    }

    @MainActor
    func testOnPurchaseCancelledFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .cancelling()
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var cancelled = false

        let dispose = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseCancelled { cancelled = true }
            .addToHierarchy()

        defer { dispose() }

        Task {
            _ = try await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(cancelled).toEventually(beTrue())
    }

    @MainActor
    func testOnPurchaseFailureFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .failing(Self.failureError)
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var error: NSError?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onPurchaseFailure { error = $0 }
            .addToHierarchy()

        Task {
            _ = try? await purchaseHandler.purchase(package: TestData.annualPackage)
        }

        expect(error).toEventually(matchError(Self.failureError))
    }

    @MainActor
    func testOnRestoreStartedFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var started = false

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreStarted { started = true }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.restorePurchases()
        }

        expect(started).toEventually(beTrue())
    }

    @MainActor
    func testOnRestoreCompletedFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .mock()
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var customerInfo: CustomerInfo?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreCompleted { customerInfo = $0 }
            .addToHierarchy()

        Task {
            _ = try await purchaseHandler.restorePurchases()
            purchaseHandler.setRestored(TestData.customerInfo, success: false)
        }

        expect(customerInfo).toEventually(be(TestData.customerInfo))
    }

    @MainActor
    func testOnRestoreFailureFiredFromNonInitialStep() throws {
        let purchaseHandler: PurchaseHandler = .failing(Self.failureError)
        let context = try Self.makeContextStartingAt(stepId: "step_b")
        var error: NSError?

        _ = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .onRestoreFailure { error = $0 }
            .addToHierarchy()

        Task {
            _ = try? await purchaseHandler.restorePurchases()
        }

        expect(error).toEventually(matchError(Self.failureError))
    }

}

// MARK: - Trace id wiring

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    #if os(iOS)
    @MainActor
    func testNamedWorkflowPaywallReportsImpressionAndCloseThroughOnFlowEvent() async throws {
        let suiteName = UUID().uuidString
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxyURL = Purchases.proxyURL
        let animationsEnabled = UIView.areAnimationsEnabled

        Purchases.clearSingleton()
        Purchases.proxyURL = try XCTUnwrap(URL(string: "http://127.0.0.1:1"))
        defer {
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxyURL
            userDefaults.removePersistentDomain(forName: suiteName)
            UIView.setAnimationsEnabled(animationsEnabled)
        }
        Purchases.configure(with: Configuration.Builder(withAPIKey: "test_flow_event_callbacks")
            .with(userDefaults: userDefaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))

        let fixture = try Self.makeContext(
            singleStepFallbackId: nil,
            initialScreenJSON: Self.makeScreenJSON(extraKeysJSON: #""name": "Premium offer""#),
            initialStepJSON: """
            "step_initial": {
                "id": "step_initial",
                "type": "screen",
                "screen_id": "screen_initial",
                "metadata": { "screen_type": ["paywall"] }
            },
            """
        )
        let context = try WorkflowPreview.makeContext(
            workflow: fixture.workflow,
            offerings: [fixture.initialOffering],
            uiConfig: fixture.uiConfig
        )
        let impression = expectation(description: "Paywall impression callback")
        let close = expectation(description: "Paywall close callback")
        let callbacks: Atomic<[FlowEvent]> = .init([])

        // Inject the Flow fixture using the SDK's preview initializer so the test can exercise
        // the app-facing callback with real rendered content and without fetching a backend Flow.
        do {
            let dispose = try PaywallView(
                workflowContext: context,
                introEligibility: .producing(eligibility: .eligible)
            )
            .onFlowEvent { event in
                switch event.property(for: FlowEvent.Keys.eventType) {
                case FlowEvent.EventTypes.paywallImpression:
                    callbacks.modify { $0.append(event) }
                    impression.fulfill()
                case FlowEvent.EventTypes.paywallClose:
                    callbacks.modify { $0.append(event) }
                    close.fulfill()
                default:
                    break
                }
            }
            .addToHierarchy()
            defer { dispose() }

            await self.fulfillment(of: [impression], timeout: 3)
        }

        await self.fulfillment(of: [close], timeout: 3)
        let events = callbacks.value
        XCTAssertEqual(events.compactMap { $0.property(for: FlowEvent.Keys.eventType) }, [
            FlowEvent.EventTypes.paywallImpression, FlowEvent.EventTypes.paywallClose
        ])
        XCTAssertEqual(events.compactMap { $0.property(for: FlowEvent.Keys.stepId) }, [
            "step_initial", "step_initial"
        ])
        XCTAssertEqual(events.compactMap { $0.property(for: FlowEvent.Keys.flowName) }, ["Test", "Test"])
        XCTAssertEqual(events.compactMap { $0.property(for: FlowEvent.Keys.screenName) }, [
            "Premium offer", "Premium offer"
        ])
    }
    #endif

    /// `PaywallsV2View`'s `traceId` defaults to `nil`, so dropping the argument would compile silently.
    @MainActor
    func testPaywallEventCarriesTheSameTraceIdAsTheWorkflowEvent() async throws {
        let paywallEvents: Atomic<[PaywallEvent]> = .init([])
        let workflowEvents: Atomic<[WorkflowEvent]> = .init([])
        let (purchases, purchaseHandler) = Self.makeEventRecordingPurchaseHandler(paywallEvents: paywallEvents)
        purchases.trackWorkflowEventBlock = { event in
            workflowEvents.modify { $0.append(event) }
        }
        let context = try Self.makeContextStartingAt(stepId: "step_a")

        let dispose = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .addToHierarchy()
        defer { dispose() }

        await expect(paywallEvents.value).toEventually(
            containElementSatisfying { Self.isImpression($0) },
            timeout: .seconds(3)
        )
        await expect(workflowEvents.value).toEventually(
            containElementSatisfying { Self.isStepStarted($0) },
            timeout: .seconds(3)
        )

        let impression = try XCTUnwrap(paywallEvents.value.first { Self.isImpression($0) })
        let stepStarted = try XCTUnwrap(workflowEvents.value.first { Self.isStepStarted($0) })

        let paywallTraceId = try XCTUnwrap(impression.data.traceId, "paywall event carried no trace id")
        let workflowTraceId = try XCTUnwrap(stepStarted.data.traceId, "workflow event carried no trace id")
        expect(paywallTraceId) == workflowTraceId
    }

    /// A checkpoint-started workflow has to report the trace id its checkpoint hit carries.
    @MainActor
    func testEventsUseTheTraceIdTheContextCarries() async throws {
        let paywallEvents: Atomic<[PaywallEvent]> = .init([])
        let workflowEvents: Atomic<[WorkflowEvent]> = .init([])
        let (purchases, purchaseHandler) = Self.makeEventRecordingPurchaseHandler(paywallEvents: paywallEvents)
        purchases.trackWorkflowEventBlock = { event in
            workflowEvents.modify { $0.append(event) }
        }
        let context = try Self.makeContextStartingAt(stepId: "step_a", traceId: "checkpoint-trace")

        let dispose = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .addToHierarchy()
        defer { dispose() }

        await expect(paywallEvents.value).toEventually(
            containElementSatisfying { Self.isImpression($0) },
            timeout: .seconds(3)
        )
        await expect(workflowEvents.value).toEventually(
            containElementSatisfying { Self.isStepStarted($0) },
            timeout: .seconds(3)
        )

        expect(workflowEvents.value.first { Self.isStepStarted($0) }?.data.traceId) == "checkpoint-trace"
        expect(paywallEvents.value.first { Self.isImpression($0) }?.data.traceId) == "checkpoint-trace"
    }

    @MainActor
    func testPaywallImpressionCarriesThePaywallIdFromTheScreen() async throws {
        let paywallEvents: Atomic<[PaywallEvent]> = .init([])
        let (_, purchaseHandler) = Self.makeEventRecordingPurchaseHandler(paywallEvents: paywallEvents)
        let context = try Self.makeContextStartingAt(stepId: "step_a")

        let dispose = try WorkflowPurchaseObserver(purchaseHandler: purchaseHandler, context: context)
            .addToHierarchy()
        defer { dispose() }

        await expect(paywallEvents.value).toEventually(
            containElementSatisfying { Self.isImpression($0) },
            timeout: .seconds(3)
        )

        let impression = try XCTUnwrap(paywallEvents.value.first { Self.isImpression($0) })
        expect(impression.data.paywallIdentifier) == "screen_a"
    }

    /// Re-entering a step mints a fresh paywall session and fires a second `paywall_viewed`
    /// (`PaywallsV2View.onChangeOf(isActiveWorkflowPage)`). The trace id identifies the presentation, not
    /// the visit, so it has to survive that. Driven at the `PaywallsV2View` seam because the page's
    /// activation is the only part of navigation reachable without simulating a tap.
    @MainActor
    func testReenteringAWorkflowPageKeepsTheTraceIdOnTheSecondImpression() async throws {
        let paywallEvents: Atomic<[PaywallEvent]> = .init([])
        let (_, purchaseHandler) = Self.makeEventRecordingPurchaseHandler(paywallEvents: paywallEvents)
        var checkpointImpressions: [FlowEvent] = []
        purchaseHandler.checkpointFlowEventHandler = { event in
            if event.property(for: FlowEvent.Keys.eventType) == FlowEvent.EventTypes.paywallImpression {
                checkpointImpressions.append(event)
            }
        }
        let context = try Self.makeContextStartingAt(stepId: "step_a")
        let screen = try XCTUnwrap(context.workflow.screens["screen_a"])
        let activation = WorkflowPageActivation(isActive: true)

        let dispose = try WorkflowPageActivationHost(
            activation: activation,
            paywallComponents: WorkflowScreenMapper.toPaywallComponents(
                screen: screen,
                uiConfig: context.uiConfig
            ),
            offering: context.initialOffering,
            purchaseHandler: purchaseHandler,
            traceId: Self.reentryTraceId
        ).addToHierarchy()

        defer { dispose() }

        await expect(Self.impressionData(in: paywallEvents.value)).toEventually(
            haveCount(1),
            timeout: .seconds(3)
        )

        // Navigate away and back. The page stays mounted, it just stops being the current step.
        // The render pass in between is required, otherwise both flips coalesce into no change at all.
        activation.isActive = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        activation.isActive = true

        await expect(Self.impressionData(in: paywallEvents.value)).toEventually(
            haveCount(2),
            timeout: .seconds(3)
        )

        let impressions = Self.impressionData(in: paywallEvents.value)
        expect(impressions.map(\.traceId)) == [Self.reentryTraceId, Self.reentryTraceId]

        let firstVisit = try XCTUnwrap(impressions.first)
        let secondVisit = try XCTUnwrap(impressions.dropFirst().first)
        expect(firstVisit.sessionIdentifier) != secondVisit.sessionIdentifier
        XCTAssertEqual(checkpointImpressions.count, 2)
        XCTAssertEqual(checkpointImpressions.map { $0.property(for: FlowEvent.Keys.traceId) },
                       [Self.reentryTraceId, Self.reentryTraceId])
    }

    private static let reentryTraceId = "trace_reentry"

    private static func isImpression(_ event: PaywallEvent) -> Bool {
        if case .impression = event { return true }
        return false
    }

    private static func isStepStarted(_ event: WorkflowEvent) -> Bool {
        if case .stepStarted = event { return true }
        return false
    }

    private static func impressionData(in events: [PaywallEvent]) -> [PaywallEvent.Data] {
        return events.filter { Self.isImpression($0) }.map(\.data)
    }

    private static func makeEventRecordingPurchaseHandler(
        paywallEvents: Atomic<[PaywallEvent]>
    ) -> (MockPurchases, PurchaseHandler) {
        let purchases = MockPurchases { _, _, _ in
            return (transaction: nil, customerInfo: TestData.customerInfo, userCancelled: false)
        } restorePurchases: {
            return TestData.customerInfo
        } trackEvent: { event in
            paywallEvents.modify { $0.append(event) }
        } customerInfo: {
            return TestData.customerInfo
        }
        let purchaseHandler = PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(purchases: purchases, eventDispatcher: PaywallEventTrackerTestDispatcher.value),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
        return (purchases, purchaseHandler)
    }

}

/// Lets a test flip a workflow page between current and not-current, the signal
/// `WorkflowPaywallView` feeds `PaywallsV2View` on every navigation.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class WorkflowPageActivation: ObservableObject {

    @Published var isActive: Bool

    init(isActive: Bool) {
        self.isActive = isActive
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct WorkflowPageActivationHost: View {

    @ObservedObject var activation: WorkflowPageActivation
    let paywallComponents: Offering.PaywallComponents
    let offering: Offering
    let purchaseHandler: PurchaseHandler
    let traceId: String

    var body: some View {
        PaywallsV2View(
            paywallComponents: self.paywallComponents,
            offering: self.offering,
            purchaseHandler: self.purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            onDismiss: {},
            failedToLoadFont: { _ in },
            colorScheme: .light,
            isActiveWorkflowPage: self.activation.isActive,
            workflowScreenType: [WorkflowScreenType.paywall],
            workflowId: "wf_non_initial_test",
            stepId: "step_a",
            traceId: self.traceId
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class OfferingBox {

    var offering: Offering?

    init(_ offering: Offering?) {
        self.offering = offering
    }

}

// MARK: - Callback test helpers

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct DisplayedOfferingRebuildHost: View {

    @ObservedObject var activation: WorkflowPageActivation
    let offering: Offering
    let purchaseHandler: PurchaseHandler
    let didRebuild: () -> Void

    var body: some View {
        PaywallView(configuration: .init(
            offering: self.offering,
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: self.purchaseHandler
        ))
        .opacity(self.activation.isActive ? 1 : 0.9)
        .onChangeOf(self.activation.isActive) { _ in self.didRebuild() }
    }

}

/// Mirrors the @StateObject role that PaywallView plays in production:
/// WorkflowPaywallView stores purchaseHandler as a plain `let`, so it needs
/// an observing parent to trigger re-renders when purchase state changes.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct WorkflowPurchaseObserver: View {

    @ObservedObject var purchaseHandler: PurchaseHandler
    let context: WorkflowContext

    var body: some View {
        WorkflowPaywallView(
            context: context,
            purchaseHandler: purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: {}
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    static func makeExperimentContext() throws -> WorkflowContext {
        let branch = """
        {"type":"branch","routes":[{"audience_id":"gold","step_id":"variant"}],"fallback_step_id":"fallback"}
        """
        return try makeContext(workflowJSON: """
        {"id":"experiment","display_name":"Experiment","initial_step_id":"start","single_step_fallback_id":"start",
         "steps":{
            \(workflowStepJSON(id: "start", screenId: "start", componentId: "continue", actionJSON: branch))
            "variant":{"id":"variant","type":"screen","screen_id":"variant"},
            "fallback":{"id":"fallback","type":"screen","screen_id":"fallback"}},
         "screens":{"start":\(makeScreenJSON()),"variant":\(makeScreenJSON()),"fallback":\(makeScreenJSON())},
         "ui_config":{"app":{"colors":{},"fonts":{}},"localizations":{}}}
        """)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension WorkflowPaywallViewTests {

    static func makeNavigationContext(
        nextOffering: Offering,
        actionJSON: String = #"{ "type": "step", "step_id": "step_terminal" }"#,
        entryCheckpointIdentifier: String? = nil
    ) throws -> WorkflowContext {
        let buttonJSON = """
        { "type": "button", "id": "continue_button",
          "action": { "type": "close_workflow", "use_native_if_possible": true },
          "stack": \(Self.stackJSON(components: "[]")) }
        """
        let screenJSON = Self.makeScreenJSON().replacingOccurrences(
            of: Self.stackJSON(components: "[]"), with: Self.stackJSON(components: "[\(buttonJSON)]")
        )
        return try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialScreenJSON: screenJSON,
            initialStepJSON: Self.workflowStepJSON(
                id: "step_initial", screenId: "screen_initial",
                componentId: "continue_button", actionJSON: actionJSON
            ),
            terminalScreenJSON: Self.makeScreenJSON(offeringId: nextOffering.identifier),
            extraOfferings: [nextOffering], entryCheckpointIdentifier: entryCheckpointIdentifier
        )
    }

    /// Creates a two-step workflow (step_a, step_b) with initial_step_id set to stepId.
    /// Use this to exercise callbacks from a non-initial step without requiring navigation.
    static func makeContextStartingAt(stepId: String, traceId: String? = nil) throws -> WorkflowContext {
        let offeringId = "offering_test"
        let workflowJSON = """
        {
          "id": "wf_non_initial_test",
          "display_name": "Non-Initial Test",
          "initial_step_id": "\(stepId)",
          "single_step_fallback_id": "step_a",
          "steps": {
            "step_a": { "id": "step_a", "type": "screen", "screen_id": "screen_a" },
            "step_b": { "id": "step_b", "type": "screen", "screen_id": "screen_b" }
          },
          "screens": {
            "screen_a": \(makeScreenJSON(packages: [], offeringId: offeringId)),
            "screen_b": \(makeScreenJSON(packages: [], offeringId: offeringId))
          },
          "ui_config": {
            "app": { "colors": {}, "fonts": {} },
            "localizations": {}
          }
        }
        """
        return try makeContext(workflowJSON: workflowJSON, traceId: traceId)
    }

}

// Note: callbacks are not re-tested across a live, in-flight step transition.
// WorkflowPaywallView holds a single `purchaseHandler` (a plain `let`) above the per-step
// PaywallsV2View subtrees that navigation swaps, so callback forwarding is step-independent
// by construction; the non-initial-step tests above already cover "fires from a step the
// view did not start on". Navigation/transition mechanics are covered by WorkflowNavigator
// and transition-state unit tests. Verifying callbacks during the animated two-page window
// needs UI automation (Maestro), not a unit-test seam.

// MARK: - Checkpoint gate

#if !os(watchOS) && !os(macOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallViewTests {

    func testDismissalActionNavigatesBackWhileTheGateIsUnresolvedEvenAfterPurchase() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: true,
            hasPurchasedInSession: true,
            hasUnresolvedGate: true
        )

        expect(action) == .navigateBack
    }

    func testDismissalActionDismissesAsNavigatedBackAtRootWhileTheGateIsUnresolved() {
        let action = WorkflowPaywallView.dismissalAction(
            canNavigateBack: false,
            hasPurchasedInSession: true,
            hasUnresolvedGate: true,
            dismissalReason: .close
        )

        expect(action) == .dismissWorkflow(.navigatedBack)
    }

    func testHasCompletedInSessionIsFalseAfterPurchaseWhileTheGateIsUnresolved() {
        expect(
            WorkflowPaywallView.hasCompletedInSession(
                hasPurchasedInSession: true,
                hasCompletedWorkflowInSession: true,
                hasUnresolvedGate: true
            )
        ) == false
    }

    @MainActor
    func testSatisfiedInitialHardGateDismissesWithoutRenderingOrEvents() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: ["pro"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await expect(harness.dismissals.value).toEventually(equal(1), timeout: .seconds(3))
        expect(harness.gateController.status) == .passed
        await expect(harness.paywallEvents.value).toNever(
            containElementSatisfying { Self.isImpression($0) },
            until: .milliseconds(500)
        )
        expect(harness.workflowEvents.value).to(beEmpty())
    }

    @MainActor
    func testUnsatisfiedInitialHardGateRendersAndReportsNotPassed() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: ["unrelated"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await expect(harness.paywallEvents.value).toEventually(
            containElementSatisfying { Self.isImpression($0) },
            timeout: .seconds(3)
        )
        expect(harness.gateController.status) == .notPassed
        expect(harness.dismissals.value) == 0
    }

    @MainActor
    func testCancelledEntryReadCannotPassTheGateWhenTheRequestIgnoresCancellation() async throws {
        let pendingRead = Atomic<CheckedContinuation<CustomerInfo, Never>?>(nil)
        let customerInfo = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"])
        let harness = try WorkflowGateHarness(activeEntitlements: [], gateRead: {
            await withCheckedContinuation { pendingRead.value = $0 }
        })
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro")))
            .addToHierarchy()
        defer {
            pendingRead.value?.resume(returning: customerInfo)
            dispose()
        }

        await expect(pendingRead.value != nil).toEventually(beTrue(), timeout: .seconds(3))
        let entryTask = try XCTUnwrap(harness.gateController.entryTask)
        harness.gateController.cancelEntry()
        try XCTUnwrap(pendingRead.value).resume(returning: customerInfo)
        pendingRead.value = nil
        await entryTask.value

        expect(harness.gateController.status) == .notPassed
        expect(harness.dismissals.value) == 0
        expect(harness.paywallEvents.value).to(beEmpty())
    }

    @MainActor
    func testPresentationCompletionWaitsForTheHardGateAndDismissesOnlyOnce() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [])
        let bridge = PaywallPresentationBridge()
        let view = WorkflowPaywallView(
            context: try Self.makeGatedContext(firstGating: Self.hardGating("premium")),
            purchaseHandler: harness.purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: { harness.dismissals.modify { $0 += 1 } },
            presentationBridge: bridge, checkpointGateController: harness.gateController
        )
        let dispose = try view.addToHierarchy()
        defer { dispose() }
        await harness.waitUntilPresented()

        let unrelatedRestore = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"])
        expect(harness.gateController.update(customerInfo: unrelatedRestore)) == .blocked
        expect(bridge.completeAndDismiss()) == true
        expect(harness.dismissals.value) == 0

        let qualifyingRestore = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["premium"])
        expect(harness.gateController.update(customerInfo: qualifyingRestore)) == .passed
        expect(bridge.completeAndDismiss()) == true
        expect(bridge.completeAndDismiss()) == true
        expect(harness.dismissals.value) == 1
    }

    @MainActor
    func testQualifyingPurchaseAfterAnUnrelatedPurchaseDismisses() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["unrelated"])
        let completions = Atomic(0)
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro")))
            .onPurchaseCompleted { _ in completions.modify { $0 += 1 } }
            .addToHierarchy()
        defer { dispose() }
        await harness.waitUntilPresented()

        try await harness.purchaseHandler.purchase(package: TestData.annualPackage)
        await expect(completions.value).toEventually(equal(1))
        expect(harness.dismissals.value) == 0
        harness.operationCustomerInfo.value = try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"])
        try await harness.purchaseHandler.purchase(package: TestData.monthlyPackage)

        await expect(harness.dismissals.value).toEventually(equal(1))
        expect(harness.gateController.status) == .passed
        expect(completions.value) == 2
    }

    @MainActor
    func testRestoreCompletionReachesTheHostBeforeGateDismissal() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["pro"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro")))
            .onRestoreCompleted { _ in harness.callbacks.modify { $0.append("restore") } }
            .addToHierarchy()
        defer { dispose() }
        await harness.waitUntilPresented()

        try await harness.restore()

        await expect(harness.callbacks.value).toEventually(equal(["restore", "dismiss"]))
    }

    @MainActor
    func testUnrelatedPurchaseCancelsTheOlderGateReadAndRendersTheBlockedPage() async throws {
        let read = AsyncStream<CustomerInfo>.makeStream()
        let started = Atomic(false)
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["unrelated"], gateRead: {
            started.value = true
            for await info in read.stream { return info }
            throw CancellationError()
        })
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro")))
            .addToHierarchy()
        defer { read.continuation.finish(); dispose() }
        await expect(started.value).toEventually(beTrue())

        try await harness.purchaseHandler.purchase(package: TestData.annualPackage)
        read.continuation.yield(try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"]))

        await harness.waitUntilPresented()
        await expect(harness.dismissals.value).toNever(beGreaterThan(0), until: .milliseconds(300))
        expect(harness.gateController.status) == .notPassed
        expect(harness.gateController.entryTask).to(beNil())
    }

    @MainActor
    func testCloseWorkflowCancelsAPendingForwardGateRead() async throws {
        let read = AsyncStream<CustomerInfo>.makeStream()
        let started = Atomic(false)
        let harness = try WorkflowGateHarness(activeEntitlements: [], gateRead: {
            started.value = true
            for await info in read.stream { return info }
            throw CancellationError()
        })
        let coordinator = NativePaywallCloseCoordinator()
        let dispose = try harness.host(Self.makeGatedContext(
            secondGating: Self.hardGating("pro"), includeNativeNavigationButtons: true
        ))
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        .addToHierarchy()
        defer { read.continuation.finish(); dispose() }
        await expect(coordinator.actions.count).toEventually(equal(2))
        let forward = try XCTUnwrap(coordinator.actions.first { !$0.isWorkflowClose })
        let close = try XCTUnwrap(coordinator.actions.first { $0.isWorkflowClose })

        try await forward.perform()
        await expect(started.value).toEventually(beTrue())
        try await close.perform()

        expect(harness.dismissals.value) == 1
        expect(harness.gateController.entryTask).to(beNil())
        read.continuation.yield(try CheckpointTestFixtures.customerInfo(activeEntitlements: ["pro"]))
        await expect(harness.dismissals.value).toNever(beGreaterThan(1), until: .milliseconds(300))
        expect(harness.gateController.status) == .notPassed
    }

    #if os(iOS)
    // Unlike the other reappearance tests, this one stays out of RevenueCatUIHostedTests: in the host app, hiding
    // the paywall from the purchase callback races the post-purchase dismissal, and the test fails intermittently.
    @MainActor
    func testPassedPurchaseFinishesAfterTheCompletionCallbackTemporarilyHidesTheWorkflow() async throws {
        try await self.assertOperationCompletingWhileHiddenPassesAfterReappearance(
            isRestore: false, hidesInCompletionCallback: true
        )
    }
    #endif

    @MainActor
    func testOnlyStandalonePagesRequestPurchaseDismissal() async throws {
        let context = try Self.makeGatedContext()
        let screen = try XCTUnwrap(context.workflow.screens["screen_a"])
        for isActiveWorkflowPage in [nil, true, false] as [Bool?] {
            let purchaseHandler = PurchaseHandler.mock()
            let callbacks = Atomic<[String]>([])
            let appeared = Atomic(false)
            let dispose = try PurchaseDismissalPageHost(
                purchaseHandler: purchaseHandler,
                paywallComponents: WorkflowScreenMapper.toPaywallComponents(
                    screen: screen, uiConfig: context.uiConfig
                ),
                offering: context.initialOffering,
                isActiveWorkflowPage: isActiveWorkflowPage,
                onDismiss: { callbacks.modify { $0.append("dismiss") } }
            )
            .onAppear { appeared.value = true }
            .onPurchaseCompleted { _ in callbacks.modify { $0.append("purchase") } }
            .addToHierarchy()
            defer { dispose() }
            await expect(appeared.value).toEventually(beTrue())

            try await purchaseHandler.purchase(package: TestData.annualPackage)

            if isActiveWorkflowPage == nil {
                await expect(callbacks.value).toEventually(equal(["purchase", "dismiss"]))
            } else {
                await expect(callbacks.value).toEventually(equal(["purchase"]))
                await expect(callbacks.value).toNever(contain("dismiss"), until: .milliseconds(300))
            }
        }
    }

    @MainActor
    func testQualifyingPurchasePassesTheHardGateAndDismissesOnce() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["premium"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await harness.waitUntilPresented()
        try await harness.purchaseHandler.purchase(package: TestData.annualPackage)

        await expect(harness.dismissals.value).toEventually(equal(1), timeout: .seconds(3))
        expect(harness.gateController.status) == .passed
        await expect(harness.dismissals.value).toNever(beGreaterThan(1), until: .milliseconds(300))
    }

    @MainActor
    func testUnrelatedPurchaseSucceedsButKeepsTheHardGateUnresolved() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["unrelated"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await harness.waitUntilPresented()
        try await harness.purchaseHandler.purchase(package: TestData.annualPackage)

        expect(harness.purchaseHandler.hasPurchasedInSession) == true
        await expect(harness.dismissals.value).toNever(beGreaterThan(0), until: .milliseconds(500))
        expect(harness.gateController.status) == .notPassed
    }

    @MainActor
    func testQualifyingRestorePassesTheHardGateAndDismisses() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["pro"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await harness.waitUntilPresented()
        try await harness.restore()

        await expect(harness.dismissals.value).toEventually(equal(1), timeout: .seconds(3))
        expect(harness.gateController.status) == .passed
    }

    @MainActor
    func testUnrelatedRestoreKeepsTheHardGateUnresolved() async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["unrelated"])
        let dispose = try harness.host(Self.makeGatedContext(firstGating: Self.hardGating("pro", "premium")))
            .addToHierarchy()
        defer { dispose() }

        await harness.waitUntilPresented()
        try await harness.restore()

        await expect(harness.dismissals.value).toNever(beGreaterThan(0), until: .milliseconds(500))
        expect(harness.gateController.status) == .notPassed
    }

    @MainActor
    func testForwardTriggerOnABlockedHardStepIsConsumedWithoutNavigating() throws {
        let harness = try WorkflowGateHarness(activeEntitlements: ["pro"])
        let view = harness.view(try Self.makeGatedContext(
            firstGating: Self.hardGating("premium"),
            secondGating: Self.hardGating("pro")
        ))

        expect(view.handleTriggeredNavigation(componentId: "continue_button")) == true

        expect(harness.dismissals.value) == 0
    }

}

/// Supplies the purchase observation and completion preference that `PaywallView` owns in production.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PurchaseDismissalPageHost: View {

    @ObservedObject var purchaseHandler: PurchaseHandler
    let paywallComponents: Offering.PaywallComponents
    let offering: Offering
    let isActiveWorkflowPage: Bool?
    let onDismiss: () -> Void

    var body: some View {
        PaywallsV2View(
            paywallComponents: self.paywallComponents,
            offering: self.offering,
            purchaseHandler: self.purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            onDismiss: self.onDismiss,
            failedToLoadFont: { _ in },
            colorScheme: .light,
            isActiveWorkflowPage: self.isActiveWorkflowPage
        )
        .preference(
            key: PurchasedResultPreferenceKey.self,
            value: .init(data: self.purchaseHandler.sessionPurchaseResult, diffKey: nil)
        )
    }

}

#endif

#endif // !os(watchOS) && !os(macOS)

#endif
