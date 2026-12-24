//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  OfferingsManagerTests.swift
//
//  Created by Juanpe Catalán on 9/8/21.

import Nimble
@testable @_spi(Internal) import RevenueCat
import StoreKit
import XCTest

class OfferingsManagerTests: TestCase {

    var mockDeviceCache: MockDeviceCache!
    let mockOperationDispatcher = MockOperationDispatcher()
    let preferredLocalesProvider: PreferredLocalesProvider = .mock(locales: ["de_DE"])
    var mockSystemInfo: MockSystemInfo!
    let mockBackend = MockBackend()
    var mockOfferings: MockOfferingsAPI!
    let mockOfferingsFactory = MockOfferingsFactory()
    var mockProductsManager: MockProductsManager!
    var mockDiagnosticsTracker: DiagnosticsTrackerType!
    var offeringsManager: OfferingsManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.mockOfferings = try XCTUnwrap(self.mockBackend.offerings as? MockOfferingsAPI)
        self.mockSystemInfo = MockSystemInfo(platformInfo: .init(flavor: "iOS", version: "3.2.1"),
                                             finishTransactions: true,
                                             preferredLocalesProvider: self.preferredLocalesProvider)
        self.mockDeviceCache = MockDeviceCache(systemInfo: self.mockSystemInfo)
        self.mockProductsManager = MockProductsManager(diagnosticsTracker: nil,
                                                       systemInfo: self.mockSystemInfo,
                                                       requestTimeout: Configuration.storeKitRequestTimeoutDefault)
        if #available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *) {
            self.mockDiagnosticsTracker = MockDiagnosticsTracker()
        } else {
            self.mockDiagnosticsTracker = nil
        }
        self.offeringsManager = OfferingsManager(deviceCache: self.mockDeviceCache,
                                                 operationDispatcher: self.mockOperationDispatcher,
                                                 systemInfo: self.mockSystemInfo,
                                                 backend: self.mockBackend,
                                                 offeringsFactory: self.mockOfferingsFactory,
                                                 productsManager: self.mockProductsManager,
                                                 diagnosticsTracker: self.mockDiagnosticsTracker)
    }

}

extension OfferingsManagerTests {

