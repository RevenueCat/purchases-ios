//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//

@testable import RevenueCat
@testable import RevenueCatUI
#if os(iOS)
import UIKit
#endif
import XCTest

@available(iOS 15.0, macOS 12.0, watchOS 8.0, tvOS 15.0, *)
final class RevenueCatUIResourceTests: TestCase {

    func testLocalizations() {
        for language in ["en", "de"] {
            let url = Bundle.revenueCatUI.url(
                forResource: "Localizable",
                withExtension: "strings",
                subdirectory: nil,
                localization: language
            )
            XCTAssertEqual(url?.deletingLastPathComponent().lastPathComponent, "\(language).lproj")
        }
    }

    #if os(iOS)
    @MainActor
    func testAssetCatalogs() {
        for name in ["calendar_today", "default-paywall"] {
            XCTAssertNotNil(UIImage(named: name, in: .revenueCatUI, compatibleWith: nil), name)
        }
    }
    #endif

    func testLocalPaywallImages() throws {
        let paywall = PaywallData.createDefault(with: [TestData.monthlyPackage], locale: .current).withLocalImages
        for url in [paywall.headerImageURL, paywall.backgroundImageURL] {
            let image = try XCTUnwrap(url)
            XCTAssertTrue(image.isFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: image.path), image.path)
        }
    }

}
