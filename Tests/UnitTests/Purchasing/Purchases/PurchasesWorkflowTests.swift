//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchasesWorkflowTests.swift
//
//  Created by RevenueCat.

import Nimble
import XCTest

@testable @_spi(Internal) import RevenueCat

/// `Purchases.workflow(forOfferingIdentifier:)` reads through `WorkflowManager`/`WorkflowsConfigProvider`
/// off `RemoteConfigManager` now, not a dedicated `WorkflowsAPI` backend call.
class PurchasesWorkflowTests: BasePurchasesTests {

    func testWorkflowForOfferingIdentifierThrowsWhenOfferingHasNoWorkflow() async throws {
        self.setupPurchases()

        // The `workflows` topic has synced, but no item maps to the "default" offering (its item carries
        // no matching `offeringIdentifier`). With no mapping, resolution fails fast with a distinct
        // `offeringHasNoWorkflow` and does NOT attempt a fetch by offering id — the prior lazy
        // offering-id-as-workflow-key behavior was dropped to match purchases-android #3760.
        self.mockRemoteConfigManager.stubbedTopics[.workflows] = ["default": .init(blobRef: "default", content: [:])]
        self.mockRemoteConfigManager.stubbedBlobData[.workflows] = ["default": try Self.workflowJSON(id: "default")]

        do {
            _ = try await self.purchases.workflow(forOfferingIdentifier: "default")
            fail("Expected workflow(forOfferingIdentifier:) to throw")
        } catch {
            expect(error as? BackendError) == .unexpectedBackendResponse(
                .offeringHasNoWorkflow(offeringId: "default"),
                extraContext: nil,
                .init(file: "", function: "", line: 0)
            )
        }

        // Failed fast on the missing mapping: no workflow blob was fetched.
        let requestedWorkflowKeys = self.mockRemoteConfigManager.invokedBlobDataParameters
            .filter { $0.topic == .workflows }
            .map(\.itemKey)
        expect(requestedWorkflowKeys).to(beEmpty())
    }

    func testPresentationResolvesMappingAfterRefreshWithoutLoadingBody() async throws {
        self.setupPurchases()
        let config = try XCTUnwrap(self.mockRemoteConfigManager)
        config.hasInFlightRefresh = true
        config.stubbedTopics[.workflows] = ["wf-old": .init(content: ["offering_identifier": "old"])]
        let waits = Atomic<Int>(0)
        config.onInFlightRefreshWait = { [weak config] in
            waits.modify { $0 += 1 }
            config?.stubbedTopics[.workflows]?["wf-new"] = .init(
                blobRef: "new-ref", content: ["offering_identifier": "new"]
            )
            config?.configGeneration += 1
        }

        let first = try await self.purchases.workflowIDForPresentation(offeringID: "new")
        XCTAssertEqual(first, "wf-new")
        XCTAssertEqual(waits.value, 1)
        XCTAssertFalse(config.invokedBlobDataParameters.contains { $0.topic == .workflows })

        let next = try await self.purchases.workflowIDForPresentation(offeringID: "new")
        XCTAssertEqual(next, first)
        XCTAssertEqual(waits.value, 1)
    }

    func testMissingMappingOnlyWaitsForPresentationAndOnlyOnce() async throws {
        self.setupPurchases()
        let config = try XCTUnwrap(self.mockRemoteConfigManager)
        config.stubbedTopics[.workflows] = [:]
        let waits = Atomic<Int>(0)
        config.onInFlightRefreshWait = { waits.modify { $0 += 1 } }

        config.hasInFlightRefresh = true
        do {
            _ = try await self.purchases.workflow(forOfferingIdentifier: "missing")
            XCTFail("Expected an unmapped offering")
        } catch {
            XCTAssertTrue(error.isOfferingWithoutWorkflowError)
        }
        expect(waits.value) == 0

        do {
            _ = try await self.purchases.workflowIDForPresentation(offeringID: "missing")
            XCTFail("Expected an unmapped offering")
        } catch {
            XCTAssertTrue(error.isOfferingWithoutWorkflowError)
        }
        expect(waits.value) == 1
    }

    func testCancelledWorkflowLookupDoesNotFallBackToDefaultPaywall() async throws {
        self.setupPurchases()
        let config = try XCTUnwrap(self.mockRemoteConfigManager)
        config.stubbedTopics[.workflows] = [:]
        let started = self.expectation(description: "Reading the workflow mapping")
        let read: Atomic<CheckedContinuation<Void, Never>?> = nil
        config.onCachedTopicRead = { topic in
            guard topic == .workflows else { return }
            await withCheckedContinuation { continuation in
                read.set(continuation)
                started.fulfill()
            }
        }
        let lookup = Task {
            try await self.purchases.workflowIDForPresentation(offeringID: "missing")
        }
        await self.fulfillment(of: [started], timeout: 1)
        lookup.cancel()
        read.value?.resume()
        do {
            _ = try await lookup.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    // MARK: - Helpers

    private static func workflowJSON(id: String) throws -> Data {
        let json = """
        {
          "id": "\(id)",
          "display_name": "Test",
          "initial_step_id": "step_1",
          "steps": {
            "step_1": { "id": "step_1", "type": "screen", "screen_id": "screen_1" }
          },
          "screens": {
            "screen_1": {
              "template_name": "tmpl",
              "asset_base_url": "https://assets.revenuecat.com",
              "default_locale": "en_US",
              "components_localizations": {},
              "components_config": {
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
              },
              "offering_identifier": "default"
            }
          }
        }
        """
        return try XCTUnwrap(json.data(using: .utf8))
    }

}
