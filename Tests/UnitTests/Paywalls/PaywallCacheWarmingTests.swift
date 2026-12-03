//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallCacheWarmingTests.swift
//
//  Created by Nacho Soto on 8/7/23.

import Nimble
@_spi(Internal) @testable import RevenueCat
import XCTest

#if canImport(UIKit)
import UIKit
#endif

#if canImport(AppKit)
import AppKit
#endif

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
final class PaywallCacheWarmingTests: TestCase {

    private var eligibilityChecker: MockTrialOrIntroPriceEligibilityChecker!
    private var cache: PaywallCacheWarmingType!
    private var delayedEligibilityChecker: DelayedIntroEligibilityChecker?
    private var eligibilityWarmupTasks: [Task<Void, Never>] = []

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.eligibilityChecker = .init()
        self.cache = PaywallCacheWarming(introEligibiltyChecker: self.eligibilityChecker)
    }

    override func tearDown() async throws {
        // Drain checks even if an assertion failed while a warm-up was suspended.
        self.delayedEligibilityChecker?.completeAll()
        for task in self.eligibilityWarmupTasks {
            await task.value
        }
        self.eligibilityWarmupTasks.removeAll()
        self.delayedEligibilityChecker = nil
        try await super.tearDown()
    }

    func testOfferingsWithNoProductsDoesNotCheckEligibility() async throws {
        await self.cache.prewarmEligibilityCache(
            offerings: try Self.createOfferings([
                Self.createOffering(
                    identifier: Self.offeringIdentifier,
                    paywall: nil,
                    products: []
                )
            ])
        )

        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStore) == false
    }

    func testWarmsUpEligibilityCacheForCurrentOfferingFirstThenRest() async throws {
        let offerings = try Self.createOfferings([
            Self.createOffering(
                identifier: Self.offeringIdentifier,
                paywall: nil,
                products: [
                    (.monthly, "product_1"),
                    (.weekly, "product_2")
                ]
            ),
            Self.createOffering(
                identifier: "offering_2",
                paywall: nil,
                products: [
                    (.annual, "product_3")
                ]
            )
        ])

        let expectedCurrent: Set<String> = ["product_1", "product_2"]
        let expectedRemaining: Set<String> = ["product_3"]

        await self.cache.prewarmEligibilityCache(offerings: offerings)

        // Two staggered calls: the current offering's products first, then the rest.
        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStore) == true
        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreCount) == 2

        let invocations = self.eligibilityChecker
            .invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreParametersList
        expect(invocations.first) == expectedCurrent
        expect(invocations.last) == expectedRemaining

        self.logger.verifyMessageWasLogged(
            Strings.paywalls.warming_up_eligibility_cache(products: expectedCurrent),
            level: .debug
        )
        self.logger.verifyMessageWasLogged(
            Strings.paywalls.warming_up_eligibility_cache(products: expectedRemaining),
            level: .debug
        )
    }

    func testWarmsUpEligibilityCacheOnlyOnceForSameOfferings() async throws {
        let offerings = try Self.createOfferings([
            Self.createOffering(
                identifier: Self.offeringIdentifier,
                paywall: nil,
                products: [
                    (.monthly, "product_1")
                ]
            )
        ])

        await self.cache.prewarmEligibilityCache(offerings: offerings)
        await self.cache.prewarmEligibilityCache(offerings: offerings)

        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStore) == true
        // Only one call for the current offering; the second `prewarmEligibilityCache` is a no-op
        // because all products are already in the warmed set.
        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreCount) == 1

        self.logger.verifyMessageWasLogged(
            Strings.paywalls.warming_up_eligibility_cache(products: ["product_1"]),
            level: .debug,
            expectedCount: 1
        )
    }

    func testWarmsUpEligibilityCacheIncrementallyForNewProducts() async throws {
        let firstOfferings = try Self.createOfferings([
            Self.createOffering(
                identifier: Self.offeringIdentifier,
                paywall: nil,
                products: [
                    (.monthly, "product_1")
                ]
            )
        ])

        let secondOfferings = try Self.createOfferings([
            Self.createOffering(
                identifier: Self.offeringIdentifier,
                paywall: nil,
                products: [
                    (.monthly, "product_1"),
                    (.weekly, "product_2")
                ]
            ),
            Self.createOffering(
                identifier: "offering_2",
                paywall: nil,
                products: [
                    (.annual, "product_3")
                ]
            )
        ])

        await self.cache.prewarmEligibilityCache(offerings: firstOfferings)
        await self.cache.prewarmEligibilityCache(offerings: secondOfferings)

        // The second call should only warm up products that haven't been warmed yet.
        // Current offering already had `product_1`, so only `product_2` is new there.
        // Then the remaining offering's `product_3` is warmed.
        let invocations = self.eligibilityChecker
            .invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreParametersList
        expect(invocations) == [
            ["product_1"],
            ["product_2"],
            ["product_3"]
        ]
    }

    func testClearEligibilityCacheAllowsRewarming() async throws {
        let offerings = try Self.createOfferings([
            Self.createOffering(
                identifier: Self.offeringIdentifier,
                paywall: nil,
                products: [
                    (.monthly, "product_1")
                ]
            )
        ])

        await self.cache.prewarmEligibilityCache(offerings: offerings)
        await self.cache.clearEligibilityCache()
        await self.cache.prewarmEligibilityCache(offerings: offerings)

        expect(self.eligibilityChecker.invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreCount) == 2

        let invocations = self.eligibilityChecker
            .invokedCheckTrialOrIntroPriceEligibilityFromOptimalStoreParametersList
        expect(invocations) == [["product_1"], ["product_1"]]
    }

    func testOverlappingWarmupsShareCurrentAndRemainingChecks() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let offerings = try Self.eligibilityOfferings(current: "current", other: ["other"])
        let first = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["current"]]))

        let second = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 1)
        expect(checker.invocations) == [["current"]]

        checker.complete(productIdentifiers: ["current"], with: [:])
        await expect(checker.invocations).toEventually(equal([["current"], ["other"]]))

        let third = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 2)
        expect(checker.invocations) == [["current"], ["other"]]

        checker.complete(productIdentifiers: ["other"], with: [:])
        await self.fulfillment(of: [first, second, third], timeout: 5)
        let cached = self.startEligibilityWarmup(offerings)
        await self.fulfillment(of: [cached], timeout: 5)
        expect(checker.invocations) == [["current"], ["other"]]
    }

    func testOverlappingWarmupPrioritizesNewCurrentOfferingAndRetainsNewProducts() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let first = self.startEligibilityWarmup(
            try Self.eligibilityOfferings(current: "first_current", other: ["next_current", "other"])
        )
        await expect(checker.invocations).toEventually(equal([["first_current"]]))

        let second = self.startEligibilityWarmup(
            try Self.eligibilityOfferings(current: "next_current", other: ["other", "new_other"])
        )
        try await self.waitForWarmupJoins(count: 1)
        expect(checker.invocations) == [["first_current"]]

        checker.complete(productIdentifiers: ["first_current"], with: [:])
        await expect(checker.invocations).toEventually(equal([["first_current"], ["next_current"]]))
        checker.complete(productIdentifiers: ["next_current"], with: [:])
        await expect(checker.invocations).toEventually(equal([
            ["first_current"], ["next_current"], ["other", "new_other"]
        ]))
        checker.complete(productIdentifiers: ["other", "new_other"], with: [:])
        await self.fulfillment(of: [first, second], timeout: 5)
    }

    func testDirectEligibilityRequestCompletesWhileCurrentOfferingWarmupIsPending() async throws {
        let checker = DelayedIntroEligibilityChecker()
        self.delayedEligibilityChecker = checker
        let cachingChecker = CachingTrialOrIntroPriceEligibilityChecker(checker: checker)
        self.cache = PaywallCacheWarming(introEligibiltyChecker: cachingChecker)
        let offerings = try Self.eligibilityOfferings(current: "current", other: ["other"])
        let first = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["current"]]))

        let second = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 1)

        // A displayed paywall checks eligibility directly, even when its product is queued for warm-up.
        let requested: [String: IntroEligibility] = ["other": .init(eligibilityStatus: .eligible)]
        let requestFinished = self.expectation(description: "Direct eligibility request finished")
        cachingChecker.checkEligibility(productIdentifiers: ["other"]) { result in
            expect(result) == requested
            requestFinished.fulfill()
        }
        await expect(checker.invocations).toEventually(equal([["current"], ["other"]]))

        checker.complete(productIdentifiers: ["other"], with: requested)
        await self.fulfillment(of: [requestFinished], timeout: 5)

        // Only release the current offering after the unrelated request has delivered its result.
        checker.complete(productIdentifiers: ["current"], with: ["current": .init(eligibilityStatus: .ineligible)])
        await self.fulfillment(of: [first, second], timeout: 5)

        // The remaining warm-up reuses the result of the direct request without checking it again.
        expect(checker.invocations) == [["current"], ["other"]]
    }

    func testProductsAddedDuringRemainingCheckAreWarmedInPriorityOrder() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let first = self.startEligibilityWarmup(
            try Self.eligibilityOfferings(current: "current", other: ["other"])
        )
        await expect(checker.invocations).toEventually(equal([["current"]]))
        checker.complete(productIdentifiers: ["current"], with: [:])
        await expect(checker.invocations).toEventually(equal([["current"], ["other"]]))

        let second = self.startEligibilityWarmup(
            try Self.eligibilityOfferings(current: "new_current", other: ["current", "other", "new_other"])
        )
        try await self.waitForWarmupJoins(count: 1)
        expect(checker.invocations) == [["current"], ["other"]]

        checker.complete(productIdentifiers: ["other"], with: [:])
        await expect(checker.invocations).toEventually(equal([["current"], ["other"], ["new_current"]]))
        checker.complete(productIdentifiers: ["new_current"], with: [:])
        await expect(checker.invocations).toEventually(equal([
            ["current"], ["other"], ["new_current"], ["new_other"]
        ]))
        checker.complete(productIdentifiers: ["new_other"], with: [:])
        await self.fulfillment(of: [first, second], timeout: 5)
    }

    func testOverlappingWarmupsWithoutCurrentOfferingShareRemainingCheck() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let offerings = try Self.eligibilityOfferings(current: nil, other: ["other"])
        let first = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["other"]]))
        let second = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 1)

        expect(checker.invocations) == [["other"]]
        checker.complete(productIdentifiers: ["other"], with: [:])
        await self.fulfillment(of: [first, second], timeout: 5)
    }

    func testInvalidationPreventsSuspendedWarmupFromStartingRemainingProducts() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let offerings = try Self.eligibilityOfferings(current: "current", other: ["other"])
        let first = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["current"]]))

        await self.cache.clearEligibilityCache()
        checker.complete(productIdentifiers: ["current"], with: [:])
        await self.fulfillment(of: [first], timeout: 5)
        expect(checker.invocations) == [["current"]]

        let second = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["current"], ["current"]]))
        checker.complete(productIdentifiers: ["current"], with: [:])
        await expect(checker.invocations).toEventually(equal([["current"], ["current"], ["other"]]))
        checker.complete(productIdentifiers: ["other"], with: [:])
        await self.fulfillment(of: [second], timeout: 5)
    }

    func testInvalidatingWarmupPreservesSharedEligibilityResultForExistingCallers() async throws {
        let check = HeldSubscriptionGroupEligibilityCheck()
        defer { check.completeAll() }
        self.eligibilityChecker.asyncCheckEligibility = { productIDs in
            let eligible = await check.call("group")
            return productIDs.dictionaryWithValues { _ in
                IntroEligibility(eligibilityStatus: eligible ? .eligible : .ineligible)
            }
        }
        let cachingChecker = CachingTrialOrIntroPriceEligibilityChecker(checker: self.eligibilityChecker)
        self.cache = PaywallCacheWarming(introEligibiltyChecker: cachingChecker)
        let offerings = try Self.eligibilityOfferings(current: "current", other: ["other"])
        let first = self.startEligibilityWarmup(offerings)
        try await asyncWait { check.invocations == ["group"] }
        let second = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 1)

        let requestFinished = self.expectation(description: "Shared eligibility result delivered")
        cachingChecker.checkEligibility(productIdentifiers: ["current"]) { result in
            expect(result["current"]?.status) == .eligible
            requestFinished.fulfill()
        }
        try await self.logger.verifyMessageIsEventuallyLogged(
            Strings.eligibility.waiting_for_intro_eligibility(["current"]), level: .debug
        )

        cachingChecker.clearCache()
        await self.cache.clearEligibilityCache()
        check.complete(at: 0, eligible: true)
        await self.fulfillment(of: [first, second, requestFinished], timeout: 5)

        expect(check.wasCancelled.value) == false
        expect(check.invocations) == ["group"]
    }

    func testOldCompletionDoesNotInterfereWithReplacementWarmup() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let first = self.startEligibilityWarmup(
            try Self.eligibilityOfferings(current: "current", other: ["stale_other"])
        )
        await expect(checker.invocations).toEventually(equal([["current"]]))
        await self.cache.clearEligibilityCache()

        let offerings = try Self.eligibilityOfferings(current: "current", other: ["new_other"])
        let second = self.startEligibilityWarmup(offerings)
        await expect(checker.invocations).toEventually(equal([["current"], ["current"]]))

        // Finish the invalidated warm-up while its replacement is still waiting for the same product.
        checker.complete(productIdentifiers: ["current"], with: [:])
        await self.fulfillment(of: [first], timeout: 5)
        let third = self.startEligibilityWarmup(offerings)
        try await self.waitForWarmupJoins(count: 1)
        expect(checker.invocations) == [["current"], ["current"]]

        checker.complete(productIdentifiers: ["current"], with: [:])
        await expect(checker.invocations).toEventually(equal([["current"], ["current"], ["new_other"]]))
        checker.complete(productIdentifiers: ["new_other"], with: [:])
        await self.fulfillment(of: [second, third], timeout: 5)
    }

    func testOldCompletionAfterReplacementDoesNotMarkOldProductsWarmed() async throws {
        let checker = self.useDelayedEligibilityChecker()
        let oldOfferings = try Self.eligibilityOfferings(current: "old_current", other: ["old_other"])
        let first = self.startEligibilityWarmup(oldOfferings)
        await expect(checker.invocations).toEventually(equal([["old_current"]]))
        await self.cache.clearEligibilityCache()

        let replacement = try Self.eligibilityOfferings(current: "new_current", other: [])
        let second = self.startEligibilityWarmup(replacement)
        await expect(checker.invocations).toEventually(equal([["old_current"], ["new_current"]]))
        checker.complete(productIdentifiers: ["new_current"], with: [:])
        await self.fulfillment(of: [second], timeout: 5)
        checker.complete(productIdentifiers: ["old_current"], with: [:])
        await self.fulfillment(of: [first], timeout: 5)

        let cached = self.startEligibilityWarmup(replacement)
        await self.fulfillment(of: [cached], timeout: 5)
        let third = self.startEligibilityWarmup(oldOfferings)
        await expect(checker.invocations).toEventually(equal([["old_current"], ["new_current"], ["old_current"]]))
        checker.complete(productIdentifiers: ["old_current"], with: [:])
        await expect(checker.invocations).toEventually(equal([
            ["old_current"], ["new_current"], ["old_current"], ["old_other"]
        ]))
        checker.complete(productIdentifiers: ["old_other"], with: [:])
        await self.fulfillment(of: [third], timeout: 5)
    }

