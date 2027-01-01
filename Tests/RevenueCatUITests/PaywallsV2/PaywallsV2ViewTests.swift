//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallsV2ViewTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

#if !os(watchOS) && !os(macOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
final class PaywallsV2CloseButtonAccessibilityTests: TestCase {

    func testCloseButtonAccessibility() throws {
        var wasDismissed = false
        let (window, view) = Self.hostPaywall(displayCloseButton: true) {
            wasDismissed = true
        }
        defer { window.isHidden = true }

        let closeButton = try XCTUnwrap(view.accessibilityElement(identifier: "paywall_close_button"))
        expect(closeButton.accessibilityLabel) == "Dismiss"
        expect(closeButton.accessibilityTraits.contains(.button)) == true
        expect(closeButton.accessibilityActivate()) == true
        expect(wasDismissed) == true
    }

    func testCloseButtonAccessibilityWhenHidden() {
        let (window, view) = Self.hostPaywall(displayCloseButton: false)
        defer { window.isHidden = true }

        expect(view.accessibilityElement(identifier: "paywall_close_button")).to(beNil())
    }

    func testDisabledCloseButtonRetainsAccessibilityMetadata() throws {
        var wasDismissed = false
        let (window, view) = Self.hostPaywall(
            displayCloseButton: true,
            purchaseHandler: .purchasing()
        ) {
            wasDismissed = true
        }
        defer { window.isHidden = true }

        let closeButton = try XCTUnwrap(view.accessibilityElement(identifier: "paywall_close_button"))
        expect(closeButton.accessibilityLabel) == "Dismiss"
        expect(closeButton.accessibilityTraits.contains(.notEnabled)) == true
        expect(closeButton.accessibilityActivate()) == false
        expect(wasDismissed) == false
    }

    private static func hostPaywall(
        displayCloseButton: Bool,
        purchaseHandler: PurchaseHandler = .mock(),
        onDismiss: @escaping () -> Void = {}
    ) -> (UIWindow, UIView) {
        return Self.host(
            PaywallsV2View(
                paywallComponents: Self.paywallComponents,
                offering: TestData.offeringWithIntroOffer,
                purchaseHandler: purchaseHandler,
                introEligibilityChecker: .producing(eligibility: .eligible),
                showZeroDecimalPlacePrices: false,
                displayCloseButton: displayCloseButton,
                onDismiss: onDismiss,
                failedToLoadFont: { _ in },
                colorScheme: .light
            )
        )
    }

    private static func host<Content: View>(_ view: Content) -> (UIWindow, UIView) {
        let size = BaseSnapshotTest.fullScreenSize
        let controller = UIHostingController(rootView: view.frame(width: size.width, height: size.height))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        return (window, controller.view)
    }

    private static let paywallComponents: Offering.PaywallComponents = {
        var data = PaywallComponentsData(
            templateName: "components",
            assetBaseURL: URL(fileURLWithPath: "/"),
            componentsConfig: .init(
                base: .init(
                    stack: .init(components: []),
                    stickyFooter: nil,
                    background: .color(.init(light: .hex("#ffffff")))
                )
            ),
            componentsLocalizations: ["en_US": [:]],
            revision: 1,
            defaultLocaleIdentifier: "en_US"
        )
        data.errorInfo = ["test": .init(PaywallError.noCurrentOffering)]

        return .init(uiConfig: PreviewUIConfig.make(), data: data)
    }()

}

private extension UIView {

    func accessibilityElement(identifier: String) -> NSObject? {
        if self.accessibilityIdentifier == identifier {
            return self
        }

        for element in self.accessibilityElements ?? [] {
            if let identifiable = element as? UIAccessibilityIdentification,
               identifiable.accessibilityIdentifier == identifier {
                return element as? NSObject
            }
        }

        return self.subviews.lazy.compactMap { $0.accessibilityElement(identifier: identifier) }.first
    }

}

