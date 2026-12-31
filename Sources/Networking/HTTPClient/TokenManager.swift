//
//  TokenManager.swift
//  RevenueCat
//
//  Created by Dave DeLong on 7/13/26.
//

import Foundation

class TokenManager {

    private struct CurrentTokenRefreshState {
        let request: HTTPRequest
        // the refreshed tokens belong to this user, even if the current user changes mid-refresh
        let appUserID: String
        var completions: [(Bool) -> Void]
    }

    let enabled: Bool
    private let tokenStorage: TokenStorage
    private let dpop: (any DPoPStrategy)?
    private let dateProvider: DateProvider

    weak var currentUserProvider: CurrentAppUserIDProvider?

    private var currentUser: String? { currentUserProvider?.currentAppUserID }

    private let currentRefreshState: Atomic<CurrentTokenRefreshState?> = Atomic(nil)

    init(enabled: Bool, storage: any SecureItemStorage, dateProvider: DateProvider = DateProvider()) {
        self.enabled = enabled
        self.tokenStorage = TokenStorage(storage: storage)
        self.dateProvider = dateProvider
        // DPoP binds IAM tokens to this install's key, so it's only needed when IAM is enabled
        self.dpop = enabled ? Self.makeDPoPStrategy(storage: storage) : nil
    }

    private static func makeDPoPStrategy(storage: any SecureItemStorage) -> any DPoPStrategy {
        let keychainStrategy = KeychainDPoPStrategy(storage: storage)
        guard SecureEnclaveDPoPStrategy.isAvailable else { return keychainStrategy }

        return SecureEnclaveDPoPStrategy(storage: storage, fallback: keychainStrategy)
    }

    var reportTokenUpdate: ((Result<String?, PublicError>) -> Void)?

    /// Told when `saveTokens` or `deleteTokens` couldn't save the change. Unlike `reportTokenUpdate`'s failures, it
    /// can happen during a login or logout the app started, whose completion doesn't hear about it.
    var reportTokenSaveFailure: ((PublicError) -> Void)?

    var hasCurrentAccessToken: Bool { currentAccessToken != nil }

    var currentIdentitySources: [IdentitySource]? {
        guard let currentIDToken else { return nil }
        guard let jwt = try? JWT(from: currentIDToken) else { return nil }
        return jwt.amr?.compactMap { IdentitySource.source(with: $0) }
    }

    var isCurrentIdentityAnonymous: Bool {
        // returns true iff all (1+) the identity sources are "anonymous"
        guard let sources = currentIdentitySources else { return false }
        if sources.isEmpty { return false }
        return sources.allSatisfy { $0 == .anonymous }
    }

    var currentIdentitySource: IdentitySource? {
        currentIdentitySources?.last
    }

    var currentRefreshToken: String? {
        get { currentTokens?.refreshToken }
        set { updateCurrentTokens { $0.refreshToken = newValue } }
    }

    var currentAccessToken: String? {
        get { currentTokens?.accessToken }
        set { updateCurrentTokens { $0.accessToken = newValue } }
    }

    var currentIDToken: String? {
        get { currentTokens?.idToken }
        set { updateCurrentTokens { $0.idToken = newValue } }
    }

    private var currentTokens: StoredTokens? {
        guard enabled, let user = currentUser else { return nil }
        return tokenStorage.tokens(for: user)
    }

    private func updateCurrentTokens(_ update: (inout StoredTokens) -> Void) {
        guard enabled, let user = currentUser else { return }
        do {
            try tokenStorage.updateTokens(for: user, update)
        } catch {
            Logger.error(Strings.authentication.failedToSaveTokens(error))
        }
    }

    /// The ID token to send as `link_to_id` when logging in.
    ///
    /// An ID token bound to a DPoP key this device no longer has is skipped: the backend refuses to link it,
    /// which would fail the login.
    func idToken(for user: String) -> String? {
        guard let idToken = tokenStorage.tokens(for: user)?.idToken else { return nil }

        if (try? self.isBoundToAnotherKey(idToken)) == true {
            Logger.warn(Strings.authentication.dpopIDTokenBoundToAnotherKey)
            return nil
        }
        return idToken
    }