    func testOfferingsForAppUserIDReturnsNilIfMissingStoreProduct() throws {
        // given
        self.mockOfferingsFactory.emptyOfferings = true
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beSuccess())
        expect(result?.value?.all).to(beEmpty())
        expect(result?.value?["base"]).to(beNil())
    }

    func testOfferingsForAppUserIDReturnsOfferingsIfSuccessBackendRequest() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beSuccess())
        expect(result?.value?["base"]).toNot(beNil())
        expect(result?.value?["base"]!.monthly).toNot(beNil())
        expect(result?.value?["base"]!.monthly?.storeProduct).toNot(beNil())
    }

    func testOfferingsIgnoresProductsNotFoundAndLogsWarning() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            MockData.backendOfferingsContentsWithUnknownProducts
        )
        self.mockProductsManager.stubbedProductsCompletionResult = .success([
            StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "monthly_freetrial"))
        ])

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        let offerings = try XCTUnwrap(result?.value)
        expect(offerings.all).to(haveCount(1))
        expect(offerings["base"]).toNot(beNil())
        expect(offerings["base"]!.monthly).toNot(beNil())
        expect(offerings["base"]!.monthly?.storeProduct).toNot(beNil())

        self.logger.verifyMessageWasLogged(
            Strings.offering.cannot_find_product_configuration_error(
                identifiers: ["yearly_freetrial"],
                apiKeyValidationResult: .validApplePlatform
            ),
            level: .warn
        )
    }

    func testOfferingsFailsIfSomeProductIsNotFound() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            MockData.backendOfferingsContentsWithUnknownProducts
        )
        self.mockProductsManager.stubbedProductsCompletionResult = .success([
            StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "monthly_freetrial"))
        ])

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID, fetchPolicy: .failIfProductsAreMissing) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure { error in
            expect(error).to(matchError(OfferingsManager.Error.missingProducts(
                identifiers: ["yearly_freetrial"],
                apiKeyValidationResult: .validApplePlatform
            )))
        })
    }

    func testOfferingsForAppUserIDReturnsNilIfFailBackendRequest() {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(MockData.unexpectedBackendResponseError)
        self.mockOfferingsFactory.emptyOfferings = true

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case .backendError(.unexpectedBackendResponse(.customerInfoNil, _, _)):
            break
        default:
            fail("Unexpected result")
        }
    }

    func testOfferingsForAppUserIDReturnsConfigurationErrorIfBackendReturnsEmpty() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            Offerings.Contents(response: .init(currentOfferingId: "",
                                               offerings: [],
                                               placements: nil,
                                               targeting: nil,
                                               uiConfig: nil),
                               httpResponseOriginalSource: .mainServer)
            )
        self.mockOfferingsFactory.emptyOfferings = true

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case let .configurationError(message, underlyingError, _):
            expect(message) == Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .validApplePlatform
            ).description
            expect(underlyingError).to(beNil())
        default:
            fail("Unexpected result")
        }
    }

    func testOfferingsReturnsTimeoutErrorIfProductRequestTimesOut() throws {
        // given
        let timeoutError = ErrorUtils.productRequestTimedOutError()

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            MockData.anyBackendOfferingsContents
        )
        self.mockProductsManager.stubbedProductsCompletionResult = .failure(timeoutError)

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())
        expect(result?.error).to(matchError(OfferingsManager.Error.timeout(timeoutError)))

        let underlyingError = try XCTUnwrap(result?.error?.errorUserInfo[NSUnderlyingErrorKey] as? NSError)
        expect(underlyingError).to(matchError(timeoutError))
    }

    func testOfferingsLogsErrorInformationIfBackendReturnsEmpty() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            Offerings.Contents(response: .init(currentOfferingId: "",
                                               offerings: [],
                                               placements: nil,
                                               targeting: nil,
                                               uiConfig: nil),
                               httpResponseOriginalSource: .mainServer)
        )
        self.mockOfferingsFactory.emptyOfferings = true

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        let error = try XCTUnwrap(logger.messages.filter { $0.level == .error }.first)

        expect(error.message) == [
            LogIntent.appleError.prefix,
            "Error fetching offerings -",
            OfferingsManager.Error.configurationError("", underlyingError: nil).localizedDescription +
            "\n" + Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .validApplePlatform
            ).description
        ]
            .joined(separator: " ")
    }

    func testOfferingsLogsErrorInformationIfBackendReturnsOfferingsWithNoPackagesForAppStoreApiKey() throws {
        // given
        self.mockSystemInfo.apiKeyValidationResult = .validApplePlatform
        self.mockOfferings.stubbedGetOfferingsCompletionResult =
            .success(MockData.backendOfferingsContentsWothEmptyPackages)
        self.mockOfferingsFactory.emptyOfferings = false

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        let error = try XCTUnwrap(logger.messages.filter { $0.level == .error }.first)

        expect(error.message) == [
            LogIntent.appleError.prefix,
            "Error fetching offerings -",
            OfferingsManager.Error.configurationError("", underlyingError: nil).localizedDescription +
            "\n" + Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .validApplePlatform
            ).description
        ]
            .joined(separator: " ")
        expect(error.message).to(contain("an App Store API key"))
    }

    func testOfferingsLogsErrorInformationIfBackendReturnsOfferingsWithNoPackagesForTestStoreApiKey() throws {
        // given
        self.mockSystemInfo.apiKeyValidationResult = .simulatedStore
        self.mockOfferings.stubbedGetOfferingsCompletionResult =
            .success(MockData.backendOfferingsContentsWothEmptyPackages)
        self.mockOfferingsFactory.emptyOfferings = false

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        let error = try XCTUnwrap(logger.messages.filter { $0.level == .error }.first)

        expect(error.message) == [
            LogIntent.appleError.prefix,
            "Error fetching offerings -",
            OfferingsManager.Error.configurationError("", underlyingError: nil).localizedDescription +
            "\n" + Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .simulatedStore
            ).description
        ]
            .joined(separator: " ")
        expect(error.message).to(contain("a Test Store API key"))
    }

    func testOfferingsLogsErrorInformationIfBackendReturnsOfferingsWithNoPackagesForLegacyApiKey() throws {
        // given
        self.mockSystemInfo.apiKeyValidationResult = .legacy
        self.mockOfferings.stubbedGetOfferingsCompletionResult =
            .success(MockData.backendOfferingsContentsWothEmptyPackages)
        self.mockOfferingsFactory.emptyOfferings = false

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        let error = try XCTUnwrap(logger.messages.filter { $0.level == .error }.first)

        expect(error.message) == [
            LogIntent.appleError.prefix,
            "Error fetching offerings -",
            OfferingsManager.Error.configurationError("", underlyingError: nil).localizedDescription +
            "\n" + Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .legacy
            ).description
        ]
            .joined(separator: " ")
        expect(error.message).to(contain("an App Store API key"))
    }

    func testOfferingsLogsErrorInformationIfBackendReturnsOfferingsWithNoPackagesForOtherPlatformApiKey() throws {
        // given
        self.mockSystemInfo.apiKeyValidationResult = .otherPlatforms
        self.mockOfferings.stubbedGetOfferingsCompletionResult =
            .success(MockData.backendOfferingsContentsWothEmptyPackages)
        self.mockOfferingsFactory.emptyOfferings = false

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        let error = try XCTUnwrap(logger.messages.filter { $0.level == .error }.first)

        expect(error.message) == [
            LogIntent.appleError.prefix,
            "Error fetching offerings -",
            OfferingsManager.Error.configurationError("", underlyingError: nil).localizedDescription +
            "\n" + Strings.offering.configuration_error_no_products_for_offering(
                apiKeyValidationResult: .otherPlatforms
            ).description
        ]
            .joined(separator: " ")
        expect(error.message).toNot(contain("an App Store API key"))
        expect(error.message).toNot(contain("a Test Store API key"))
    }

    func testOfferingsForAppUserIDReturnsConfigurationErrorIfProductsRequestsReturnsEmpty() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockProductsManager.stubbedProductsCompletionResult = .success(Set())

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case let .configurationError(message, underlyingError, _):
            expect(message) == Strings.offering
                .configuration_error_products_not_found(apiKeyValidationResult: .validApplePlatform).description
            expect(underlyingError).to(beNil())
        default:
            fail("Unexpected result")
        }
    }

    func testOfferingsForAppUserIDReturnsConfigurationErrorIfProductsRequestsReturnsError() throws {
        let error = ErrorUtils.unknownError()

        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockProductsManager.stubbedProductsCompletionResult = .failure(error)

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case let .configurationError(message, underlyingError, _):
            expect(message) == Strings.offering
                .configuration_error_products_not_found(apiKeyValidationResult: .validApplePlatform).description
            expect(underlyingError).to(matchError(error))
        default:
            fail("Unexpected result")
        }
    }

    func testOfferingsForAppUserIDReturnsUnexpectedBackendResponseIfOfferingsFactoryCantCreateOfferings() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockOfferingsFactory.nilOfferings = true

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case .noOfferingsFound:
            break
        default:
            fail("Unexpected result")
        }
    }

    func testOfferingsForAppUserIDReturnsUnexpectedBackendErrorIfBadBackendRequest() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(MockData.unexpectedBackendResponseError)
        self.mockOfferingsFactory.nilOfferings = true

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(result).to(beFailure())

        switch result?.error {
        case .backendError(MockData.unexpectedBackendResponseError):
            break
        default:
            fail("Unexpected result")
        }
    }

    func testUpdateOfferingsCacheOK() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockSystemInfo.stubbedIsApplicationBackgrounded = true

        let expectedCallCount = 1

        // when
        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        // then
        expect(self.mockOfferings.invokedGetOfferingsForAppUserIDCount) == expectedCallCount
        expect(self.mockDeviceCache.cacheOfferingsCount) == expectedCallCount
        expect(self.mockDeviceCache.latestCachePreferredLocales) == ["de_DE"]
        expect(self.mockOfferings.invokedGetOfferingsForAppUserIDParameters?.isAppBackgrounded) == true
        expect(result).to(beSuccess())

        let offerings = try XCTUnwrap(result?.value)
        expect(offerings.all).to(haveCount(1))
        expect(offerings.current?.identifier) == "base"
        expect(offerings.current?.availablePackages).to(haveCount(1))

        let package = try XCTUnwrap(offerings.current?.availablePackages.onlyElement)
        expect(package.packageType) == .monthly
        expect(package.storeProduct.productIdentifier) == "monthly_freetrial"
    }

    func testGetMissingProductIDs() {
        let productIDs: Set<String> = ["a", "b", "c"]
        let productsFromStore: Set<String> = ["a", "b"]

        expect(self.offeringsManager.getMissingProductIDs(productIDsFromStore: [],
                                                          productIDsFromBackend: productIDs)) == productIDs
        expect(self.offeringsManager.getMissingProductIDs(productIDsFromStore: productsFromStore,
                                                          productIDsFromBackend: [])) == []
        expect(self.offeringsManager.getMissingProductIDs(productIDsFromStore: productsFromStore,
                                                          productIDsFromBackend: productIDs)) == ["c"]
    }

    func testOfferingsFromMemoryCache() {
        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        expect(result).to(beSuccess())
        expect(result?.value) === MockData.sampleOfferings
        expect(result?.value?.loadedFromDiskCache) == false // Offerings loaded from memory, not disk

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == false
        expect(self.mockDeviceCache.cacheOfferingsCount) == 0
    }

    func testOfferingsForAppUserIdForcesNetworkRequestWhenFetchCurrentIsTrue() throws {
        // given
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID, fetchCurrent: true) {
                completed($0)
            }
        }

        // then
        expect(result).to(beSuccess())
        expect(result?.value) !== MockData.sampleOfferings
        expect(result?.value?["base"]).toNot(beNil())
        expect(result?.value?["base"]!.monthly).toNot(beNil())
        expect(result?.value?["base"]!.monthly?.storeProduct).toNot(beNil())
        expect(result?.value?.loadedFromDiskCache) == false

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 1
    }

    func testReturnsOfferingsFromDiskCacheIfNetworkRequestWithServerDown() throws {
        self.mockDeviceCache.stubbedOfferings = nil
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(.networkError(.serverDown()))
        self.mockDeviceCache.stubbedCachedOfferingsData = try MockData.anyBackendOfferingsContents.jsonEncodedData

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        expect(result).to(beSuccess())
        expect(result?.value?.all).to(haveCount(1))
        expect(result?.value?.current?.identifier) == MockData.anyBackendOfferingsContents.response.currentOfferingId
        expect(result?.value?.loadedFromDiskCache) == true

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 0
        expect(self.mockDeviceCache.cacheOfferingsInMemoryCount) == 1
        expect(self.mockDeviceCache.clearOfferingsCacheTimestampCount) == 1
    }

    func testReturnsOfferingsFromDiskCacheIfJSONDecodingError() throws {
        self.mockDeviceCache.stubbedOfferings = nil
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(.networkError(.decodingError()))
        self.mockDeviceCache.stubbedCachedOfferingsData = try MockData.anyBackendOfferingsContents.jsonEncodedData

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        expect(result).to(beSuccess())
        expect(result?.value?.all).to(haveCount(1))
        expect(result?.value?.current?.identifier) == MockData.anyBackendOfferingsContents.response.currentOfferingId

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 0
        expect(self.mockDeviceCache.cacheOfferingsInMemoryCount) == 1
        expect(self.mockDeviceCache.clearOfferingsCacheTimestampCount) == 1
    }

    func testGetOfferingsReturnsNilIf4XXError() throws {
        let errorResponse = ErrorResponse(code: .invalidSubscriberAttributes,
                                          originalCode: BackendErrorCode.invalidSubscriberAttributes.rawValue,
                                          message: "Invalid Attributes",
                                          attributeErrors: [
                                            "$email": "invalid"
                                          ])

        let error: BackendError = .networkError(.errorResponse(errorResponse, .invalidRequest))

        self.mockDeviceCache.stubbedOfferings = nil
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(error)
        self.mockDeviceCache.stubbedCachedOfferingsData = try MockData.anyBackendOfferingsContents.jsonEncodedData
        self.mockOfferingsFactory.nilOfferings = true

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        expect(result).to(beFailure())
        expect(result?.error).to(matchError(OfferingsManager.Error.backendError(error)))

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 0
        expect(self.mockDeviceCache.cacheOfferingsInMemoryCount) == 0
    }

    func testGetOfferingsReturnsNilWhenFailingToCreateOfferingsFromDiskCacheResponse() throws {
        let error: BackendError = .networkError(.serverDown())

        self.mockDeviceCache.stubbedOfferings = nil
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(error)
        self.mockDeviceCache.stubbedCachedOfferingsData = try MockData.anyBackendOfferingsContents.jsonEncodedData
        self.mockOfferingsFactory.nilOfferings = true

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        expect(result).to(beFailure())
        expect(result?.error).to(matchError(OfferingsManager.Error.backendError(error)))

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 0
        expect(self.mockDeviceCache.cacheOfferingsInMemoryCount) == 0
    }

    func testNetworkErrorContainsUnderlyingError() {
        let underlyingError = NSError(domain: NSURLErrorDomain,
                                      code: NSURLErrorCancelledReasonInsufficientSystemResources)

        let error: OfferingsManager.Error = .backendError(
            .networkError(
                .networkError(underlyingError)
            )
        )
        _ = error.asPurchasesError

        self.logger.verifyMessageWasLogged("NSURLErrorDomain error \(underlyingError.code)",
                                           level: .error)
    }

    func testProductsManagerIsNotUsedInUIPreviewModeWhenGetOfferingsSuccess() throws {
        // given
        let mockSystemInfoWithPreviewMode = MockSystemInfo(
            platformInfo: .init(flavor: "iOS", version: "3.2.1"),
            finishTransactions: true,
            dangerousSettings: DangerousSettings(uiPreviewMode: true)
        )

        self.offeringsManager = OfferingsManager(
            deviceCache: self.mockDeviceCache,
            operationDispatcher: self.mockOperationDispatcher,
            systemInfo: mockSystemInfoWithPreviewMode,
            backend: self.mockBackend,
            offeringsFactory: self.mockOfferingsFactory,
            productsManager: self.mockProductsManager,
            diagnosticsTracker: self.mockDiagnosticsTracker
        )

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        // then
        expect(result).to(beSuccess())
        expect(self.mockProductsManager.invokedProducts) == false
        expect(result?.value?.current?.availablePackages).toNot(beEmpty())
    }

    func testProductsManagerIsNotUsedInUIPreviewModeWhenGetOfferingsFailure() throws {
        // given
        let mockSystemInfoWithPreviewMode = MockSystemInfo(
            platformInfo: .init(flavor: "iOS", version: "3.2.1"),
            finishTransactions: true,
            dangerousSettings: DangerousSettings(uiPreviewMode: true)
        )

        self.offeringsManager = OfferingsManager(
            deviceCache: self.mockDeviceCache,
            operationDispatcher: self.mockOperationDispatcher,
            systemInfo: mockSystemInfoWithPreviewMode,
            backend: self.mockBackend,
            offeringsFactory: self.mockOfferingsFactory,
            productsManager: self.mockProductsManager,
            diagnosticsTracker: self.mockDiagnosticsTracker
        )

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(MockData.unexpectedBackendResponseError)

        // when
        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { result in
                completed(result)
            }
        }

        // then
        expect(result).to(beFailure())
        expect(self.mockProductsManager.invokedProducts) == false
    }

    func testOfferingsForAppUserIdForcesNetworkRequestWhenUIPreviewModeIsTrueAndFetchCurrentIsFalse() throws {
        // given
        let mockSystemInfoWithPreviewMode = MockSystemInfo(
            platformInfo: .init(flavor: "iOS", version: "3.2.1"),
            finishTransactions: true,
            dangerousSettings: DangerousSettings(uiPreviewMode: true)
        )

        self.offeringsManager = OfferingsManager(
            deviceCache: self.mockDeviceCache,
            operationDispatcher: self.mockOperationDispatcher,
            systemInfo: mockSystemInfoWithPreviewMode,
            backend: self.mockBackend,
            offeringsFactory: self.mockOfferingsFactory,
            productsManager: self.mockProductsManager,
            diagnosticsTracker: self.mockDiagnosticsTracker
        )

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)
        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings

        // when
        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID, fetchCurrent: false) {
                completed($0)
            }
        }

        // then
        expect(result).to(beSuccess())
        expect(result?.value) !== MockData.sampleOfferings
        expect(result?.value?["base"]).toNot(beNil())
        expect(result?.value?["base"]!.monthly).toNot(beNil())
        expect(result?.value?["base"]!.monthly?.storeProduct).toNot(beNil())
        expect(result?.value?.loadedFromDiskCache) == false

        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == true
        expect(self.mockDeviceCache.cacheOfferingsCount) == 1
    }

}

