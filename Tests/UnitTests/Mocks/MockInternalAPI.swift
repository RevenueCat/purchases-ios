//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockInternalAPI.swift
//
//  Created by Nacho Soto on 9/6/23.

import Foundation
@_spi(Internal) @testable import RevenueCat

class MockInternalAPI: InternalAPI {

    public convenience init() {
        self.init(backendConfig: MockBackendConfiguration())
    }

    var invokedPostPaywallEvents: Bool = false
    var invokedPostPaywallEventsParameters: [[StoredFeatureEvent]] = []
    var stubbedPostPaywallEventsCompletionResult: BackendError?
    var stubbedPostPaywallEventsCallback: ((@escaping InternalAPI.ResponseHandler) -> Void)?

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    override func postFeatureEvents(
        events: [StoredFeatureEvent],
        completion: @escaping InternalAPI.ResponseHandler
    ) {
        self.invokedPostPaywallEvents = true
        self.invokedPostPaywallEventsParameters.append(events)

        if let callback = stubbedPostPaywallEventsCallback {
            callback(completion)
        } else {
            completion(self.stubbedPostPaywallEventsCompletionResult)
        }
    }

    var invokedPostDiagnosticsEvents: Bool = false
    var invokedPostDiagnosticsEventsParameters: [[DiagnosticsEvent]] = []
    var stubbedPostDiagnosticsEventsCompletionResult: BackendError?
    var stubbedPostDiagnosticsEventsCallback: ((@escaping InternalAPI.ResponseHandler) -> Void)?

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    override func postDiagnosticsEvents(
        events: [DiagnosticsEvent],
        completion: @escaping ResponseHandler
    ) {
        self.invokedPostDiagnosticsEvents = true
        self.invokedPostDiagnosticsEventsParameters.append(events)

        if let callback = stubbedPostDiagnosticsEventsCallback {
            callback(completion)
        } else {
            completion(self.stubbedPostDiagnosticsEventsCompletionResult)
        }
    }

    var invokedPostAdEvents: Bool = false
    var invokedPostAdEventsParameters: [[StoredAdEvent]] = []
    var stubbedPostAdEventsCompletionResult: BackendError?
    var stubbedPostAdEventsCallback: ((@escaping InternalAPI.ResponseHandler) -> Void)?

    @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
    override func postAdEvents(
        events: [StoredAdEvent],
        completion: @escaping InternalAPI.ResponseHandler
    ) {
        self.invokedPostAdEvents = true
        self.invokedPostAdEventsParameters.append(events)

        if let callback = stubbedPostAdEventsCallback {
            callback(completion)
        } else {
            completion(self.stubbedPostAdEventsCompletionResult)
        }
    }

}

extension MockInternalAPI: @unchecked Sendable {}