#if !os(tvOS) // For Paywalls V2

    func testCollectsLeafAssetsOverridesAndLocalizations() {
        let image = PaywallComponent.ImageComponent(
            source: Self.image("image", dark: true),
            overrides: [
                .init(conditions: [.compact], properties: .init(source: Self.image("image-override")))
            ]
        )
        let icon = Self.icon(
            "icon",
            overrides: [
                .init(
                    conditions: [.compact],
                    properties: .init(formats: Self.iconFormats("icon-override"))
                )
            ]
        )
        let video = PaywallComponent.VideoComponent(
            source: Self.video("video", dark: true, darkHasLowRes: false),
            fallbackSource: Self.image("video-fallback"),
            overrides: [
                .init(conditions: [.compact], properties: .init(source: Self.video("video-override")))
            ]
        )
        let validWebView = PaywallComponent.WebViewComponent(
            id: "valid",
            protocolVersion: 1,
            url: "https://example.com/cache"
        )
        let invalidWebView = PaywallComponent.WebViewComponent(
            id: "invalid",
            protocolVersion: 1,
            url: "http://example.com/not-secure"
        )
        let data = Self.data(
            components: [
                .image(image),
                .icon(icon),
                .video(video),
                .webView(validWebView),
                .webView(invalidWebView)
            ],
            localizations: [
                "en_US": ["localized-image": .image(Self.image("localized", dark: true))]
            ]
        )

        let assets = data.allCacheAssets

        XCTAssertEqual(
            Set(assets.images),
            Set(
                Self.imageMedia("image", dark: true) +
                Self.imageMedia("image-override") +
                Self.iconMedia(["icon", "icon-override"]) +
                Self.imageMedia("video-fallback") +
                Self.imageMedia("localized", dark: true)
            )
        )
        XCTAssertEqual(
            Set(assets.videos),
            Set(
                Self.videoMedia("video", dark: true, darkHasLowRes: false) +
                Self.videoMedia("video-override")
            )
        )
        XCTAssertEqual(
            assets.webBundles,
            [.init(url: Self.url("https://example.com/cache"), checksum: nil)]
        )

        XCTAssertEqual(
            Set(data.allImageURLs),
            Set(assets.images.map { ($0.lowResURL ?? $0.highResURL).url })
        )
        XCTAssertEqual(
            Set(data.allLowResVideoUrls),
            Set(assets.videos.compactMap(\.lowResURL))
        )
    }

    func testTraversesContainersAndMarksSheetAssetsForSynchronousRendering() {
        let sheetImage = Self.imageComponent("sheet")
        let sheetVideo = PaywallComponent.VideoComponent(source: Self.video("sheet-video"))
        let sheetContent = PaywallComponent.StackComponent(components: [.image(sheetImage), .video(sheetVideo)])
        let sheet = PaywallComponent.ButtonComponent.Sheet(
            id: "sheet",
            name: nil,
            stack: .init(components: [.carousel(.init(pages: [.init(components: [.stack(sheetContent)])]))]),
            backgroundBlur: false,
            size: nil
        )
        let sheetButton = PaywallComponent.ButtonComponent(
            action: .navigateTo(destination: .sheet(sheet: sheet)),
            stack: .init(components: [.image(Self.imageComponent("sheet-button"))])
        )
        let tabs = PaywallComponent.TabsComponent(
            control: .init(
                type: .buttons,
                stack: .init(components: [.video(.init(source: Self.video("tab-control")))])
            ),
            tabs: [
                .init(id: "tab", stack: .init(components: [.image(Self.imageComponent("tab"))]))
            ]
        )
        let countdown = PaywallComponent.CountdownComponent(
            style: .date(Date(timeIntervalSince1970: 0)),
            countFrom: .hours,
            countdownStack: .init(components: [.image(Self.imageComponent("countdown"))]),
            endStack: .init(components: [.image(Self.imageComponent("countdown-end"))]),
            fallback: .init(components: [.image(Self.imageComponent("countdown-fallback"))])
        )
        let data = Self.data(components: [
            .image(Self.imageComponent("outside")),
            .button(sheetButton),
            .stack(.init(components: [.image(Self.imageComponent("stack"))])),
            .package(.init(
                packageID: "$rc_monthly",
                isSelectedByDefault: true,
                applePromoOfferProductCode: nil,
                stack: .init(components: [.image(Self.imageComponent("package"))])
            )),
            .purchaseButton(.init(
                stack: .init(components: [.image(Self.imageComponent("purchase"))]),
                action: nil,
                method: nil,
                name: nil
            )),
            .stickyFooter(.init(
                stack: .init(components: [.image(Self.imageComponent("footer-component"))])
            )),
            .tabs(tabs),
            .tabControlButton(.init(
                tabId: "tab",
                stack: .init(components: [.image(Self.imageComponent("tab-button"))])
            )),
            .carousel(.init(pages: [
                .init(components: [.image(Self.imageComponent("carousel"))])
            ])),
            .countdown(countdown)
        ])

        let assets = data.allCacheAssets
        let synchronousImageNames = Set(
            assets.images
                .filter(\.rendersSynchronously)
                .map(\.highResURL.url.lastPathComponent)
        )

        XCTAssertEqual(synchronousImageNames, ["sheet-high.heic", "sheet-button-high.heic"])
        XCTAssertEqual(
            Set(assets.videos.filter(\.rendersSynchronously).map(\.highResURL.url.lastPathComponent)),
            ["sheet-video-high.mp4"]
        )
        XCTAssertEqual(
            Set(assets.videos.map(\.highResURL.url.lastPathComponent)),
            ["sheet-video-high.mp4", "tab-control-high.mp4"]
        )

        let expectedContainerImages = [
            "outside", "sheet-button", "sheet", "stack", "package", "purchase",
            "footer-component", "tab", "tab-button", "carousel",
            "countdown", "countdown-end", "countdown-fallback"
        ]
        XCTAssertEqual(
            assets.images.map(\.highResURL.url.lastPathComponent),
            expectedContainerImages.map { "\($0)-high.heic" }
        )
        XCTAssertTrue(data.allImageURLs.contains(Self.assetURL("sheet-high.heic")))
        XCTAssertTrue(data.allImageURLs.contains(Self.assetURL("sheet-low.heic")))
    }

    func testCollectsStackRootHeaderAndFooterBackgrounds() {
        let config = PaywallComponentsData.PaywallComponentsConfig(
            stack: .init(
                components: [],
                background: .video(
                    Self.video("stack-background"),
                    Self.image("stack-fallback"),
                    true,
                    true,
                    .fit,
                    nil
                )
            ),
            header: .init(stack: .init(components: [.image(Self.imageComponent("header"))])),
            stickyFooter: .init(stack: .init(
                components: [],
                background: .image(Self.image("footer-background"), .fit, nil)
            )),
            background: .video(
                Self.video("root-background"),
                Self.image("root-fallback"),
                true,
                true,
                .fit,
                nil
            )
        )

        let assets = config.allCacheAssets

        XCTAssertEqual(
            Set(assets.images.map(\.highResURL.url.lastPathComponent)),
            [
                "stack-fallback-high.heic",
                "header-high.heic",
                "footer-background-high.heic",
                "root-fallback-high.heic"
            ]
        )
        XCTAssertEqual(
            Set(assets.videos.map(\.highResURL.url.lastPathComponent)),
            ["stack-background-high.mp4", "root-background-high.mp4"]
        )
    }

    #if os(iOS)
    func testPrewarmingChecksRepeatedLegacyPlaceholderOnceBeforeDownloadingWebP() async throws {
        let source = try PaywallComponent.ImageUrls.decode("""
            {"width":2,"height":2,"original":"https://example.com/image.png","heic":"https://example.com/full.heic",
             "heic_low_res":"https://example.com/low.heic","webp_low_res":"https://example.com/low.webp"}
            """)
        let screen = Self.workflowScreen(components: [.image(.init(source: .init(light: source, dark: source)))])
        let workflow = PublishedWorkflow(
            id: "workflow", displayName: "Test", initialStepId: "step", singleStepFallbackId: nil,
            steps: [:], screens: ["first": screen, "second": screen]
        )

        for cached in [true, false] {
            let repository = MockCacheWarmingFileRepository(cachedURLs: cached ? [source.heicLowRes] : [])
            let cache = PaywallCacheWarming(introEligibiltyChecker: self.eligibilityChecker, fileRepository: repository)
            await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)
            XCTAssertEqual(repository.cacheLookups.value, [source.heicLowRes])
            let requests = await repository.requests
            XCTAssertEqual(requests.map(\.url), cached ? [] : [source.placeholderURL])
        }
    }

    func testRepeatedWorkflowAssetPrewarmingSkipsAssetExtraction() async throws {
        let source = try PaywallComponent.ImageUrls.decode("""
            {"width":2,"height":2,"original":"https://example.com/image.png","heic":"https://example.com/full.heic",
             "heic_low_res":"https://example.com/low.heic","webp_low_res":"https://example.com/low.webp"}
            """)
        let screen = Self.workflowScreen(components: [.image(.init(source: .init(light: source)))])
        let workflow = PublishedWorkflow(
            id: "workflow", displayName: "Test", initialStepId: "step", singleStepFallbackId: nil,
            steps: [:], screens: ["screen": screen]
        )
        let repository = MockCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: repository
        )

        await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)
        XCTAssertEqual(repository.cacheLookups.value, [source.heicLowRes])

        await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)
        XCTAssertEqual(repository.cacheLookups.value, [source.heicLowRes])
    }
    #endif

    func testWorkflowAssetPrewarmingDownloadsPreferredImagesAndLowResVideos() async {
        let fileRepository = MockCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository
        )
        let sheet = PaywallComponent.ButtonComponent.Sheet(
            id: "sheet",
            name: nil,
            stack: .init(components: [
                .image(.init(source: Self.cacheWarmingImage("sheet")))
            ]),
            backgroundBlur: false,
            size: nil
        )
        let screen = Self.workflowScreen(components: [
            .image(.init(source: Self.cacheWarmingImage("image"))),
            .button(.init(
                action: .navigateTo(destination: .sheet(sheet: sheet)),
                stack: .init(components: [])
            )),
            .video(.init(source: Self.cacheWarmingVideo("video"))),
            .video(.init(source: Self.cacheWarmingVideo("high-only", hasLowRes: false)))
        ])
        let workflow = PublishedWorkflow(
            id: "workflow",
            displayName: "Test",
            initialStepId: "step",
            singleStepFallbackId: nil,
            steps: [:],
            screens: ["screen": screen]
        )

        await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)

        let requests = await fileRepository.requests
        XCTAssertEqual(Set(requests), [
            .init(url: Self.cacheWarmingURL("image-low.heic"), checksum: nil),
            .init(url: Self.cacheWarmingURL("sheet-low.heic"), checksum: nil),
            .init(url: Self.cacheWarmingURL("sheet-high.heic"), checksum: nil),
            .init(
                url: Self.cacheWarmingURL("video-low.mp4"),
                checksum: .init(algorithm: .sha256, value: "video-low")
            )
        ])
    }

    func testWorkflowAssetPrewarmingDownloadsImagesForDisplayedLocaleOnly() async throws {
        for (preferredLocales, expectedImage) in Self.imagePrewarmingLocales {
            let requests = try await self.localizedImagePrewarmingRequests(
                preferredLocales: [preferredLocales]
            )
            XCTAssertEqual(Set(requests), Self.localizedImageRequests(expectedImage), "\(preferredLocales)")
        }
    }

    func testWorkflowImagePrewarmingWarmsEachPreferredLocaleOnlyOnce() async throws {
        let requests = try await self.localizedImagePrewarmingRequests(
            preferredLocales: [["en_US"], ["en_US"], ["es_ES"], ["es_ES"], ["en_US"]]
        )
        XCTAssertEqual(requests.count, 10)
        XCTAssertEqual(Set(requests), Self.localizedImageRequests("localized-en")
            .union(Self.localizedImageRequests("localized-es")))
    }

    func testStartPrewarmingWorkflowAssetsReturnsBeforeDownloadsComplete() async throws {
        let fileRepository = BlockingCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository
        )
        let workflow = PublishedWorkflow(
            id: "workflow",
            displayName: "Test",
            initialStepId: "step",
            singleStepFallbackId: nil,
            steps: [:],
            screens: ["screen": Self.workflowScreen(components: [
                .image(.init(source: Self.cacheWarmingImage("image")))
            ])]
        )

        let optionalTask = await cache.startPrewarmingWorkflowAssets(
            workflow: workflow,
            uiConfig: Self.emptyUIConfig
        )
        let task = try XCTUnwrap(optionalTask)
        await expect { await fileRepository.requestStarted }.toEventually(beTrue())

        let completedBeforeRelease = await fileRepository.requestCompleted
        expect(completedBeforeRelease) == false
        await fileRepository.completeRequest()
        await task.value
        let completedAfterRelease = await fileRepository.requestCompleted
        expect(completedAfterRelease) == true
    }

    func testMakingWorkflowAssetPrewarmingRequestDoesNotClaimWorkflowUntilStarted() async throws {
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker
        )
        let workflow = PublishedWorkflow(
            id: "workflow",
            displayName: "Test",
            initialStepId: "step",
            singleStepFallbackId: nil,
            steps: [:],
            screens: [:]
        )

        let request = await cache.makeWorkflowAssetPrewarmingRequest(
            workflow: workflow,
            uiConfig: Self.emptyUIConfig
        )

        let hasStartedBeforeExecution = await cache.hasStartedPrewarmingWorkflowAssets(for: workflow.id)
        expect(hasStartedBeforeExecution) == false
        let optionalTask = await cache.startPrewarmingWorkflowAssets(request)
        let task = try XCTUnwrap(optionalTask)
        let hasStartedAfterExecution = await cache.hasStartedPrewarmingWorkflowAssets(for: workflow.id)
        expect(hasStartedAfterExecution) == true
        await task.value
    }

    func testStartPrewarmingWorkflowAssetsDoesNotQueueDifferentWorkflows() async throws {
        let fileRepository = BlockingCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository
        )
        let workflow = { (id: String) in
            PublishedWorkflow(
                id: id,
                displayName: "Test",
                initialStepId: "step",
                singleStepFallbackId: nil,
                steps: [:],
                screens: ["screen": Self.workflowScreen(components: [
                    .image(.init(source: Self.cacheWarmingImage(id)))
                ])]
            )
        }
        let firstWorkflow = workflow("first")
        let secondWorkflow = workflow("second")

        let optionalFirstTask = await cache.startPrewarmingWorkflowAssets(
            workflow: firstWorkflow,
            uiConfig: Self.emptyUIConfig
        )
        let firstTask = try XCTUnwrap(optionalFirstTask)
        await expect { await fileRepository.requestCount }.toEventually(equal(1))

        let optionalSecondTask = await cache.startPrewarmingWorkflowAssets(
            workflow: secondWorkflow,
            uiConfig: Self.emptyUIConfig
        )
        let secondTask = try XCTUnwrap(optionalSecondTask)
        await expect { await fileRepository.requestCount }.toEventually(equal(2))

        await cache.prewarmWorkflowAssets(workflow: secondWorkflow, uiConfig: Self.emptyUIConfig)
        let requestCount = await fileRepository.requestCount
        expect(requestCount) == 2

        await fileRepository.completeRequests()
        await firstTask.value
        await secondTask.value
    }

    func testWorkflowAssetPrewarmingDownloadsLocalizedVideosForPreferredLocaleOnly() async {
        let requests = await self.localizedVideoPrewarmingRequests(preferredLocale: "es_ES")

        XCTAssertEqual(requests, [
            Self.lowResVideoRequest("video-es"),
            Self.lowResVideoRequest("video-override-es")
        ])
    }

    func testWorkflowAssetPrewarmingDownloadsLocalizedVideosForDefaultLocaleWhenNoPreferredLocaleMatches() async {
        let requests = await self.localizedVideoPrewarmingRequests(preferredLocale: "fr_FR")

        XCTAssertEqual(requests, [
            Self.lowResVideoRequest("video-en"),
            Self.lowResVideoRequest("video-override-en")
        ])
    }

    func testV1PaywallAssetPrewarmingDownloadsImagesOnlyOnce() async throws {
        let fileRepository = MockCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository
        )
        let paywall = try Self.loadPaywall("PaywallData-Sample1")
        let offering = try Self.createOffering(
            identifier: Self.offeringIdentifier,
            paywall: paywall,
            products: []
        )
        let offerings = try Self.createOfferings([offering])

        await cache.prewarmPaywallAssetsCache(offerings: offerings)
        await cache.prewarmPaywallAssetsCache(offerings: offerings)

        let requests = await fileRepository.requests
        XCTAssertEqual(Set(requests), [
            .init(url: Self.url("https://rc-paywalls.s3.amazonaws.com/header.heic"), checksum: nil),
            .init(url: Self.url("https://rc-paywalls.s3.amazonaws.com/background.jpg"), checksum: nil),
            .init(url: Self.url("https://rc-paywalls.s3.amazonaws.com/icon.heic"), checksum: nil)
        ])
        XCTAssertEqual(requests.count, 3)
    }

    func testTriggerFontDownload_DeduplicatesConcurrentDownloads() async throws {
        let font = DownloadableFont(
            name: "MockFont",
            fontFamily: "fontFamily",
            url: URL(string: "https://example.com/font.ttf")!,
            hash: "abc123"
        )

        let fontsManager = MockFontsManager(installDelayInSeconds: 1.0)

        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fontsManager: fontsManager
        )

        // Launch two tasks installing the same font concurrently
        let fontsConfig = UIConfig.FontsConfig(
            ios: UIConfig.FontInfo(
                name: font.name,
                webFontInfo: UIConfig.WebFontInfo(url: font.url.absoluteString, hash: font.hash)
            )
        )

        async let firstCall: () = cache.triggerFontDownloadIfNeeded(fontsConfig: fontsConfig)
        async let secondCall: () = cache.triggerFontDownloadIfNeeded(fontsConfig: fontsConfig)
        _ = await (firstCall, secondCall)

        let callCount = await fontsManager.installCallCount
        XCTAssertEqual(callCount, 1, "Expected only one font installation")

        self.logger.verifyMessageWasLogged(
            PaywallsStrings.font_download_already_in_progress(name: font.name, fontURL: font.url),
            level: .debug,
            expectedCount: 1
        )
    }

    func testWorkflowAssetPrewarmingAttemptsSharedFontOnlyOnce() async {
        let installCallCount = await self.workflowFontInstallCallCount(fontNames: ["MockFont", "MockFont"])
        XCTAssertEqual(installCallCount, 1)
    }

    func testWorkflowAssetPrewarmingDoesNotDeduplicateDistinctFontNames() async {
        let installCallCount = await self.workflowFontInstallCallCount(
            fontNames: ["Font Regular", "Font Bold"]
        )
        XCTAssertEqual(installCallCount, 2)
    }

    func testWorkflowAssetPrewarmingDoesNotRepeatFailedSharedFontAttempt() async {
        let installCallCount = await self.workflowFontInstallCallCount(
            fontNames: ["MockFont", "MockFont"],
            shouldFailInstallation: true
        )
        XCTAssertEqual(installCallCount, 1)
    }

