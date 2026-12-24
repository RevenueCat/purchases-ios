//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallViewConfigurationTests.swift
//

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PaywallViewConfigurationTests: TestCase {

#if !os(tvOS)
    func testWorkflowPresentationErrorHandlerIsRetained() {
        let expectedError = NSError(domain: "test", code: 1)
        var receivedError: NSError?
        let configuration = PaywallViewConfiguration(
            content: .defaultOffering,
            purchaseHandler: .default(),
            workflowPresentationErrorHandler: { error, _ in receivedError = error }
        )

        configuration.workflowPresentationErrorHandler?(expectedError, .endFlow)

        expect(receivedError) === expectedError
    }

    func testCachedInitialOfferingReturnsNilForWorkflowContentWhenRemoteConfigEnabledWithoutCachedWorkflow() {
        let cachedOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.cachedOfferings = Self.createOfferings(
            [cachedOffering],
            currentOfferingID: cachedOffering.identifier
        )

        expect(handler.cachedInitialOffering(
            for: .offering(cachedOffering),
            remoteConfigEnabled: true
        )).to(beNil())
        expect(handler.cachedInitialOffering(
            for: .defaultOffering,
            remoteConfigEnabled: true
        )).to(beNil())
        expect(handler.cachedInitialOffering(
            for: .offeringIdentifier(cachedOffering.identifier, presentedOfferingContext: nil),
            remoteConfigEnabled: true
        )).to(beNil())
    }

    func testCachedInitialPaywallViewDataReturnsLegacyOfferingWhenRemoteConfigEnabled() {
        let cachedOffering = TestData.offeringWithNoIntroOffer
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.cachedOfferings = Self.createOfferings(
            [cachedOffering],
            currentOfferingID: cachedOffering.identifier
        )

        let result = handler.cachedInitialPaywallViewData(
            for: .defaultOffering,
            remoteConfigEnabled: true
        )

        expect(result?.offering.identifier) == cachedOffering.identifier
        expect(result?.workflowContext).to(beNil())
    }

    func testCachedInitialOfferingUsesCachedOfferingsWhenRemoteConfigDisabled() {
        let cachedOffering = TestData.offeringWithNoIntroOffer
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.cachedOfferings = Self.createOfferings(
            [cachedOffering],
            currentOfferingID: cachedOffering.identifier
        )

        expect(handler.cachedInitialOffering(
            for: .offering(cachedOffering),
            remoteConfigEnabled: false
        )) === cachedOffering
        expect(handler.cachedInitialOffering(
            for: .defaultOffering,
            remoteConfigEnabled: false
        )?.identifier) == cachedOffering.identifier
        expect(handler.cachedInitialOffering(
            for: .offeringIdentifier(cachedOffering.identifier, presentedOfferingContext: nil),
            remoteConfigEnabled: false
        )?.identifier) == cachedOffering.identifier
    }

    func testCachedInitialPaywallViewDataUsesCachedOfferingsWhenRemoteConfigDisabled() {
        let cachedOffering = TestData.offeringWithNoIntroOffer
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.cachedOfferings = Self.createOfferings(
            [cachedOffering],
            currentOfferingID: cachedOffering.identifier
        )

        let result = handler.cachedInitialPaywallViewData(
            for: .defaultOffering,
            remoteConfigEnabled: false
        )

        expect(result?.offering.identifier) == cachedOffering.identifier
        expect(result?.workflowContext).to(beNil())
    }

    func testCachedInitialPaywallViewDataUsesProvidedOfferingWithPaywallComponents() throws {
        let (offering, _, handler) = try Self.createOfferingWithPaywallComponentsFixture()

        let result = handler.cachedInitialPaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        expect(result?.offering) === offering
        expect(result?.workflowContext).to(beNil())
    }

    func testCachedInitialPaywallViewDataDoesNotTreatComponentsMarkerAsProvidedPayload() {
        let offering = Self.createOfferingWithPaywallComponentsMarker(identifier: "offering_a")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.cachedOfferings = Self.createOfferings(
            [offering],
            currentOfferingID: offering.identifier
        )

        let result = handler.cachedInitialPaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        expect(result).to(beNil())
    }

    func testResolvePaywallViewDataReturnsNilWorkflowContextWhenRemoteConfigDisabled() async throws {
        let initialOffering = Self.createOffering(identifier: "offering_a")
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings(
                [initialOffering],
                currentOfferingID: initialOffering.identifier
            )
        }
        purchases.workflowBlock = { _ in
            XCTFail("Workflow endpoint should not be fetched when remoteConfigEnabled is false")
            throw ErrorCode.configurationError
        }

        let offeringResult = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: false
        )
        let defaultOfferingResult = try await handler.resolvePaywallViewData(
            for: .defaultOffering,
            remoteConfigEnabled: false
        )
        let offeringIdentifierResult = try await handler.resolvePaywallViewData(
            for: .offeringIdentifier(initialOffering.identifier, presentedOfferingContext: nil),
            remoteConfigEnabled: false
        )

        expect(offeringResult.offering.identifier) == initialOffering.identifier
        expect(offeringResult.workflowContext).to(beNil())
        expect(defaultOfferingResult.offering.identifier) == initialOffering.identifier
        expect(defaultOfferingResult.workflowContext).to(beNil())
        expect(offeringIdentifierResult.offering.identifier) == initialOffering.identifier
        expect(offeringIdentifierResult.workflowContext).to(beNil())
    }

    func testResolvePaywallViewDataReturnsWorkflowContextForWorkflowOfferingContent() async throws {
        // `paywall: nil` marks a non-legacy offering, so the workflow path is taken.
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering, workflowOffering])
        }
        purchases.workflowIDBlock = { offeringID in
            XCTAssertEqual(offeringID, initialOffering.identifier)
            return "wf_test"
        }
        purchases.workflowBlock = { _ in
            return try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == workflowOffering.identifier
        expect(result.offering.internalPaywallComponents).toNot(beNil())
        expect(result.workflowContext?.initialOffering.identifier) == workflowOffering.identifier
        expect(result.workflowContext?.presentedOfferingContext?.offeringIdentifier) == initialOffering.identifier

        let packageContext = try XCTUnwrap(result.offering.availablePackages.first?.presentedOfferingContext)
        expect(packageContext.offeringIdentifier) == initialOffering.identifier
        expect(packageContext.placementIdentifier) == "placement_offering_a"
        expect(packageContext.targetingContext?.revision) == 7
        expect(packageContext.targetingContext?.ruleId) == "targeting_rule_offering_a"
    }

    func testResolvePaywallViewDataUsesCheckpointTraceIDForWorkflowOfferingContent() async throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
            .withPresentedCheckpointIdentifier("app_start", traceID: "hit_trace")
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering, workflowOffering])
        }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result.workflowContext?.traceId) == "hit_trace"
        expect(result.offering.availablePackages.first?.presentedOfferingContext.traceID) == "hit_trace"
    }

    func testResolvePaywallViewDataLeavesTraceIDUnsetForOfferingWithoutCheckpoint() async throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering, workflowOffering])
        }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result.workflowContext).toNot(beNil())
        expect(result.workflowContext?.traceId).to(beNil())
    }

    func testCachedInitialPaywallViewDataReturnsWorkflowContextForCachedWorkflow() throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let cachedWorkflow = try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)

        purchases.cachedOfferings = Self.createOfferings([initialOffering, workflowOffering])
        purchases.cachedWorkflowBlock = { offeringIdentifier in
            expect(offeringIdentifier) == initialOffering.identifier
            return cachedWorkflow
        }
        purchases.workflowBlock = { _ in
            XCTFail("Cached initial data must not use the async workflow path")
            throw ErrorCode.configurationError
        }

        let result = handler.cachedInitialPaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result?.offering.identifier) == workflowOffering.identifier
        expect(result?.offering.internalPaywallComponents).toNot(beNil())
        expect(result?.workflowContext?.initialOffering.identifier) == workflowOffering.identifier
        expect(result?.workflowContext?.presentedOfferingContext?.offeringIdentifier) == initialOffering.identifier
    }

    func testCachedInitialPaywallViewDataUsesCheckpointTraceIDForCachedWorkflow() throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
            .withPresentedCheckpointIdentifier("app_start", traceID: "hit_trace")
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let cachedWorkflow = try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)

        purchases.cachedOfferings = Self.createOfferings([initialOffering, workflowOffering])
        purchases.cachedWorkflowBlock = { _ in cachedWorkflow }

        let result = handler.cachedInitialPaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result?.workflowContext?.traceId) == "hit_trace"
        expect(result?.offering.availablePackages.first?.presentedOfferingContext.traceID) == "hit_trace"
    }

    func testResolvePaywallViewDataUsesPassedOfferingWhenWorkflowStepMatchesItsIdentifier() async throws {
        // The developer passed a modified instance (fewer packages, custom metadata) of a fetched offering.
        let passedOffering = Self.createModifiedOffering(identifier: "offering_a")
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let fetchedOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let otherOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([fetchedOffering, otherOffering])
        }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(offeringIdentifier: passedOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(passedOffering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == passedOffering.identifier
        expect(result.offering.internalPaywallComponents).toNot(beNil())
        expect(result.offering.availablePackages.map(\.identifier))
            == passedOffering.availablePackages.map(\.identifier)
        expect(result.offering.metadata["custom_key"] as? String) == "custom_value"
        expect(result.workflowContext?.initialOffering.availablePackages.count) == 1
        expect(result.workflowContext?.offering(for: passedOffering.identifier)?.availablePackages.count) == 1

        let packageContext = try XCTUnwrap(result.offering.availablePackages.first?.presentedOfferingContext)
        expect(packageContext.placementIdentifier) == "placement_offering_a"
    }

    func testResolvePaywallViewDataUsesFetchedOfferingWhenWorkflowStepReferencesAnotherOffering() async throws {
        let passedOffering = Self.createModifiedOffering(identifier: "offering_a")
        let fetchedOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let otherOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([fetchedOffering, otherOffering])
        }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(offeringIdentifier: otherOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(passedOffering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == otherOffering.identifier
        expect(result.offering.availablePackages.count) == TestData.packages.count
        expect(result.offering.metadata).to(beEmpty())
    }

    func testCachedInitialPaywallViewDataUsesPassedOfferingWhenWorkflowStepMatchesItsIdentifier() throws {
        let passedOffering = Self.createModifiedOffering(identifier: "offering_a")
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let fetchedOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let otherOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let cachedWorkflow = try Self.createWorkflowDataResult(offeringIdentifier: passedOffering.identifier)

        purchases.cachedOfferings = Self.createOfferings([fetchedOffering, otherOffering])
        purchases.cachedWorkflowBlock = { _ in cachedWorkflow }
        purchases.workflowBlock = { _ in
            XCTFail("Cached initial data must not use the async workflow path")
            throw ErrorCode.configurationError
        }

        let result = handler.cachedInitialPaywallViewData(
            for: .offering(passedOffering),
            remoteConfigEnabled: true
        )

        expect(result?.offering.identifier) == passedOffering.identifier
        expect(result?.offering.internalPaywallComponents).toNot(beNil())
        expect(result?.offering.availablePackages.count) == 1
        expect(result?.offering.metadata["custom_key"] as? String) == "custom_value"
        expect(result?.offering.availablePackages.first?.presentedOfferingContext.placementIdentifier)
            == "placement_offering_a"
    }

    func testCachedInitialPaywallViewDataDoesNotUsePassedOfferingForOfferingIdentifierContent() throws {
        let fetchedOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let cachedWorkflow = try Self.createWorkflowDataResult(offeringIdentifier: fetchedOffering.identifier)

        purchases.cachedOfferings = Self.createOfferings([fetchedOffering])
        purchases.cachedWorkflowBlock = { _ in cachedWorkflow }

        let result = handler.cachedInitialPaywallViewData(
            for: .offeringIdentifier(fetchedOffering.identifier, presentedOfferingContext: nil),
            remoteConfigEnabled: true
        )

        expect(result?.offering.identifier) == fetchedOffering.identifier
        expect(result?.offering.availablePackages.count) == TestData.packages.count
    }

    func testResolvePaywallViewDataReturnsWorkflowContextForWorkflowDefaultOffering() async throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
            .withPresentedOfferingContext(.init(offeringIdentifier: "offering_a"))
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings(
                [initialOffering, workflowOffering],
                currentOfferingID: initialOffering.identifier,
                targeting: .init(revision: 7, ruleId: "targeting_rule_offering_a")
            )
        }
        purchases.workflowIDBlock = { offeringID in
            XCTAssertEqual(offeringID, initialOffering.identifier)
            return "wf_test"
        }
        purchases.workflowBlock = { _ in
            return try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .defaultOffering,
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == workflowOffering.identifier
        expect(result.offering.internalPaywallComponents).toNot(beNil())
        expect(result.workflowContext?.initialOffering.identifier) == workflowOffering.identifier
        expect(result.workflowContext?.presentedOfferingContext?.offeringIdentifier) == initialOffering.identifier

        let packageContext = try XCTUnwrap(result.offering.availablePackages.first?.presentedOfferingContext)
        expect(packageContext.offeringIdentifier) == initialOffering.identifier
        expect(packageContext.targetingContext?.revision) == 7
        expect(packageContext.targetingContext?.ruleId) == "targeting_rule_offering_a"
    }

    func testResolvePaywallViewDataReturnsWorkflowContextForWorkflowOfferingIdentifier() async throws {
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let presentedOfferingContext = PresentedOfferingContext(offeringIdentifier: initialOffering.identifier)

        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering, workflowOffering])
        }
        purchases.workflowIDBlock = { offeringID in
            XCTAssertEqual(offeringID, initialOffering.identifier)
            return "wf_test"
        }
        purchases.workflowBlock = { _ in
            return try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offeringIdentifier(initialOffering.identifier, presentedOfferingContext: presentedOfferingContext),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == workflowOffering.identifier
        expect(result.offering.internalPaywallComponents).toNot(beNil())
        expect(result.workflowContext?.initialOffering.identifier) == workflowOffering.identifier
        expect(result.workflowContext?.presentedOfferingContext?.offeringIdentifier) == initialOffering.identifier
        expect(result.workflowContext?.workflow.initialStepId) == "step_1"

        let packageContext = try XCTUnwrap(result.offering.availablePackages.first?.presentedOfferingContext)
        expect(packageContext.offeringIdentifier) == initialOffering.identifier
    }

    func testResolvePaywallViewDataUsesProvidedOfferingWithPaywallComponents() async throws {
        let (offering, purchases, handler) = try Self.createOfferingWithPaywallComponentsFixture()
        expect(offering.internalPaywallComponents).toNot(beNil())
        purchases.workflowBlock = { _ in
            XCTFail("Workflow endpoint should not be fetched for a provided render-ready offering")
            throw ErrorCode.configurationError
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        expect(result.offering) === offering
        expect(result.workflowContext).to(beNil())
    }

    func testResolvePaywallViewDataFetchesWorkflowForComponentsMarkerWithoutPayload() async throws {
        let initialOffering = Self.createOfferingWithPaywallComponentsMarker(identifier: "offering_a")
        let workflowOffering = Self.createOffering(identifier: "offering_b")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering, workflowOffering])
        }
        XCTAssertTrue(initialOffering.hasPaywall)
        purchases.workflowBlock = { workflowID in
            XCTAssertEqual(workflowID, "wf_test")
            return try Self.createWorkflowDataResult(offeringIdentifier: workflowOffering.identifier)
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == workflowOffering.identifier
        expect(result.workflowContext?.workflow.id) == "wf_test"
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowUiConfigUnavailable() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            throw WorkflowError.uiConfigUnavailable(workflowId: "wf_test")
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch let PaywallError.workflowUiConfigUnavailable(workflowId) {
            expect(workflowId) == "wf_test"
        }
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowInitialStepIsUnavailable() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            return try Self.createWorkflowDataResult(
                offeringIdentifier: offering.identifier,
                initialStepID: "missing_step"
            )
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch let PaywallError.workflowInitialStepNotFound(stepID, workflowID) {
            expect(stepID) == "missing_step"
            expect(workflowID) == "wf_test"
        }
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowInitialStepHasNoScreenIdentifier() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = { Self.createOfferings([offering], currentOfferingID: offering.identifier) }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(
                offeringIdentifier: offering.identifier,
                initialScreenID: nil
            )
        }

        do {
            _ = try await handler.resolvePaywallViewData(for: .offering(offering), remoteConfigEnabled: true)
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch let PaywallError.workflowInitialStepMissingScreenIdentifier(stepID, workflowID) {
            expect(stepID) == "step_1"
            expect(workflowID) == "wf_test"
        }
    }

    func testResolvePaywallViewDataFallsBackForTerminalOfferingStep() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = { Self.createOfferings([offering], currentOfferingID: offering.identifier) }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(
                offeringIdentifier: offering.identifier,
                initialStepType: "offering",
                initialScreenID: nil
            )
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        XCTAssertEqual(result.offering.identifier, offering.identifier)
        XCTAssertNil(result.workflowContext)
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowInitialScreenIsUnavailable() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = { Self.createOfferings([offering], currentOfferingID: offering.identifier) }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(
                offeringIdentifier: offering.identifier,
                initialScreenID: "missing_screen"
            )
        }

        do {
            _ = try await handler.resolvePaywallViewData(for: .offering(offering), remoteConfigEnabled: true)
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch let PaywallError.workflowInitialScreenNotFound(screenID, workflowID) {
            expect(screenID) == "missing_screen"
            expect(workflowID) == "wf_test"
        }
    }

    @MainActor
    func testPaywallLoadingCancellationDoesNotProduceAnAlert() {
        XCTAssertNil(PaywallView.loadingErrorToDisplay(CancellationError()))
    }

    @MainActor
    func testDismissedPaywallIgnoresLateLoadingErrors() async {
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return PaywallView.loadingErrorToDisplay(ErrorCode.networkError)
        }

        let alert = await task.value
        XCTAssertNil(alert)
    }

    @MainActor
    func testActivePaywallStillDisplaysLoadingErrors() {
        let error = NSError(domain: "test", code: 123)
        XCTAssertIdentical(PaywallView.loadingErrorToDisplay(error), error)
    }

    func testResolvePaywallViewDataThrowsOnCancellation() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            throw CancellationError()
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch is CancellationError {
            // Expected.
        }
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowFetchFailsWithNoFallback() async throws {
        // An offering with neither a legacy paywall nor paywall components has nothing to fall back
        // to, so a workflow fetch failure must still surface as an error.
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            throw ErrorCode.networkError
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch {
            expect((error as? ErrorCode)) == ErrorCode.networkError
        }
    }

    func testMappedWorkflowAndOfferingsLoadConcurrently() async throws {
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let started = self.expectation(description: "Both loads started before either finished")
        started.expectedFulfillmentCount = 2
        let release = DeferredTask<Void> { }

        purchases.workflowBlock = { workflowID in
            XCTAssertEqual(workflowID, "wf_test")
            started.fulfill()
            try await release.value
            return try Self.createWorkflowDataResult(offeringIdentifier: offering.identifier)
        }
        purchases.offeringsBlock = {
            started.fulfill()
            try await release.value
            return Self.createOfferings(offering)
        }

        async let result = handler.resolvePaywallViewData(for: .offering(offering), remoteConfigEnabled: true)
        await self.fulfillment(of: [started], timeout: 1)
        release.start()
        let resolved = try await result
        XCTAssertEqual(resolved.workflowContext?.workflow.id, "wf_test")
    }

    func testResolvePaywallViewDataFallsBackToDefaultPaywallWhenOfferingHasNoWorkflow() async throws {
        // An offering with neither a legacy paywall nor components, whose workflow lookup reports the
        // offering simply has no workflow attached, must fall back to the default paywall (matching
        // the legacy offerings path) instead of surfacing an error.
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.workflowIDBlock = { offeringID in
            throw BackendError.offeringHasNoWorkflow(offeringId: offeringID)
        }
        purchases.offeringsBlock = {
            XCTFail("A mapping miss must not wait for offerings")
            throw ErrorCode.configurationError
        }
        purchases.workflowBlock = { _ in
            XCTFail("A mapping miss must not load a workflow body")
            throw ErrorCode.configurationError
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        expect(result.workflowContext).to(beNil())
        expect(result.offering.identifier) == offering.identifier
    }

    func testResolvePaywallViewDataThrowsWhenMappedWorkflowUnresolvableWithNoFallback() async throws {
        // A mapped workflow whose item or blob failed to resolve surfaces as `workflowNotFound`. With
        // no components to fall back to it must still throw, so a broken rollout is not silently masked
        // by the default paywall. Only the distinct "offering has no workflow" case degrades.
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            throw BackendError.workflowNotFound(workflowId: "wf_test")
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch {
            expect(error.isOfferingWithoutWorkflowError) == false
        }
    }

    func testResolvePaywallViewDataThrowsWhenWorkflowDecodingFailsWithNoFallback() async throws {
        // A malformed workflow (decoding failure) with no fallback must still surface, so a broken
        // rollout is not silently masked by the default paywall. Only the explicit no-workflow case
        // degrades to the default paywall.
        let offering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            throw BackendError.workflowDecodingFailed(
                workflowId: "offering_a",
                error: NSError(domain: "test", code: 1)
            )
        }

        do {
            _ = try await handler.resolvePaywallViewData(
                for: .offering(offering),
                remoteConfigEnabled: true
            )
            XCTFail("Expected resolvePaywallViewData to throw")
        } catch {
            expect(error.isOfferingWithoutWorkflowError) == false
        }
    }

    func testResolvePaywallViewDataReturnsContentOnlyOfferingWhenInitialScreenOfferingMissing() async throws {
        // The workflow's initial screen resolves to "offering_b", but the offerings snapshot only contains
        // the trigger offering "offering_a". It must still produce a content-only offering, allowing the
        // workflow view to surface the configuration error for the reached step.
        let initialOffering = Self.createOffering(identifier: "offering_a", paywall: nil)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([initialOffering], currentOfferingID: initialOffering.identifier)
        }
        purchases.workflowBlock = { _ in
            try Self.createWorkflowDataResult(offeringIdentifier: "offering_b")
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(initialOffering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == ""
        expect(result.offering.availablePackages).to(beEmpty())
        let context = try XCTUnwrap(result.workflowContext)
        let initialStep = try XCTUnwrap(context.workflow.steps[context.workflow.initialStepId])
        expect(context.workflow.offeringIdentifier(for: initialStep)) == "offering_b"
    }

    func testResolvePaywallViewDataRendersLegacyWhenOfferingHasLegacyPaywall() async throws {
        // A legacy paywall (`offering.paywall != nil`) renders directly, with no workflow fetch.
        let offering = Self.createOffering(identifier: "offering_a")
            .withPresentedOfferingContext(Self.createPresentedOfferingContext(offeringIdentifier: "offering_a"))
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            XCTFail("Workflow should not be fetched when the offering has a legacy paywall")
            throw ErrorCode.configurationError
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offering(offering),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == offering.identifier
        expect(result.workflowContext).to(beNil())
    }

    func testResolvePaywallViewDataRendersLegacyForDefaultOfferingWithLegacyPaywall() async throws {
        let offering = Self.createOffering(identifier: "offering_a")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            XCTFail("Workflow should not be fetched when the offering has a legacy paywall")
            throw ErrorCode.configurationError
        }

        let result = try await handler.resolvePaywallViewData(
            for: .defaultOffering,
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == offering.identifier
        expect(result.workflowContext).to(beNil())
    }

    func testResolvePaywallViewDataRendersLegacyForOfferingIdentifierWithLegacyPaywall() async throws {
        let offering = Self.createOffering(identifier: "offering_a")
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)
        let presentedOfferingContext = PresentedOfferingContext(offeringIdentifier: offering.identifier)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }
        purchases.workflowBlock = { _ in
            XCTFail("Workflow should not be fetched when the offering has a legacy paywall")
            throw ErrorCode.configurationError
        }

        let result = try await handler.resolvePaywallViewData(
            for: .offeringIdentifier(offering.identifier, presentedOfferingContext: presentedOfferingContext),
            remoteConfigEnabled: true
        )

        expect(result.offering.identifier) == offering.identifier
        expect(result.offering.presentedOfferingContext?.offeringIdentifier) == offering.identifier
        expect(result.workflowContext).to(beNil())
    }

