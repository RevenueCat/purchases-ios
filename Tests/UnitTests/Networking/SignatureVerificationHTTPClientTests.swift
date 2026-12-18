//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  SignatureVerificationHTTPClientTests.swift
//
//  Created by Nacho Soto on 3/13/23.

import Nimble
import OHHTTPStubs
import OHHTTPStubsSwift
import XCTest

@testable import RevenueCat

// swiftlint:disable type_name

class BaseSignatureVerificationHTTPClientTests: BaseHTTPClientTests<ETagManager, HTTPRequestTimeoutManager> {

    private var suiteName: String!
    fileprivate var largeItemCache: SynchronizedLargeItemCache!

    override func setUpWithError() throws {
        // Note: these tests use the real `ETagManager` and `HTTPRequestTimeoutManager`
        self.suiteName = UUID().uuidString
        self.largeItemCache = SynchronizedLargeItemCache(
            cache: FileManager.default,
            basePath: self.suiteName
        )
        self.eTagManager = ETagManager(largeItemCache: largeItemCache)
        self.tokenManager = TokenManager(enabled: false, storage: Keychain(access: nil))
        self.timeoutManager = HTTPRequestTimeoutManager(networkTimeout: .default)

        try super.setUpWithError()
    }

    override func tearDown() {
        largeItemCache.clear()
        largeItemCache = nil
        self.suiteName = nil
        super.tearDown()
    }

    fileprivate static let path: HTTPRequest.Path = .mockPath
    fileprivate static let eTag = "etag"
    fileprivate static let eTag2 = "etag2"
    fileprivate static let sampleSignature = "signature"
    fileprivate static let date1 = Date().addingTimeInterval(-30000000)
    fileprivate static let date2 = Date().addingTimeInterval(-1000000)

}

final class SignatureVerificationHTTPClientTests: BaseSignatureVerificationHTTPClientTests {

    func testAutomaticallyAddsNonceIfRequired() {
        self.changeClient(.informational)

        let request = HTTPRequest(method: .get, path: .getCustomerInfo(appUserID: "user"))

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        expect(headers).toNot(beEmpty())
        expect(headers?.keys).to(contain(HTTPClient.RequestHeader.nonce.rawValue))
        expect(headers?[HTTPClient.RequestHeader.nonce.rawValue]).toNot(beNil())
    }

    func testRequestIncludesRandomNonce() throws {
        let request = HTTPRequest.createWithResponseVerification(method: .get, path: Self.path)

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        expect(headers).toNot(beEmpty())
        expect(headers?.keys).to(contain(HTTPClient.RequestHeader.nonce.rawValue))
        expect(headers?[HTTPClient.RequestHeader.nonce.rawValue]) == request.nonce?.base64EncodedString()
    }

    func testFailedVerificationIfResponseContainsNoSignature() {
        self.changeClient(.informational)
        self.mockResponse()

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .get, path: Self.path)
        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
        expect(self.signing.requests).to(beEmpty())

