//
//  Purchases+PreviewPaywallTests.swift
//  RevenueCatTests
//
//  Created by Dave DeLong on 6/4/26.
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import Nimble
import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

@available(iOS 15.0, macOS 12.0, *)
class PreviewPaywallTests: TestCase {

    var presenter: PreviewPaywallPresenter {
        PreviewPaywallPresenter { _, _, _, _ in
            XCTFail("Unexpected workflow preview")
            throw CocoaError(.userCancelled)
        }
    }

    var paywall: PaywallData {
        PaywallData(id: "abcd",
                    templateName: "",
                    config: TestData.paywallWithNoIntroOffer.config,
                    localization: TestData.localization1,
                    assetBaseURL: TestData.paywallAssetBaseURL)
    }

    var offering: Offering {
        Offering(identifier: "1234",
                 serverDescription: "Main offering",
                 metadata: [:],
                 paywall: paywall,
                 availablePackages: TestData.packages,
                 webCheckoutUrl: nil)
    }

    func testAcceptsWorkflowPreviewWithoutFallbackPaywall() throws {
        let link = "rc://rc-paywall-preview?workflow_id=wf&variants=exp%3Db&preview_token=t&start=second"
        let url = try XCTUnwrap(URL(string: link))
        let shown = self.expectation(description: "present selected workflow")
        let presenter = PreviewPaywallPresenter { id, token, selection, start in
            XCTAssertEqual(start, "second")
            XCTAssertEqual(id, "wf")
            XCTAssertEqual(token, "t")
            XCTAssertEqual(selection, ["version": "published", "variants": "exp=b"])
            return UIViewController()
        }
        XCTAssertTrue(presenter.handle(locateOffering: { _ in
            XCTFail("A workflow preview must not resolve the fallback paywall")
            return nil
        }, url: url, viewController: MockViewController { shown.fulfill() }))
        self.wait(for: [shown], timeout: 1)
    }

    func testInvalidURLHost() throws {
        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://NOT_THE_RIGHT_HOST?offering_id=1234&paywall_id=abcd")!,
                                     viewController: nil)) == false
    }

    func testInvalidNumberOfParameters() throws {
        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://rc-paywall-preview")!,
                                     viewController: nil)) == false

        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://rc-paywall-preview?offering_id=1234")!,
                                     viewController: nil)) == false
    }

    func testEmptyParameterValues() throws {
        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://rc-paywall-preview?offering_id=&paywall_id=abcd")!,
                                     viewController: nil)) == false

        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=")!,
                                     viewController: nil)) == false
    }

    func testMissingPresentationContext() throws {
        expect(self.presenter.handle(locateOffering: { _ in return nil },
                                     url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd")!,
                                     viewController: nil)) == false
    }

    func testOfferingsAreLocated() throws {
        let expectation = self.expectation(description: "locate offering")

        expect(self.presenter.handle(
            locateOffering: { offeringID in
                expect(offeringID == "1234") == true
                expectation.fulfill()
                return nil
            },
            url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd")!,
            viewController: MockViewController { })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }

    func testFailingToLocateOfferingDoesntPresent() throws {
        let expectation = self.expectation(description: "show paywall")
        expectation.isInverted = true

        expect(self.presenter.handle(
            locateOffering: { _ in
                throw CocoaError(.userCancelled)
            },
            url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd")!,
            viewController: MockViewController { expectation.fulfill() })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }

    func testNilOfferingDoesntPresent() throws {
        let expectation = self.expectation(description: "show paywall")
        expectation.isInverted = true

        expect(self.presenter.handle(
            locateOffering: { _ in
                return nil
            },
            url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd")!,
            viewController: MockViewController { expectation.fulfill() })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }

    func testWrongPaywallIDDoesntPresent() throws {
        let expectation = self.expectation(description: "show paywall")
        expectation.isInverted = true

        expect(self.presenter.handle(
            locateOffering: { _ in
                return self.offering
            },
            url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=wxyz")!,
            viewController: MockViewController { expectation.fulfill() })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }

    func testHappyPath() throws {
        let expectation = self.expectation(description: "show paywall")

        expect(self.presenter.handle(
            locateOffering: { _ in
                return self.offering
            },
            url: URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd")!,
            viewController: MockViewController { expectation.fulfill() })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }

    func testPaywallLinkWithWorkflowIDAndNoToken() throws {
        let url = try XCTUnwrap(URL(string: "rc://rc-paywall-preview?offering_id=1234&paywall_id=abcd&workflow_id=wf"))
        let expectation = self.expectation(description: "show paywall")

        expect(self.presenter.handle(
            locateOffering: { _ in
                return self.offering
            },
            url: url,
            viewController: MockViewController { expectation.fulfill() })
        ) == true

        self.wait(for: [expectation], timeout: 0.1)
    }
}

private class MockViewController: UIViewController {
    let present: () -> Void

    init(present: @escaping () -> Void) {
        self.present = present
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func present(_ viewControllerToPresent: UIViewController,
                          animated flag: Bool,
                          completion: (() -> Void)? = nil) {
        present()
    }

}

#endif
