// @generated
//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ErrorCodeTests.swift — DO NOT EDIT — generated from https://github.com/RevenueCat/purchases-error-codes
//

import Nimble
import XCTest

@testable import RevenueCat

class ErrorCodeTests: TestCase {

    func testUnknownErrorRawValue() {
        expect(ErrorCode.unknownError.rawValue) == 0
    }

    func testPurchaseCancelledErrorRawValue() {
        expect(ErrorCode.purchaseCancelledError.rawValue) == 1
    }

    func testStoreProblemErrorRawValue() {
        expect(ErrorCode.storeProblemError.rawValue) == 2
    }

    func testPurchaseNotAllowedErrorRawValue() {
        expect(ErrorCode.purchaseNotAllowedError.rawValue) == 3
    }

    func testPurchaseInvalidErrorRawValue() {
        expect(ErrorCode.purchaseInvalidError.rawValue) == 4
    }

    func testProductNotAvailableForPurchaseErrorRawValue() {
        expect(ErrorCode.productNotAvailableForPurchaseError.rawValue) == 5
    }

    func testProductAlreadyPurchasedErrorRawValue() {
        expect(ErrorCode.productAlreadyPurchasedError.rawValue) == 6
    }

    func testReceiptAlreadyInUseErrorRawValue() {
        expect(ErrorCode.receiptAlreadyInUseError.rawValue) == 7
    }

    func testInvalidReceiptErrorRawValue() {
        expect(ErrorCode.invalidReceiptError.rawValue) == 8
    }

    func testMissingReceiptFileErrorRawValue() {
        expect(ErrorCode.missingReceiptFileError.rawValue) == 9
    }

    func testNetworkErrorRawValue() {
        expect(ErrorCode.networkError.rawValue) == 10
    }

    func testInvalidCredentialsErrorRawValue() {
        expect(ErrorCode.invalidCredentialsError.rawValue) == 11
    }

    func testUnexpectedBackendResponseErrorRawValue() {
        expect(ErrorCode.unexpectedBackendResponseError.rawValue) == 12
    }

    func testReceiptInUseByOtherSubscriberErrorRawValue() {
        expect(ErrorCode.receiptInUseByOtherSubscriberError.rawValue) == 13
    }

    func testInvalidAppUserIdErrorRawValue() {
        expect(ErrorCode.invalidAppUserIdError.rawValue) == 14
    }

    func testOperationAlreadyInProgressForProductErrorRawValue() {
        expect(ErrorCode.operationAlreadyInProgressForProductError.rawValue) == 15
    }

    func testUnknownBackendErrorRawValue() {
        expect(ErrorCode.unknownBackendError.rawValue) == 16
    }

    func testInvalidAppleSubscriptionKeyErrorRawValue() {
        expect(ErrorCode.invalidAppleSubscriptionKeyError.rawValue) == 17
    }

    func testIneligibleErrorRawValue() {
        expect(ErrorCode.ineligibleError.rawValue) == 18
    }

    func testInsufficientPermissionsErrorRawValue() {
        expect(ErrorCode.insufficientPermissionsError.rawValue) == 19
    }

    func testPaymentPendingErrorRawValue() {
        expect(ErrorCode.paymentPendingError.rawValue) == 20
    }

    func testInvalidSubscriberAttributesErrorRawValue() {
        expect(ErrorCode.invalidSubscriberAttributesError.rawValue) == 21
    }

    func testLogOutAnonymousUserErrorRawValue() {
        expect(ErrorCode.logOutAnonymousUserError.rawValue) == 22
    }

    func testConfigurationErrorRawValue() {
        expect(ErrorCode.configurationError.rawValue) == 23
    }

    func testUnsupportedErrorRawValue() {
        expect(ErrorCode.unsupportedError.rawValue) == 24
    }

    func testEmptySubscriberAttributesRawValue() {
        expect(ErrorCode.emptySubscriberAttributes.rawValue) == 25
    }

    func testProductDiscountMissingIdentifierErrorRawValue() {
        expect(ErrorCode.productDiscountMissingIdentifierError.rawValue) == 26
    }

    func testProductDiscountMissingSubscriptionGroupIdentifierErrorRawValue() {
        expect(ErrorCode.productDiscountMissingSubscriptionGroupIdentifierError.rawValue) == 28
    }

    func testCustomerInfoErrorRawValue() {
        expect(ErrorCode.customerInfoError.rawValue) == 29
    }

    func testSystemInfoErrorRawValue() {
        expect(ErrorCode.systemInfoError.rawValue) == 30
    }

    func testBeginRefundRequestErrorRawValue() {
        expect(ErrorCode.beginRefundRequestError.rawValue) == 31
    }

    func testProductRequestTimedOutRawValue() {
        expect(ErrorCode.productRequestTimedOut.rawValue) == 32
    }

    func testApiEndpointBlockedErrorRawValue() {
        expect(ErrorCode.apiEndpointBlockedError.rawValue) == 33
    }

    func testInvalidPromotionalOfferErrorRawValue() {
        expect(ErrorCode.invalidPromotionalOfferError.rawValue) == 34
    }

    func testOfflineConnectionErrorRawValue() {
        expect(ErrorCode.offlineConnectionError.rawValue) == 35
    }

    func testFeatureNotAvailableInCustomEntitlementsComputationModeRawValue() {
        expect(ErrorCode.featureNotAvailableInCustomEntitlementsComputationMode.rawValue) == 36
    }

    func testSignatureVerificationFailedRawValue() {
        expect(ErrorCode.signatureVerificationFailed.rawValue) == 37
    }

    func testFeatureNotSupportedWithStoreKit1RawValue() {
        expect(ErrorCode.featureNotSupportedWithStoreKit1.rawValue) == 38
    }

    func testInvalidWebPurchaseTokenRawValue() {
        expect(ErrorCode.invalidWebPurchaseToken.rawValue) == 39
    }

    func testPurchaseBelongsToOtherUserRawValue() {
        expect(ErrorCode.purchaseBelongsToOtherUser.rawValue) == 40
    }

    func testExpiredWebPurchaseTokenRawValue() {
        expect(ErrorCode.expiredWebPurchaseToken.rawValue) == 41
    }

    func testTestStoreSimulatedPurchaseErrorRawValue() {
        expect(ErrorCode.testStoreSimulatedPurchaseError.rawValue) == 42
    }

    func testItemNotPurchasedErrorRawValue() {
        expect(ErrorCode.itemNotPurchasedError.rawValue) == 43
    }

    func testErrorCodeEnumCasesAreCoveredInTests() {
        expect(ErrorCode.allCases).to(haveCount(43))
    }

}
