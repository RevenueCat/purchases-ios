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
        let message: String

        init(error: NSError, bundle: Bundle = .revenueCatUI) {
            let errorCode = error as? ErrorCode

            // Nothing failed: the purchase is waiting for approval, so it isn't presented as an error.
            guard errorCode != .paymentPendingError else {
                self.title = ""
                self.message = Self.paymentPendingMessage(in: bundle)
                return
            }

            self.title = "Error"

            if let errorCode {
                self.message = "Error \(error.code): \(errorCode.description)"
            } else {
                self.message = error.localizedDescription
            }
        }

        static func paymentPendingMessage(in bundle: Bundle) -> String {
            let message = "Your payment is pending. You'll get access once it's approved."
            return bundle.localizedString(forKey: message, value: message, table: nil)
        }

    }

    private let underlyingError: NSError
    private let content: Content

    init(error: NSError, bundle: Bundle = .revenueCatUI) {
        self.underlyingError = error
        self.content = .init(error: error, bundle: bundle)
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
