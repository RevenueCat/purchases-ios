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

    private static let error = LocalizedAlertError(
        error: StoreKitError.networkError(URLError(.notConnectedToInternet)) as NSError
    )

    func testErrorDescription() {
        expect(Self.error.errorDescription) == "Error"
    }

    func testFailureReason() {
        expect(Self.error.failureReason) == "The operation couldn’t be completed. (NSURLErrorDomain error -1009.)"
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class LocalizedAlertErrorCodeTests: TestCase {

    private static let error = LocalizedAlertError(error: ErrorCode.storeProblemError as NSError)

    func testErrorDescription() {
        expect(Self.error.errorDescription) == "Error"
    }

    func testFailureReason() {
        #if os(macOS)
        expect(Self.error.failureReason) == "Error 2: There was a problem with the App Store. " +
            "This could also indicate the purchase dialog was cancelled."
        #else
        expect(Self.error.failureReason) == "Error 2: There was a problem with the App Store."
        #endif
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class LocalizedAlertPaymentPendingErrorTests: TestCase {

    private static let pendingError = ErrorCode.paymentPendingError as NSError

    func testIsNotTitledAsAnError() {
        expect(LocalizedAlertError(error: Self.pendingError).errorDescription) == ""
    }

    func testExplainsThatAccessFollowsApproval() {
        let error = LocalizedAlertError(
            error: Self.pendingError,
            bundle: Localization.localizedBundle(.init(identifier: "en_US"))
        )

        expect(error.failureReason) == "Your payment is pending. You'll get access once it's approved."
    }

    func testMessageIsLocalized() {
        let error = LocalizedAlertError(
            error: Self.pendingError,
            bundle: Localization.localizedBundle(.init(identifier: "de_DE"))
        )

        expect(error.failureReason) == "Deine Zahlung ist ausstehend. " +
            "Du erhältst Zugriff, sobald sie genehmigt wurde."
    }

}
