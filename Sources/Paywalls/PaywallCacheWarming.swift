//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallCacheWarming.swift
//

//  Created by Nacho Soto on 8/7/23.

// swiftlint:disable file_length

import Foundation

protocol PaywallCacheWarmingType: Sendable {

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmEligibilityCache(offerings: Offerings) async

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func clearEligibilityCache() async

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmPaywallAssetsCache(offerings: Offerings) async

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmPaywallFontsCache(offerings: Offerings) async

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmWorkflowAssets(workflow: PublishedWorkflow, uiConfig: UIConfig) async

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func startPrewarmingWorkflowAssets(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig
    ) async -> Task<Void, Never>?

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func makeWorkflowAssetPrewarmingRequest(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig
    ) async -> WorkflowAssetPrewarmingRequest

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func startPrewarmingWorkflowAssets(
        _ request: WorkflowAssetPrewarmingRequest
    ) async -> Task<Void, Never>?

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func hasStartedPrewarmingWorkflowAssets(for workflowID: String) async -> Bool

#if !os(tvOS) // For Paywalls

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func triggerFontDownloadIfNeeded(fontsConfig: UIConfig.FontsConfig) async

#endif

}

protocol PaywallAssetRepository: FileRepositoryType {

    func getCachedFileURL(for url: URL, withChecksum checksum: Checksum?) -> URL?

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
extension FileRepository: PaywallAssetRepository {}

extension PaywallCacheWarmingType {

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func startPrewarmingWorkflowAssets(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig
    ) async -> Task<Void, Never>? {
        guard await self.hasStartedPrewarmingWorkflowAssets(for: workflow.id) == false else { return nil }

        let request = await self.makeWorkflowAssetPrewarmingRequest(
            workflow: workflow,
            uiConfig: uiConfig
        )
        return await self.startPrewarmingWorkflowAssets(request)
    }

    /// Pre-downloads every screen's images and low-resolution videos plus downloadable `ui_config` fonts.
    ///
    /// The workflow ID and locale preferences are recorded before downloads start so the presentation and background
    /// body-data paths cannot enqueue duplicate work for the same locale preferences. Individual downloads are
    /// best-effort and do not fail workflow delivery.
    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func prewarmWorkflowAssets(workflow: PublishedWorkflow, uiConfig: UIConfig) async {
        guard let task = await self.startPrewarmingWorkflowAssets(
            workflow: workflow,
            uiConfig: uiConfig
        ) else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

}

/// The lightweight asset references retained after a workflow's transient prewarming decode is released.
struct WorkflowAssetPrewarmingRequest: Sendable {

    let workflowID: String
    let preferredLocaleIdentifiers: [String]
    let imageURLs: Set<URLWithValidation>
    let videoURLs: Set<URLWithValidation>
#if !os(tvOS)
    let fonts: [DownloadableFont]
#endif

}

protocol PaywallFontManagerType: Sendable {

    func fontIsAlreadyInstalled(fontName: String, fontFamily: String?) -> Bool

