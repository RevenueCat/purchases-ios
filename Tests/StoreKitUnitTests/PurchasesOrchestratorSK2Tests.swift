//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesOrchestratorSK2Tests.swift
//
//  Created by Mark Villacampa on 16/2/24.

import Combine
import Foundation
import Nimble
@testable @_spi(Internal) @_spi(Experimental) import RevenueCat
import StoreKit
import XCTest

#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

@available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
class PurchasesOrchestratorSK2Tests: BasePurchasesOrchestratorTests, PurchasesOrchestratorTests {

    override class var storeKitVersion: StoreKitVersion { .storeKit2 }

    private var mockStoreKit2ProductPurchaser: MockStoreKit2ProductPurchaser!

    override func setUp() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()
        try await super.setUp()
    }

    // MARK: - StoreFront Changes

    func testCloseStopsStorefrontUpdates() throws {
        let updates = AsyncStream<StorefrontType> { _ in }
        let listener = StoreKit2StorefrontListener(delegate: nil, updates: updates, userDefaults: nil)
        self.setUpOrchestrator(
            storeKit2TransactionListener: StoreKit2TransactionListener(
                diagnosticsTracker: nil,
                updates: AsyncStream { _ in }
            ),
            storeKit2StorefrontListener: listener,
            storeKit2ObserverModePurchaseDetector: MockStoreKit2ObserverModePurchaseDetector(),
            storeKit2ProductPurchaser: StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        )
        let task = try XCTUnwrap(listener.taskHandle)
        XCTAssertFalse(task.isCancelled)

        self.orchestrator.close()

        XCTAssertTrue(task.isCancelled)
        listener.listenForStorefrontChanges()
        XCTAssertNil(listener.taskHandle)
    }

    func testClearCachedProductsAndOfferingsAfterStorefrontChanges() async throws {
        self.orchestrator.storefrontValuesUpdated(with: MockStorefront(countryCode: "ESP"))

        expect(self.mockOfferingsManager.invokedInvalidateAndReFetchCachedOfferingsIfAppropiateCount) == 1
        expect(self.productsManager.invokedClearCacheCount) == 1
    }

    // MARK: - Purchasing

    func testPurchasePostsReceipt() async throws {
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let transaction = try await createTransaction(finished: true)
        let sk2Transaction = try XCTUnwrap(transaction.sk2Transaction)
        let product = try await self.fetchSk2Product()

        let shouldMockSecondPurchase = AvailabilityChecks.activeRepurchaseWithSKTestNeedsWorkaround
        if shouldMockSecondPurchase {
            // On iOS 27, repurchasing the same active subscription can hang in StoreKit's confirmation path because
            // the test host has no usable presentation scene. This StoreKitTest regression is tracked in
            // https://github.com/RevenueCat/purchases-ios/pull/7742. Therefore, mock the second purchase; this test
            // verifies receipt posting, while the transaction and JWS still come from the first real purchase.
            self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
            self.mockStoreKit2ProductPurchaser.stubbedPurchaseResult = .init(
                .success(.success(.verified(sk2Transaction)))
            )
            self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
            self.setUpStoreKit2Listener()
        }
        self.mockStoreKit2TransactionListener?.mockTransaction = .init(sk2Transaction)
        self.mockStoreKit2TransactionListener?.mockJWSToken = transaction.jwsRepresentation!

        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk2Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)

        _ = try await orchestrator.purchase(sk2Product: product,
                                            package: package,
                                            promotionalOffer: nil,
                                            winBackOffer: nil,
                                            introductoryOfferEligibilityJWS: nil,
                                            billingPlanType: nil,
                                            promotionalOfferOptions: nil)

        if shouldMockSecondPurchase {
            expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        }
        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .jws(transaction.jwsRepresentation!)
        expect(self.backend.invokedPostReceiptDataParameters?.productData).toNot(beNil())
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext?.offeringIdentifier
        ) == "offering"
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .purchase
    }

    func testPurchaseReturnsCorrectValues() async throws {
        backend.stubbedPostReceiptResult = .success(mockCustomerInfo)
        let mockTransaction = try await self.simulateAnyPurchase()
        mockStoreKit2TransactionListener?.mockTransaction = .init(mockTransaction.underlyingTransaction)

        let product = try await self.fetchSk2Product()
        let (transaction, customerInfo, userCancelled) = try await orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(transaction?.sk2Transaction) == mockTransaction.underlyingTransaction
        expect(userCancelled) == false

        let expectedCustomerInfo: CustomerInfo = .emptyInfo
        expect(customerInfo) == expectedCustomerInfo

        expect(self.mockStoreKit2TransactionListener?.invokedHandle) == true
        expect(self.mockStoreKit2TransactionListener?.invokedHandleCount) == 1
    }

    func testPurchaseDoesNotPostReceiptIfPurchaseFailed() async throws {
        // As of Xcode 15.2 this makes purchases fail with `StoreKitError.unknown`
        testSession.failTransactionsEnabled = true
        let product = try await fetchSk2Product()

        do {
            _ = try await orchestrator.purchase(sk2Product: product,
                                                package: nil,
                                                promotionalOffer: nil,
                                                winBackOffer: nil,
                                                introductoryOfferEligibilityJWS: nil,
                                                billingPlanType: nil,
                                                promotionalOfferOptions: nil)
            XCTFail("Expected error")
        } catch {
            expect(self.backend.invokedPostReceiptData) == false
            expect(self.mockStoreKit2TransactionListener?.invokedHandle) == false
        }
    }

    func testPurchaseWithPromotionalOfferPostsReceiptIfSuccessful() async throws {
        throw XCTSkip("Purchasing with a promo offer in SK2 using a StoreKit Config file returns an unknown error")
    }

    func testPurchaseWithInvalidPromotionalOfferSignatureFails() async throws {
        let product = try await self.fetchSk2Product()
        let offer = PromotionalOffer.SignedData(
            identifier: "identifier \(Int.random(in: 0..<1000))",
            keyIdentifier: "key identifier \(Int.random(in: 0..<1000))",
            nonce: .init(),
            // This should be base64
            signature: "signature \(Int.random(in: 0..<1000))",
            timestamp: Int.random(in: 0..<1000)
        )

        do {
            _ = try await orchestrator.purchase(
                sk2Product: product,
                package: nil,
                promotionalOffer: offer,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )

            XCTFail("Expected error")
        } catch {
            expect(error).to(matchError(ErrorCode.invalidPromotionalOfferError))
            expect(error.localizedDescription)
                .to(contain("The signature generated by RevenueCat could not be decoded: \(offer.signature)"))
        }
    }

    func testPurchaseCancelled() async throws {
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        let product = try await self.fetchSk2Product()

        let (transaction, customerInfo, cancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil)

        expect(transaction).to(beNil())
        expect(customerInfo) == self.mockCustomerInfo
        expect(cancelled) == true
        expect(self.backend.invokedPostReceiptData) == false
    }

    #if swift(>=5.9)
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    func testPurchaseSK2CancelledWithPurchaseResult() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        // StoreKitTest on iOS 27 throws .unknown when configured to simulate .userCancelled.
        // Inject the result at the purchaser boundary to test the orchestrator's cancellation handling.
        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.mockStoreKit2ProductPurchaser.stubbedPurchaseResult = .init(.success(.userCancelled))
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        let (transaction, info, cancelled) = try await self.orchestrator.purchase(sk2Product: product,
                                                                                  package: nil,
                                                                                  promotionalOffer: nil,
                                                                                  winBackOffer: nil,
                                                                                  introductoryOfferEligibilityJWS: nil,
                                                                                  billingPlanType: nil,
                                                                                  promotionalOfferOptions: nil)

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        expect(self.mockStoreKit2TransactionListener?.invokedHandle) == true
        let purchaseResult = try XCTUnwrap(
            self.mockStoreKit2TransactionListener?.invokedHandleParameters?.purchaseResult.value)

        switch purchaseResult {
        case .userCancelled:
            // Expected
            break
        default:
            fail("Unexpected result: \(purchaseResult)")
        }

        expect(transaction).to(beNil())
        expect(info) === self.mockCustomerInfo
        expect(cancelled) == true
        expect(self.backend.invokedPostReceiptData) == false
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    func testPurchaseSK2CancelledWithThrownStoreKitError() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.mockStoreKit2ProductPurchaser.stubbedPurchaseResult = .init(.failure(StoreKitError.userCancelled))
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()
        let (transaction, info, cancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        expect(self.mockStoreKit2TransactionListener?.invokedHandle) == false
        expect(transaction).to(beNil())
        expect(info) === self.mockCustomerInfo
        expect(cancelled) == true
        expect(self.backend.invokedPostReceiptData) == false
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    func testReturnedSK2CancellationStillSignalsWhenCustomerInfoFetchFails() async throws {
        try await self.verifySK2CancellationWhenCustomerInfoFetchFails(purchaseResult: .success(.userCancelled))
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    func testThrownSK2CancellationStillSignalsWhenCustomerInfoFetchFails() async throws {
        try await self.verifySK2CancellationWhenCustomerInfoFetchFails(
            purchaseResult: .failure(StoreKitError.userCancelled)
        )
    }

    @MainActor
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    private func verifySK2CancellationWhenCustomerInfoFetchFails(
        purchaseResult: Result<Product.PurchaseResult, Error>
    ) async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.mockStoreKit2ProductPurchaser.stubbedPurchaseResult = .init(purchaseResult)
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .failure(
            .networkError(NetworkError.networkError(NSError(domain: "test-customer-info", code: 1)))
        )

        let product = StoreProduct(sk2Product: try await self.fetchSk2Product())
        var cancellationCount = 0
        let error = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                product: product,
                package: nil,
                trackDiagnostics: false,
                onStoreKit2UserCancelled: { cancellationCount += 1 },
                completion: { _, _, error, _ in continuation.resume(returning: error) }
            )
        }

        XCTAssertEqual(cancellationCount, 1)
        expect(error).to(matchError(ErrorCode.networkError))
    }

    #endif

    // MARK: - Purchasing, StoreKit 2 only

    func testPurchaseSK2IncludesAppUserIdIfUUID() async throws {
        let uuid = UUID()
        self.currentUserProvider = MockCurrentUserProvider(mockAppUserID: uuid.uuidString)
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        customerInfoManager.stubbedCustomerInfoResult = .success(.emptyInfo)
        backend.stubbedPostReceiptResult = .success(.emptyInfo)

        let product = try await fetchSk2Product()
        let result = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(result.transaction?.sk2Transaction?.appAccountToken).to(equal(uuid))
    }

    func testPurchaseSK2DoesNotIncludeAppUserIdIfNotUUID() async throws {
        self.currentUserProvider = MockCurrentUserProvider(mockAppUserID: "not_a_uuid")
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await fetchSk2Product()
        let result = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        expect(result.transaction?.sk2Transaction?.appAccountToken).to(beNil())
    }

    func testPurchaseSK2PostsSK2ReceiptInXcodeEnvironment() async throws {
        let mockListener = try XCTUnwrap(orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        let transaction = try await self.simulateAnyPurchase()
        mockListener.mockTransaction = .init(transaction.verifiedTransaction)
        mockListener.mockEnvironment = .xcode

        let receipt = StoreKit2Receipt(
            environment: .xcode,
            subscriptionStatusBySubscriptionGroupId: [
                "123_subscription_group_id": [
                    .init(state: .subscribed,
                          renewalInfoJWSToken: "123_renewal_info_jws_token",
                          transactionJWSToken: "123_transaction_jws_token")
                ]
            ],
            transactions: ["123_transaction_jws_token"],
            bundleId: "123_bundle_id",
            originalApplicationVersion: "123_original_application_version",
            originalPurchaseDate: Date(timeIntervalSince1970: 123))
        mockTransactionFetcher.stubbedReceipt = receipt

        let product = try await fetchSk2Product()
        let result = try await orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(result.transaction) == transaction.verifiedStoreTransaction
        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.productData).toNot(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .sk2receipt(receipt)
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext?.offeringIdentifier
        ).to(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .purchase
    }

    // MARK: - PurchaseParams

    #if canImport(UIKit) && !os(watchOS)
    @available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *)
    func testPurchaseWithPurchaseParamsForwardsConfirmInSceneToProductPurchaser() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        guard let scene = await UIScene.mock() else {
            fail("Failed to create UIScene mock")
            return
        }

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .with(confirmInScene: scene)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        expect(self.mockStoreKit2ProductPurchaser.receivedPresentationContext?.scene).to(equal(scene))
    }
    #endif

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
    @available(macOS 15.2, *)
    func testPurchaseWithPurchaseParamsForwardsConfirmInWindowToProductPurchaser() async throws {
        try AvailabilityChecks.macOS15_2APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        guard let window = await NSWindow.mock() else {
            fail("Failed to create NSWindow mock")
            return
        }

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .with(confirmInWindow: window)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        expect(self.mockStoreKit2ProductPurchaser.receivedPresentationContext?.window).to(equal(window))
    }
    #endif

    // Seats are only supported when compiled with Xcode 27.3+ (Swift 6.4.4). On earlier compilers,
    // PurchaseParamsValidator rejects them before the purchase starts (see PurchaseParamsValidatorTests).
    #if compiler(>=6.4.4)
    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPurchaseParamsPassesProductAndSeatsToProductPurchaser() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .with(seats: 10)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedProduct = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedProduct as? SK2Product)
        expect(receivedProduct) == product
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).to(containPurchaseOption(.seats(10)))
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPackagePurchaseParamsPassesProductAndSeatsToProductPurchaser() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()
        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk2Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(package: package)
            .with(seats: 10)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedProduct = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedProduct as? SK2Product)
        expect(receivedProduct) == product
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).to(containPurchaseOption(.seats(10)))
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPurchaseParamsPassesSuppressStoreMultiSeatInvitationSheetToProductPurchaser() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedProduct = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedProduct as? SK2Product)
        expect(receivedProduct) == product
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).to(containPurchaseOption(.multiSeatInvitationSheetSuppressed(true)))
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPackagePurchaseParamsPassesSuppressStoreMultiSeatInvitationSheetToProductPurchaser(
    ) async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()
        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk2Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(package: package)
            .with(suppressStoreMultiSeatInvitationSheet: true)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedProduct = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedProduct as? SK2Product)
        expect(receivedProduct) == product
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).to(containPurchaseOption(.multiSeatInvitationSheetSuppressed(true)))
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPurchaseParamsPassesFalseSuppressStoreMultiSeatInvitationSheetToProductPurchaser(
    ) async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .with(suppressStoreMultiSeatInvitationSheet: false)
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).to(containPurchaseOption(.multiSeatInvitationSheetSuppressed(false)))
    }

    @available(iOS 16.0, tvOS 16.0, watchOS 9.0, macOS 13.0, *)
    func testPurchaseWithPurchaseParamsWithoutSuppressStoreMultiSeatInvitationSheetDoesNotPassOption() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let product = try await self.fetchSk2Product()

        self.mockStoreKit2ProductPurchaser = MockStoreKit2ProductPurchaser()
        self.setUpOrchestrator(storeKit2ProductPurchaser: self.mockStoreKit2ProductPurchaser)
        self.setUpStoreKit2Listener()
        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)

        let params = PurchaseParams.Builder(product: StoreProduct(sk2Product: product))
            .build()

        _ = await withCheckedContinuation { continuation in
            self.orchestrator.purchase(
                params: params, trackDiagnostics: false
            ) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.mockStoreKit2ProductPurchaser.invokedPurchaseCount) == 1
        let receivedOptions = try XCTUnwrap(self.mockStoreKit2ProductPurchaser.receivedOptions)
        expect(receivedOptions).toNot(contain(.multiSeatInvitationSheetSuppressed(false)))
    }
    #endif

    func testPurchaseWithPurchaseParamsPostsReceipt() async throws {
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let transaction = try await createTransaction(finished: true)
        let product = try await self.fetchSk2Product()
        let package = Package(identifier: "package",
                              packageType: .monthly,
                              storeProduct: StoreProduct(sk2Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        mockStoreKit2TransactionListener?.mockTransaction = .init(transaction.sk2Transaction)
        mockStoreKit2TransactionListener?.mockJWSToken = transaction.jwsRepresentation!

        let metadata = ["key": "value"]
        let params = PurchaseParams.Builder(package: package)

        #if ENABLE_TRANSACTION_METADATA
        params = params.with(metadata: metadata)
        #endif

        _ = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: params.build(),
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .jws(transaction.jwsRepresentation!)
        expect(self.backend.invokedPostReceiptDataParameters?.productData).toNot(beNil())

        #if ENABLE_TRANSACTION_METADATA
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.metadata).to(equal(metadata))
        #else
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.metadata).to(beNil())
        #endif

        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext?.offeringIdentifier
        ) == "offering"
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .purchase
    }

    func testPurchaseWithPurchaseParamsReturnsCorrectValues() async throws {
        backend.stubbedPostReceiptResult = .success(mockCustomerInfo)
        let mockTransaction = try await self.simulateAnyPurchase()
        mockStoreKit2TransactionListener?.mockTransaction = .init(mockTransaction.underlyingTransaction)

        let product = try await self.fetchSk2Product()
        let storeProduct = StoreProduct(sk2Product: product)
        let discount = MockStoreProductDiscount(offerIdentifier: "offerid1",
                                                currencyCode: product.priceFormatStyle.currencyCode,
                                                price: 11.1,
                                                localizedPriceString: "$11.10",
                                                paymentMode: .payAsYouGo,
                                                subscriptionPeriod: .init(value: 1, unit: .month),
                                                numberOfPeriods: 2,
                                                type: .promotional)
        let offer = PromotionalOffer.SignedData(identifier: "",
                                                keyIdentifier: "",
                                                nonce: UUID(),
                                                signature: "",
                                                timestamp: 0)
        let promoOffer = PromotionalOffer(discount: discount, signedData: offer)
        let params = PurchaseParams.Builder(product: storeProduct)
                .with(promotionalOffer: promoOffer)
                .build()

        let (transaction, customerInfo, _, userCancelled) = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: params,
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(transaction?.sk2Transaction) == mockTransaction.underlyingTransaction
        expect(userCancelled) == false

        let expectedCustomerInfo: CustomerInfo = .emptyInfo
        expect(customerInfo) == expectedCustomerInfo

        expect(self.mockStoreKit2TransactionListener?.invokedHandle) == true
        expect(self.mockStoreKit2TransactionListener?.invokedHandleCount) == 1
    }

    func testPurchaseWithQuantitySucceeds() async throws {
        backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let product = try await self.fetchSk2Product(StoreKitConfigTestCase.consumableProductId)
        let storeProduct = StoreProduct(sk2Product: product)

        let quantity = 5
        let params = PurchaseParams.Builder(product: storeProduct)
            .with(quantity: quantity)
            .build()

        let (transaction, _, _, _) = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: params,
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }
        expect(transaction?.sk2Transaction?.purchasedQuantity) == quantity
    }

    func testPurchaseWithoutQuantityDefaultsToQuantityOne() async throws {
        backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let product = try await self.fetchSk2Product(StoreKitConfigTestCase.consumableProductId)
        let storeProduct = StoreProduct(sk2Product: product)

        let params = PurchaseParams.Builder(product: storeProduct).build()

        let (transaction, _, _, _) = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: params,
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(transaction?.sk2Transaction?.purchasedQuantity) == 1
    }

    func testPurchaseWithInvalidQuantityReturnsError() async throws {
        let product = try await self.fetchSk2Product(StoreKitConfigTestCase.consumableProductId)
        let storeProduct = StoreProduct(sk2Product: product)

        // Test quantity too low (0)
        let paramsTooLow = PurchaseParams.Builder(product: storeProduct)
            .with(quantity: 0)
            .build()

        let (transaction1, _, error1, userCancelled1) = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: paramsTooLow,
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(transaction1).to(beNil())
        expect(userCancelled1) == false
        expect(error1).to(matchError(ErrorCode.purchaseInvalidError))

        // Test quantity too high (11)
        let paramsTooHigh = PurchaseParams.Builder(product: storeProduct)
            .with(quantity: 11)
            .build()

        let (transaction2, _, error2, userCancelled2) = await withCheckedContinuation { continuation in
            orchestrator.purchase(params: paramsTooHigh,
                                  trackDiagnostics: false) { transaction, customerInfo, error, userCancelled in
                continuation.resume(returning: (transaction, customerInfo, error, userCancelled))
            }
        }

        expect(transaction2).to(beNil())
        expect(userCancelled2) == false
        expect(error2).to(matchError(ErrorCode.purchaseInvalidError))
    }

    // MARK: - Paywalls

    func testPurchaseWithPresentedPaywall() async throws {
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()

        _ = try await self.orchestrator.purchase(sk2Product: product,
                                                 package: nil,
                                                 promotionalOffer: nil,
                                                 winBackOffer: nil,
                                                 introductoryOfferEligibilityJWS: nil,
                                                 billingPlanType: nil,
                                                 promotionalOfferOptions: nil)

        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
    }

    func testPurchaseWithPaywallEventPassedAsParameter() async throws {
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()
        let paywallEvent = PaywallEvent.purchaseInitiated(
            Self.paywallEventCreationData,
            Self.paywallEventWithPurchaseInfo
        )

        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil,
            paywallEvent: paywallEvent
        )

        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
    }

    func testPurchaseFailureClearsPresentedPaywall() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()
        #if compiler(>=5.9)
        if #available(iOS 17.0, tvOS 17.0, macOS 14.0, watchOS 10.0, *) {
            try await self.testSession.setSimulatedError(.generic(.unknown), forAPI: .purchase)
        }
        #endif

        let product = try await self.fetchSk2Product()

        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo

        _ = try? await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        // Simulate clearing the cache (as PurchaseHandler would do on purchaseError)
        self.orchestrator.clearCachedPurchaseData(productIdentifier: Self.testProductId)

        #if compiler(>=5.9)
        if #available(iOS 17.0, tvOS 17.0, macOS 14.0, watchOS 10.0, *) {
            try await self.testSession.setSimulatedError(nil, forAPI: .purchase)
        }
        #endif
        self.testSession.resetToDefaultState()
        self.testSession.disableDialogs = true