#endif

    func testDownloadFont_PerformsExpectedActions() async throws {
        let mockSession = MockSession()
        mockSession.urlResponse = HTTPURLResponse(
            url: URL(string: "https://example.com/font.ttf")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )
        let mockFileManager = MockFileManager()
        let mockRegistrar = MockRegistrar()

        let string = "abc123"
        let data = string.data(using: .utf8)!
        mockSession.dataFromURL = data
        let hash = data.md5String

        let sut = DefaultPaywallFontsManager(
            fileManager: mockFileManager,
            session: mockSession,
            registrar: mockRegistrar
        )

        let url = URL(string: "https://example.com/font.ttf")!
        mockFileManager.fileExistsAtPath = false
        let font = DownloadableFont(name: "font-bold", fontFamily: "font", url: url, hash: hash)

        try await sut.installFont(font)

        expect(mockSession.didCallDataFrom).to(beTrue())
        expect(mockFileManager.didWriteData).to(beTrue())
        expect(mockRegistrar.didRegister).to(beTrue())
    }

    func testFontOverridePreservesCanonicalCacheKeyAndHashValidation() async throws {
        let original = try XCTUnwrap(URL(string: "https://fonts.pawwalls.com/font.ttf"))
        let replacement = try XCTUnwrap(URL(string: "https://fonts.8-lives-cat.io/font.ttf"))
        let data = "font contents".asData
        let session = MockSession()
        session.dataFromURL = data
        session.urlResponse = HTTPURLResponse(url: replacement, statusCode: 200, httpVersion: nil, headerFields: nil)
        let files = MockFileManager()
        let registrar = MockRegistrar()
        let manager = DefaultPaywallFontsManager(
            fileManager: files,
            session: session,
            registrar: registrar,
            assetURLResolver: { _ in [replacement] }
        )

        try await manager.installFont(.init(name: "test-font", fontFamily: nil, url: original, hash: data.md5String))

        XCTAssertEqual(session.requestedURL, replacement)
        XCTAssertEqual(files.didWriteDataToURL?.lastPathComponent, original.absoluteString.asData.md5String + ".ttf")
        XCTAssertTrue(registrar.didRegister)
    }

    func testDownloadFont_ThrowsHashValidationError() async {
        let mockSession = MockSession()
        mockSession.urlResponse = HTTPURLResponse(
            url: URL(string: "https://example.com/font.ttf")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )
        mockSession.dataFromURL = Data("bad font".utf8)

        let mockFileManager = MockFileManager()
        mockFileManager.fileExistsAtPath = false

        let mockRegistrar = MockRegistrar()

        let sut = DefaultPaywallFontsManager(
            fileManager: mockFileManager,
            session: mockSession,
            registrar: mockRegistrar
        )

        let url = URL(string: "https://example.com/font.ttf")!
        let font = DownloadableFont(name: "font-bold", fontFamily: "font", url: url, hash: "expectedhash")
        do {
            try await sut.installFont(font)
            fail("Expected to throw hashValidationError")
        } catch let error as DefaultPaywallFontsManager.FontsManagerError {
            guard case .hashValidationError(let expected, let actual) = error else {
                fail("Expected hashValidationError, got \(error)")
                return
            }
            expect(expected).to(equal("expectedhash"))
            expect(actual).to(equal(mockSession.dataFromURL!.md5String))
        } catch {
            fail("Unexpected error: \(error)")
        }
    }

    func testFontDownloadRetriesNetworkHTTPAndHashFailures() async throws {
        let original = try XCTUnwrap(URL(string: "https://fonts.pawwalls.com/font.ttf"))
        let backup = try XCTUnwrap(URL(string: "https://fonts.8-lives-cat.io/font.ttf"))
        let data = "valid font".asData
        let success = HTTPURLResponse(url: backup, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let failures: [Result<(Data, URLResponse), Swift.Error>] = [
            .failure(URLError(.timedOut)),
            .success((data, HTTPURLResponse(
                url: original, statusCode: 503, httpVersion: nil, headerFields: nil
            )!)),
            .success(("corrupt font".asData, success))
        ]
        for failure in failures {
            let session = MockSession()
            session.responses = [failure, .success((data, success))]
            let files = MockFileManager()
            let registrar = MockRegistrar()
            let manager = DefaultPaywallFontsManager(fileManager: files, session: session, registrar: registrar,
                                                     assetURLResolver: { _ in [original, backup] })

            try await manager.installFont(.init(name: "font", fontFamily: nil, url: original, hash: data.md5String))

            XCTAssertEqual(session.requestedURLs, [original, backup])
            XCTAssertEqual(session.requestedTimeouts, [PaywallAssetFailover.fallbackAttemptTimeout, nil])
            XCTAssertEqual(files.didWriteDataToURL?.lastPathComponent,
                           original.absoluteString.asData.md5String + ".ttf")
            XCTAssertTrue(registrar.didRegister)
        }
    }

    func testCancelledFontDownloadDoesNotTryFallbackOrWriteToCache() async throws {
        let original = try XCTUnwrap(URL(string: "https://fonts.pawwalls.com/font.ttf"))
        let backup = try XCTUnwrap(URL(string: "https://fonts.8-lives-cat.io/font.ttf"))
        let session = MockSession()
        session.responses = [.failure(URLError(.cancelled))]
        let files = MockFileManager()
        let registrar = MockRegistrar()
        let manager = DefaultPaywallFontsManager(fileManager: files, session: session, registrar: registrar,
                                                 assetURLResolver: { _ in [original, backup] })

        do {
            try await manager.installFont(.init(name: "font", fontFamily: nil, url: original, hash: "expected"))
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
        }
        XCTAssertEqual(session.requestedURLs, [original])
        XCTAssertFalse(files.didWriteData)
        XCTAssertFalse(registrar.didRegister)
    }

    func testFontDownloadStopsWhenAllSourcesFailIntegrityChecks() async throws {
        let original = try XCTUnwrap(URL(string: "https://fonts.pawwalls.com/font.ttf"))
        let backup = try XCTUnwrap(URL(string: "https://fonts.8-lives-cat.io/font.ttf"))
        let session = MockSession()
        let response = HTTPURLResponse(url: original, statusCode: 200, httpVersion: nil, headerFields: nil)!
        session.responses = [.success(("bad".asData, response)), .success(("also bad".asData, response))]
        let files = MockFileManager()
        let registrar = MockRegistrar()
        let manager = DefaultPaywallFontsManager(fileManager: files, session: session, registrar: registrar,
                                                 assetURLResolver: { _ in [original, backup] })

        do {
            try await manager.installFont(.init(name: "font", fontFamily: nil, url: original, hash: "expected"))
            XCTFail("Expected integrity failure")
        } catch {
            guard case DefaultPaywallFontsManager.FontsManagerError.hashValidationError = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(session.requestedURLs, [original, backup])
        XCTAssertFalse(files.didWriteData)
        XCTAssertFalse(registrar.didRegister)
    }

    func testInstallFont_DownloadsOnce_RegistersTwice() async throws {
        let fontData = Data("valid font".utf8)
        let hash = fontData.md5String

        let session = MockSession()
        session.dataFromURL = fontData
        session.urlResponse = HTTPURLResponse(
            url: URL(string: "https://example.com/font.ttf")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )

        let fileManager = MockFileManager()
        let registrar = MockRegistrar()

        let sut = DefaultPaywallFontsManager(
            fileManager: fileManager,
            session: session,
            registrar: registrar
        )

        let url = URL(string: "https://example.com/font.ttf")!
        let font = DownloadableFont(name: "font-bold", fontFamily: "font", url: url, hash: hash)

        // First install: should download, write, register
        try await sut.installFont(font)
        fileManager.fileExistsAtPath = true

        // Second install: should skip download/write, but still register
        try await sut.installFont(font)

        expect(session.dataFromURLCallCount).to(equal(1))
        expect(registrar.registerFontCallCount).to(equal(2))
    }

    // MARK: - fontIsAlreadyInstalled

    func testFontIsAlreadyInstalled_WhenServerFamilyDoesNotMatchSystemFamily() throws {
        let font = try Self.fontWithMultiWordFamily()

        // The backend derives the family from the PostScript name prefix, dropping the
        // spaces the system family name has (e.g. "Avenir Next" -> "AvenirNext").
        let derivedFamily = font.family.replacingOccurrences(of: " ", with: "")

        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: font.name,
                                                        fontFamily: derivedFamily)).to(beTrue())
    }

    func testFontIsAlreadyInstalled_WhenFamilyMatchesSystemFamily() throws {
        let font = try Self.anyInstalledFont()

        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: font.name,
                                                        fontFamily: font.family)).to(beTrue())
    }

    func testFontIsAlreadyInstalled_WhenFamilyIsNil() throws {
        let font = try Self.anyInstalledFont()

        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: font.name,
                                                        fontFamily: nil)).to(beTrue())
    }

    func testFontIsAlreadyInstalled_WhenFamilyIsEmpty() throws {
        let font = try Self.anyInstalledFont()

        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: font.name,
                                                        fontFamily: "")).to(beTrue())
    }

    func testFontIsAlreadyInstalled_WhenFamilyBelongsToADifferentInstalledFont() throws {
        let font = try Self.anyInstalledFont()
        let otherFamily = try Self.installedFamilyName(otherThan: font.family)

        // A wrong-but-real family must not stop us from resolving the face by name.
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: font.name,
                                                        fontFamily: otherFamily)).to(beTrue())
    }

    func testFontIsAlreadyInstalled_AgreesWithPlatformFontLookupOnCasing() throws {
        let font = try Self.anyInstalledFont()
        let miscased = font.name.uppercased()
        try XCTSkipIf(miscased == font.name)

        // The paywall resolves fonts through this same lookup, so disagreeing means either
        // re-downloading an available font or skipping one that can never be resolved.
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: miscased,
                                                        fontFamily: font.family))
            == Self.platformResolvesFont(named: miscased)
    }

    func testFontIsAlreadyInstalled_ReturnsFalseForUnknownFontName() {
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: Self.unknownFontName,
                                                        fontFamily: Self.unknownFamilyName)).to(beFalse())
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: Self.unknownFontName,
                                                        fontFamily: nil)).to(beFalse())
    }

    func testFontIsAlreadyInstalled_ReturnsFalseWhenOnlyTheFamilyIsInstalled() throws {
        let font = try Self.anyInstalledFont()

        // The family exists, but no face in it is named `unknownFontName`.
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: Self.unknownFontName,
                                                        fontFamily: font.family)).to(beFalse())
    }

    func testFontIsAlreadyInstalled_ReturnsFalseForEmptyFontName() throws {
        let font = try Self.anyInstalledFont()

        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: "", fontFamily: nil)).to(beFalse())
        expect(Self.fontsManager.fontIsAlreadyInstalled(fontName: "", fontFamily: font.family)).to(beFalse())
    }