    func refreshToken(for user: String) -> String? {
        tokenStorage.tokens(for: user)?.refreshToken
    }

    /// Saves the tokens and reports the update. A failure to save them is reported instead.
    func saveTokens(refreshToken: String?, accessToken: String, idToken: String?, for userID: String) {
        do {
            try storeTokens(refreshToken: refreshToken, accessToken: accessToken, idToken: idToken, for: userID)
            reportTokenUpdate?(.success(accessToken))
        } catch {
            reportTokenSaveFailure?(self.tokenWriteFailure(error))
        }
    }

    /// - Throws: if the tokens couldn't be saved.
    private func storeTokens(refreshToken: String?,
                             accessToken: String,
                             idToken: String?,
                             for userID: String) throws {
        let tokens = StoredTokens(refreshToken: refreshToken, accessToken: accessToken, idToken: idToken)
        try tokenStorage.replaceTokens(tokens, for: userID)
    }

    /// Deletes the tokens and reports the update. A failure to delete them is reported instead.
    func deleteTokens(for userID: String) {
        do {
            try tokenStorage.replaceTokens(StoredTokens(), for: userID)
            reportTokenUpdate?(.success(nil))
        } catch {
            reportTokenSaveFailure?(self.tokenWriteFailure(error))
        }
    }

    /// Logs a failure to save or delete tokens, and returns the error to report for it.
    private func tokenWriteFailure(_ error: Error) -> PublicError {
        Logger.error(Strings.authentication.failedToSaveTokens(error))
        return ErrorUtils.unknownError(message: "Failed to save the IAM tokens.", error: error).asPublicError
    }

    /// - Parameters:
    ///   - request: The request being sent.
    ///   - url: The exact URL the request is sent to. DPoP proofs are bound to it.
    /// - Throws: if a DPoP proof is needed but can't be created. The request would be rejected without one.
    func authorizationHeaders(for request: HTTPClient.Request, url: URL) throws -> [String: String] {
        guard enabled else { return [:] }

        // /auth/* paths want the API key, but carry a DPoP proof so the tokens they issue are bound to our key.
        // without a proof, the backend would issue unbound tokens, and this install would never be bound again.
        if request.httpRequest.path.isIAMPath {
            return try self.dpopHeaders(for: request, url: url, accessToken: nil)
        }

        // read the user once, so the tokens of a user who logs in meanwhile are never used or discarded
        guard let currentUser else { return [:] }
        return try self.authorizationHeaders(for: request, url: url, user: currentUser)
    }

    private func authorizationHeaders(for request: HTTPClient.Request,
                                      url: URL,
                                      user: String) throws -> [String: String] {
        guard let accessToken = tokenStorage.tokens(for: user)?.accessToken else { return [:] }

        // only a bound token needs a proof, and it must use the `DPoP` scheme rather than `Bearer`
        guard (try? JWT(from: accessToken))?.dpopKeyThumbprint != nil else {
            return [
                HTTPClient.RequestHeader.authorization.rawValue: "Bearer \(accessToken)"
            ]
        }

        // tokens bound to a different key (e.g. one that couldn't be restored and was replaced) can never be used
        if try self.isBoundToAnotherKey(accessToken) {
            try self.discardTokensBoundToAnotherKey(accessToken, for: user)
            // a login or refresh replaced the token while its key was being checked
            return try self.authorizationHeaders(for: request, url: url, user: user)
        }

        var headers = try self.dpopHeaders(for: request, url: url, accessToken: accessToken)
        headers[HTTPClient.RequestHeader.authorization.rawValue] = "DPoP \(accessToken)"
        return headers
    }

