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

    weak var currentUserProvider: CurrentUserProvider?

    private var currentUser: String? { currentUserProvider?.currentAppUserID }

    private let currentRefreshState: Atomic<CurrentTokenRefreshState?> = Atomic(nil)

    init(enabled: Bool, storage: any SecureItemStorage) {
        self.enabled = enabled
        self.storage = storage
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

    func idToken(for user: String) -> String? {
        storage.string(for: .id(user))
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

    func authorizationHeaders(for urlRequest: HTTPClient.Request) -> [String: String] {
        guard enabled else { return [:] }
        guard let currentAccessToken else { return [:] }

        // /auth/* paths want the API key
        if urlRequest.httpRequest.path.isIAMPath { return [:] }

        return [
            HTTPClient.RequestHeader.authorization.rawValue: "Bearer \(currentAccessToken)"
        ]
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

        return self.currentRefreshState.modify {
            if $0 != nil {
                $0?.completions.append(duplicateRequestHandler)
                return .waitingForOtherRequest
            } else {
                let body = TokenRefreshOperation.Body(refreshToken: refreshToken)
                let request = HTTPRequest(method: .post(body), path: .tokenRefresh, isRetryable: false)
                $0 = .init(request: request, appUserID: user, completions: [])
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
        do {
            try self.modifyItem(identifier: key.identifier, contents: data)
        } catch {
            Logger.warn(Strings.authentication.failedModification(key.identifier, error))
        }
    }

}