#if !os(tvOS)

    func testTriggerFontDownload_SkipsDownloadWhenInstalledUnderADifferentFamily() async throws {
        let font = try Self.fontWithMultiWordFamily()
        let derivedFamily = font.family.replacingOccurrences(of: " ", with: "")

        let session = MockSession()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fontsManager: Self.makeFontsManager(session: session)
        )
        let fontsConfig = try Self.fontsConfig(fontName: font.name, family: derivedFamily)

        await cache.triggerFontDownloadIfNeeded(fontsConfig: fontsConfig)

        expect(session.dataFromURLCallCount).to(equal(0))
    }

    func testTriggerFontDownload_DownloadsWhenFontIsNotInstalled() async throws {
        let data = Data("valid font".utf8)
        let session = MockSession()
        session.dataFromURL = data
        session.urlResponse = HTTPURLResponse(
            url: Self.fontURL,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )

        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fontsManager: Self.makeFontsManager(session: session)
        )

        let fontsConfig = try Self.fontsConfig(fontName: Self.unknownFontName,
                                               family: Self.unknownFamilyName,
                                               hash: data.md5String)

        await cache.triggerFontDownloadIfNeeded(fontsConfig: fontsConfig)

        expect(session.dataFromURLCallCount).to(equal(1))
    }

