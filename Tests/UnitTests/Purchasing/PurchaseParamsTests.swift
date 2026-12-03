//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchaseParamsTests.swift
//
//  Created by Mark Villacampa on 30/10/24.

import Nimble
import XCTest

#if canImport(UIKit)
import UIKit
#endif

@_spi(Internal) @_spi(Experimental) @testable import RevenueCat

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
class PurchaseParamsTests: TestCase {

    // MARK: - PurchaseParams
    func testPurchaseParamsBuilderWithProduct() async throws {
        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let storeProduct = StoreProduct(sk1Product: product)
        let params = PurchaseParams.Builder(product: storeProduct).build()
        expect(params.package).to(beNil())
        expect(params.product).to(equal(StoreProduct(sk1Product: product)))
    }

    func testPurchaseParamsBuilderWithPackage() async throws {
        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk1Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        let params = PurchaseParams.Builder(package: package).build()
        expect(params.package).to(equal(package))
        expect(params.product).to(beNil())
    }

    func testPurchaseParamsBuilderWithOptions() async throws {
        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk1Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        let discount = MockStoreProductDiscount(offerIdentifier: "offerid1",
                                                currencyCode: product.priceLocale.currencyCode,
                                                price: 11.1,
                                                localizedPriceString: "$11.10",
                                                paymentMode: .payAsYouGo,
                                                subscriptionPeriod: .init(value: 1, unit: .month),
                                                numberOfPeriods: 2,
                                                type: .promotional)
        let signedData = PromotionalOffer.SignedData(identifier: "",
                                                     keyIdentifier: "",
                                                     nonce: UUID(),
                                                     signature: "",
                                                     timestamp: 0)
        let promoOffer = PromotionalOffer(discount: discount, signedData: signedData)
        let metadata = ["key": "value"]

        let winbackOffer = WinBackOffer(
            discount: MockStoreProductDiscount(
                offerIdentifier: nil,
                currencyCode: nil,
                price: 0,
                localizedPriceString: "",
                paymentMode: .freeTrial,
                subscriptionPeriod: .init(value: 1, unit: .week),
                numberOfPeriods: 1,
                type: .winBack
            )
        )

        var builder = PurchaseParams.Builder(package: package)
            .with(promotionalOffer: promoOffer)

        #if ENABLE_TRANSACTION_METADATA
        builder = builder.with(metadata: metadata)
        #endif

        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            builder = builder.with(winBackOffer: winbackOffer)
        }

        let params = builder.build()

        expect(params.package).to(equal(package))
        expect(params.product).to(beNil())

        #if ENABLE_TRANSACTION_METADATA
        expect(params.metadata).to(equal(metadata))
        #else
        expect(params.metadata).to(beNil())
        #endif

