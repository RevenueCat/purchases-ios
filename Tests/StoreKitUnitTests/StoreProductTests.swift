//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StoreProductTests.swift
//
//  Created by Andrés Boedo on 1/9/21.

import Nimble
@testable @_spi(Internal) @_spi(Experimental) import RevenueCat
import StoreKitTest
import XCTest

@available(iOS 14.0, tvOS 14.0, macOS 11.0, watchOS 7.0, *)
class StoreProductTests: StoreKitConfigTestCase {

    private var sk1Fetcher: ProductsFetcherSK1!

    private struct LocalizedPricePerMonthTestData {
        let price: Decimal
        let currencyCode: String
        let locale: String
        let numericPrice: String
        let localizedPrice: String
    }

    override func setUp() {
        super.setUp()

        self.sk1Fetcher = ProductsFetcherSK1(productsRequestFactory: ProductsRequestFactory(),
                                             requestTimeout: Self.requestTimeout)
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSK1AndSK2DetailsAreEquivalent() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let productIdentifiers = Set([
            "com.revenuecat.monthly_4.99.1_week_intro",
            "com.revenuecat.annual_39.99.2_week_intro",
            "lifetime"
        ])
        let sk1StoreProducts = try await self.sk1Fetcher.products(withIdentifiers: productIdentifiers)
        let sk1StoreProductsByID = sk1StoreProducts.dictionaryWithKeys { $0.productIdentifier }

        let sk2StoreProducts = try await ProductsFetcherSK2().products(identifiers: productIdentifiers)
        let sk2StoreProductsByID = sk2StoreProducts.dictionaryWithKeys { $0.productIdentifier }

        expect(sk1StoreProducts.count) == productIdentifiers.count
        expect(sk1StoreProducts.count) == sk2StoreProducts.count

        for sk1ProductID in sk1StoreProductsByID.keys {
            let sk1Product = try XCTUnwrap(sk1StoreProductsByID[sk1ProductID])
            let equivalentSK2Product = try XCTUnwrap(sk2StoreProductsByID[sk1ProductID])

            expectEqualProducts(sk1Product, equivalentSK2Product)
        }
    }

    func testSK1AndStoreProductDetailsAreEquivalent() async throws {
        let product = try await self.sk1Fetcher.product(withIdentifier: Self.productID)

        expectEqualProducts(product, StoreProduct.from(product: product))
    }

    func testSK1DiscountWithNoLocale() throws {
        let discount = MockSKProductDiscountWithNoPriceLocale()
        discount.mockPrice = 2.0

        let product = MockSK1Product(mockProductIdentifier: "product")
        product.mockDiscount = discount

        let storeProduct = StoreProduct(sk1Product: product)

        let storeDiscount = try XCTUnwrap(storeProduct.discounts.onlyElement)
        expect(storeDiscount.currencyCode).to(beNil())
        expect(storeDiscount.localizedPriceString) == "$2.00"
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSK2AndStoreProductDetailsAreEquivalent() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let product = try await ProductsFetcherSK2()
            .product(withIdentifier: Self.productID)

        expectEqualProducts(product, StoreProduct.from(product: product))
    }

    func testSk1DetailsWrapsCorrectly() throws {
        var result: Result<Set<SK1StoreProduct>, PurchasesError>!

        self.sk1Fetcher.products(withIdentifiers: Set([Self.productID])) { products in
            result = products
        }

        let timeout = Self.requestTimeout + 5
        expect(result).toEventuallyNot(beNil(), timeout: timeout.nimbleInterval)

        let products = try result.get()

        let sk1Product = try XCTUnwrap(products.onlyElement)
        let storeProduct = StoreProduct.from(product: sk1Product)

        expect(storeProduct.sk1Product) === sk1Product.underlyingSK1Product

        XCTAssertNil(storeProduct.testStoreProduct)

        expect(storeProduct.id) == Self.productID
        expect(storeProduct.productIdentifier) == Self.productID
        expect(storeProduct.productCategory) == .subscription
        expect(storeProduct.localizedDescription) == "Monthly subscription with a 1-week free trial"
        expect(storeProduct.currencyCode) == "USD"
        expect(storeProduct.price.description) == "4.99"
        expect(storeProduct.priceDecimalNumber).to(beCloseTo(4.99))
        expect(storeProduct.localizedPriceString) == "$4.99"
        expect(storeProduct.isFamilyShareable) == true
        expect(storeProduct.localizedTitle) == "Monthly Free Trial"
        // open the StoreKit Config file as source code to see the expected value
        expect(storeProduct.subscriptionGroupIdentifier) == "7096FF06"

        expect(storeProduct.subscriptionPeriod?.unit) == .month
        expect(storeProduct.subscriptionPeriod?.value) == 1

        let intro = try XCTUnwrap(storeProduct.introductoryDiscount)

        expect(intro.price) == 0.0
        expect(intro.priceDecimalNumber) == 0.0
        expect(intro.paymentMode) == .freeTrial
        expect(intro.offerIdentifier).to(beNil())
        expect(intro.subscriptionPeriod) == SubscriptionPeriod(value: 3, unit: .month)

        let offers = try XCTUnwrap(storeProduct.discounts)
        expect(offers).to(haveCount(2))

        expect(offers[0].price) == 40.99
        expect(offers[0].priceDecimalNumber).to(beCloseTo(40.99))
        expect(offers[0].paymentMode) == .payUpFront
        expect(offers[0].offerIdentifier) == "com.revenuecat.monthly_4.99.1_week_intro.year_discount"
        expect(offers[0].subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .year)
        expect(offers[0].numberOfPeriods) == 1

        expect(offers[1].price) == 20.15
        expect(offers[1].priceDecimalNumber).to(beCloseTo(20.15))
        expect(offers[1].paymentMode) == .payAsYouGo
        expect(offers[1].offerIdentifier) == "com.revenuecat.monthly_4.99.1_week_intro.pay_as_you_go"
        expect(offers[1].subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .month)
        expect(offers[1].numberOfPeriods) == 2
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSk2DetailsWrapsCorrectly() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let sk2Fetcher = ProductsFetcherSK2()

        let storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)

