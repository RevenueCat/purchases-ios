//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at https://opensource.org/licenses/MIT
//

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import UIKit
import XCTest

#if os(iOS) && !targetEnvironment(macCatalyst)
@available(iOS 15.0, *)
@MainActor
final class PaywallDismissalCheckpointTests: TestCase {

    func testPoppingPushedPaywallRecordsOnePaywallClose() async throws {
        try await self.withHostedPurchases { _, host, recorder in
            let navigationController = UINavigationController(rootViewController: UIViewController())
            await host.present(navigationController, animated: false)
            let offering = TestData.offeringWithMultiPackagePaywall
            let controller = PaywallViewController(offering: offering)
            navigationController.pushViewController(controller, animated: false)
            await expect(controller.displayedOffering?.identifier).toEventually(equal(offering.identifier))

            navigationController.popViewController(animated: true)
            await self.assertCloseCount(1, recorder: recorder)
        }
    }

    func testUIKitExitOfferDismissalRecordsOnePaywallClose() async throws {
        try await self.assertUIKitExitOffer(completed: false)
    }

    func testUIKitCompletedExitOfferPreservesOriginalPaywallClose() async throws {
        try await self.assertUIKitExitOffer(completed: true)
    }

    private func assertUIKitExitOffer(completed: Bool) async throws {
        try await self.withHostedPurchases { _, host, recorder in
            let offering = TestData.offeringWithMultiPackagePaywall
            let controller = PaywallViewController(offering: offering)
            await host.present(controller, animated: false)
            await expect(controller.displayedOffering?.identifier).toEventually(equal(offering.identifier))
            controller.simulateWorkflowExitOfferUpdate(offering)
            controller.presentationControllerDidAttemptToDismiss(try XCTUnwrap(controller.presentationController))

            await expect(host.presentedViewController !== controller && host.presentedViewController != nil)
                .toEventually(beTrue())
            let exitOffer = try XCTUnwrap(host.presentedViewController as? PaywallViewController)
            await expect(exitOffer.displayedOffering?.identifier).toEventually(equal(offering.identifier))
            await expect(self.closeCount(recorder)).toNever(beGreaterThan(0), until: .milliseconds(200))

            if completed {
                exitOffer.completeAndDismiss()
                await expect(host.presentedViewController).toEventually(beNil())
            } else {
                await exitOffer.dismiss(animated: false)
            }
            await self.assertCloseCount(1, recorder: recorder)
        }
    }

    func testSwiftUIExitOfferDismissalRecordsOnePaywallClose() async throws {
        try await self.assertSwiftUIExitOffer(completion: nil)
    }

    func testSwiftUIExitOfferPurchasePreservesOriginalPaywallClose() async throws {
        try await self.assertSwiftUIExitOffer(completion: .purchase)
    }

    func testSwiftUIExitOfferRestorePreservesOriginalPaywallClose() async throws {
        try await self.assertSwiftUIExitOffer(completion: .restore)
    }

    func testSwiftUIStandalonePurchaseRecordsNoPaywallClose() async throws {
        try await self.assertSwiftUIExitOffer(completion: .purchase, showsExitOffer: false)
    }

    func testSwiftUIRestoreThatClosesPaywallRecordsNoCloseHit() async throws {
        try await self.assertRestoreDismissal(restoredEntitlement: "pro", expectedCloseHits: 0)
    }

    func testSwiftUIRestoreThatKeepsPaywallOpenRecordsOneHitAfterManualDismissal() async throws {
        try await self.assertRestoreDismissal(restoredEntitlement: "unrelated", expectedCloseHits: 1)
    }

    func testPresentPaywallSheetReportsEachDismissal() async throws {
        try await self.assertPresentPaywallReportsEachDismissal(presentationMode: .sheet)
    }

    func testPresentPaywallFullScreenReportsEachDismissal() async throws {
        try await self.assertPresentPaywallReportsEachDismissal(presentationMode: .fullScreen)
    }

