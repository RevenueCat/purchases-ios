//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  FileRepository.swift
//
//  Created by Jacob Zivan Rakidzich on 8/13/25.

import Foundation

/// A file repository
@available(iOS 15.0, macOS 12.0, tvOS 15.0, visionOS 1.0, watchOS 8.0, *)
@_spi(Internal) public final class FileRepository: FileRepositoryType, @unchecked Sendable {
    /// A shared file repository
    @_spi(Internal) public static let shared = FileRepository()

    private static let defaultBasePath = "RevenueCat"

    let networkService: SimpleNetworkServiceType

    private let store = KeyedDeferredValueStore<JobKey, OutputURL>()
    private let streamingURLStore = KeyedDeferredValueStore<InputURL, URL>()
    private let fileManager: LargeItemCacheType
    private let cacheURL: URL?
    private let assetURLResolver: @Sendable (URL) async -> [URL]

    /// Create a file repository
    /// - Parameters:
    ///   - networkService: A service capable of fetching data from a URL
    ///   - fileManager: A service capable of storing data and returning the URL where that stored data exists
    init(
        networkService: SimpleNetworkServiceType = URLSession.shared,
        fileManager: LargeItemCacheType = FileManager.default,
        basePath: String = FileRepository.defaultBasePath,
        assetURLResolver: @escaping @Sendable (URL) async -> [URL] = { await Purchases.paywallAssetDownloadURLs($0) }
    ) {
        self.networkService = networkService
        self.fileManager = fileManager
        self.assetURLResolver = assetURLResolver

        self.cacheURL = fileManager.createCacheDirectoryIfNeeded(
            basePath: basePath,
            /*
             In order to use the app specific directory structure the existing
             cached files will have to be moved first.
             Until that happens we'll keep using the existing 'RevenueCat' directory
            */
            inAppSpecificDirectory: false
        )
    }

    /// Create a file repository
    @_spi(Internal) public convenience init() {
        self.init(
            networkService: URLSession.shared,
            fileManager: FileManager.default
        )
    }

    /// Prefetch files at the given urls
    /// - Parameter urls: An array of URL to fetch data from
    @_spi(Internal) public func prefetch(urls: [InputURL]) {
        for url in urls {
            _ = Task { [weak self] in
                try await self?.generateOrGetCachedFileURL(for: url, withChecksum: nil)
            }
        }
    }

    /// Create and/or get the cached file url
    /// - Parameters:
    ///   - url: The url for the remote data to cache into a file
    @_spi(Internal) public func generateOrGetCachedFileURL(
        for url: InputURL,
        withChecksum checksum: Checksum?
    ) async throws -> OutputURL {
        return try await store.getOrPut(
            Task { [weak self] in
                guard let self,
                      let cachedUrl = self.generateLocalFilesystemURL(
                        forRemoteURL: url,
                        withChecksum: checksum
                      )
                else {
                    Logger.error(Strings.fileRepository.failedToCreateCacheDirectory(url))
                    throw Error.failedToCreateCacheDirectory(url.absoluteString)
                }

                if self.fileManager.cachedContentExists(at: cachedUrl) {
                    return cachedUrl
                }

                try await self.downloadFile(from: url, to: cachedUrl, withChecksum: checksum)
                return cachedUrl
            },
            forKey: JobKey(url, checksum)
        ).value
    }

    /// Returns the URL to stream `url` from: the first configured CDN that answers, checked without
    /// downloading the file. Returns `url` without any request when no other CDN is configured for it.
    @_spi(Internal) public func streamingURL(for url: InputURL) async -> URL {
        let candidates = await self.assetURLResolver(url)
        guard candidates.count > 1 else { return candidates.first ?? url }
        // Shared per video, so several views of it, or a view appearing again, don't each check every CDN.
        // Only a CDN that answered is remembered: when the checks throw, the store forgets them and the last
        // CDN is streamed without a check this time, since there's nothing left to fall back to.
        return (try? await self.streamingURLStore.getOrPut(
            Task { [self] in try await self.firstAvailableSource(candidates) },
            forKey: url
        ).value) ?? candidates[candidates.count - 1]
    }

    /// The first of `candidates`, except the last, that answers a one-byte request. Throws when none answers,
    /// maybe because the device is offline, or when a check is cancelled, so neither result is remembered.
    private func firstAvailableSource(_ candidates: [URL]) async throws -> URL {
        for (candidate, next) in zip(candidates, candidates.dropFirst()) {
            do {
                try await self.networkService.checkAvailability(of: candidate,
                                                                timeout: Self.streamingCheckTimeout)
                return candidate
            } catch {
                if PaywallAssetFailover.isCancellation(error) { throw error }
                Logger.warn(Strings.paywalls.video_source_unavailable(url: candidate, nextURL: next, error))
            }
        }
        throw URLError(.cannotConnectToHost)
    }