        // Can't use `===` because `SK2Product` is a `struct`
        expect(storeProduct.sk2Product) == storeProduct.sk2Product

        XCTAssertNil(storeProduct.testStoreProduct)

        expect(storeProduct.id) == Self.productID   // No billing plans
        expect(storeProduct.productIdentifier) == Self.productID
        expect(storeProduct.productCategory) == .subscription
        expect(storeProduct.productType) == .autoRenewableSubscription
        expect(storeProduct.localizedDescription) == "Monthly subscription with a 1-week free trial"
        expect(storeProduct.currencyCode) == "USD"
        expect(storeProduct.price.description) == "4.99"
        expect(storeProduct.priceDecimalNumber).to(beCloseTo(4.99))
        expect(storeProduct.localizedPriceString) == "$4.99"
        expect(storeProduct.isFamilyShareable) == true
        expect(storeProduct.localizedTitle) == "Monthly Free Trial"
        // open the StoreKit Config file as source code to see the expected value
        expect(storeProduct.subscriptionGroupIdentifier) == "7096FF06"

        expect(storeProduct.subscriptionPeriod?.unit) == .month
        expect(storeProduct.subscriptionPeriod?.value) == 1

        let intro = try XCTUnwrap(storeProduct.introductoryDiscount)

        expect(intro.price) == 0.0
        expect(intro.priceDecimalNumber) == 0.0
        expect(intro.paymentMode) == .freeTrial
        expect(intro.type) == .introductory
        expect(intro.offerIdentifier).to(beNil())
        expect(intro.subscriptionPeriod) == SubscriptionPeriod(value: 3, unit: .month)

        let offers = try XCTUnwrap(storeProduct.discounts)
        expect(offers).to(haveCount(2))

        expect(offers[0].price) == 40.99
        expect(offers[0].priceDecimalNumber).to(beCloseTo(40.99))
        expect(offers[0].paymentMode) == .payUpFront
        expect(offers[0].type) == .promotional
        expect(offers[0].offerIdentifier) == "com.revenuecat.monthly_4.99.1_week_intro.year_discount"
        expect(offers[0].subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .year)
        expect(offers[0].numberOfPeriods) == 1

        expect(offers[1].price) == 20.15
        expect(offers[1].priceDecimalNumber).to(beCloseTo(20.15))
        expect(offers[1].paymentMode) == .payAsYouGo
        expect(offers[1].type) == .promotional
        expect(offers[1].offerIdentifier) == "com.revenuecat.monthly_4.99.1_week_intro.pay_as_you_go"
        expect(offers[1].subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .month)
        expect(offers[1].numberOfPeriods) == 2
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSk2PriceFormatterFormatsCorrectly() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let sk2Fetcher = ProductsFetcherSK2()