    @available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
    func installFont(_ font: DownloadableFont) async throws

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
actor PaywallCacheWarming: PaywallCacheWarmingType {

    private let introEligibiltyChecker: TrialOrIntroPriceEligibilityCheckerType
    private let fontsManager: PaywallFontManagerType
    private let fileRepository: PaywallAssetRepository
    private let preferredLocalesProvider: @Sendable () -> [String]

    private var warmedEligibilityProductIdentifiers: Set<String> = []
    private var pendingCurrentOfferingProductIdentifiers: Set<String> = []
    private var pendingEligibilityProductIdentifiers: Set<String> = []
    private var eligibilityWarmupTask: Task<Void, Never>?
    private var hasStartedPaywallAssetPrewarming = false
    private var assetPrewarmingLocalesByWorkflowID: [String: Set<[String]>] = [:]
    private var workflowFontAssetsWithPrewarmingAttempted: Set<DownloadableFont> = []
    private var ongoingFontDownloads: [URL: Task<Void, Never>] = [:]

    init(
        introEligibiltyChecker: TrialOrIntroPriceEligibilityCheckerType,
        fontsManager: PaywallFontManagerType = DefaultPaywallFontsManager(session: PaywallCacheWarming.downloadSession),
        fileRepository: PaywallAssetRepository = FileRepository.shared,
        preferredLocalesProvider: @escaping @Sendable () -> [String] = { Locale.preferredLanguages }
    ) {
        self.introEligibiltyChecker = introEligibiltyChecker
        self.fontsManager = fontsManager
        self.fileRepository = fileRepository
        self.preferredLocalesProvider = preferredLocalesProvider
    }

    /// Warms up the intro eligibility cache for products across all offerings.
    ///
    /// To avoid penalizing the current offering's warm-up with the cost of fetching eligibility for
    /// the rest of the offerings, the work is staggered: the current offering's products are
    /// warmed up first, and only after that completes are the remaining offerings warmed up.
    /// Overlapping calls share the running warm-up and add any new products to its pending work.
    /// Each subsequent batch prioritizes pending current-offering products; a batch already
    /// running is allowed to finish.
    ///
    /// Products that have already been warmed up are skipped on subsequent calls.
    /// Call ``clearEligibilityCache()`` to reset the tracking (e.g. when `CustomerInfo` changes).
    func prewarmEligibilityCache(offerings: Offerings) async {
        self.pendingCurrentOfferingProductIdentifiers.formUnion(
            offerings.productIdentifiersInCurrentOffering.subtracting(self.warmedEligibilityProductIdentifiers)
        )
        self.pendingEligibilityProductIdentifiers.formUnion(
            offerings.allProductIdentifiers.subtracting(self.warmedEligibilityProductIdentifiers)
        )

        if let task = self.eligibilityWarmupTask {
            Logger.debug(Strings.paywalls.joining_eligibility_cache_warmup)
            await task.value
        } else if !self.pendingEligibilityProductIdentifiers.isEmpty {
            let task = Task { await self.prewarmPendingEligibility() }
            self.eligibilityWarmupTask = task
            await task.value
        }
    }

    /// Resets the set of product identifiers that have been warmed up for intro eligibility.
    ///
    /// Should be called whenever the underlying eligibility cache is cleared (e.g. on
    /// `CustomerInfo` changes) so that the next call to ``prewarmEligibilityCache(offerings:)``
    /// re-populates the cache.
    func clearEligibilityCache() {
        // New warm-ups must not wait for checks started before eligibility was invalidated.
        // The eligibility check's shared task can still finish for its existing callers.
        self.eligibilityWarmupTask?.cancel()
        self.eligibilityWarmupTask = nil
        self.warmedEligibilityProductIdentifiers.removeAll(keepingCapacity: false)
        self.pendingCurrentOfferingProductIdentifiers.removeAll(keepingCapacity: false)
        self.pendingEligibilityProductIdentifiers.removeAll(keepingCapacity: false)
    }

    private func prewarmPendingEligibility() async {
        while !Task.isCancelled {
            let products = self.pendingCurrentOfferingProductIdentifiers.isEmpty
                ? self.pendingEligibilityProductIdentifiers
                : self.pendingCurrentOfferingProductIdentifiers

            guard !products.isEmpty else {
                self.eligibilityWarmupTask = nil
                return
            }

            await Self.checkEligibility(productIdentifiers: products, checker: self.introEligibiltyChecker)

            // An invalidated warm-up must not update tracking or consume a replacement warm-up's pending work.
            guard !Task.isCancelled else { return }

            self.warmedEligibilityProductIdentifiers.formUnion(products)
            self.pendingCurrentOfferingProductIdentifiers.subtract(products)
            self.pendingEligibilityProductIdentifiers.subtract(products)
        }
    }

    private static func checkEligibility(
        productIdentifiers: Set<String>,
        checker: TrialOrIntroPriceEligibilityCheckerType
    ) async {
        Logger.debug(Strings.paywalls.warming_up_eligibility_cache(products: productIdentifiers))
        _ = await checker.checkEligibility(productIdentifiers: productIdentifiers)
    }

    /// Downloads V1 paywall image assets once.
    ///
    /// Workflow assets and web bundles are prewarmed from decoded workflows. Assets stored in an offering's
    /// `internalPaywallComponents` are intentionally excluded from offerings prewarming.
    func prewarmPaywallAssetsCache(offerings: Offerings) async {
        guard !self.hasStartedPaywallAssetPrewarming else { return }
        // Claim this work before suspending so actor reentrancy cannot start duplicate downloads.
        self.hasStartedPaywallAssetPrewarming = true

        let imageSources = Set(offerings.allImagesInPaywallsV1.map {
            URLWithValidation(url: $0, checksum: nil)
        })

        if !imageSources.isEmpty {
            Logger.verbose(Strings.paywalls.warming_up_images(imageURLs: Set(imageSources.map(\.url))))
            await self.download(imageSources)
        }
    }

    func prewarmPaywallFontsCache(offerings: Offerings) async {
        let allFontsInPaywallsNamed = offerings.allFontsInPaywallsNamed
        let allFontURLs = Set(allFontsInPaywallsNamed.map(\.url))
        Logger.verbose(Strings.paywalls.warming_up_fonts(fontsURLS: allFontURLs))

        await withTaskGroup(of: Void.self) { group in
            for font in allFontsInPaywallsNamed {
                group.addTask { [weak self] in
                    await self?.installFont(from: font)
                }
            }
        }
    }

    /// Extracts the asset references needed for prewarming, allowing the decoded workflow graph to be released
    /// before downloads begin. The workflow and locale are claimed only when the request starts.
    func makeWorkflowAssetPrewarmingRequest(
        workflow: PublishedWorkflow,
        uiConfig: UIConfig
    ) -> WorkflowAssetPrewarmingRequest {
        let preferredLocaleIdentifiers = self.preferredLocalesProvider()

        // Intentionally prewarming all screens, not just those reachable from
        // `initialStepId`. This trades off potentially downloading assets for
        // unreachable screens against the simpler implementation. For workflows
        // with many screens or complex branching, switch to a bounded graph walk
        // from `initialStepId` via `WorkflowStep.stepTriggerActions` to limit
        // data, battery, and connection usage.
        let screens = Array(workflow.screens.values)

        Logger.verbose(Strings.paywalls.warming_up_workflow(screenCount: screens.count))

        let preferredLocales = preferredLocaleIdentifiers.map(Locale.init(identifier:))
        let screenAssets = screens.map { $0.localizedCacheAssets(preferredLocales: preferredLocales) }
        let images = Set(screenAssets.flatMap(\.images))
        let alternatives = Set(images.compactMap(\.cachedAlternativeURL))
        let cachedAlternatives = alternatives.filter {
            self.fileRepository.getCachedFileURL(for: $0, withChecksum: nil) != nil
        }
        let imageURLs = Set(images.flatMap { $0.imageSourcesToDownload(isCached: cachedAlternatives.contains) })
        let videoURLs = Set(screenAssets.flatMap(\.videoSourcesToDownload))
        #if !os(tvOS)
        let fonts = uiConfig.app.allDownloadableFonts
        #endif

        #if !os(tvOS)
        return WorkflowAssetPrewarmingRequest(
            workflowID: workflow.id,
            preferredLocaleIdentifiers: preferredLocaleIdentifiers,
            imageURLs: imageURLs,
            videoURLs: videoURLs,
            fonts: fonts
        )
        #else
        return WorkflowAssetPrewarmingRequest(
            workflowID: workflow.id,
            preferredLocaleIdentifiers: preferredLocaleIdentifiers,
            imageURLs: imageURLs,
            videoURLs: videoURLs
        )
        #endif
    }

    /// Claims a pre-extracted request and starts its downloads immediately.
    func startPrewarmingWorkflowAssets(_ request: WorkflowAssetPrewarmingRequest) -> Task<Void, Never>? {
        guard self.assetPrewarmingLocalesByWorkflowID[request.workflowID, default: []]
            .insert(request.preferredLocaleIdentifiers).inserted else { return nil }

        #if !os(tvOS)
        let claimedRequest = WorkflowAssetPrewarmingRequest(
            workflowID: request.workflowID,
            preferredLocaleIdentifiers: request.preferredLocaleIdentifiers,
            imageURLs: request.imageURLs,
            videoURLs: request.videoURLs,
            fonts: request.fonts.filter {
                // Background prewarming is best-effort once per shared font asset. Presentation-time font loading
                // bypasses this set, so a failed prewarm can still be retried when the font is actually needed.
                self.workflowFontAssetsWithPrewarmingAttempted.insert($0).inserted
            }
        )
        #else
        let claimedRequest = request
        #endif

        return Task { [weak self] in
            await self?.executeWorkflowAssetPrewarming(claimedRequest)
        }
    }

    private func executeWorkflowAssetPrewarming(_ request: WorkflowAssetPrewarmingRequest) async {
        await withTaskGroup(of: Void.self) { group in
            for source in request.imageURLs {
                group.addTask { [weak self] in
                    await self?.download(source)
                }
            }
            for source in request.videoURLs {
                group.addTask { [weak self] in
                    await self?.download(source)
                }
            }
            #if !os(tvOS)
            for font in request.fonts {
                group.addTask { [weak self] in
                    guard let self = self else { return }
                    await self.installFont(from: font)
                }
            }
            #endif
        }
    }

    func hasStartedPrewarmingWorkflowAssets(for workflowID: String) async -> Bool {
        return self.assetPrewarmingLocalesByWorkflowID[workflowID]?
            .contains(self.preferredLocalesProvider()) ?? false
    }

    private func download(_ sources: Set<URLWithValidation>) async {
        await withTaskGroup(of: Void.self) { group in
            for source in sources {
                group.addTask { [weak self] in
                    await self?.download(source)
                }
            }
        }
    }

    private func download(_ source: URLWithValidation) async {
        _ = try? await self.fileRepository.generateOrGetCachedFileURL(
            for: source.url,
            withChecksum: source.checksum
        )
    }

#if !os(tvOS)

    /// Downloads and installs the font if it is not already installed.
    func triggerFontDownloadIfNeeded(fontsConfig: UIConfig.FontsConfig) async {
        guard let downloadableFont = fontsConfig.downloadableFont else { return }
        await self.installFont(from: downloadableFont)
    }

#endif
    private func installFont(from font: DownloadableFont) async {
        if let existingTask = ongoingFontDownloads[font.url] {
            // Already downloading, await the existing task.
            Logger.debug(Strings.paywalls.font_download_already_in_progress(
                name: font.name,
                fontURL: font.url)
            )
            await existingTask.value
            return
        }

        if self.fontsManager.fontIsAlreadyInstalled(fontName: font.name, fontFamily: font.fontFamily) {
            // Font already available, no need to download.
            return
        }

        let task = Task {
            do {
                try await self.fontsManager.installFont(font)
            } catch {
                Logger.error(Strings.paywalls.error_installing_font(font.url, error))
            }
        }

        ongoingFontDownloads[font.url] = task
        await task.value
        ongoingFontDownloads[font.url] = nil
    }

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
struct CacheAssetCollection {
    let images: [Media]
    let videos: [Media]
    let webBundles: [URLWithValidation]

    struct Media: Hashable {
        let highResURL: URLWithValidation
        let lowResURL: URLWithValidation?
        let cachedAlternativeURL: URL?
        let rendersSynchronously: Bool

        func imageSourcesToDownload(isCached: (URL) -> Bool) -> [URLWithValidation] {
            guard let lowResURL else { return [self.highResURL] }
            let needsPlaceholder = self.cachedAlternativeURL.map(isCached) != true
            var sources = needsPlaceholder ? [lowResURL] : []
            if self.rendersSynchronously { sources.append(self.highResURL) }
            return sources
        }
    }
}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
extension CacheAssetCollection {

    var imageSourcesToDownload: [URLWithValidation] {
        return self.images.flatMap { $0.imageSourcesToDownload { _ in false } }
    }

    var videoSourcesToDownload: [URLWithValidation] {
        return self.videos.compactMap(\.lowResURL)
    }

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
extension PaywallCacheWarming {

    static let downloadSession: URLSession = {
        return .init(
            configuration: {
                let configuration: URLSessionConfiguration = .default
                configuration.urlCache = PaywallCacheWarming.urlCache
                return configuration
            }()
        )
    }()

    private static let urlCache = URLCache(memoryCapacity: 50_000_000, // 50M
                                           diskCapacity: 200_000_000) // 200MB
}

// MARK: - Extensions

internal extension PaywallData {

    /// - Returns: all image URLs contained in this paywall.
    var allImageURLs: [URL] {
        return self
            .allImages
            .lazy
            .flatMap(\.allImageNames)
            .map { self.assetBaseURL.appendingPathComponent($0) }
    }

    private var allImages: [PaywallData.Configuration.Images] {
        if self.config.tiers.isEmpty {
            return [self.config.images]
        } else {
            let imagesByTier = self.config.imagesByTier
            return self.config.tiers
                .lazy
                .map(\.id)
                .compactMap { imagesByTier[$0] }
        }
    }

}

private extension Offerings {

    var offeringsToPreWarm: [Offering] {
        // At the moment we only want to pre-warm the current offering to prevent
        // apps with many paywalls from downloading a large amount of images
        return self.current.map { [$0] } ?? []
    }

    var productIdentifiersInCurrentOffering: Set<String> {
        guard let current = self.current else { return [] }
        return Set(current.availablePackages.lazy.map(\.storeProduct.productIdentifier))
    }

    var allProductIdentifiers: Set<String> {
        return Set(
            self.all.values.lazy
                .flatMap(\.availablePackages)
                .map(\.storeProduct.productIdentifier)
        )
    }

#if !os(tvOS) // For Paywalls V2

    var allFontsInPaywallsNamed: [DownloadableFont] {
        response.uiConfig?
            .app
            .allDownloadableFonts ?? []
    }

#else

    var allFontsInPaywallsNamed: [DownloadableFont] {
        [ ]
    }

#endif
    var allImagesInPaywallsV1: Set<URL> {
        return .init(
            self
                .offeringsToPreWarm
                .lazy
                .compactMap(\.paywall)
                .flatMap(\.allImageURLs)
        )
    }

}

private extension PaywallData.Configuration.Images {

    var allImageNames: [String] {
        return [
            self.header,
            self.background,
            self.icon
        ].compactMap { $0 }
    }
}

/// Business logic object to easily manage the download of fonts.
struct DownloadableFont: Sendable, Hashable {

    /// The font name.
    let name: String

    /// The font family name, if available.
    let fontFamily: String?

    let url: URL
    let hash: String
}

#if !os(tvOS) // For Paywalls V2

private extension UIConfig.AppConfig {
    var allDownloadableFonts: [DownloadableFont] {
        fonts.values.compactMap {
            $0.downloadableFont
        }
    }
}

private extension UIConfig.FontsConfig {
    var downloadableFont: DownloadableFont? {
        if let webFontInfo = self.ios.webFontInfo {
            guard let url = URL(string: webFontInfo.url) else {
                Logger.error(PaywallsStrings.error_prefetching_font_invalid_url(name: self.ios.value,
                                                                                invalidURLString: webFontInfo.url))
                return nil
            }

            return DownloadableFont(
                name: self.ios.value,
                fontFamily: webFontInfo.family,
                url: url,
                hash: webFontInfo.hash
            )
        }
        return nil
    }
}

#endif
