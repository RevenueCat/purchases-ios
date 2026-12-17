//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatDataSharingConsentSheetModifierTests.swift
//
//  Created by Will Taylor on 12/17/26.

import Nimble
import StoreKit
import SwiftUI
import XCTest

@_spi(Experimental) @testable import RevenueCat

#if os(iOS) || os(macOS)

// MARK: - Coordinator

/// Covers the request lifecycle of the `multiSeatDataSharingConsentSheet` modifiers, including presenting StoreKit's
/// sheet and its completion, which the hosted tests below can't reach.
// swiftlint:disable:next type_name
class MultiSeatDataSharingConsentSheetCoordinatorTests: TestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testStartSetsLookedUpOriginalTransactionIDWithoutPresentingSheet() {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)

        // The sheet is only presented once the view attaches StoreKit's modifier with the ID.
        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        expect(coordinator.isSheetPresented) == false
        expect(lookup.products).to(haveCount(1))
        expect(lookup.products.first) === productA
        expect(completions.errorCodes).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testStartWhileRequestIsInProgressIsIgnored() {
        let lookup = Lookup(result: .success(1001), holdsLookups: true)
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(lookup.isWaiting).toEventually(beTrue())

        coordinator.start(for: productB, completion: completions.record)
        lookup.release()

        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        coordinator.presentSheet(for: 1001)
        expect(lookup.products).to(haveCount(1))
        expect(lookup.products.first) === productA

        // Only the first request's completion is reported.
        coordinator.sheetCompleted(.success(()))
        expect(completions.errorCodes) == [nil]
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testStartWhileSheetIsPresentedIsIgnored() {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        coordinator.presentSheet(for: 1001)

        coordinator.start(for: productB, completion: completions.record)

        expect(lookup.products).to(haveCount(1))
        expect(coordinator.isSheetPresented) == true
        expect(coordinator.originalTransactionID) == 1001
        expect(completions.errorCodes).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testLookupFailureCompletesWithErrorWithoutPresenting() {
        let lookup = Lookup(result: .failure(ErrorUtils.itemNotPurchasedError()))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)

        expect(completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))
        expect(coordinator.isSheetPresented) == false
        expect(coordinator.originalTransactionID).to(beNil())
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testIneligibleLookupCompletesWithIneligibleErrorWithoutPresenting() {
        let lookup = Lookup(result: .failure(ErrorUtils.ineligibleError()))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)

        expect(completions.errorCodes).toEventually(equal([.ineligibleError]))
        expect(coordinator.isSheetPresented) == false
        expect(coordinator.originalTransactionID).to(beNil())
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testSheetSuccessCompletesWithSuccessAndResetsState() {
        let coordinator = self.presentedCoordinator()
        let completions = coordinator.completions

        coordinator.coordinator.sheetCompleted(.success(()))

        expect(completions.errorCodes) == [nil]
        expect(coordinator.coordinator.isSheetPresented) == false
        expect(coordinator.coordinator.originalTransactionID).to(beNil())
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testSheetUserCancelledCompletesWithSuccess() {
        let coordinator = self.presentedCoordinator()

        coordinator.coordinator.sheetCompleted(.failure(StoreKitError.userCancelled))

        expect(coordinator.completions.errorCodes) == [nil]
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testSheetErrorCompletesWithMappedError() {
        let coordinator = self.presentedCoordinator()

        coordinator.coordinator.sheetCompleted(.failure(StoreKitError.notEntitled))

        expect(coordinator.completions.errorCodes) == [.storeProblemError]
        expect(coordinator.coordinator.isSheetPresented) == false
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testSheetCompletionIsReportedOnce() {
        let coordinator = self.presentedCoordinator()

        coordinator.coordinator.sheetCompleted(.success(()))
        coordinator.coordinator.sheetCompleted(.success(()))

        expect(coordinator.completions.errorCodes) == [nil]
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testCanStartAnotherRequestAfterRequestEnds() {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        coordinator.presentSheet(for: 1001)
        coordinator.sheetCompleted(.success(()))

        lookup.result = .success(2002)
        coordinator.start(for: productB, completion: completions.record)

        expect(coordinator.originalTransactionID).toEventually(equal(2002))
        coordinator.presentSheet(for: 2002)
        expect(coordinator.isSheetPresented) == true
        expect(lookup.products).to(haveCount(2))
        expect(lookup.products.last) === productB
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testCancelLookupEndsRequestWithFailureAndIgnoresLookupResult() {
        let lookup = Lookup(result: .success(1001), holdsLookups: true)
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(lookup.isWaiting).toEventually(beTrue())

        coordinator.cancelLookup()
        expect(completions.errorCodes) == [.unknownError]

        // The cancelled lookup finishes later. Its result must not present the sheet.
        lookup.release()
        expect(coordinator.isSheetPresented).toNever(beTrue(), until: .milliseconds(100))
        expect(coordinator.originalTransactionID).to(beNil())
        expect(completions.errorCodes) == [.unknownError]
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testPresentSheetBeforeLookupFinishesDoesNothing() {
        let lookup = Lookup(result: .success(1001), holdsLookups: true)
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(lookup.isWaiting).toEventually(beTrue())

        coordinator.presentSheet(for: 1001)
        expect(coordinator.isSheetPresented) == false

        lookup.release()
        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        expect(coordinator.isSheetPresented) == false
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testPresentSheetWithoutRequestDoesNothing() {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)

        coordinator.presentSheet(for: 1001)

        expect(coordinator.isSheetPresented) == false
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testPresentSheetForAnotherRequestsOriginalTransactionIDDoesNothing() {
        let lookup = Lookup(result: .success(2002))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(coordinator.originalTransactionID).toEventually(equal(2002))

        // A late presentation scheduled for an earlier request's ID must not present this request's sheet
        // before StoreKit's modifier is attached with its ID.
        coordinator.presentSheet(for: 1001)
        expect(coordinator.isSheetPresented) == false

        coordinator.presentSheet(for: 2002)
        expect(coordinator.isSheetPresented) == true
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testCancelLookupAfterLookupFinishesButBeforeSheetIsPresentedEndsRequestWithFailure() {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(coordinator.originalTransactionID).toEventually(equal(1001))

        coordinator.cancelLookup()

        expect(completions.errorCodes) == [.unknownError]
        expect(coordinator.originalTransactionID).to(beNil())

        // The view that would have presented the sheet is gone, so a late `presentSheet(for:)` does nothing.
        coordinator.presentSheet(for: 1001)
        expect(coordinator.isSheetPresented) == false
    }

    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func testCancelLookupAfterSheetIsPresentedDoesNothing() {
        let coordinator = self.presentedCoordinator()

        coordinator.coordinator.cancelLookup()

        expect(coordinator.coordinator.isSheetPresented) == true
        expect(coordinator.completions.errorCodes).to(beEmpty())

        coordinator.coordinator.sheetCompleted(.success(()))
        expect(coordinator.completions.errorCodes) == [nil]
    }

}

private extension MultiSeatDataSharingConsentSheetCoordinatorTests {

    /// A coordinator whose request for `productA` has looked up its original transaction ID and presented the sheet.
    @MainActor
    @available(iOS 27.3, macOS 27.3, *)
    func presentedCoordinator() -> (
        coordinator: MultiSeatDataSharingConsentSheetCoordinator,
        completions: Completions
    ) {
        let lookup = Lookup(result: .success(1001))
        let coordinator = MultiSeatDataSharingConsentSheetCoordinator(lookUpOriginalTransactionID: lookup.lookUp)
        let completions = Completions()

        coordinator.start(for: productA, completion: completions.record)
        expect(coordinator.originalTransactionID).toEventually(equal(1001))
        coordinator.presentSheet(for: 1001)
        expect(coordinator.isSheetPresented) == true

        return (coordinator, completions)
    }

}

/// Stands in for the original transaction ID lookup. Can hold lookups until ``release()`` is called.
@MainActor
private final class Lookup {

    var result: Result<UInt64, Error>
    private(set) var products: [StoreProduct] = []

    private let holdsLookups: Bool
    private var continuation: CheckedContinuation<Void, Never>?

    var isWaiting: Bool { self.continuation != nil }

    init(result: Result<UInt64, Error>, holdsLookups: Bool = false) {
        self.result = result
        self.holdsLookups = holdsLookups
    }

    func lookUp(_ product: StoreProduct) async throws -> UInt64 {
        self.products.append(product)
        if self.holdsLookups {
            await withCheckedContinuation { self.continuation = $0 }
        }
        return try self.result.get()
    }

    func release() {
        self.continuation?.resume()
        self.continuation = nil
    }

}

// MARK: - Fixtures

private let productA = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.multiseat.a"))
private let productB = StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.multiseat.b"))

private let multiSeatPackage = Package(
    identifier: "monthly",
    packageType: .monthly,
    storeProduct: StoreProduct(sk1Product: MockSK1Product(mockProductIdentifier: "com.product.multiseat.package")),
    offeringIdentifier: "offering",
    webCheckoutUrl: nil
)

/// Records every completion.
@MainActor
private final class Completions {

    private(set) var results: [Result<Void, PublicError>] = []

    /// One element per completion: `nil` for a success, otherwise the error's code.
    var errorCodes: [ErrorCode?] {
        return self.results.map { result in
            switch result {
            case .success:
                return nil
            case let .failure(error):
                return ErrorCode(rawValue: error.code)
            }
        }
    }

    func record(_ result: Result<Void, PublicError>) {
        self.results.append(result)
    }

}

#endif

#if os(iOS)
import UIKit

// MARK: - Modifier

/// Exercises the `multiSeatDataSharingConsentSheet` modifiers in a hosted SwiftUI view, up to the point where
/// StoreKit's sheet would be presented. Every lookup here fails, so StoreKit's sheet is never presented.
// swiftlint:disable:next type_name
class MultiSeatDataSharingConsentSheetModifierTests: BasePurchasesTests {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        self.setupPurchases()
    }

    @MainActor
    @available(iOS 27.3, *)
    func testLookupFailureCompletesWithErrorAndClearsStoreProduct() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA

        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))
        expect(state.storeProduct).to(beNil())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(1))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations.first) === productA
    }

    @MainActor
    @available(iOS 27.3, *)
    func testIneligibleCustomerCompletesWithIneligibleErrorAndClearsStoreProduct() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.ineligibleError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA

        expect(state.completions.errorCodes).toEventually(equal([.ineligibleError]))
        expect(state.storeProduct).to(beNil())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(1))
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDoesNotUseSeparateOriginalTransactionIDLookupOrEligibilityCheck() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA

        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))
        // The helper checks eligibility for the ID it returns. Separate calls could check a different ID.
        expect(self.mockMultiSeatSheetsHelper.originalTransactionIDInvocations).to(beEmpty())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentEligibilityInvocations).to(beEmpty())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testEligibilityCheckErrorCompletesWithErrorAndClearsStoreProduct() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.networkError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA

        expect(state.completions.errorCodes).toEventually(equal([.networkError]))
        expect(state.storeProduct).to(beNil())
    }

    @MainActor
    @available(iOS 27.3, *)
    func testPackageLookupFailureCompletesWithErrorAndClearsPackage() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }
        let state = SheetState()
        let window = HostedView.host(PackageHostView(state: state))
        defer { HostedView.unhost(window) }

        state.package = multiSeatPackage

        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))
        expect(state.package).to(beNil())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(1))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations.first)
            === multiSeatPackage.storeProduct
    }

    @MainActor
    @available(iOS 27.3, *)
    func testDoesNotLookUpOriginalTransactionIDWhileStoreProductIsNil() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        // The view appeared with a `nil` product. Setting a product afterwards must cause the only lookup.
        state.storeProduct = productB

        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(1))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations.first) === productB
    }

    @MainActor
    @available(iOS 27.3, *)
    func testChangingStoreProductDuringRequestIsIgnored() {
        let gate = LookupGate()
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            await gate.wait()
            throw ErrorUtils.storeProblemError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA
        expect(gate.isWaiting).toEventually(beTrue())

        state.storeProduct = productB
        HostedView.update(window)
        gate.open()

        // Only `productA`'s request runs and completes, and `storeProduct` is cleared when it ends.
        expect(state.completions.errorCodes).toEventually(equal([.storeProblemError]))
        expect(state.storeProduct).to(beNil())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(1))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations.first) === productA
    }

    @MainActor
    @available(iOS 27.3, *)
    func testSettingStoreProductAfterRequestEndsStartsNewRequest() {
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            throw ErrorUtils.itemNotPurchasedError()
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA
        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError]))

        state.storeProduct = productB

        expect(state.completions.errorCodes).toEventually(equal([.itemNotPurchasedError, .itemNotPurchasedError]))
        expect(state.storeProduct).to(beNil())
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations).to(haveCount(2))
        expect(self.mockMultiSeatSheetsHelper.dataSharingConsentOriginalTransactionIDInvocations.last) === productB
    }

    @MainActor
    @available(iOS 27.3, *)
    func testViewDisappearingDuringLookupCompletesWithFailureAndClearsStoreProduct() {
        let gate = LookupGate()
        self.mockMultiSeatSheetsHelper.stubbedDataSharingConsentOriginalTransactionIDHandler = { _ in
            await gate.wait()
            return 1001
        }
        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA
        expect(gate.isWaiting).toEventually(beTrue())

        HostedView.unhost(window)

        expect(state.completions.errorCodes).toEventually(equal([.unknownError]))
        expect(state.storeProduct).to(beNil())

        gate.open()
    }

}

