//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallAssetFailover.swift

import Foundation

/// Downloads a paywall asset from ordered CDN URLs, moving to the next URL when one fails.
enum PaywallAssetFailover {

    /// Request timeout for each attempt except the last, so an unresponsive CDN can't hold up the
    /// fallbacks for the full `URLSession` request timeout. `URLSession` restarts it whenever data
    /// arrives, so it only cuts off a CDN that stops sending, not a slow but healthy download.
    static let fallbackAttemptTimeout: TimeInterval = 10

    /// Runs `attempt` against each candidate URL in order and returns the first success.
    ///
    /// Every attempt except the last receives `attemptTimeout` to use as its request timeout; the last
    /// receives `nil` and uses the session's default. Cancellation and errors for which `isRetryable`
    /// returns `false` are thrown immediately. Other failures move on to the next URL; the last URL's
    /// error is thrown if every attempt fails.
    static func performWithFailover<Value: Sendable>(
        original: URL,
        candidates: [URL],
        attemptTimeout: TimeInterval = Self.fallbackAttemptTimeout,
        isRetryable: (Swift.Error) -> Bool = { _ in true },
        attempt: @Sendable (_ url: URL, _ timeout: TimeInterval?) async throws -> Value
    ) async throws -> Value {
        // Injected resolvers aren't bound by `PaywallAssetURLResolver`'s non-empty guarantee.
        let urls = candidates.isEmpty ? [original] : candidates

        for (url, nextURL) in zip(urls, urls.dropFirst()) {
            do {
                return try await attempt(url, attemptTimeout)
            } catch {
                if Self.isCancellation(error) || !isRetryable(error) { throw error }
                Logger.warn(Strings.paywalls.asset_download_retrying_next_source(
                    failedURL: url,
                    nextURL: nextURL,
                    error
                ))
            }
        }

        return try await attempt(urls[urls.count - 1], nil)
    }

    static func isCancellation(_ error: Swift.Error) -> Bool {
        return Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

}