        expect(params.promotionalOffer).to(equal(promoOffer))

        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            expect(params.winBackOffer).to(equal(winbackOffer))
        }
    }

    func testPurchaseParamsBuilderWithQuantity() async throws {
        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let storeProduct = StoreProduct(sk1Product: product)

        let paramsDefault = PurchaseParams.Builder(product: storeProduct).build()
        expect(paramsDefault.quantity).to(beNil())

        let paramsWithQuantity = PurchaseParams.Builder(product: storeProduct)
            .with(quantity: 5)
            .build()
        expect(paramsWithQuantity.quantity).to(equal(5))

        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: storeProduct,
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        let paramsWithAllOptions = PurchaseParams.Builder(package: package)
            .with(quantity: 3)
            .build()
        expect(paramsWithAllOptions.quantity).to(equal(3))
        expect(paramsWithAllOptions.package).to(equal(package))
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSeats() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let storeProduct = StoreProduct(sk1Product: product)

        let paramsDefault = PurchaseParams.Builder(product: storeProduct).build()
        expect(paramsDefault.seats).to(beNil())

        let paramsWithSeats = PurchaseParams.Builder(product: storeProduct)
            .with(seats: 5)
            .build()
        expect(paramsWithSeats.seats).to(equal(5))
        expect(paramsWithSeats.product).to(equal(storeProduct))
        expect(paramsWithSeats.package).to(beNil())

        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: storeProduct,
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        let packageParams = PurchaseParams.Builder(package: package)
            .with(seats: 3)
            .build()
        expect(packageParams.seats).to(equal(3))
        expect(packageParams.package).to(equal(package))
        expect(packageParams.product).to(beNil())
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSeatsLastValueWins() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let package = buildMockPackage()

        let params = PurchaseParams.Builder(package: package)
            .with(seats: 2)
            .with(seats: 7)
            .build()
        expect(params.seats).to(equal(7))
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSeatsAndQuantity() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let package = buildMockPackage()

        let params = PurchaseParams.Builder(package: package)
            .with(quantity: 2)
            .with(seats: 4)
            .build()
        expect(params.quantity).to(equal(2))
        expect(params.seats).to(equal(4))
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSuppressStoreMultiSeatInvitationSheet() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        let storeProduct = StoreProduct(sk1Product: product)

        let paramsDefault = PurchaseParams.Builder(product: storeProduct).build()
        expect(paramsDefault.suppressStoreMultiSeatInvitationSheet).to(beNil())

        let paramsWithSuppress = PurchaseParams.Builder(product: storeProduct)
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .build()
        expect(paramsWithSuppress.suppressStoreMultiSeatInvitationSheet).to(beTrue())
        expect(paramsWithSuppress.product).to(equal(storeProduct))
        expect(paramsWithSuppress.package).to(beNil())

        let paramsWithoutSuppress = PurchaseParams.Builder(product: storeProduct)
            .with(suppressStoreMultiSeatInvitationSheet: false)
            .build()
        expect(paramsWithoutSuppress.suppressStoreMultiSeatInvitationSheet).to(beFalse())

        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: storeProduct,
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        let packageParams = PurchaseParams.Builder(package: package)
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .build()
        expect(packageParams.suppressStoreMultiSeatInvitationSheet).to(beTrue())
        expect(packageParams.package).to(equal(package))
        expect(packageParams.product).to(beNil())
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSuppressStoreMultiSeatInvitationSheetLastValueWins() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let package = buildMockPackage()

        let params = PurchaseParams.Builder(package: package)
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .with(suppressStoreMultiSeatInvitationSheet: false)
            .build()
        expect(params.suppressStoreMultiSeatInvitationSheet).to(beFalse())
    }

    // The invitation sheet is only presented for multiseat purchases, so this flag
    // will most likely be set alongside `.with(seats:)`.
    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithSuppressStoreMultiSeatInvitationSheetAndSeats() throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let package = buildMockPackage()

        let params = PurchaseParams.Builder(package: package)
            .with(seats: 4)
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .build()
        expect(params.seats).to(equal(4))
        expect(params.suppressStoreMultiSeatInvitationSheet).to(beTrue())
    }

    #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
    func testPurchaseParamsBuilderWithIntoOfferJWS() async throws {
        if #available(iOS 15.0, macOS 15.4, tvOS 18.4, watchOS 11.4, visionOS 2.4, *) {
            let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
            let storeProduct = StoreProduct(sk1Product: product)

            let paramsDefault = PurchaseParams.Builder(product: storeProduct).build()
            expect(paramsDefault.introductoryOfferEligibilityJWS).to(beNil())

            let paramsWithIntroOfferJWS = PurchaseParams.Builder(product: storeProduct)
                .with(introductoryOfferEligibilityJWS: "abc")
                .build()
            expect(paramsWithIntroOfferJWS.introductoryOfferEligibilityJWS).to(equal("abc"))

            let package = Package(identifier: "package",
                                  packageType: .monthly,
                                  storeProduct: storeProduct,
                                  offeringIdentifier: "offering",
                                  webCheckoutUrl: nil)
            let paramsWithAllOptions = PurchaseParams.Builder(package: package)
                .with(introductoryOfferEligibilityJWS: "abc")
                .build()
            expect(paramsWithAllOptions.introductoryOfferEligibilityJWS).to(equal("abc"))
            expect(paramsWithAllOptions.package).to(equal(package))
        }
    }

    func testPurchaseParamsBuilderWithPromotionalOfferPurchaseOptions() async throws {
        if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, visionOS 1.0, *) {
            let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
            let storeProduct = StoreProduct(sk1Product: product)
            let package = Package(identifier: "package",
                                  packageType: .monthly,
                                  storeProduct: storeProduct,
                                  offeringIdentifier: "offering",
                                  webCheckoutUrl: nil)

            let promotionalOfferOptions = StoreKit2PromotionalOfferPurchaseOptions(
                offerID: "offer-id",
                compactJWS: "signed-jws"
            )

            let productParams = PurchaseParams.Builder(product: storeProduct)
                .with(promotionalOfferOptions: promotionalOfferOptions)
                .build()

            expect(productParams.product) == storeProduct
            expect(productParams.package).to(beNil())
            expect(productParams.promotionalOfferOptions?.offerID) == promotionalOfferOptions.offerID
            expect(productParams.promotionalOfferOptions?.compactJWS) == promotionalOfferOptions.compactJWS

            let packageParams = PurchaseParams.Builder(package: package)
                .with(promotionalOfferOptions: promotionalOfferOptions)
                .build()

            expect(packageParams.package) == package
            expect(packageParams.product).to(beNil())
            expect(packageParams.promotionalOfferOptions?.offerID) == promotionalOfferOptions.offerID
            expect(packageParams.promotionalOfferOptions?.compactJWS) == promotionalOfferOptions.compactJWS
        }
    }

    #endif

    #if canImport(UIKit) && !os(watchOS)
    @available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *)
    func testPurchaseParamsBuilderWithConfirmInScene() throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        guard let uiScene: UIScene = UIScene.mock() else {
            fail("UIScene not mocked")
            return
        }
        let package = buildMockPackage()

        let purchaseParams: PurchaseParams = PurchaseParams.Builder(package: package)
            .with(confirmInScene: uiScene)
            .build()

        expect(purchaseParams.presentationContext).toNot(beNil())
        expect(purchaseParams.presentationContext?.scene).to(equal(uiScene))
    }
    #endif

    #if canImport(AppKit)
    @available(macOS 15.2, *)
    func testPurchaseParamsBuilderWithConfirmInWindow() throws {
        try AvailabilityChecks.macOS15_2APIAvailableOrSkipTest()

        guard let nsWindow: NSWindow = NSWindow.mock() else {
            fail("NSWindow not mocked")
            return
        }
        let package = buildMockPackage()

        let purchaseParams: PurchaseParams = PurchaseParams.Builder(package: package)
            .with(confirmInWindow: nsWindow)
            .build()

        expect(purchaseParams.presentationContext).toNot(beNil())
        expect(purchaseParams.presentationContext?.window).to(equal(nsWindow))
    }
    #endif
}

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
extension PurchaseParamsTests {
    private func buildMockPackage() -> Package {
        let product = MockSK1Product(mockProductIdentifier: "com.product.id1")
        return Package(identifier: "package",
                       packageType: .monthly,
                       storeProduct: StoreProduct(sk1Product: product),
                       offeringIdentifier: "offering",
                       webCheckoutUrl: nil)
    }
}
