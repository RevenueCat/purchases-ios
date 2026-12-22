//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  BackendTokenLoginTests.swift
//
//  Created by RevenueCat on 8/18/26.

import Foundation
import Nimble
import XCTest

@testable @_spi(Internal) import RevenueCat

class BaseBackendTokenLoginTests: BaseBackendTests {

    override func createClient() -> MockHTTPClient {
        super.createClient(#file)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()

        // These tests assert on the decoded response/request bodies directly, and there's no
        // recorded snapshot fixture for the new token endpoints.
        self.httpClient.disableSnapshotTesting()
    }

}

class BackendTokenLoginTests: BaseBackendTokenLoginTests {

    func testLoginFailsWithoutANetworkCallWhenTheIdentityTokenIsInvalid() {
        // An empty token payload fails `IdentityAuthToken.validate()` before any request is made.
        let receivedResult = waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .signInWithApple(Data()),
                             linking: .replace,
                             completion: completed)
        }

        expect(receivedResult?.error) == .invalidAuthorizationToken()
        expect(self.httpClient.calls).to(beEmpty())
    }

    func testLoginPassesNetworkErrorIfCouldntCommunicate() {
        let stubbedError: NetworkError = .unexpectedResponse(nil)
        self.mockTokenLoginRequest(error: stubbedError)

        let receivedResult = waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .anonymous,
                             linking: .replace,
                             completion: completed)
        }

        expect(receivedResult?.error) == .networkError(stubbedError)
    }

    func testLoginFailsWhenTheAccessTokenIsNotAValidJWT() {
        self.mockTokenLoginRequest(response: [
            "access_token": "not-a-jwt",
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        let receivedResult = waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .anonymous,
                             linking: .replace,
                             completion: completed)
        }

        expect(receivedResult?.error) == .unexpectedBackendResponse(.loginResponseDecoding)
    }

    func testLoginFailsWhenTheAccessTokenJWTIsMissingTheAppUserIDClaim() throws {
        let accessToken = try Self.makeAccessToken(appUserID: nil, extraClaims: ["sub": "abc"])
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        let receivedResult = waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .anonymous,
                             linking: .replace,
                             completion: completed)
        }

        expect(receivedResult?.error) == .unexpectedBackendResponse(.loginResponseDecoding,
                                                                    extraContext: "JWT missing RC user ID")
    }

    func testLoginSucceedsAndSavesTokensForAnAnonymousIdentity() throws {
        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "refresh_token": "refresh-token-value",
            "id_token": "id-token-value",
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        let receivedResult = waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .anonymous,
                             linking: .replace,
                             completion: completed)
        }

        expect(receivedResult?.value?.1) == "rc-user-id"
        expect(receivedResult?.value?.0.accessToken) == accessToken

        let tokenManager = try XCTUnwrap(self.httpClient.tokenManager as? MockTokenManager)
        expect(tokenManager.invokedSaveTokens) == true
        expect(tokenManager.invokedSaveTokensParametersList.last?.userID) == "rc-user-id"
        expect(tokenManager.invokedSaveTokensParametersList.last?.accessToken) == accessToken
        expect(tokenManager.invokedSaveTokensParametersList.last?.refreshToken) == "refresh-token-value"
        expect(tokenManager.invokedSaveTokensParametersList.last?.idToken) == "id-token-value"
    }

    func testLoginDoesNotSaveTokensWhenItFails() {
        self.mockTokenLoginRequest(error: .unexpectedResponse(nil))

        waitUntil { completed in
            self.token.logIn(currentAppUserID: "old-user", identity: .anonymous, linking: .replace) { _ in completed() }
        }

        let tokenManager = self.httpClient.tokenManager as? MockTokenManager
        expect(tokenManager?.invokedSaveTokens) == false
    }

    func testAssociatingLoginIncludesTheLinkToIDTokenFromThePreviousUser() throws {
        let tokenManager = try XCTUnwrap(self.httpClient.tokenManager as? MockTokenManager)
        tokenManager.stubbedIDToken = "existing-id-token"

        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        waitUntil { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .signInWithApple(Data("apple-identity-token".utf8)),
                             linking: .link) { _ in completed() }
        }

        expect(tokenManager.invokedIDTokenForParametersList) == ["old-user"]

        let body = try XCTUnwrap(self.httpClient.calls.last?.request.requestBody as? TokenLogInOperation.StandardBody)
        expect(body.method) == "apple"
        expect(body.linkToID) == "existing-id-token"
    }

    func testReplacingLoginOmitsLinkToIDEvenWhenThePreviousUserHasAnIDToken() throws {
        let tokenManager = try XCTUnwrap(self.httpClient.tokenManager as? MockTokenManager)
        tokenManager.stubbedIDToken = "existing-id-token"

        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        waitUntil { completed in
            self.token.logIn(currentAppUserID: "old-user",
                             identity: .signInWithApple(Data("apple-identity-token".utf8)),
                             linking: .replace) { _ in completed() }
        }

        expect(tokenManager.invokedIDTokenForParametersList).to(beEmpty())

        let body = try XCTUnwrap(self.httpClient.calls.last?.request.requestBody as? TokenLogInOperation.StandardBody)
        expect(body.method) == "apple"
        expect(body.linkToID).to(beNil())
    }

    func testLoginCachesForTheSameIdentityAndCurrentAppUserID() throws {
        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        self.token.logIn(currentAppUserID: "old-user", identity: .anonymous, linking: .replace) { _ in }
        self.token.logIn(currentAppUserID: "old-user", identity: .anonymous, linking: .replace) { _ in }

        expect(self.httpClient.calls).toEventually(haveCount(1))
    }

    func testLoginDoesNotCacheAReplacingAndAnAssociatingLoginTogether() throws {
        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        let identity: Identity = .signInWithApple(Data("token-a".utf8))
        self.token.logIn(currentAppUserID: "old-user", identity: identity, linking: .replace) { _ in }
        self.token.logIn(currentAppUserID: "old-user", identity: identity, linking: .link) { _ in }

        expect(self.httpClient.calls).toEventually(haveCount(2))
    }

    func testLoginDoesNotCacheForDifferentIdentityTokens() throws {
        let accessToken = try Self.makeAccessToken(appUserID: "rc-user-id")
        self.mockTokenLoginRequest(response: [
            "access_token": accessToken,
            "scope": "openid offline_access",
            "expires_in": 3600
        ])

        self.token.logIn(currentAppUserID: "old-user",
                         identity: .signInWithApple(Data("token-a".utf8)), linking: .replace) { _ in }
        self.token.logIn(currentAppUserID: "old-user",
                         identity: .signInWithApple(Data("token-b".utf8)), linking: .replace) { _ in }

        expect(self.httpClient.calls).toEventually(haveCount(2))
    }

}

