//
//  FileImageLoader.swift
//
//
//  Created by RevenueCat on 11/4/25.
//

import Foundation
@_spi(Internal) import RevenueCat

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

import SwiftUI

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
final class FileImageLoader: ObservableObject {

    let fileRepository: FileRepository
    @MainActor private(set) var url: URL?
    private let cachedAlternativeURL: URL?

    @MainActor
    init(fileRepository: FileRepository, url: URL?, cachedAlternativeURL: URL? = nil) {
        self.cachedAlternativeURL = cachedAlternativeURL
        self.fileRepository = fileRepository
        self.url = url
        self.loadFromCache(url: url)
    }

    typealias Value = (image: Image, size: CGSize)

    @MainActor
    private func loadFromCache(url: URL?) {
        guard let url = url else {
            return
        }

        // Check memory for both before disk: cache warming skips the WebP when the legacy HEIC is cached,
        // so looking for it on disk first would miss every time.
        let alternative = self.cachedAlternativeURL
        let result = DecodedImageCache.shared.cachedImageAndSize(for: url)
            ?? alternative.flatMap(DecodedImageCache.shared.cachedImageAndSize(for:))
            ?? self.diskCachedImage(for: url)
            ?? alternative.flatMap(self.diskCachedImage(for:))
        self.wasLoadedFromCache = result != nil
        self.result = result
    }

    private func diskCachedImage(for url: URL) -> Value? {
        let result = self.fileRepository.getCachedFileURL(for: url, withChecksum: nil)?.asImageAndSize
        if let result {
            DecodedImageCache.shared.cacheImageAndSize(result, for: url)
        }
        return result
    }

    @Published @MainActor
    private(set) var result: Value?

    @MainActor
    private(set) var wasLoadedFromCache: Bool = false

    @MainActor
    func updateURL(_ url: URL?) {
        guard url != self.url else {
            return
        }

        // Reset cached state when the URL changes so callers don't need to recreate the loader.
        self.url = url
        self.wasLoadedFromCache = false
        self.result = nil
        self.loadFromCache(url: url)
    }

    @MainActor
    func load() async {
        guard self.result == nil, let url = self.url else { return }

        do {
            let image = try await self.loadImage(for: url)
            guard !Task.isCancelled, self.url == url else { return }

            self.result = image
        } catch {
            Logger.warning(Strings.image_failed_to_load(url, error))
        }
    }

    private func loadImage(for url: URL) async throws -> Value? {
        let file = try await self.fileRepository.generateOrGetCachedFileURL(for: url, withChecksum: nil)
        guard !Task.isCancelled else { return nil }
        let image = file.asImageAndSize
        if let image {
            DecodedImageCache.shared.cacheImageAndSize(image, for: url)
        }
        return image
    }

}

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
extension URL {

    var asImageAndSize: (Image, CGSize)? {
        return DecodedImageCache.shared.imageAndSize(for: self)
    }

}

/// Process-wide cache of decoded images keyed by local file and remote URLs.
///
/// Avoids repeated `UIImage(contentsOfFile:)` / `NSImage(contentsOfFile:)` calls
/// when the same URL is loaded many times (e.g. SwiftUI re-initialising a view's
/// `StateObject`). `NSCache` evicts entries automatically on memory pressure.
@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
final class DecodedImageCache {

    static let shared = DecodedImageCache()

    private let cache = NSCache<NSURL, Entry>()

    private init() {}

    func cachedImageAndSize(for url: URL) -> (Image, CGSize)? {
        if let hit = self.cache.object(forKey: url as NSURL) {
            return (hit.image, hit.size)
        }

        return nil
    }

    func cacheImageAndSize(_ imageAndSize: (Image, CGSize), for url: URL) {
        self.cache.setObject(Entry(image: imageAndSize.0, size: imageAndSize.1), forKey: url as NSURL)
    }

    func imageAndSize(for url: URL) -> (Image, CGSize)? {
        if let hit = self.cachedImageAndSize(for: url) {
            return hit
        }

        guard let decoded = Self.decode(url: url) else {
            return nil
        }

        self.cacheImageAndSize(decoded, for: url)

        return decoded
    }

    private static func decode(url: URL) -> (Image, CGSize)? {
        #if os(macOS)
        if let image = NSImage(contentsOfFile: url.path) {
            return (Image(nsImage: image), image.size)
        } else {
            return nil
        }
        #else
        if let image = UIImage(contentsOfFile: url.path) {
            return (Image(uiImage: image), image.size)
        } else {
            return nil
        }
        #endif
    }

    private final class Entry {
        let image: Image
        let size: CGSize

        init(image: Image, size: CGSize) {
            self.image = image
            self.size = size
        }
    }

}
