//
//  RemoteConfigIntegrationTests.swift
//  UnitTests
//
//  Created by Rick van der Linden.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.

// swiftlint:disable file_length type_body_length function_body_length

import Foundation
import Nimble
@preconcurrency @testable import RevenueCat
import XCTest

/// Integration-style tests for the remote config local pipeline.
///
/// These keep the production API operation, manager, disk cache, blob store, source provider, and blob fetcher
/// in play, while mocking only backend response bytes and blob downloads so responses stay deterministic.
final class RemoteConfigIntegrationTests: TestCase {

    private var rootURL: URL!
    private var systemInfo: MockSystemInfo!
    private var httpClient: MockHTTPClient!
    private var operationDispatcher: MockOperationDispatcher!
    private var diskCache: RemoteConfigDiskCache!
    private var blobStore: RemoteConfigBlobStore!
    private var sourceProvider: RemoteConfigSourceProvider!
    private var downloader: MockIntegrationBlobDownloader!
    private var dateProvider: MockCurrentDateProvider!
    private var remoteConfigAPI: RemoteConfigAPI!
    private var manager: RemoteConfigManager!

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("RemoteConfigIntegrationTests-\(UUID().uuidString)", isDirectory: true)

        #if os(tvOS)
        let directoryType = DirectoryHelper.DirectoryType.cache
        #else
        let directoryType = DirectoryHelper.DirectoryType.applicationSupport(overrideURL: self.rootURL)
        #endif

        let cacheBasePath = "\(RemoteConfigDiskCache.basePath)-\(UUID().uuidString)"
        let synchronizedCache = SynchronizedLargeItemCache(
            cache: FileManager.default,
            basePath: cacheBasePath,
            directoryType: directoryType
        )
        let cacheDirectoryURL = try XCTUnwrap(DirectoryHelper.baseUrl(for: directoryType))
            .appendingPathComponent(cacheBasePath, isDirectory: true)