        let storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)

        let priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        let productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "$4.99"
        expect(storeProduct.localizedPriceString) == "$4.99"
    }

    func testSk1PriceFormatterFormatsCorrectly() async throws {
        let storeProduct = try await self.sk1Fetcher.product(withIdentifier: Self.productID)

        let priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        let productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "$4.99"
        expect(storeProduct.localizedPriceString) == "$4.99"
    }

    func testSk1PriceFormatterUsesCurrentStorefront() async throws {
        try AvailabilityChecks.switchingStorefrontWithSKTestWorksOrSkipTest()
        testSession.locale = Locale(identifier: "es_ES")
        try await self.changeStorefront("ESP")

        let sk1Fetcher = ProductsFetcherSK1(requestTimeout: Configuration.storeKitRequestTimeoutDefault)

        var storeProduct = try await sk1Fetcher.product(withIdentifier: Self.productID)

        // This formatter would normally get locale form user preferences
        // but that's not possible to change in the tests so manually setting
        var priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        priceFormatter.locale = Locale(identifier: "es_ES")

        var productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "4,99 €"
        expect(storeProduct.currencyCode) == "EUR"

        testSession.locale = Locale(identifier: "en_EN")
        try await self.changeStorefront("USA")

        // Note: this test passes only because the cache is manually
        // cleared. `ProductsFetcherSK1` does not detect Storefront
        // changes to invalidate the cache. The changes are now managed by
        // `StoreKit2StorefrontListenerDelegate`.
        sk1Fetcher.clearCache()

        storeProduct = try await sk1Fetcher.product(withIdentifier: Self.productID)

        priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        priceFormatter.locale = Locale(identifier: "en_US")

        productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "$4.99"
        expect(storeProduct.currencyCode) == "USD"
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSk2PriceFormatterReactsToStorefrontChanges() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()
        try AvailabilityChecks.switchingStorefrontWithSKTestWorksOrSkipTest()

        testSession.locale = Locale(identifier: "es_ES")
        try await self.changeStorefront("ESP")

        let sk2Fetcher = ProductsFetcherSK2()

        var storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)

        // This formatter would normally get locale form user preferences
        // but that's not possible to change in the tests so manually setting
        var priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        priceFormatter.locale = Locale(identifier: "es_ES")

        var productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "4,99 €"
        expect(storeProduct.currencyCode) == "EUR"

        testSession.locale = Locale(identifier: "en_EN")
        try await self.changeStorefront("USA")

        storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)

        priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        priceFormatter.locale = Locale(identifier: "en_US")

        productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "$4.99"
        expect(storeProduct.currencyCode) == "USD"
    }

    @available(iOS 16.0, tvOS 16.0, macOS 13.0, watchOS 9.0, *)
    func testSk2PriceFormatterGetsLocaleFromStoreKit() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()
        try AvailabilityChecks.switchingStorefrontWithSKTestWorksOrSkipTest()

        let sk2Fetcher = ProductsFetcherSK2()

        self.testSession.locale = Locale(identifier: "es_ES")
        try await self.changeStorefront("ESP")

        var storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)
        var priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        var productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "4,99 €"
        expect(storeProduct.currencyCode) == "EUR"

        self.testSession.locale = Locale(identifier: "en_EN")
        try await self.changeStorefront("USA")

        storeProduct = try await sk2Fetcher.product(withIdentifier: Self.productID)
        priceFormatter = try XCTUnwrap(storeProduct.priceFormatter)
        productPrice = storeProduct.price as NSNumber

        expect(priceFormatter.string(from: productPrice)) == "$4.99"
        expect(storeProduct.currencyCode) == "USD"
    }

    func testSK1ProductTypeDoesNotCrash() async throws {
        let products = try await self.sk1Fetcher.products(withIdentifiers: [Self.productID])
        let product = try XCTUnwrap(products.first)

        // The value is undefined so we don't need to check it, just making sure this does not crash
        _ = product.productType
    }

    func testSK1ProductCategory() async throws {
        let subscription = try await self.sk1Fetcher.product(withIdentifier: Self.productID)
        let nonSubscription = try await self.sk1Fetcher.product(withIdentifier: Self.nonConsumableProductId)

        expect(subscription.productCategory) == .subscription
        expect(nonSubscription.productCategory) == .nonSubscription
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSK2ProductType() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let fetcher = ProductsFetcherSK2()

        let autoRenewable = try await fetcher.product(withIdentifier: Self.productID)
        let consumable = try await fetcher.product(withIdentifier: Self.consumableProductId)
        let nonConsumable = try await fetcher.product(withIdentifier: Self.nonConsumableProductId)
        let nonRenewable = try await fetcher.product(withIdentifier: Self.nonRenewableProductId)

        expect(consumable.productType) == .consumable
        expect(nonConsumable.productType) == .nonConsumable
        expect(nonRenewable.productType) == .nonRenewableSubscription
        expect(autoRenewable.productType) == .autoRenewableSubscription
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSK2ProductCategory() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let fetcher = ProductsFetcherSK2()

        let subscription = try await fetcher.product(withIdentifier: Self.productID)
        let nonSubscription = try await fetcher.product(withIdentifier: Self.nonConsumableProductId)

        expect(subscription.productCategory) == .subscription
        expect(nonSubscription.productCategory) == .nonSubscription
    }

    func testTestProduct() {
        let title = "Product"
        let price: Decimal = 3.99
        let currencyCode = "USD"
        let localizedPrice = "$3.99"
        let identifier = "com.revenuecat.product"
        let type: StoreProduct.ProductType = .autoRenewableSubscription
        let description = "Description"
        let subscriptionGroup = "group"
        let period: RevenueCat.SubscriptionPeriod = .init(value: 1, unit: .month)
        let isFamilyShareable = Bool.random()
        let expectedLocale: Locale = .current

        let product = TestStoreProduct(
            localizedTitle: title,
            price: price,
            currencyCode: currencyCode,
            localizedPriceString: localizedPrice,
            productIdentifier: identifier,
            productType: type,
            localizedDescription: description,
            subscriptionGroupIdentifier: subscriptionGroup,
            subscriptionPeriod: period,
            isFamilyShareable: isFamilyShareable,
            introductoryDiscount: nil,
            discounts: [],
            locale: expectedLocale
        )
        let storeProduct = product.toStoreProduct()

        XCTAssertNotNil(storeProduct.testStoreProduct)
        expect(storeProduct.id) == "com.revenuecat.product"
        expect(storeProduct.localizedTitle) == title
        expect(storeProduct.price) == price
        expect(storeProduct.localizedPriceString) == localizedPrice
        expect(storeProduct.productIdentifier) == identifier
        expect(storeProduct.productType) == type
        expect(storeProduct.productCategory) == .subscription
        expect(storeProduct.localizedDescription) == description
        expect(storeProduct.subscriptionGroupIdentifier) == subscriptionGroup
        expect(storeProduct.subscriptionPeriod) == period
        expect(storeProduct.currencyCode) == currencyCode
        expect(storeProduct.priceFormatter?.locale) == expectedLocale
        expect(storeProduct.priceFormatter?.currencyCode) == currencyCode
        expect(storeProduct.isFamilyShareable) == isFamilyShareable
    }

    // Legacy behavior: if no currencyCode is passed it will take the currencyCode from the locale
    func testTestProductWithCustomLocale() {
        let locale: Locale = .init(identifier: "es_ES")
        let product = TestStoreProduct(
            localizedTitle: "product",
            price: 3.99,
            localizedPriceString: "$3.99",
            productIdentifier: "identifier",
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            locale: locale
        )
        let storeProduct = product.toStoreProduct()

        expect(storeProduct.currencyCode) == locale.rc_currencyCode
        expect(storeProduct.priceFormatter?.locale) == locale
        expect(storeProduct.priceFormatter?.currencyCode) == locale.rc_currencyCode
    }

    func testTestProductWithCustomLocaleAndCurrency() {
        let locale: Locale = .init(identifier: "en_ES")
        let product = TestStoreProduct(
            localizedTitle: "product",
            price: 3.99,
            currencyCode: "USD",
            localizedPriceString: "$3.99",
            productIdentifier: "identifier",
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            locale: locale
        )
        let storeProduct = product.toStoreProduct()

        expect(storeProduct.currencyCode) == "USD"
        expect(storeProduct.priceFormatter?.locale) == locale
        expect(storeProduct.priceFormatter?.currencyCode) == "USD"
    }

    func testTestProductWithCustomCurrency() {
        let locale: Locale = .init(identifier: "en_US")
        let product = TestStoreProduct(
            localizedTitle: "product",
            price: 3.99,
            currencyCode: "EUR",
            localizedPriceString: "€3.99",
            productIdentifier: "identifier",
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            locale: locale
        )
        let storeProduct = product.toStoreProduct()

        expect(storeProduct.currencyCode) == "EUR"
        expect(storeProduct.priceFormatter?.locale) == locale
        expect(storeProduct.priceFormatter?.currencyCode) == "EUR"
    }

    func testWarningLogWhenGettingSK1ProductType() {
        let product = StoreProduct(sk1Product: .init())
        self.logger.verifyMessageWasNotLogged(Strings.storeKit.sk1_no_known_product_type)

        // Verify warning is only logged when calling method.
        expect(product.productType) == .defaultType
        self.logger.verifyMessageWasLogged(Strings.storeKit.sk1_no_known_product_type, level: .debug)
    }

    func testPricePerPeriod() async throws {
        let sk1Fetcher = ProductsFetcherSK1(requestTimeout: Configuration.storeKitRequestTimeoutDefault)

        let storeProduct = try await sk1Fetcher.product(withIdentifier: Self.productID)
        expect(storeProduct.localizedPricePerWeek) == "$1.14"
        expect(storeProduct.localizedPricePerMonth) == "$4.99"
        expect(storeProduct.localizedPricePerYear) == "$59.88"
    }

    func testPricePerPeriodRounding() async throws {
        let locale: Locale = .init(identifier: "en_US")
        let product = TestStoreProduct(
            localizedTitle: "product",
            price: 3.98999999999,
            currencyCode: "USD",
            localizedPriceString: "$3.99",
            productIdentifier: "identifier",
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            subscriptionPeriod: SubscriptionPeriod(value: 1, unit: .week),
            locale: locale
        )
        let storeProduct = product.toStoreProduct()

        expect(storeProduct.localizedPricePerWeek) == "$3.98"
        expect(storeProduct.localizedPricePerMonth) == "$17.33"
        expect(storeProduct.localizedPricePerYear) == "$208.04"
    }

    func testLocalizedPricePerMonthUsesCurrencyPrecisionWithoutChangingNumericPrice() {
        let tests: [LocalizedPricePerMonthTestData] = [
            .init(price: 9800, currencyCode: "JPY", locale: "ja_JP",
                  numericPrice: "816.66", localizedPrice: "¥816"),
            .init(price: 59000, currencyCode: "KRW", locale: "ko_KR",
                  numericPrice: "4916.66", localizedPrice: "₩4,916"),
            .init(price: 9.999, currencyCode: "KWD", locale: "en_US",
                  numericPrice: "0.83", localizedPrice: "KWD 0.833"),
            .init(price: 29.99, currencyCode: "USD", locale: "en_US",
                  numericPrice: "2.49", localizedPrice: "$2.49"),
            .init(price: 29.99, currencyCode: "EUR", locale: "de_DE",
                  numericPrice: "2.49", localizedPrice: "2,49 €")
        ]

        for test in tests {
            let product = TestStoreProduct(
                localizedTitle: "product",
                price: test.price,
                currencyCode: test.currencyCode,
                localizedPriceString: "",
                productIdentifier: "identifier",
                productType: .autoRenewableSubscription,
                localizedDescription: "",
                subscriptionPeriod: SubscriptionPeriod(value: 1, unit: .year),
                locale: .init(identifier: test.locale)
            )
            let storeProduct = product.toStoreProduct()

            expect(storeProduct.pricePerMonth) == NSDecimalNumber(string: test.numericPrice)
            expect(storeProduct.localizedPricePerMonth) == test.localizedPrice
        }
    }

    func testLocalizedPricePerWeekUsesCurrencyPrecisionWithoutChangingNumericPrice() {
        let product = TestStoreProduct(
            localizedTitle: "product",
            price: 9800,
            currencyCode: "JPY",
            localizedPriceString: "¥9,800",
            productIdentifier: "identifier",
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            subscriptionPeriod: SubscriptionPeriod(value: 1, unit: .year),
            locale: .init(identifier: "ja_JP")
        )
        let storeProduct = product.toStoreProduct()

        expect(storeProduct.pricePerWeek) == NSDecimalNumber(string: "187.94")
        expect(storeProduct.localizedPricePerWeek) == "¥187"
    }

}