    private func assertPresentPaywallReportsEachDismissal(
        presentationMode: PaywallPresentationMode
    ) async throws {
        try await self.withHostedPurchases { _, host, recorder in
            let state = PresentPaywallState()
            let paywall = UIHostingController(rootView: PresentPaywallHost(
                state: state,
                presentationMode: presentationMode
            ))
            await host.present(paywall, animated: false)

            // The modifier reuses its presenter, so a second presentation has to be reported too.
            for presentation in 1...2 {
                state.offering = TestData.offeringWithMultiPackagePaywall
                await expect(paywall.presentedViewController?.isBeingPresented)
                    .toEventually(equal(false), timeout: .seconds(5))
                state.offering = nil
                await expect(state.dismissalCount).toEventually(equal(presentation))
                await self.assertCloseCount(presentation, recorder: recorder)
            }
        }
    }

    private func assertRestoreDismissal(restoredEntitlement: String, expectedCloseHits: Int) async throws {
        try await self.withHostedPurchases { purchases, host, recorder in
            let handler = PurchaseHandler(purchases: purchases)
            let initialInfo = try CheckpointTestFixtures.customerInfo(activeEntitlements: [])
            let restoredInfo = try CheckpointTestFixtures.customerInfo(activeEntitlements: [restoredEntitlement])
            let restoreCompleted = self.expectation(description: "The presenter received the restore result")
            let dismissed = self.expectation(description: "The presented paywall was dismissed")
            let paywall = UIHostingController(rootView: Color.white.presentPaywallIfNeeded(
                offering: TestData.offeringWithMultiPackagePaywall,
                introEligibility: .producing(eligibility: .eligible),
                purchaseHandler: handler,
                shouldDisplay: { $0.entitlements.active["pro"] == nil },
                restoreCompleted: { _ in restoreCompleted.fulfill() },
                onDismiss: { dismissed.fulfill() },
                customerInfoFetcher: { initialInfo }
            ))
            await host.present(paywall, animated: false)
            await expect(paywall.presentedViewController?.isBeingPresented).toEventually(equal(false))
            let sheet = try XCTUnwrap(paywall.presentedViewController)

            handler.setRestored(restoredInfo, success: true)
            await self.fulfillment(of: [restoreCompleted], timeout: 3)
            if expectedCloseHits == 1 {
                XCTAssertTrue(paywall.presentedViewController === sheet)
                XCTAssertFalse(sheet.isBeingDismissed)
                XCTAssertEqual(self.closeCount(recorder), 0)
                await sheet.dismiss(animated: false)
            }
            await self.fulfillment(of: [dismissed], timeout: 3)
            // On iOS 15, `onDismiss` can be called before UIKit clears the presented controller.
            await expect(paywall.presentedViewController).toEventually(beNil())
            await self.assertCloseCount(expectedCloseHits, recorder: recorder)
        }
    }

    private enum Completion {

        case purchase
        case restore

    }

    private func assertSwiftUIExitOffer(completion: Completion?, showsExitOffer: Bool = true) async throws {
        try await self.withHostedPurchases { purchases, host, recorder in
            let handler = PurchaseHandler(purchases: purchases)
            let presenter = ExitOfferPresenter(purchaseHandler: handler)
            let state = SwiftUIExitOfferState()
            let paywall = UIHostingController(rootView: SwiftUIExitOfferHost(
                handler: handler,
                presenter: presenter,
                state: state,
                showsExitOffer: showsExitOffer
            ))
            await host.present(paywall, animated: false)
            state.isMainPresented = true
            await expect(state.didShowMain).toEventually(beTrue())
            await expect(paywall.presentedViewController?.isBeingPresented).toEventually(equal(false))
            if showsExitOffer {
                state.isMainPresented = false
                await expect(state.didDismissMain).toEventually(beTrue())
                await expect(state.didShowExitOffer).toEventually(beTrue())
                await expect(paywall.presentedViewController?.isBeingPresented).toEventually(equal(false))
            }
            await expect(self.closeCount(recorder)).toNever(beGreaterThan(0), until: .milliseconds(200))

            switch completion {
            case .purchase:
                handler.showHostedCheckoutResolution(.purchased(transaction: nil, customerInfo: TestData.customerInfo))
                handler.acknowledgeHostedCheckoutResolution()
                XCTAssertTrue(handler.hasPurchasedInSession)
            case .restore:
                handler.setRestored(TestData.customerInfo, success: true)
                // This fixture explicitly completes the exit offer after restore.
                handler.markPaywallCompleted()
            case nil:
                break
            }
            if showsExitOffer {
                presenter.dismissPresentedExitOffer()
            } else {
                state.isMainPresented = false
            }
            await expect(state.didFinish).toEventually(beTrue())
            await self.assertCloseCount(showsExitOffer || completion == nil ? 1 : 0, recorder: recorder)
        }
    }