    static let streamingCheckTimeout: TimeInterval = 3

    /// Get the cached file url (if it exists)
    /// - Parameters:
    ///   - url: The url for the remote data to cache into a file
    @_spi(Internal) public func getCachedFileURL(for url: InputURL, withChecksum checksum: Checksum?) -> OutputURL? {
        let cachedUrl = self.generateLocalFilesystemURL(forRemoteURL: url, withChecksum: checksum)

        if let cachedUrl, self.fileManager.cachedContentExists(at: cachedUrl) {
            return cachedUrl
        }

        return nil
    }

    private func downloadFile(from url: URL, to cachedURL: URL, withChecksum checksum: Checksum?) async throws {
        let candidates = await self.assetURLResolver(url)
        do {
            try await PaywallAssetFailover.performWithFailover(
                original: url,
                candidates: candidates,
                isRetryable: { error in
                    // A local write failure will not be repaired by downloading from another CDN.
                    if case Error.failedToSaveCachedFile = error { return false }
                    return true
                },
                attempt: { [self] downloadURL, timeout in
                    try Task.checkCancellation()
                    let downloadedFileURL = try await self.downloadFile(from: downloadURL, timeout: timeout)
                    try self.saveCachedFile(downloadedFileURL, to: cachedURL, withChecksum: checksum)
                }
            )
        } catch Error.failedToFetchFileFromRemoteSource(let message) {
            // Logged here rather than per attempt, so a failure that a fallback CDN recovers stays a warning.
            Logger.error(message)
            throw Error.failedToFetchFileFromRemoteSource(message)
        }
    }

    private func downloadFile(from url: URL, timeout: TimeInterval?) async throws -> URL {
        do {
            return try await self.networkService.downloadFile(from: url, timeout: timeout)
        } catch {
            if PaywallAssetFailover.isCancellation(error) { throw error }
            let message = Strings.fileRepository.failedToFetchFileFromRemoteSource(url, error)
            throw Error.failedToFetchFileFromRemoteSource(message.description)
        }
    }

    private func saveCachedFile(
        _ downloadedFileURL: URL,
        to cachedURL: URL,
        withChecksum checksum: Checksum?
    ) throws {
        do {
            // This transfers ownership of the downloaded temporary file to the cache.
            try fileManager.saveDownloadedFile(
                fromTemporaryURL: downloadedFileURL,
                to: cachedURL,
                checksum: checksum
            )
        } catch is Checksum.ChecksumValidationFailure {
            throw Error.checksumMismatch
        } catch {
            if PaywallAssetFailover.isCancellation(error) { throw error }
            let message = Strings.fileRepository.failedToSaveCachedFile(cachedURL, error)
            Logger.error(message)
            throw Error.failedToSaveCachedFile(message.description)
        }
    }

    func generateLocalFilesystemURL(forRemoteURL url: URL, withChecksum checksum: Checksum?) -> URL? {
        let path = checksum?.value ?? url.absoluteString.asData.md5String
        return cacheURL?
            .appendingPathComponent(path + url.lastPathComponent)
    }
}

/// A file cache
@_spi(Internal) public protocol FileRepositoryType: Sendable {

    /// Prefetch files at the given urls
    /// - Parameter urls: An array of URL to fetch data from
    func prefetch(urls: [InputURL])

    /// Create and/or get the cached file url
    /// - Parameters:
    ///   - url: The url for the remote data to cache into a file
    ///   - checksum: A checksum of the remote file if there is any
    func generateOrGetCachedFileURL(
        for url: InputURL,
        withChecksum checksum: Checksum?
    ) async throws -> OutputURL
}

/// The input URL is the URL that the repository will read remote data from
@_spi(Internal) public typealias InputURL = URL

/// The output URL is the local file's URL where the data can be found after caching is complete
@_spi(Internal) public typealias OutputURL = URL

@available(iOS 15.0, macOS 12.0, tvOS 15.0, visionOS 1.0, watchOS 8.0, *)
extension FileRepository {

    /// File repository error cases
    @_spi(Internal) public enum Error: Swift.Error {
        /// Used when creating the folder on disk fails
        case failedToCreateCacheDirectory(String)

        /// Used when saving the file on disk fails
        case failedToSaveCachedFile(String)

        /// Used when fetching the data fails
        case failedToFetchFileFromRemoteSource(String)

        /// Used when the downloaded file's checksum does not match the expected value
        case checksumMismatch
    }
}

private struct JobKey: Hashable {
    let url: InputURL
    let checksum: Checksum?

    init(_ url: InputURL, _ checksum: Checksum?) {
        self.url = url
        self.checksum = checksum
    }
}