/// Exercises how `TokenLogInOperation` picks the `link_to_id` that it sends, with an enabled token manager.
class BackendTokenLoginLinkToIDTests: BaseBackendTokenLoginTests {

    private var tokenManager: MockTokenManager!

    override func createClient() -> MockHTTPClient {
        return MockHTTPClient(systemInfo: self.systemInfo,
                              eTagManager: MockETagManager(),
                              tokenManager: MockTokenManager(enabled: true),
                              diagnosticsTracker: nil,
                              sourceTestFile: #file)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.tokenManager = try XCTUnwrap(self.httpClient.tokenManager as? MockTokenManager)
        self.tokenManager.stubbedRefreshToken = "refresh-token"
        self.mockTokenLoginRequest(response: try Self.makeLoginResponse())
    }

    func testLoginSendsAFreshIDTokenWithoutRefreshingIt() throws {
        let idToken = try Self.makeIDToken(expiringIn: 3600)
        self.tokenManager.stubbedIDToken = idToken

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenLogin]
        expect(try self.loginBody(at: 0).linkToID) == idToken
    }

    func testLoginRefreshesAnExpiredIDTokenAndSendsTheNewOne() throws {
        let refreshedIDToken = try Self.makeIDToken(expiringIn: 3600)
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)
        self.mockTokenRefreshRequest(idToken: refreshedIDToken)

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenRefresh, .tokenLogin]
        expect(self.tokenManager.invokedRefreshTokenForParametersList) == ["old-user"]
        expect(try self.loginBody(at: 1).linkToID) == refreshedIDToken
    }

    func testLoginRefreshesAnIDTokenThatIsAboutToExpire() throws {
        let refreshedIDToken = try Self.makeIDToken(expiringIn: 3600)
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: 60)
        self.mockTokenRefreshRequest(idToken: refreshedIDToken)

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenRefresh, .tokenLogin]
        expect(try self.loginBody(at: 1).linkToID) == refreshedIDToken
    }

    func testLoginOmitsLinkToIDWhenTheRefreshFails() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)
        self.httpClient.mock(requestPath: .tokenRefresh, response: .init(error: .unexpectedResponse(nil)))

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenRefresh, .tokenLogin]
        expect(try self.loginBody(at: 1).linkToID).to(beNil())
    }

    func testLoginOmitsLinkToIDWhenTheRefreshReturnsNoIDToken() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)
        self.mockTokenRefreshRequest(idToken: nil)

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenRefresh, .tokenLogin]
        expect(try self.loginBody(at: 1).linkToID).to(beNil())
    }

    func testLoginOmitsLinkToIDWhenThereIsNoRefreshToken() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)
        self.tokenManager.stubbedRefreshToken = nil

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenLogin]
        expect(try self.loginBody(at: 0).linkToID).to(beNil())
    }

    func testLoginRejectedForItsLinkToIDIsRetriedOnceWithoutItAndWithoutRefreshing() throws {
        let idToken = try Self.makeIDToken(expiringIn: 3600)
        self.tokenManager.stubbedIDToken = idToken
        self.httpClient.mock(requestPath: .tokenLogin, responses: [.init(error: Self.linkToIDRejection)])

        expect(self.logIn()).to(beSuccess())

        expect(self.calledPaths) == [.tokenLogin, .tokenLogin]
        expect(try self.loginBody(at: 0).linkToID) == idToken
        expect(try self.loginBody(at: 1).linkToID).to(beNil())
        expect(self.tokenManager.invokedSaveTokensCount) == 1
    }

    func testLoginFailsWhenTheRetryWithoutLinkToIDFails() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: 3600)
        let retryError: NetworkError = .unexpectedResponse(nil)
        self.httpClient.mock(requestPath: .tokenLogin, responses: [.init(error: Self.linkToIDRejection),
                                                                   .init(error: retryError)])

        expect(self.logIn()?.error) == .networkError(retryError)

        expect(self.calledPaths) == [.tokenLogin, .tokenLogin]
        expect(self.tokenManager.invokedSaveTokens) == false
    }

    func testLoginIsNotRetriedForOtherInvalidRequestErrors() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: 3600)
        let error: NetworkError = .errorResponse(.init(code: .unknownBackendError,
                                                       originalCode: BackendErrorCode.unknownBackendError.rawValue,
                                                       param: "id_token"),
                                                 .invalidRequest)
        self.mockTokenLoginRequest(error: error)

        expect(self.logIn()?.error) == .networkError(error)

        expect(self.calledPaths) == [.tokenLogin]
    }

    func testReplacingLoginNeverRefreshesNorLinks() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)

        expect(self.logIn(linking: .replace)).to(beSuccess())

        expect(self.calledPaths) == [.tokenLogin]
        expect(try self.loginBody(at: 0).linkToID).to(beNil())
    }

    func testAnonymousLoginNeverRefreshesNorLinks() throws {
        self.tokenManager.stubbedIDToken = try Self.makeIDToken(expiringIn: -3600)

        expect(self.logIn(identity: .anonymous)).to(beSuccess())

        expect(self.calledPaths) == [.tokenLogin]
        expect(self.httpClient.calls.first?.request.requestBody).to(beAKindOf(TokenLogInOperation.AnonymousBody.self))
    }

}

