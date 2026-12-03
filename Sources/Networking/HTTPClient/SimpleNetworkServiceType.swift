//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  SimpleNetworkServiceType.swift
//
//  Created by Jacob Zivan Rakidzich on 8/12/25.

import Foundation

/// A protocol representing a simple network service
@available(iOS 15.0, macOS 12.0, tvOS 15.0, visionOS 1.0, watchOS 8.0, *)
protocol SimpleNetworkServiceType {

    /// Downloads a file from the network to a temporary location.
    /// - Parameters:
    ///   - url: The URL to fetch data from
    ///   - timeout: Seconds to wait for data before failing with `URLError.timedOut`, or `nil` for the
    ///     session's default. The wait restarts whenever data arrives, so a slow download isn't cut off.
    /// - Returns: A temporary local file URL that the caller is responsible for consuming or removing.
    /// - Throws: `URLError.badServerResponse` when an HTTP response is outside the 2xx range.
    func downloadFile(from url: URL, timeout: TimeInterval?) async throws -> URL

    /// Checks that `url` can be served by requesting its first byte, without downloading the file.
    /// - Parameters:
    ///   - url: The URL to check
    ///   - timeout: Seconds to wait for a response, or `nil` for the session's default.
    /// - Throws: `URLError.badServerResponse` when an HTTP response is outside the 2xx range.
    func checkAvailability(of url: URL, timeout: TimeInterval?) async throws
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, visionOS 1.0, watchOS 8.0, *)
extension URLSession: SimpleNetworkServiceType {

    /// Downloads a file to a temporary location without loading the complete response into memory.
    func downloadFile(from url: URL, timeout: TimeInterval? = nil) async throws -> URL {
        guard let timeout else {
            let (temporaryURL, response) = try await self.download(from: url)
            return try validatedDownloadedFileURL(temporaryURL, response: response)
        }
        let (temporaryURL, response) = try await self.download(for: URLRequest(url: url, timeoutInterval: timeout))
        return try validatedDownloadedFileURL(temporaryURL, response: response)
    }

    func checkAvailability(of url: URL, timeout: TimeInterval?) async throws {
        var request = URLRequest(url: url)
        if let timeout {
            request.timeoutInterval = timeout
        }
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        // Returns once headers arrive; cancelling the body keeps a server that ignores `Range`
        // from sending the whole file.
        let (bytes, response) = try await self.bytes(for: request)
        bytes.task.cancel()
        // 206 is the requested byte, 200 a server that ignores `Range`. Other 2xx codes like 204 mean no file.
        if let httpURLResponse = response as? HTTPURLResponse,
           ![200, 206].contains(httpURLResponse.statusCode) {
            throw URLError(.badServerResponse)
        }
    }
}

/// Validates the response associated with a downloaded temporary file.
///
/// Non-HTTP responses pass through unchanged. For an unsuccessful HTTP response, or a `206` partial
/// response, this function removes the temporary file before throwing `URLError.badServerResponse`.
///
/// - Parameters:
///   - temporaryURL: The location of the downloaded temporary file.
///   - response: The response associated with the download.
///   - fileManager: The file manager used to remove rejected downloads.
/// - Returns: `temporaryURL` when the response is valid.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, visionOS 1.0, watchOS 8.0, *)
func validatedDownloadedFileURL(
    _ temporaryURL: URL,
    response: URLResponse,
    fileManager: FileManager = .default
) throws -> URL {
    // Downloads never ask for a byte range, so a `206` is only part of the file, such as the one byte a
    // CDN check fetched for the same URL.
    if let httpURLResponse = response as? HTTPURLResponse,
       !(200..<300).contains(httpURLResponse.statusCode) || httpURLResponse.statusCode == 206 {
        try? fileManager.removeItem(at: temporaryURL)
        throw URLError(.badServerResponse)
    }

    return temporaryURL
}
