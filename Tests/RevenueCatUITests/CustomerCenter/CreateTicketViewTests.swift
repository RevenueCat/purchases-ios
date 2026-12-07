//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CreateTicketViewTests.swift
//
//  Created by Rosie Watson on 11/10/2025

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if os(iOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(macOS, unavailable)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
final class CreateTicketViewTests: TestCase {

    @MainActor
    func testCreateTicketViewCanBeInstantiatedWithoutCrashing() {
        #if !os(watchOS) && !os(macOS)
        let mockPurchases = MockCustomerCenterPurchases()
        let createTicketView = CreateTicketView(
            isPresented: .constant(true),
            purchasesProvider: mockPurchases
        )
            .environment(\.localization, CustomerCenterConfigData.mock().localization)
            .environment(\.appearance, CustomerCenterConfigData.mock().appearance)

        let viewController = UIHostingController(rootView: createTicketView)
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = viewController
        window.makeKeyAndVisible()
        viewController.view.layoutIfNeeded()

        expect(viewController.view).toNot(beNil())
        #endif
    }

    @MainActor
    func testDescriptionLimitIsInclusive() {
        let max = CreateTicketView.maxCharacters

        expect(CreateTicketView.isWithinDescriptionLimit(String(repeating: "a", count: max))) == true
        expect(CreateTicketView.isWithinDescriptionLimit(String(repeating: "a", count: max + 1))) == false
    }

    @MainActor
    func testDescriptionLimitCountsEmojiAsSingleCharacters() {
        let max = CreateTicketView.maxCharacters

        expect(CreateTicketView.isWithinDescriptionLimit(String(repeating: "👍🏽", count: max))) == true
        expect(CreateTicketView.isWithinDescriptionLimit(String(repeating: "👍🏽", count: max + 1))) == false
    }

    @MainActor
    func testEmailOverMaxCharactersIsInvalid() {
        let domain = "@example.com"
        let atLimit = String(repeating: "a", count: CreateTicketView.maxEmailCharacters - domain.count) + domain
        let overLimit = "a" + atLimit

        expect(atLimit.count) == CreateTicketView.maxEmailCharacters
        expect(CreateTicketView.isValidEmail(atLimit)) == true
        expect(CreateTicketView.isValidEmail(overLimit)) == false
    }
}

#endif
