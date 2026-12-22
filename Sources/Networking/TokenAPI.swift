//
//  TokenAPI.swift
//  RevenueCat
//
//  Created by Dave DeLong on 7/13/26.
//

import Foundation

/// Whether a token login links the new identity to the current user.
enum IdentityLinking: Equatable {

    /// The new identity replaces the current user.
    case replace

    /// The new identity is linked to the current user, by sending the current user's ID token as `link_to_id`.
    case link

}

class TokenAPI {
    typealias TokenResult = Result<(TokenResponse, String), BackendError>
    typealias TokenResponseHandler = (TokenResult) -> Void

    private let tokenCallbacksCache: CallbackCache<TokenCallback>
    private let revokeCallbacksCache: CallbackCache<TokenRevokeCallback>

    private let tokenManager: TokenManager
    private let backendConfig: BackendConfiguration

    var enabled: Bool { tokenManager.enabled }

    init(backendConfig: BackendConfiguration) {
        self.backendConfig = backendConfig
        self.tokenManager = backendConfig.httpClient.tokenManager
        self.tokenCallbacksCache = CallbackCache<TokenCallback>()
        self.revokeCallbacksCache = CallbackCache<TokenRevokeCallback>()
    }

    func logIn(currentAppUserID: String,
               identity: Identity,
               linking: IdentityLinking,
               completion: @escaping TokenResponseHandler) {
        let config = NetworkOperation.UserSpecificConfiguration(httpClient: self.backendConfig.httpClient,
                                                                appUserID: currentAppUserID)

        let factory = TokenLogInOperation.createFactory(configuration: config,
                                                        token: identity.authToken,
                                                        linking: linking,
                                                        tokenCallbackCache: self.tokenCallbacksCache)

        let tokenCallback = TokenCallback(cacheKey: factory.cacheKey) { result in
            if case .success(let (token, userID)) = result {
                self.tokenManager.saveTokens(refreshToken: token.refreshToken,
                                             accessToken: token.accessToken,
                                             idToken: token.idToken,
                                             for: userID)
            }

            completion(result)
        }
        let cacheStatus = self.tokenCallbacksCache.add(tokenCallback)

        self.backendConfig.operationQueue.addCacheableOperation(with: factory, cacheStatus: cacheStatus)
    }

    func revokeTokens(for appUserID: String, completion: @escaping (BackendError?) -> Void) {
        if let refreshToken = tokenManager.currentRefreshToken {
            let config = NetworkOperation.UserSpecificConfiguration(httpClient: self.backendConfig.httpClient,
                                                                    appUserID: appUserID)

            let factory = TokenRevocationOperation.createFactory(configuration: config,
                                                                 refreshToken: refreshToken,
                                                                 appUserID: appUserID,
                                                                 callbackCache: self.revokeCallbacksCache)

            let revokeCallback = TokenRevokeCallback(cacheKey: factory.cacheKey) { error in
                if error == nil {
                    self.tokenManager.deleteTokens(for: appUserID)
                }
                completion(error)
            }
            let cacheStatus = self.revokeCallbacksCache.add(revokeCallback)

            self.backendConfig.operationQueue.addCacheableOperation(with: factory, cacheStatus: cacheStatus)
        } else {
            tokenManager.deleteTokens(for: appUserID)
            completion(nil)
        }
    }

}

// @unchecked because:
// - Class is not `final` (it's mocked). This implicitly makes subclasses `Sendable` even if they're not thread-safe.
extension TokenAPI: @unchecked Sendable {}