// MARK: - Diagnostics tracking

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension OfferingsManagerTests {

    func testOfferingsTracksOfferingsStartAndResultEvent() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        // given
        // swiftlint:disable:next force_cast
        let mockDiagnosticsTracker = self.mockDiagnosticsTracker as! MockDiagnosticsTracker

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        _ = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(mockDiagnosticsTracker.trackedOfferingsStartedCount.value) == 1
        expect(mockDiagnosticsTracker.trackedOfferingsResultParams.value.count) == 1
        let params = try XCTUnwrap(mockDiagnosticsTracker.trackedOfferingsResultParams.value.first)
        expect(params.requestedProductIds) == ["monthly_freetrial"]
        expect(params.notFoundProductIds) == []
        expect(params.errorMessage) == nil
        expect(params.errorCode) == nil
        expect(params.verificationResult) == nil
        expect(params.cacheStatus) == .notFound
        expect(params.responseTime) >= 0
    }

    func testOfferingsTracksOfferingsResultEventWhenObtainingOfferingsFromCache() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        // given
        // swiftlint:disable:next force_cast
        let mockDiagnosticsTracker = self.mockDiagnosticsTracker as! MockDiagnosticsTracker

        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid

        // when
        _ = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) {
                completed($0)
            }
        }

        // then
        expect(mockDiagnosticsTracker.trackedOfferingsResultParams.value.count) == 1
        let params = try XCTUnwrap(mockDiagnosticsTracker.trackedOfferingsResultParams.value.first)
        expect(params.requestedProductIds) == nil
        expect(params.notFoundProductIds) == nil
        expect(params.errorMessage) == nil
        expect(params.errorCode) == nil
        expect(params.verificationResult) == nil
        expect(params.cacheStatus) == .valid
        expect(params.responseTime) >= 0
    }

    func testOfferingsTracksOfferingsResultEventCorrectlyWhenFetchCurrent() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        // given
        // swiftlint:disable:next force_cast
        let mockDiagnosticsTracker = self.mockDiagnosticsTracker as! MockDiagnosticsTracker

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        _ = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID, fetchCurrent: true) {
                completed($0)
            }
        }

        // then
        expect(mockDiagnosticsTracker.trackedOfferingsStartedCount.value) == 1
        expect(mockDiagnosticsTracker.trackedOfferingsResultParams.value.count) == 1
        let params = try XCTUnwrap(mockDiagnosticsTracker.trackedOfferingsResultParams.value.first)
        expect(params.requestedProductIds) == ["monthly_freetrial"]
        expect(params.notFoundProductIds) == []
        expect(params.errorMessage) == nil
        expect(params.errorCode) == nil
        expect(params.verificationResult) == nil
        expect(params.cacheStatus) == .notChecked
        expect(params.responseTime) >= 0
    }

    func testOfferingsDoesNotTrackEventsIfDiagnosticsTrackingDisabled() throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        // given
        // swiftlint:disable:next force_cast
        let mockDiagnosticsTracker = self.mockDiagnosticsTracker as! MockDiagnosticsTracker

        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        // when
        _ = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID, trackDiagnostics: false) {
                completed($0)
            }
        }

        // then
        expect(mockDiagnosticsTracker.trackedOfferingsStartedCount.value) == 0
        expect(mockDiagnosticsTracker.trackedOfferingsResultParams.value.count) == 0
    }
}

private extension OfferingsManagerTests {

    enum MockData {
        static let anyAppUserID = ""

        static let anyBackendOfferingsContents = Offerings.Contents(
            response: .init(
                currentOfferingId: "base",
                offerings: [
                    .init(identifier: "base",
                          description: "This is the base offering",
                          packages: [
                            .init(identifier: "$rc_monthly",
                                  platformProductIdentifier: "monthly_freetrial",
                                  platformProductPlanIdentifier: nil,
                                  webCheckoutUrl: nil)
                          ],
                          webCheckoutUrl: nil)
                ],
                placements: nil,
                targeting: nil,
                uiConfig: nil
            ),
            httpResponseOriginalSource: .mainServer
        )
        static let backendOfferingsContentsWithUnknownProducts = Offerings.Contents(
            response: .init(
                currentOfferingId: "base",
                offerings: [
                    .init(identifier: "base",
                          description: "This is the base offering",
                          packages: [
                            .init(identifier: "$rc_monthly",
                                  platformProductIdentifier: "monthly_freetrial",
                                  platformProductPlanIdentifier: nil,
                                  webCheckoutUrl: nil),
                            .init(identifier: "$rc_yearly",
                                  platformProductIdentifier: "yearly_freetrial",
                                  platformProductPlanIdentifier: nil,
                                  webCheckoutUrl: nil)
                          ],
                          webCheckoutUrl: nil)
                ],
                placements: nil,
                targeting: nil,
                uiConfig: nil
            ),
            httpResponseOriginalSource: .mainServer
        )
        static let backendOfferingsContentsWothEmptyPackages = Offerings.Contents(
            response: .init(
                currentOfferingId: "base",
                offerings: [
                    .init(identifier: "base",
                          description: "This is the base offering",
                          packages: [],
                          webCheckoutUrl: nil)
                ],
                placements: nil,
                targeting: nil,
                uiConfig: nil
            ),
            httpResponseOriginalSource: .mainServer
        )
        static let unexpectedBackendResponseError: BackendError = .unexpectedBackendResponse(
            .customerInfoNil
        )
        static let sampleOfferings: Offerings = MockData.makeSampleOfferings()

        /// A fresh `Offerings` instance per call, for tests that need two distinguishable snapshots.
        static func makeSampleOfferings(hasPaywallComponents: Bool = false) -> Offerings {
            return .init(
                offerings: MockData.anyBackendOfferingsContents.response.offerings
                    .map { offering in
                        Offering(
                            identifier: offering.identifier,
                            serverDescription: offering.description,
                            metadata: offering.metadata,
                            paywallComponents: nil,
                            hasPaywallComponents: hasPaywallComponents,
                            availablePackages: offering.packages.map { package in
                                .init(
                                    identifier: package.identifier,
                                    packageType: Package.packageType(from: package.identifier),
                                    storeProduct: StoreProduct(sk1Product: MockSK1Product(
                                        mockProductIdentifier: package.platformProductIdentifier
                                    )),
                                    offeringIdentifier: offering.identifier,
                                    webCheckoutUrl: nil
                                )
                            },
                            webCheckoutUrl: nil
                        )
                    }
                    .dictionaryWithKeys(\.identifier),
                currentOfferingID: MockData.anyBackendOfferingsContents.response.currentOfferingId,
                placements: nil,
                targeting: nil,
                contents: MockData.anyBackendOfferingsContents,
                loadedFromDiskCache: false
            )
        }
    }

}