/// Covers the modifier when `Purchases` isn't configured, which `BasePurchasesTests` always does.
// swiftlint:disable:next type_name
class MultiSeatDataSharingConsentSheetModifierUnconfiguredTests: TestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS273APIAvailableOrSkipTest()

        Purchases.clearSingleton()
    }

    @MainActor
    @available(iOS 27.3, *)
    func testCompletesWithConfigurationErrorAndClearsStoreProduct() {
        expect(Purchases.isConfigured) == false

        let state = SheetState()
        let window = HostedView.host(StoreProductHostView(state: state))
        defer { HostedView.unhost(window) }

        state.storeProduct = productA

        expect(state.completions.errorCodes).toEventually(equal([.configurationError]))
        expect(state.storeProduct).to(beNil())
    }

}

/// Holds the bindings passed to the modifier, and records every completion.
@MainActor
private final class SheetState: ObservableObject {

    @Published var storeProduct: StoreProduct?
    @Published var package: Package?

    let completions = Completions()

}

@available(iOS 27.3, *)
private struct StoreProductHostView: View {

    @ObservedObject var state: SheetState

    var body: some View {
        Color.clear
            .multiSeatDataSharingConsentSheet(storeProduct: self.$state.storeProduct) { result in
                self.state.completions.record(result)
            }
    }

}

