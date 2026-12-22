//
//  LocalizedAlertErrorTests.swift
//
//
//  Created by Nacho Soto on 1/16/24.
//

import Nimble
import RevenueCat
@testable import RevenueCatUI
import StoreKit
import XCTest

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class LocalizedAlertGenericErrorTests: TestCase {

    private static let underlyingError = NSError(
        domain: "LocalizedAlertErrorTests",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Message provided by the app"]
    )

    func testTitleIsLocalized() {
        expect(Self.alert(locale: "en_US").errorDescription) == "Something went wrong"
        expect(Self.alert(locale: "tr_TR").errorDescription) == "Bir şeyler yanlış gitti"
    }

    func testMessageProvidedByTheAppIsPreserved() {
        expect(Self.alert(locale: "en_US").failureReason) == "Message provided by the app"
        expect(Self.alert(locale: "tr_TR").failureReason) == "Message provided by the app"
    }

    private static func alert(locale: String) -> LocalizedAlertError {
        return .init(error: Self.underlyingError, locale: Locale(identifier: locale))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class LocalizedAlertErrorCodeTests: TestCase {

    func testStoreProblemUsesUserFacingMessage() {
        let alert = Self.alert(.storeProblemError, locale: "en_US")

        expect(alert.errorDescription) == "There was a problem with the store. Please try again later."
        expect(alert.failureReason).to(beNil())
    }

    func testStoreProblemIsLocalized() {
        let alert = Self.alert(.storeProblemError, locale: "tr_TR")

        expect(alert.errorDescription) == "Mağazayla ilgili bir sorun oluştu. Lütfen daha sonra tekrar deneyin."
        expect(alert.failureReason).to(beNil())
    }

    func testPendingPaymentIsNotPresentedAsAnError() {
        let alert = Self.alert(.paymentPendingError, locale: "tr_TR")

        expect(alert.errorDescription) == "Ödemeniz beklemede. Onaylandığında erişim kazanacaksınız."
        expect(alert.failureReason).to(beNil())
    }

    func testConnectionErrorsUseConnectionMessage() {
        let message = "Couldn't connect. Check your internet connection and try again."

        expect(Self.alert(.networkError, locale: "en_US").errorDescription) == message
        expect(Self.alert(.offlineConnectionError, locale: "en_US").errorDescription) == message
    }

    func testOtherErrorCodesUseGenericMessage() {
        expect(Self.alert(.configurationError, locale: "en_US").errorDescription)
        == "Something went wrong. Please try again."
    }

    func testTestStoreSimulatedErrorKeepsItsDescription() {
        let error = NSError(
            domain: ErrorCode.errorDomain,
            code: ErrorCode.testStoreSimulatedPurchaseError.rawValue,
            userInfo: [NSLocalizedDescriptionKey: "Simulated failure"]
        )
        let alert = LocalizedAlertError(error: error, locale: Locale(identifier: "tr_TR"))

        expect(alert.errorDescription) == "Simulated failure"
        expect(alert.failureReason).to(beNil())
    }

    private static func alert(_ code: ErrorCode, locale: String) -> LocalizedAlertError {
        return .init(error: code as NSError, locale: Locale(identifier: locale))
    }

}