@available(iOS 14.0, tvOS 14.0, macOS 11.0, watchOS 7.0, *)
extension StoreProductTests {

    func testIdReturnsProductIdentifierForSK1Product() {
        let productIdentifier = "com.revenuecat.product"
        let storeProduct = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: productIdentifier))

        expect(storeProduct.id) == productIdentifier
    }

    func testMultiSeatTieredPricingIsNilForSK1Product() {
        let sk1Product = MockSK1Product(mockProductIdentifier: "com.revenuecat.product")
        let sk1StoreProduct = SK1StoreProduct(sk1Product: sk1Product)

        expect(sk1StoreProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testMultiSeatTieredPricingIsNilForSK2SubscriptionWithoutMultiSeatSupport() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.productID)

        expect(storeProduct.productCategory) == .subscription
        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testMultiSeatTieredPricingIsNilForSK2ConsumableProduct() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.consumableProductId)

        expect(storeProduct.productType) == .consumable
        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testMultiSeatTieredPricingIsNilForSK2NonConsumableProduct() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.nonConsumableProductId)

        expect(storeProduct.productType) == .nonConsumable
        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    func testIdReturnsProductIdentifierForTestProductWithoutInstallmentsInfo() {
        let productIdentifier = "com.revenuecat.product"
        let storeProduct = Self.testProduct(
            productIdentifier: productIdentifier,
            installmentsInfo: nil
        )

        expect(storeProduct.id) == productIdentifier
    }

    func testIdPreservesProductIdentifierWithColonWithoutInstallmentsInfo() {
        let productIdentifier = "com.revenuecat.product:monthly"
        let storeProduct = Self.testProduct(
            productIdentifier: productIdentifier,
            installmentsInfo: nil
        )

        expect(storeProduct.id) == productIdentifier
    }

    func testPriceUsesProductPriceWhenInstallmentsInfoIsNil() throws {
        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            price: 3.99,
            installmentsInfo: nil
        )

        expect(storeProduct.price) == 3.99
    }

    func testPriceUsesProductPriceBelowIOS264EvenWithInstallmentsInfo() throws {
        // InstallmentsInfo shouldn't be populated below iOS 26.4, but it's a good thing to check
        // just in case.
        try AvailabilityChecks.iOS264APINotAvailableOrSkipTest()

        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            price: 3.99,
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 12,
                commitmentTotalPrice: 11.97
            )
        )

        expect(storeProduct.price) == 3.99
    }

    @available(iOS 26.4, tvOS 26.4, macOS 26.4, watchOS 26.4, visionOS 26.4, *)
    func testPriceUsesCommitmentTotalPriceOnIOS264WhenInstallmentsInfoIsPresent() throws {
        try AvailabilityChecks.iOS264APIAvailableOrSkipTest()

        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            price: 3.99,
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 12,
                commitmentTotalPrice: 11.97
            )
        )

        expect(storeProduct.price) == 11.97
    }

    func testLocalizedPriceStringUsesProductPriceStringWhenInstallmentsInfoIsNil() {
        let localizedPriceString = "$3.99"
        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            localizedPriceString: localizedPriceString,
            installmentsInfo: nil
        )

        expect(storeProduct.localizedPriceString) == localizedPriceString
    }

    func testLocalizedPriceStringUsesProductPriceStringBelowIOS264EvenWithInstallmentsInfo() throws {
        // InstallmentsInfo shouldn't be populated below iOS 26.4, but it's a good thing to check
        // just in case.
        try AvailabilityChecks.iOS264APINotAvailableOrSkipTest()

        let localizedPriceString = "$3.99"
        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            localizedPriceString: localizedPriceString,
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 12,
                commitmentTotalPrice: 11.97,
                commitmentTotalDisplayPrice: "$11.97"
            )
        )

        expect(storeProduct.localizedPriceString) == localizedPriceString
    }

    @available(iOS 26.4, tvOS 26.4, macOS 26.4, watchOS 26.4, visionOS 26.4, *)
    func testLocalizedPriceStringUsesCommitmentTotalDisplayPriceOnIOS264WhenInstallmentsInfoIsPresent() throws {
        try AvailabilityChecks.iOS264APIAvailableOrSkipTest()
        let commitmentTotalDisplayPrice = "$11.97"

        let storeProduct = Self.testProduct(
            productIdentifier: "com.revenuecat.product",
            localizedPriceString: "$3.99",
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 12,
                commitmentTotalPrice: 11.97,
                commitmentTotalDisplayPrice: commitmentTotalDisplayPrice
            )
        )

        expect(storeProduct.localizedPriceString) == commitmentTotalDisplayPrice
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testIdReturnsProductIdentifierForSK2ProductWithoutInstallmentsInfo() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await ProductsFetcherSK2().product(withIdentifier: Self.productID)

        expect(storeProduct.id) == Self.productID
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testRepresentsBillingPlanReturnsFalseForSK2ProductWithoutProductPlanIdentifier() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.productID)
        expect(storeProduct.representsBillingPlan) == false
    }

    @available(iOS 26.4, tvOS 26.4, macOS 26.4, watchOS 26.4, visionOS 26.4, *)
    func testRepresentsBillingPlanReturnsTrueForSK2ProductWithProductPlanIdentifier() async throws {
        try AvailabilityChecks.iOS264APIAvailableOrSkipTest()

        let productIdentifier = Self.productIDWithBillingPlans
        let compoundProductIdentifier = try XCTUnwrap(CompoundProductIdentifier(
            compoundProductIdentifier: "\(productIdentifier):monthly"
        ))
        let storeProduct = SK2StoreProduct(
            sk2Product: try await self.fetchSk2Product(productIdentifier),
            compoundProductIdentifier: compoundProductIdentifier
        )

        expect(storeProduct.representsBillingPlan) == true
    }

    func testIdAddsMonthlyProductPlanIdentifierForMonthlyInstallmentsInfo() throws {
        let productIdentifier = "com.revenuecat.product"
        let storeProduct = Self.testProduct(
            productIdentifier: productIdentifier,
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 3,
                billingPlanType: .monthly
            )
        )

        expect(storeProduct.id) == "\(productIdentifier):monthly"
    }

    func testIdReturnsProductIdentifierForUpFrontInstallmentsInfo() {
        let productIdentifier = "com.revenuecat.product"
        let storeProduct = Self.testProduct(
            productIdentifier: productIdentifier,
            installmentsInfo: Self.installmentsInfo(
                commitmentInstallmentsCount: 1,
                billingPlanType: .upFront
            )
        )

        expect(storeProduct.id) == productIdentifier
    }

}