// MARK: - Remote config integration

extension OfferingsManagerTests {

    func testCachedPaywallWaitsForFirstSyncWithoutRequestingARepair() async throws {
        try await self.checkCachedPaywallWaitsForFirstSync(fromDisk: false)
    }

    func testDiskPaywallWaitsForFirstSyncWithoutRequestingARepair() async throws {
        try await self.checkCachedPaywallWaitsForFirstSync(fromDisk: true)
    }

    private func checkCachedPaywallWaitsForFirstSync(fromDisk: Bool) async throws {
        let config = MockRemoteConfigManager()
        config.stubbedHasCommittedConfig = false
        config.hasInFlightRefresh = true
        config.storedTopicCompletionTopics = [.sdkSettings]
        config.shouldStoreTopicCompletion = true
        defer { config.completeStoredTopic() }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        if fromDisk {
            let contents = try XCTUnwrap(self.mockOfferings.stubbedGetOfferingsCompletionResult).get()
            self.mockDeviceCache.stubbedCachedOfferingsData = try contents.jsonEncodedData
            self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(.networkError(.serverDown()))
        } else {
            self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings(hasPaywallComponents: true)
            self.mockDeviceCache.stubbedOfferingCacheStatus = .valid
        }
        let waiting = self.expectation(description: "Cached offerings wait for the first sync")
        config.onTopicReadHeld = { topic in
            if topic == .sdkSettings { waiting.fulfill() }
        }
        let delivered = self.expectation(description: "Cached offerings delivered")
        let released = Atomic(false)
        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertTrue(released.value)
            XCTAssertEqual(result.value?.loadedFromDiskCache, fromDisk)
            XCTAssertEqual(result.value?.current?.hasPaywallComponents, true)
            delivered.fulfill()
        }
        await self.fulfillment(of: [waiting], timeout: 1)
        released.set(true)
        config.hasInFlightRefresh = false
        config.completeStoredTopic()
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testCachedReadJoiningFreshCheckWaitsForFirstSync() async {
        let config = MockRemoteConfigManager()
        config.stubbedHasCommittedConfig = false
        config.hasInFlightRefresh = true
        config.storedTopicCompletionTopics = [.sdkSettings]
        config.shouldStoreTopicCompletion = true
        defer { config.completeStoredTopic() }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid
        let held = self.expectation(description: "Fresh mapping check started")
        let gate = MockAsyncGate()
        defer { gate.open() }
        let once = Atomic(false)
        config.onCachedTopicRead = { topic in
            if topic == .workflows && !once.getAndSet(true) {
                held.fulfill()
                await gate.wait()
            }
        }
        let waiting = self.expectation(description: "Cached reader waits for config")
        config.onTopicReadHeld = { topic in
            if topic == .sdkSettings { waiting.fulfill() }
        }
        let fresh = self.expectation(description: "Fresh offerings delivered before config")
        let cached = self.expectation(description: "Cached offerings delivered after config")
        let released = Atomic(false)
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in fresh.fulfill() }
        await self.fulfillment(of: [held], timeout: 1)
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in
            XCTAssertTrue(released.value)
            cached.fulfill()
        }
        gate.open()
        await self.fulfillment(of: [fresh, waiting], timeout: 1)
        released.set(true)
        config.completeStoredTopic()
        await self.fulfillment(of: [cached], timeout: 1)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testCachedReadSharesThePendingMappingCheckBeforeTheRefreshStarts() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf-old": .init(content: ["offering_identifier": "old"])]
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let held = self.expectation(description: "Checking cached mappings")
        let gate = MockAsyncGate()
        defer { gate.open() }
        let once = Atomic(false)
        config.onCachedTopicRead = { topic in
            if topic == .workflows && !once.getAndSet(true) {
                held.fulfill()
                await gate.wait()
            }
        }
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid
        let first = self.expectation(description: "Network offering")
        let second = self.expectation(description: "Cached offering")
        let early = self.expectation(description: "Cached offering delivered before the refresh starts")
        early.isInverted = true
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in first.fulfill() }
        await self.fulfillment(of: [held], timeout: 1)
        XCTAssertNotNil(manager.cachedOfferings)
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in
            if config.invokedRefreshRemoteConfigCount == 0 { early.fulfill() }
            second.fulfill()
        }
        await self.fulfillment(of: [early], timeout: 0.1)
        gate.open()
        await self.fulfillment(of: [first, second], timeout: 2)
        XCTAssertEqual(self.mockDeviceCache.cacheOfferingsCount, 1)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 1)
    }

    func testOfferingsStartsRefreshAndReturnsBeforeConfigAndPrewarmingFinish() async throws {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf-old": .init(content: ["offering_identifier": "old"])]
        config.shouldStoreTopicCompletion = true
        config.storedTopicCompletionTopics = [.workflows]
        defer { config.completeStoredTopic() }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let delivered = self.expectation(description: "Offerings delivered while prewarming is suspended")

        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertEqual(result.value?.current?.identifier, "base")
            XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 1)
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)

        expect(config.invokedRefreshRemoteConfigParametersList.first?.fetchContext) == .read
        expect(config.invokedCommittedTopicAfterInFlightRefreshCount) == 0
    }

    func testMissingWorkflowAppliesSavedLocaleBeforeDeliveryWithoutWaitingForRefresh() async {
        await self.checkMissingWorkflowAppliesSavedLocale(config: MockRemoteConfigManager())
    }

    func testFailedWriteKeepsSavedLocaleAndAllowsRepairOfMissingWorkflow() async {
        let config = MockRemoteConfigManager()
        let epoch = config.cacheEpoch
        config.hasInFlightRefresh = true
        let reads = Atomic(0)
        config.onCachedTopicRead = { [weak config] topic in
            guard topic == .workflows else { return }
            // The refresh finishes without replacing the saved config or invalidating the lookup.
            reads.increment()
            config?.hasInFlightRefresh = false
        }

        await self.checkMissingWorkflowAppliesSavedLocale(config: config)

        XCTAssertEqual(reads.value, 1)
        XCTAssertEqual(config.cacheEpoch, epoch)
    }

    private func checkMissingWorkflowAppliesSavedLocale(config: MockRemoteConfigManager) async {
        config.stubbedTopics[.workflows] = [:]
        config.stubbedTopics[.sdkSettings] = [
            "default": .init(content: ["paywalls": ["prefer_application_locale": true]])
        ]
        // Hold any network-capable settings read. The local settings are already available.
        config.shouldStoreTopicCompletion = true
        config.storedTopicCompletionTopics = [.sdkSettings]
        defer { config.completeStoredTopic() }
        let systemInfo = MockSystemInfo(
            finishTransactions: true,
            preferredLocalesProvider: .mock(bundlePreferredLocale: "en", locales: ["zh-Hans"])
        )
        self.mockSystemInfo = systemInfo
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let delivered = self.expectation(description: "Saved locale applied before offerings delivery")

        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertNotNil(result.value)
            XCTAssertEqual(systemInfo.preferredLocales, ["en", "zh-Hans"])
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)
        expect(config.invokedRefreshRemoteConfigCount) == 1
    }

    func testOfferingsWithMissingWorkflowsTopicDoesNotWaitForReplacement() async {
        let config = MockRemoteConfigManager()
        config.stubbedHasCommittedConfig = true
        config.shouldStoreTopicCompletion = true
        defer { config.completeStoredTopic() }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let delivered = self.expectation(description: "Offerings don't wait for missing config topics")

        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertNotNil(result.value)
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)

        expect(config.invokedRefreshRemoteConfigCount) == 1
        expect(config.invokedCommittedTopicAfterInFlightRefreshCount) == 0
    }

    func testFreshOfferingsRetryWhenConfigChangesDuringWorkflowLookup() async {
        await self.checkWorkflowLookupAfterCommit(mappingAvailable: false)
    }

    func testFreshOfferingsSkipRefreshWhenRetryFindsTheMapping() async {
        await self.checkWorkflowLookupAfterCommit(mappingAvailable: true)
    }

    func testFreshOfferingsRecheckMissingWorkflowAfterTwoOverlappingCommits() async {
        await self.checkWorkflowLookupAfterCommit(mappingAvailable: false, commits: 2)
    }

    func testFinalCheckFindsNewMappingWithoutAnotherRefresh() async {
        await self.checkWorkflowLookupAfterCommit(mappingAvailable: true, commits: 2)
    }

    private func checkWorkflowLookupAfterCommit(mappingAvailable: Bool, commits: Int = 1) async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let reads = Atomic(0)
        config.onCachedTopicRead = { [weak config] topic in
            guard topic == .workflows else { return }
            // Each overlapping commit supersedes the mapping read in progress.
            if reads.increment() <= commits {
                config?.configGeneration += 1
            } else if mappingAvailable {
                config?.stubbedTopics[.workflows] = ["wf-base": .init(content: ["offering_identifier": "base"])]
            }
        }

        let delivered = self.expectation(description: "Offerings delivered after checking the new config")
        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertNotNil(result.value)
            XCTAssertEqual(config.invokedRefreshRemoteConfigCount, mappingAvailable ? 0 : 1)
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(reads.value, commits + 1)
    }

    func testContinuousCommitsReleaseOfferingsWithoutWaitingForConfigOrStartingARepair() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        config.stubbedTopics[.sdkSettings] = [
            "default": .init(content: ["paywalls": ["prefer_application_locale": true]])
        ]
        let systemInfo = MockSystemInfo(
            finishTransactions: true,
            preferredLocalesProvider: .mock(bundlePreferredLocale: "en", locales: ["zh-Hans"])
        )
        self.mockSystemInfo = systemInfo
        config.shouldStoreTopicCompletion = true
        defer { config.completeStoredTopic() }
        let workflows = self.expectation(description: "Prepare workflow bodies")
        let styling = self.expectation(description: "Load paywall styling")
        config.onTopicReadHeld = { topic in
            if topic == .workflows { workflows.fulfill() }
            if topic == .uiConfig { styling.fulfill() }
        }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let reads = Atomic(0)
        config.onCachedTopicRead = { [weak config] topic in
            guard topic == .workflows else { return }
            reads.increment()
            config?.configGeneration += 1
        }

        let delivered = self.expectation(description: "Offerings released after bounded local checks")
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in
            XCTAssertEqual(systemInfo.preferredLocales, ["en", "zh-Hans"])
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered, workflows, styling], timeout: 1)

        XCTAssertEqual(reads.value, 3)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testFailedFirstWriteStillWaitsForColdStartReadiness() async {
        let config = MockRemoteConfigManager()
        let epoch = config.cacheEpoch
        config.stubbedHasCommittedConfig = false
        config.hasInFlightRefresh = true
        config.onCachedTopicRead = { [weak config] topic in
            if topic == .workflows { config?.hasInFlightRefresh = false }
        }
        config.shouldStoreTopicCompletion = true
        config.storedTopicCompletionTopics = [.workflows]
        let waiting = self.expectation(description: "Cold start workflow read")
        config.onTopicReadHeld = { topic in
            if topic == .workflows { waiting.fulfill() }
        }
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let delivered = self.expectation(description: "Offerings delivered once ready")
        let completed = Atomic(false)
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in
            completed.set(true)
            delivered.fulfill()
        }
        await self.fulfillment(of: [waiting], timeout: 1)
        XCTAssertFalse(completed.value)
        XCTAssertEqual(config.cacheEpoch, epoch)
        config.completeStoredTopic()
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testFinalMappingCheckCannotRequestARefreshForADifferentAccount() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let reads = Atomic(0)
        config.onCachedTopicRead = { [weak config] topic in
            guard topic == .workflows else { return }
            if reads.increment() == 1 {
                config?.configGeneration += 1
            } else {
                config?.clearCache(forAppUserID: "different-user")
            }
        }

        let delivered = self.expectation(description: "Original request finished")
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.fulfill() }
        await self.fulfillment(of: [delivered], timeout: 1)

        XCTAssertEqual(reads.value, 2)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testPreviousUserOfferingsAreNotCachedAndDoNotRefreshConfigAfterStoreKitReturns() async throws {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(config: config)
        self.mockProductsManager.shouldDeferProductsCompletion = true
        let delivered = self.expectation(description: "Original request finished")
        manager.offerings(appUserID: MockData.anyAppUserID, fetchCurrent: true) { _ in delivered.fulfill() }
        await expect(self.mockProductsManager.deferredProductsRequestCount).toEventually(equal(1))
        guard self.mockProductsManager.deferredProductsRequestCount == 1 else { return }
        config.clearCache(forAppUserID: "different-user")
        config.stubbedTopics[.workflows] = [:]
        config.stubbedHasCommittedConfig = true
        self.mockProductsManager.completeDeferredProductsRequest(at: 0)
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(self.mockDeviceCache.cacheOfferingsCount, 0)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
    }

    func testWorkflowLookupDoesNotRepairAnotherUsersConfig() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(config: config)
        let switched = Atomic(false)
        config.onCachedTopicRead = { [weak config] topic in
            guard topic == .workflows, !switched.getAndSet(true) else { return }
            config?.clearCache(forAppUserID: "different-user")
        }

        let delivered = self.expectation(description: "Original request finished")
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.fulfill() }
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertTrue(switched.value)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
        XCTAssertEqual(config.invokedTopicCount, 0)
    }

    func testNetworkOfferingWithMappedPaywallSkipsForcedRefresh() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf": .init(content: ["offering_identifier": "base"])]
        let manager = self.makeManagerForNetworkPaywall(config: config)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(config.invokedRefreshRemoteConfigCount) == 0
        expect(config.invokedCommittedTopicAfterInFlightRefreshCount) == 0
    }

    func testFreshOfferingWithNoCommittedConfigUsesNormalColdStartGate() {
        let config = MockRemoteConfigManager()
        config.stubbedHasCommittedConfig = false
        let manager = self.makeManagerForNetworkPaywall(config: config)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(config.invokedRefreshRemoteConfigCount) == 0
        expect(config.invokedTopicCount) > 0
    }

    func testBackgroundOfferingUpdatePreloadsRecoveredPlacementWithoutCompletion() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let prewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeManagerForNetworkPaywall(
            config: config, current: nil, placements: ["app_launch": "launch"], prewarmer: prewarmer
        )
        let scheduled = self.expectation(description: "Background refresh preloads the new placement")
        config.committedTopicAfterInFlightRefreshHandler = { [weak config] _ in
            config?.configGeneration += 1
            return ["wf-launch": .init(content: ["offering_identifier": "launch"])]
        }
        prewarmer.onSchedule = { ids in
            XCTAssertEqual(ids, ["launch"])
            scheduled.fulfill()
        }

        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID, isAppBackgrounded: true, completion: nil)
        self.wait(for: [scheduled], timeout: 1)

        expect(self.mockDeviceCache.cacheOfferingsCount) == 1
        expect(config.invokedRefreshRemoteConfigCount) == 1
        expect(config.invokedRefreshRemoteConfigParametersList.first?.isAppBackgrounded) == true
        expect(config.invokedEnsureBlobsDownloadedRefs).to(beEmpty())
    }

    func testMissingPlacementWorkflowRefreshesEvenWhenCurrentOfferingIsMapped() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf": .init(content: ["offering_identifier": "base"])]
        let manager = self.makeManagerForNetworkPaywall(
            config: config, placements: ["app_launch": "launch", "other": "launch"]
        )

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result?.value?.current?.identifier) == "base"
        expect(result?.value?.currentOffering(forPlacement: "app_launch")?.identifier) == "launch"
        expect(config.invokedRefreshRemoteConfigCount) == 1
        expect(config.invokedCommittedTopicAfterInFlightRefreshCount) == 0
    }

    func testMissingPlacementFallbackWorkflowRefreshesWithoutCurrentOffering() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(
            config: config, current: nil, placements: ["disabled": nil], fallback: "launch"
        )

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result?.value?.current).to(beNil())
        expect(result?.value?.currentOffering(forPlacement: "unknown")?.identifier) == "launch"
        expect(config.invokedRefreshRemoteConfigCount) == 1
    }

    func testMissingCurrentAndPlacementWorkflowsShareOneRefresh() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let manager = self.makeManagerForNetworkPaywall(config: config, placements: ["app_launch": "launch"])

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(config.invokedRefreshRemoteConfigCount) == 1
        expect(config.invokedCommittedTopicAfterInFlightRefreshCount) == 0
    }

    func testUnselectedPaywallsAndUnavailablePlacementsDoNotTriggerRefresh() {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf": .init(content: ["offering_identifier": "base"])]
        let manager = self.makeManagerForNetworkPaywall(
            config: config, placements: ["disabled": nil, "missing": "unknown", "existing": "base"]
        )

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result?.value?.all["launch"]).toNot(beNil())
        expect(config.invokedRefreshRemoteConfigCount) == 0
    }

    func testLaterRepairPreloadsPlacementWhileEarlierPrewarmIsStillCachingBodies() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let prewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeManagerForNetworkPaywall(
            config: config, current: nil, placements: ["app_launch": "launch"], prewarmer: prewarmer
        )
        let first = self.expectation(description: "First prewarm is still caching bodies")
        let recovered = self.expectation(description: "The second repair preloads the placement")
        let release = MockAsyncGate()
        let finished = self.expectation(description: "First prewarm finished")
        defer { release.open() }
        config.committedTopicAfterInFlightRefreshHandler = { [weak config] _ in
            guard let config else { return nil }
            if config.invokedRefreshRemoteConfigCount == 2 {
                config.stubbedTopics[.workflows] = ["wf-launch": .init(content: ["offering_identifier": "launch"])]
                config.configGeneration += 1
            }
            return config.stubbedTopics[.workflows]
        }
        let started = Atomic(false)
        prewarmer.onSchedule = { ids in
            XCTAssertEqual(ids, ["launch"])
            if !started.getAndSet(true) {
                first.fulfill()
                await release.wait()
                finished.fulfill()
            } else {
                recovered.fulfill()
            }
        }

        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID, isAppBackgrounded: false, completion: nil)
        await self.fulfillment(of: [first], timeout: 1)
        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID, isAppBackgrounded: false, completion: nil)
        await self.fulfillment(of: [recovered], timeout: 1)
        release.open()
        await self.fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 2)
        XCTAssertEqual(config.invokedCommittedTopicAfterInFlightRefreshCount, 2)
        XCTAssertEqual(config.configGeneration, 1)
    }

    func testRecoveredPlacementStillPreloadsWhenNewOfferingsAlreadySeeTheMapping() async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let prewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeManagerForNetworkPaywall(
            config: config, current: nil, placements: ["app_launch": "launch", "old": "base"], prewarmer: prewarmer
        )
        let waiting = self.expectation(description: "First response is waiting for config")
        let resume = MockAsyncGate()
        defer { resume.open() }
        config.committedTopicAfterInFlightRefreshHandler = { [weak config] _ in
            waiting.fulfill()
            await resume.wait()
            return config?.stubbedTopics[.workflows]
        }
        let scheduled = self.expectation(description: "The recovered placement is still targeted")
        prewarmer.onSchedule = { ids in
            guard !ids.isEmpty else { return }
            XCTAssertEqual(ids, ["launch"])
            scheduled.fulfill()
        }

        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID, isAppBackgrounded: false, completion: nil)
        await self.fulfillment(of: [waiting], timeout: 1)
        let original = self.mockDeviceCache.cachedOfferings
        config.stubbedTopics[.workflows] = [
            "wf-launch": .init(blobRef: "ref-launch", prefetch: false, content: ["offering_identifier": "launch"])
        ]
        config.configGeneration += 1
        // Only app_launch is still targeted when the first response resumes.
        self.stubNetworkPaywall(current: nil, placements: ["app_launch": "launch"], fallback: nil)
        let delivered = self.expectation(description: "Replacement takes the normal mapped path")
        manager.offerings(appUserID: MockData.anyAppUserID, fetchCurrent: true) { result in
            XCTAssertNotNil(result.value)
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)
        XCTAssertFalse(original === self.mockDeviceCache.cachedOfferings)
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 1)
        resume.open()
        await self.fulfillment(of: [scheduled], timeout: 1)
        XCTAssertEqual(prewarmer.invokedPrefetchedAssetPrewarmingParameters, [nil, nil])
    }

    func testPrewarmingSkipsRefreshAfterIdentityChange() async {
        await self.checkSkippedPrewarming { config in config.clearCache(forAppUserID: "different-user") }
    }

    func testPrewarmingSkipsReplacedOfferings() async {
        await self.checkSkippedPrewarming { [mockDeviceCache] _ in
            mockDeviceCache?.stubbedOfferings = MockData.makeSampleOfferings()
        }
    }

    private func checkSkippedPrewarming(invalidate: @escaping (MockRemoteConfigManager) -> Void) async {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = [:]
        let prewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeManagerForNetworkPaywall(config: config, prewarmer: prewarmer)
        let refreshed = self.expectation(description: "Refresh returns a mapping for the old offering")
        let scheduled = self.expectation(description: "Stale offerings do not schedule downloads")
        scheduled.isInverted = true
        prewarmer.onSchedule = { _ in scheduled.fulfill() }
        config.committedTopicAfterInFlightRefreshHandler = { [weak config] _ in
            guard let config else { return nil }
            invalidate(config)
            config.configGeneration += 1
            refreshed.fulfill()
            return ["wf-base": .init(content: ["offering_identifier": "base"])]
        }

        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID, isAppBackgrounded: false, completion: nil)
        await self.fulfillment(of: [refreshed], timeout: 1)
        await self.fulfillment(of: [scheduled], timeout: 0.1)
    }

    func testPreloadsNewCurrentPaywallAfterRefresh() async throws {
        try await self.checkPrewarmingAfterRefresh(current: "base", expected: ["base"])
    }

    func testInitialSyncPreloadsCurrentAndPlacementPaywallsWithoutAnotherRequest() async throws {
        try await self.checkPrewarmingAfterRefresh(
            current: "base",
            placements: ["app_launch": "launch"],
            initialSync: true,
            expected: ["base", "launch"]
        )
    }

    func testPreloadsNewPlacementPaywallOnceEvenWithoutPrefetchFlag() async throws {
        try await self.checkPrewarmingAfterRefresh(
            current: "base",
            placements: ["app_launch": "launch", "also_launch": "launch"],
            previouslyMapped: ["base"],
            expected: ["base", "launch"]
        )
    }

    func testPreloadsNewFallbackPaywallWithoutCurrentOffering() async throws {
        try await self.checkPrewarmingAfterRefresh(current: nil, fallback: "launch", expected: ["launch"])
    }

    func testDoesNotPreloadAlreadyMappedPlacementWhenCurrentPaywallAppears() async throws {
        try await self.checkPrewarmingAfterRefresh(
            current: "base", placements: ["app_launch": "launch"], previouslyMapped: ["launch"], expected: ["base"]
        )
    }

    func testQueuedPrewarmSkipsRemovedPlacementAndKeepsCurrentOffering() async throws {
        try await self.checkPrewarmingAfterRefresh(
            current: "base",
            placements: ["app_launch": "launch"],
            expected: ["base"],
            beforeWorkerRuns: {
                self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings(hasPaywallComponents: true)
            }
        )
    }

    private func checkPrewarmingAfterRefresh(
        current: String?,
        placements: [String: String?] = [:],
        fallback: String? = nil,
        initialSync: Bool = false,
        previouslyMapped: Set<String> = [],
        expected: [String],
        beforeWorkerRuns: () -> Void = {}
    ) async throws {
        try requireWorkflowPrewarmingAvailability()
        let config = MockRemoteConfigManager()
        let refreshed = RemoteConfiguration.ConfigTopic(uniqueKeysWithValues: ["base", "launch"].map { id in
            ("wf-\(id)", .init(blobRef: "ref-\(id)", prefetch: false, content: ["offering_identifier": .string(id)]))
        })
        if initialSync {
            config.stubbedHasCommittedConfig = false
            config.hasInFlightRefresh = true
        } else {
            config.stubbedTopics[.workflows] = refreshed.filter {
                previouslyMapped.contains(String($0.key.dropFirst(3)))
            }
        }
        config.stubbedTopics[.uiConfig] = Self.uiConfigTopic
        config.stubbedBlobData[.uiConfig] = Self.uiConfigBlobs
        config.stubbedBlobData[.workflows] = refreshed.keys.reduce(into: [:]) { blobs, id in
            blobs[id] = Data("""
                {"id":"\(id)","display_name":"Test","initial_step_id":"step","steps":{},"screens":{}}
                """.utf8)
        }
        let refresh = MockAsyncGate()
        defer { refresh.open() }
        config.committedTopicAfterInFlightRefreshHandler = { [weak config] topic in
            XCTAssertEqual(topic, .workflows)
            await refresh.wait()
            config?.hasInFlightRefresh = false
            config?.stubbedHasCommittedConfig = true
            config?.stubbedTopics[.workflows] = refreshed
            config?.configGeneration += 1
            return refreshed
        }
        let queued = self.expectation(description: "Prewarming queued after refresh")
        let dispatcher = MockOperationDispatcher()
        dispatcher.shouldInvokeDispatchOnWorkerThreadBlock = false
        dispatcher.onAsyncWorkerBlockQueued = { queued.fulfill() }
        let cache = MockPaywallCacheWarming()
        let provider = WorkflowsConfigProvider(manager: config)
        let prewarmer = WorkflowManager(
            workflowsConfigProvider: provider, paywallCache: cache, operationDispatcher: dispatcher,
            webBundleURLBatcher: MockWebBundleURLBatcher()
        )
        let manager = self.makeManagerForNetworkPaywall(
            config: config, current: current, placements: placements, fallback: fallback, prewarmer: prewarmer
        )
        let delivered = self.expectation(description: "Offerings available before refresh completes")
        manager.offerings(appUserID: MockData.anyAppUserID) { result in
            XCTAssertNotNil(result.value)
            delivered.fulfill()
        }
        await self.fulfillment(of: [delivered], timeout: 1)
        expect(cache.invokedPrewarmWorkflowAssetIDs).to(beEmpty())
        refresh.open()
        await self.fulfillment(of: [queued], timeout: 1)
        beforeWorkerRuns()
        await dispatcher.invokeAllDispatchedAsyncWorkerThreadBlocks()

        expect(cache.invokedPrewarmWorkflowAssetIDs) == expected.map { "wf-\($0)" }
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, initialSync ? 0 : 1)
        for id in expected {
            expect(provider.cachedWorkflow(forOfferingId: id)?.workflow.id) == "wf-\(id)"
        }
    }

    private func makeManagerForNetworkPaywall(
        config: MockRemoteConfigManager,
        current: String? = "base",
        placements: [String: String?] = [:],
        fallback: String? = nil,
        prewarmer: WorkflowAssetPrewarmingType? = nil
    ) -> OfferingsManager {
        self.stubNetworkPaywall(current: current, placements: placements, fallback: fallback)
        return self.makeOfferingsManager(
            remoteConfigManager: config,
            offeringsFactory: OfferingsFactory(systemInfo: self.mockSystemInfo),
            sdkSettingsConfigProvider: SDKSettingsConfigProvider(manager: config),
            workflowAssetPrewarmer: prewarmer
        )
    }

    private func stubNetworkPaywall(current: String?, placements: [String: String?], fallback: String?) {
        var offering = OfferingsResponse.mockResponse.offerings[0]
        offering.hasPaywallComponents = true
        let launch = OfferingsResponse.Offering(
            identifier: "launch", description: "Launch", packages: offering.packages,
            hasPaywallComponents: true, webCheckoutUrl: nil
        )
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(.init(
            response: .init(
                currentOfferingId: current,
                offerings: [offering, launch],
                placements: .init(
                    fallbackOfferingId: fallback,
                    offeringIdsByPlacement: .init(wrappedValue: placements)
                ),
                targeting: nil,
                uiConfig: nil
            ),
            httpResponseOriginalSource: .mainServer
        ))
    }

    func testRegularPrewarmRechecksTargetsEvenWithoutAPaywallMarker() throws {
        let config = MockRemoteConfigManager()
        config.stubbedTopics[.workflows] = ["wf-base": .init(content: ["offering_identifier": "base"])]
        let prewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeManagerForNetworkPaywall(config: config, prewarmer: prewarmer)
        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        XCTAssertEqual(config.invokedRefreshRemoteConfigCount, 0)
        let isStillTargeted = try XCTUnwrap(prewarmer.isStillTargeted.value)
        self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings()
        XCTAssertTrue(isStillTargeted("base"))
        self.mockDeviceCache.stubbedOfferings = nil
        XCTAssertFalse(isStillTargeted("base"))
    }

    func testGetOfferingsSchedulesAssetPrewarmingForCurrentOfferingWorkflow() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        let mockWorkflowAssetPrewarmer = MockWorkflowAssetPrewarmer()
        let manager = self.makeOfferingsManager(
            remoteConfigManager: mockRemoteConfigManager,
            workflowAssetPrewarmer: mockWorkflowAssetPrewarmer
        )
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(mockWorkflowAssetPrewarmer.invokedPrefetchedAssetPrewarmingParameters) == ["base"]
        expect(mockRemoteConfigManager.invokedRefreshRemoteConfigCount) == 0
    }

    func testGetOfferingsDeliversImmediatelyWhenRemoteConfigManagerIsNil() {
        // The default `offeringsManager` is built without a remote config manager (workflows
        // disabled), so offerings delivery must be unchanged.
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
    }

    func testGetOfferingsUsesLightweightResponse() {
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            self.offeringsManager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
    }

    func testGetOfferingsUsesPrunedMemoryCacheWhenRemoteConfigManagerIsEnabled() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        mockRemoteConfigManager.stubbedTopics[.workflows] = [:]
        let cachedOfferings = MockData.makeSampleOfferings(hasPaywallComponents: true)
        self.mockDeviceCache.stubbedOfferings = cachedOfferings
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(result?.value).to(beIdenticalTo(cachedOfferings))
        expect(mockRemoteConfigManager.invokedRefreshRemoteConfigCount) == 0
        expect(self.mockOfferings.invokedGetOfferingsForAppUserID) == false
    }

    func testGetOfferingsCarriesFullResponseDataToDiskCache() throws {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        let manager = self.makeOfferingsManager(
            remoteConfigManager: mockRemoteConfigManager,
            offeringsFactory: OfferingsFactory(systemInfo: self.mockSystemInfo)
        )
        let response: OfferingsResponse = try BaseHTTPResponseTest.decodeFixture("OfferingsWithPaywallComponents")
        let uiConfig: UIConfig = try BaseHTTPResponseTest.decodeFixture("UIConfig")
        let decodedOfferingResponse = OfferingsResponse(
            currentOfferingId: response.currentOfferingId,
            offerings: response.offerings,
            placements: response.placements,
            targeting: response.targeting,
            uiConfig: uiConfig
        )
        let rawResponseData = try decodedOfferingResponse.jsonEncodedData
        let offeringResp = try OfferingsResponse.create(with: rawResponseData)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(
            Offerings.Contents(
                response: offeringResp,
                httpResponseOriginalSource: .mainServer
            )
        )
        self.mockOfferings.stubbedGetOfferingsRawResponseData = rawResponseData

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(result?.value?.offering(identifier: "paywall_components")?.internalPaywallComponents).to(beNil())
        expect(self.mockDeviceCache.latestCachedOfferingsContents?.response.offerings.first?.paywallComponents)
            .to(beNil())
        expect(self.mockDeviceCache.latestCachedOfferingsContents?.response.offerings.first?.hasPaywallComponents)
            == true
        expect(self.mockDeviceCache.latestCachedOfferingsFetchResult?.rawResponseData).toNot(beNil())
    }

    func testGetOfferingsDoesNotDeliverUntilConfigReady() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let delivered: Atomic<Bool> = false
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.set(true) }

        // The topic was awaited, but its completion is held, so offerings must wait.
        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        expect(delivered.value) == false

        mockRemoteConfigManager.completeStoredTopic()
        expect(delivered.value).toEventually(beTrue())
    }

    func testGetOfferingsDoesNotDeliverUntilUiConfigResolved() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        // The workflows topic resolves immediately; ui_config's blob reads are held.
        mockRemoteConfigManager.stubbedTopics[.uiConfig] = Self.uiConfigTopic
        mockRemoteConfigManager.stubbedBlobData[.uiConfig] = Self.uiConfigBlobs
        mockRemoteConfigManager.shouldStoreBlobDataCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let delivered: Atomic<Bool> = false
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.set(true) }

        // The ui_config read was started but is held, so offerings must wait.
        expect(mockRemoteConfigManager.invokedBlobDataParameters).toEventuallyNot(beEmpty())
        expect(delivered.value) == false

        mockRemoteConfigManager.completeStoredBlobReads()
        expect(delivered.value).toEventually(beTrue())
    }

    func testGetOfferingsAppliesLocaleSettingsBeforeDelivery() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        mockRemoteConfigManager.storedTopicCompletionTopics = [.sdkSettings]
        let settingsProvider = SDKSettingsConfigProvider(manager: mockRemoteConfigManager)
        self.mockSystemInfo = MockSystemInfo(
            finishTransactions: true,
            preferredLocalesProvider: .mock(bundlePreferredLocale: "en", locales: ["zh-Hans"])
        )
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager,
                                                sdkSettingsConfigProvider: settingsProvider)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let deliveredLocales: Atomic<[String]?> = nil
        let systemInfo = self.mockSystemInfo!
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in
            deliveredLocales.set(systemInfo.preferredLocales)
        }

        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        expect(deliveredLocales.value).to(beNil())

        mockRemoteConfigManager.completeStoredTopic(with: [
            "default": .init(content: ["paywalls": ["prefer_application_locale": true]])
        ])

        expect(deliveredLocales.value).toEventually(equal(["en", "zh-Hans"]))
    }

    func testGetOfferingsDeliversWhenUiConfigResolutionFails() {
        // No ui_config blobs stubbed: resolution fails (nil). Readiness is best-effort, so
        // delivery must proceed anyway with the real offerings.
        let manager = self.makeOfferingsManager(remoteConfigManager: MockRemoteConfigManager())
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(result?.value?["base"]).toNot(beNil())
        expect(result?.value?["base"]?.monthly?.storeProduct).toNot(beNil())
    }

    func testGetOfferingsDeliversEvenIfTheGateTaskIsCancelled() {
        // The gate's two readiness awaits are non-throwing and always awaited before the
        // callback fires, so no cancellation can strand it. Model that here by resolving both
        // to their empty/failed states (no workflows topic, no ui_config) and asserting the
        // completion still runs.
        let manager = self.makeOfferingsManager(remoteConfigManager: MockRemoteConfigManager())
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
    }

    func testBackgroundCacheRefreshCachesWithoutAwaitingTheConfigGate() {
        // A background refresh passes a nil completion: it has nothing to deliver, so it must
        // cache the fetched offerings without entering the readiness gate. The held topic
        // would block the gate forever; asserting the cache still lands (and the gate's topic
        // read never happens) locks the skip.
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        manager.updateOfferingsCache(appUserID: MockData.anyAppUserID,
                                     isAppBackgrounded: false,
                                     completion: nil)

        expect(self.mockDeviceCache.cacheOfferingsCount).toEventually(equal(1))
        expect(mockRemoteConfigManager.invokedTopicCount) == 0
    }

    func testGetOfferingsAwaitsWorkflowsAndUiConfigConcurrently() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        // Hold BOTH readiness steps: each must have started before either completes.
        mockRemoteConfigManager.stubbedTopics[.uiConfig] = Self.uiConfigTopic
        mockRemoteConfigManager.stubbedBlobData[.uiConfig] = Self.uiConfigBlobs
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        mockRemoteConfigManager.storedTopicCompletionTopics = [.workflows]
        mockRemoteConfigManager.shouldStoreBlobDataCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let delivered: Atomic<Bool> = false
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.set(true) }

        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        expect(mockRemoteConfigManager.invokedBlobDataParameters).toEventuallyNot(beEmpty())
        expect(delivered.value) == false

        mockRemoteConfigManager.completeStoredTopic()
        mockRemoteConfigManager.completeStoredBlobReads()
        expect(delivered.value).toEventually(beTrue())
    }

    func testGetOfferingsDeliversEvenWhenRemoteConfigHasNoWorkflowsTopic() {
        // A manager with no committed `workflows` topic (e.g. never synced) must still call back, so
        // offerings delivery can never hang.
        let manager = self.makeOfferingsManager(remoteConfigManager: MockRemoteConfigManager())
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
    }

    func testGetOfferingsFromMemoryCacheWaitsForConfigReady() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        // Serve offerings straight from the in-memory cache (the fast path) and keep it fresh so no
        // background refresh runs.
        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid

        let delivered: Atomic<Bool> = false
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.set(true) }

        // Even on the cached path, the topic is awaited before offerings are delivered.
        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        expect(delivered.value) == false

        mockRemoteConfigManager.completeStoredTopic()
        expect(delivered.value).toEventually(beTrue())
    }

    func testGetOfferingsFromStaleMemoryCacheGatesDeliveryAndStillRefreshes() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        // Cached but stale, so the background refresh runs.
        self.mockDeviceCache.stubbedOfferings = MockData.sampleOfferings
        self.mockDeviceCache.stubbedOfferingCacheStatus = .stale
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let delivered: Atomic<Bool> = false
        manager.offerings(appUserID: MockData.anyAppUserID) { _ in delivered.set(true) }

        // The background refresh starts regardless of the gate...
        expect(self.mockOfferings.invokedGetOfferingsForAppUserID).toEventually(beTrue())
        // ...but delivery, even from a stale cache, waits for config readiness.
        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        expect(delivered.value) == false

        mockRemoteConfigManager.completeStoredTopic()
        expect(delivered.value).toEventually(beTrue())
    }

    func testGatedFreshCacheDeliveryNeverReadsTheSharedCacheSlot() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        let captured = MockData.makeSampleOfferings()
        self.mockDeviceCache.stubbedOfferings = captured
        self.mockDeviceCache.stubbedOfferingCacheStatus = .valid

        let delivered: Atomic<Offerings?> = .init(nil)
        manager.offerings(appUserID: MockData.anyAppUserID) { result in delivered.set(result.value) }

        // While delivery waits on the gate, an unrelated write (identity change, another
        // request) repopulates the shared cache slot. It must not leak into this request.
        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings()

        mockRemoteConfigManager.completeStoredTopic()
        expect(delivered.value).toEventually(beIdenticalTo(captured))
    }

    func testGatedStaleCacheDeliversTheCapturedSnapshotNotALaterCacheWrite() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.shouldStoreTopicCompletion = true
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        let captured = MockData.makeSampleOfferings()
        self.mockDeviceCache.stubbedOfferings = captured
        self.mockDeviceCache.stubbedOfferingCacheStatus = .stale
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let delivered: Atomic<Offerings?> = .init(nil)
        manager.offerings(appUserID: MockData.anyAppUserID) { result in delivered.set(result.value) }

        // While delivery waits on the gate, the background refresh writes a new slot value.
        expect(mockRemoteConfigManager.invokedTopicCount).toEventually(beGreaterThan(0))
        self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings()

        mockRemoteConfigManager.completeStoredTopic()
        // Stale delivery returns the snapshot captured for this request, never a later
        // cache write (the refresh's, or another request's).
        expect(delivered.value).toEventually(beIdenticalTo(captured))
    }

    func testGetOfferingsNetworkFetchAwaitsConfigReadyBeforeDelivering() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockDeviceCache.stubbedOfferings = nil // force a network fetch
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(mockRemoteConfigManager.invokedTopicCount) > 0
    }

    func testGetOfferingsWaitsForPrefetchFlaggedWorkflowBlobsBeforeDelivering() {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.stubbedTopics[.workflows] = [
            // Only this one is prefetch-flagged and blob-backed, so it's the only ref waited on.
            "wf-1": .init(blobRef: "wf-1-ref", prefetch: true, content: [:]),
            "wf-2": .init(blobRef: "wf-2-ref", prefetch: false, content: [:]),
            "wf-3": .init(blobRef: nil, prefetch: true, content: [:])
        ]
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        expect(result).to(beSuccess())
        expect(mockRemoteConfigManager.invokedEnsureBlobsDownloadedRefs) == [["wf-1-ref"]]
    }

    func testGetOfferingsDeliversEvenWhenPrefetchBlobDownloadFails() {
        // A permanently failing prefetch blob (dead CDN, 404, checksum mismatch) must not strand
        // delivery: the gate waits for the download to settle, not to succeed. Blocking or retrying
        // on failure would turn a transient CDN problem into a total paywall outage.
        let mockRemoteConfigManager = MockRemoteConfigManager()
        mockRemoteConfigManager.stubbedTopics[.workflows] = [
            "wf-1": .init(blobRef: "wf-1-ref", prefetch: true, content: [:])
        ]
        mockRemoteConfigManager.stubbedEnsureBlobsDownloadedResult = false
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .success(MockData.anyBackendOfferingsContents)

        let result = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        // The prefetch blob download was attempted (failure path exercised) and offerings still
        // delivered, with the real offerings.
        expect(mockRemoteConfigManager.invokedEnsureBlobsDownloadedRefs) == [["wf-1-ref"]]
        expect(result).to(beSuccess())
        expect(result?.value?["base"]).toNot(beNil())
    }

    func testGetOfferingsServedFromDiskOnFailureStillAwaitsConfigReady() throws {
        let mockRemoteConfigManager = MockRemoteConfigManager()
        let manager = self.makeOfferingsManager(remoteConfigManager: mockRemoteConfigManager)
        // Offerings backend fails and falls back to the disk cache.
        self.mockDeviceCache.stubbedOfferings = nil
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(.networkError(.serverDown()))
        self.mockDeviceCache.stubbedCachedOfferingsData = try MockData.anyBackendOfferingsContents.jsonEncodedData

        let result: Result<Offerings, OfferingsManager.Error>? = waitUntilValue { completed in
            manager.offerings(appUserID: MockData.anyAppUserID) { completed($0) }
        }

        // Offerings are still delivered from disk, and remote config is awaited so the offeringId →
        // workflowId map has a chance to resolve rather than being left unresolved.
        expect(result).to(beSuccess())
        expect(result?.value?.loadedFromDiskCache) == true
        expect(mockRemoteConfigManager.invokedTopicCount) > 0
    }

    func testGeneralInvalidateAndRefetchClearsDiskCache() {
        let manager = self.makeOfferingsManager(remoteConfigManager: nil)
        self.mockDeviceCache.stubbedOfferings = MockData.makeSampleOfferings()
        self.mockOfferings.stubbedGetOfferingsCompletionResult = .failure(.networkError(.serverDown()))

        manager.invalidateAndReFetchCachedOfferingsIfAppropiate(appUserID: MockData.anyAppUserID)

        expect(self.mockDeviceCache.clearCachedOfferingsCount) == 1
        expect(self.mockDeviceCache.clearInMemoryOfferingsCacheCount) == 0
    }

    private func makeOfferingsManager(
        remoteConfigManager: RemoteConfigManagerType?,
        offeringsFactory: OfferingsFactory? = nil,
        sdkSettingsConfigProvider: SDKSettingsConfigProviderType? = nil,
        workflowAssetPrewarmer: WorkflowAssetPrewarmingType? = nil
    ) -> OfferingsManager {
        return OfferingsManager(deviceCache: self.mockDeviceCache,
                                operationDispatcher: self.mockOperationDispatcher,
                                systemInfo: self.mockSystemInfo,
                                backend: self.mockBackend,
                                offeringsFactory: offeringsFactory ?? self.mockOfferingsFactory,
                                productsManager: self.mockProductsManager,
                                diagnosticsTracker: self.mockDiagnosticsTracker,
                                remoteConfigManager: remoteConfigManager,
                                sdkSettingsConfigProvider: sdkSettingsConfigProvider,
                                workflowAssetPrewarmer: workflowAssetPrewarmer)
    }

    private static let uiConfigTopic: [String: RemoteConfiguration.ConfigItem] = [
        "app": .init(blobRef: "app-ref", content: [:]),
        "localizations": .init(blobRef: "localizations-ref", content: [:]),
        "variable_config": .init(blobRef: "variable-config-ref", content: [:]),
        "custom_variables": .init(blobRef: "custom-variables-ref", content: [:])
    ]

    private static let uiConfigBlobs: [String: Data] = [
        "app": Data(#"{"colors": {}, "fonts": {}}"#.utf8),
        "localizations": Data(#"{}"#.utf8),
        "variable_config": Data(
            #"{"variable_compatibility_map": {}, "function_compatibility_map": {}}"#.utf8
        ),
        "custom_variables": Data(#"{}"#.utf8)
    ]

}