    private func assertCloseCount(_ count: Int, recorder: CheckpointHitRecorder) async {
        await expect(self.closeCount(recorder)).toEventually(equal(count))
        await expect(self.closeCount(recorder)).toNever(beGreaterThan(count), until: .milliseconds(200))
    }

    private func closeCount(_ recorder: CheckpointHitRecorder) -> Int {
        recorder.hits.filter { $0.identifier == "$paywall_closed" }.count
    }

    private func withHostedPurchases(
        _ test: (Purchases, UIViewController, CheckpointHitRecorder) async throws -> Void
    ) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let originalProxy = Purchases.proxyURL
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        Purchases.clearSingleton()
        Purchases.proxyURL = URL(string: "http://127.0.0.1:1")
        defer {
            host.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKeyAndVisible()
            Purchases.clearSingleton()
            Purchases.proxyURL = originalProxy
            defaults.removePersistentDomain(forName: suiteName)
        }
        let purchases = Purchases.configure(with: Configuration.Builder(withAPIKey: "test_paywall_exit_offer")
            .with(userDefaults: defaults)
            .with(dangerousSettings: DangerousSettings(uiPreviewMode: true)))
        let recorder = CheckpointHitRecorder()
        purchases.eventsListener = recorder
        try await test(purchases, host, recorder)
    }

}

@MainActor
private final class PresentPaywallState: ObservableObject {

    @Published var offering: Offering?
    var dismissalCount = 0

}

@available(iOS 15.0, *)
@MainActor
private struct PresentPaywallHost: View {

    @ObservedObject var state: PresentPaywallState
    let presentationMode: PaywallPresentationMode

    var body: some View {
        Color.white.presentPaywall(
            offering: self.$state.offering,
            presentationMode: self.presentationMode,
            onDismiss: { self.state.dismissalCount += 1 }
        )
    }

}

@MainActor
private final class SwiftUIExitOfferState: ObservableObject {

    @Published var isMainPresented = false
    var didShowMain = false
    var didDismissMain = false
    var didShowExitOffer = false
    var didFinish = false

}

@available(iOS 15.0, *)
@MainActor
private struct SwiftUIExitOfferHost: View {

    let handler: PurchaseHandler
    @ObservedObject var presenter: ExitOfferPresenter
    @ObservedObject var state: SwiftUIExitOfferState
    let showsExitOffer: Bool

    var body: some View {
        let presentationID = self.presenter.workflowPresentationID
        let onMainDismiss = { self.mainPaywallDismissed(presentationID: presentationID) }
        return Color.white
            .sheet(isPresented: self.$state.isMainPresented, onDismiss: onMainDismiss) {
                self.presenter.paywallView(isExitOffer: false, configuration: self.configuration)
                    .onAppear {
                        self.presenter.beginMainPaywallPresentation()
                        if self.showsExitOffer {
                            self.presenter.workflowBinding.wrappedValue = TestData.offeringWithMultiPackagePaywall
                        }
                        self.state.didShowMain = true
                    }
            }
            .exitOfferSheet(
                presenter: self.presenter,
                presentationMode: .sheet,
                onDismiss: { self.state.didFinish = true },
                makeExitOfferView: { _ in
                    self.presenter.paywallView(isExitOffer: true, configuration: self.configuration)
                        .onAppear { self.state.didShowExitOffer = true }
                }
            )
    }

    private var configuration: PaywallViewConfiguration {
        return .init(
            content: .offering(TestData.offeringWithMultiPackagePaywall),
            introEligibility: .producing(eligibility: .eligible),
            purchaseHandler: self.handler
        )
    }

    private func mainPaywallDismissed(presentationID: UUID) {
        self.state.didDismissMain = true
        if !self.presenter.presentIfAvailable() {
            self.presenter.finishPaywallPresentation(for: presentationID)
            self.state.didFinish = true
        }
    }

}
#endif