//        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        // After purchaseError clears the cache, the second purchase should have no paywall data
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData).toNot(beNil())
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall
        ).to(beNil())
    }

    func testCancelEventClearsPresentedPaywall() async throws {
        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()

        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Simulate clearing the cache (as PurchaseHandler would do on cancel)
        self.orchestrator.clearCachedPurchaseData(productIdentifier: Self.testProductId)

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        // Verify the backend was called
        expect(self.backend.invokedPostReceiptDataParameters).toNot(beNil())
        // After cancel clears the cache, the purchase should have no paywall data
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall
        ).to(beNil())
    }

    func testPurchaseWithDifferentProductDoesNotIncludePaywallData() async throws {
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event with a DIFFERENT product ID
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithDifferentProductId
            ),
            productIdentifier: Self.testDifferentProductId
        )

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()

        _ = try await self.orchestrator.purchase(sk2Product: product,
                                                 package: nil,
                                                 promotionalOffer: nil,
                                                 winBackOffer: nil,
                                                 introductoryOfferEligibilityJWS: nil,
                                                 billingPlanType: nil,
                                                 promotionalOfferOptions: nil)

        // Verify the backend was called
        expect(self.backend.invokedPostReceiptDataParameters).toNot(beNil())
        // The paywall data should NOT be included because the product ID doesn't match
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall
        ).to(beNil())
    }

    func testCachedPaywallEventIsAttributedRegardlessOfEventCreationDate() async throws {
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Cache a paywall event whose internal creation date is far in the future.
        // With the unified cache, only the cache insertion date (dateProvider.now()) is used
        // for the date guard — not the event's own creation date.
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationDataInFuture,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()

        _ = try await self.orchestrator.purchase(sk2Product: product,
                                                 package: nil,
                                                 promotionalOffer: nil,
                                                 winBackOffer: nil,
                                                 introductoryOfferEligibilityJWS: nil,
                                                 billingPlanType: nil,
                                                 promotionalOfferOptions: nil)

        expect(self.backend.invokedPostReceiptDataParameters).toNot(beNil())
        // The paywall IS attributed because the cache date (from dateProvider.now())
        // is before the transaction's purchase date.
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
    }

    @available(iOS 15.0, tvOS 15.0, watchOS 8.0, macOS 12.0, *)
    func testPurchaseSyncsPaywallEvents() async throws {
        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let transaction = try await createTransaction(productID: Self.consumableProductId, finished: true)
        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(identifier: "package",
                              packageType: .custom,
                              storeProduct: StoreProduct(sk2Product: product),
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)
        mockStoreKit2TransactionListener?.mockTransaction = .init(transaction.sk2Transaction)
        mockStoreKit2TransactionListener?.mockJWSToken = transaction.jwsRepresentation!

        _ = try await orchestrator.purchase(sk2Product: product,
                                            package: package,
                                            promotionalOffer: nil,
                                            introductoryOfferEligibilityJWS: nil,
                                            billingPlanType: nil,
                                            promotionalOfferOptions: nil)

        let manager = try self.mockEventsManager

        self.operationDispatcher.invokedDispatchAsyncOnWorkerThread = false
        try await asyncWait { manager.invokedFlushFeatureEventsWithBackgroundTask.value == true }

        expect(self.operationDispatcher.invokedDispatchAsyncOnWorkerThread) == false
    }

    // MARK: - AdServices and Attributes

    func testPurchaseDoesNotPostAdServicesTokenIfNotEnabled() async throws {
        try AvailabilityChecks.skipIfTVOrWatchOSOrMacOS()

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )

        self.attributionFetcher.adServicesTokenToReturn = "token"
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()
        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.aadAttributionToken).to(beNil())
    }

    #if !os(tvOS) && !os(watchOS)
    func testPurchasePostsAdServicesTokenAndSubscriberAttributes() async throws {
        try AvailabilityChecks.skipIfTVOrWatchOSOrMacOS()

        // Test for custom entitlement computation mode.
        // Without that mode, the token is posted upon calling `enableAdServicesAttributionTokenCollection`
        self.systemInfo = .init(
            finishTransactions: true,
            customEntitlementsComputation: true,
            storeKitVersion: .storeKit2
        )
        self.setUpAttribution()
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )

        let token = "token"
        let attributes: SubscriberAttribute.Dictionary = [
            "attribute_1": .init(attribute: .campaign, value: "campaign"),
            "attribute_2": .init(attribute: .email, value: "email")
        ]

        self.attributionFetcher.adServicesTokenToReturn = "token"
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        self.attributionFetcher.adServicesTokenToReturn = "token"
        self.subscriberAttributesManager.stubbedUnsyncedAttributesByKeyResult = attributes
        self.attribution.enableAdServicesAttributionTokenCollection()

        mockListener.mockTransaction = .init(try await self.simulateAnyPurchase())

        let product = try await self.fetchSk2Product()
        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.aadAttributionToken) == token
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.unsyncedAttributes) == attributes
    }
    #endif

    // MARK: - Promotional Offers

    func testGetPromotionalOfferWorksIfThereIsATransaction() async throws {
        let transaction = try await createTransaction(finished: true)
        self.mockTransactionFetcher.stubbedFirstVerifiedAutoRenewableTransaction = transaction
        offerings.stubbedPostOfferCompletionResult = .success(("signature", "identifier", UUID(), 12345))

        let product = try await fetchSk2Product()
        let storeProductDiscount = MockStoreProductDiscount(offerIdentifier: "offerid1",
                                                            currencyCode: product.priceFormatStyle.currencyCode,
                                                            price: 11.1,
                                                            localizedPriceString: "$11.10",
                                                            paymentMode: .payAsYouGo,
                                                            subscriptionPeriod: .init(value: 1, unit: .month),
                                                            numberOfPeriods: 2,
                                                            type: .promotional)

        let result = try await orchestrator.promotionalOffer(forProductDiscount: storeProductDiscount,
                                                             product: StoreProduct(sk2Product: product))

        expect(result.signedData.identifier) == storeProductDiscount.offerIdentifier

        expect(self.offerings.invokedPostOfferCount) == 1
        expect(self.offerings.invokedPostOfferParameters?.offerIdentifier) == storeProductDiscount.offerIdentifier
        expect(self.offerings.invokedPostOfferParameters?.data?.serialized()) == transaction.jwsRepresentation
    }

    func testGetPromotionalOfferFailsWithIneligibleIfNoTransactionIsFound() async throws {
        // Non-renewable transactions do not count towards eligibility
        let transaction = try await createTransaction(finished: true)
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction

        self.mockTransactionFetcher.stubbedFirstVerifiedAutoRenewableTransaction = nil

        let product = try await self.fetchSk2Product()
        let storeProductDiscount = MockStoreProductDiscount(offerIdentifier: "offerid1",
                                                            currencyCode: product.priceFormatStyle.currencyCode,
                                                            price: 11.1,
                                                            localizedPriceString: "$11.10",
                                                            paymentMode: .payAsYouGo,
                                                            subscriptionPeriod: .init(value: 1, unit: .month),
                                                            numberOfPeriods: 2,
                                                            type: .promotional)

        do {
            _ = try await self.orchestrator.promotionalOffer(forProductDiscount: storeProductDiscount,
                                                             product: StoreProduct(sk2Product: product))
            fail("Expected error")
        } catch {
            expect(error).to(matchError(ErrorCode.ineligibleError))
        }

        expect(self.offerings.invokedPostOffer) == false
    }

    func testGetPromotionalOfferFailsWithIneligibleIfBackendReturnsIneligible() async throws {
        let transaction = try await createTransaction(finished: true)
        self.mockTransactionFetcher.stubbedFirstVerifiedAutoRenewableTransaction = transaction
        self.offerings.stubbedPostOfferCompletionResult = .failure(
            .networkError(
                .errorResponse(
                    .init(code: .userIneligibleForPromoOffer,
                          originalCode: BackendErrorCode.userIneligibleForPromoOffer.rawValue),
                    .success
                )
            )
        )

        let product = try await self.fetchSk2Product()
        let storeProductDiscount = MockStoreProductDiscount(offerIdentifier: "offerid1",
                                                            currencyCode: product.priceFormatStyle.currencyCode,
                                                            price: 11.1,
                                                            localizedPriceString: "$11.10",
                                                            paymentMode: .payAsYouGo,
                                                            subscriptionPeriod: .init(value: 1, unit: .month),
                                                            numberOfPeriods: 2,
                                                            type: .promotional)

        do {
            _ = try await Async.call { completion in
                self.orchestrator.promotionalOffer(forProductDiscount: storeProductDiscount,
                                                   product: StoreProduct(sk2Product: product),
                                                   completion: completion)
            }

            fail("Expected error")
        } catch let purchasesError as PurchasesError {
            expect(purchasesError.error).to(matchError(ErrorCode.ineligibleError))
            expect(self.offerings.invokedPostOfferCount) == 1
            expect(self.offerings.invokedPostOfferParameters?.offerIdentifier) == storeProductDiscount.offerIdentifier
            expect(self.offerings.invokedPostOfferParameters?.data?.serialized()) == transaction.jwsRepresentation
        } catch {
            fail("Unexpected error: \(error)")
        }
    }

    // MARK: - TransactionListenerDelegate

    func testSK2TransactionListenerDelegate() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let transaction = MockStoreTransaction()

        var notificationCount = 0
        var job: AnyCancellable? = NotificationCenter.default.purchaseCompletedPublisher().sink { _ in
            notificationCount += 1
        }

        // retain job long enough for it to not get cleaned up by ARC allowing it to process the sink closure
        defer { job = nil }

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(transaction.finishInvoked) == true
        expect(self.backend.invokedPostReceiptData) == true
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.isRestore) == false
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .queue
        expect(self.customerInfoManager.invokedCacheCustomerInfo) == true
        expect(self.customerInfoManager.invokedCacheCustomerInfoParameters?.appUserID) == Self.mockUserID
        expect(self.customerInfoManager.invokedCacheCustomerInfoParameters?.info) === self.mockCustomerInfo
        expect(notificationCount) == 1
    }

    func testSK2TransactionListenerCachesCustomerInfoForUserThatPostedReceiptIfUserChanges() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Simulates `logIn` finishing while the receipt is being posted.
        let newUserID = "new_user_id"
        self.backend.onPostReceipt = { [currentUserProvider = self.currentUserProvider!] in
            currentUserProvider.mockAppUserID = newUserID
        }

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: MockStoreTransaction()
        )

        expect(self.backend.invokedPostReceiptDataParameters?.appUserID) == Self.mockUserID
        expect(self.customerInfoManager.invokedCacheCustomerInfo) == true
        expect(self.customerInfoManager.invokedCacheCustomerInfoParameters?.appUserID) == Self.mockUserID
        expect(self.currentUserProvider.currentAppUserID) == newUserID
    }

    func testSK2PurchaseLogsWarningIfNoErrorsReturnedAndTransactionExpirationDateIsInPast() async throws {
        let mockTransaction = try await self.simulateAnyPurchase()
        let expirationDate = try XCTUnwrap(mockTransaction.underlyingTransaction.expirationDate)
        let now = expirationDate.addingTimeInterval(60)
        self.mockDateProvider = MockDateProvider(stubbedNow: now)
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockTransaction = .init(mockTransaction.underlyingTransaction)
        let product = try await self.fetchSk2Product()

        self.logger.clearMessages()

        let (transaction, _, _) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        let returnedExpirationDate = try XCTUnwrap(transaction?.sk2Transaction?.expirationDate)

        self.logger.verifyMessageWasLogged(
            StoreKitStrings.sk2_purchase_did_not_error_but_expiration_date_is_in_past(
                expirationDate: returnedExpirationDate
            ),
            level: .warn
        )
    }

    func testSK2PurchaseDoesNotLogWarningIfNoErrorsReturnedAndTransactionExpirationDateIsInFuture() async throws {
        let mockTransaction = try await self.simulateAnyPurchase()
        let expirationDate = try XCTUnwrap(mockTransaction.underlyingTransaction.expirationDate)
        let now = expirationDate.addingTimeInterval(-60)
        self.mockDateProvider = MockDateProvider(stubbedNow: now)
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockTransaction = .init(mockTransaction.underlyingTransaction)
        let product = try await self.fetchSk2Product()

        self.logger.clearMessages()

        let (transaction, _, _) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        let returnedExpirationDate = try XCTUnwrap(transaction?.sk2Transaction?.expirationDate)

        self.logger.verifyMessageWasNotLogged(
            StoreKitStrings.sk2_purchase_did_not_error_but_expiration_date_is_in_past(
                expirationDate: returnedExpirationDate
            ),
            level: .warn
        )
    }

    func testSK2TransactionListenerDoesNotFinishTransactionIfPostingReceiptFails() async throws {
        self.setUpStoreKit2Listener()

        let expectedError: BackendError = .missingReceiptFile(nil)

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .failure(expectedError)

        let transaction = MockStoreTransaction()

        do {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: transaction
            )
            fail("Expected error")
        } catch {
            expect(error).to(matchError(expectedError))
        }

        expect(transaction.finishInvoked) == false
        expect(self.backend.invokedPostReceiptData) == true
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.isRestore) == false
    }

    func testStoppingTransactionUpdatesLetsInFlightReceiptFinish() async throws {
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        let gate = MockAsyncGate()
        let pendingPost = self.backend.deferredPostReceiptCompletionGate
        pendingPost.set(gate)
        defer { gate.open() }

        let result: StoreKit2TransactionListener.TransactionResult
        if #available(iOS 27.0, tvOS 27.0, macOS 27.0, watchOS 27.0, *) {
            // Avoid the simulator purchase dialog for this transaction fixture.
            result = .verified(try await self.testSession.buyProduct(identifier: Self.consumableProductId))
        } else {
            let product = try await self.fetchSk2Product(Self.consumableProductId)
            result = try await self.simulateAnyPurchase(product: product)
        }
        let transaction = try result.payloadValue
        self.mockTransactionFetcher.stubbedReceipt = .init(
            environment: .xcode,
            subscriptionStatusBySubscriptionGroupId: [:],
            transactions: [result.jwsRepresentation],
            bundleId: transaction.appBundleID,
            originalApplicationVersion: nil,
            originalPurchaseDate: nil
        )

        let updates = AsyncStream<StoreKit2TransactionListener.TransactionResult>.makeStream()
        let stopped: Atomic<Bool> = false
        updates.continuation.onTermination = { _ in stopped.set(true) }
        defer { updates.continuation.finish() }
        let listener = StoreKit2TransactionListener(delegate: self.orchestrator,
                                                    diagnosticsTracker: nil,
                                                    updates: updates.stream)
        await listener.listenForTransactions()
        updates.continuation.yield(result)
        try await asyncWait(description: "Receipt post did not start") { pendingPost.value == nil }

        listener.close()
        try await asyncWait(description: "Transaction stream did not stop") { stopped.value }
        try await self.verifyUnfinishedTransaction(withId: transaction.id)

        gate.open()
        try await self.waitUntilNoUnfinishedTransactions()
        XCTAssertEqual(self.backend.invokedPostReceiptDataCount, 1)
    }

    func testSK2TransactionListenerOnlyFinishesTransactionsAfterPostingReceipt() async throws {
        enum Operation {
            case receiptPost
            case finishTransaction
        }

        var operations: [Operation] = []

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.backend.onPostReceipt = { operations.append(.receiptPost) }

        let transaction = MockStoreTransaction()
        transaction.onFinishInvoked = { operations.append(.finishTransaction) }

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(operations) == [
            .receiptPost,
            .finishTransaction
        ]
    }

    func testSK2TransactionListenerDelegateWithObserverMode() async throws {
        self.setUpSystemInfo(finishTransactions: false)
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo

        let transaction = MockStoreTransaction()

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(transaction.finishInvoked) == false
        expect(self.backend.invokedPostReceiptData) == true
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.isRestore) == false
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .queue
    }

    func testSK2TransactionListenerDelegateDoesNotIncludePaywallAttributionForImpressions() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // No paywall data is cached (only cachePurchaseData caches paywall data)

        let transaction = MockStoreTransaction()

        // Call the delegate method directly (simulating a transaction from the SK2 updates listener)
        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        // Paywall attribution should NOT be included because only purchaseInitiated events cache paywall data
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall).to(beNil())
    }

    // MARK: - SK2 Transaction Listener Delegate with paywall/offering attribution

    func testSK2TransactionListenerDelegateIncludesPaywallAttributionInObserverMode() async throws {
        self.setUpSystemInfo(finishTransactions: false) // Observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event (this caches the paywall data)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Use a transaction with the matching product ID so the paywall is attributed
        let transaction = MockStoreTransaction(productIdentifier: Self.testProductId)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
    }

    func testSK2TransactionListenerDelegateIncludesOfferingContextInObserverMode() async throws {
        self.setUpSystemInfo(finishTransactions: false) // Observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let offeringContext = PresentedOfferingContext(offeringIdentifier: "test_offering")

        // Cache the offering context (as StoreView/PurchaseHandler would do)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: offeringContext,
            paywallEvent: nil,
            productIdentifier: Self.testProductId
        )

        let transaction = MockStoreTransaction(productIdentifier: Self.testProductId)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2TransactionListenerDelegateIncludesPaywallAttributionInNonObserverMode() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event (this caches the paywall data)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Use a transaction with the matching product ID so the paywall is attributed
        let transaction = MockStoreTransaction(productIdentifier: Self.testProductId)

        // In non-observer mode, the SK2 listener receives transactions from StoreView
        // and deferred purchases, which should also include paywall attribution.
        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
    }

    func testSK2TransactionListenerDelegateIncludesOfferingContextInNonObserverMode() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let offeringContext = PresentedOfferingContext(offeringIdentifier: "test_offering")

        // Cache the offering context (as StoreView's onInAppPurchaseStart would do)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: offeringContext,
            paywallEvent: nil,
            productIdentifier: Self.testProductId
        )

        let transaction = MockStoreTransaction(productIdentifier: Self.testProductId)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2PurchaseWithPackageThenCancelledThenPurchaseWithProductDoesNotIncludeOfferingContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()
        let package = Package(
            identifier: "package",
            packageType: .monthly,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // 1. Purchase with a package (context is passed directly, not cached), but user cancels
        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        let (_, _, cancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: package,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        expect(cancelled) == true

        // 2. Subsequent transaction for the same product via the listener (no package context)
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        // 3. No offering context should be in the POST since nothing was cached
        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext
        ).to(beNil())
    }

    func testSK2PurchaseWithPackageThenFailedThenPurchaseWithProductDoesNotIncludeOfferingContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()
        let package = Package(
            identifier: "package",
            packageType: .monthly,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // 1. Purchase with a package (context is passed directly, not cached), but the purchase fails
        self.testSession.failTransactionsEnabled = true

        do {
            _ = try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
            XCTFail("Expected error")
        } catch {
            // Expected
        }

        self.testSession.failTransactionsEnabled = false

        // 2. Subsequent transaction for the same product via the listener (no package context)
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        // 3. No offering context should be in the POST since nothing was cached
        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext
        ).to(beNil())
    }

    func testSK2CancelledPurchaseDoesNotClearExternallyCachedPresentedOfferingContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        let offeringContext = PresentedOfferingContext(offeringIdentifier: "test_offering")
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: offeringContext,
            paywallEvent: nil,
            productIdentifier: product.id
        )

        // Simulate user cancellation via the mock listener
        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        let (_, _, cancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        expect(cancelled) == true

        // The SK2 purchase path does not clear externally cached context.
        // A subsequent transaction via the listener should still pick it up.
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2FailedPurchaseDoesNotClearExternallyCachedPresentedOfferingContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        let offeringContext = PresentedOfferingContext(offeringIdentifier: "test_offering")
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: offeringContext,
            paywallEvent: nil,
            productIdentifier: product.id
        )

        // Make the purchase fail with a StoreKit error
        self.testSession.failTransactionsEnabled = true

        do {
            _ = try await self.orchestrator.purchase(
                sk2Product: product,
                package: nil,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
            XCTFail("Expected error")
        } catch {
            // Expected
        }

        self.testSession.failTransactionsEnabled = false

        // The SK2 purchase path does not clear externally cached context.
        // A subsequent transaction via the listener should still pick it up.
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2CancelledPurchaseDoesNotClearExternallyCachedContextWithCustomEntitlementComputation() async throws {
        self.setUpSystemInfo(finishTransactions: true, customEntitlementComputation: true)
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        let offeringContext = PresentedOfferingContext(offeringIdentifier: "test_offering")
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: offeringContext,
            paywallEvent: nil,
            productIdentifier: product.id
        )

        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        do {
            _ = try await self.orchestrator.purchase(
                sk2Product: product,
                package: nil,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
            XCTFail("Expected error")
        } catch {
            expect(error).to(matchError(ErrorCode.purchaseCancelledError))
        }

        // The SK2 purchase path does not clear externally cached context.
        // A subsequent transaction via the listener should still pick it up.
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2FailedPurchaseForProductADoesNotAffectProductBContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        // Cache context for product A (the real product)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "offering_a"),
            paywallEvent: nil,
            productIdentifier: product.id
        )

        // Cache context for product B (a different product)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "offering_b"),
            paywallEvent: nil,
            productIdentifier: "different_product"
        )

        // Product A's purchase is cancelled
        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        _ = try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )

        // Product B's context should still be intact
        let transactionB = MockStoreTransaction(productIdentifier: "different_product")

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transactionB
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "offering_b"
    }

    func testSK2ExternallyCachedContextIsNotClearedOnFailure() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()

        // Simulate a hybrid SDK caching the context via the @_spi(Internal) API
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "hybrid_offering"),
            paywallEvent: nil,
            productIdentifier: product.id
        )

        // The purchase fails
        self.testSession.failTransactionsEnabled = true

        do {
            _ = try await self.orchestrator.purchase(
                sk2Product: product,
                package: nil,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
            XCTFail("Expected error")
        } catch {
            // Expected
        }

        self.testSession.failTransactionsEnabled = false

        // The SK2 purchase path does not clear externally cached context.
        // A subsequent transaction via the listener should still pick it up.
        let transaction = MockStoreTransaction(productIdentifier: product.id)

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "hybrid_offering"
    }

    func testSK2PurchasePackageCancelThenPurchasePackageAgainIncludesOfferingContext() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let product = try await self.fetchSk2Product()
        let package = Package(
            identifier: "package",
            packageType: .monthly,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // First attempt: purchase with package, user cancels
        self.mockStoreKit2TransactionListener?.mockResult = .init(.userCancelled)

        let (_, _, cancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: package,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        expect(cancelled) == true

        // Second attempt: purchase the same package again, succeeds
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let (transaction, _, _) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: package,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil
        )
        expect(transaction).toNot(beNil())

        expect(self.backend.invokedPostReceiptData) == true
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "offering"
    }

    func testSK2TransactionListenerDelegateDoesNotIncludeAttributionForRenewals() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event and cache an offering context
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Use a transaction with reason .renewal (iOS 17+ provides this)
        let transaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .renewal
        )

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        // Renewal transactions should NOT include paywall or offering attribution
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall).to(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext).to(beNil())
    }

    func testRenewalDoesNotConsumeCachedAttributionData() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event and cache an offering context
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // A renewal arrives first — should NOT consume the cached data
        let renewalTransaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .renewal
        )
        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: renewalTransaction
        )

        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall).to(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext).to(beNil())

        // Now the actual purchase arrives — the cached data should still be available
        let purchaseTransaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .purchase
        )
        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: purchaseTransaction
        )

        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testQueueTransactionWaitsForInFlightPurchaseReceiptPostForSameProduct() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // Defer the purchase-initiated receipt post so it stays in flight while we trigger the queue post.
        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        // Wait until the purchase post has reached the backend (the in-flight purchase task is
        // registered synchronously when `purchase()` is called, and is now blocked on this post).
        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))
        expect(self.backend.invokedPostReceiptDataParametersList.first?.postReceiptSource.initiationSource) == .purchase

        // A queue transaction for the same product arrives while the purchase post is still in flight.
        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: .purchase)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        // The queue post must not happen until the purchase post finishes.
        await expect(self.backend.invokedPostReceiptDataCount).toNever(equal(2), until: .milliseconds(300))

        // Releasing the purchase post lets the purchase finish, which unblocks the queue post.
        gate.open()

        _ = try await purchaseTask.value
        try await queueTask.value

        let sources = self.backend.invokedPostReceiptDataParametersList.map {
            $0.postReceiptSource.initiationSource
        }
        expect(sources) == [.purchase, .queue]

        // The whole point of the ordering: the post that reaches the backend first is the attributed one.
        expect(
            self.backend.invokedPostReceiptDataParametersList.first?
                .transactionData.presentedOfferingContext?.offeringIdentifier
        ) == "offering"
    }

    func testQueueTransactionDoesNotWaitForInFlightPurchaseOfDifferentProduct() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // Keep the purchase-initiated receipt post in flight for the whole test.
        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        // A queue transaction for a different product isn't held back by the in-flight purchase.
        let queueTransaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .purchase
        )
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        // It posts while the purchase post is still gated.
        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(2))
        try await queueTask.value

        expect(
            self.backend.invokedPostReceiptDataParametersList.last?.postReceiptSource.initiationSource
        ) == .queue

        gate.open()
        _ = try await purchaseTask.value
    }

    func testQueueRenewalDoesNotWaitForInFlightPurchaseOfSameProduct() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        // Keep the purchase-initiated receipt post in flight for the whole test.
        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        // A renewal is never attributed, so there is nothing to order it behind.
        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: .renewal)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        // It posts while the purchase post is still gated.
        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(2))
        try await queueTask.value

        expect(
            self.backend.invokedPostReceiptDataParametersList.last?.postReceiptSource.initiationSource
        ) == .queue

        gate.open()
        _ = try await purchaseTask.value
    }

    func testQueueTransactionWithUnknownReasonWaitsForInFlightPurchaseOfSameProduct() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        // A `nil` reason (i.e. iOS < 17) can still be a purchase, so it keeps waiting.
        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: nil)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toNever(equal(2), until: .milliseconds(300))

        gate.open()

        _ = try await purchaseTask.value
        try await queueTask.value

        let sources = self.backend.invokedPostReceiptDataParametersList.map {
            $0.postReceiptSource.initiationSource
        }
        expect(sources) == [.purchase, .queue]
    }

    func testQueueTransactionPostsAfterInFlightPurchaseFails() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        // The purchase-initiated post fails. The queue-initiated one that follows succeeds.
        let stubbedError: BackendError = .networkError(
            .errorResponse(.init(code: .invalidAPIKey,
                                 originalCode: BackendErrorCode.invalidAPIKey.rawValue,
                                 message: nil),
                           400)
        )
        self.backend.stubbedPostReceiptResult = .failure(stubbedError)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: .purchase)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        gate.open()

        // A failed purchase must not prevent the queue transaction from being posted.
        let purchaseResult = await purchaseTask.result
        expect { try purchaseResult.get() }.to(throwError())
        try await queueTask.value

        let sources = self.backend.invokedPostReceiptDataParametersList.map {
            $0.postReceiptSource.initiationSource
        }
        expect(sources) == [.purchase, .queue]
    }

    func testQueueTransactionPostsWithoutWaitingWhenNoPurchaseIsInFlight() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        let queueTransaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .purchase
        )
        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: queueTransaction
        )

        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(
            self.backend.invokedPostReceiptDataParametersList.first?.postReceiptSource.initiationSource
        ) == .queue
    }

    func testCancellingCallerStillPostsPurchaseReceiptBeforeQueueTransaction() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        let gate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(gate)

        let purchaseTask = Task {
            try await self.orchestrator.purchase(
                sk2Product: product,
                package: package,
                promotionalOffer: nil,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: .purchase)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        // Cancelling the caller must not abort the receipt post, nor release the queue transaction early.
        purchaseTask.cancel()
        await expect(self.backend.invokedPostReceiptDataCount).toNever(equal(2), until: .milliseconds(300))

        gate.open()

        _ = await purchaseTask.result
        try await queueTask.value

        let sources = self.backend.invokedPostReceiptDataParametersList.map {
            $0.postReceiptSource.initiationSource
        }
        expect(sources) == [.purchase, .queue]
        expect(
            self.backend.invokedPostReceiptDataParametersList.first?
                .transactionData.presentedOfferingContext?.offeringIdentifier
        ) == "offering"
    }

    func testQueueTransactionWaitsForNewestPurchaseWhenAnEarlierOneForSameProductFinishes() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCustomerInfoResult = .success(self.mockCustomerInfo)
        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.mockStoreKit2TransactionListener?.mockResult = .init(nil)

        let product = try await self.fetchSk2Product(Self.consumableProductId)
        let package = Package(
            identifier: "package",
            packageType: .custom,
            storeProduct: StoreProduct(sk2Product: product),
            offeringIdentifier: "offering",
            webCheckoutUrl: nil
        )

        func startPurchase() -> Task<PurchaseResultData, Error> {
            return Task {
                try await self.orchestrator.purchase(
                    sk2Product: product,
                    package: package,
                    promotionalOffer: nil,
                    winBackOffer: nil,
                    introductoryOfferEligibilityJWS: nil,
                    billingPlanType: nil,
                    promotionalOfferOptions: nil
                )
            }
        }

        let firstGate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(firstGate)
        let firstPurchase = startPurchase()
        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(1))

        // A second purchase of the same product overwrites the first one in the in-flight registry.
        let secondGate = MockAsyncGate()
        self.backend.deferredPostReceiptCompletionGate.set(secondGate)
        let secondPurchase = startPurchase()
        await expect(self.backend.invokedPostReceiptDataCount).toEventually(equal(2))

        // The first purchase finishing must not deregister the second one.
        firstGate.open()
        _ = try await firstPurchase.value

        let queueTransaction = MockStoreTransaction(productIdentifier: product.id, reason: .purchase)
        let queueTask = Task {
            try await self.orchestrator.storeKit2TransactionListener(
                self.mockStoreKit2TransactionListener!,
                updatedTransaction: queueTransaction
            )
        }

        await expect(self.backend.invokedPostReceiptDataCount).toNever(equal(3), until: .milliseconds(300))

        secondGate.open()
        _ = try await secondPurchase.value
        try await queueTask.value

        let sources = self.backend.invokedPostReceiptDataParametersList.map {
            $0.postReceiptSource.initiationSource
        }
        expect(sources) == [.purchase, .purchase, .queue]
    }

    func testSK2TransactionListenerDoesNotAttributeCachedDataWhenPurchaseDateIsBeforeCacheDate() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Create a transaction with a purchase date in the past (before the cache date)
        let pastDate = Date(timeIntervalSince1970: 1000)
        let transaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            purchaseDate: pastDate
        )

        // Cache both offering context and paywall event AFTER the transaction's purchase date
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        // Neither offering context nor paywall should be attributed because the
        // transaction's purchase date is before the cache date
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext).to(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall).to(beNil())
    }

    func testSK2TransactionListenerDelegateIncludesAttributionForPurchaseReason() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event and cache an offering context
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Use a transaction with reason .purchase (iOS 17+ provides this)
        let transaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: .purchase
        )

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        // Purchase transactions SHOULD include paywall and offering attribution
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    func testSK2TransactionListenerDelegateIncludesAttributionWhenReasonIsNil() async throws {
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event and cache an offering context
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: PresentedOfferingContext(offeringIdentifier: "test_offering"),
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Use a transaction with nil reason (SK1 or SK2 on iOS < 17)
        let transaction = MockStoreTransaction(
            productIdentifier: Self.testProductId,
            reason: nil
        )

        try await self.orchestrator.storeKit2TransactionListener(
            self.mockStoreKit2TransactionListener!,
            updatedTransaction: transaction
        )

        expect(self.backend.invokedPostReceiptData) == true
        // When reason is nil, we should still attempt attribution
        // (the product-ID and date matching will prevent false positives)
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData
                .presentedOfferingContext?.offeringIdentifier
        ) == "test_offering"
    }

    // MARK: - recordPurchase (handleRecordPurchase)

    func testHandleRecordPurchaseIncludesPaywallAttribution() async throws {
        self.setUpSystemInfo(finishTransactions: false) // Observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Track a purchaseInitiated event (only purchaseInitiated caches paywall data)
        self.orchestrator.cachePurchaseData(
            presentedOfferingContext: nil,
            paywallEvent: .purchaseInitiated(
                Self.paywallEventCreationData,
                Self.paywallEventWithPurchaseInfo
            ),
            productIdentifier: Self.testProductId
        )

        // Perform an actual purchase to get the Product.PurchaseResult
        let product = try await self.fetchSk2Product()
        let purchaseResult = try await product.purchase()

        // Verify we got a valid transaction
        guard case let .success(verificationResult) = purchaseResult,
              case let .verified(sk2Transaction) = verificationResult else {
            fail("Expected verified transaction")
            return
        }

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(sk2Transaction)
        mockListener.mockJWSToken = verificationResult.jwsRepresentation

        let transaction = try await self.orchestrator.handleRecordPurchase(purchaseResult)

        expect(transaction).toNot(beNil())
        expect(self.backend.invokedPostReceiptData) == true
        // Paywall attribution SHOULD be included for recordPurchase
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.creationData
        ) == Self.paywallEventCreationData
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall?.data
        ) == Self.paywallEventWithPurchaseInfo
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .queue
    }

    func testHandleRecordPurchaseWithoutPaywall() async throws {
        self.setUpSystemInfo(finishTransactions: false) // Observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)

        // Don't track any paywall

        // Perform an actual purchase to get the Product.PurchaseResult
        let product = try await self.fetchSk2Product()
        let purchaseResult = try await product.purchase()

        guard case let .success(verificationResult) = purchaseResult,
              case let .verified(sk2Transaction) = verificationResult else {
            fail("Expected verified transaction")
            return
        }

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockTransaction = .init(sk2Transaction)
        mockListener.mockJWSToken = verificationResult.jwsRepresentation

        let transaction = try await self.orchestrator.handleRecordPurchase(purchaseResult)

        expect(transaction).toNot(beNil())
        expect(self.backend.invokedPostReceiptData) == true
        // No paywall was tracked, so presentedPaywall should be nil
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedPaywall).to(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .queue
    }

    func testHandleRecordPurchaseUserCancelledReturnsNil() async throws {
        self.setUpSystemInfo(finishTransactions: false) // Observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        self.customerInfoManager.stubbedCachedCustomerInfoResult = self.mockCustomerInfo

        let mockListener = try XCTUnwrap(
            self.orchestrator.storeKit2TransactionListener as? MockStoreKit2TransactionListener
        )
        mockListener.mockCancelled = true

        // Create a .userCancelled result
        let purchaseResult = StoreKit.Product.PurchaseResult.userCancelled

        let transaction = try await self.orchestrator.handleRecordPurchase(purchaseResult)

        expect(transaction).to(beNil())
        // Backend should not be called for cancelled purchases
        expect(self.backend.invokedPostReceiptData) == false
    }

    func testHandleRecordPurchaseThrowsErrorWhenNotInObserverMode() async throws {
        self.setUpSystemInfo(finishTransactions: true) // NOT observer mode
        self.setUpOrchestrator()
        self.setUpStoreKit2Listener()

        do {
            _ = try await self.orchestrator.handleRecordPurchase(.userCancelled)
            fail("Expected error to be thrown")
        } catch {
            expect(error).to(matchError(ErrorCode.configurationError))
        }
    }

    func testSK2ListensForSK2Transactions() throws {
        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchasesDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)

        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchasesDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser)

        expect(transactionListener.invokedDelegateSetter).toEventually(beTrue())
        expect(transactionListener.invokedListenForTransactions) == true
        expect(transactionListener.invokedListenForTransactionsCount) == 1
    }

    func testSK2DoesNotListenForSK2TransactionsInSimulatedStore() throws {
        self.systemInfo.stubbedApiKeyValidationResult = .simulatedStore

        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchasesDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)

        self.setUpOrchestrator(
            storeKit2TransactionListener: transactionListener,
            storeKit2StorefrontListener: StoreKit2StorefrontListener(delegate: nil, userDefaults: nil),
            storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchasesDetector,
            storeKit2ProductPurchaser: storeKit2ProductPurchaser
        )

        // In Simulated Store mode the delegate is never set and the listener never starts
        // observing StoreKit transactions.
        expect(transactionListener.invokedDelegateSetter) == false
        expect(transactionListener.invokedListenForTransactions) == false
        expect(transactionListener.invokedListenForTransactionsCount) == 0
    }

    // MARK: - Sync Purchases

    func verifySyncPurchases(transaction: StoreTransaction) async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: false,
                                                                     initiationSource: .purchase)

        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .jws(transaction.jwsRepresentation!)
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.unsyncedAttributes).toNot(beNil())
        expect(self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext).to(beNil())
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesPostsReceipt() async throws {
        let transaction = try await createTransaction(finished: true)
        try await verifySyncPurchases(transaction: transaction)
    }

    func testSyncPurchasesPostsReceiptWithNonConsumableTransaction() async throws {
        let transaction = try await createTransaction(productID: Self.nonConsumableProductId, finished: true)
        try await verifySyncPurchases(transaction: transaction)
    }

    func testSyncPurchasesPostsReceiptWithConsumableTransaction() async throws {
        let transaction = try await createTransaction(productID: Self.consumableProductId, finished: true)
        try await verifySyncPurchases(transaction: transaction)
    }

    func testSyncPurchasesPostsReceiptWithNonRenewableTransaction() async throws {
        let transaction = try await createTransaction(productID: Self.nonRenewableProductId, finished: true)
        try await verifySyncPurchases(transaction: transaction)
    }

    func testSyncPurchasesSK2PostsReceiptInXcodeEnvironment() async throws {
        let transaction = try await createTransaction(finished: true, environment: .xcode)
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction
        let receipt = StoreKit2Receipt(
            environment: .xcode,
            subscriptionStatusBySubscriptionGroupId: [
                "123_subscription_group_id": [
                    .init(state: .subscribed,
                          renewalInfoJWSToken: "123_renewal_info_jws_token",
                          transactionJWSToken: "123_transaction_jws_token")
                ]
            ],
            transactions: ["123_transaction_jws_token"],
            bundleId: "123_bundle_id",
            originalApplicationVersion: "123_original_application_version",
            originalPurchaseDate: Date(timeIntervalSince1970: 123))
        self.mockTransactionFetcher.stubbedReceipt = receipt
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: false,
                                                                     initiationSource: .purchase)

        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .sk2receipt(receipt)
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesSK2UsesStoredLocalTransactionMetadata() async throws {
        for productID in ["stored_product_from_purchase", "stored_product_from_purchase:monthly"] {
            self.backend.invokedPostReceiptData = false
            self.backend.invokedPostReceiptDataCount = 0
            self.backend.invokedPostReceiptDataParameters = nil
            self.backend.invokedPostReceiptDataParametersList = []

            let transaction = try await createTransaction(finished: true)
            self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction

            // Store metadata for this transaction
            let storedProductData = ProductRequestData(
                productIdentifier: productID,
                paymentMode: nil,
                currencyCode: "EUR",
                storeCountry: "DE",
                price: 19.99,
                normalDuration: nil,
                introDuration: nil,
                introDurationType: nil,
                introPrice: nil,
                subscriptionGroup: nil,
                discounts: nil
            )
            let storedTransactionData = PurchasedTransactionData(
                presentedOfferingContext: .init(
                    offeringIdentifier: "stored_offering",
                    placementIdentifier: "stored_placement",
                    targetingContext: nil
                )
            )
            let storedMetadata = LocalTransactionMetadata(
                transactionId: transaction.transactionIdentifier,
                productData: storedProductData,
                transactionData: storedTransactionData,
                encodedAppleReceipt: .receipt("test_receipt".asData),
                originalPurchasesAreCompletedBy: .myApp,
                sdkOriginated: true
            )

            self.mockLocalTransactionMetadataStore.storeMetadata(
                storedMetadata,
                forTransactionId: transaction.transactionIdentifier
            )

            self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

            let customerInfo = try await self.orchestrator.syncPurchases(
                receiptRefreshPolicy: .always,
                isRestore: false,
                initiationSource: .queue
            )

            expect(self.backend.invokedPostReceiptData).to(beTrue())
            expect(self.backend.invokedPostReceiptDataCount) == 1

            // Verify that stored metadata was used
            expect(
                self.backend.invokedPostReceiptDataParameters?.productData?.productIdentifier
            ) == productID
            expect(self.backend.invokedPostReceiptDataParameters?.productData?.currencyCode) == "EUR"
            expect(self.backend.invokedPostReceiptDataParameters?.productData?.price) == 19.99
            expect(
                self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext?
                    .offeringIdentifier
            ) == "stored_offering"
            expect(self.backend.invokedPostReceiptDataParameters?.originalPurchaseCompletedBy) == .myApp
            expect(self.backend.invokedPostReceiptDataParameters?.sdkOriginated) == true

            // Verify metadata was cleared after successful post
            expect(self.mockLocalTransactionMetadataStore.invokedRemoveMetadata.value) == true
            expect(
                self.mockLocalTransactionMetadataStore.invokedRemoveMetadataTransactionId.value
            ) == transaction.transactionIdentifier

            expect(customerInfo) == mockCustomerInfo
        }
    }

    func testSyncPurchasesDoesntPostReceiptAndReturnsCustomerInfoIfNoTransactionsAndOriginalPurchaseDatePresent()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = mockCustomerInfo

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: true,
                                                                     initiationSource: .restore)

        expect(self.backend.invokedPostReceiptData).to(beFalse())

        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesPostsReceiptIfNoTransactionsAndEmptyOriginalPurchaseDate() async throws {
        let appTransactionJWS = "some_jws"

        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = appTransactionJWS
        self.customerInfoManager.stubbedCachedCustomerInfoResult = CustomerInfo.missingOriginalPurchaseDate
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: true,
                                                                     initiationSource: .restore)

        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1

        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.appTransaction) == appTransactionJWS
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .empty // No fetch_token
        expect(
            self.backend.invokedPostReceiptDataParameters?.appUserID
        ) == Self.mockUserID

        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesPostsReceiptIfNoTransactionsAndEmptyOriginalApplicationVersionSK2() async throws {
        let appTransactionJWS = "some_jws"

        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = appTransactionJWS
        self.customerInfoManager.stubbedCachedCustomerInfoResult = CustomerInfo.missingOriginalApplicationVersion
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: true,
                                                                     initiationSource: .restore)

        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1

        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.appTransaction) == appTransactionJWS
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .empty // No fetch_token
        expect(
            self.backend.invokedPostReceiptDataParameters?.appUserID
        ) == Self.mockUserID

        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesPostsReceiptIfNoTransactionsAndNoCachedCustomerInfo() async throws {
        let appTransactionJWS = "some_jws"

        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = appTransactionJWS
        self.customerInfoManager.stubbedCachedCustomerInfoResult = nil
        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                     isRestore: true,
                                                                     initiationSource: .restore)

        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1

        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptDataParameters?.appTransaction) == appTransactionJWS
        expect(self.backend.invokedPostReceiptDataParameters?.data) == .empty // No fetch_token
        expect(
            self.backend.invokedPostReceiptDataParameters?.appUserID
        ) == Self.mockUserID

        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesDoesntPostReceiptIfNoTransactionsAndNoAppTransactionAndCachedCustomerInfoPresent()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = mockCustomerInfo

        let customerInfo = try await self.orchestrator.syncPurchases(
            receiptRefreshPolicy: .always,
            isRestore: true,
            initiationSource: .restore
        )

        expect(self.backend.invokedPostReceiptData).to(beFalse())
        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(self.customerInfoManager.invokedCustomerInfoCount).to(equal(0))

        expect(customerInfo) == mockCustomerInfo
    }

    func testSyncPurchasesDoesntPostReceiptIfNoTransactionsNoAppTransactionAndNoCustomerInfoOriginalApplicationVersion()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = CustomerInfo.missingOriginalApplicationVersion

        let customerInfo = try await self.orchestrator.syncPurchases(
            receiptRefreshPolicy: .always,
            isRestore: true,
            initiationSource: .restore
        )

        expect(self.backend.invokedPostReceiptData).to(beFalse())
        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(self.customerInfoManager.invokedCustomerInfoCount).to(equal(0))

        expect(customerInfo) == CustomerInfo.missingOriginalApplicationVersion
    }

    func testSyncPurchasesDoesntPostReceiptIfNoTransactionsNoAppTransactionAndNoCustomerInfoOriginalPurchaseDate()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = CustomerInfo.missingOriginalPurchaseDate

        let customerInfo = try await self.orchestrator.syncPurchases(
            receiptRefreshPolicy: .always,
            isRestore: true,
            initiationSource: .restore
        )

        expect(self.backend.invokedPostReceiptData).to(beFalse())
        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(self.customerInfoManager.invokedCustomerInfo).to(beFalse())
        expect(self.customerInfoManager.invokedCustomerInfoCount).to(equal(0))

        expect(customerInfo) == CustomerInfo.missingOriginalPurchaseDate
    }

    func testSyncPurchasesFetchesCustomerInfoFromNetworkWhenMissingTransactionAndAppTransactionAndCachedCustomerInfo()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = nil
        self.customerInfoManager.stubbedCustomerInfoResult = .success(CustomerInfo.emptyInfo)

        let customerInfo = try await self.orchestrator.syncPurchases(
            receiptRefreshPolicy: .always,
            isRestore: true,
            initiationSource: .restore
        )

        expect(self.backend.invokedPostReceiptData).to(beFalse())
        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(self.customerInfoManager.invokedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCustomerInfoCount).to(equal(1))
        expect(self.customerInfoManager.invokedCustomerInfoParameters?.fetchPolicy).to(equal(.fetchCurrent))

        expect(customerInfo) == CustomerInfo.emptyInfo
    }

    func testSyncPurchasesThrowsIfFetchingCustomerInfoErrorsWhenMissingTransactionAndAppTransactionAndCustomerInfo()
    async throws {
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = nil
        self.customerInfoManager.stubbedCachedCustomerInfoResult = nil
        self.mockTransactionFetcher.stubbedAppTransactionJWS = nil
        self.customerInfoManager.stubbedCustomerInfoResult = .failure(
            .networkError(NetworkError.networkError(NSError(domain: "test", code: -1)))
        )

        do {
            _ = try await self.orchestrator.syncPurchases(
                receiptRefreshPolicy: .always,
                isRestore: true,
                initiationSource: .restore
            )
            fail("The network error should have been propagated by syncPurchases")
        } catch {
            guard let purchasesError = error as? PurchasesError else {
                fail("Error is not a PurchasesError")
                return
            }
            expect(purchasesError.errorCode).to(equal(ErrorCode.networkError.rawValue))
        }

        expect(self.backend.invokedPostReceiptData).to(beFalse())
        expect(self.customerInfoManager.invokedCachedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCachedCustomerInfoCount) == 1
        expect(self.customerInfoManager.invokedCustomerInfo).to(beTrue())
        expect(self.customerInfoManager.invokedCustomerInfoCount).to(equal(1))
        expect(self.customerInfoManager.invokedCustomerInfoParameters?.fetchPolicy).to(equal(.fetchCurrent))
    }

    func testSyncPurchasesCallsSuccessDelegateMethod() async throws {
        let transaction = try await createTransaction(finished: true)
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction

        self.backend.stubbedPostReceiptResult = .success(mockCustomerInfo)

        let receivedCustomerInfo = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                                             isRestore: false,
                                                                             initiationSource: .purchase)

        expect(receivedCustomerInfo) === mockCustomerInfo
    }

    func testSyncPurchasesPassesErrorOnFailure() async throws {
        let transaction = try await self.createTransaction(finished: true)
        self.mockTransactionFetcher.stubbedFirstVerifiedTransaction = transaction

        let expectedError: BackendError = .missingAppUserID()

        self.backend.stubbedPostReceiptResult = .failure(expectedError)

        do {
            _ = try await self.orchestrator.syncPurchases(receiptRefreshPolicy: .always,
                                                          isRestore: false,
                                                          initiationSource: .purchase)
            fail("Expected error")
        } catch {
            expect(error).to(matchError(expectedError.asPurchasesError))
        }
    }

    // MARK: - Purchase tracks

    func testPurchaseSK2TracksCorrectly() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()

        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                               diagnosticsSynchronizer: diagnosticsSynchronizer,
                               diagnosticsTracker: diagnosticsTracker)

        backend.stubbedPostReceiptResult = .success(mockCustomerInfo)
        systemInfo.stubbedStorefront = MockStorefront(countryCode: "USA")
        let mockTransaction = try await self.simulateAnyPurchase()
        mockStoreKit2TransactionListener?.mockTransaction = .init(mockTransaction.underlyingTransaction)

        let product = try await self.fetchSk2Product()
        let (transaction, _, _) = try await orchestrator.purchase(sk2Product: product,
                                                                  package: nil,
                                                                  promotionalOffer: nil,
                                                                  winBackOffer: nil,
                                                                  introductoryOfferEligibilityJWS: nil,
                                                                  billingPlanType: nil,
                                                                  promotionalOfferOptions: nil)

        expect(transaction).toNot(beNil())
        try await asyncWait(
            description: "Diagnostics tracker should have been called",
            timeout: .seconds(4),
            pollInterval: .milliseconds(100)
        ) { [diagnosticsTracker = diagnosticsTracker] in
            diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
        }

        let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
        expect(params.wasSuccessful).to(beTrue())
        expect(params.storeKitVersion) == .storeKit2
        expect(params.errorMessage).to(beNil())
        expect(params.errorCode).to(beNil())
        expect(params.storeKitErrorDescription).to(beNil())
        expect(params.productId) == Self.productID
        expect(params.promotionalOfferId).to(beNil())
        expect(params.winBackOfferApplied) == false
        expect(params.purchaseResult) == .verified
        expect(params.purchaseRetryReason).to(beNil())
        expect(params.storefront) == "USA"

        expect(self.mockDateProvider.invokedNowCount) == 3
        expect(params.responseTime) == Self.eventTimestamp2.timeIntervalSince(Self.eventTimestamp1)
    }

    #if compiler(>=6.4) && !os(watchOS)
    func testPresentationContextFallbackFailureIncludesPurchaseRetryReason() async throws {
        guard #available(iOS 27.0, macOS 27.0, macCatalyst 27.0, tvOS 27.0, visionOS 27.0, *) else {
            throw XCTSkip("Requires StoreKitError.invalidPresentationContext")
        }

        let productPurchaser = MockStoreKit2ProductPurchaser()
        productPurchaser.purchaseWithPresentationContextError = StoreKitError.invalidPresentationContext
        productPurchaser.stubbedPurchaseResult = .init(.failure(StoreKitError.unknown))
        let diagnosticsTracker = MockDiagnosticsTracker()
        self.setUpPresentationContextFallbackOrchestrator(productPurchaser, diagnosticsTracker)

        let product = try await self.fetchSk2Product()
        let presentationContext = try await self.makePresentationContext(allowsDefaultPresentationFallback: true)

        do {
            _ = try await self.purchase(product, presentationContext: presentationContext)
            XCTFail("Expected error")
        } catch {
            try await asyncWait(
                description: "Diagnostics tracker should have been called",
                timeout: .seconds(4),
                pollInterval: .milliseconds(100)
            ) {
                diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
            }

            let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
            expect(params.purchaseRetryReason) == .presentationContextFallback
            expect(diagnosticsTracker.trackedPurchaseRequestParams.value.count) == 1
            expect(productPurchaser.invokedPurchaseCount) == 2
            expect(productPurchaser.receivedPresentationContexts.count) == 2
            expect(productPurchaser.receivedPresentationContexts[0]).toNot(beNil())
            expect(productPurchaser.receivedPresentationContexts[1]).to(beNil())
            self.logger.verifyMessageWasLogged(
                StoreKitStrings.sk2_invalid_presentation_context_retrying_without_context,
                level: .warn
            )
        }
    }

    func testPresentationContextFallbackSuccessIncludesPurchaseRetryReason() async throws {
        guard #available(iOS 27.0, macOS 27.0, macCatalyst 27.0, tvOS 27.0, visionOS 27.0, *) else {
            throw XCTSkip("Requires StoreKitError.invalidPresentationContext")
        }

        let productPurchaser = MockStoreKit2ProductPurchaser()
        productPurchaser.purchaseWithPresentationContextError = StoreKitError.invalidPresentationContext
        let diagnosticsTracker = MockDiagnosticsTracker()
        let transactionListener = self.setUpPresentationContextFallbackOrchestrator(
            productPurchaser,
            diagnosticsTracker
        )

        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        let mockTransaction = try await self.simulateAnyPurchase()
        let underlyingTransaction = mockTransaction.underlyingTransaction
        transactionListener.mockTransaction = .init(underlyingTransaction)
        productPurchaser.stubbedPurchaseResult = .init(.success(.success(.verified(underlyingTransaction))))

        let product = try await self.fetchSk2Product()
        let presentationContext = try await self.makePresentationContext(allowsDefaultPresentationFallback: true)
        let result = try await self.purchase(product, presentationContext: presentationContext)

        expect(result.transaction).toNot(beNil())
        try await asyncWait(
            description: "Diagnostics tracker should have been called",
            timeout: .seconds(4),
            pollInterval: .milliseconds(100)
        ) {
            diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
        }

        let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
        expect(params.wasSuccessful) == true
        expect(params.purchaseResult) == .verified
        expect(params.purchaseRetryReason) == .presentationContextFallback
        expect(productPurchaser.invokedPurchaseCount) == 2
        expect(productPurchaser.receivedPresentationContexts.count) == 2
        expect(productPurchaser.receivedPresentationContexts[0]).toNot(beNil())
        expect(productPurchaser.receivedPresentationContexts[1]).to(beNil())
    }

    func testExplicitPresentationContextDoesNotRetryInvalidPresentationContext() async throws {
        guard #available(iOS 27.0, macOS 27.0, macCatalyst 27.0, tvOS 27.0, visionOS 27.0, *) else {
            throw XCTSkip("Requires StoreKitError.invalidPresentationContext")
        }

        let productPurchaser = MockStoreKit2ProductPurchaser()
        productPurchaser.purchaseWithPresentationContextError = StoreKitError.invalidPresentationContext
        let diagnosticsTracker = MockDiagnosticsTracker()
        self.setUpPresentationContextFallbackOrchestrator(productPurchaser, diagnosticsTracker)

        let product = try await self.fetchSk2Product()
        let presentationContext = try await self.makePresentationContext(allowsDefaultPresentationFallback: false)

        do {
            _ = try await self.purchase(product, presentationContext: presentationContext)
            XCTFail("Expected error")
        } catch {
            try await asyncWait(
                description: "Diagnostics tracker should have been called",
                timeout: .seconds(4),
                pollInterval: .milliseconds(100)
            ) {
                diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
            }

            let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
            expect(params.purchaseRetryReason).to(beNil())
            expect(productPurchaser.invokedPurchaseCount) == 1
            expect(productPurchaser.receivedPresentationContexts.count) == 1
            expect(productPurchaser.receivedPresentationContexts[0]).toNot(beNil())
            self.logger.verifyMessageWasNotLogged(
                StoreKitStrings.sk2_invalid_presentation_context_retrying_without_context,
                level: .warn
            )
        }
    }

    private func setUpPresentationContextFallbackOrchestrator(
        _ productPurchaser: MockStoreKit2ProductPurchaser,
        _ diagnosticsTracker: MockDiagnosticsTracker
    ) -> MockStoreKit2TransactionListener {
        let transactionListener = MockStoreKit2TransactionListener()
        self.setUpOrchestrator(
            storeKit2TransactionListener: transactionListener,
            storeKit2StorefrontListener: StoreKit2StorefrontListener(delegate: nil, userDefaults: nil),
            storeKit2ObserverModePurchaseDetector: MockStoreKit2ObserverModePurchaseDetector(),
            storeKit2ProductPurchaser: productPurchaser,
            diagnosticsTracker: diagnosticsTracker
        )
        return transactionListener
    }

    private func makePresentationContext(
        allowsDefaultPresentationFallback: Bool
    ) async throws -> PresentationContext {
        #if canImport(UIKit)
        let mockScene = await UIScene.mock()
        let scene = try XCTUnwrap(mockScene)
        return PresentationContext(
            scene: scene,
            allowsDefaultPresentationFallback: allowsDefaultPresentationFallback
        )
        #elseif canImport(AppKit)
        let mockWindow = await NSWindow.mock()
        let window = try XCTUnwrap(mockWindow)
        return PresentationContext(
            window: window,
            allowsDefaultPresentationFallback: allowsDefaultPresentationFallback
        )
        #endif
    }

    private func purchase(
        _ product: SK2Product,
        presentationContext: PresentationContext
    ) async throws -> PurchaseResultData {
        return try await self.orchestrator.purchase(
            sk2Product: product,
            package: nil,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: nil,
            promotionalOfferOptions: nil,
            presentationContext: presentationContext
        )
    }
    #endif

    func testPurchaseWithInvalidPromotionalOfferSignatureTracksError() async throws {
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()

        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                               diagnosticsSynchronizer: diagnosticsSynchronizer,
                               diagnosticsTracker: diagnosticsTracker)

        let product = try await self.fetchSk2Product()
        let offerId = "identifier \(Int.random(in: 0..<1000))"
        let offer = PromotionalOffer.SignedData(
            identifier: offerId,
            keyIdentifier: "key identifier \(Int.random(in: 0..<1000))",
            nonce: .init(),
            // This should be base64
            signature: "signature \(Int.random(in: 0..<1000))",
            timestamp: Int.random(in: 0..<1000)
        )
        do {
            _ = try await orchestrator.purchase(
                sk2Product: product,
                package: nil,
                promotionalOffer: offer,
                winBackOffer: nil,
                introductoryOfferEligibilityJWS: nil,
                billingPlanType: nil,
                promotionalOfferOptions: nil
            )
            XCTFail("Expected error")
        } catch {
            try await asyncWait(
                description: "Diagnostics tracker should have been called",
                timeout: .seconds(4),
                pollInterval: .milliseconds(100)
            ) { [diagnosticsTracker = diagnosticsTracker] in
                diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
            }

            let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
            expect(params.wasSuccessful).to(beFalse())
            expect(params.storeKitVersion) == .storeKit2
            expect(params.errorMessage)
                .to(contain("The signature generated by RevenueCat could not be decoded: \(offer.signature)"))
            expect(params.errorCode) == ErrorCode.invalidPromotionalOfferError.rawValue
            expect(params.storeKitErrorDescription).to(beNil())
            expect(params.productId) == Self.productID
            expect(params.promotionalOfferId) == offerId
            expect(params.winBackOfferApplied) == false
            expect(params.purchaseResult).to(beNil())

            expect(self.mockDateProvider.invokedNowCount) == 2
            expect(params.responseTime) == Self.eventTimestamp2.timeIntervalSince(Self.eventTimestamp1)
        }
    }

    #if swift(>=5.9)
    @available(iOS 17.0, tvOS 17.0, macOS 14.0, watchOS 10.0, *)
    func testPurchaseWithSimulatedErrorTracksError() async throws {
        try AvailabilityChecks.iOS17APIAvailableOrSkipTest()
        try await self.testSession.setSimulatedError(.generic(.unknown), forAPI: .purchase)

        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()

        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                               diagnosticsSynchronizer: diagnosticsSynchronizer,
                               diagnosticsTracker: diagnosticsTracker)

        let product = try await self.fetchSk2Product()

        do {
            let (_, _, _) = try await orchestrator.purchase(sk2Product: product,
                                                            package: nil,
                                                            promotionalOffer: nil,
                                                            winBackOffer: nil,
                                                            introductoryOfferEligibilityJWS: nil,
                                                            billingPlanType: nil,
                                                            promotionalOfferOptions: nil)
            XCTFail("Expected error")
        } catch {
            try await asyncWait(
                description: "Diagnostics tracker should have been called",
                timeout: .seconds(4),
                pollInterval: .milliseconds(100)
            ) { [diagnosticsTracker = diagnosticsTracker] in
                diagnosticsTracker.trackedPurchaseRequestParams.value.count == 1
            }

            let params = try XCTUnwrap(diagnosticsTracker.trackedPurchaseRequestParams.value.first)
            expect(params.wasSuccessful).to(beFalse())
            expect(params.storeKitVersion) == .storeKit2
            expect(params.errorCode) == ErrorCode.storeProblemError.rawValue

            #if compiler(>=6.4.2)
            // Starting with the iOS 27.2 simulator runtime (with any Xcode version), StoreKit Testing no
            // longer surfaces a simulated `.generic(.unknown)` purchase error as `StoreKitError.unknown`.
            // It throws `StoreKitError.systemError` wrapping `ASDErrorDomain` code 537, which has no
            // localized description. iOS 27.0 still throws `StoreKitError.unknown`. `systemError` maps to
            // `storeProblemError` with the inner ASD error as the underlying error, so the tracked message
            // is Foundation's generic fallback and no StoreKit error description can be extracted. The
            // error code is unchanged. Accept both shapes in case Apple restores the previous behavior.
            //
            // For more information, see FB25546465
            let validErrorMessages: [String?] = [
                "Unable to Complete Request",
                "The operation couldn’t be completed. (ASDErrorDomain error 537.)"
            ]
            let validStoreKitErrorDescriptions: [String?] = [StoreKitError.unknown.trackingDescription, nil]
            expect(validErrorMessages).to(contain(params.errorMessage))
            expect(validStoreKitErrorDescriptions).to(contain(params.storeKitErrorDescription))
            #else
            expect(params.errorMessage) == "Unable to Complete Request"
            expect(params.storeKitErrorDescription) == StoreKitError.unknown.trackingDescription
            #endif
            expect(params.productId) == Self.productID
            expect(params.promotionalOfferId) == nil
            expect(params.winBackOfferApplied) == false
            expect(params.purchaseResult).to(beNil())

            expect(self.mockDateProvider.invokedNowCount) == 2
            expect(params.responseTime) == Self.eventTimestamp2.timeIntervalSince(Self.eventTimestamp1)
        }
    }
    #endif

    #if os(iOS) || targetEnvironment(macCatalyst) || os(macOS)
    @available(iOS 16.4, macOS 14.4, *)
    func testCloseStopsPurchaseIntents() async throws {
        let updates = AsyncStream<StorePurchaseIntent> { _ in }
        let listener = StoreKit2PurchaseIntentListener(updates: updates)
        self.orchestrator.setSK2PurchaseIntentListener(listener)
        try await asyncWait { await listener.taskHandle != nil }
        let handle = await listener.taskHandle
        let task = try XCTUnwrap(handle)
        XCTAssertFalse(task.isCancelled)

        self.orchestrator.close()

        XCTAssertTrue(task.isCancelled)
        // The asynchronous startup task can reach the listener after close().
        await listener.listenForPurchaseIntents()
        let restarted = await listener.taskHandle
        XCTAssertNil(restarted)
    }

    @available(iOS 16.4, macOS 14.4, *)
    func testSetSK2PurchaseIntentListenerDoesNothingInSK1Mode() {
        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()

        self.systemInfo = MockSystemInfo(
            finishTransactions: true,
            storeKitVersion: .storeKit1
        )
        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                               diagnosticsSynchronizer: diagnosticsSynchronizer,
                               diagnosticsTracker: diagnosticsTracker)

        let purchaseIntentListener = MockStoreKit2PurchaseIntentListener()

        self.orchestrator.setSK2PurchaseIntentListener(purchaseIntentListener)
        expect(purchaseIntentListener.listenForPurchaseIntentsCalled).to(beFalse())
        expect(purchaseIntentListener.lastProvidedDelegate).to(beNil())
        expect(purchaseIntentListener.setDelegateCalled).to(beFalse())
    }

    @available(iOS 16.4, macOS 14.4, *)
    func testSetSK2PurchaseIntentListenerDoesNothingInSimulatedStore() {
        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)

        self.systemInfo.stubbedApiKeyValidationResult = .simulatedStore
        self.setUpOrchestrator(
            storeKit2TransactionListener: transactionListener,
            storeKit2StorefrontListener: StoreKit2StorefrontListener(delegate: nil, userDefaults: nil),
            storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
            storeKit2ProductPurchaser: storeKit2ProductPurchaser,
            diagnosticsSynchronizer: diagnosticsSynchronizer,
            diagnosticsTracker: diagnosticsTracker
        )

        let purchaseIntentListener = MockStoreKit2PurchaseIntentListener()

        self.orchestrator.setSK2PurchaseIntentListener(purchaseIntentListener)
        expect(purchaseIntentListener.listenForPurchaseIntentsCalled).to(beFalse())
        expect(purchaseIntentListener.lastProvidedDelegate).to(beNil())
        expect(purchaseIntentListener.setDelegateCalled).to(beFalse())
    }

    @available(iOS 16.4, macOS 14.4, *)
    func testSetSK2PurchaseIntentListenerStartsListeningAndSetsDelegateInSK2Mode() {
        let transactionListener = MockStoreKit2TransactionListener()
        let storeKit2ObserverModePurchaseDetector = MockStoreKit2ObserverModePurchaseDetector()
        let storeKit2ProductPurchaser = StoreKit2ProductPurchaser(systemInfo: self.systemInfo)
        let diagnosticsSynchronizer = MockDiagnosticsSynchronizer()
        let diagnosticsTracker = MockDiagnosticsTracker()

        self.setUpOrchestrator(storeKit2TransactionListener: transactionListener,
                               storeKit2StorefrontListener: StoreKit2StorefrontListener(
                                delegate: nil,
                                userDefaults: nil
                               ),
                               storeKit2ObserverModePurchaseDetector: storeKit2ObserverModePurchaseDetector,
                               storeKit2ProductPurchaser: storeKit2ProductPurchaser,
                               diagnosticsSynchronizer: diagnosticsSynchronizer,
                               diagnosticsTracker: diagnosticsTracker)

        let purchaseIntentListener = MockStoreKit2PurchaseIntentListener()

        self.orchestrator.setSK2PurchaseIntentListener(purchaseIntentListener)
        expect(purchaseIntentListener.listenForPurchaseIntentsCalled).toEventually(beTrue())
        expect(purchaseIntentListener.lastProvidedDelegate).toEventuallyNot(beNil())
        expect(purchaseIntentListener.setDelegateCalled).toEventually(beTrue())
    }
    #endif

    #if compiler(>=6.0)
    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func testEligibleWinBackOffersDoesntThrowsWhenInSK2Mode() async throws {
        try AvailabilityChecks.iOS18APIAvailableOrSkipTest()

        self.setUpOrchestrator()
        let product = try await self.fetchSk2Product()
        let storeProduct = StoreProduct(sk2Product: product)

        _ = try await self.orchestrator.eligibleWinBackOffers(forProduct: storeProduct)
    }

    @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
    func testEligibleWinBackOffersReturnsValueFromWinBackEligibilityCalculator() async throws {
        try AvailabilityChecks.iOS18APIAvailableOrSkipTest()

        self.setUpOrchestrator()
        let product = try await self.fetchSk2Product()
        let storeProduct = StoreProduct(sk2Product: product)

        let eligibileWinBackOffers = try await self.orchestrator.eligibleWinBackOffers(forProduct: storeProduct)

        expect(eligibileWinBackOffers).to(equal([]))
        expect(self.mockWinBackOfferEligibilityCalculator.eligibleWinBackOffersCalled).to(beTrue())
        expect(self.mockWinBackOfferEligibilityCalculator.eligibleWinBackOffersCallCount).to(equal(1))
        expect(self.mockWinBackOfferEligibilityCalculator.eligibleWinBackOffersProduct).to(equal(storeProduct))
    }
    #endif
}