#endif

    // MARK: - Font test helpers

    private static let unknownFontName = "RevenueCatNotAnInstalledFont-Regular"
    private static let unknownFamilyName = "RevenueCatNotAnInstalledFont"
    private static let fontURL = URL(string: "https://example.com/font.ttf")!

    private static let fontsManager = PaywallCacheWarmingTests.makeFontsManager()

    private static func makeFontsManager(session: MockSession = MockSession()) -> DefaultPaywallFontsManager {
        return DefaultPaywallFontsManager(
            fileManager: MockFileManager(),
            session: session,
            registrar: MockRegistrar()
        )
    }

#if !os(tvOS)

    private static func fontsConfig(
        fontName: String,
        family: String,
        hash: String = "abc123"
    ) throws -> UIConfig.FontsConfig {
        let json = """
        {"family": "\(family)", "url": "\(Self.fontURL.absoluteString)", "hash": "\(hash)"}
        """
        let webFontInfo = try JSONDecoder().decode(UIConfig.WebFontInfo.self, from: Data(json.utf8))

        return UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: fontName, webFontInfo: webFontInfo))
    }

#endif

    /// Every installed family and its face names on the current platform.
    private static func installedFontFamilies() -> [(family: String, names: [String])] {
        #if canImport(UIKit)
        return UIFont.familyNames.map { ($0, UIFont.fontNames(forFamilyName: $0)) }
        #elseif canImport(AppKit)
        return NSFontManager.shared.availableFontFamilies.map { family in
            let names = (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [])
                .compactMap { $0.first as? String }
            return (family, names)
        }
        #else
        return []
        #endif
    }

    /// The same lookup the paywall uses to resolve a custom font.
    private static func platformResolvesFont(named name: String) -> Bool {
        #if canImport(UIKit)
        return UIFont(name: name, size: 1) != nil
        #elseif canImport(AppKit)
        return NSFont(name: name, size: 1) != nil
        #else
        return false
        #endif
    }

    private static func anyInstalledFont() throws -> (family: String, name: String) {
        for entry in Self.installedFontFamilies() {
            if let name = entry.names.first {
                return (entry.family, name)
            }
        }

        throw XCTSkip("No installed fonts on this platform")
    }

    private static func installedFamilyName(otherThan family: String) throws -> String {
        let other = Self.installedFontFamilies()
            .first { $0.family.caseInsensitiveCompare(family) != .orderedSame && !$0.names.isEmpty }

        guard let other = other else {
            throw XCTSkip("Only one installed font family on this platform")
        }
        return other.family
    }

    /// An installed font whose family name contains spaces, so that removing them produces a
    /// family the system does not know about.
    private static func fontWithMultiWordFamily() throws -> (family: String, name: String) {
        let families = Self.installedFontFamilies()
        let knownFamilies = Set(families.map { $0.family.lowercased() })

        for entry in families where entry.family.contains(" ") {
            let derived = entry.family.replacingOccurrences(of: " ", with: "").lowercased()
            // Skip families where dropping spaces happens to produce another known family.
            guard !knownFamilies.contains(derived), let name = entry.names.first else { continue }
            return (entry.family, name)
        }

        throw XCTSkip("No installed font with a multi-word family name on this platform")
    }
}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
private extension PaywallCacheWarmingTests {

#if !os(tvOS)
    static func data(
        components: [PaywallComponent],
        localizations: [PaywallComponent.LocaleID: PaywallComponent.LocalizationDictionary] = [:]
    ) -> PaywallComponentsData {
        return .init(
            templateName: "test",
            assetBaseURL: Self.assetURL(""),
            componentsConfig: .init(base: .init(
                stack: .init(components: components),
                stickyFooter: nil,
                background: .color(.init(light: .hex("#ffffff")))
            )),
            componentsLocalizations: localizations,
            revision: 1,
            defaultLocaleIdentifier: "en_US"
        )
    }

