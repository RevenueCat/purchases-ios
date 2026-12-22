//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointTestFixtures.swift
//

import Foundation
@_spi(Internal) @testable import RevenueCat

enum CheckpointTestFixtures {

    static func customerInfo(activeEntitlements: [String]) throws -> CustomerInfo {
        let infos = Dictionary(uniqueKeysWithValues: activeEntitlements.map { identifier in
            (
                identifier,
                EntitlementInfo(
                    identifier: identifier,
                    isActive: true,
                    willRenew: true,
                    periodType: .normal,
                    latestPurchaseDate: Date(timeIntervalSince1970: 0),
                    expirationDate: Date(timeIntervalSince1970: 4_102_444_800),
                    store: .appStore,
                    productIdentifier: "\(identifier)-product",
                    isSandbox: true,
                    ownershipType: .purchased
                )
            )
        })

        return CustomerInfo(
            entitlements: EntitlementInfos(entitlements: infos),
            requestDate: Date(timeIntervalSince1970: 0),
            firstSeen: Date(timeIntervalSince1970: 0),
            originalAppUserId: "test-user"
        )
    }

}

#if os(iOS) && !targetEnvironment(macCatalyst)
final class CheckpointHitRecorder: EventsListener {

    private let lock = NSLock()
    private var recordedHits: [(identifier: String, traceID: String?, checkpointType: String?)] = []

    var hits: [(identifier: String, traceID: String?, checkpointType: String?)] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.recordedHits
    }

    func onEventTracked(_ event: [String: Any]) {
        guard event["type"] as? String == "checkpoint_hit",
              let identifier = event["identifier"] as? String else { return }
        self.lock.lock()
        defer { self.lock.unlock() }
        self.recordedHits.append((
            identifier, event["trace_id"] as? String, event["checkpoint_type"] as? String
        ))
    }

}
#endif
