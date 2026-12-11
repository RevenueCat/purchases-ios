//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPresenterTestFixtures.swift
//
//  Created by Antonio Pallares.

@_spi(Internal) @testable import RevenueCat
@_spi(InviteOnlyCheckpointsApi) @_spi(Internal) @testable import RevenueCatUI
import XCTest

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

/// Checkpoint workflow builders shared by the host-less `RevenueCatUITests` and `RevenueCatUIHostedTests`.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
protocol WorkflowPresenterTestFixtures {}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
extension WorkflowPresenterTestFixtures {

    static func renderablePresentation(
        customVariables: [String: CustomVariableValue],
        tracksPaywall: Bool = false,
        errorPresentationHandler: @escaping ErrorPresentationHandler = { _, completion in
            completion.complete()
        }
    ) throws -> WorkflowPresentationRequest {
        let resolvedWorkflow = self.workflow()
        let screen = WorkflowScreen(
            name: nil,
            templateName: "test",
            assetBaseURL: try XCTUnwrap(URL(string: "https://assets.revenuecat.com")),
            componentsConfig: try self.componentsConfig(),
            componentsLocalizations: [:],
            defaultLocale: "en_US",
            offeringIdentifier: "offering-id"
        )
        let workflow = PublishedWorkflow(
            id: "workflow-id",
            displayName: "Test",
            initialStepId: "step-id",
            singleStepFallbackId: tracksPaywall ? "step-id" : nil,
            steps: ["step-id": makeRestoreStep(id: "step-id", type: "screen", screenId: "screen-id")],
            screens: ["screen-id": screen]
        )
        return WorkflowPresentationRequest(
            checkpointIdentifier: "test_checkpoint",
            workflow: ResolvedCheckpointWorkflow(
                workflow: workflow,
                uiConfig: resolvedWorkflow.uiConfig,
                offerings: resolvedWorkflow.offerings
            ),
            customVariables: customVariables,
            presentationMode: .modalSheet,
            initialActiveEntitlementIdentifiers: [],
            errorPresentationHandler: errorPresentationHandler,
            presentationContext: nil,
            onFlowEvent: nil
        )
    }

    static func componentsConfig() throws -> PaywallComponentsData.ComponentsConfig {
        let json = """
        {
          "base": {
            "stack": {
              "type": "stack",
              "components": [],
              "dimension": { "type": "vertical", "alignment": "center", "distribution": "center" },
              "size": { "width": { "type": "fill" }, "height": { "type": "fill" } },
              "padding": { "top": 0, "bottom": 0, "leading": 0, "trailing": 0 },
              "margin": { "top": 0, "bottom": 0, "leading": 0, "trailing": 0 }
            },
            "background": {
              "type": "color",
              "value": { "light": { "type": "hex", "value": "#FFFFFF" } }
            }
          }
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        return try JSONDecoder.default.decode(PaywallComponentsData.ComponentsConfig.self, from: data)
    }

    static func workflow(
        offerings: [Offering]? = nil,
        referencedOfferingIdentifiers: [String] = ["offering-id"]
    ) -> ResolvedCheckpointWorkflow {
        let steps = referencedOfferingIdentifiers.enumerated().map { index, identifier in
            let stepID = index == 0 ? "step-id" : "step-\(index)"
            let step = makeRestoreStep(
                id: stepID, type: "screen", screenId: nil,
                paramValues: ["offering_identifier": .string(identifier)]
            )
            return (stepID, step)
        }
        let workflow = PublishedWorkflow(
            id: "workflow-id",
            displayName: "Test",
            initialStepId: "step-id",
            singleStepFallbackId: nil,
            steps: Dictionary(uniqueKeysWithValues: steps),
            screens: [:]
        )
        let offering = makeRestoreOffering()
        return ResolvedCheckpointWorkflow(
            workflow: workflow,
            uiConfig: .empty,
            offerings: .preview(offerings: offerings ?? [offering])
        )
    }

}

let restoreProductEntitlementMapping = ["monthly": ["pro"]]

func makeRestoreStep(
    id: String,
    type: String,
    screenId: String?,
    paramValues: [String: AnyDecodable] = [:]
) -> WorkflowStep {
    var step = WorkflowStep(id: id, type: type, screenId: screenId)
    step.paramValues = paramValues
    return step
}

func makeRestoreOffering(
    identifier: String = "offering-id",
    productIdentifier: String = "monthly",
    installmentsInfo: InstallmentsInfo? = nil
) -> Offering {
    let product = TestStoreProduct(
        localizedTitle: productIdentifier, price: 1.99, currencyCode: "USD", localizedPriceString: "$1.99",
        productIdentifier: productIdentifier, productType: .nonConsumable, localizedDescription: productIdentifier,
        locale: Locale(identifier: "en_US"),
        installmentsInfo: installmentsInfo
    ).toStoreProduct()
    return Offering(
        identifier: identifier, serverDescription: "Test offering",
        availablePackages: [Package(identifier: "monthly", packageType: .monthly, storeProduct: product,
                                    offeringIdentifier: identifier, webCheckoutUrl: nil)],
        webCheckoutUrl: nil
    )
}

#endif