@available(iOS 27.3, *)
private struct PackageHostView: View {

    @ObservedObject var state: SheetState

    var body: some View {
        Color.clear
            .multiSeatDataSharingConsentSheet(package: self.$state.package) { result in
                self.state.completions.record(result)
            }
    }

}

/// Suspends an original transaction ID lookup until ``open()`` is called.
private final class LookupGate: @unchecked Sendable {

    private let continuation: Atomic<CheckedContinuation<Void, Never>?> = .init(nil)

    var isWaiting: Bool { self.continuation.value != nil }

    func wait() async {
        await withCheckedContinuation { continuation in
            self.continuation.value = continuation
        }
    }

    func open() {
        self.continuation.modify { continuation in
            continuation?.resume()
            continuation = nil
        }
    }

}

@MainActor
private enum HostedView {

    static func host<Content: View>(_ view: Content) -> UIWindow {
        let controller = UIHostingController(rootView: AnyView(view.frame(width: 100, height: 100)))
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: 100, height: 100)))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        return window
    }

    /// Applies pending SwiftUI updates.
    static func update(_ window: UIWindow) {
        window.rootViewController?.view.layoutIfNeeded()
    }

    static func unhost(_ window: UIWindow) {
        if let controller = window.rootViewController as? UIHostingController<AnyView> {
            controller.rootView = AnyView(EmptyView())
            controller.view.layoutIfNeeded()
        }
        window.isHidden = true
        window.rootViewController = nil
    }

}

#endif