    static func imageComponent(_ name: String) -> PaywallComponent.ImageComponent {
        return .init(source: Self.image(name))
    }

    static func image(_ name: String, dark: Bool = false) -> PaywallComponent.ThemeImageUrls {
        return .init(
            light: Self.imageURLs(name),
            dark: dark ? Self.imageURLs("\(name)-dark") : nil
        )
    }

    static func imageURLs(_ name: String) -> PaywallComponent.ImageUrls {
        return .init(
            width: 100,
            height: 100,
            original: Self.assetURL("\(name)-original.png"),
            heic: Self.assetURL("\(name)-high.heic"),
            heicLowRes: Self.assetURL("\(name)-low.heic")
        )
    }

    static func video(
        _ name: String,
        dark: Bool = false,
        darkHasLowRes: Bool = true
    ) -> PaywallComponent.ThemeVideoUrls {
        return .init(
            light: Self.videoURLs(name),
            dark: dark ? Self.videoURLs("\(name)-dark", hasLowRes: darkHasLowRes) : nil
        )
    }

    static func videoURLs(_ name: String, hasLowRes: Bool = true) -> PaywallComponent.VideoUrls {
        return .init(
            width: 100,
            height: 100,
            url: Self.assetURL("\(name)-high.mp4"),
            checksum: .init(algorithm: .sha256, value: "\(name)-high"),
            urlLowRes: hasLowRes ? Self.assetURL("\(name)-low.mp4") : nil,
            checksumLowRes: hasLowRes ? .init(algorithm: .sha256, value: "\(name)-low") : nil
        )
    }

    static func icon(
        _ name: String,
        overrides: PaywallComponent.ComponentOverrides<PaywallComponent.PartialIconComponent>? = nil
    ) -> PaywallComponent.IconComponent {
        return .init(
            baseUrl: Self.assetURL("").absoluteString,
            iconName: name,
            formats: Self.iconFormats(name),
            size: .init(width: .fit(nil), height: .fit(nil)),
            padding: .zero,
            margin: .zero,
            color: .init(light: .hex("#000000")),
            iconBackground: nil,
            overrides: overrides
        )
    }

