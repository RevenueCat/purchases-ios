//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TokenManagerTests.swift
//
//  Created by RevenueCat on 8/13/26.

import Nimble
import XCTest

@testable @_spi(Internal) import RevenueCat

class TokenManagerTests: TestCase {

    private var storage: MockSecureItemStorage!
    private var userProvider: MockCurrentUserProvider!

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.storage = MockSecureItemStorage()
        self.userProvider = MockCurrentUserProvider(mockAppUserID: "test-user")
    }

    // MARK: - enabled

    func testEnabledReflectsTheValuePassedToTheInitializer() {
        expect(TokenManager(enabled: true, storage: self.storage).enabled) == true
        expect(TokenManager(enabled: false, storage: self.storage).enabled) == false
    }

    // MARK: - currentRefreshToken

    func testCurrentRefreshTokenIsNilWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentRefreshToken = "refresh-token"

        expect(manager.currentRefreshToken).to(beNil())
        expect(self.storage.invokedSaveItemIdentifiers).to(beEmpty())
    }

    func testCurrentRefreshTokenIsNilWhenThereIsNoCurrentUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        // `currentUserProvider` is intentionally left unset.

        manager.currentRefreshToken = "refresh-token"

        expect(manager.currentRefreshToken).to(beNil())
        expect(self.storage.invokedSaveItemIdentifiers).to(beEmpty())
    }

    func testCurrentRefreshTokenRoundTripsWhenEnabledWithACurrentUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentRefreshToken = "refresh-token"

        expect(manager.currentRefreshToken) == "refresh-token"
    }

    func testCurrentRefreshTokenCanBeClearedBySettingItToNil() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        manager.currentRefreshToken = nil

        expect(manager.currentRefreshToken).to(beNil())
    }

    func testCurrentRefreshTokenIsIsolatedPerUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "user-a-refresh-token"

        self.userProvider.mockAppUserID = "another-user"

        expect(manager.currentRefreshToken).to(beNil())

        manager.currentRefreshToken = "user-b-refresh-token"
        expect(manager.currentRefreshToken) == "user-b-refresh-token"

        self.userProvider.mockAppUserID = "test-user"
        expect(manager.currentRefreshToken) == "user-a-refresh-token"
    }

    // MARK: - currentAccessToken

    func testCurrentAccessTokenIsNilWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentAccessToken = "access-token"

        expect(manager.currentAccessToken).to(beNil())
        expect(self.storage.invokedSaveItemIdentifiers).to(beEmpty())
    }

    func testCurrentAccessTokenRoundTripsWhenEnabledWithACurrentUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentAccessToken = "access-token"

        expect(manager.currentAccessToken) == "access-token"
    }

    // MARK: - hasCurrentAccessToken

    func testHasCurrentAccessTokenIsFalseWhenNoAccessTokenIsStored() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.hasCurrentAccessToken) == false
    }

    func testHasCurrentAccessTokenIsTrueAfterSettingAnAccessToken() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = "access-token"

        expect(manager.hasCurrentAccessToken) == true
    }

    func testHasCurrentAccessTokenIsFalseWhenDisabledEvenIfATokenWasPreviouslySavedForThatUser() {
        let enabledManager = TokenManager(enabled: true, storage: self.storage)
        enabledManager.currentUserProvider = self.userProvider
        enabledManager.currentAccessToken = "access-token"

        let disabledManager = TokenManager(enabled: false, storage: self.storage)
        disabledManager.currentUserProvider = self.userProvider

        expect(disabledManager.hasCurrentAccessToken) == false
    }

    // MARK: - currentIDToken

    func testCurrentIDTokenIsNilWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentIDToken = "id-token"

        expect(manager.currentIDToken).to(beNil())
    }

    func testCurrentIDTokenRoundTripsWhenEnabledWithACurrentUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.currentIDToken = "id-token"

        expect(manager.currentIDToken) == "id-token"
    }

    // MARK: - idToken(for:)

    func testIDTokenForUserReadsDirectlyFromStorageEvenWhenDisabled() {
        // Unlike `currentIDToken`, `idToken(for:)` bypasses the `enabled` and `currentUser` checks
        // and always reads whatever is in storage for the given user.
        let manager = TokenManager(enabled: false, storage: self.storage)

        manager.saveTokens(refreshToken: nil,
                           accessToken: "access",
                           idToken: "id-token-for-explicit-user",
                           for: "explicit-user")

        expect(manager.idToken(for: "explicit-user")) == "id-token-for-explicit-user"
    }

    func testIDTokenForUserReturnsNilWhenNoTokenHasBeenSaved() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        expect(manager.idToken(for: "unknown-user")).to(beNil())
    }

    func testIDTokenForUserSkipsAnIDTokenBoundToAnotherKey() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.saveTokens(refreshToken: nil,
                           accessToken: "access",
                           idToken: try Self.makeBoundAccessToken(),
                           for: "explicit-user")

        expect(manager.idToken(for: "explicit-user")).to(beNil())
    }

    func testIDTokenForUserReturnsAnIDTokenBoundToThisDevicesKey() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        let idToken = try Self.makeAccessToken(boundTo: manager)
        manager.saveTokens(refreshToken: nil, accessToken: "access", idToken: idToken, for: "explicit-user")

        expect(manager.idToken(for: "explicit-user")) == idToken
    }

    // MARK: - saveTokens(refreshToken:accessToken:idToken:for:)

    func testSaveTokensSavesAllThreeTokensForTheGivenUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(manager.currentRefreshToken) == "refresh"
        expect(manager.currentAccessToken) == "access"
        expect(manager.currentIDToken) == "id"
    }

    func testSaveTokensWritesToStorageEvenWhenDisabled() {
        // `saveTokens` writes directly to storage using the passed-in `userID`, bypassing the
        // `enabled`/`currentUser` guard used by the computed properties.
        let manager = TokenManager(enabled: false, storage: self.storage)

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(manager.idToken(for: "test-user")) == "id"
    }

    func testSaveTokensAllowsNilRefreshAndIDTokens() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.saveTokens(refreshToken: nil, accessToken: "access", idToken: nil, for: "test-user")

        expect(manager.currentRefreshToken).to(beNil())
        expect(manager.currentAccessToken) == "access"
        expect(manager.currentIDToken).to(beNil())
    }

    // MARK: - deleteTokens(for:)

    func testDeleteTokensRemovesAllThreeTokensForTheGivenUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        manager.deleteTokens(for: "test-user")

        expect(manager.currentRefreshToken).to(beNil())
        expect(manager.currentAccessToken).to(beNil())
        expect(manager.currentIDToken).to(beNil())
    }

    func testDeleteTokensDoesNotAffectTokensBelongingToOtherUsers() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")
        manager.saveTokens(refreshToken: "other-refresh",
                           accessToken: "other-access",
                           idToken: "other-id",
                           for: "other-user")

        manager.deleteTokens(for: "test-user")

        expect(manager.idToken(for: "test-user")).to(beNil())
        expect(manager.idToken(for: "other-user")) == "other-id"
    }

    // MARK: - reportTokenUpdate

    func testReportTokenUpdateIsNilByDefault() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        expect(manager.reportTokenUpdate).to(beNil())
    }

    func testReportTokenUpdateCanBeSetAndIsInvokedWithAFailure() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        let expectedError = NSError(domain: "TokenManagerTests", code: 1)
        var receivedResult: Result<String?, PublicError>?

        manager.reportTokenUpdate = { result in
            receivedResult = result
        }
        manager.reportTokenUpdate?(.failure(expectedError))

        guard case let .failure(error) = receivedResult else {
            fail("Expected .failure, got \(String(describing: receivedResult))")
            return
        }
        expect(error) == expectedError
    }

    func testReportTokenUpdateCanBeSetAndIsInvokedWithANewAccessToken() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        var receivedResult: Result<String?, PublicError>?

        manager.reportTokenUpdate = { result in
            receivedResult = result
        }
        manager.reportTokenUpdate?(.success("new-access-token"))

        guard case let .success(accessToken) = receivedResult else {
            fail("Expected .success, got \(String(describing: receivedResult))")
            return
        }
        expect(accessToken) == "new-access-token"
    }

    // MARK: - currentIdentitySources

    func testCurrentIdentitySourcesIsNilWhenThereIsNoCurrentIDToken() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentIdentitySources).to(beNil())
    }

    func testCurrentIdentitySourcesIsNilWhenTheIDTokenIsNotAValidJWT() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = "not-a-jwt"

        expect(manager.currentIdentitySources).to(beNil())
    }

    func testCurrentIdentitySourcesIsNilWhenTheAmrClaimIsMissing() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(payload: ["sub": "abc"])

        expect(manager.currentIdentitySources).to(beNil())
    }

    func testCurrentIdentitySourcesParsesKnownSourcesFromTheAmrClaim() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: ["oidc", "google"])

        expect(manager.currentIdentitySources) == [.oidc, .google]
    }

    func testCurrentIdentitySourcesFiltersOutUnrecognizedAmrValues() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: ["some-unknown-value", "anonymous"])

        expect(manager.currentIdentitySources) == [.anonymous]
    }

    func testCurrentIdentitySourcesIsEmptyArrayWhenAmrClaimIsEmpty() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: [])

        expect(manager.currentIdentitySources) == []
    }

    // MARK: - isCurrentIdentityAnonymous

    func testIsCurrentIdentityAnonymousIsFalseWhenThereAreNoIdentitySources() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.isCurrentIdentityAnonymous) == false
    }

    func testIsCurrentIdentityAnonymousIsFalseWhenTheAmrClaimIsEmpty() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: [])

        expect(manager.isCurrentIdentityAnonymous) == false
    }

    func testIsCurrentIdentityAnonymousIsTrueWhenEveryIdentitySourceIsAnonymous() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: ["anonymous", "anonymous"])

        expect(manager.isCurrentIdentityAnonymous) == true
    }

    func testIsCurrentIdentityAnonymousIsFalseWhenAnyIdentitySourceIsNotAnonymous() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: ["anonymous", "oidc"])

        expect(manager.isCurrentIdentityAnonymous) == false
    }

    // MARK: - currentIdentitySource

    func testCurrentIdentitySourceIsNilWhenThereAreNoIdentitySources() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentIdentitySource).to(beNil())
    }

    func testCurrentIdentitySourceIsNilWhenTheAmrClaimIsEmpty() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: [])

        expect(manager.currentIdentitySource).to(beNil())
    }

    func testCurrentIdentitySourceReturnsTheLastIdentitySource() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentIDToken = try Self.makeIDToken(amr: ["anonymous", "oidc"])

        expect(manager.currentIdentitySource) == .oidc
    }

    // MARK: - authorizationHeaders(for:url:)

    func testAuthorizationHeadersIsEmptyWhenDisabled() throws {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = "access-token"

        expect(try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)).to(beEmpty())
    }

    func testAuthorizationHeadersIsEmptyWhenThereIsNoAccessToken() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)).to(beEmpty())
    }

    func testAuthorizationHeadersReturnsBearerTokenForNonIAMPathsWithAnAccessToken() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = "access-token"

        expect(try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)) == [
            HTTPClient.RequestHeader.authorization.rawValue: "Bearer access-token"
        ]
    }

    func testAuthorizationHeadersForIAMPathsContainOnlyADPoPProofWithoutAnAccessTokenHash() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = try Self.makeBoundAccessToken()

        let headers = try manager.authorizationHeaders(for: Self.makeRequest(path: .tokenLogin), url: Self.mockURL)

        expect(Array(headers.keys)) == [HTTPClient.RequestHeader.dpop.rawValue]
        let proof = try JWT(from: try XCTUnwrap(headers[HTTPClient.RequestHeader.dpop.rawValue]))
        expect(proof.payload["htu"] as? String) == Self.mockURL.absoluteString
        expect(proof.payload.keys).toNot(contain("ath"))
    }

    func testAuthorizationHeadersUseBearerWithoutAProofForAnUnboundAccessToken() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        let accessToken = try Self.makeToken(header: ["alg": "none"], payload: [:])
        manager.currentAccessToken = accessToken

        expect(try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)) == [
            HTTPClient.RequestHeader.authorization.rawValue: "Bearer \(accessToken)"
        ]
    }

    func testAuthorizationHeadersUseTheDPoPSchemeAndAProofForABoundAccessToken() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        let accessToken = try Self.makeAccessToken(boundTo: manager)
        manager.currentAccessToken = accessToken

        let headers = try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)

        expect(headers[HTTPClient.RequestHeader.authorization.rawValue]) == "DPoP \(accessToken)"
        let proof = try JWT(from: try XCTUnwrap(headers[HTTPClient.RequestHeader.dpop.rawValue]))
        expect(proof.payload["htm"] as? String) == "GET"
        expect(proof.payload["htu"] as? String) == Self.mockURL.absoluteString
        expect(proof.payload["ath"] as? String) == Data(accessToken.utf8).sha256.base64URLEncodedString
    }

    func testAuthorizationHeadersForIAMPathsThrowWhenTheProofCannotBeCreated() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.storage.identifiersFailingToSave = Self.dpopKeyIdentifiers

        expect {
            try manager.authorizationHeaders(for: Self.makeRequest(path: .tokenLogin), url: Self.mockURL)
        }.to(throwError())
    }

    func testAuthorizationHeadersThrowForABoundAccessTokenWhenTheProofCannotBeCreated() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = try Self.makeBoundAccessToken()
        self.storage.identifiersFailingToSave = Self.dpopKeyIdentifiers

        expect { try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL) }.to(throwError())
    }

    func testAuthorizationHeadersDiscardTokensBoundToAnotherKey() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.saveTokens(refreshToken: "refresh",
                           accessToken: try Self.makeBoundAccessToken(),
                           idToken: "id",
                           for: "test-user")
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        expect { try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL) }.to(throwError())

        expect(manager.currentAccessToken).to(beNil())
        expect(manager.currentRefreshToken).to(beNil())
        expect(manager.currentIDToken).to(beNil())
        expect(reportedResult?.error).toNot(beNil())
    }

    func testAuthorizationHeadersKeepAndUseTokensSavedWhileCheckingThePreviousOnes() throws {
        let manager = try self.makeManagerWithTokensBoundToAnotherKey()
        self.onceWhileLoadingTheDPoPKey {
            manager.saveTokens(refreshToken: "new-refresh", accessToken: "new-access", idToken: "new-id",
                               for: "test-user")
        }
        var reportedResults: [Result<String?, PublicError>] = []
        manager.reportTokenUpdate = { reportedResults.append($0) }

        let headers = try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)

        expect(headers) == [HTTPClient.RequestHeader.authorization.rawValue: "Bearer new-access"]
        expect(manager.currentAccessToken) == "new-access"
        expect(manager.currentRefreshToken) == "new-refresh"
        expect(reportedResults.compactMap(\.error)).to(beEmpty())
    }

    func testAuthorizationHeadersKeepTheTokensOfAUserWhoLogsInWhileCheckingThePreviousOnes() throws {
        let manager = try self.makeManagerWithTokensBoundToAnotherKey()
        self.onceWhileLoadingTheDPoPKey {
            manager.saveTokens(refreshToken: "new-refresh", accessToken: "new-access", idToken: "new-id",
                               for: "new-user")
            self.userProvider.mockAppUserID = "new-user"
        }
        var reportedResults: [Result<String?, PublicError>] = []
        manager.reportTokenUpdate = { reportedResults.append($0) }

        expect { try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL) }.to(throwError())

        expect(manager.currentAccessToken) == "new-access"
        expect(manager.currentRefreshToken) == "new-refresh"
        expect(manager.refreshToken(for: "test-user")).to(beNil())
        // the new user doesn't need to authenticate again
        expect(reportedResults.compactMap(\.error)).to(beEmpty())
    }

    func testAuthorizationHeadersNeverUseTheTokensOfAUserWhoLogsInAfterThePreviousOnesAreReplaced() throws {
        let manager = try self.makeManagerWithTokensBoundToAnotherKey()
        self.onceWhileLoadingTheDPoPKey {
            manager.saveTokens(refreshToken: "refreshed", accessToken: "refreshed-access", idToken: nil,
                               for: "test-user")
            manager.saveTokens(refreshToken: "new-refresh", accessToken: "new-access", idToken: nil,
                               for: "new-user")
            self.userProvider.mockAppUserID = "new-user"
        }

        let headers = try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL)

        expect(headers) == [HTTPClient.RequestHeader.authorization.rawValue: "Bearer refreshed-access"]
    }

    func testAuthorizationHeadersThrowWithoutReportingWhenAnotherRequestDiscardedTheTokens() throws {
        let manager = try self.makeManagerWithTokensBoundToAnotherKey()
        self.onceWhileLoadingTheDPoPKey {
            self.storage.storedItems[Self.tokensIdentifier] = nil
        }
        var reportedResults: [Result<String?, PublicError>] = []
        manager.reportTokenUpdate = { reportedResults.append($0) }

        expect { try manager.authorizationHeaders(for: Self.makeRequest(), url: Self.mockURL) }.to(throwError())

        expect(reportedResults).to(beEmpty())
    }

    // MARK: - Token storage attributes

    func testTokensAreStoredExcludedFromBackups() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(self.storage.saveCallCount) == 1
        expect(self.storage.lastSaveAttributes?.includedInBackup) == false
    }

    // MARK: - Single token item

    func testSaveTokensWritesASingleItem() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(self.storage.invokedSaveItemIdentifiers) == [Self.tokensIdentifier]
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testSavedTokensRoundTripThroughANewManager() {
        TokenManager(enabled: true, storage: self.storage)
            .saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentRefreshToken) == "refresh"
        expect(manager.currentAccessToken) == "access"
        expect(manager.currentIDToken) == "id"
    }

    func testDeleteTokensDeletesTheItem() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        manager.deleteTokens(for: "test-user")

        expect(self.storage.storedItems).to(beEmpty())
    }

    func testFailedSaveKeepsThePreviousTokensTogether() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.saveTokens(refreshToken: "refresh-1", accessToken: "access-1", idToken: "id-1", for: "test-user")

        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        manager.saveTokens(refreshToken: "refresh-2", accessToken: "access-2", idToken: "id-2", for: "test-user")

        expect(manager.currentRefreshToken) == "refresh-1"
        expect(manager.currentAccessToken) == "access-1"
        expect(manager.currentIDToken) == "id-1"
    }

    func testUndecodableTokensAreTreatedAsAbsent() {
        self.storage.storedItems[Self.tokensIdentifier] = Data("not json".utf8)
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentRefreshToken).to(beNil())
        expect(manager.currentAccessToken).to(beNil())
        expect(manager.currentIDToken).to(beNil())
    }

    func testSaveTokensReportsAFailureToSaveThem() {
        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        let manager = TokenManager(enabled: true, storage: self.storage)
        var reportedResult: Result<String?, PublicError>?
        var reportedFailure: PublicError?
        manager.reportTokenUpdate = { reportedResult = $0 }
        manager.reportTokenSaveFailure = { reportedFailure = $0 }

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(reportedFailure).toNot(beNil())
        expect(reportedResult).to(beNil())
    }

    func testDeleteTokensReportsAFailureToDeleteThem() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")
        self.storage.identifiersFailingToDelete = [Self.tokensIdentifier]
        var reportedFailure: PublicError?
        manager.reportTokenSaveFailure = { reportedFailure = $0 }

        manager.deleteTokens(for: "test-user")

        expect(reportedFailure).toNot(beNil())
    }

    func testSaveTokensReportsTheNewTokenWhenLegacyTokensCantBeDeleted() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToDelete = Set(Self.legacyIdentifiers)
        let manager = TokenManager(enabled: true, storage: self.storage)
        var reportedResult: Result<String?, PublicError>?
        var reportedFailure: PublicError?
        manager.reportTokenUpdate = { reportedResult = $0 }
        manager.reportTokenSaveFailure = { reportedFailure = $0 }

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(reportedResult?.value) == "access"
        expect(reportedFailure).to(beNil())
    }

    func testLogoutThatCantSaveItsEmptyItemStillDeletesEverything() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        let manager = TokenManager(enabled: true, storage: self.storage)
        var reportedFailure: PublicError?
        manager.reportTokenSaveFailure = { reportedFailure = $0 }

        manager.deleteTokens(for: "test-user")

        expect(reportedFailure).to(beNil())
        expect(self.storage.storedItems).to(beEmpty())
    }

    // MARK: - Legacy token migration

    func testLegacyTokensAreMigratedOnRead() {
        self.seedLegacyTokens()
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentRefreshToken) == "legacy-refresh"
        expect(manager.currentAccessToken) == "legacy-access"
        expect(manager.currentIDToken) == "legacy-id"
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
        expect(self.storage.lastSaveAttributes?.includedInBackup) == false
    }

    func testMigratedLegacyTokensSurviveANewManager() {
        self.seedLegacyTokens()
        expect(TokenManager(enabled: true, storage: self.storage).refreshToken(for: "test-user")) == "legacy-refresh"

        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentRefreshToken) == "legacy-refresh"
        expect(manager.currentAccessToken) == "legacy-access"
        expect(manager.currentIDToken) == "legacy-id"
    }

    func testLegacyTokensAreKeptWhenTheirMigrationFails() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        let manager = TokenManager(enabled: true, storage: self.storage)

        expect(manager.refreshToken(for: "test-user")) == "legacy-refresh"
        expect(Set(self.storage.storedItems.keys)) == Set(Self.legacyIdentifiers)
    }

    func testSavedTokensReplaceLegacyTokens() {
        self.seedLegacyTokens()
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(manager.currentRefreshToken) == "refresh"
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testDeleteTokensAlsoDeletesLegacyTokens() {
        self.seedLegacyTokens()
        TokenManager(enabled: true, storage: self.storage).deleteTokens(for: "test-user")

        let manager = TokenManager(enabled: true, storage: self.storage)

        expect(manager.refreshToken(for: "test-user")).to(beNil())
        // only the empty item the logout saved is left
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testLegacyTokensAreNotMigratedWhenOneCantBeRead() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToRead = ["RC-refresh-test-user"]
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        expect(manager.currentAccessToken).to(beNil())
        expect(Set(self.storage.storedItems.keys)) == Set(Self.legacyIdentifiers)

        self.storage.identifiersFailingToRead = []

        expect(manager.currentRefreshToken) == "legacy-refresh"
        expect(manager.currentAccessToken) == "legacy-access"
        expect(manager.currentIDToken) == "legacy-id"
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testLegacyTokensAreLookedForAgainAfterTheirReadsFail() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToRead = Set(Self.legacyIdentifiers)
        let manager = TokenManager(enabled: true, storage: self.storage)

        expect(manager.refreshToken(for: "test-user")).to(beNil())

        self.storage.identifiersFailingToRead = []

        expect(manager.refreshToken(for: "test-user")) == "legacy-refresh"
    }

    func testDeleteTokensDeletesLegacyTokensThatCantBeRead() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToRead = Set(Self.legacyIdentifiers)
        let manager = TokenManager(enabled: true, storage: self.storage)

        manager.deleteTokens(for: "test-user")
        self.storage.identifiersFailingToRead = []

        expect(manager.refreshToken(for: "test-user")).to(beNil())
        expect(TokenManager(enabled: true, storage: self.storage).refreshToken(for: "test-user")).to(beNil())
        // only the empty item the logout saved is left
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testDeleteTokensDoesNotLetLegacyTokensThatCantBeDeletedComeBack() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToDelete = Set(Self.legacyIdentifiers)
        let manager = TokenManager(enabled: true, storage: self.storage)

        manager.deleteTokens(for: "test-user")

        expect(manager.refreshToken(for: "test-user")).to(beNil())
        expect(TokenManager(enabled: true, storage: self.storage).refreshToken(for: "test-user")).to(beNil())
    }

    func testLegacyTokensThatCouldntBeDeletedAreDeletedByTheNextLogout() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToDelete = Set(Self.legacyIdentifiers)
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.deleteTokens(for: "test-user")

        self.storage.identifiersFailingToDelete = []
        manager.deleteTokens(for: "test-user")

        // only the empty item the logout saved is left
        expect(Array(self.storage.storedItems.keys)) == [Self.tokensIdentifier]
    }

    func testFailedSaveKeepsLegacyTokens() {
        self.seedLegacyTokens()
        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        let manager = TokenManager(enabled: true, storage: self.storage)

        manager.saveTokens(refreshToken: "refresh", accessToken: "access", idToken: "id", for: "test-user")

        expect(Set(self.storage.storedItems.keys)) == Set(Self.legacyIdentifiers)
    }

    func testLegacyTokensAreLookedForOncePerUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        _ = manager.refreshToken(for: "test-user")
        _ = manager.refreshToken(for: "test-user")

        let legacyReads = self.storage.invokedReadItemIdentifiers.filter { Self.legacyIdentifiers.contains($0) }
        expect(legacyReads.count) == Self.legacyIdentifiers.count
    }

    // MARK: - tokenRefreshRequest(for:response:duplicateRequestHandler:)

    func testTokenRefreshRequestReturnsNoActionWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsNoActionForIAMPaths() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(path: .tokenRefresh),
                                                 response: Self.unauthorizedResponse) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsNoActionWhenTheRequestHasAlreadyBeenRetried() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest().retriedRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsNoActionWhenThereIsNoResponse() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(), response: nil) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsNoActionWhenTheResponseIsNotUnauthorized() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.successResponse) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsNoActionWhenThereIsNoRefreshToken() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestReturnsARefreshRequestUsingTheCurrentRefreshToken() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }

        guard case let .refresh(refreshRequest) = action else {
            fail("Expected .refresh, got \(action)")
            return
        }
        expect(refreshRequest.path) == .tokenRefresh
        expect(refreshRequest.isRetryable) == false
        let body = try XCTUnwrap(refreshRequest.requestBody as? TokenRefreshOperation.Body)
        expect(body.refreshToken) == "current-refresh-token"
    }

    func testTokenRefreshRequestReturnsWaitingForOtherRequestWhileARefreshIsInFlight() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        let firstAction = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                      response: Self.unauthorizedResponse) { _ in }
        expect(Self.isRefresh(firstAction)) == true

        var duplicateHandlerResult: Bool?
        let secondAction = manager.tokenRefreshRequest(
            for: Self.makeRequest(path: .getOfferings(appUserID: "user")),
            response: Self.unauthorizedResponse
        ) { wasSuccessful in
            duplicateHandlerResult = wasSuccessful
        }

        guard case .waitingForOtherRequest = secondAction else {
            fail("Expected the second call to wait for the first, got \(secondAction)")
            return
        }
        expect(duplicateHandlerResult).to(beNil())

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        expect(duplicateHandlerResult) == true
    }

    func testTokenRefreshRequestStartsANewRefreshAfterThePreviousOneCompletes() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        let firstAction = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                      response: Self.unauthorizedResponse) { _ in }
        expect(Self.isRefresh(firstAction)) == true

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        let secondAction = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                       response: Self.unauthorizedResponse) { _ in }

        expect(Self.isRefresh(secondAction)) == true
    }

    // MARK: - isIDTokenExpiredOrExpiring(_:)

    func testIDTokenIsNotExpiringWhenItsExpirationIsBeyondTheLeeway() throws {
        let manager = self.makeManager(now: Self.now)
        let idToken = try Self.makeIDToken(expiringIn: TokenManager.idTokenExpirationLeeway + 1)

        expect(manager.isIDTokenExpiredOrExpiring(idToken)) == false
    }

    func testIDTokenIsExpiringWhenItsExpirationIsWithinTheLeeway() throws {
        let manager = self.makeManager(now: Self.now)
        let idToken = try Self.makeIDToken(expiringIn: TokenManager.idTokenExpirationLeeway - 1)

        expect(manager.isIDTokenExpiredOrExpiring(idToken)) == true
    }

    func testIDTokenIsExpiringWhenItAlreadyExpired() throws {
        let manager = self.makeManager(now: Self.now)
        let idToken = try Self.makeIDToken(expiringIn: -3600)

        expect(manager.isIDTokenExpiredOrExpiring(idToken)) == true
    }

    func testIDTokenIsNotExpiringWhenItHasNoReadableExpiration() throws {
        let manager = self.makeManager(now: Self.now)

        expect(manager.isIDTokenExpiredOrExpiring("not-a-jwt")) == false
        expect(manager.isIDTokenExpiredOrExpiring(try Self.makeIDToken())) == false
    }

    // MARK: - tokenRefreshRequest(forUser:completion:)

    func testTokenRefreshRequestForUserReturnsNoActionWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)

        let action = manager.tokenRefreshRequest(forUser: "other-user") { fail("Unexpected completion") }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestForUserReturnsNoActionWithoutARefreshToken() {
        let manager = TokenManager(enabled: true, storage: self.storage)

        let action = manager.tokenRefreshRequest(forUser: "other-user") { fail("Unexpected completion") }

        expect(Self.isNoAction(action)) == true
    }

    func testTokenRefreshRequestForUserRefreshesThatUsersTokens() throws {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.saveTokens(refreshToken: "other-refresh", accessToken: "other-access", idToken: "other-id",
                           for: "other-user")

        var completed = false
        let action = manager.tokenRefreshRequest(forUser: "other-user") { completed = true }

        guard case .refresh(let request) = action else {
            fail("Expected a refresh, got \(action)")
            return
        }
        expect((request.requestBody as? TokenRefreshOperation.Body)?.refreshToken) == "other-refresh"
        expect(completed) == false

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse(idToken: "new-id")))

        expect(completed) == true
        expect(manager.idToken(for: "other-user")) == "new-id"
    }

    func testTokenRefreshRequestForUserInvokesItsCompletionWhenTheRefreshFails() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        var completed = false
        _ = manager.tokenRefreshRequest(forUser: "test-user") { completed = true }
        _ = manager.handleTokenRefreshResponse(.failure(Self.makeNetworkError()))

        expect(completed) == true
    }

    func testTokenRefreshRequestForUserJoinsARefreshThatIsInFlight() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        let firstAction = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                      response: Self.unauthorizedResponse) { _ in }
        expect(Self.isRefresh(firstAction)) == true

        var completed = false
        let secondAction = manager.tokenRefreshRequest(forUser: "test-user") { completed = true }

        guard case .waitingForOtherRequest = secondAction else {
            fail("Expected the second call to wait for the first, got \(secondAction)")
            return
        }
        expect(completed) == false

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        expect(completed) == true
    }

    func testUnauthorizedRequestJoinsARefreshStartedForAUser() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        let firstAction = manager.tokenRefreshRequest(forUser: "test-user") { }
        expect(Self.isRefresh(firstAction)) == true

        var duplicateHandlerResult: Bool?
        let secondAction = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                       response: Self.unauthorizedResponse) {
            duplicateHandlerResult = $0
        }

        guard case .waitingForOtherRequest = secondAction else {
            fail("Expected the second call to wait for the first, got \(secondAction)")
            return
        }

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        expect(duplicateHandlerResult) == true
    }

    // MARK: - handleTokenRefreshResponse(_:)

    func testHandleTokenRefreshResponseReturnsFalseAndDoesNothingWhenDisabled() {
        let manager = TokenManager(enabled: false, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        let didHandle = manager.handleTokenRefreshResponse(.failure(Self.makeNetworkError()))

        expect(didHandle) == false
        expect(reportedResult).to(beNil())
    }

    func testHandleTokenRefreshResponseSavesTokensAndReturnsTrueOnSuccess() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        let didHandle = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse(
            accessToken: "new-access",
            idToken: "new-id",
            refreshToken: "new-refresh"
        )))

        expect(didHandle) == true
        expect(manager.currentAccessToken) == "new-access"
        expect(manager.currentIDToken) == "new-id"
        expect(manager.currentRefreshToken) == "new-refresh"

        // a successful refresh reports the new access token via `reportTokenUpdate`
        guard case let .success(reportedAccessToken) = reportedResult else {
            fail("Expected .success, got \(String(describing: reportedResult))")
            return
        }
        expect(reportedAccessToken) == "new-access"
    }

    func testHandleTokenRefreshResponseReportsTheErrorAndReturnsFalseOnFailure() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentAccessToken = "old-access"
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }
        let networkError = Self.makeNetworkError()

        let didHandle = manager.handleTokenRefreshResponse(.failure(networkError))

        expect(didHandle) == false
        // a failed refresh should not clear out whatever access token was already stored
        expect(manager.currentAccessToken) == "old-access"

        guard case let .failure(reportedError) = reportedResult else {
            fail("Expected .failure, got \(String(describing: reportedResult))")
            return
        }
        expect(reportedError).to(matchError(networkError.asPublicError))
    }

    func testHandleTokenRefreshResponseReportsAFailureToSaveTheTokens() {
        self.storage.identifiersFailingToSave = [Self.tokensIdentifier]
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        let didHandle = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse(
            accessToken: "new-access",
            idToken: "new-id",
            refreshToken: "new-refresh"
        )))

        // the refresh succeeded, so the waiting requests are still retried
        expect(didHandle) == true
        expect(reportedResult?.error).toNot(beNil())
    }

    func testHandleTokenRefreshResponseReportsAnErrorWhenTheResponseIsNotSuccessful() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }
        let response = VerifiedHTTPResponse<TokenResponse>(
            httpStatusCode: .unauthorized,
            responseHeaders: [:],
            body: TokenResponse(accessToken: "access-token",
                                idToken: "id-token",
                                refreshToken: "refresh-token",
                                scope: "openid",
                                expiresIn: 3600),
            verificationResult: .notRequested,
            isLoadShedderResponse: false,
            isFallbackUrlResponse: false
        )

        let didHandle = manager.handleTokenRefreshResponse(.success(response))

        expect(didHandle) == false
        guard case .failure = reportedResult else {
            fail("Expected .failure, got \(String(describing: reportedResult))")
            return
        }
    }

    func testHandleTokenRefreshResponseNotifiesDuplicateRequestHandlersOnFailure() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.currentRefreshToken = "current-refresh-token"

        _ = manager.tokenRefreshRequest(for: Self.makeRequest(), response: Self.unauthorizedResponse) { _ in }
        var duplicateResult: Bool?
        _ = manager.tokenRefreshRequest(for: Self.makeRequest(path: .getOfferings(appUserID: "user")),
                                        response: Self.unauthorizedResponse) { wasSuccessful in
            duplicateResult = wasSuccessful
        }

        _ = manager.handleTokenRefreshResponse(.failure(Self.makeNetworkError()))

        expect(duplicateResult) == false
    }

    // MARK: - User changes during a token refresh

    func testRefreshThatFinishesAfterAUserChangeDoesNotOverwriteTheNewUsersTokens() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.userProvider.mockAppUserID = "user-a"
        manager.saveTokens(refreshToken: "a-refresh", accessToken: "a-access", idToken: "a-id", for: "user-a")

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }
        expect(Self.isRefresh(action)) == true

        // logIn finishes on another lane before the refresh response arrives
        manager.saveTokens(refreshToken: "b-refresh", accessToken: "b-access", idToken: "b-id", for: "user-b")
        self.userProvider.mockAppUserID = "user-b"

        let didHandle = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse(
            accessToken: "a-access-new",
            idToken: "a-id-new",
            refreshToken: "a-refresh-new"
        )))

        expect(didHandle) == false
        expect(manager.currentAccessToken) == "b-access"
        expect(manager.currentIDToken) == "b-id"
        expect(manager.currentRefreshToken) == "b-refresh"
    }

    func testRefreshThatFinishesAfterAUserChangeSavesTheTokensForTheUserItStartedFor() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.userProvider.mockAppUserID = "user-a"
        manager.currentRefreshToken = "a-refresh"

        _ = manager.tokenRefreshRequest(for: Self.makeRequest(), response: Self.unauthorizedResponse) { _ in }
        self.userProvider.mockAppUserID = "user-b"

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse(
            accessToken: "a-access-new",
            idToken: "a-id-new",
            refreshToken: "a-refresh-new"
        )))

        // the refresh rotated A's refresh token, so A must keep the new one
        self.userProvider.mockAppUserID = "user-a"
        expect(manager.currentAccessToken) == "a-access-new"
        expect(manager.currentIDToken) == "a-id-new"
        expect(manager.currentRefreshToken) == "a-refresh-new"
    }

    func testRefreshThatFinishesAfterAUserChangeFailsTheWaitingRequestsAndReportsNothing() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.userProvider.mockAppUserID = "user-a"
        manager.currentRefreshToken = "a-refresh"
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        _ = manager.tokenRefreshRequest(for: Self.makeRequest(), response: Self.unauthorizedResponse) { _ in }
        var duplicateResult: Bool?
        _ = manager.tokenRefreshRequest(for: Self.makeRequest(path: .getOfferings(appUserID: "user-a")),
                                        response: Self.unauthorizedResponse) { wasSuccessful in
            duplicateResult = wasSuccessful
        }
        self.userProvider.mockAppUserID = "user-b"

        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        expect(duplicateResult) == false
        expect(reportedResult).to(beNil())
    }

    func testFailedRefreshThatFinishesAfterAUserChangeReportsNothing() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.userProvider.mockAppUserID = "user-a"
        manager.currentRefreshToken = "a-refresh"
        var reportedResult: Result<String?, PublicError>?
        manager.reportTokenUpdate = { reportedResult = $0 }

        _ = manager.tokenRefreshRequest(for: Self.makeRequest(), response: Self.unauthorizedResponse) { _ in }
        self.userProvider.mockAppUserID = "user-b"

        let didHandle = manager.handleTokenRefreshResponse(.failure(Self.makeNetworkError()))

        expect(didHandle) == false
        expect(reportedResult).to(beNil())
    }

    func testRefreshCanStartAgainAfterAResponseIsDroppedForAUserChange() {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        self.userProvider.mockAppUserID = "user-a"
        manager.currentRefreshToken = "a-refresh"

        _ = manager.tokenRefreshRequest(for: Self.makeRequest(), response: Self.unauthorizedResponse) { _ in }
        self.userProvider.mockAppUserID = "user-b"
        manager.currentRefreshToken = "b-refresh"
        _ = manager.handleTokenRefreshResponse(.success(Self.makeTokenResponse()))

        let action = manager.tokenRefreshRequest(for: Self.makeRequest(),
                                                 response: Self.unauthorizedResponse) { _ in }

        guard case let .refresh(refreshRequest) = action else {
            fail("Expected .refresh, got \(action)")
            return
        }
        let body = refreshRequest.requestBody as? TokenRefreshOperation.Body
        expect(body?.refreshToken) == "b-refresh"
    }

}