        self.diskCache = RemoteConfigDiskCache(cache: synchronizedCache)
        self.blobStore = RemoteConfigBlobStore(
            fileManager: .default,
            directoryURL: cacheDirectoryURL.appendingPathComponent("blobs", isDirectory: true)
        )
        self.sourceProvider = RemoteConfigSourceProvider(topicStore: self.diskCache)
        self.downloader = MockIntegrationBlobDownloader()
        self.dateProvider = MockCurrentDateProvider()
        self.systemInfo = MockSystemInfo(finishTransactions: false)
        self.httpClient = MockHTTPClient(
            systemInfo: self.systemInfo,
            eTagManager: MockETagManager(),
            tokenManager: MockTokenManager(),
            diagnosticsTracker: nil,
            sourceTestFile: #file
        )
        self.httpClient.disableSnapshotTesting()
        self.operationDispatcher = MockOperationDispatcher()
        self.remoteConfigAPI = RemoteConfigAPI(backendConfig: BackendConfiguration(
            httpClient: self.httpClient,
            operationDispatcher: self.operationDispatcher,
            operationQueue: MockBackend.QueueProvider.createQueue(for: .default),
            diagnosticsQueue: MockBackend.QueueProvider.createDiagnosticsQueue(),
            systemInfo: self.systemInfo,
            offlineCustomerInfoCreator: MockOfflineCustomerInfoCreator(),
            dateProvider: MockDateProvider(stubbedNow: MockBackend.referenceDate)
        ))
        self.manager = self.createManager(blobStore: self.blobStore)
    }

    override func tearDownWithError() throws {
        self.manager.close()
        try? FileManager.default.removeItem(at: self.rootURL)

        self.manager = nil
        self.remoteConfigAPI = nil
        self.dateProvider = nil
        self.downloader = nil
        self.sourceProvider = nil
        self.blobStore = nil
        self.diskCache = nil
        self.operationDispatcher = nil
        self.httpClient = nil
        self.systemInfo = nil
        self.rootURL = nil

        try super.tearDownWithError()
    }

    func testAudiencesTopicWireNameMatchesBackend() {
        expect(RemoteConfigTopic.audiences.wireName) == "audiences"
    }

    func testAudiencesTopicPrefetchesCanonicalDefaultBlobWithoutParsingPayload() async throws {
        let opaquePayload = Data("not-json".utf8)
        let ref = RCContainerTestData.blobRef(for: opaquePayload)
        let source = Self.blobSource("primary")
        let audiences: RemoteConfiguration.ConfigTopic = [
            "default": .init(blobRef: ref, prefetch: true)
        ]
        let container = try Self.containerData(topics: .init(entries: [
            RemoteConfigTopic.sources.wireName: Self.sourcesTopic(blobSources: [source]),
            RemoteConfigTopic.audiences.wireName: audiences
        ]))
        await self.downloader.setResponse(.success(opaquePayload), for: source, ref: ref)

        await self.refresh(with: container)
        let topic = await self.manager.awaitTopicAndPrefetchBlobsReady(.audiences)
        let prefetchedData = self.blobStore.read(ref: ref)
        let defaultData = await self.manager.blobData(for: .audiences, itemKey: "default")

        expect(topic?.keys.sorted()) == ["default"]
        expect(topic?["default"]?.prefetch) == true
        expect(prefetchedData) == opaquePayload
        expect(defaultData) == opaquePayload
    }

    func testAudiencesProviderLoadsAudienceConfiguration() async throws {
        let configData = #"""
        {
          "domain": "app",
          "manifest": "v1.1787841634.audiences:LS8lu2_V_n16",
          "active_topics": ["audiences"],
          "prefetch_blobs": ["S_uSSVFaiTCvj2BIpm59ccs1aBHsJNGH"],
          "topics": {
            "audiences": {
              "default": {
                "blob_ref": "S_uSSVFaiTCvj2BIpm59ccs1aBHsJNGH",
                "prefetch": true
              }
            }
          }
        }
        """#.asData
        let payload = #"""
        {
          "audf98ea481c76049a3": {
            "id": "audf98ea481c76049a3",
            "rules": {
              "and": [
                { "==": [{ "var": "platform" }, "ios"] },
                { "==": [{ "var": "latest_auto_renew_intent" }, false] }
              ]
            }
          },
          "aud063b1964fd804276": {
            "id": "aud063b1964fd804276",
            "rules": { "==": [{ "var": "country" }, "PL"] }
          }
        }
        """#.asData
        let remoteConfiguration = try JSONDecoder.default.decode(RemoteConfiguration.self, from: configData)
        let audiencesTopic = try XCTUnwrap(
            remoteConfiguration.topics.entries[RemoteConfigTopic.audiences.wireName]
        )
        let defaultItem = try XCTUnwrap(audiencesTopic["default"])
        let ref = RCContainerTestData.blobRef(for: payload)
        var topic = audiencesTopic
        topic["default"] = .init(blobRef: ref, prefetch: defaultItem.prefetch)
        let container = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.audiences.wireName: topic
            ]),
            contentElements: [(payload, .none)]
        )

        await self.refresh(with: container)

        let configuration = try await AudiencesConfigProvider(manager: self.manager).configuration()

        expect(configuration?.audiences.keys.sorted()) == [
            "aud063b1964fd804276",
            "audf98ea481c76049a3"
        ]
        let expectedRules =
            #"{"and":[{"==":[{"var":"platform"},"ios"]},"# +
            #"{"==":[{"var":"latest_auto_renew_intent"},false]}]}"#
        expect(configuration?.audiences["audf98ea481c76049a3"]?.rules)
            == expectedRules
    }

    func testAudiencesProviderReturnsNilWithoutDefaultBlob() async throws {
        let container = try Self.containerData(topics: .init(entries: [
            RemoteConfigTopic.audiences.wireName: [:]
        ]))

        await self.refresh(with: container)

        let configuration = try await AudiencesConfigProvider(manager: self.manager).configuration()

        expect(configuration).to(beNil())
    }

    func testAudiencesProviderRetriesStaleSnapshotBeforeReturningConfiguration() async throws {
        let manager = MockRemoteConfigManager()
        let payload = #"{ "aud_123": { "id": "aud_123", "rules": {} } }"#.asData
        manager.stubbedTopics[.audiences] = [
            "default": .init(blobRef: "audiences-ref")
        ]
        manager.stubbedBlobData[.audiences] = ["default": payload]

        var didAdvanceGeneration = false
        manager.onConfigGenerationRead = {
            guard !didAdvanceGeneration else { return }
            didAdvanceGeneration = true
            manager.configGeneration += 1
        }

        let configuration = try await AudiencesConfigProvider(manager: manager).configuration()

        expect(configuration).toNot(beNil())
        expect(manager.invokedTopicCount).to(beGreaterThan(1))
    }

    func testAudiencesProviderDropsMalformedAudienceWithoutDroppingValidSiblings() async throws {
        let payload = #"""
        {
            "aud_valid": { "id": "aud_valid", "rules": { "==": [1, 1] } },
            "aud_invalid": { "id": "aud_invalid", "rules": [] }
        }
        """#.asData
        let ref = RCContainerTestData.blobRef(for: payload)
        let container = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.audiences.wireName: [
                    "default": .init(blobRef: ref, prefetch: true)
                ]
            ]),
            contentElements: [(payload, .none)]
        )

        await self.refresh(with: container)

        let configuration = try await AudiencesConfigProvider(manager: self.manager).configuration()

        expect(configuration?.audiences) == [
            "aud_valid": Audience(id: "aud_valid", rules: #"{"==":[1,1]}"#)
        ]
    }

    func testAudiencesProviderAcceptsMismatchedMapKeyAndAudienceIdentifier() async throws {
        let payload = #"{ "map_key": { "id": "different_id", "rules": {} } }"#.asData
        let ref = RCContainerTestData.blobRef(for: payload)
        let container = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.audiences.wireName: [
                    "default": .init(blobRef: ref, prefetch: true)
                ]
            ]),
            contentElements: [(payload, .none)]
        )

        await self.refresh(with: container)

        let configuration = try await AudiencesConfigProvider(manager: self.manager).configuration()

        expect(configuration?.audiences["map_key"]) == Audience(id: "different_id", rules: "{}")
    }

    func testAdRewardsProviderReadsInlineBlobWithMultipleRewardsAndExactLookup() async throws {
        let payload = Self.adRewardsPayload
        let ref = RCContainerTestData.blobRef(for: payload)
        let container = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: ref)
            ]),
            contentElements: [(payload, .none)]
        )

        await self.refresh(with: container)
        let provider = ConfiguredAdRewardsProvider(manager: self.manager)
        let maybeRewards = await provider.rewards(forAdUnitId: "rewarded-ad-unit")
        let differentlyCasedRewards = await provider.rewards(forAdUnitId: "REWARDED-AD-UNIT")
        let rewards = try XCTUnwrap(maybeRewards)
        let requestedURLs = await self.downloader.requestedURLs()

        expect(rewards.reward?.virtualCurrency?.code) == "coins"
        expect(rewards.reward?.virtualCurrency?.amount) == 10
        expect(rewards.moreRewards.first?.entitlement?.identifier) == "premium"
        expect(rewards.moreRewards.first?.entitlement?.duration) == 30 * 60
        expect(differentlyCasedRewards) == .noConfiguredReward
        expect(requestedURLs).to(beEmpty())
    }

    func testAdRewardsProviderDownloadsBlobWhenContainerOmitsBinaryElement() async throws {
        let payload = Self.adRewardsPayload
        let ref = RCContainerTestData.blobRef(for: payload)
        let source = Self.blobSource("primary")
        let container = try Self.containerData(topics: .init(entries: [
            RemoteConfigTopic.sources.wireName: Self.sourcesTopic(blobSources: [source]),
            RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: ref)
        ]))
        await self.downloader.setResponse(.success(payload), for: source, ref: ref)

        await self.refresh(with: container)
        let rewards = await ConfiguredAdRewardsProvider(manager: self.manager)
            .rewards(forAdUnitId: "rewarded-ad-unit")
        let requestedURLStrings = await self.downloader.requestedURLStrings()

        expect(rewards?.reward?.virtualCurrency?.amount) == 10
        expect(requestedURLStrings) == [Self.url(source, ref: ref)]
        expect(self.blobStore.read(ref: ref)) == payload
    }

    func testAdRewardsProviderReturnsNilAfterHashVerificationFailure() async throws {
        let initialPayload = Self.adRewardsPayload
        let initialRef = RCContainerTestData.blobRef(for: initialPayload)
        let initialContainer = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: initialRef)
            ]),
            contentElements: [(initialPayload, .none)]
        )
        await self.refresh(with: initialContainer)
        let provider = ConfiguredAdRewardsProvider(manager: self.manager)
        let initialRewards = await provider.rewards(forAdUnitId: "rewarded-ad-unit")

        let expectedPayload = #"""
        {"rewarded-ad-unit":{"reward":{"type":"virtual_currency","code":"coins","amount":20}}}
        """#.asData
        let invalidPayload = #"{"tampered":true}"#.asData
        let expectedRef = RCContainerTestData.blobRef(for: expectedPayload)
        let source = Self.blobSource("primary")
        let replacementContainer = try Self.containerData(topics: .init(entries: [
            RemoteConfigTopic.sources.wireName: Self.sourcesTopic(blobSources: [source]),
            RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: expectedRef)
        ]))
        await self.downloader.setResponse(.success(invalidPayload), for: source, ref: expectedRef)
        self.mockRemoteConfigResponse(body: replacementContainer)
        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)
        await expect(self.diskCache.read()?.topics.entries[RemoteConfigTopic.adRewards.wireName]?["default"]?.blobRef)
            .toEventually(equal(expectedRef), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)

        let rewards = await provider.rewards(forAdUnitId: "rewarded-ad-unit")

        expect(initialRewards?.reward?.virtualCurrency?.amount) == 10
        expect(rewards).to(beNil())
        expect(self.blobStore.read(ref: expectedRef)).to(beNil())
    }

    func testAdRewardsProviderKeepsUnchangedTopicOmittedFromIncrementalResponse() async throws {
        let payload = Self.adRewardsPayload
        let ref = RCContainerTestData.blobRef(for: payload)
        let initialContainer = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: ref)
            ]),
            contentElements: [(payload, .none)]
        )
        await self.refresh(with: initialContainer)

        let unchangedConfiguration = RemoteConfiguration(
            domain: RemoteConfiguration.defaultDomain,
            manifest: "v1.1710000200.ad_rewards:etag1",
            activeTopics: [RemoteConfigTopic.adRewards.wireName]
        )
        let unchangedContainer = try RCContainerTestData.compressedContainer(
            config: JSONEncoder.default.encode(unchangedConfiguration)
        )
        self.mockRemoteConfigResponse(body: unchangedContainer)
        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)
        await self.waitForPersistedManifest(unchangedConfiguration.manifest)

        let rewards = await ConfiguredAdRewardsProvider(manager: self.manager)
            .rewards(forAdUnitId: "rewarded-ad-unit")

        expect(rewards?.reward?.virtualCurrency?.amount) == 10
        expect(self.blobStore.read(ref: ref)) == payload
    }

    func testAdRewardsProviderClearsCachedConfigurationWhenTopicIsRemoved() async throws {
        let payload = Self.adRewardsPayload
        let ref = RCContainerTestData.blobRef(for: payload)
        let initialContainer = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.adRewards.wireName: Self.adRewardsTopic(ref: ref)
            ]),
            contentElements: [(payload, .none)]
        )
        await self.refresh(with: initialContainer)
        let provider = ConfiguredAdRewardsProvider(manager: self.manager)
        let initialRewards = await provider.rewards(forAdUnitId: "rewarded-ad-unit")
        expect(initialRewards).toNot(beNil())

        let removedConfiguration = RemoteConfiguration(
            domain: RemoteConfiguration.defaultDomain,
            manifest: "v1.1710000200",
            activeTopics: []
        )
        let removedContainer = try RCContainerTestData.compressedContainer(
            config: JSONEncoder.default.encode(removedConfiguration)
        )
        self.mockRemoteConfigResponse(body: removedContainer)
        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)
        await self.waitForPersistedManifest(removedConfiguration.manifest)

        let rewards = await provider.rewards(forAdUnitId: "rewarded-ad-unit")

        expect(rewards) == .noConfiguredReward
        expect(self.diskCache.read()?.topics.entries[RemoteConfigTopic.adRewards.wireName]).to(beNil())
    }

    func testUncompressedConfigAndInlineBlobCanBeReadThroughFacade() async throws {
        let blob = #"{"workflow":"inline"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(ref: ref),
            contentElements: [(blob, .none)]
        )

        await self.refresh(with: container)

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLs()

        expect(data) == blob
        expect(requestedURLs).to(beEmpty())
    }

    func testGzipConfigAndInlineBlobCanBeReadThroughFacade() async throws {
        let blob = Data(repeating: UInt8(ascii: "g"), count: 2048)
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(ref: ref),
            configEncoding: .gzip,
            contentElements: [(blob, .gzip)]
        )

        await self.refresh(with: container)

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLs()

        expect(data) == blob
        expect(requestedURLs).to(beEmpty())
    }

    func testBrotliConfigAndInlineBlobCanBeReadThroughFacade() async throws {
        guard RCContainer.Element.ContentEncoding.brotli.isSupported else {
            throw XCTSkip("Brotli compression is only available on newer Apple OS versions.")
        }

        let blob = Data(repeating: UInt8(ascii: "b"), count: 2048)
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(ref: ref),
            configEncoding: .brotli,
            contentElements: [(blob, .brotli)]
        )

        await self.refresh(with: container)

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLs()

        expect(data) == blob
        expect(requestedURLs).to(beEmpty())
    }

    func testMixedCompressionContainerStoresDecodedInlineBlobs() async throws {
        guard RCContainer.Element.ContentEncoding.brotli.isSupported else {
            throw XCTSkip("Brotli compression is only available on newer Apple OS versions.")
        }

        let smallBlob = #"{"workflow":"small"}"#.asData
        let gzipBlob = Data(repeating: UInt8(ascii: "g"), count: 2048)
        let brotliBlob = Data(repeating: UInt8(ascii: "b"), count: 2048)
        let smallRef = RCContainerTestData.blobRef(for: smallBlob)
        let gzipRef = RCContainerTestData.blobRef(for: gzipBlob)
        let brotliRef = RCContainerTestData.blobRef(for: brotliBlob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(items: [
                "small": .init(blobRef: smallRef),
                "gzip": .init(blobRef: gzipRef),
                "brotli": .init(blobRef: brotliRef)
            ]),
            configEncoding: .gzip,
            contentElements: [
                (smallBlob, .none),
                (gzipBlob, .gzip),
                (brotliBlob, .brotli)
            ]
        )

        await self.refresh(with: container)

        let smallData = await self.manager.blobData(for: .workflows, itemKey: "small")
        let gzipData = await self.manager.blobData(for: .workflows, itemKey: "gzip")
        let brotliData = await self.manager.blobData(for: .workflows, itemKey: "brotli")
        let requestedURLs = await self.downloader.requestedURLs()

        expect(smallData) == smallBlob
        expect(gzipData) == gzipBlob
        expect(brotliData) == brotliBlob
        expect(requestedURLs).to(beEmpty())
    }

    func testUnsupportedInlineBlobEncodingIsSkipped() async throws {
        let blob = #"{"workflow":"unsupported"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(ref: ref),
            contentElements: [(blob, .zstd)]
        )

        await self.refresh(with: container)

        let data = await self.manager.blobData(for: .workflows, itemKey: "default")
        let requestedURLs = await self.downloader.requestedURLs()

        expect(data).to(beNil())
        expect(requestedURLs).to(beEmpty())
    }

    func testExternalBlobDownloadsStoresAndReadsThroughFacade() async throws {
        let blob = #"{"workflow":"external"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let source = Self.blobSource("primary")
        let container = try Self.containerData(topics: Self.topics(
            sources: Self.sourcesTopic(blobSources: [source]),
            workflows: Self.workflowTopic(ref: ref)
        ))
        await self.downloader.setResponse(.success(blob), for: source, ref: ref)
        await self.refresh(with: container)

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(data) == blob
        expect(requestedURLs) == [Self.url(source, ref: ref)]
        expect(self.blobStore.read(ref: ref)) == blob
    }

    func testFallbackConfigDownloadsExternalBlobThroughFacade() async throws {
        let blob = #"{"workflow":"fallback"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let source = Self.blobSource("primary")
        let topics = Self.topics(
            sources: Self.sourcesTopic(blobSources: [source]),
            workflows: Self.workflowTopic(ref: ref)
        )
        await self.downloader.setResponse(.success(blob), for: source, ref: ref)

        await self.refreshFromFallback(with: try Self.configData(topics: topics))

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(data) == blob
        expect(requestedURLs) == [Self.url(source, ref: ref)]
        expect(self.blobStore.read(ref: ref)) == blob
    }

    func testMixedInlineAndExternalBlobsOnlyDownloadsExternalBlob() async throws {
        let inlineBlob = #"{"workflow":"inline"}"#.asData
        let externalBlob = #"{"workflow":"external"}"#.asData
        let inlineRef = RCContainerTestData.blobRef(for: inlineBlob)
        let externalRef = RCContainerTestData.blobRef(for: externalBlob)
        let source = Self.blobSource("primary")
        let container = try Self.containerData(
            topics: Self.topics(
                sources: Self.sourcesTopic(blobSources: [source]),
                workflows: Self.workflowTopic(items: [
                    "inline": .init(blobRef: inlineRef),
                    "external": .init(blobRef: externalRef)
                ])
            ),
            contentElements: [(inlineBlob, .none)]
        )
        await self.downloader.setResponse(.success(externalBlob), for: source, ref: externalRef)
        await self.refresh(with: container)

        let maybeInlineData = await self.manager.blobData(for: .workflows, itemKey: "inline")
        let maybeExternalData = await self.manager.blobData(for: .workflows, itemKey: "external")
        let inlineData = try XCTUnwrap(maybeInlineData)
        let externalData = try XCTUnwrap(maybeExternalData)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(inlineData) == inlineBlob
        expect(externalData) == externalBlob
        expect(requestedURLs) == [Self.url(source, ref: externalRef)]
    }

    func testMultipleExternalPrefetchBlobsAllDownloadStoreAndReadThroughFacade() async throws {
        // Production shape: many prefetch-flagged workflow items, each backed by a distinct external
        // blob. The concurrent prefetch fan-out must download and store every one through the real
        // store. Count is above the scheduler's concurrency cap (4) so the queue drain past the
        // first batch is exercised, which a single-blob test can never reach.
        let count = 5
        let source = Self.blobSource("primary")
        let blobs = (0..<count).map { "external-blob-\($0)".asData }
        let refs = blobs.map { RCContainerTestData.blobRef(for: $0) }

        var items: RemoteConfiguration.ConfigTopic = [:]
        for index in 0..<count {
            items["wf-\(index)"] = .init(blobRef: refs[index], prefetch: true)
            await self.downloader.setResponse(.success(blobs[index]), for: source, ref: refs[index])
        }
        let container = try Self.containerData(topics: Self.topics(
            sources: Self.sourcesTopic(blobSources: [source]),
            workflows: Self.workflowTopic(items: items)
        ))

        await self.refresh(with: container)
        // The gate's exact call: blocks until every prefetch blob has settled.
        _ = await self.manager.awaitTopicAndPrefetchBlobsReady(.workflows)

        let requestedURLs = await self.downloader.requestedURLStrings()
        let expectedURLs = refs.map { Self.url(source, ref: $0) }

        // Every distinct external blob was fetched exactly once, stored, and readable via its item.
        expect(Set(requestedURLs)) == Set(expectedURLs)
        expect(requestedURLs).to(haveCount(count))
        for index in 0..<count {
            expect(self.blobStore.read(ref: refs[index])) == blobs[index]
            let maybeItemData = await self.manager.blobData(for: .workflows, itemKey: "wf-\(index)")
            let itemData = try XCTUnwrap(maybeItemData)
            expect(itemData) == blobs[index]
        }
    }

    func testInlineBlobWriteFailureFallsBackToExternalBlobDownload() async throws {
        let blob = #"{"workflow":"inline-write-failed"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let source = Self.blobSource("primary")
        let failingBlobStore = FailsFirstWriteBlobStore(delegate: self.blobStore)
        let container = try Self.containerData(
            topics: Self.topics(
                sources: Self.sourcesTopic(blobSources: [source]),
                workflows: Self.workflowTopic(ref: ref)
            ),
            contentElements: [(blob, .none)]
        )
        self.manager.close()
        self.manager = self.createManager(blobStore: failingBlobStore)
        await self.downloader.setResponse(.success(blob), for: source, ref: ref)

        await self.refresh(with: container)
        await expect(failingBlobStore.writeCount)
            .toEventually(equal(1), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)

        expect(self.blobStore.read(ref: ref)).to(beNil())

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(data) == blob
        expect(requestedURLs) == [Self.url(source, ref: ref)]
        expect(self.blobStore.read(ref: ref)) == blob
    }

    func testBlobDownloadFailsOverToNextSourceForSameBlob() async throws {
        let blob = #"{"workflow":"fallback"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let primary = Self.blobSource("primary")
        let backup = Self.blobSource("backup", priority: 10)
        let container = try Self.containerData(topics: Self.topics(
            sources: Self.sourcesTopic(blobSources: [primary, backup]),
            workflows: Self.workflowTopic(ref: ref)
        ))
        await self.downloader.setResponse(.failure(RemoteConfigIntegrationTestError()), for: primary, ref: ref)
        await self.downloader.setResponse(.success(blob), for: backup, ref: ref)
        await self.refresh(with: container)

        let maybeData = await self.manager.blobData(for: .workflows, itemKey: "default")
        let data = try XCTUnwrap(maybeData)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(data) == blob
        expect(requestedURLs) == [
            Self.url(primary, ref: ref),
            Self.url(backup, ref: ref)
        ]
    }

    func testExhaustedBlobSourcesRestartOnLaterOnDemandRead() async throws {
        let blob = #"{"workflow":"recovered"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let primary = Self.blobSource("primary")
        let backup = Self.blobSource("backup", priority: 10)
        let container = try Self.containerData(topics: Self.topics(
            sources: Self.sourcesTopic(blobSources: [primary, backup]),
            workflows: Self.workflowTopic(ref: ref)
        ))
        await self.downloader.setResponses([
            .failure(RemoteConfigIntegrationTestError()),
            .success(blob)
        ], for: primary, ref: ref)
        await self.downloader.setResponse(.failure(RemoteConfigIntegrationTestError()), for: backup, ref: ref)
        await self.refresh(with: container)

        let firstAttempt = await self.manager.blobData(for: .workflows, itemKey: "default")
        let maybeRecovered = await self.manager.blobData(for: .workflows, itemKey: "default")
        let recovered = try XCTUnwrap(maybeRecovered)
        let requestedURLs = await self.downloader.requestedURLStrings()

        expect(firstAttempt).to(beNil())
        expect(recovered) == blob
        expect(requestedURLs) == [
            Self.url(primary, ref: ref),
            Self.url(backup, ref: ref),
            Self.url(primary, ref: ref)
        ]
    }

    func testNoBlobSourceLeavesExternalBlobUnavailable() async throws {
        let blob = #"{"workflow":"missing-source"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(topics: Self.workflowTopic(ref: ref))

        await self.refresh(with: container)

        let data = await self.manager.blobData(for: .workflows, itemKey: "default")
        let requestedURLs = await self.downloader.requestedURLs()

        expect(data).to(beNil())
        expect(requestedURLs).to(beEmpty())
    }

    func testNoContentDuringOnDemandReadCompletesWithoutMutation() async throws {
        self.mockRemoteConfigResponse(statusCode: .noContent, body: Data())

        let task = Task {
            await self.manager.topic(.workflows)
        }

        let topic = await task.value

        expect(topic).to(beNil())
        expect(self.diskCache.read()).to(beNil())
        expect(self.blobStore.cachedRefs()).to(beEmpty())
    }

    func testFirstRequestDoesNotSendLastRefreshTimeHeader() async {
        self.mockRemoteConfigResponse(statusCode: .noContent, body: Data())

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        expect(self.remoteConfigCalls.first?.headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]).to(beNil())
    }

    func testRequestSendsLastRefreshTimeHeaderAfterSuccessfulConfigIsStored() async throws {
        let container = try Self.containerData(topics: Self.workflowTopic(ref: "unused"))
        let serverRequestTime = Date(timeIntervalSince1970: 50)

        await self.refresh(with: container, requestDate: serverRequestTime)

        self.mockRemoteConfigResponse(statusCode: .noContent, body: Data())
        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)

        expect(self.remoteConfigCalls.first?.headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]).to(beNil())
        expect(self.remoteConfigCalls.last?.headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue])
            == serverRequestTime.millisecondsSince1970.description
    }

    func testNoContentResponseAdvancesLastRefreshTimeHeader() async throws {
        let container = try Self.containerData(topics: Self.workflowTopic(ref: "unused"))
        let firstServerRequestTime = Date(timeIntervalSince1970: 50)
        self.dateProvider.advance(by: 100)
        await self.refresh(with: container, requestDate: firstServerRequestTime)

        let secondServerRequestTime = Date(timeIntervalSince1970: 75)
        self.dateProvider.advance(by: 123)
        self.mockRemoteConfigResponse(
            statusCode: .noContent,
            body: Data(),
            requestDate: secondServerRequestTime
        )
        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)
        await self.waitForStoredRefreshTime(75_000)

        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(3)

        expect(self.remoteConfigCalls[0].headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]).to(beNil())
        expect(self.remoteConfigCalls[1].headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]) == "50000"
        expect(self.remoteConfigCalls[2].headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]) == "75000"
    }

    func testErrorResponseDoesNotAddLastRefreshTimeHeader() async {
        self.mockRemoteConfigError(Self.serverError)
        self.mockRemoteConfigFallbackError(Self.serverError)

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)
        await self.waitForRemoteConfigFallbackRequestCount(1)

        self.mockRemoteConfigResponse(statusCode: .noContent, body: Data())
        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)

        expect(self.remoteConfigCalls[0].headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]).to(beNil())
        expect(self.remoteConfigCalls[1].headers[HTTPClient.RequestHeader.lastRefreshTime.rawValue]).to(beNil())
    }

    func testInformationalFailedVerificationDoesNotPersistResponse() async throws {
        let blob = #"{"workflow":"informational"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(ref: ref),
            contentElements: [(blob, .none)]
        )

        self.mockRemoteConfigResponse(body: container, verificationResult: .failed(.unknown))

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        expect(self.diskCache.read()).to(beNil())
        expect(self.blobStore.cachedRefs()).to(beEmpty())
    }

    func testInformationalFailedVerificationKeepsPreviouslyPersistedConfiguration() async throws {
        let cachedRef = RCContainerTestData.blobRef(for: "cached".asData)
        let cachedContainer = try Self.containerData(topics: Self.workflowTopic(ref: cachedRef))
        await self.refresh(with: cachedContainer)

        let rejectedRef = RCContainerTestData.blobRef(for: "rejected".asData)
        let rejectedConfiguration = RemoteConfiguration(
            domain: RemoteConfiguration.defaultDomain,
            manifest: "v1.1710000100.workflows:etag2",
            activeTopics: [RemoteConfigTopic.workflows.wireName],
            topics: .init(entries: [
                RemoteConfigTopic.workflows.wireName: Self.workflowTopic(ref: rejectedRef)
            ])
        )
        let rejectedContainer = RCContainerTestData.container(
            config: try JSONEncoder.default.encode(rejectedConfiguration)
        )
        self.mockRemoteConfigResponse(body: rejectedContainer, verificationResult: .failed(.unknown))

        self.manager.refreshRemoteConfig(fetchContext: .foreground, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(2)
        let topic = await self.manager.committedTopicAfterInFlightRefresh(.workflows)

        expect(topic?["default"]?.blobRef) == cachedRef
        expect(self.diskCache.read()?.manifest) == Self.manifest
        expect(self.diskCache.read()?.topics.entries[RemoteConfigTopic.workflows.wireName]?["default"]?.blobRef)
            == cachedRef
    }

    func testProductEntitlementMappingDecodesFromBackendResponse() async throws {
        let mapping = ProductEntitlementMappingResponse(products: [
            "monthly": .init(identifier: "monthly", entitlements: ["pro"])
        ])
        let blob = try JSONEncoder.default.encode(mapping)
        let ref = RCContainerTestData.blobRef(for: blob)
        let topics = RemoteConfiguration.Topics(entries: [
            RemoteConfigTopic.productEntitlementMapping.wireName: ["default": .init(blobRef: ref)]
        ])
        let container = try Self.containerData(
            topics: topics,
            contentElements: [(blob, .none)]
        )

        await self.refresh(with: container)

        let provider = ProductEntitlementMappingTopicProvider(manager: self.manager)
        let result = await provider.getProductEntitlementMapping()
        let requestedURLs = await self.downloader.requestedURLs()

        expect(result?.response) == mapping
        expect(self.remoteConfigRequestCount) == 1
        expect(requestedURLs).to(beEmpty())
    }

    func testEnforcedVerificationFailureDoesNotPersistResponse() async throws {
        self.mockRemoteConfigError(.signatureVerificationFailed(
            path: HTTPRequest.Path.remoteConfig(domain: RemoteConfiguration.defaultDomain),
            code: .success
        ))

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        expect(self.diskCache.read()).to(beNil())
        expect(self.blobStore.cachedRefs()).to(beEmpty())
    }

    func testFetchedSourcesTopicReplacesEmbeddedAPIDefault() async throws {
        expect(self.sourceProvider.getCurrent(for: .api)?.url) == "https://api.revenuecat.com/"

        let fetchedAPI = RemoteConfigSource(url: "https://api.example.com/", priority: 0, weight: 1)
        let container = try Self.containerData(topics: .init(entries: [
            RemoteConfigTopic.sources.wireName: Self.sourcesTopic(apiSources: [fetchedAPI])
        ]))

        await self.refresh(with: container)

        expect(self.sourceProvider.getCurrent(for: .api)?.url) == fetchedAPI.url
    }

    func testNoSourcesTopicUsesEmbeddedAPIDefaultAndNoBlobDefault() async throws {
        let container = try Self.containerData(topics: Self.workflowTopic(ref: "unused"))

        await self.refresh(with: container)

        expect(self.sourceProvider.getCurrent(for: .api)?.url) == "https://api.revenuecat.com/"
        expect(self.sourceProvider.getCurrent(for: .blob)).to(beNil())
    }

    func testChecksumInvalidInlineBlobIsSkippedWhileValidInlineBlobIsStored() async throws {
        let validBlob = #"{"workflow":"valid"}"#.asData
        let invalidBlob = #"{"workflow":"invalid"}"#.asData
        let checksumMismatchedBlob = #"{"workflow":"tampered"}"#.asData
        let validRef = RCContainerTestData.blobRef(for: validBlob)
        let invalidRef = RCContainerTestData.blobRef(for: invalidBlob)
        let container = RCContainerTestData.container(
            config: try Self.configData(topics: Self.workflowTopic(items: [
                "valid": .init(blobRef: validRef),
                "invalid": .init(blobRef: invalidRef)
            ])),
            contentElements: [validBlob, checksumMismatchedBlob],
            checksumOverride: { index, data in
                return index == 2
                    ? RCContainerTestData.checksum(for: invalidBlob)
                    : RCContainerTestData.checksum(for: data)
            }
        )

        await self.refresh(with: container)

        let validData = await self.manager.blobData(for: .workflows, itemKey: "valid")
        let invalidData = await self.manager.blobData(for: .workflows, itemKey: "invalid")

        expect(validData) == validBlob
        expect(invalidData).to(beNil())
    }

    func testDuplicateBlobRefsAreStoredAndRetainedOnce() async throws {
        let blob = #"{"workflow":"shared"}"#.asData
        let ref = RCContainerTestData.blobRef(for: blob)
        let container = try Self.containerData(
            topics: Self.workflowTopic(items: [
                "first": .init(blobRef: ref),
                "second": .init(blobRef: ref)
            ]),
            contentElements: [(blob, .none)]
        )

        await self.refresh(with: container)

        await self.waitForCachedBlobRefs([ref])
        let firstData = await self.manager.blobData(for: .workflows, itemKey: "first")
        let secondData = await self.manager.blobData(for: .workflows, itemKey: "second")

        expect(firstData) == blob
        expect(secondData) == blob
    }

    func testClientErrorAllowsReadTriggeredNetworkWork() async throws {
        self.mockRemoteConfigError(Self.disablingNetworkError)

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        let topic = await self.manager.topic(.workflows)
        let data = await self.manager.blobData(for: .workflows, itemKey: "default")

        expect(topic).to(beNil())
        expect(data).to(beNil())
        let requestedURLs = await self.downloader.requestedURLs()

        expect(self.remoteConfigRequestCount) == 2
        expect(requestedURLs).to(beEmpty())
    }

    func testUiConfigProviderUsesPartsCommittedByRefreshWhenCachedTopicIsEmpty() async throws {
        let app = #"{"colors": {}, "fonts": {}}"#.asData
        let localizations = #"{"en_US": {"day": "Day"}}"#.asData
        let variableConfig = #"{"variable_compatibility_map": {}, "function_compatibility_map": {}}"#.asData
        let customVariables = #"{}"#.asData
        let blobs = [app, localizations, variableConfig, customVariables]
        let container = try Self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.uiConfig.wireName: [
                    "app": .init(blobRef: RCContainerTestData.blobRef(for: app)),
                    "localizations": .init(blobRef: RCContainerTestData.blobRef(for: localizations)),
                    "variable_config": .init(blobRef: RCContainerTestData.blobRef(for: variableConfig)),
                    "custom_variables": .init(blobRef: RCContainerTestData.blobRef(for: customVariables))
                ]
            ]),
            contentElements: blobs.map { ($0, .none) }
        )
        self.diskCache.write(PersistedRemoteConfiguration(
            manifest: "v1.1710000000.ui_config:etag0",
            activeTopics: [RemoteConfigTopic.uiConfig.wireName],
            topics: .init(entries: [RemoteConfigTopic.uiConfig.wireName: [:]])
        ))
        self.mockRemoteConfigResponse(body: container, delay: .milliseconds(200))
        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        let uiConfig = await UiConfigProvider(manager: self.manager).getUiConfig()

        expect(uiConfig).toNot(beNil())
        expect(self.remoteConfigRequestCount) == 1
        self.logger.verifyMessageWasNotLogged(
            Strings.remoteConfig.mergeItemsBlobDataUnavailableItems(
                topic: .uiConfig,
                itemKeys: ["app", "localizations", "variable_config", "custom_variables"]
            ),
            level: .warn,
            allowNoMessages: true
        )
        self.logger.verifyMessageWasNotLogged(
            Strings.remoteConfig.uiConfigMissingRequiredPart,
            level: .warn,
            allowNoMessages: true
        )
    }

    func testMalformedRawContainerResponseDoesNotPersistConfigOrBlobs() async throws {
        self.mockRemoteConfigResponse(body: #"{"not":"an rc container"}"#.asData)

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)

        expect(self.diskCache.read()).to(beNil())
        expect(self.blobStore.cachedRefs()).to(beEmpty())
    }

}

private extension RemoteConfigIntegrationTests {

    static let manifest = "v1.1710000100.workflows:etag1,sources:etag1"

    static let adRewardsPayload = #"""
    {
      "rewarded-ad-unit": {
        "reward": {
          "type": "virtual_currency",
          "code": "coins",
          "amount": 10
        },
        "more_rewards": [
          {
            "type": "entitlement",
            "identifier": "premium",
            "duration_in_seconds": 1800
          }
        ]
      }
    }
    """#.asData

    static var disablingNetworkError: NetworkError {
        return .errorResponse(
            .init(code: .unknownError, originalCode: BackendErrorCode.unknownError.rawValue),
            .invalidRequest
        )
    }

    static var serverError: NetworkError {
        return .errorResponse(
            .init(code: .unknownError, originalCode: BackendErrorCode.unknownError.rawValue),
            .internalServerError
        )
    }

    func createManager(blobStore: RemoteConfigBlobStoreType) -> RemoteConfigManager {
        return RemoteConfigManager(
            remoteConfigAPI: self.remoteConfigAPI,
            diskCache: self.diskCache,
            blobStore: blobStore,
            blobFetcher: RemoteConfigBlobFetcher(
                blobStore: blobStore,
                sourceProvider: self.sourceProvider,
                downloader: self.downloader
            ),
            currentUserProvider: MockCurrentUserProvider(mockAppUserID: "integration-test-user"),
            dateProvider: self.dateProvider
        )
    }

    func refresh(
        with body: Data,
        verificationResult: SignatureVerificationResult = .verified,
        requestDate: Date? = nil
    ) async {
        self.mockRemoteConfigResponse(
            body: body,
            verificationResult: verificationResult,
            requestDate: requestDate
        )

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)
        await self.waitForPersistedManifest(Self.manifest)
    }

    func refreshFromFallback(
        with body: Data,
        verificationResult: SignatureVerificationResult = .verified
    ) async {
        self.mockRemoteConfigError(.errorResponse(
            .init(code: .unknownError, originalCode: BackendErrorCode.unknownError.rawValue),
            .internalServerError
        ))
        self.mockRemoteConfigFallbackResponse(body: body, verificationResult: verificationResult)

        self.manager.refreshRemoteConfig(fetchContext: .appStart, isAppBackgrounded: false)
        await self.waitForRemoteConfigRequestCount(1)
        await self.waitForRemoteConfigFallbackRequestCount(1)
        await self.waitForPersistedManifest(Self.manifest)
    }

    func mockRemoteConfigResponse(
        statusCode: HTTPStatusCode = .success,
        body: Data,
        verificationResult: SignatureVerificationResult = .verified,
        requestDate: Date? = nil,
        delay: DispatchTimeInterval = .never
    ) {
        let responseHeaders: HTTPResponse.Headers = [
            HTTPClient.ResponseHeader.requestDate.rawValue:
                requestDate?.millisecondsSince1970.description
        ].compactMapValues { $0 }
        self.httpClient.mock(
            requestPath: HTTPRequest.Path.remoteConfig(domain: RemoteConfiguration.defaultDomain),
            response: .init(
                statusCode: statusCode,
                body: body,
                responseHeaders: responseHeaders,
                verificationResult: verificationResult,
                delay: delay
            )
        )
    }

    func mockRemoteConfigFallbackResponse(
        statusCode: HTTPStatusCode = .success,
        body: Data,
        verificationResult: SignatureVerificationResult = .verified
    ) {
        self.httpClient.mock(
            requestPath: HTTPRequest.Path.remoteConfigFallback(domain: RemoteConfiguration.defaultDomain),
            response: .init(statusCode: statusCode, body: body, verificationResult: verificationResult)
        )
    }

    func mockRemoteConfigError(_ error: NetworkError) {
        self.httpClient.mock(
            requestPath: HTTPRequest.Path.remoteConfig(domain: RemoteConfiguration.defaultDomain),
            response: .init(error: error)
        )
    }

    func mockRemoteConfigFallbackError(_ error: NetworkError) {
        self.httpClient.mock(
            requestPath: HTTPRequest.Path.remoteConfigFallback(domain: RemoteConfiguration.defaultDomain),
            response: .init(error: error)
        )
    }

    var remoteConfigRequestCount: Int {
        return self.remoteConfigCalls.count
    }

    var remoteConfigCalls: [MockHTTPClient.Call] {
        let url = HTTPRequest.Path.remoteConfig(domain: RemoteConfiguration.defaultDomain).url(preferIAMPath: false)
        return self.httpClient.calls.filter {
            $0.request.path.url(preferIAMPath: false) == url
        }
    }

    var remoteConfigFallbackRequestCount: Int {
        let fallbackURL = HTTPRequest.Path.remoteConfigFallback(domain: RemoteConfiguration.defaultDomain)
                                                  .url(preferIAMPath: false)
        return self.httpClient.calls.filter {
            $0.request.path.url(preferIAMPath: false) == fallbackURL
        }.count
    }

    static let pollTimeout: NimbleTimeInterval = .seconds(2)
    static let pollInterval: NimbleTimeInterval = .milliseconds(10)

    func waitForRemoteConfigRequestCount(
        _ count: Int,
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        await expect(file: file, line: line, self.remoteConfigRequestCount)
            .toEventually(beGreaterThanOrEqualTo(count), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)
    }

    func waitForRemoteConfigFallbackRequestCount(
        _ count: Int,
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        await expect(file: file, line: line, self.remoteConfigFallbackRequestCount)
            .toEventually(beGreaterThanOrEqualTo(count), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)
    }

    func waitForPersistedManifest(
        _ manifest: String,
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        await expect(file: file, line: line, self.diskCache.read()?.manifest)
            .toEventually(equal(manifest), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)
    }

    func waitForStoredRefreshTime(
        _ milliseconds: UInt64,
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        await expect(file: file, line: line, self.diskCache.read()?.lastRefreshTimeMilliseconds)
            .toEventually(equal(milliseconds), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)
    }

    /// Waits until the blob store reflects the expected refs.
    ///
    /// Inline blobs are written after the manifest within the same persist pass, so a persisted manifest does not
    /// guarantee the blobs are on disk yet. Tests reading the blob store directly should wait on this instead.
    func waitForCachedBlobRefs(
        _ refs: Set<String>,
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        await expect(file: file, line: line, self.blobStore.cachedRefs())
            .toEventually(equal(refs), timeout: Self.pollTimeout, pollInterval: Self.pollInterval)
    }

    static func containerData(
        topics: RemoteConfiguration.ConfigTopic,
        configEncoding: RCContainer.Element.ContentEncoding = .none,
        contentElements: [(Data, RCContainer.Element.ContentEncoding)] = []
    ) throws -> Data {
        return try self.containerData(
            topics: .init(entries: [
                RemoteConfigTopic.workflows.wireName: topics
            ]),
            configEncoding: configEncoding,
            contentElements: contentElements
        )
    }

    static func containerData(
        topics: RemoteConfiguration.Topics,
        configEncoding: RCContainer.Element.ContentEncoding = .none,
        contentElements: [(Data, RCContainer.Element.ContentEncoding)] = []
    ) throws -> Data {
        return try RCContainerTestData.compressedContainer(
            config: self.configData(topics: topics),
            configEncoding: configEncoding,
            contentElements: contentElements.map { ($0.0, $0.1) }
        )
    }

    static func configData(topics: RemoteConfiguration.ConfigTopic) throws -> Data {
        return try self.configData(topics: .init(entries: [
            RemoteConfigTopic.workflows.wireName: topics
        ]))
    }

    static func configData(topics: RemoteConfiguration.Topics) throws -> Data {
        return try JSONEncoder.default.encode(RemoteConfiguration(
            domain: RemoteConfiguration.defaultDomain,
            manifest: Self.manifest,
            activeTopics: Array(topics.entries.keys),
            topics: topics
        ))
    }

    static func topics(
        sources: RemoteConfiguration.ConfigTopic,
        workflows: RemoteConfiguration.ConfigTopic
    ) -> RemoteConfiguration.Topics {
        return .init(entries: [
            RemoteConfigTopic.sources.wireName: sources,
            RemoteConfigTopic.workflows.wireName: workflows
        ])
    }

    static func workflowTopic(ref: String) -> RemoteConfiguration.ConfigTopic {
        return self.workflowTopic(items: [
            "default": .init(blobRef: ref)
        ])
    }

    static func workflowTopic(items: RemoteConfiguration.ConfigTopic) -> RemoteConfiguration.ConfigTopic {
        return items
    }

    static func adRewardsTopic(ref: String) -> RemoteConfiguration.ConfigTopic {
        return [
            "default": .init(blobRef: ref, prefetch: true)
        ]
    }

    static func sourcesTopic(
        apiSources: [RemoteConfigSource] = [],
        blobSources: [RemoteConfigSource] = []
    ) -> RemoteConfiguration.ConfigTopic {
        var topic: RemoteConfiguration.ConfigTopic = [:]
        if !apiSources.isEmpty {
            topic["api"] = .init(content: [
                "sources": .array(apiSources.map { self.sourceObject($0, key: "url") })
            ])
        }
        if !blobSources.isEmpty {
            topic["blob"] = .init(content: [
                "sources": .array(blobSources.map { self.sourceObject($0, key: "url_format") })
            ])
        }

        return topic
    }

    static func sourceObject(
        _ source: RemoteConfigSource,
        key: String
    ) -> AnyDecodable {
        return .object([
            key: .string(source.url),
            "priority": .int(source.priority),
            "weight": .int(source.weight)
        ])
    }

    static func blobSource(
        _ name: String,
        priority: Int = 0
    ) -> RemoteConfigSource {
        return .init(
            url: "https://\(name).example.com/blobs/{blob_ref}",
            priority: priority,
            weight: 1
        )
    }

    static func url(
        _ source: RemoteConfigSource,
        ref: String
    ) -> String {
        return source.url.replacingOccurrences(of: "{blob_ref}", with: ref)
    }

}

private final class FailsFirstWriteBlobStore: RemoteConfigBlobStoreType {

    private let delegate: RemoteConfigBlobStoreType
    private let lock = Lock(.nonRecursive)
    private var remainingWriteFailures = 1
    private var writeCountValue = 0

    var writeCount: Int {
        return self.lock.perform { self.writeCountValue }
    }

    init(delegate: RemoteConfigBlobStoreType) {
        self.delegate = delegate
    }

    func contains(ref: String) -> Bool {
        return self.delegate.contains(ref: ref)
    }

    func read(ref: String) -> Data? {
        return self.delegate.read(ref: ref)
    }

    func write(
        ref: String,
        bytes: UnsafeRawBufferPointer
    ) -> Bool {
        let shouldFail = self.lock.perform {
            self.writeCountValue += 1
            guard self.remainingWriteFailures == 0 else {
                self.remainingWriteFailures -= 1
                return true
            }

            return false
        }
        if shouldFail {
            return false
        }

        return self.delegate.write(ref: ref, bytes: bytes)
    }

    func cachedRefs() -> Set<String> {
        return self.delegate.cachedRefs()
    }

    func retainOnly(_ refs: Set<String>) {
        self.delegate.retainOnly(refs)
    }

    func clear() {
        self.delegate.clear()
    }

}

private actor MockIntegrationBlobDownloader: RemoteConfigBlobDownloaderType {

    private var responses: [String: [Result<Data, Error>]] = [:]
    private var requests: [URL] = []

    func data(from url: URL) async throws -> Data {
        self.requests.append(url)
        let key = url.absoluteString
        guard var queue = self.responses[key],
              !queue.isEmpty else {
            throw RemoteConfigIntegrationTestError()
        }

        let result = queue.removeFirst()
        self.responses[key] = queue
        return try result.get()
    }

    func setResponse(
        _ response: Result<Data, Error>,
        for source: RemoteConfigSource,
        ref: String
    ) {
        self.setResponses([response], for: source, ref: ref)
    }

    func setResponses(
        _ responses: [Result<Data, Error>],
        for source: RemoteConfigSource,
        ref: String
    ) {
        self.responses[RemoteConfigIntegrationTests.url(source, ref: ref)] = responses
    }

    func requestedURLs() -> [URL] {
        return self.requests
    }

    func requestedURLStrings() -> [String] {
        return self.requests.map(\.absoluteString)
    }

}

private struct RemoteConfigIntegrationTestError: Error {}
