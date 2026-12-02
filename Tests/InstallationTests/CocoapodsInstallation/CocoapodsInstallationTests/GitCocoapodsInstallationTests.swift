//
//  Copyright RevenueCat Inc. All Rights Reserved.
//

@_spi(Internal) import RevenueCat
import RevenueCatUI
import XCTest

final class GitCocoapodsInstallationTests: XCTestCase {

    @MainActor
    func testGitSourcedInstallation() throws {
        XCTAssertTrue(Purchases.isConfigured)
        XCTAssertEqual(Purchases.installationMethod, "cocoapods")
        XCTAssertEqual(Purchases.shared.appUserID, "integrationTest")
        XCTAssertFalse(Purchases.shared.isAnonymous)

        if #available(iOS 15.0, *) {
            _ = PaywallView()
        }

        XCTAssertNotNil(Bundle(for: Purchases.self).url(forResource: "RevenueCat", withExtension: "bundle"))
        let uiFrameworkURL = try XCTUnwrap(Bundle.main.privateFrameworksURL)
            .appendingPathComponent("RevenueCatUI.framework")
        let uiFramework = try XCTUnwrap(Bundle(url: uiFrameworkURL))
        XCTAssertNotNil(uiFramework.url(forResource: "RevenueCat_RevenueCatUI", withExtension: "bundle"))
    }

    @MainActor
    func testCanFetchCustomerInfo() async throws {
        let customerInfo = try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent)
        XCTAssertNotEqual(customerInfo.entitlements.verification, .verifiedOnDevice)
    }

}