// MARK: - Multiseat Tiered Pricing Tests

@available(iOS 14.0, tvOS 14.0, macOS 11.0, watchOS 7.0, *)
extension StoreProductTests {

    // MARK: SK2StoreProduct initializers

    @available(iOS 26.4, tvOS 26.4, macOS 26.4, watchOS 26.4, visionOS 26.4, *)
    func testMultiSeatTieredPricingIsNilForSK2ProductCreatedWithCompoundProductIdentifier() async throws {
        try AvailabilityChecks.iOS264APIAvailableOrSkipTest()

        let sk2Product = try await self.fetchSk2Product(Self.productID)
        let storeProduct = SK2StoreProduct(
            sk2Product: sk2Product,
            compoundProductIdentifier: CompoundProductIdentifier(for: sk2Product)
        )

        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 26.4, tvOS 26.4, macOS 26.4, watchOS 26.4, visionOS 26.4, *)
    func testMultiSeatTieredPricingIsNilForSK2ProductCreatedWithBillingPlanAndInstallmentsInfo() async throws {
        try AvailabilityChecks.iOS264APIAvailableOrSkipTest()

        let productIdentifier = Self.productIDWithBillingPlans
        let compoundProductIdentifier = try XCTUnwrap(CompoundProductIdentifier(
            compoundProductIdentifier: "\(productIdentifier):monthly"
        ))
        let storeProduct = SK2StoreProduct(
            sk2Product: try await self.fetchSk2Product(productIdentifier),
            compoundProductIdentifier: compoundProductIdentifier,
            installmentsInfo: Self.installmentsInfo(commitmentInstallmentsCount: 12)
        )

        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    // MARK: Public StoreProduct API

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductMultiSeatTieredPricingIsNilForSK1Product() throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.revenuecat.product"))

        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductMultiSeatTieredPricingIsNilForSK2SubscriptionWithoutMultiSeatSupport() async throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = StoreProduct(sk2Product: try await self.fetchSk2Product(Self.productID))

        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductMultiSeatTieredPricingIsNilForTestStoreProduct() throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = Self.testProduct(productIdentifier: "com.revenuecat.product", installmentsInfo: nil)

        expect(storeProduct.multiSeatTieredPricing).to(beNil())
    }

}