        self.logger.verifyMessageWasLogged(
            Strings.signing.signature_was_requested_but_not_provided(request),
            level: .warn
        )
    }

    func testFailedVerificationIfResponseContainsNoSignatureForEndpointWithStaticSignature() {
        // This test relies on a path with static signatures
        let path: HTTPRequest.Path = .getOfferings(appUserID: "test")
        expect(path.supportsSignatureVerification) == true
        expect(path.needsNonceForSigning) == false

        self.changeClient(.informational)
        self.mockResponse(path: path,
                          signature: nil,
                          requestDate: nil)

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .init(method: .get, path: path)
        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
        expect(self.signing.requests).to(beEmpty())

        self.logger.verifyMessageWasLogged(
            Strings.signing.signature_was_requested_but_not_provided(request),
            level: .warn
        )
    }

    func testHeadersAreCaseInsensitive() {
        self.changeClient(.informational)

        stub(condition: isPath(Self.path)) { _ in
            return .init(data: Data(),
                         statusCode: .success,
                         headers: [
                            "x-signature": "signature",
                            "x-revenuecat-request-time": String(Date().millisecondsSince1970)
                         ])
        }

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .get, path: Self.path)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
    }

    func testSignatureNotRequested() {
        self.changeClient(.disabled)
        self.mockResponse()

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path), completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .notRequested

        expect(self.signing.requests).to(beEmpty())
    }

    func testVerifiedCachedResponseWithNotRequestedVerificationResponse() throws {
        self.changeClient(.disabled)

        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: try cachedResponse.jsonEncodedData,
                validationTime: Self.date1,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(self.signing.requests).to(beEmpty())

        expect(response).to(beSuccess())
        expect(response?.value?.body.data) == cachedResponse.data
        expect(response?.value?.body.requestDate).to(beCloseToDate(Self.date2))
        expect(response?.value?.verificationResult) == .notRequested
    }

    func testPostRequestWithPostParametersHeader() throws {
        self.changeClient(.informational)

        let body = BodyWithSignature(key1: "a", key2: "b")

        let request = HTTPRequest(method: .post(body), path: .mockPath)

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        let header = try XCTUnwrap(headers?[HTTPClient.RequestHeader.postParameters.rawValue] as? String)
        expect(header) == "key1,key2:sha256:59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138"
    }

    func testRequestWithHeaderParametersHash() throws {
        self.changeClient(.informational)
        self.systemInfo.stubbedIsSandbox = true

        let request = HTTPRequest(method: .get, path: .mockPath)

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        let header = try XCTUnwrap(headers?[HTTPClient.RequestHeader.headerParametersForSignature.rawValue] as? String)
        expect(header) == "X-Is-Sandbox:sha256:b5bea41b6c623f7c09f1bf24dcae58ebab3c0cdd90ad966bc43a45b44867e12b"
    }

    func testEndpointsWithStaticSignatureDoNotIncludeHeaderParameterHash() throws {
        self.changeClient(.informational)

        let request = HTTPRequest(method: .get, path: .getOfferings(appUserID: "test"))

        let result: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        let headers = try XCTUnwrap(result)
        expect(headers.keys).toNot(contain(HTTPClient.RequestHeader.headerParametersForSignature.rawValue))
    }

    func testPostRequestContainsBothHashHeaders() throws {
        self.changeClient(.informational)
        self.systemInfo.stubbedIsSandbox = true

        let body = BodyWithSignature(key1: "a", key2: "b")

        let request = HTTPRequest(method: .post(body), path: .mockPath)

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        let post = try XCTUnwrap(headers?[HTTPClient.RequestHeader.postParameters.rawValue] as? String)
        let header = try XCTUnwrap(headers?[HTTPClient.RequestHeader.headerParametersForSignature.rawValue] as? String)
        expect(post) == "key1,key2:sha256:59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138"
        expect(header) == "X-Is-Sandbox:sha256:b5bea41b6c623f7c09f1bf24dcae58ebab3c0cdd90ad966bc43a45b44867e12b"
    }

    func testDisableHeaderSignatureVerification() throws {
        self.changeClient(.informational, disableHeaderSignatureVerification: true)

        let request = HTTPRequest(method: .get, path: .mockPath)

        let headers: [String: String]? = waitUntilValue { completion in
            stub(condition: isPath(request.path)) { request in
                completion(request.allHTTPHeaderFields)
                return .emptySuccessResponse()
            }

            self.client.perform(request) { (_: EmptyResponse) in }
        }

        expect(try XCTUnwrap(headers).keys)
            .toNot(contain(HTTPClient.RequestHeader.headerParametersForSignature.rawValue))
    }

}