#endif

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension PaywallViewConfigurationTests {

    static func createPurchaseHandler(purchases: MockPurchases = createMockPurchases()) -> PurchaseHandler {
        return PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(purchases: purchases),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
    }

    static func createMockPurchases() -> MockPurchases {
        let purchases = MockPurchases { _, _, _ in
            (
                transaction: nil,
                customerInfo: TestData.customerInfo,
                userCancelled: false
            )
        } restorePurchases: {
            TestData.customerInfo
        } trackEvent: { _ in
        } customerInfo: {
            TestData.customerInfo
        }
        #if !os(tvOS)
        purchases.workflowIDBlock = { _ in "wf_test" }
        #endif
        return purchases
    }

    static func createOfferings(_ offering: Offering) -> Offerings {
        return self.createOfferings([offering])
    }

    static func createOfferings(
        _ offerings: [Offering],
        currentOfferingID: String? = nil,
        targeting: Offerings.Targeting? = nil
    ) -> Offerings {
        return Offerings(
            offerings: Dictionary(uniqueKeysWithValues: offerings.map { ($0.identifier, $0) }),
            currentOfferingID: currentOfferingID,
            placements: nil,
            targeting: targeting,
            contents: .init(
                response: .init(
                    currentOfferingId: currentOfferingID,
                    offerings: [],
                    placements: nil,
                    targeting: nil,
                    uiConfig: nil
                ),
                httpResponseOriginalSource: .mainServer
            ),
            loadedFromDiskCache: false
        )
    }

    /// `paywall` defaults to a legacy paywall. Pass `paywall: nil` for a workflow-eligible offering
    /// (the workflow gate routes `offering.paywall == nil` offerings through the workflows endpoint).
    static func createOffering(identifier: String, paywall: PaywallData? = TestData.paywallWithIntroOffer) -> Offering {
        return Offering(
            identifier: identifier,
            serverDescription: "Offering \(identifier)",
            metadata: [:],
            paywall: paywall,
            availablePackages: TestData.packages,
            webCheckoutUrl: nil
        )
    }

    /// A developer-modified, workflow-eligible offering: a single package and custom metadata, so it is
    /// distinguishable from the fetched `createOffering(identifier:paywall: nil)` instance with the same id.
    static func createModifiedOffering(identifier: String) -> Offering {
        return Offering(
            identifier: identifier,
            serverDescription: "Modified offering \(identifier)",
            metadata: ["custom_key": "custom_value"],
            paywall: nil,
            availablePackages: [TestData.packages[0]],
            webCheckoutUrl: nil
        )
    }

    static func createOfferingWithPaywallComponentsMarker(identifier: String) -> Offering {
        return Offering(
            identifier: identifier,
            serverDescription: "Offering \(identifier)",
            metadata: [:],
            paywall: nil,
            paywallComponents: nil,
            hasPaywallComponents: true,
            availablePackages: TestData.packages,
            webCheckoutUrl: nil
        )
    }

#if !os(tvOS)
    static func createPresentedOfferingContext(offeringIdentifier: String) -> PresentedOfferingContext {
        return .init(
            offeringIdentifier: offeringIdentifier,
            placementIdentifier: "placement_\(offeringIdentifier)",
            targetingContext: .init(
                revision: 7,
                ruleId: "targeting_rule_\(offeringIdentifier)"
            )
        )
    }

    static func createWorkflowDataResult(
        offeringIdentifier: String,
        initialStepID: String = "step_1",
        initialStepType: String = "screen",
        initialScreenID: String? = "screen_1"
    ) throws -> WorkflowDataResult {
        return .init(
            workflow: try self.createWorkflow(
                offeringIdentifier: offeringIdentifier,
                initialStepID: initialStepID,
                initialStepType: initialStepType,
                initialScreenID: initialScreenID
            ),
            uiConfig: PreviewUIConfig.make(),
            enrolledVariants: nil
        )
    }

    static func createWorkflow(
        offeringIdentifier: String,
        initialStepID: String = "step_1",
        initialStepType: String = "screen",
        initialScreenID: String? = "screen_1"
    ) throws -> PublishedWorkflow {
        let screenIdentifier = initialScreenID.map { ",\n              \"screen_id\": \"\($0)\"" } ?? ""
        let json = """
        {
          "id": "wf_test",
          "display_name": "Test",
          "initial_step_id": "\(initialStepID)",
          "steps": {
            "step_1": {
              "id": "step_1",
              "type": "\(initialStepType)"\(screenIdentifier)
            }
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
              "offering_identifier": "\(offeringIdentifier)"
            }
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

    /// A dashboard-authored V2 paywall independent of any workflow, built from the same screen shape
    /// a workflow would map, to verify pre-attached components don't affect workflow error handling.
    static func createPaywallComponents(offeringIdentifier: String) throws -> Offering.PaywallComponents {
        let workflow = try Self.createWorkflow(offeringIdentifier: offeringIdentifier)
        let screen = try XCTUnwrap(workflow.screens["screen_1"])
        return WorkflowScreenMapper.toPaywallComponents(screen: screen, uiConfig: PreviewUIConfig.make())
    }

    static func createOfferingWithPaywallComponentsFixture(
        identifier: String = "offering_a"
    ) throws -> (
        offering: Offering,
        purchases: MockPurchases,
        handler: PurchaseHandler
    ) {
        let paywallComponents = try Self.createPaywallComponents(offeringIdentifier: identifier)
        let offering = Self.createOffering(identifier: identifier, paywall: nil)
            .withPaywallComponents(paywallComponents)
        let purchases = Self.createMockPurchases()
        let handler = Self.createPurchaseHandler(purchases: purchases)

        purchases.offeringsBlock = {
            Self.createOfferings([offering], currentOfferingID: offering.identifier)
        }

        return (offering, purchases, handler)
    }
#endif

}