// MARK: - Multiseat Purchase Support Tests

@available(iOS 14.0, tvOS 14.0, macOS 11.0, watchOS 7.0, *)
extension StoreProductTests {

    func testSupportsMultiSeatPurchaseIsFalseForSK1Product() {
        let sk1Product = MockSK1Product(mockProductIdentifier: "com.revenuecat.product")
        let sk1StoreProduct = SK1StoreProduct(sk1Product: sk1Product)

        expect(sk1StoreProduct.supportsMultiSeatPurchase) == false
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSupportsMultiSeatPurchaseIsFalseForSK2SubscriptionWithoutMultiSeatSupport() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.productID)

        expect(storeProduct.productCategory) == .subscription
        expect(storeProduct.supportsMultiSeatPurchase) == false
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func testSupportsMultiSeatPurchaseIsFalseForSK2ConsumableProduct() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        let storeProduct = try await self.fetchSk2StoreProduct(Self.consumableProductId)

        expect(storeProduct.productType) == .consumable
        expect(storeProduct.supportsMultiSeatPurchase) == false
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testSupportsMultiSeatPurchaseMatchesUnderlyingSK2Product() async throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        #if compiler(>=6.4.4)
        let sk2Product = try await self.fetchSk2Product(Self.productID)
        let storeProduct = SK2StoreProduct(sk2Product: sk2Product)

