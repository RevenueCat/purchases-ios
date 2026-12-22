//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PlatformInfo.swift
//
//  Created by Josh Holtz on 2/17/22.

import Foundation

// swiftlint:disable missing_docs
extension Purchases {

    @objc(RCPlatformInfo)
    public final class PlatformInfo: NSObject {

        // swiftlint:disable:next nesting
        internal struct Storage: Hashable {
            let flavor: String
            let version: String
            let additionalHeaders: [String: String]
        }

        internal let storage: Storage

        var flavor: String { self.storage.flavor }
        var version: String { self.storage.version }
        var additionalHeaders: [String: String] { self.storage.additionalHeaders }

        @objc public init(flavor: String, version: String) {
            self.storage = Storage(flavor: flavor, version: version, additionalHeaders: [:])
        }

        /// - Parameter additionalHeaders: sent with every request to RevenueCat.
        /// Headers that the SDK sets take precedence regardless of case. Headers with an invalid name or value,
        /// or whose name appears more than once regardless of case, are ignored.
        @_spi(Internal) @objc public init(flavor: String, version: String, additionalHeaders: [String: String]) {
            self.storage = Storage(flavor: flavor, version: version, additionalHeaders: additionalHeaders)
        }

        public override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? PlatformInfo else { return false }
            return self.storage == other.storage
        }

        public override var hash: Int { self.storage.hashValue }
    }

    @objc public static var platformInfo: PlatformInfo?

}
