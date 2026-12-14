//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CustomerInfo+ActiveDates.swift
//
//  Created by Nacho Soto on 3/7/23.

import Foundation

// MARK: - Internal

extension CustomerInfo {

    /// This grace period allows apps to continue functioning if the backend is down, but for a limited time.
    /// We don't want to continue granting entitlements with an outdated `requestDate` forever,
    /// since that would allow a user to get a free trial, then go offline and keep the entitlement with no time limit.
    static let requestDateGracePeriod: DispatchTimeInterval = .days(3)

    static func isDateActive(expirationDate: Date?,
                             for requestDate: Date,
                             store: Store,
                             dateProvider: DateProvider) -> Bool {
        guard let expirationDate = expirationDate else {
            return true
        }

        if store == .promotional {
            return expirationDate >= max(requestDate, dateProvider.now())
        }

        let (referenceDate, inGracePeriod) = Self.referenceDate(for: requestDate, dateProvider: dateProvider)
        let isActive = expirationDate.timeIntervalSince(referenceDate) >= 0

        if !inGracePeriod && !isActive {
            Logger.warn(Strings.purchase.entitlement_expired_outside_grace_period(expiration: expirationDate,
                                                                                  reference: requestDate))
        }

        return isActive
    }

    func activeKeys(dates: [String: Date?], stores: [String: Store]) -> Set<String> {
        return Set(
            dates
                .lazy
                .filter { self.isDateActive($1, store: stores[$0] ?? .unknownStore) }
                .map { key, _ in key }
        )
    }

}

// MARK: - Private

private extension CustomerInfo {

    static func referenceDate(for requestDate: Date, dateProvider: DateProvider) -> (Date, inGracePeriod: Bool) {
        let now = dateProvider.now()
        if now.timeIntervalSince(requestDate) <= Self.requestDateGracePeriod.seconds {
            return (requestDate, true)
        } else {
            return (now, false)
        }
    }

    func isDateActive(_ date: Date?, store: Store) -> Bool {
        return Self.isDateActive(expirationDate: date,
                                 for: self.requestDate,
                                 store: store,
                                 dateProvider: self.dateProvider)
    }

}
