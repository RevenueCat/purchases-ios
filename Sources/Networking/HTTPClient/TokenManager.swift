//
//  TokenManager.swift
//  RevenueCat
//
//  Created by Dave DeLong on 7/13/26.
//

import Foundation

class TokenManager {

    fileprivate enum Key {
        case refresh(String)
        case access(String)
        case id(String)

        var identifier: String {
            switch self {
            case .refresh(let user): return "RC-refresh-\(user)"
            case .access(let user): return "RC-access-\(user)"
            case .id(let user): return "RC-id-\(user)"
            }
        }
    }

    private struct CurrentTokenRefreshState {
        let request: HTTPRequest
        // the refreshed tokens belong to this user, even if the current user changes mid-refresh
        let appUserID: String
        var completions: [(Bool) -> Void]
    }

    let enabled: Bool
    private let storage: any SecureItemStorage
    private let dpop: (any DPoPStrategy)?
    private let dateProvider: DateProvider

    weak var currentUserProvider: CurrentUserProvider?

    private var currentUser: String? { currentUserProvider?.currentAppUserID }

    private let currentRefreshState: Atomic<CurrentTokenRefreshState?> = Atomic(nil)

    init(enabled: Bool, storage: any SecureItemStorage, dateProvider: DateProvider = DateProvider()) {
        self.enabled = enabled
        self.storage = storage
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
        get {
            guard enabled == true else { return nil }
            guard let user = currentUser else { return nil }
            return storage.string(for: .refresh(user))
        }
        set {
            guard enabled == true else { return }
            guard let user = currentUser else { return }
            storage.setString(newValue, for: .refresh(user))
        }
    }

    var currentAccessToken: String? {
        get {
            guard enabled == true else { return nil }
            guard let user = currentUser else { return nil }
            return storage.string(for: .access(user))
        }
        set {
            guard enabled == true else { return }
            guard let user = currentUser else { return }
            storage.setString(newValue, for: .access(user))
        }
    }

    var currentIDToken: String? {
        get {
            guard enabled == true else { return nil }
            guard let user = currentUser else { return nil }
            return storage.string(for: .id(user))
        }
        set {
            guard enabled == true else { return }
            guard let user = currentUser else { return }
            storage.setString(newValue, for: .id(user))
        }
    }

    /// The ID token to send as `link_to_id` when logging in.
    ///
    /// An ID token bound to a DPoP key this device no longer has is skipped: the backend refuses to link it,
    /// which would fail the login.
    func idToken(for user: String) -> String? {
        guard let idToken = storage.string(for: .id(user)) else { return nil }

        if (try? self.isBoundToAnotherKey(idToken)) == true {
            Logger.warn(Strings.authentication.dpopIDTokenBoundToAnotherKey)
            return nil
        }
        return idToken
    }

    func refreshToken(for user: String) -> String? {
        storage.string(for: .refresh(user))
    }

    func saveTokens(refreshToken: String?, accessToken: String, idToken: String?, for userID: String) {
        storeTokens(refreshToken: refreshToken, accessToken: accessToken, idToken: idToken, for: userID)
        reportTokenUpdate?(.success(accessToken))
    }

    private func storeTokens(refreshToken: String?, accessToken: String, idToken: String?, for userID: String) {
        storage.setString(refreshToken, for: .refresh(userID))
        storage.setString(accessToken, for: .access(userID))
        storage.setString(idToken, for: .id(userID))
    }

    func deleteTokens(for userID: String) {
        storage.setString(nil, for: .refresh(userID))
        storage.setString(nil, for: .access(userID))
        storage.setString(nil, for: .id(userID))
        reportTokenUpdate?(.success(nil))
    }

    func deleteAccessToken(for userID: String) {
        storage.setString(nil, for: .access(userID))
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

        guard let currentAccessToken else { return [:] }

        // only a bound token needs a proof, and it must use the `DPoP` scheme rather than `Bearer`
        guard (try? JWT(from: currentAccessToken))?.dpopKeyThumbprint != nil else {
            return [
                HTTPClient.RequestHeader.authorization.rawValue: "Bearer \(currentAccessToken)"
            ]
        }

        // tokens bound to a different key (e.g. one that couldn't be restored and was replaced) can never be used
        if try self.isBoundToAnotherKey(currentAccessToken) {
            throw self.discardTokensBoundToAnotherKey()
        }

        var headers = try self.dpopHeaders(for: request, url: url, accessToken: currentAccessToken)
        headers[HTTPClient.RequestHeader.authorization.rawValue] = "DPoP \(currentAccessToken)"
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

    /// Deletes the current user's tokens and tells the app it needs to authenticate again.
    private func discardTokensBoundToAnotherKey() -> PublicError {
        Logger.error(Strings.authentication.dpopTokensBoundToAnotherKey)

        if let user = self.currentUser {
            storage.setString(nil, for: .refresh(user))
            storage.setString(nil, for: .access(user))
            storage.setString(nil, for: .id(user))
        }

        let error = ErrorUtils.unknownError(
            message: "The stored IAM tokens are bound to a DPoP key this device no longer has. Log in again."
        ).asPublicError
        reportTokenUpdate?(.failure(error))
        return error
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
                if let refreshUser {
                    self.storeTokens(refreshToken: tokens.refreshToken,
                                     accessToken: tokens.accessToken,
                                     idToken: tokens.idToken,
                                     for: refreshUser)
                }

                reportedResult = .success(tokens.accessToken)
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

extension SecureItemStorage {

    fileprivate func string(for key: TokenManager.Key) -> String? {
        guard let data = try? self.readItem(identifier: key.identifier) else {
            Logger.debug(Strings.authentication.unknownItem(key.identifier))
            return nil
        }
        return String(bytes: data, encoding: .utf8)
    }

    fileprivate func setString(_ string: String?, for key: TokenManager.Key) {
        let data = string.map { Data($0.utf8) }

        // tokens may be bound to a DPoP key that never leaves this device, so they mustn't either
        var attributes = SecureItemAttributes()
        attributes.includedInBackup = false

        do {
            try self.modifyItem(identifier: key.identifier, contents: data, attributes: attributes)
        } catch {
            Logger.warn(Strings.authentication.failedModification(key.identifier, error))
        }
    }

}