    /// Whether `token` is bound (by its `cnf.jkt` claim) to a DPoP key other than this device's.
    private func isBoundToAnotherKey(_ token: String) throws -> Bool {
        guard let dpop,
              let boundKeyThumbprint = (try? JWT(from: token))?.dpopKeyThumbprint else {
            return false
        }
        return try dpop.keyThumbprint() != boundKeyThumbprint
    }

    /// Deletes `user`'s tokens and tells the app to authenticate again, unless `accessToken` has been replaced.
    ///
    /// - Throws: unless `accessToken` has been replaced. If another request already deleted the tokens, that request
    ///   told the app.
    private func discardTokensBoundToAnotherKey(_ accessToken: String, for user: String) throws {
        var storedAccessToken: String? = accessToken
        do {
            try tokenStorage.updateTokens(for: user) { tokens in
                storedAccessToken = tokens.accessToken
                if tokens.accessToken == accessToken { tokens = StoredTokens() }
            }
        } catch {
            // the app is told to authenticate again below, which replaces these tokens anyway
            Logger.error(Strings.authentication.failedToSaveTokens(error))
        }

        if let storedAccessToken, storedAccessToken != accessToken { return }

        let error = ErrorUtils.unknownError(
            message: "The stored IAM tokens are bound to a DPoP key this device no longer has. Log in again."
        ).asPublicError
        // a user who has since logged in doesn't need to authenticate again
        if storedAccessToken != nil, user == self.currentUser {
            Logger.error(Strings.authentication.dpopTokensBoundToAnotherKey)
            reportTokenUpdate?(.failure(error))
        }
        throw error
    }

    private func dpopHeaders(for request: HTTPClient.Request,
                             url: URL,
                             accessToken: String?) throws -> [String: String] {
        guard let dpop else { return [:] }

        let proof = try dpop.proof(httpMethod: request.method.httpMethod,
                                   url: url,
                                   accessToken: accessToken,
                                   issuedAt: Date())
        return [HTTPClient.RequestHeader.dpop.rawValue: proof]
    }

    // MARK: - Refreshing Tokens

    enum TokenRefreshAction {
        case noAction
        case refresh(HTTPRequest)
        case waitingForOtherRequest
    }

    func tokenRefreshRequest(for initialRequest: HTTPClient.Request,
                             response: HTTPURLResponse?,
                             duplicateRequestHandler: @escaping (Bool) -> Void)
    -> TokenRefreshAction {

        guard self.enabled else { return .noAction }

        // IAM requests do not trigger a token refresh
        if initialRequest.httpRequest.path.isIAMPath { return .noAction }

        // retried requests do not trigger a token refresh
        // this is based on the assumption that the request was retried because it previously failed
        // this check prevents us from getting caught in infinite re-auth loops
        guard initialRequest.retried == false else { return .noAction }

        // only "401 Unauthorized" responses will trigger a refresh
        guard let response else { return .noAction }
        guard response.httpStatusCode == .unauthorized else { return .noAction }

        // we can only refresh if we have a refresh token.
        // read the user once so the token and the user recorded below can't disagree
        guard let user = currentUser, let refreshToken = self.refreshToken(for: user) else {
            return .noAction
        }

        // the request that starts the refresh hears about its outcome from the refresh request itself
        return self.startOrJoinRefresh(for: user, refreshToken: refreshToken,
                                       completion: duplicateRequestHandler, notifiesInitiator: false)
    }

    /// Joins the refresh that is in flight, or registers a new one if there is none.
    ///
    /// - Parameter notifiesInitiator: whether `completion` is also invoked when this call is
    ///   the one that starts the refresh, and not only when it joins an existing one.
    private func startOrJoinRefresh(for user: String,
                                    refreshToken: String,
                                    completion: @escaping (Bool) -> Void,
                                    notifiesInitiator: Bool) -> TokenRefreshAction {
        return self.currentRefreshState.modify {
            if $0 != nil {
                $0?.completions.append(completion)
                return .waitingForOtherRequest
            } else {
                let body = TokenRefreshOperation.Body(refreshToken: refreshToken)
                let request = HTTPRequest(method: .post(body), path: .tokenRefresh, isRetryable: false)
                $0 = .init(request: request, appUserID: user, completions: notifiesInitiator ? [completion] : [])
                return .refresh(request)
            }
        }
    }