        expect(storeProduct.supportsMultiSeatPurchase) == sk2Product.supportsMultiSeatPurchase
        #else
        throw XCTSkip("Multiseat purchases require Xcode 27.3 or later")
        #endif
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductSupportsMultiSeatPurchaseIsFalseForSK1Product() throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.revenuecat.product"))

        expect(storeProduct.supportsMultiSeatPurchase) == false
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductSupportsMultiSeatPurchaseIsFalseForSK2SubscriptionWithoutMultiSeatSupport() async throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = StoreProduct(sk2Product: try await self.fetchSk2Product(Self.productID))

        expect(storeProduct.supportsMultiSeatPurchase) == false
    }

    @available(iOS 27.3, tvOS 27.3, macOS 27.3, watchOS 27.3, visionOS 27.3, *)
    func testStoreProductSupportsMultiSeatPurchaseIsFalseForTestStoreProduct() throws {
        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        let storeProduct = Self.testProduct(productIdentifier: "com.revenuecat.product", installmentsInfo: nil)

        expect(storeProduct.supportsMultiSeatPurchase) == false
    }

}

// MARK: - Billing Plan Tests
@available(iOS 26.4, tvOS 26.4, watchOS 26.4, macOS 26.4, visionOS 26.4, *)
extension StoreProductTests {
    func testLoadsUpFrontProduct() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        let storeProduct = try await ProductsFetcherSK2().product(withIdentifier: Self.productIDWithBillingPlans)
        expect(storeProduct.productIdentifier).to(equal(Self.productIDWithBillingPlans))
        expect(storeProduct.id).to(equal(Self.productIDWithBillingPlans))
        expect(storeProduct.price).to(equal(11.88))
        expect(storeProduct.installmentsInfo).to(beNil())

        // Intro offer
        let introOffer: StoreProductDiscount = try XCTUnwrap(storeProduct.introductoryDiscount)
        expect(introOffer.paymentMode) == .freeTrial
        expect(introOffer.price).to(equal(0))
        expect(introOffer.subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .month)

        // Promo offer
        let discounts = storeProduct.discounts
        expect(discounts.count).to(equal(1))
        let promoOffer: StoreProductDiscount = try XCTUnwrap(discounts.first)
        expect(promoOffer.paymentMode).to(equal(.freeTrial))
        expect(promoOffer.type).to(equal(.promotional))
        expect(promoOffer.subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .month)
        expect(promoOffer.offerIdentifier).to(equal("upfront.promo.offer"))
    }

    func testLoadsMonthlyProductWithAnnualCommitment() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: "\(Self.productIDWithBillingPlans):monthly")
        expect(storeProduct.productIdentifier).to(equal(Self.productIDWithBillingPlans))
        expect(storeProduct.id).to(equal("\(Self.productIDWithBillingPlans):monthly"))
        // For a monthly billing plan, `price` returns the billing plan's total commitment price
        expect(storeProduct.price).to(equal(6))

        // InstallmentsInfo
        let installmentsInfo: InstallmentsInfo = try XCTUnwrap(storeProduct.installmentsInfo)
        expect(installmentsInfo.commitmentInstallmentsCount).to(equal(12))
        expect(installmentsInfo.commitmentInstallmentPeriod) == SubscriptionPeriod(value: 1, unit: .month)
        expect(installmentsInfo.installmentBillingPrice).to(equal(0.5))
        expect(installmentsInfo.installmentBillingDisplayPrice).to(equal("$0.50"))
        expect(installmentsInfo.commitmentTotalPeriod) == SubscriptionPeriod(value: 1, unit: .year)
        expect(installmentsInfo.commitmentTotalPrice).to(equal(6))
        expect(installmentsInfo.commitmentTotalDisplayPrice).to(equal("$6.00"))
        expect(installmentsInfo.billingPlanType).to(equal(BillingPlanType.monthly))

        // Intro offer
        let introOffer: StoreProductDiscount = try XCTUnwrap(storeProduct.introductoryDiscount)
        expect(introOffer.paymentMode) == .freeTrial
        expect(introOffer.price).to(equal(0))
        expect(introOffer.subscriptionPeriod) == SubscriptionPeriod(value: 2, unit: .month)

        // Promo offer
        let discounts = storeProduct.discounts
        expect(discounts.count).to(equal(1))
        let promoOffer: StoreProductDiscount = try XCTUnwrap(discounts.first)
        expect(promoOffer.paymentMode).to(equal(.freeTrial))
        expect(promoOffer.type).to(equal(.promotional))
        expect(promoOffer.subscriptionPeriod) == SubscriptionPeriod(value: 2, unit: .month)
        expect(promoOffer.offerIdentifier).to(equal("12mocommitment.promo.offer"))
    }
}