    static func iconFormats(_ name: String) -> PaywallComponent.IconComponent.Formats {
        return .init(svg: "\(name).svg", png: "\(name).png", heic: "\(name).heic", webp: "\(name).webp")
    }

    static func imageMedia(
        _ name: String,
        dark: Bool = false,
        rendersSynchronously: Bool = false
    ) -> [CacheAssetCollection.Media] {
        let names = dark ? [name, "\(name)-dark"] : [name]
        return names.map {
            .init(
                highResURL: .init(url: Self.assetURL("\($0)-high.heic"), checksum: nil),
                lowResURL: .init(url: Self.assetURL("\($0)-low.heic"), checksum: nil),
                cachedAlternativeURL: nil,
                rendersSynchronously: rendersSynchronously
            )
        }
    }

    static func videoMedia(
        _ name: String,
        dark: Bool = false,
        darkHasLowRes: Bool = true,
        rendersSynchronously: Bool = false
    ) -> [CacheAssetCollection.Media] {
        let namesAndLowRes = dark ? [(name, true), ("\(name)-dark", darkHasLowRes)] : [(name, true)]
        return namesAndLowRes.map { mediaName, hasLowRes in
            .init(
                highResURL: .init(
                    url: Self.assetURL("\(mediaName)-high.mp4"),
                    checksum: .init(algorithm: .sha256, value: "\(mediaName)-high")
                ),
                lowResURL: hasLowRes ? .init(
                    url: Self.assetURL("\(mediaName)-low.mp4"),
                    checksum: .init(algorithm: .sha256, value: "\(mediaName)-low")
                ) : nil,
                cachedAlternativeURL: nil,
                rendersSynchronously: rendersSynchronously
            )
        }
    }

    static func iconMedia(_ names: [String]) -> [CacheAssetCollection.Media] {
        return names.map {
            .init(
                highResURL: .init(url: Self.assetURL("\($0).heic"), checksum: nil),
                lowResURL: nil,
                cachedAlternativeURL: nil,
                rendersSynchronously: false
            )
        }
    }

    static func assetURL(_ path: String) -> URL {
        return Self.url("https://assets.example.com/\(path)")
    }

    static func url(_ string: String) -> URL {
        // swiftlint:disable:next force_unwrapping
        return URL(string: string)!
    }

    static var emptyUIConfig: UIConfig {
        return .init(
            app: .init(colors: [:], fonts: [:]),
            localizations: [:],
            variableConfig: .init(variableCompatibilityMap: [:], functionCompatibilityMap: [:])
        )
    }

    static func workflowScreen(
        components: [PaywallComponent],
        localizations: [PaywallComponent.LocaleID: PaywallComponent.LocalizationDictionary] = [:],
        videoLocalizations: [PaywallComponent.LocaleID: PaywallComponent.VideoLocalizationDictionary] = [:]
    ) -> WorkflowScreen {
        let data = Self.paywallComponentsData(components: components, localizations: localizations)
        return .init(
            name: "Test",
            templateName: data.templateName,
            assetBaseURL: data.assetBaseURL,
            componentsConfig: data.componentsConfig,
            componentsLocalizations: data.componentsLocalizations,
            defaultLocale: data.defaultLocale,
            offeringIdentifier: nil,
            componentsVideoLocalizations: videoLocalizations
        )
    }

    static func paywallComponentsData(
        components: [PaywallComponent],
        localizations: [PaywallComponent.LocaleID: PaywallComponent.LocalizationDictionary] = [:]
    ) -> PaywallComponentsData {
        return .init(
            templateName: "test",
            assetBaseURL: Self.cacheWarmingURL(""),
            componentsConfig: .init(base: .init(
                stack: .init(components: components),
                stickyFooter: nil,
                background: .color(.init(light: .hex("#ffffff")))
            )),
            componentsLocalizations: localizations,
            revision: 1,
            defaultLocaleIdentifier: "en_US"
        )
    }

    static func cacheWarmingImage(_ name: String) -> PaywallComponent.ThemeImageUrls {
        return .init(light: .init(
            width: 100,
            height: 100,
            original: Self.cacheWarmingURL("\(name)-original.png"),
            heic: Self.cacheWarmingURL("\(name)-high.heic"),
            heicLowRes: Self.cacheWarmingURL("\(name)-low.heic")
        ))
    }

    static func cacheWarmingVideo(
        _ name: String,
        hasLowRes: Bool = true
    ) -> PaywallComponent.ThemeVideoUrls {
        return .init(light: .init(
            width: 100,
            height: 100,
            url: Self.cacheWarmingURL("\(name)-high.mp4"),
            checksum: .init(algorithm: .sha256, value: "\(name)-high"),
            urlLowRes: hasLowRes ? Self.cacheWarmingURL("\(name)-low.mp4") : nil,
            checksumLowRes: hasLowRes ? .init(algorithm: .sha256, value: "\(name)-low") : nil
        ))
    }

    static func cacheWarmingURL(_ path: String) -> URL {
        // swiftlint:disable:next force_unwrapping
        return URL(string: "https://assets.example.com/\(path)")!
    }

    static let imagePrewarmingLocales: [([String], String)] = [
        (["es_ES"], "localized-es"),
        (["es_MX"], "localized-es"),
        (["fr_FR", "es_ES"], "localized-fr"),
        (["ja_JP"], "localized-en"),
        ([], "localized-en")
    ]

    static func localizedImageRequests(_ localizedImage: String) -> Set<URLWithValidation> {
        let names = ["base", "base-dark", "override", localizedImage, "\(localizedImage)-dark"]
        return Set(names.map { .init(url: Self.assetURL("\($0)-low.heic"), checksum: nil) })
    }

    func localizedImagePrewarmingRequests(
        preferredLocales: [[String]]
    ) async throws -> [URLWithValidation] {
        let locales: Atomic<[String]> = .init([])
        let fileRepository = MockCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository,
            preferredLocalesProvider: { locales.value }
        )
        let components: [PaywallComponent] = [.image(.init(
            source: Self.image("base", dark: true),
            overrideSourceLid: "hero",
            overrides: [.init(conditions: [.compact], properties: .init(source: Self.image("override")))]
        ))]
        let localizations: [PaywallComponent.LocaleID: PaywallComponent.LocalizationDictionary] = [
            "en_US": ["hero": .image(Self.image("localized-en", dark: true))],
            "es-ES": ["hero": .image(Self.image("localized-es", dark: true)), "title": .string("Hola")],
            "fr_FR": ["hero": .image(Self.image("localized-fr", dark: true))]
        ]
        let screen = Self.workflowScreen(components: components, localizations: localizations)
        let workflow = PublishedWorkflow(
            id: "workflow",
            displayName: "Test",
            initialStepId: "step",
            singleStepFallbackId: nil,
            steps: [:],
            screens: ["screen": screen]
        )
        for preferredLocale in preferredLocales {
            locales.value = preferredLocale
            await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)
        }
        return await fileRepository.requests
    }

    /// Prewarms a workflow whose video and video override both use localized videos, for `en_US` (default) and `es_ES`.
    func localizedVideoPrewarmingRequests(preferredLocale: String) async -> Set<URLWithValidation> {
        let fileRepository = MockCacheWarmingFileRepository()
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fileRepository: fileRepository,
            preferredLocalesProvider: { [preferredLocale] }
        )
        let video = PaywallComponent.VideoComponent(
            source: Self.cacheWarmingVideo("video"),
            overrides: [
                .init(
                    conditions: [.compact],
                    properties: .init(
                        source: Self.cacheWarmingVideo("video-override"),
                        overrideVideoLid: "video-override-lid"
                    )
                )
            ],
            overrideVideoLid: "video-lid"
        )
        let screen = Self.workflowScreen(
            components: [.video(video)],
            localizations: ["en_US": [:], "es_ES": [:]],
            videoLocalizations: [
                "en_US": [
                    "video-lid": Self.cacheWarmingVideo("video-en"),
                    "video-override-lid": Self.cacheWarmingVideo("video-override-en")
                ],
                "es_ES": [
                    "video-lid": Self.cacheWarmingVideo("video-es"),
                    "video-override-lid": Self.cacheWarmingVideo("video-override-es")
                ]
            ]
        )
        let workflow = PublishedWorkflow(
            id: "workflow",
            displayName: "Test",
            initialStepId: "step",
            singleStepFallbackId: nil,
            steps: [:],
            screens: ["screen": screen]
        )

        await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: Self.emptyUIConfig)

        return Set(await fileRepository.requests)
    }

    static func lowResVideoRequest(_ name: String) -> URLWithValidation {
        return .init(
            url: Self.cacheWarmingURL("\(name)-low.mp4"),
            checksum: .init(algorithm: .sha256, value: "\(name)-low")
        )
    }

    func workflowFontInstallCallCount(
        fontNames: [String],
        shouldFailInstallation: Bool = false
    ) async -> Int {
        let fontURL = URL(string: "https://example.com/font.ttf")!
        let fontsManager = MockFontsManager(
            installDelayInSeconds: 0,
            shouldFailInstallation: shouldFailInstallation
        )
        let cache = PaywallCacheWarming(
            introEligibiltyChecker: self.eligibilityChecker,
            fontsManager: fontsManager
        )

        for (index, fontName) in fontNames.enumerated() {
            let uiConfig = UIConfig(
                app: .init(
                    colors: [:],
                    fonts: [
                        "font": .init(
                            ios: .init(
                                name: fontName,
                                webFontInfo: .init(url: fontURL.absoluteString, hash: "abc123")
                            )
                        )
                    ]
                ),
                localizations: [:],
                variableConfig: .init(variableCompatibilityMap: [:], functionCompatibilityMap: [:])
            )
            let workflow = PublishedWorkflow(
                id: "workflow-\(index)",
                displayName: "Test",
                initialStepId: "step",
                singleStepFallbackId: nil,
                steps: [:],
                screens: [:]
            )
            await cache.prewarmWorkflowAssets(workflow: workflow, uiConfig: uiConfig)
        }

        return await fontsManager.installCallCount
    }
