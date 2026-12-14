//
//  PaywallsTesterTests.swift
//  PaywallsTesterTests
//
//  Created by Noah Martin on 10/24/24.
//

import XCTest
import SnapshottingTests

final class PaywallsTesterTests: SnapshotTest {
    override class func snapshotPreviews() -> [String]? {
        // Only record previews owned by PaywallsTester and RevenueCatUI.
        return ["PaywallsTester.*", "RevenueCatUI.*"]
    }
}
