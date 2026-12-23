//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallTestFixtures.swift
//
//  Created by Antonio Pallares.

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

/// Workflow builders and gate helpers shared by the host-less `RevenueCatUITests` and `RevenueCatUIHostedTests`.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
protocol WorkflowPaywallTestFixtures {}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension WorkflowPaywallTestFixtures {

    typealias PackageSpec = (id: String, isDefault: Bool)

    static func workflowStepJSON(
        id: String,
        screenId: String,
        componentId: String,
        actionJSON: String = #"{ "type": "step", "step_id": "step_terminal" }"#
    ) -> String {
        return """
        "\(id)": {
            "id": "\(id)",
            "type": "screen",
            "screen_id": "\(screenId)",
            "triggers": [{
                "name": "Continue",
                "type": "on_press",
                "action_id": "continue_action",
                "component_id": "\(componentId)"
            }],
            "trigger_actions": {
                "continue_action": \(actionJSON)
            }
        },
        """
    }

    static func makeContext(
        singleStepFallbackId: String?,
        workflowPackages: [PackageSpec] = [],
        initialScreenJSON: String? = nil,
        initialStepJSON: String? = nil,
        initialStepId: String = "step_initial",
        initialRouteStepId: String? = nil,
        terminalScreenJSON: String? = nil,
        extraOfferings: [Offering] = [],
        entryCheckpointIdentifier: String? = nil
    ) throws -> WorkflowContext {
        let offeringId = "offering_test"
        let workflow = try makeWorkflow(
            singleStepFallbackId: singleStepFallbackId,
            workflowPackages: workflowPackages,
            initialScreenJSON: initialScreenJSON,
            initialStepJSON: initialStepJSON,
            initialStepId: initialStepId,
            initialRouteStepId: initialRouteStepId,
            terminalScreenJSON: terminalScreenJSON,
            offeringId: offeringId
        )
        let packageIdentifiers = Set(workflowPackages.map(\.id)).union([
            TestData.monthlyPackage.identifier,
            TestData.annualPackage.identifier,
            TestData.weeklyPackage.identifier
        ])
        let packages = packageIdentifiers.map { Self.makePackage(identifier: $0, offeringId: offeringId) }
        let offering = Offering(
            identifier: offeringId,
            serverDescription: "Test",
            metadata: [:],
            paywall: nil,
            availablePackages: packages,
            webCheckoutUrl: nil
        )
        var offeringsDict: [String: Offering] = [offeringId: offering]
        for extra in extraOfferings { offeringsDict[extra.identifier] = extra }
        let offerings = Offerings(
            offerings: offeringsDict,
            currentOfferingID: nil,
            placements: nil,
            targeting: nil,
            contents: .init(
                response: .init(
                    currentOfferingId: nil,
                    offerings: [],
                    placements: nil,
                    targeting: nil,
                    uiConfig: nil
                ),
                httpResponseOriginalSource: .mainServer
            ),
            loadedFromDiskCache: false
        )
        return WorkflowContext(
            workflow: workflow,
            uiConfig: PreviewUIConfig.make(),
            offerings: WorkflowOfferings(offerings: offerings, developerProvidedOffering: nil),
            initialOffering: offering,
            presentedOfferingContext: nil,
            checkpointIdentifier: entryCheckpointIdentifier
        )
    }