    func handleTokenRefreshResponse(_ result: VerifiedHTTPResponse<TokenResponse>.Result) -> Bool {
        guard self.enabled else { return false }

        let state = self.currentRefreshState.modify { state in
            defer { state = nil }
            return state
        }

        // with no refresh in flight there's no recorded user, so fall back to the current one
        let refreshUser = state?.appUserID ?? self.currentUser
        let isForCurrentUser = refreshUser == self.currentUser

        // make sure this response is a successful one
        let didHandle: Bool
        let reportedResult: Result<String?, PublicError>
        switch result {
        case .success(let response):
            if response.httpStatusCode == .success {
                let tokens = response.body

                // always save: the refresh rotated this user's refresh token, so the old one is now useless
                do {
                    if let refreshUser {
                        try self.storeTokens(refreshToken: tokens.refreshToken,
                                             accessToken: tokens.accessToken,
                                             idToken: tokens.idToken,
                                             for: refreshUser)
                    }
                    reportedResult = .success(tokens.accessToken)
                } catch {
                    // the refresh still succeeded, so the waiting requests are retried
                    reportedResult = .failure(self.tokenWriteFailure(error))
                }
                didHandle = true
            } else {
                // a non-successful response that somehow didn't get turned into an actual error
                reportedResult = .failure(ErrorUtils.unknownError().asPublicError)
                didHandle = false
            }
        case .failure(let error):
            reportedResult = .failure(error.asPublicError)
            didHandle = false
        }

        // if the user changed mid-refresh, the waiting requests were sent for the previous user.
        // fail them rather than retry them with the current user's tokens, and don't report the update.
        guard isForCurrentUser else {
            Logger.debug(Strings.authentication.tokenRefreshUserChanged)
            state?.completions.forEach { $0(false) }
            return false
        }

        defer {
            reportTokenUpdate?(reportedResult)
        }

        state?.completions.forEach { $0(didHandle) }
        return didHandle
    }

}

extension TokenManager {

    /// An ID token this close to its expiration is refreshed before it's sent as `link_to_id`.
    static let idTokenExpirationLeeway: TimeInterval = 5 * 60

    /// Whether an ID token has expired, or will within ``idTokenExpirationLeeway``.
    /// A token without a readable expiration is reported as not expiring: the backend gets to decide.
    func isIDTokenExpiredOrExpiring(_ idToken: String) -> Bool {
        guard let expirationDate = (try? JWT(from: idToken))?.expirationDate else { return false }
        return expirationDate.timeIntervalSince(self.dateProvider.now()) < Self.idTokenExpirationLeeway
    }

    /// Starts a token refresh for `user` that isn't a reaction to a "401 Unauthorized" response.
    ///
    /// It shares the in-flight refresh with ``tokenRefreshRequest(for:response:duplicateRequestHandler:)``:
    /// refresh tokens rotate, so two refreshes running at once would invalidate one another.
    ///
    /// - Parameter completion: invoked once the refresh that this call started or joined has finished.
    ///   It isn't invoked when this returns ``TokenRefreshAction/noAction``. The refresh may have failed, or
    ///   have been for another user, so read the tokens again instead of assuming that they changed.
    func tokenRefreshRequest(forUser user: String, completion: @escaping () -> Void) -> TokenRefreshAction {
        guard self.enabled else { return .noAction }
        guard let refreshToken = self.refreshToken(for: user) else { return .noAction }

        return self.startOrJoinRefresh(for: user, refreshToken: refreshToken,
                                       completion: { _ in completion() }, notifiesInitiator: true)
    }

}
