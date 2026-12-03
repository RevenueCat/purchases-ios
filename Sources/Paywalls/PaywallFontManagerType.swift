//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallFontFetcherType.swift
//
//  Created by Facundo Menzella on 30/5/25.

import CoreText
import Foundation
#if canImport(UIKit)
import UIKit
#endif

#if canImport(AppKit)
import AppKit
#endif

protocol FontRegistrar {
    func registerFont(at url: URL) throws
}

struct SystemFontRegistry: FontRegistrar {

    func registerFont(at url: URL) throws {
        var errorRef: Unmanaged<CFError>?

        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &errorRef) {
            let error = errorRef?.takeUnretainedValue()
            if Self.isRecoverableRegistrationError(error) {
                // Font is already available to the process; treat as success.
                return
            }

            throw DefaultPaywallFontsManager.FontsManagerError.registrationError(error)
        }
    }

    /// Whether registration failed only because the face is already available to the process.
    static func isRecoverableRegistrationError(_ error: Error?) -> Bool {
        guard let error = error else { return false }

        let nsError = error as NSError
        guard nsError.domain == (kCTFontManagerErrorDomain as String) else { return false }

        switch nsError.code {
        case CTFontManagerError.alreadyRegistered.rawValue:
            // This exact file is already registered.
            return true
        case CTFontManagerError.duplicatedName.rawValue:
            // Another file already provides a face with this name, e.g. one bundled
            // through `UIAppFonts` or downloaded from a different URL.
            return true
        default:
            return false
        }
    }
}

protocol FontsFileManaging {
    func fileExists(atPath path: String) -> Bool
    func createDirectory(at url: URL) throws
    func write(_ data: Data, to url: URL) throws
    func cachesDirectory() throws -> URL
}

struct DefaultFontFileManager: FontsFileManaging {
    private let fileManager = FileManager.default

    func fileExists(atPath path: String) -> Bool {
        fileManager.fileExists(atPath: path)
    }

    func createDirectory(at url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    func cachesDirectory() throws -> URL {
        // swiftlint:disable:next avoid_using_directory_apis_directly
        guard let url = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return url
    }
}

protocol FontDownloadSession {
    /// - Parameter timeout: Seconds to wait for data before failing with `URLError.timedOut`, or `nil` for the
    ///   session's default.
    func data(from url: URL, timeout: TimeInterval?) async throws -> (Data, URLResponse)
}

extension URLSession: FontDownloadSession {

    func data(from url: URL, timeout: TimeInterval?) async throws -> (Data, URLResponse) {
        guard let timeout else { return try await self.data(from: url) }
        return try await self.data(for: URLRequest(url: url, timeoutInterval: timeout))
    }

}

actor DefaultPaywallFontsManager: PaywallFontManagerType {

    enum FontsManagerError: Error {
        case invalidResponse
        case downloadError(HTTPStatusCode)
        case registrationError(Error?)
        case hashValidationError(expected: String, actual: String)
    }

    private let fontsDirectory: URL?
    private let fileManager: FontsFileManaging
    private let session: FontDownloadSession
    private let registrar: FontRegistrar
    private let assetURLResolver: @Sendable (URL) async -> [URL]

    init(
        fileManager: FontsFileManaging = DefaultFontFileManager(),
        session: FontDownloadSession = URLSession.shared,
        registrar: FontRegistrar = SystemFontRegistry(),
        assetURLResolver: @escaping @Sendable (URL) async -> [URL] = { await Purchases.paywallAssetDownloadURLs($0) }
    ) {
        self.fileManager = fileManager
        self.session = session
        self.registrar = registrar
        self.assetURLResolver = assetURLResolver
        do {
            self.fontsDirectory = try DefaultPaywallFontsManager.fontsDirectory(fileManager: fileManager)
        } catch {
            Logger.error(Strings.paywalls.error_creating_fonts_directory(error))
            self.fontsDirectory = nil
        }
    }

    nonisolated func fontIsAlreadyInstalled(fontName: String, fontFamily: String?) -> Bool {
        guard !fontName.isEmpty else { return false }

        if Self.fontFaceExists(named: fontName) {
            return true
        }

        return Self.installedFontNames(inFamily: fontFamily).contains(fontName)
    }

    func installFont(_ font: DownloadableFont) async throws {
        let remoteURL = font.url
        guard let destination = self.fileURLForFontAtRemoteURL(remoteURL) else {
            return
        }

        if !fileManager.fileExists(atPath: destination.path) {
            Logger.verbose(Strings.paywalls.triggering_font_download(fontURL: remoteURL))
            let data = try await self.downloadFont(font)
            try fileManager.write(data, to: destination)
            Logger.debug(Strings.paywalls.font_downloaded_sucessfully(name: font.name, fontURL: remoteURL))
        }

        try registrar.registerFont(at: destination)
    }

    // MARK: - Private

    private func downloadFont(_ font: DownloadableFont) async throws -> Data {
        let candidates = await self.assetURLResolver(font.url)
        return try await PaywallAssetFailover.performWithFailover(
            original: font.url,
            candidates: candidates,
            attempt: { [self] url, timeout in try await self.downloadFont(font, from: url, timeout: timeout) }
        )
    }

    private func downloadFont(_ font: DownloadableFont, from url: URL, timeout: TimeInterval?) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await self.session.data(from: url, timeout: timeout)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else {
            throw FontsManagerError.invalidResponse
        }
        let status = HTTPStatusCode(rawValue: response.statusCode)
        guard status.isSuccessfulResponse else { throw FontsManagerError.downloadError(status) }
        guard data.md5String == font.hash else {
            throw FontsManagerError.hashValidationError(expected: font.hash, actual: data.md5String)
        }
        return data
    }