// MARK: - Billing Plans
#if compiler(>=6.3.2)
@available(iOS 26.4, tvOS 26.4, watchOS 26.4, macOS 26.4, visionOS 26.4, *)
extension PurchasesOrchestratorSK2Tests {

    func testPurchaseSK2UpFrontBillingPlanProductReturnsCorrectValues() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: Self.productIDWithBillingPlans)
        expect(storeProduct.id) == Self.productIDWithBillingPlans
        expect(storeProduct.productIdentifier) == Self.productIDWithBillingPlans
        expect(storeProduct.installmentsInfo).to(beNil())

        try await self.verifyPurchaseSK2BillingPlanProduct(
            storeProduct,
            expectedProductIdentifier: Self.productIDWithBillingPlans,
            expectedPrice: storeProduct.price
        )
    }

    func testPurchaseSK2MonthlyBillingPlanProductReturnsCorrectValues() async throws {
        try AvailabilityChecks.skipBillingPlanTestIfOnUnsupportedOSVersion()

        let storeProduct = try await ProductsFetcherSK2()
            .product(withIdentifier: "\(Self.productIDWithBillingPlans):monthly")
        expect(storeProduct.id) == "\(Self.productIDWithBillingPlans):monthly"
        expect(storeProduct.productIdentifier) == Self.productIDWithBillingPlans

        let installmentsInfo = try XCTUnwrap(storeProduct.installmentsInfo)
        expect(installmentsInfo.billingPlanType) == .monthly

        try await self.verifyPurchaseSK2BillingPlanProduct(
            storeProduct,
            expectedProductIdentifier: "\(Self.productIDWithBillingPlans):monthly",
            expectedPrice: installmentsInfo.installmentBillingPrice
        )
    }

    private func verifyPurchaseSK2BillingPlanProduct(
        _ storeProduct: StoreProduct,
        expectedProductIdentifier: String,
        expectedPrice: Decimal
    ) async throws {
        self.backend.stubbedPostReceiptResult = .success(self.mockCustomerInfo)
        self.productsManager.stubbedProductsCompletionResult = .success([storeProduct])

        let product = try XCTUnwrap(storeProduct.sk2Product)
        let package = Package(identifier: "package",
                              packageType: .annual,
                              storeProduct: storeProduct,
                              offeringIdentifier: "offering",
                              webCheckoutUrl: nil)

        let (transaction, customerInfo, userCancelled) = try await self.orchestrator.purchase(
            sk2Product: product,
            package: package,
            promotionalOffer: nil,
            winBackOffer: nil,
            introductoryOfferEligibilityJWS: nil,
            billingPlanType: storeProduct.installmentsInfo?.billingPlanType,
            promotionalOfferOptions: nil
        )

        expect(transaction).toNot(beNil())
        expect(customerInfo) == self.mockCustomerInfo
        expect(userCancelled) == false

        expect(self.mockStoreKit2TransactionListener?.invokedHandle) == true
        expect(self.mockStoreKit2TransactionListener?.invokedHandleCount) == 1

        expect(self.backend.invokedPostReceiptDataCount) == 1
        expect(self.backend.invokedPostReceiptData).to(beTrue())
        expect(self.backend.invokedPostReceiptDataParameters?.productData?.productIdentifier)
            == expectedProductIdentifier
        expect(self.backend.invokedPostReceiptDataParameters?.productData?.price) == expectedPrice
        expect(
            self.backend.invokedPostReceiptDataParameters?.transactionData.presentedOfferingContext?.offeringIdentifier
        ) == "offering"
        expect(self.backend.invokedPostReceiptDataParameters?.postReceiptSource.initiationSource) == .purchase
    }

}
#endif