    static func makeWorkflow(
        singleStepFallbackId: String?,
        workflowPackages: [PackageSpec],
        initialScreenJSON customInitialScreenJSON: String? = nil,
        initialStepJSON customInitialStepJSON: String? = nil,
        initialStepId: String = "step_initial",
        initialRouteStepId: String? = nil,
        terminalScreenJSON customTerminalScreenJSON: String? = nil,
        offeringId: String
    ) throws -> PublishedWorkflow {
        let workflowStepIdJSON = singleStepFallbackId.map { "\"single_step_fallback_id\": \"\($0)\"," } ?? ""
        let initialScreenJSON = customInitialScreenJSON
            ?? makeScreenJSON(packages: [], offeringId: offeringId)
        let initialStepJSON = customInitialStepJSON
            ?? "\"step_initial\": { \"id\": \"step_initial\", \"type\": \"screen\", "
                + "\"screen_id\": \"screen_initial\" },"

        let terminalStepJSON: String
        let terminalScreenJSON: String
        if let fallbackId = singleStepFallbackId {
            terminalStepJSON = """
            "\(fallbackId)": { "id": "\(fallbackId)", "type": "screen", "screen_id": "screen_terminal" },
            """
            let screenJSON = customTerminalScreenJSON
                ?? makeScreenJSON(packages: workflowPackages, offeringId: offeringId)
            terminalScreenJSON = """
            "screen_terminal": \(screenJSON),
            """
        } else {
            terminalStepJSON = ""
            terminalScreenJSON = ""
        }

        let initialTriggerJSON = initialRouteStepId.map {
            """
            "initial_trigger": { "type": "branch",
              "routes": [{"audience_id": "aud_a", "step_id": "\($0)"}],
              "fallback_step_id": "\(initialStepId)" },
            """
        } ?? ""

        let json = """
        {
          "id": "wf_test",
          "display_name": "Test",
          "initial_step_id": "\(initialStepId)",
          \(initialTriggerJSON)
          \(workflowStepIdJSON)
          "steps": {
            \(initialStepJSON)
            \(terminalStepJSON)
            "step_placeholder": { "id": "step_placeholder", "type": "screen" }
          },
          "screens": {
            "screen_initial": \(initialScreenJSON),
            \(terminalScreenJSON)
            "screen_placeholder": \(makeScreenJSON(packages: [], offeringId: offeringId))
          },
          "ui_config": {
            "app": { "colors": {}, "fonts": {} },
            "localizations": {}
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        return try JSONDecoder.default.decode(PublishedWorkflow.self, from: data)
    }

    static func makeContext(workflowJSON: String, traceId: String? = nil) throws -> WorkflowContext {
        let offeringId = "offering_test"
        let data = try XCTUnwrap(workflowJSON.data(using: .utf8))
        let workflow = try JSONDecoder.default.decode(PublishedWorkflow.self, from: data)

        let packages = [
            makePackage(identifier: TestData.annualPackage.identifier, offeringId: offeringId),
            makePackage(identifier: TestData.monthlyPackage.identifier, offeringId: offeringId)
        ]
        let offering = Offering(
            identifier: offeringId,
            serverDescription: "Test",
            metadata: [:],
            paywall: nil,
            availablePackages: packages,
            webCheckoutUrl: nil
        )
        let offerings = Offerings(
            offerings: [offeringId: offering],
            currentOfferingID: nil,
            placements: nil,
            targeting: nil,
            contents: .init(
                response: .init(
                    currentOfferingId: nil,
                    offerings: [],
                    placements: nil,
                    targeting: nil,
                    uiConfig: nil
                ),
                httpResponseOriginalSource: .mainServer
            ),
            loadedFromDiskCache: false
        )
        return WorkflowContext(
            workflow: workflow,
            uiConfig: PreviewUIConfig.make(),
            offerings: WorkflowOfferings(offerings: offerings, developerProvidedOffering: nil),
            initialOffering: offering,
            presentedOfferingContext: nil,
            traceId: traceId
        )
    }

    static func makeScreenJSON(
        packages: [PackageSpec] = [],
        offeringId: String = "offering_test",
        extraKeysJSON: String = ""
    ) -> String {
        let componentsJSON = packages
            .map { packageComponentJSON(id: $0.id, isDefault: $0.isDefault) }
            .joined(separator: ",")
        let extraKeys = extraKeysJSON.isEmpty ? "" : ",\n    \(extraKeysJSON)"
        return """
        {
            "template_name": "template_v2",
            "asset_base_url": "https://assets.pawwalls.com",
            "revision": 1,
            "default_locale": "en_US",
            "components_localizations": {},
            "offering_identifier": "\(offeringId)",
            "components_config": {
                "base": {
                    "stack": \(stackJSON(components: "[\(componentsJSON)]")),
                    "background": {
                        "type": "color",
                        "value": { "light": { "type": "hex", "value": "#220000ff" } }
                    }
                }
            }\(extraKeys)
        }
        """
    }

    static func packageComponentJSON(id: String, isDefault: Bool) -> String {
        return """
        {
            "type": "package",
            "packageId": "\(id)",
            "isSelectedByDefault": \(isDefault),
            "stack": \(stackJSON(components: "[]"))
        }
        """
    }

    static func stackJSON(components: String) -> String {
        return """
        {
            "type": "stack",
            "components": \(components),
            "dimension": {
                "type": "vertical",
                "alignment": "center",
                "distribution": "center"
            },
            "size": {
                "width": { "type": "fill" },
                "height": { "type": "fill" }
            },
            "margin": {},
            "padding": {},
            "spacing": 0
        }
        """
    }

    static func makePackage(identifier: String, offeringId: String) -> Package {
        let sourcePackage: Package

        switch identifier {
        case TestData.annualPackage.identifier:
            sourcePackage = TestData.annualPackage
        case TestData.weeklyPackage.identifier:
            sourcePackage = TestData.weeklyPackage
        default:
            sourcePackage = TestData.monthlyPackage
        }

        return Package(
            identifier: identifier,
            packageType: .custom,
            storeProduct: sourcePackage.storeProduct,
            offeringIdentifier: offeringId,
            webCheckoutUrl: nil
        )
    }

    static func hardGating(_ entitlements: String...) -> String {
        let identifiers = entitlements.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"type":"hard","entitlement_identifiers":[\#(identifiers)]}"#
    }

    /// Two steps: `step_a` (triggers `step_b` from `continue_button`) and `step_b`. `nil` gating means ungated.
    static func makeNavigationContext(
        nextOffering: Offering,
        actionJSON: String = #"{ "type": "step", "step_id": "step_terminal" }"#,
        entryCheckpointIdentifier: String? = nil
    ) throws -> WorkflowContext {
        let buttonJSON = """
        { "type": "button", "id": "continue_button",
          "action": { "type": "close_workflow", "use_native_if_possible": true },
          "stack": \(Self.stackJSON(components: "[]")) }
        """
        let screenJSON = Self.makeScreenJSON().replacingOccurrences(
            of: Self.stackJSON(components: "[]"), with: Self.stackJSON(components: "[\(buttonJSON)]")
        )
        return try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialScreenJSON: screenJSON,
            initialStepJSON: Self.workflowStepJSON(
                id: "step_initial", screenId: "screen_initial",
                componentId: "continue_button", actionJSON: actionJSON
            ),
            terminalScreenJSON: Self.makeScreenJSON(offeringId: nextOffering.identifier),
            extraOfferings: [nextOffering], entryCheckpointIdentifier: entryCheckpointIdentifier
        )
    }

    static func makeGatedContext(
        firstGating: String? = nil,
        secondGating: String? = nil,
        includeNativeNavigationButtons: Bool = false,
        initialBranch: Bool = false
    ) throws -> WorkflowContext {
        func paramValues(_ gating: String?) -> String {
            return gating.map { #""param_values": {"gating": \#($0)},"# } ?? ""
        }
        var screenJSON = makeScreenJSON(packages: [], offeringId: "offering_test")
        if includeNativeNavigationButtons {
            let actions = [("continue_button", "navigate_back"), ("close_button", "close_workflow")]
            let buttons = actions.map { name, action in
                return """
                {"type":"button", "id":"\(name)", "name":"\(name)",
                 "action":{"type":"\(action)", "use_native_if_possible":true},
                 "stack":\(stackJSON(components: "[]"))}
                """
            }.joined(separator: ",")
            screenJSON = screenJSON.replacingOccurrences(
                of: "\"components\": []", with: "\"components\": [\(buttons)]"
            )
        }
        let initialTrigger = initialBranch
            ? """
            "initial_trigger": {"type":"branch", "routes":[{"audience_id":"aud_a", "step_id":"step_a"}],
                                "fallback_step_id":"step_a"},
            """
            : ""
        return try makeContext(workflowJSON: """
        {
          \(initialTrigger)
          "id": "wf_gate_test",
          "display_name": "Gate Test",
          "initial_step_id": "step_a",
          "single_step_fallback_id": "step_a",
          "steps": {
            "step_a": {
              \(paramValues(firstGating))
              "id": "step_a",
              "type": "screen",
              "screen_id": "screen_a",
              "triggers": [{
                "name": "Continue",
                "type": "on_press",
                "action_id": "continue_action",
                "component_id": "continue_button"
              }],
              "trigger_actions": {
                "continue_action": { "type": "step", "step_id": "step_b" }
              }
            },
            "step_b": {
              \(paramValues(secondGating))
              "id": "step_b",
              "type": "screen",
              "screen_id": "screen_b"
            }
          },
          "screens": {
            "screen_a": \(screenJSON),
            "screen_b": \(screenJSON)
          },
          "ui_config": {
            "app": { "colors": {}, "fonts": {} },
            "localizations": {}
          }
        }
        """)
    }

}

#if !os(watchOS) && !os(macOS)

/// Records what a checkpoint presenter would observe from a gated workflow, and drives purchases and restores
/// whose customer info the test chooses.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class WorkflowGateHarness: @unchecked Sendable {

    @MainActor lazy var gateController = CheckpointWorkflowGateController()
    let dismissals: Atomic<Int> = .init(0)
    let paywallEvents: Atomic<[PaywallEvent]> = .init([])
    let workflowEvents: Atomic<[WorkflowEvent]> = .init([])

    let purchaseHandler: PurchaseHandler
    let operationCustomerInfo: Atomic<CustomerInfo>
    let callbacks: Atomic<[String]> = .init([])

    init(
        activeEntitlements: Set<String>,
        operationEntitlements: [String] = [],
        gateRead: (@Sendable () async throws -> CustomerInfo)? = nil
    ) throws {
        let gateCustomerInfo = try CheckpointTestFixtures.customerInfo(activeEntitlements: Array(activeEntitlements))
        let operationCustomerInfo = Atomic(try CheckpointTestFixtures.customerInfo(
            activeEntitlements: operationEntitlements
        ))
        self.operationCustomerInfo = operationCustomerInfo
        let paywallEvents = self.paywallEvents
        let workflowEvents = self.workflowEvents
        let purchases = MockPurchases { _, _, _ in
            return (transaction: StoreTransaction(MockStoreTransaction()),
                    customerInfo: operationCustomerInfo.value, userCancelled: false)
        } restorePurchases: {
            return operationCustomerInfo.value
        } trackEvent: { event in
            paywallEvents.modify { $0.append(event) }
        } customerInfo: {
            return try await gateRead?() ?? gateCustomerInfo
        }
        purchases.trackWorkflowEventBlock = { event in
            workflowEvents.modify { $0.append(event) }
        }
        self.purchaseHandler = PurchaseHandler(
            purchases: purchases,
            resolveBranch: { branch, _, _ in branch.fallbackStepId },
            eventTracker: .init(purchases: purchases, eventDispatcher: PaywallEventTrackerTestDispatcher.value),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }

    @MainActor
    func host(_ context: WorkflowContext) -> some View {
        return GatedWorkflowHost(
            purchaseHandler: self.purchaseHandler,
            context: context,
            gateController: self.gateController,
            onDismiss: { [dismissals, callbacks] in
                callbacks.modify { $0.append("dismiss") }
                dismissals.modify { $0 += 1 }
            }
        )
    }

    @MainActor
    func view(_ context: WorkflowContext) -> WorkflowPaywallView {
        return WorkflowPaywallView(
            context: context,
            purchaseHandler: self.purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: { [dismissals, callbacks] in
                callbacks.modify { $0.append("dismiss") }
                dismissals.modify { $0 += 1 }
            },
            checkpointGateController: self.gateController
        )
    }

    @MainActor
    func waitUntilPresented() async {
        await expect(self.paywallEvents.value).toEventually(containElementSatisfying {
            if case .impression = $0 { return true }
            return false
        })
    }

    @MainActor
    func restore() async throws {
        let (customerInfo, success) = try await self.purchaseHandler.restorePurchases()
        self.purchaseHandler.setRestored(customerInfo, success: success)
    }

}

/// Mirrors the observing parent `PaywallView` provides in production.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct GatedWorkflowHost: View {

    @ObservedObject var purchaseHandler: PurchaseHandler
    let context: WorkflowContext
    let gateController: CheckpointWorkflowGateController?
    let onDismiss: () -> Void

    var body: some View {
        WorkflowPaywallView(
            context: self.context,
            purchaseHandler: self.purchaseHandler,
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false,
            displayCloseButton: false,
            promoOfferCache: nil,
            onDismiss: self.onDismiss,
            checkpointGateController: self.gateController
        )
    }

}

#if os(iOS)

@available(iOS 15.0, *)
extension WorkflowPaywallTestFixtures {

    // Before iOS 26, a test window without a scene never forwards UIKit appearance changes to SwiftUI:
    // removing, covering, or swapping out the hosting controller does not trigger `onDisappear`, and the only
    // way to trigger it is to remove the view from the SwiftUI tree, which discards the state reappearance needs.
    static func hostingControllerReappearanceWorksOrSkipTest() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("Hiding a hosting controller does not trigger SwiftUI's onDisappear before iOS 26")
        }
    }

    @MainActor
    func assertOperationCompletingWhileHiddenPassesAfterReappearance(
        isRestore: Bool,
        closesBeforeHiding: Bool = false,
        hidesInCompletionCallback: Bool = false
    ) async throws {
        let harness = try WorkflowGateHarness(activeEntitlements: [], operationEntitlements: ["pro"])
        let coordinator = NativePaywallCloseCoordinator()
        let hidePresentation = Atomic<(@MainActor @Sendable () -> Void)?>(nil)
        let appearances = Atomic(0)
        let disappearances = Atomic(0)
        let controller = UIHostingController(rootView: harness.host(
            try Self.makeGatedContext(
                firstGating: Self.hardGating("pro"), includeNativeNavigationButtons: closesBeforeHiding
            )
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        .onPurchaseCompleted { _ in
            harness.callbacks.modify { $0.append("purchase") }
            if hidesInCompletionCallback { MainActor.assumeIsolated { hidePresentation.value?() } }
        }
        .onRestoreCompleted { _ in harness.callbacks.modify { $0.append("restore") } }
        .onAppear { appearances.modify { $0 += 1 } }
        .onDisappear { disappearances.modify { $0 += 1 } })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            hidePresentation.set(nil)
            window.isHidden = true
            window.rootViewController = nil
        }
        hidePresentation.set {
            controller.beginAppearanceTransition(false, animated: false)
            controller.view.removeFromSuperview()
            controller.endAppearanceTransition()
        }
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        await harness.waitUntilPresented()
        if closesBeforeHiding {
            await expect(coordinator.actions.contains { $0.isWorkflowClose }).toEventually(beTrue())
            try await XCTUnwrap(coordinator.actions.first { $0.isWorkflowClose }).perform()
        }

        if !hidesInCompletionCallback {
            hidePresentation.value?()
            await expect(disappearances.value).toEventually(equal(1))
        }

        if isRestore {
            try await harness.restore()
        } else {
            try await harness.purchaseHandler.purchase(package: TestData.annualPackage)
        }
        await expect(disappearances.value).toEventually(equal(1))
        expect(harness.dismissals.value) == (closesBeforeHiding ? 1 : 0)

        controller.beginAppearanceTransition(true, animated: false)
        window.addSubview(controller.view)
        window.layoutIfNeeded()
        controller.endAppearanceTransition()
        await expect(appearances.value).toEventually(equal(2))
        if closesBeforeHiding {
            await expect(harness.dismissals.value).toNever(
                beGreaterThan(closesBeforeHiding ? 1 : 0), until: .milliseconds(500)
            )
            expect(harness.gateController.status) == .notPassed
        } else {
            await expect(harness.dismissals.value).toEventually(equal(1))
            expect(harness.gateController.status) == .passed
            expect(harness.callbacks.value) == [isRestore ? "restore" : "purchase", "dismiss"]
        }
    }

}

#endif // os(iOS)

#endif // !os(watchOS) && !os(macOS)

#endif // !os(tvOS)