    /// Whether a font face with this name is already available to the process.
    private static func fontFaceExists(named fontName: String) -> Bool {
        #if canImport(UIKit)
        guard let font = UIFont(name: fontName, size: 1) else { return false }
        // `UIFont(name:)` also resolves family names, so confirm we matched the requested face.
        return fontName.caseInsensitiveCompare(font.fontName) == .orderedSame
            || fontName.caseInsensitiveCompare(font.familyName) == .orderedSame
        #elseif canImport(AppKit)
        guard let font = NSFont(name: fontName, size: 1) else { return false }
        if fontName.caseInsensitiveCompare(font.fontName) == .orderedSame { return true }
        guard let familyName = font.familyName else { return false }
        return fontName.caseInsensitiveCompare(familyName) == .orderedSame
        #else
        return false
        #endif
    }

    /// Names of the installed faces in `fontFamily`, or of every installed face when the
    /// family is unknown to the system.
    private static func installedFontNames(inFamily fontFamily: String?) -> [String] {
        #if canImport(UIKit)
        if let fontFamily = fontFamily {
            let namesInFamily = UIFont.fontNames(forFamilyName: fontFamily)
            if !namesInFamily.isEmpty { return namesInFamily }
        }
        return UIFont.familyNames.flatMap { UIFont.fontNames(forFamilyName: $0) }
        #elseif canImport(AppKit)
        return NSFontManager.shared.availableFonts
        #else
        return []
        #endif
    }

    private static func fontsDirectory(fileManager: FontsFileManaging) throws -> URL {
        let fontsDirectory = try fileManager
            .cachesDirectory()
            .appendingPathComponent("RevenueCatFonts", isDirectory: true)
        try fileManager.createDirectory(at: fontsDirectory)
        return fontsDirectory
    }

    private func fileURLForFontAtRemoteURL(_ remoteURL: URL) -> URL? {
        guard let fontsDirectory = self.fontsDirectory else {
            return nil
        }
        let fileName = Data(remoteURL.absoluteString.utf8).md5String + "." + remoteURL.pathExtension
        return fontsDirectory.appendingPathComponent(fileName, isDirectory: false)
    }

}

extension DefaultPaywallFontsManager.FontsManagerError: CustomStringConvertible {

    var description: String {
        switch self {
        case .invalidResponse:
            return "Font download failed with an invalid response"
        case .downloadError(let statusCode):
            return "Font download failed with status code: \(statusCode.rawValue)"
        case let .registrationError(error):
            return "Font registration error: \(error?.localizedDescription ?? "Unknown error")"
        case let .hashValidationError(expected, actual):
            return "Downloaded font file is corrupt. Hash mismatch. Expected: \(expected), Actual: \(actual)"
        }
    }
}
