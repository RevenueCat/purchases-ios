//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  IntroEligibilityViewModelTests.swift
//
//  Created by Rick van der Linden on 12/17/26.

@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
final class IntroEligibilityViewModelTests: TestCase {

    func testComputeEligibilityStoresSinglePackageResult() async throws {
        let packages = try self.packages(for: TestData.offeringWithIntroOffer, template: .template1)
        let viewModel = IntroEligibilityViewModel(introEligibilityChecker: .producing(eligibility: .eligible))

        XCTAssertTrue(viewModel.allEligibility.isEmpty)

        await viewModel.computeEligibility(for: packages)

        XCTAssertEqual(viewModel.allEligibility, [TestData.packageWithIntroOffer: .eligible])
    }

    func testMissingSinglePackageResultDefaultsToUnknown() async throws {
        let packages = try self.packages(for: TestData.offeringWithIntroOffer, template: .template1)
        let viewModel = IntroEligibilityViewModel(introEligibilityChecker: .init { _ in [:] })

        await viewModel.computeEligibility(for: packages)

        XCTAssertEqual(viewModel.allEligibility, [TestData.packageWithIntroOffer: .unknown])
    }

    func testComputeEligibilityStoresMultiplePackageResults() async throws {
        let packages = try self.packages(for: TestData.offeringWithMultiPackagePaywall, template: .template2)
        let viewModel = IntroEligibilityViewModel(introEligibilityChecker: .producing(eligibility: .eligible))

        XCTAssertTrue(viewModel.allEligibility.isEmpty)

        await viewModel.computeEligibility(for: packages)

        XCTAssertEqual(viewModel.allEligibility, [
            TestData.annualPackage: .eligible,
            TestData.monthlyPackage: .eligible
        ])
    }

    func testInitializerDoesNotSeedResultsFromAsyncChecker() {
        let viewModel = IntroEligibilityViewModel(introEligibilityChecker: .init { _ in
            return [TestData.packageWithIntroOffer: .eligible]
        })

        XCTAssertTrue(viewModel.allEligibility.isEmpty)
    }

    #if DEBUG
    func testSnapshotInitializerSeedsOnlyTheConfiguredSinglePackage() throws {
        let packages = try self.packages(for: TestData.offeringWithIntroOffer, template: .template1)
        let viewModel = IntroEligibilityViewModel(
            introEligibilityChecker: .producing(eligibility: .eligible),
            snapshotPackages: packages,
            resolve: self.snapshotEligibility
        )

        XCTAssertEqual(viewModel.allEligibility, [TestData.packageWithIntroOffer: .eligible])
    }

    func testSnapshotInitializerSeedsAllConfiguredPackages() throws {
        let packages = try self.packages(for: TestData.offeringWithMultiPackagePaywall, template: .template2)
        let viewModel = IntroEligibilityViewModel(
            introEligibilityChecker: .producing(eligibility: .eligible),
            snapshotPackages: packages,
            resolve: self.snapshotEligibility
        )

        XCTAssertEqual(viewModel.allEligibility, [
            TestData.annualPackage: .ineligible,
            TestData.monthlyPackage: .eligible
        ])
    }

    private func snapshotEligibility(for packages: [Package]) -> [Package: IntroEligibilityStatus] {
        return Dictionary(uniqueKeysWithValues: packages.map { package in
            (package, package.packageType == .annual ? .ineligible : .eligible)
        })
    }
    #endif

    private func packages(
        for offering: Offering,
        template: PaywallTemplate
    ) throws -> TemplateViewConfiguration.PackageConfiguration {
        let paywall = try XCTUnwrap(offering.paywall)

        return try paywall.configuration(
            for: offering,
            template: template,
            mode: .fullScreen,
            fonts: DefaultPaywallFontProvider(),
            locale: .current,
            showZeroDecimalPlacePrices: false
        ).get().packages
    }

}