private extension BackendTokenLoginLinkToIDTests {

    static let linkToIDRejection: NetworkError = .errorResponse(
        .init(code: .unknownBackendError,
              originalCode: BackendErrorCode.unknownBackendError.rawValue,
              message: "link_to_id is not a valid token, it should be a non-expired RC id_token",
              param: "link_to_id"),
        .invalidRequest
    )

    var calledPaths: [HTTPRequest.Path] {
        return self.httpClient.calls.map(\.request.path)
    }

    func logIn(
        identity: Identity = .signInWithApple(Data("apple-identity-token".utf8)),
        linking: IdentityLinking = .link
    ) -> TokenAPI.TokenResult? {
        return waitUntilValue { completed in
            self.token.logIn(currentAppUserID: "old-user", identity: identity, linking: linking, completion: completed)
        }
    }

    func loginBody(at index: Int) throws -> TokenLogInOperation.StandardBody {
        return try XCTUnwrap(self.httpClient.calls[index].request.requestBody as? TokenLogInOperation.StandardBody)
    }

    func mockTokenRefreshRequest(idToken: String?) {
        var response: [String: Any] = [
            "access_token": "refreshed-access-token",
            "refresh_token": "refreshed-refresh-token",
            "scope": "openid offline_access",
            "expires_in": 3600
        ]
        response["id_token"] = idToken

        self.httpClient.mock(requestPath: .tokenRefresh, response: .init(statusCode: .success, response: response))
    }

    static func makeLoginResponse() throws -> [String: Any] {
        return [
            "access_token": try Self.makeAccessToken(appUserID: "rc-user-id"),
            "scope": "openid offline_access",
            "expires_in": 3600
        ]
    }

    static func makeIDToken(expiringIn interval: TimeInterval) throws -> String {
        return try Self.makeToken(header: ["alg": "none", "typ": "JWT"],
                                  payload: ["exp": Date().addingTimeInterval(interval).timeIntervalSince1970])
    }

}

private extension BaseBackendTokenLoginTests {

    func mockTokenLoginRequest(response: [String: Any], statusCode: HTTPStatusCode = .success) {
        let mockResponse = MockHTTPClient.Response(statusCode: statusCode, response: response)
        self.httpClient.mock(requestPath: .tokenLogin, response: mockResponse)
    }

    func mockTokenLoginRequest(error: NetworkError) {
        self.httpClient.mock(requestPath: .tokenLogin, response: .init(error: error))
    }

    /// Builds an unsigned (`alg: "none"`) JWT string, suitable for exercising `TokenLogInOperation`'s
    /// response handling, which doesn't validate the JWT's signature.
    static func makeAccessToken(appUserID: String?, extraClaims: [String: Any] = [:]) throws -> String {
        var payload = extraClaims
        if let appUserID {
            payload["rc.app_user_id"] = appUserID
        }
        return try Self.makeToken(header: ["alg": "none", "typ": "JWT"], payload: payload)
    }

    static func makeToken(header: [String: Any], payload: [String: Any]) throws -> String {
        let headerData = try JSONSerialization.data(withJSONObject: header)
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let signatureData = try XCTUnwrap("signature-bytes".data(using: .utf8))

        return [headerData, payloadData, signatureData]
            .map { Self.base64URLString(from: $0) }
            .joined(separator: ".")
    }

    static func base64URLString(from data: Data) -> String {
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

}