#endif

    func useDelayedEligibilityChecker() -> DelayedIntroEligibilityChecker {
        let checker = DelayedIntroEligibilityChecker()
        self.delayedEligibilityChecker = checker
        self.cache = PaywallCacheWarming(introEligibiltyChecker: checker)
        return checker
    }

    func startEligibilityWarmup(_ offerings: Offerings) -> XCTestExpectation {
        let finished = self.expectation(description: "Eligibility warm-up finished")
        let cache = self.cache!
        self.eligibilityWarmupTasks.append(Task {
            await cache.prewarmEligibilityCache(offerings: offerings)
            finished.fulfill()
        })
        return finished
    }

    func waitForWarmupJoins(count: Int) async throws {
        try await self.logger.verifyMessageIsEventuallyLogged(
            Strings.paywalls.joining_eligibility_cache_warmup,
            level: .debug,
            expectedCount: count
        )
    }

    static func eligibilityOfferings(current: String?, other: [String]) throws -> Offerings {
        var offerings = [try Self.createOffering(
            identifier: "other_offering", paywall: nil, products: other.map { (.annual, $0) }
        )]
        if let current {
            offerings.append(try Self.createOffering(
                identifier: Self.offeringIdentifier, paywall: nil, products: [(.monthly, current)]
            ))
        }
        return try Self.createOfferings(offerings)
    }

    static func createOffering(
        identifier: String,
        paywall: PaywallData?,
        products: [(PackageType, String)]
    ) throws -> Offering {
        return Offering(
            identifier: identifier,
            serverDescription: identifier,
            paywall: paywall,
            availablePackages: products.map { packageType, productID in
                    .init(
                        identifier: Package.string(from: packageType)!,
                        packageType: packageType,
                        storeProduct: StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: productID)),
                        offeringIdentifier: identifier,
                        webCheckoutUrl: nil
                    )
            },
            webCheckoutUrl: nil
        )
    }

    static func createOfferings(_ offerings: [Offering]) throws -> Offerings {
        let offeringsURL = try XCTUnwrap(Self.bundle.url(forResource: "Offerings",
                                                         withExtension: "json",
                                                         subdirectory: "Fixtures"))

        let offeringsResponse = try OfferingsResponse.create(with: XCTUnwrap(Data(contentsOf: offeringsURL)))

        return .init(
            offerings: Set(offerings).dictionaryWithKeys(\.identifier),
            currentOfferingID: Self.offeringIdentifier,
            placements: nil,
            targeting: nil,
            contents: Offerings.Contents(response: offeringsResponse,
                                         httpResponseOriginalSource: .mainServer),
            loadedFromDiskCache: false
        )
    }

    static func loadPaywall(_ name: String) throws -> PaywallData {
        let paywallURL = try XCTUnwrap(Self.bundle.url(forResource: name,
                                                       withExtension: "json",
                                                       subdirectory: "Fixtures"))

        return try PaywallData.create(with: XCTUnwrap(Data(contentsOf: paywallURL)))
    }

    static let bundle = Bundle(for: PaywallCacheWarmingTests.self)
    static let offeringIdentifier = "offering"

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
private actor MockCacheWarmingFileRepository: PaywallAssetRepository {

    private(set) var requests: [URLWithValidation] = []

    let cacheLookups = Atomic<[URL]>([])
    private let cachedURLs: Set<URL>

    init(cachedURLs: Set<URL> = []) {
        self.cachedURLs = cachedURLs
    }

    nonisolated func getCachedFileURL(for url: InputURL, withChecksum checksum: Checksum?) -> OutputURL? {
        self.cacheLookups.modify { $0.append(url) }
        return self.cachedURLs.contains(url) ? url : nil
    }

    nonisolated func prefetch(urls: [InputURL]) {}

    func generateOrGetCachedFileURL(
        for url: InputURL,
        withChecksum checksum: Checksum?
    ) async throws -> OutputURL {
        self.requests.append(.init(url: url, checksum: checksum))
        return url
    }

}

private actor BlockingCacheWarmingFileRepository: PaywallAssetRepository {

    var requestStarted: Bool { return self.requestCount > 0 }
    private(set) var requestCount = 0
    private(set) var requestCompleted = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    nonisolated func getCachedFileURL(for url: InputURL, withChecksum checksum: Checksum?) -> OutputURL? {
        return nil
    }

    nonisolated func prefetch(urls: [InputURL]) {}

    func generateOrGetCachedFileURL(
        for url: InputURL,
        withChecksum checksum: Checksum?
    ) async throws -> OutputURL {
        self.requestCount += 1
        await withCheckedContinuation { self.continuations.append($0) }
        self.requestCompleted = true
        return url
    }

    func completeRequest() {
        guard !self.continuations.isEmpty else { return }
        self.continuations.removeFirst().resume()
    }

    func completeRequests() {
        self.continuations.forEach { $0.resume() }
        self.continuations.removeAll()
    }

}

private final class MockSession: FontDownloadSession {

    var didCallDataFrom = false
    var requestedURL: URL?
    var requestedURLs: [URL] = []
    var requestedTimeouts: [TimeInterval?] = []
    var responses: [Result<(Data, URLResponse), Error>] = []

    var dataFromURL: Data?
    var dataFromURLCallCount = 0

    var urlResponse: URLResponse?

    func data(from url: URL, timeout: TimeInterval?) async throws -> (Data, URLResponse) {
        self.requestedURL = url
        self.requestedURLs.append(url)
        self.requestedTimeouts.append(timeout)
        didCallDataFrom = true
        dataFromURLCallCount += 1
        if !self.responses.isEmpty { return try self.responses.removeFirst().get() }
        return (dataFromURL ?? Data(), urlResponse ?? URLResponse())
    }
}

private final class MockFileManager: FontsFileManaging {
    func cachesDirectory() throws -> URL {
        return URL(fileURLWithPath: "/tmp/RevenueCatTestSupport", isDirectory: true)
    }

    var fileExistsAtPath = false
    func fileExists(atPath path: String) -> Bool {
        fileExistsAtPath
    }

    func createDirectory(at url: URL) throws {}

    var didWriteData = false
    var didWriteDataToURL: URL?
    func write(_ data: Data, to url: URL) throws {
        didWriteData = true
        didWriteDataToURL = url
    }
}

private final class MockRegistrar: FontRegistrar {

    var didRegister = false
    var shouldThrow = false
    var registerFontCallCount = 0
    func registerFont(at url: URL) throws {
        registerFontCallCount += 1
        guard !shouldThrow else {
            throw DefaultPaywallFontsManager.FontsManagerError.registrationError(NSError(domain: "", code: 0))
        }
        didRegister = true
    }
}

final actor MockFontsManager: PaywallFontManagerType {
    private(set) var installCallCount = 0
    var installDelayInSeconds: TimeInterval = 0

    init(
        installDelayInSeconds: TimeInterval,
        fontIsAlreadyInstalled: Bool = false,
        shouldFailInstallation: Bool = false
    ) {
        self.installDelayInSeconds = installDelayInSeconds
        self.fontIsAlreadyInstalled = fontIsAlreadyInstalled
        self.shouldFailInstallation = shouldFailInstallation
    }

    let fontIsAlreadyInstalled: Bool
    let shouldFailInstallation: Bool

    nonisolated func fontIsAlreadyInstalled(fontName: String, fontFamily: String?) -> Bool {
        return self.fontIsAlreadyInstalled
    }

    func installFont(_ font: RevenueCat.DownloadableFont) async throws {
        installCallCount += 1

        if self.shouldFailInstallation {
            throw NSError(domain: "MockFontsManager", code: 1)
        }

        let duration = UInt64(installDelayInSeconds * 1_000_000_000)
        try await Task.sleep(nanoseconds: duration)
    }
}
