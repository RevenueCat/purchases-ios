//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  HTTPClientDPoPTests.swift
//
//  Created by Dave DeLong on 11/9/26.

import Nimble
import OHHTTPStubs
import OHHTTPStubsSwift
import XCTest

@testable @_spi(Internal) import RevenueCat

final class HTTPClientDPoPTests: BaseHTTPClientTests<MockETagManager, HTTPRequestTimeoutManager> {

    private var userProvider: MockCurrentUserProvider!

    override func setUpWithError() throws {
        self.eTagManager = MockETagManager()
        self.timeoutManager = HTTPRequestTimeoutManager(
            networkTimeout: .default,
            dateProvider: MockCurrentDateProvider()
        )

        self.userProvider = MockCurrentUserProvider(mockAppUserID: "test-user")
        let tokenManager = TokenManager(enabled: true, storage: MockSecureItemStorage())
        tokenManager.currentUserProvider = self.userProvider
        tokenManager.currentAccessToken = try TokenManagerTests.makeAccessToken(boundTo: tokenManager)
        self.tokenManager = tokenManager

        try super.setUpWithError()
    }

    func testProofIsBoundToTheURLTheRequestIsSentTo() throws {
        let pathComponent = "/a/\(UUID().uuidString)/b"
        let path = HTTPRequest.Path(name: "test",
                                    authenticated: true,
                                    etagBehavior: .send,
                                    supportsSignatureVerification: true,
                                    needsNonceForSigning: true,
                                    pathComponent: pathComponent)
        let request = HTTPRequest(method: .get, path: path)

        let host = try XCTUnwrap(SystemInfo.apiBaseURL.host)

        let sentRequest: URLRequest? = waitUntilValue { completion in
            stub(condition: isHost(host)) { request in
                completion(request)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        let headers = try XCTUnwrap(sentRequest?.allHTTPHeaderFields)
        let proof = try JWT(from: try XCTUnwrap(headers[HTTPClient.RequestHeader.dpop.rawValue]))
        let expectedHTU = try XCTUnwrap(sentRequest?.url?.absoluteString)

        expect(headers[HTTPClient.RequestHeader.authorization.rawValue]).to(beginWith("DPoP "))
        expect(proof.payload["htm"] as? String) == "GET"
        expect(proof.payload["htu"] as? String) == expectedHTU
        expect(expectedHTU).to(contain(pathComponent))
    }

    func testRequestFailsWithoutBeingSentWhenTheProofCannotBeCreated() throws {
        // a fresh TokenManager, since the one from setUp already has its key
        let storage = MockSecureItemStorage()
        storage.identifiersFailingToSave = TokenManagerTests.dpopKeyIdentifiers
        let tokenManager = TokenManager(enabled: true, storage: storage)
        tokenManager.currentUserProvider = self.userProvider
        tokenManager.currentAccessToken = try TokenManagerTests.makeBoundAccessToken()
        self.tokenManager = tokenManager
        self.client = self.createClient()

        let request = HTTPRequest(method: .get, path: .getCustomerInfo(appUserID: "test-user"))
        let requestWasSent: Atomic<Bool> = false
        let host = try XCTUnwrap(SystemInfo.apiBaseURL.host)

        stub(condition: isHost(host)) { _ in
            requestWasSent.value = true
            return .emptySuccessResponse()
        }

        let result: EmptyResponse? = waitUntilValue { completion in
            self.client.perform(request) { (response: EmptyResponse) in completion(response) }
        }

        expect(result?.error).toNot(beNil())
        expect(requestWasSent.value) == false
    }

    func testRequestsQueuedBehindARequestWithoutAProofStillRun() throws {
        let storage = MockSecureItemStorage()
        storage.identifiersFailingToSave = TokenManagerTests.dpopKeyIdentifiers
        let tokenManager = TokenManager(enabled: true, storage: storage)
        tokenManager.currentUserProvider = self.userProvider
        tokenManager.currentAccessToken = try TokenManagerTests.makeBoundAccessToken()
        self.tokenManager = tokenManager
        self.client = self.createClient()

        let failingRequest = HTTPRequest(method: .get, path: .getCustomerInfo(appUserID: "test-user"))
        // an unauthenticated request, which needs no proof
        let queuedRequest = HTTPRequest(method: .post([:]), path: .health)
        let host = try XCTUnwrap(SystemInfo.apiBaseURL.host)

        stub(condition: isHost(host)) { _ in .emptySuccessResponse() }

        let result: EmptyResponse? = waitUntilValue { completion in
            self.client.perform(failingRequest) { (_: EmptyResponse) in }
            self.client.perform(queuedRequest) { (response: EmptyResponse) in completion(response) }
        }

        // before the fix, the queued request never ran, so this timed out
        expect(result).toNot(beNil())
    }

    func testRetriedRequestsGetAFreshProof() throws {
        let request = HTTPRequest(method: .get, path: .getCustomerInfo(appUserID: "test-user"), isRetryable: true)
        let proofIdentifiers: Atomic<[String]> = .init([])
        let host = try XCTUnwrap(SystemInfo.apiBaseURL.host)

        stub(condition: isHost(host)) { request in
            let proof = request.allHTTPHeaderFields?[HTTPClient.RequestHeader.dpop.rawValue]
            let jti = proof.flatMap { try? JWT(from: $0) }?.payload["jti"] as? String
            let count = proofIdentifiers.modify { identifiers in
                identifiers.append(jti ?? "")
                return identifiers.count
            }

            guard count > 1 else {
                return HTTPStubsResponse(data: Data(),
                                         statusCode: Int32(HTTPStatusCode.tooManyRequests.rawValue),
                                         headers: [HTTPClient.ResponseHeader.retryAfter.rawValue: "0"])
            }
            return .emptySuccessResponse()
        }

        waitUntil { completion in
            self.client.perform(request) { (_: EmptyResponse) in completion() }
        }

        expect(proofIdentifiers.value).to(haveCount(2))
        expect(proofIdentifiers.value).toNot(contain(""))
        expect(Set(proofIdentifiers.value)).to(haveCount(2))
    }

}
