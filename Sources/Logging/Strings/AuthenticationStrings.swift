//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  AuthenticationStrings.swift
//
//  Created by Dave DeLong on 8/19/26.

import Foundation

enum AuthenticationStrings {

    case unknownItem(_ key: String)
    case failedModification(_ key: String, _ error: any Error)
    case dpopKeyReadFailed(_ error: any Error)
    case dpopKeyRestoreFailed(_ error: any Error)
    case dpopSecureEnclaveKeyCreationFailed(_ error: any Error)
    case dpopProofCreationFailed(_ error: any Error)
    case dpopTokensBoundToAnotherKey
    case dpopIDTokenBoundToAnotherKey
    case tokenRefreshUserChanged
    case refreshingIDTokenBeforeLogIn
    case logInWithoutLinkAfterFailedRefresh
    case logInWithoutLinkAfterRejection
}

extension AuthenticationStrings: LogMessage {

    var description: String {
        switch self {
        case .unknownItem(let key):
            return "Unknown secure item: \(key)"
        case .failedModification(let key, let error):
            return "Failed to modify item \(key): \(error)"
        case .dpopKeyReadFailed(let error):
            return "Failed to read DPoP key: \(error)"
        case .dpopKeyRestoreFailed(let error):
            return "Stored DPoP key is unusable and will be replaced: \(error)"
        case .dpopSecureEnclaveKeyCreationFailed(let error):
            return "Failed to create DPoP key in the Secure Enclave; using a software key instead: \(error)"
        case .dpopProofCreationFailed(let error):
            return "Failed to create DPoP proof: \(error)"
        case .dpopTokensBoundToAnotherKey:
            return "IAM tokens are bound to a DPoP key this device no longer has. Discarding them."
        case .dpopIDTokenBoundToAnotherKey:
            return "The stored ID token is bound to a DPoP key this device no longer has. " +
                "Logging in without linking it."
        case .tokenRefreshUserChanged:
            return "The current user changed during a token refresh. Not retrying the previous user's requests."
        case .refreshingIDTokenBeforeLogIn:
            return "The previous user's ID token is expired or about to expire. Refreshing it before logging in."
        case .logInWithoutLinkAfterFailedRefresh:
            return "Couldn't refresh the previous user's ID token. Logging in without linking to that user."
        case .logInWithoutLinkAfterRejection:
            return "The backend rejected the previous user's ID token. Logging in again without linking to that user."
        }
    }

    var category: String { "authentication" }
}