// MARK: - Subscription Bundles & Suites Tests
@available(iOS 27.0, tvOS 27.0, macOS 27.0, watchOS 27.0, visionOS 27.0, *)
extension StoreProductTests {
    func testLoadsSubscriptionBundle() async throws {
        try AvailabilityChecks.iOS27APIAvailableOrSkipTest()

        let product = try await ProductsFetcherSK2().product(withIdentifier: Self.subscriptionBundleProductId)

        expect(product.productType) == .subscriptionBundle
        expect(product.productCategory) == .subscription
        expect(product.subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .year)
        expect(product.price.description) == "0.99"
        expect(product.localizedPriceString) == "$0.99"
    }

    func testLoadsSubscriptionSuite() async throws {
        try AvailabilityChecks.iOS27APIAvailableOrSkipTest()

        let product = try await ProductsFetcherSK2().product(withIdentifier: Self.subscriptionSuiteProductId)

        expect(product.productType) == .subscriptionSuite
        expect(product.productCategory) == .subscription
        expect(product.subscriptionPeriod) == SubscriptionPeriod(value: 1, unit: .year)
        expect(product.price.description) == "0.99"
        expect(product.localizedPriceString) == "$0.99"
    }
}

@available(iOS 14.0, tvOS 14.0, macOS 11.0, watchOS 7.0, *)
private extension StoreProductTests {

    func expectEqualProducts(_ productA: StoreProductType, _ productB: StoreProductType) {
        expect(productA.productIdentifier) == productB.productIdentifier
        // Note: can't compare productTypes because SK1 doesn't have full information
        expect(productA.productCategory) == productB.productCategory
        expect(productA.localizedDescription) == productB.localizedDescription
        expect(productA.price) == productB.price
        expect(productA.localizedPriceString) == productB.localizedPriceString
        expect(productA.productIdentifier) == productB.productIdentifier
        expect(productA.isFamilyShareable) == productB.isFamilyShareable
        expect(productA.localizedTitle) == productB.localizedTitle
        expect(productA.discounts) == productB.discounts

        if productA.subscriptionPeriod == nil {
            expect(productB.subscriptionPeriod).to(beNil())
        } else {
            expect(productA.subscriptionPeriod) == productB.subscriptionPeriod
        }

        if productA.introductoryDiscount == nil {
            expect(productB.introductoryDiscount).to(beNil())
        } else {
            expect(productA.introductoryDiscount) == productB.introductoryDiscount
        }

        if productA.subscriptionGroupIdentifier == nil {
            expect(productB.subscriptionGroupIdentifier).to(beNil())
        } else {
            expect(productA.subscriptionGroupIdentifier) == productB.subscriptionGroupIdentifier
        }
    }

    static func testProduct(
        productIdentifier: String,
        price: Decimal = 3.99,
        localizedPriceString: String = "$3.99",
        installmentsInfo: InstallmentsInfo?
    ) -> StoreProduct {
        return TestStoreProduct(
            localizedTitle: "product",
            price: price,
            currencyCode: "USD",
            localizedPriceString: localizedPriceString,
            productIdentifier: productIdentifier,
            productType: .autoRenewableSubscription,
            localizedDescription: "",
            subscriptionPeriod: SubscriptionPeriod(value: 1, unit: .month),
            locale: Locale(identifier: "en_US"),
            installmentsInfo: installmentsInfo
        ).toStoreProduct()
    }

    static func installmentsInfo(
        commitmentInstallmentsCount: Int,
        commitmentTotalPrice: Decimal? = nil,
        commitmentTotalDisplayPrice: String? = nil,
        billingPlanType: BillingPlanType = .monthly
    ) -> InstallmentsInfo {
        return InstallmentsInfo(
            commitmentInstallmentsCount: commitmentInstallmentsCount,
            commitmentInstallmentPeriod: SubscriptionPeriod(value: 1, unit: .month),
            installmentBillingPrice: 3.99,
            installmentBillingDisplayPrice: "$3.99",
            commitmentTotalPeriod: SubscriptionPeriod(value: commitmentInstallmentsCount, unit: .month),
            commitmentTotalPrice: commitmentTotalPrice ?? Decimal(commitmentInstallmentsCount) * 3.99,
            commitmentTotalDisplayPrice: commitmentTotalDisplayPrice
                ?? "$\(commitmentInstallmentsCount * 399 / 100).99",
            billingPlanType: billingPlanType
        )
    }

}