extension TokenManagerTests {

    /// Builds an unsigned (`alg: "none"`) JWT string with the given payload, suitable for exercising
    /// `TokenManager`'s ID-token-derived properties, which don't validate the JWT's signature.
    static func makeIDToken(amr: [String]? = nil, payload: [String: Any] = [:]) throws -> String {
        var payload = payload
        if let amr {
            payload["amr"] = amr
        }
        return try Self.makeToken(header: ["alg": "none", "typ": "JWT"], payload: payload)
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// An ID token whose expiration is `interval` away from ``now``.
    static func makeIDToken(expiringIn interval: TimeInterval) throws -> String {
        return try Self.makeIDToken(payload: ["exp": Self.now.addingTimeInterval(interval).timeIntervalSince1970])
    }

    func makeManager(now: Date) -> TokenManager {
        return TokenManager(enabled: true, storage: self.storage, dateProvider: MockDateProvider(stubbedNow: now))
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

    // MARK: - Test helpers for `authorizationHeaders`/`tokenRefreshRequest`/`handleTokenRefreshResponse`

    static var mockURL: URL {
        // swiftlint:disable:next force_unwrapping
        URL(string: "https://api.revenuecat.com/v1/subscribers/user")!
    }

    static var unauthorizedResponse: HTTPURLResponse? {
        HTTPURLResponse(url: Self.mockURL, statusCode: 401, httpVersion: nil, headerFields: nil)
    }

    static var successResponse: HTTPURLResponse? {
        HTTPURLResponse(url: Self.mockURL, statusCode: 200, httpVersion: nil, headerFields: nil)
    }

    /// Builds a minimal `HTTPClient.Request` for exercising `TokenManager` methods that take one,
    /// without needing to spin up a full `HTTPClient`.
    static func makeRequest(path: HTTPRequest.Path = .getCustomerInfo(appUserID: "user")) -> HTTPClient.Request {
        let httpRequest = HTTPRequest(method: .get, path: path)
        return HTTPClient.Request(httpRequest: httpRequest,
                                  authHeaders: [:],
                                  defaultHeaders: [:],
                                  verificationMode: .disabled,
                                  preferIAMPath: false,
                                  internalSettings: DangerousSettings.Internal.default,
                                  completionHandler: { (_: VerifiedHTTPResponse<Data>.Result) in })
    }

    static func makeTokenResponse(
        accessToken: String = "access-token",
        idToken: String? = "id-token",
        refreshToken: String? = "refresh-token"
    ) -> VerifiedHTTPResponse<TokenResponse> {
        return VerifiedHTTPResponse<TokenResponse>(
            httpStatusCode: .success,
            responseHeaders: [:],
            body: TokenResponse(accessToken: accessToken,
                                idToken: idToken,
                                refreshToken: refreshToken,
                                scope: "openid",
                                expiresIn: 3600),
            verificationResult: .notRequested,
            isLoadShedderResponse: false,
            isFallbackUrlResponse: false
        )
    }

    static let dpopKeyIdentifiers: Set<String> = [
        KeychainDPoPStrategy.storageIdentifier,
        SecureEnclaveDPoPStrategy.storageIdentifier
    ]

    static let tokensIdentifier = "RC-tokens-test-user"
    static let legacyIdentifiers = ["RC-refresh-test-user", "RC-access-test-user", "RC-id-test-user"]

    /// Saves "test-user"'s tokens as separate items, the way they were saved before being combined.
    private func seedLegacyTokens() {
        self.storage.storedItems["RC-refresh-test-user"] = Data("legacy-refresh".utf8)
        self.storage.storedItems["RC-access-test-user"] = Data("legacy-access".utf8)
        self.storage.storedItems["RC-id-test-user"] = Data("legacy-id".utf8)
    }

    private func makeManagerWithTokensBoundToAnotherKey() throws -> TokenManager {
        let manager = TokenManager(enabled: true, storage: self.storage)
        manager.currentUserProvider = self.userProvider
        manager.saveTokens(refreshToken: "refresh",
                           accessToken: try Self.makeBoundAccessToken(),
                           idToken: "id",
                           for: "test-user")
        return manager
    }

    /// Runs `action` the first time the DPoP key is read, which is while a bound token is being checked.
    private func onceWhileLoadingTheDPoPKey(_ action: @escaping () -> Void) {
        self.storage.onReadItem = { [storage] identifier in
            guard Self.dpopKeyIdentifiers.contains(identifier) else { return }
            storage?.onReadItem = nil
            action()
        }
    }

    /// An access token bound to `manager`'s DPoP key, using a thumbprint computed independently of the SDK.
    static func makeAccessToken(boundTo manager: TokenManager) throws -> String {
        let headers = try manager.authorizationHeaders(for: Self.makeRequest(path: .tokenLogin), url: Self.mockURL)
        let proof = try JWT(from: try XCTUnwrap(headers[HTTPClient.RequestHeader.dpop.rawValue]))
        let jwk = try XCTUnwrap(proof.header["jwk"] as? [String: String])
        let xCoordinate = try XCTUnwrap(jwk["x"])
        let yCoordinate = try XCTUnwrap(jwk["y"])

        // RFC 7638: the required members in lexicographic order, with no whitespace
        let canonicalJWK = #"{"crv":"P-256","kty":"EC","x":"\#(xCoordinate)","y":"\#(yCoordinate)"}"#
        let thumbprint = Data(canonicalJWK.utf8).sha256.base64URLEncodedString

        return try Self.makeToken(header: ["alg": "none"], payload: ["cnf": ["jkt": thumbprint]])
    }

    /// An access token bound to a key no `TokenManager` has.
    static func makeBoundAccessToken() throws -> String {
        return try Self.makeToken(header: ["alg": "none"], payload: ["cnf": ["jkt": "key-thumbprint"]])
    }

    static func makeNetworkError() -> NetworkError {
        return NetworkError.networkError(NSError(domain: "TokenManagerTests", code: 401))
    }

    static func isNoAction(_ action: TokenManager.TokenRefreshAction) -> Bool {
        if case .noAction = action { return true }
        return false
    }

    static func isRefresh(_ action: TokenManager.TokenRefreshAction) -> Bool {
        if case .refresh = action { return true }
        return false
    }

}
