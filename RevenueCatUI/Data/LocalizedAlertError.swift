//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  LocalizedAlertError.swift
//
//  Created by Nacho Soto on 7/21/23.

import RevenueCat
import SwiftUI

struct LocalizedAlertError: LocalizedError {

    struct Content {

        let title: String
        let message: String?

        init(error: NSError, locale: Locale) {
            let bundle = Localization.localizedBundle(locale)

            if let errorCode = error.revenueCatErrorCode {
                self.title = errorCode == .testStoreSimulatedPurchaseError
                    ? error.localizedDescription
                    : errorCode.userFacingMessage(in: bundle)
                self.message = nil
            } else {
                // Errors from custom purchase logic can carry a message meant for the user.
                self.title = bundle.localizedString(
                    forKey: "Something went wrong",
                    value: "Something went wrong",
                    table: nil
                )
                self.message = error.localizedDescription
            }
        }

    }

    private let underlyingError: NSError
    private let content: Content

    init(error: NSError, locale: Locale) {
        self.underlyingError = error
        self.content = .init(error: error, locale: locale)
    }

    var errorDescription: String? {
        return self.content.title
    }

    var failureReason: String? {
        return self.content.message
    }

    var recoverySuggestion: String? {
        self.underlyingError.localizedRecoverySuggestion
    }

}

extension NSError {

    var revenueCatErrorCode: ErrorCode? {
        guard self.domain == ErrorCode.errorDomain else { return nil }
        return ErrorCode(rawValue: self.code)
    }

}

extension ErrorCode {

    var isConnectionError: Bool {
        return self == .networkError || self == .offlineConnectionError
    }

    /// A localized message that can be shown to the user, unlike `description`, which is meant for developers.
    func userFacingMessage(in bundle: Bundle) -> String {
        let message = self.userFacingMessageKey
        return bundle.localizedString(forKey: message, value: message, table: nil)
    }

    private var userFacingMessageKey: String {
        switch self {
        case .networkError, .offlineConnectionError:
            return "Couldn't connect. Check your internet connection and try again."
        case .storeProblemError:
            return "There was a problem with the store. Please try again later."
        case .purchaseNotAllowedError:
            return "Purchases aren't allowed on this device."
        case .productNotAvailableForPurchaseError:
            return "This product isn't available right now."
        case .productAlreadyPurchasedError:
            return "You already own this product."
        case .paymentPendingError:
            return "Your payment is pending. You'll get access once it's approved."
        default:
            return "Something went wrong. Please try again."
        }
    }

}