#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class IntroEligibilityPackagesTests: TestCase {

    private let annual = TestData.annualPackage
    private let monthly = TestData.monthlyPackage
    private let weekly = TestData.weeklyPackage

    func testReturnsScreenPackagesWhenNoWorkflowPackages() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [annual, monthly],
            workflowPackages: nil
        )

        expect(result) == [annual, monthly]
    }

    func testReturnsScreenPackagesWhenWorkflowPackagesEmpty() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [annual, monthly],
            workflowPackages: []
        )

        expect(result) == [annual, monthly]
    }

    // The bug: a workflow step with no package components (empty `paywallPackages`) inherits a selected
    // package from another step via `workflowPackages`. Eligibility must be computed for it, otherwise
    // `intro_offer_condition` overrides on that step never resolve.
    func testUsesWorkflowPackagesWhenScreenHasNoPackageComponents() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [],
            workflowPackages: [annual, monthly]
        )

        expect(result) == [annual, monthly]
    }

    func testMergesAndDeduplicatesScreenAndWorkflowPackages() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [annual],
            workflowPackages: [annual, monthly, weekly]
        )

        // Screen packages come first, the inherited extras are appended once each.
        expect(result) == [annual, monthly, weekly]
    }

    func testDeduplicatesDuplicatesWithinWorkflowPackages() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [annual],
            workflowPackages: [monthly, monthly]
        )

        expect(result) == [annual, monthly]
    }

    func testDeduplicatesDuplicatesWithinPaywallPackages() {
        let result = PaywallsV2View.introEligibilityPackages(
            paywallPackages: [annual, annual],
            workflowPackages: nil
        )

        expect(result) == [annual]
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PromoEligibilityPackageInfosTests: TestCase {

    private let annual = TestData.annualPackage
    private let monthly = TestData.monthlyPackage

    private func pairs(
        _ infos: [(package: Package, promotionalOfferProductCode: String?)]
    ) -> [(String, String?)] {
        infos.map { ($0.package.identifier, $0.promotionalOfferProductCode) }
    }

    func testReturnsScreenInfosWhenNoWorkflowPackages() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [(annual, "promo_a")],
            workflowPackages: nil,
            workflowPromoOfferProductCodes: nil
        )

        expect(self.pairs(result)).to(equal([("$rc_annual", "promo_a")]))
    }

    // Mirrors the intro case: a packageless workflow step (empty `paywallPackageInfos`) inherits packages,
    // and the inherited promo offer code must be carried so `promo_offer_condition` can resolve.
    func testUsesInheritedPromoCodesWhenScreenHasNoPackageComponents() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [],
            workflowPackages: [annual, monthly],
            workflowPromoOfferProductCodes: ["$rc_annual": "promo_a"]
        )

        expect(self.pairs(result)).to(equal([("$rc_annual", "promo_a"), ("$rc_monthly", nil)]))
    }

    func testKeepsOnScreenInfoAndAppendsInheritedExtras() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [(annual, "screen_a")],
            workflowPackages: [annual, monthly],
            workflowPromoOfferProductCodes: ["$rc_annual": "wf_a", "$rc_monthly": "wf_m"]
        )

        // On-screen info wins for $rc_annual; only the missing $rc_monthly is appended.
        expect(self.pairs(result)).to(equal([("$rc_annual", "screen_a"), ("$rc_monthly", "wf_m")]))
    }

    func testDeduplicatesDuplicatesWithinPaywallPackageInfos() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [(annual, "promo_a"), (annual, "promo_a2")],
            workflowPackages: nil,
            workflowPromoOfferProductCodes: nil
        )

        // First occurrence wins; the duplicate is dropped.
        expect(self.pairs(result)).to(equal([("$rc_annual", "promo_a")]))
    }

    // A package can appear in several package components (a default row, a promo row, a
    // "show all plans" sheet). Only one of them carries `apple_promo_offer_product_code`, and it is
    // not necessarily the first in document order. Deduplicating by package must not throw that code
    // away, or `promo_offer` overrides silently never resolve for the product.
    // Same code loss as the duplicate case, but across the on-screen/inherited boundary: an
    // on-screen placement with no code used to shadow the inherited workflow code entirely.
    func testInheritedPromoCodeFillsInWhenOnScreenPlacementHasNone() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [(annual, nil)],
            workflowPackages: [annual],
            workflowPromoOfferProductCodes: ["$rc_annual": "wf_a"]
        )

        expect(self.pairs(result)).to(equal([("$rc_annual", "wf_a")]))
    }

    func testKeepsPromoCodeFromLaterDuplicateWhenFirstOccurrenceHasNone() {
        let result = PaywallsV2View.promoEligibilityPackageInfos(
            paywallPackageInfos: [(annual, nil), (annual, "promo_a"), (annual, nil)],
            workflowPackages: nil,
            workflowPromoOfferProductCodes: nil
        )

        expect(self.pairs(result)).to(equal([("$rc_annual", "promo_a")]))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class ShouldTrackPaywallEventsTests: TestCase {

    func testStandalonePaywallAlwaysReports() {
        // Standalone paywalls have no workflow screen_type and must keep reporting impressions.
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: nil,
            workflowScreenType: nil,
            isSingleStepFallback: false
        )) == true
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: nil,
            workflowScreenType: ["survey"],
            isSingleStepFallback: false
        )) == true
    }

    func testWorkflowPaywallStepReports() {
        // A step tagged as a paywall reports regardless of whether it is the fallback step.
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: [WorkflowScreenType.paywall],
            isSingleStepFallback: false
        )) == true
    }

    func testWorkflowUntaggedStepFallsBackToSingleStepFallback() {
        // Untagged workflows (nil screen_type, e.g. a backend that has not rolled out screen analytics)
        // fall back to the structural rule: only the singleStepFallbackId step reports.
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: nil,
            isSingleStepFallback: true
        )) == true
        // Untagged and not the fallback step → suppressed. This also covers the owner-confirmed case of a
        // workflow with no `singleStepFallbackId` at all: `WorkflowPaywallView` derives `isSingleStepFallback`
        // as `stepId == singleStepFallbackId`, which is `false` for every step when the optional fallback id
        // is absent, so no paywall events fire on any step (only workflow events).
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: nil,
            isSingleStepFallback: false
        )) == false
    }

    func testWorkflowStepTaggedNonPaywallDoesNotReport() {
        // A tagged step without `paywall` is suppressed even when it is the fallback step.
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: [],
            isSingleStepFallback: true
        )) == false
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: true,
            workflowScreenType: ["survey"],
            isSingleStepFallback: false
        )) == false
    }

    func testInactiveWorkflowPageGatedBySameRule() {
        // `isActiveWorkflowPage == false` is still a workflow page; the screen_type rule applies.
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: false,
            workflowScreenType: [WorkflowScreenType.paywall],
            isSingleStepFallback: false
        )) == true
        expect(PaywallsV2View.shouldTrackPaywallEvents(
            isActiveWorkflowPage: false,
            workflowScreenType: ["survey"],
            isSingleStepFallback: false
        )) == false
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class ApplyingWorkflowAttributionTests: TestCase {

    private func makeData(workflowId: String? = nil, stepId: String? = nil) -> PaywallEvent.Data {
        PaywallEvent.Data(
            paywallIdentifier: "paywall-abc",
            offeringIdentifier: "offering-1",
            paywallRevision: 1,
            sessionID: .init(),
            displayMode: .fullScreen,
            localeIdentifier: "en_US",
            darkMode: false,
            workflowId: workflowId,
            stepId: stepId
        )
    }

    // A workflow paywall step's purchase attribution must carry the workflow, step, and traversal.
    func testStampsWorkflowAndStepIdOnWorkflowStep() {
        let result = PaywallsV2View.applyingWorkflowAttribution(
            to: self.makeData(),
            workflowId: "wf_test",
            stepId: "step_1",
            traceId: "trace_1"
        )

        expect(result.workflowId) == "wf_test"
        expect(result.stepId) == "step_1"
        expect(result.traceId) == "trace_1"
    }

    // Standalone paywalls (and untagged steps with no IDs) carry no attribution, so the post-receipt
    // body omits presented_workflow_id/step_id rather than sending stale values.
    func testLeavesAttributionNilForStandalonePaywall() {
        let result = PaywallsV2View.applyingWorkflowAttribution(
            to: self.makeData(workflowId: "stale", stepId: "stale"),
            workflowId: nil,
            stepId: nil,
            traceId: nil
        )

        expect(result.workflowId).to(beNil())
        expect(result.stepId).to(beNil())
        expect(result.traceId).to(beNil())
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
final class WorkflowComponentInteractionLoggerTests: TestCase {

    private static let interactionData = PaywallEvent.ComponentInteractionData(
        componentType: .text,
        componentName: "link_copy",
        componentValue: "navigate_to_url"
    )

    func testNonPaywallStepGetsFlowOnlyLogger() {
        var factoryInvoked = false
        var flowOnlyLoggerInvocations = 0
        let flowOnlyLogger = ComponentInteractionLogger { _ in
            flowOnlyLoggerInvocations += 1
            return false
        }
        let logger = PaywallsV2View.componentInteractionLogger(
            tracksPaywallEvents: false,
            flowOnlyLogger: flowOnlyLogger
        ) {
            factoryInvoked = true
            return ComponentInteractionLogger { _ in true }
        }

        expect(logger(Self.interactionData)) == false
        expect(factoryInvoked) == false
        expect(flowOnlyLoggerInvocations) == 1
    }

    func testPaywallStepGetsRealLogger() async throws {
        let tracker = PaywallEventTracker(
            purchases: MockPurchases(
                purchase: { _, _, _ in
                    (transaction: nil, customerInfo: TestData.customerInfo, userCancelled: false)
                },
                restorePurchases: { TestData.customerInfo },
                trackEvent: { _ in },
                customerInfo: { TestData.customerInfo }
            ),
            eventDispatcher: PaywallEventTrackerTestDispatcher.value
        )
        let eventData: PaywallEvent.Data = .init(
            offering: TestData.offeringWithIntroOffer,
            paywall: TestData.paywallWithIntroOffer,
            sessionID: .init(),
            displayMode: .fullScreen,
            locale: .init(identifier: "en_US"),
            darkMode: false,
            source: nil
        )
        tracker.trackPaywallImpression(eventData)

        let logger = PaywallsV2View.componentInteractionLogger(
            tracksPaywallEvents: true,
            flowOnlyLogger: ComponentInteractionLogger()
        ) {
            tracker.componentInteractionLogger(sessionID: eventData.sessionIdentifier)
        }

        // A paywall step uses the real session-bound logger, which reports the interaction.
        expect(logger(Self.interactionData)) == true

        await Task(priority: .low) {
            await Task.yield()
        }.value
    }

}

#endif