final class InformationalSignatureVerificationHTTPClientTests: BaseSignatureVerificationHTTPClientTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.changeClient(.informational)
    }

    func testValidSignature() throws {
        let body = "body".asData

        self.mockResponse(signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .get, path: Self.path)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.message) == body
        expect(signingRequest.parameters.nonce) == request.nonce
        expect(signingRequest.parameters.requestDate) == Self.date2.millisecondsSince1970
        expect(signingRequest.signature) == Self.sampleSignature
        expect(signingRequest.publicKey).toNot(beNil())
    }

    func testValidRemoteConfigSignatureUsesConfigPayloadAsSignedMessage() throws {
        let config = "config".asData
        let body = Self.rcContainer(config: config, contentElements: ["content".asData])
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(response?.value?.body).toNot(beNil())

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.message) == config
        expect(signingRequest.parameters.nonce).toNot(beNil())
        expect(signingRequest.parameters.requestBody).to(beNil())
        expect(signingRequest.parameters.requestDate) == Self.date2.millisecondsSince1970
        expect(signingRequest.signature) == Self.sampleSignature
    }

    func testValidRemoteConfigSignatureUsesDecodedConfigPayloadAsSignedMessage() throws {
        let config = Data(repeating: UInt8(ascii: "c"), count: 2048)
        let body = try RCContainerTestData.compressedContainer(
            config: config,
            configEncoding: .gzip,
            contentElements: [(payload: "content".asData, encoding: .none)]
        )
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests.onlyElement?.parameters.message) == config
    }

    func testValidRemoteConfigSignatureIgnoresCompressedInlineContentElements() throws {
        let config = "config".asData
        let content = Data(repeating: UInt8(ascii: "b"), count: 2048)
        let body = try RCContainerTestData.compressedContainer(
            config: config,
            contentElements: [(payload: content, encoding: .gzip)]
        )
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests.onlyElement?.parameters.message) == config
    }

    func testRemoteConfigSignatureIncludesETagIfBackendSendsIt() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          eTag: Self.eTag,
                          body: Self.rcContainer())
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(self.signing.requests.onlyElement?.parameters.etag) == Self.eTag
    }

    func testRemoteConfigNoContentResponseVerifiesRequestContextWithEmptyResponseMessage() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: "not an RC Container".asData,
                          statusCode: .noContent)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body).to(beNil())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == Data()
        expect(self.signing.requests.onlyElement?.parameters.nonce).toNot(beNil())
        expect(self.signing.requests.onlyElement?.parameters.requestBody).to(beNil())
    }

    func testRemoteConfigNoContentResponseWithDisabledVerificationIsNotRequested() throws {
        self.changeClient(.disabled)
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: nil,
                          requestDate: nil,
                          body: Data(),
                          statusCode: .noContent)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body).to(beNil())
        expect(response?.value?.verificationResult) == .notRequested
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigNoContentResponseMissingSignatureReturnsFailedVerification() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: nil,
                          requestDate: Self.date2,
                          body: Data(),
                          statusCode: .noContent)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body).to(beNil())
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigNoContentResponseMissingSignatureFailsInEnforcedMode() throws {
        self.changeClientToEnforced()
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: nil,
                          requestDate: Self.date2,
                          body: Data(),
                          statusCode: .noContent)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(
                path: HTTPRequest.Path.remoteConfig(domain: "app"),
                code: .noContent
            )))
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigNoContentResponseInvalidSignatureReturnsFailedVerification() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: Data(),
                          statusCode: .noContent)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body).to(beNil())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == Data()
        expect(self.signing.requests.onlyElement?.parameters.nonce).toNot(beNil())
    }

    func testRemoteConfigNoContentResponseInvalidSignatureFailsInEnforcedMode() throws {
        self.changeClientToEnforced()
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: Data(),
                          statusCode: .noContent)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(
                path: HTTPRequest.Path.remoteConfig(domain: "app"),
                code: .noContent
            )))
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == Data()
        expect(self.signing.requests.onlyElement?.parameters.nonce).toNot(beNil())
    }

    func testFallbackConfigSignatureUsesRawJSONPayloadWithoutNonceOrRequestBody() throws {
        let body = Self.remoteConfigFallbackBody
        self.mockResponse(path: HTTPRequest.Path.remoteConfigFallback(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<RemoteConfiguration>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigFallbackRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.message) == body
        expect(signingRequest.parameters.nonce).to(beNil())
        expect(signingRequest.parameters.requestBody).to(beNil())
        expect(signingRequest.parameters.requestDate) == Self.date2.millisecondsSince1970
        expect(signingRequest.signature) == Self.sampleSignature
    }

    func testFallbackConfigSignatureIncludesETagIfBackendSendsIt() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfigFallback(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          eTag: Self.eTag,
                          body: Self.remoteConfigFallbackBody)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<RemoteConfiguration>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigFallbackRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(self.signing.requests.onlyElement?.parameters.etag) == Self.eTag
    }

    func testFallbackConfigInvalidSignatureReturnsFailedVerification() throws {
        let body = Self.remoteConfigFallbackBody
        self.mockResponse(path: HTTPRequest.Path.remoteConfigFallback(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<RemoteConfiguration>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigFallbackRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == body
        expect(self.signing.requests.onlyElement?.parameters.nonce).to(beNil())
        expect(self.signing.requests.onlyElement?.parameters.requestBody).to(beNil())
    }

    func testFallbackConfigInvalidSignatureFailsInEnforcedMode() throws {
        self.changeClientToEnforced()
        self.mockResponse(path: HTTPRequest.Path.remoteConfigFallback(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: Self.remoteConfigFallbackBody)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<RemoteConfiguration>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigFallbackRequest, completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(
                path: HTTPRequest.Path.remoteConfigFallback(domain: "app"),
                code: .success
            )))
        expect(self.signing.requests).to(haveCount(1))
    }

    func testRemoteConfigSignaturePayloadMissingBodyThrowsMissingBodyError() {
        let provider = RemoteConfigSignatureContextProvider()

        XCTAssertThrowsError(try provider.responsePayloadForSignature(from: nil, statusCode: .success)) { error in
            expect(error as? RCContainer.Parser.FormatError) == .missingBody
        }
    }

    func testRemoteConfigInvalidResponsePayloadReturnsFailureReason() {
        self.mockResponse(
            path: HTTPRequest.Path.remoteConfig(domain: "app"),
            signature: Self.sampleSignature,
            requestDate: Self.date2,
            body: "not an RC Container".asData
        )

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.invalidResponsePayload)
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigMissingSignatureTakesPrecedenceOverInvalidResponsePayload() {
        self.mockResponse(
            path: HTTPRequest.Path.remoteConfig(domain: "app"),
            signature: nil,
            requestDate: Self.date2,
            body: "not an RC Container".asData
        )

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigMissingRequestTimeTakesPrecedenceOverInvalidResponsePayload() {
        self.mockResponse(
            path: HTTPRequest.Path.remoteConfig(domain: "app"),
            signature: Self.sampleSignature,
            requestDate: nil,
            body: "not an RC Container".asData
        )

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.missingRequestTime)
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigMissingSignatureReturnsFailedVerification() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: nil,
                          requestDate: Self.date2,
                          body: Self.rcContainer())
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigMissingSignatureFailsInEnforcedMode() throws {
        self.changeClientToEnforced()
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: nil,
                          requestDate: Self.date2,
                          body: Self.rcContainer())
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(
                path: HTTPRequest.Path.remoteConfig(domain: "app"),
                code: .success
            )))
        expect(self.signing.requests).to(beEmpty())
    }

    func testRemoteConfigInvalidSignatureReturnsFailedVerification() throws {
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: Self.rcContainer())
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
        expect(self.signing.requests).to(haveCount(1))
    }

    func testRemoteConfigInvalidSignatureFailsInEnforcedMode() throws {
        self.changeClientToEnforced()
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: Self.rcContainer())
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(
                path: HTTPRequest.Path.remoteConfig(domain: "app"),
                code: .success
            )))
        expect(self.signing.requests).to(haveCount(1))
    }

    func testRemoteConfigConfigChecksumMismatchStillVerifiesConfigPayload() throws {
        let config = "config".asData
        let body = Self.rcContainer(
            config: config,
            checksumOverride: { index, data in
                let checksum = RCContainerTestData.checksum(for: data)
                return index == 0 ? Array(checksum.reversed()) : checksum
            }
        )
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == config
        expect(self.signing.requests.onlyElement?.parameters.nonce).toNot(beNil())
    }

    func testRemoteConfigCorruptedContentElementDoesNotAffectSignedMessage() throws {
        let config = "config".asData
        let content = "content".asData
        var body = Self.rcContainer(config: config, contentElements: [content])
        body[Self.contentPayloadOffset(config: config)] = UInt8(ascii: "x")
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == config
    }

    func testPerformRequestOverridesVerificationMode() throws {
        self.mockPath(statusCode: .success, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: .logIn),
                                with: Signing.verificationMode(with: .informational),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

    func testValidSignatureWithETagResponse() throws {
        let body = "body".asData

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date1,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: body,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .get, path: Self.path)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(response?.value?.body) == body

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.message).to(beNil())
        expect(signingRequest.parameters.nonce) == request.nonce
        expect(signingRequest.parameters.requestDate) == Self.date1.millisecondsSince1970
        expect(signingRequest.parameters.requestHeaders.keys).to(contain(HTTPRequest.headersToSign.map(\.rawValue)))
        expect(signingRequest.signature) == Self.sampleSignature
        expect(signingRequest.publicKey).toNot(beNil())
    }

    func testValidSignatureForPostRequest() throws {
        let responseContent = "response".asData
        let requestBody = BodyWithSignature(key1: "a", key2: "b")

        self.mockResponse(
            signature: Self.sampleSignature,
            requestDate: Self.date1,
            body: responseContent,
            statusCode: .success
        )

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .post(requestBody),
                                                                   path: Self.path)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(response?.value?.body) == responseContent

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.message) == responseContent
        expect(signingRequest.parameters.nonce) == request.nonce
        expect(signingRequest.parameters.requestDate) == Self.date1.millisecondsSince1970
        expect(signingRequest.parameters.requestBody as? BodyWithSignature) == requestBody
        expect(signingRequest.parameters.requestHeaders.keys).to(contain(HTTPRequest.headersToSign.map(\.rawValue)))
        expect(signingRequest.signature) == Self.sampleSignature
        expect(signingRequest.publicKey).toNot(beNil())
    }

    func testWebPurchaseRedemptionSignatureBindsAppUserIDAndRedemptionToken() throws {
        let responseContent = "response".asData
        let requestBody = PostRedeemWebPurchaseOperation.PostData(
            appUserID: "test-user-id",
            redemptionToken: "test-redemption-token"
        )

        self.mockResponse(
            path: HTTPRequest.Path.postRedeemWebPurchase,
            signature: Self.sampleSignature,
            requestDate: Self.date1,
            body: responseContent,
            statusCode: .success
        )

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(
            method: .post(requestBody),
            path: .postRedeemWebPurchase
        )

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified

        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)
        let signingBody = try XCTUnwrap(
            signingRequest.parameters.requestBody as? PostRedeemWebPurchaseOperation.PostData
        )

        expect(signingRequest.parameters.path.relativePath)
            == HTTPRequest.Path.postRedeemWebPurchase.relativePath
        expect(signingRequest.parameters.nonce) == request.nonce
        expect(signingBody.appUserID) == requestBody.appUserID
        expect(signingBody.redemptionToken) == requestBody.redemptionToken
        expect(signingBody.contentForSignature.map(\.key)) == ["app_user_id", "redemption_token"]
        expect(signingBody.contentForSignature.map(\.value)) == ["test-user-id", "test-redemption-token"]
    }

    func testDisabledHeaderSignatureVerification() throws {
        self.changeClient(.informational, disableHeaderSignatureVerification: true)

        let responseContent = "response".asData
        let requestBody = BodyWithSignature(key1: "a", key2: "b")

        self.mockResponse(
            signature: Self.sampleSignature,
            requestDate: Self.date1,
            body: responseContent,
            statusCode: .success
        )

        self.signing.stubbedVerificationResult = .verified

        let request: HTTPRequest = .createWithResponseVerification(method: .post(requestBody),
                                                                   path: Self.path)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(response?.value?.body) == responseContent

        expect(self.signing.requests).to(haveCount(1))
        let signingRequest = try XCTUnwrap(self.signing.requests.onlyElement)

        expect(signingRequest.parameters.requestHeaders).to(beEmpty())
    }

    func testIncorrectSignatureReturnsResponse() throws {
        self.mockPath(statusCode: .success, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
        expect(self.signing.requests).to(haveCount(1))
    }

    func testIncorrectSignatureLogsError() throws {
        let request: HTTPRequest = .createWithResponseVerification(method: .get, path: Self.path)
        self.mockPath(request.path, statusCode: .success, requestDate: Self.date1)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let _: DataResponse? = waitUntilValue { completion in
            self.client.perform(request, completionHandler: completion)
        }

        self.logger.verifyMessageWasLogged(
            Strings.signing.request_failed_verification(request),
            level: .error,
            expectedCount: 1
        )
    }

    func testNotModifiedResponseWithDifferentETagIsRetriedWithoutETag() throws {
        let cachedBody = "cached".asData
        let newBody = "new".asData

        let requestETags = self.mockResponses([
            (statusCode: .success, eTag: Self.eTag, body: cachedBody),
            (statusCode: .notModified, eTag: Self.eTag2, body: .init()),
            (statusCode: .success, eTag: Self.eTag2, body: newBody)
        ])
        self.signing.stubbedVerificationResult = .verified

        let firstResponse = self.performVerifiedRequest()
        expect(firstResponse?.value?.body) == cachedBody

        let response = self.performVerifiedRequest()

        expect(response).to(beSuccess())
        expect(response?.value?.httpStatusCode) == .success
        expect(response?.value?.body) == newBody
        expect(response?.value?.verificationResult) == .verified
        expect(requestETags.value) == ["", Self.eTag, ""]
    }

    func testNotModifiedResponseWithDifferentETagDoesNotReturnCachedResponseAfterRetry() throws {
        let cachedBody = "cached".asData

        let requestETags = self.mockResponses([
            (statusCode: .success, eTag: Self.eTag, body: cachedBody),
            (statusCode: .notModified, eTag: Self.eTag2, body: .init())
        ])
        self.signing.stubbedVerificationResult = .verified

        let firstResponse = self.performVerifiedRequest()
        expect(firstResponse?.value?.body) == cachedBody

        let response = self.performVerifiedRequest()

        expect(response).to(beSuccess())
        expect(response?.value?.httpStatusCode) == .notModified
        expect(response?.value?.body).to(beEmpty())
        expect(requestETags.value) == ["", Self.eTag, ""]
    }

    func testNotModifiedResponseWithoutETagIsRetriedOnlyOnce() throws {
        let requestETags = self.mockResponses([
            (statusCode: .notModified, eTag: nil, body: .init())
        ])
        self.signing.stubbedVerificationResult = .verified

        let response = self.performVerifiedRequest()

        expect(response).to(beSuccess())
        expect(response?.value?.httpStatusCode) == .notModified
        expect(response?.value?.body).to(beEmpty())
        expect(requestETags.value.count) == 2
    }

    func testIgnoresResponseFromETagManagerIfItHadNotBeenVerified() throws {
        self.signing.stubbedVerificationResult = .verified

        self.mockPath(
            statusCode: .success,
            requestDate: Self.date1,
            signature: Self.sampleSignature,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: .init(),
                verificationResult: .notRequested,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        let response: VerifiedHTTPResponse<Data>.Result? = waitUntilValue { completion in
            self.client.perform(
                .createWithResponseVerification(method: .get, path: Self.path),
                completionHandler: completion
            )
        }

        expect(response).toNot(beNil())
        expect(response?.value?.httpStatusCode) == .success
        expect(response?.value?.verificationResult) == .verified
    }

    func testCachedResponseDoesNotUpdateRequestDateIfNewResponseVerificationFails() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body.data) == cachedResponse.data
        expect(response?.value?.body.requestDate).to(beCloseToDate(cachedResponse.requestDate))
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

    func testCachedResponseWithVerifiedResponse() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                validationTime: Self.date1,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        self.signing.stubbedVerificationResult = .verified

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body.data) == cachedResponse.data
        expect(response?.value?.body.requestDate).to(beCloseToDate(Self.date2))
        expect(response?.value?.verificationResult) == .verified
    }

    func testNotModifiedResponseFailedVerification() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                validationTime: Self.date1,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body.data) == cachedResponse.data
        expect(response?.value?.body.requestDate).to(beCloseToDate(cachedResponse.requestDate))
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

    func testCachedResponseUpdatesRequestDateIfNewResponseIsVerified() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .verified

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                validationTime: Self.date1,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body.requestDate).to(beCloseToDate(Self.date2))
        expect(response?.value?.verificationResult) == .verified
    }

    func testCachedResponseWithFailedVerificationAndFailedResponse() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockPath(
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                validationTime: Self.date1,
                verificationResult: .failed,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(self.signing.requests).to(haveCount(1))
        expect(response).to(beSuccess())
        expect(response?.value?.body.requestDate).to(beCloseToDate(Self.date1))
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

    func testNoCachedResponseAndNotVerifiedResponse() throws {
        let path: HTTPRequest.Path = .getCustomerInfo(appUserID: "user")

        self.mockPath(path, statusCode: .success, requestDate: Self.date2, signature: nil)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: path),
                                completionHandler: completion)
        }

        expect(self.signing.requests).to(beEmpty())
        expect(response).to(beSuccess())
        expect(response?.value?.requestDate).to(beCloseToDate(Self.date2))
        expect(response?.value?.verificationResult) == .failed(.missingSignature)
    }

    func testNoCachedResponseAndVerifiedResponse() throws {
        self.mockPath(statusCode: .success, requestDate: Self.date2)
        self.signing.stubbedVerificationResult = .verified

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(self.signing.requests).to(haveCount(1))
        expect(response).to(beSuccess())
        expect(response?.value?.requestDate).to(beCloseToDate(Self.date2))
        expect(response?.value?.verificationResult) == .verified
    }

    func testIgnoredCachedResponseWithFailedVerificationAndFailedResponse() throws {
        let cachedResponse = BodyWithDate(data: "test", requestDate: Self.date1)

        self.mockResponse(
            path: Self.path,
            signature: Self.sampleSignature,
            requestDate: Self.date2,
            body: try cachedResponse.jsonEncodedData,
            statusCode: .success,
            eTagResponse: try .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                validationTime: Self.date1,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: BodyWithDateResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(self.signing.requests).to(haveCount(1))
        expect(response).to(beSuccess())
        expect(response?.value?.body.requestDate).to(beCloseToDate(Self.date1))
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

}

final class EnforcedSignatureVerificationHTTPClientTests: BaseSignatureVerificationHTTPClientTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        self.changeClientToEnforced()
    }

    func testValidSignature() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .verified

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests).to(haveCount(1))
    }

    func testIncorrectSignatureReturnsError() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(path: Self.path, code: .success)))
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testDiagnosticsRetainVerificationResultForEnforcedFailure() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }

        expect(response).to(beFailure())

        // swiftlint:disable:next force_cast
        let diagnosticsTracker = self.diagnosticsTracker as! MockDiagnosticsTracker
        expect(diagnosticsTracker.trackedHttpRequestPerformedParams.value).toEventually(haveCount(1))

        let trackedParameters = diagnosticsTracker.trackedHttpRequestPerformedParams.value.onlyElement
        expect(trackedParameters?.3) == false
        expect(trackedParameters?.4) == -1
        expect(trackedParameters?.6).to(beNil())
        expect(trackedParameters?.7) == .failed(.payloadSignatureMismatch)
        expect(trackedParameters?.8?.millisecondsSince1970) == Self.date1.millisecondsSince1970
    }

    func testPerformRequestOverridesIt() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: .logIn),
                                with: Signing.enforcedVerificationMode(),
                                completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(path: Self.path, code: .success)))
    }

    func testPerformRequestWithDisabledModeOverridesIt() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)

        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                with: .disabled,
                                completionHandler: completion)
        }

        expect(response).to(beSuccess())
    }

    func testFallbackRemoteConfigNotModifiedResponseUsesVerifiedCachedResponse() {
        let path = HTTPRequest.Path.remoteConfigFallback(domain: "app")
        let cachedResponse = "cached fallback config".asData

        self.mockPath(
            path,
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: cachedResponse,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )
        self.signing.stubbedVerificationResult = .verified

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: path), completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.body) == cachedResponse
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message).to(beNil())
        expect(self.signing.requests.onlyElement?.parameters.nonce).to(beNil())
        expect(self.signing.requests.onlyElement?.parameters.requestBody).to(beNil())
        expect(self.signing.requests.onlyElement?.parameters.requestDate) == Self.date2.millisecondsSince1970
        expect(self.signing.requests.onlyElement?.parameters.etag) == Self.eTag
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testDiagnosticsUseCachedResponseCodeForNotModifiedResponse() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let path = HTTPRequest.Path.remoteConfigFallback(domain: "app")
        self.mockPath(
            path,
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: "cached fallback config".asData,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )
        self.signing.stubbedVerificationResult = .verified

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: path), completionHandler: completion)
        }

        expect(response).to(beSuccess())

        // swiftlint:disable:next force_cast
        let diagnosticsTracker = self.diagnosticsTracker as! MockDiagnosticsTracker
        expect(diagnosticsTracker.trackedHttpRequestPerformedParams.value).toEventually(haveCount(1))

        let trackedParameters = diagnosticsTracker.trackedHttpRequestPerformedParams.value.onlyElement
        expect(trackedParameters?.4) == HTTPStatusCode.success.rawValue
        expect(trackedParameters?.6) == .cache
        expect(trackedParameters?.7) == .verified
        expect(trackedParameters?.8?.millisecondsSince1970) == Self.date2.millisecondsSince1970
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testFallbackRemoteConfigNotModifiedResponseWithInvalidSignatureFailsInEnforcedMode() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let path = HTTPRequest.Path.remoteConfigFallback(domain: "app")

        self.mockPath(
            path,
            statusCode: .notModified,
            requestDate: Self.date2,
            eTagResponse: .init(
                eTag: Self.eTag,
                statusCode: .success,
                data: "cached fallback config".asData,
                verificationResult: .verified,
                isLoadShedderResponse: false,
                isFallbackUrlResponse: false
            )
        )
        self.signing.stubbedVerificationResult = .failed(.payloadSignatureMismatch)

        let response: DataResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: path), completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error)
            .to(matchError(NetworkError.signatureVerificationFailed(path: path, code: .success)))
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message).to(beNil())

        // swiftlint:disable:next force_cast
        let diagnosticsTracker = self.diagnosticsTracker as! MockDiagnosticsTracker
        expect(diagnosticsTracker.trackedHttpRequestPerformedParams.value).toEventually(haveCount(1))

        let trackedParameters = diagnosticsTracker.trackedHttpRequestPerformedParams.value.onlyElement
        expect(trackedParameters?.3) == false
        expect(trackedParameters?.4) == -1
        expect(trackedParameters?.6).to(beNil())
        expect(trackedParameters?.7) == .failed(.payloadSignatureMismatch)
        expect(trackedParameters?.8?.millisecondsSince1970) == Self.date2.millisecondsSince1970
    }

    func testFakeSignatureFailuresInEnforcedMode() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)
        self.signing.stubbedVerificationResult = .verified

        self.changeClientToEnforced(forceSignatureFailures: true)

        let response: EmptyResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path), completionHandler: completion)
        }

        expect(response).to(beFailure())
        expect(response?.error) == NetworkError.signatureVerificationFailed(path: Self.path, code: .success)
    }

    func testFakeSignatureFailuresInInformationalMode() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)
        self.signing.stubbedVerificationResult = .verified

        self.changeClient(.informational, forceSignatureFailures: true)

        let response: EmptyResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path), completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .failed(.payloadSignatureMismatch)
    }

    func testRemoteConfigConfigChecksumMismatchVerifiesConfigPayload() throws {
        let config = "config".asData
        let body = Self.rcContainer(
            config: config,
            checksumOverride: { index, data in
                let checksum = RCContainerTestData.checksum(for: data)
                return index == 0 ? Array(checksum.reversed()) : checksum
            }
        )
        self.mockResponse(path: HTTPRequest.Path.remoteConfig(domain: "app"),
                          signature: Self.sampleSignature,
                          requestDate: Self.date2,
                          body: body)
        self.signing.stubbedVerificationResult = .verified

        let response: VerifiedHTTPResponse<Data?>.Result? = waitUntilValue { completion in
            self.client.perform(Self.remoteConfigRequest, completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .verified
        expect(self.signing.requests).to(haveCount(1))
        expect(self.signing.requests.onlyElement?.parameters.message) == config
        expect(self.signing.requests.onlyElement?.parameters.nonce).toNot(beNil())
    }

    func testFakeSignatureFailuresWithDisabledVerification() {
        self.mockResponse(signature: Self.sampleSignature, requestDate: Self.date1)
        self.signing.stubbedVerificationResult = .verified

        self.changeClient(.disabled, forceSignatureFailures: true)

        let response: EmptyResponse? = waitUntilValue { completion in
            self.client.perform(.init(method: .get, path: Self.path), completionHandler: completion)
        }

        expect(response).to(beSuccess())
        expect(response?.value?.verificationResult) == .notRequested
    }

}

// MARK: - Private

private extension BaseSignatureVerificationHTTPClientTests {

    static var remoteConfigRequest: HTTPRequest {
        return .init(
            method: .post(RemoteConfigRequest(fetchContext: .appStart, appUserID: "app-user-id")),
            path: HTTPRequest.Path.remoteConfig(domain: "app")
        )
    }

    static var remoteConfigFallbackRequest: HTTPRequest {
        return .init(
            method: .get,
            path: HTTPRequest.Path.remoteConfigFallback(domain: "app")
        )
    }

    static var remoteConfigFallbackBody: Data {
        return """
        {
          "domain": "app",
          "manifest": "v1.test",
          "active_topics": [],
          "topics": {}
        }
        """.asData
    }

    static func rcContainer(
        config: Data = "config".asData,
        contentElements: [Data] = [],
        checksumOverride: ((Int, Data) -> [UInt8])? = nil
    ) -> Data {
        return RCContainerTestData.container(
            config: config,
            contentElements: contentElements,
            checksumOverride: checksumOverride
        )
    }

    static func contentPayloadOffset(config: Data) -> Data.Index {
        let configPadding = (8 - config.count % 8) % 8
        return RCContainerTestData.headerSize
            + RCContainerTestData.elementHeaderSize
            + config.count
            + configPadding
            + RCContainerTestData.elementHeaderSize
    }

    final func changeClient(
        _ verificationMode: Configuration.EntitlementVerificationMode,
        forceSignatureFailures: Bool = false,
        disableHeaderSignatureVerification: Bool = false
    ) {
        self.createClient(Signing.verificationMode(with: verificationMode),
                          forceSignatureFailures: forceSignatureFailures,
                          disableHeaderSignatureVerification: disableHeaderSignatureVerification)
    }

    final func changeClientToEnforced(forceSignatureFailures: Bool = false) {
        self.createClient(Signing.enforcedVerificationMode(),
                          forceSignatureFailures: forceSignatureFailures)
    }

    private final func createClient(
        _ mode: Signing.ResponseVerificationMode,
        forceSignatureFailures: Bool = false,
        disableHeaderSignatureVerification: Bool = false
    ) {
        self.systemInfo = MockSystemInfo(
            platformInfo: nil,
            finishTransactions: false,
            responseVerificationMode: mode,
            dangerousSettings: .init(
                autoSyncPurchases: true,
                internalSettings: DangerousSettings.Internal(
                    forceSignatureFailures: forceSignatureFailures,
                    disableHeaderSignatureVerification: disableHeaderSignatureVerification
                )
            )
        )
        self.client = self.createClient()
    }

    final func mockResponse() {
        self.mockResponse(signature: nil, requestDate: nil)
    }

    final func mockResponse(
        path: HTTPRequest.Path = BaseSignatureVerificationHTTPClientTests.path,
        signature: String?,
        requestDate: Date?,
        eTag: String? = nil,
        body: Data = .init(),
        statusCode: HTTPStatusCode = .success,
        eTagResponse: ETagManager.Response? = nil
    ) {
        stub(condition: isPath(path)) { [weak self] request in
            let headers: [String: String?] = [
                HTTPClient.ResponseHeader.signature.rawValue: signature,
                HTTPClient.ResponseHeader.eTag.rawValue: eTag,
                HTTPClient.ResponseHeader.requestDate.rawValue: requestDate.map { String($0.millisecondsSince1970) }
            ]

            if let eTagResponse = eTagResponse {
                // swiftlint:disable:next force_try
                try! self?.setETagCache(eTagResponse, for: request)
            }

            return .init(data: body,
                         statusCode: statusCode,
                         headers: headers.compactMapValues { $0 })
        }
    }

    /// Stubs one response per request, repeating the last one.
    /// - Returns: the ETag header of each request received.
    final func mockResponses(
        _ responses: [(statusCode: HTTPStatusCode, eTag: String?, body: Data)]
    ) -> Atomic<[String?]> {
        let requestETags: Atomic<[String?]> = .init([])

        stub(condition: isPath(Self.path)) { request in
            let index = requestETags.modify { eTags -> Int in
                eTags.append(request.value(forHTTPHeaderField: HTTPClient.RequestHeader.eTag.rawValue))
                return min(eTags.count, responses.count) - 1
            }
            let response = responses[index]

            return .init(
                data: response.body,
                statusCode: response.statusCode,
                headers: [
                    HTTPClient.ResponseHeader.signature.rawValue: Self.sampleSignature,
                    HTTPClient.ResponseHeader.eTag.rawValue: response.eTag,
                    HTTPClient.ResponseHeader.requestDate.rawValue: String(Self.date1.millisecondsSince1970)
                ].compactMapValues { $0 }
            )
        }

        return requestETags
    }

    final func performVerifiedRequest() -> DataResponse? {
        return waitUntilValue { completion in
            self.client.perform(.createWithResponseVerification(method: .get, path: Self.path),
                                completionHandler: completion)
        }
    }

    final func mockPath(
        _ path: HTTPRequest.Path = BaseSignatureVerificationHTTPClientTests.path,
        statusCode: HTTPStatusCode,
        requestDate: Date,
        signature: String? = BaseSignatureVerificationHTTPClientTests.sampleSignature,
        eTagResponse: ETagManager.Response? = nil
    ) {
        self.mockResponse(
            path: path,
            signature: signature,
            requestDate: requestDate,
            eTag: Self.eTag,
            body: .init(),
            statusCode: statusCode,
            eTagResponse: eTagResponse
        )
    }

    private func setETagCache(_ response: ETagManager.Response, for request: URLRequest) throws {
        if let key = ETagManager.cacheKey(for: request) {
            self.largeItemCache.set(codable: response, forKey: key)
        }
    }

}

private extension ETagManager.Response {

    init(
        eTag: String,
        statusCode: HTTPStatusCode,
        data: Encodable,
        validationTime: Date? = nil,
        verificationResult: VerificationResult,
        isLoadShedderResponse: Bool,
        isFallbackUrlResponse: Bool

    ) throws {
        self.init(eTag: eTag,
                  statusCode: statusCode,
                  data: try data.jsonEncodedData,
                  validationTime: validationTime,
                  verificationResult: verificationResult,
                  isLoadShedderResponse: isLoadShedderResponse,
                  isFallbackUrlResponse: isFallbackUrlResponse
        )
    }

}
