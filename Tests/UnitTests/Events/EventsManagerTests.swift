//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  EventsManagerTests.swift
//
//  Created by Nacho Soto on 9/6/23.

import Foundation
import Nimble

@_spi(Internal) @testable import RevenueCat

import XCTest

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
class EventsManagerTests: TestCase {

    private var api: MockInternalAPI!
    private var userProvider: MockCurrentUserProvider!
    private var store: MockFeatureEventStore!
    private var manager: EventsManager!
    private var appSessionID = UUID()

    override func setUpWithError() throws {
        try super.setUpWithError()

        try AvailabilityChecks.iOS15APIAvailableOrSkipTest()

        self.api = .init()
        self.userProvider = .init(mockAppUserID: Self.userID)
        self.store = .init()
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: nil
        )
    }

    func createManagerWithAdEvents(
        adEventStore: AdEventStoreType? = nil,
        onClear: @escaping @Sendable () -> Void = {}
    ) {
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: adEventStore ?? MockAdEventStore(onClear: onClear)
        )
    }

    // MARK: - trackEvent

    func testTrackEvent() async throws {
        let event: PaywallEvent = .close(.random(), .random())

        await self.manager.track(featureEvent: event)

        let events = await self.store.storedEvents
        expect(events) == [
            try createStoredFeatureEvent(from: event)
        ]
    }

    func testTrackMultipleEvents() async throws {
        let event1: PaywallEvent = .close(.random(), .random())
        let event2: PaywallEvent = .cancel(.random(), .random())

        await self.manager.track(featureEvent: event1)
        await self.manager.track(featureEvent: event2)

        let events = await self.store.storedEvents
        expect(events) == [
            try createStoredFeatureEvent(from: event1),
            try createStoredFeatureEvent(from: event2)
        ]
    }

    func testTrackCheckpointEvent() async throws {
        let event = CheckpointEvent.hit(
            .init(identifier: "onboarding_complete",
                  date: Date(timeIntervalSince1970: 1_699_270_688.995),
                  result: .noMatch)
        )

        await self.manager.track(featureEvent: event)

        let events = await self.store.storedEvents
        expect(events) == [
            try XCTUnwrap(.init(event: event,
                                userID: Self.userID,
                                feature: .checkpoints,
                                appSessionID: self.appSessionID,
                                eventDiscriminator: nil))
        ]
    }

    /// We should remove this test once we support the purchase initiated event in the backend.
    func testTrackPurchaseInitiatedEventDoesNotStore() async throws {
        let event: PaywallEvent = .purchaseInitiated(.random(), .random())

        await self.manager.track(featureEvent: event)

        await self.verifyEmptyStore()
    }

    /// We should remove this test once we support the purchase error event in the backend.
    func testTrackPurchaseErrorEventDoesNotStore() async throws {
        let event: PaywallEvent = .purchaseError(.random(), .random())

        await self.manager.track(featureEvent: event)

        await self.verifyEmptyStore()
    }

    // MARK: - toMap (Paywall Events)

    func testPaywallImpressionToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let event: PaywallEvent = .impression(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_impression"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["offering_id"] as? String) == data.offeringIdentifier
        expect(map["paywall_id"] as? String) == data.paywallIdentifier
        expect(map["paywall_revision"] as? Int) == data.paywallRevision
        expect(map["session_id"] as? String) == data.sessionIdentifier.uuidString
        expect(map["display_mode"] as? String) == data.displayMode.identifier
        expect(map["locale"] as? String) == data.localeIdentifier
        expect(map["dark_mode"] as? Bool) == data.darkMode
    }

    func testCheckpointHitToMap() {
        let event = CheckpointEvent.hit(
            .init(identifier: "onboarding_complete",
                  date: Date(timeIntervalSince1970: 1_699_270_688.995),
                  result: .presentUI,
                  workflowID: "wf_123",
                  checkpointRuleID: "rule_123",
                  traceID: "trace_123")
        )

        let map = event.toMap()

        expect(map["discriminator"] as? String) == "checkpoint"
        expect(map["type"] as? String) == "checkpoint_hit"
        expect(map["id"] as? String) == event.data.id.uuidString
        expect(map["timestamp"] as? UInt64) == event.data.date.millisecondsSince1970
        expect(map["identifier"] as? String) == "onboarding_complete"
        expect(map["checkpoint_type"] as? String) == "custom"
        expect(map["result"] as? String) == "present_ui"
        expect(map["workflow_id"] as? String) == "wf_123"
        expect(map["checkpoint_rule_id"] as? String) == "rule_123"
        expect(map["trace_id"] as? String) == "trace_123"
        expect(map["offering_id"]).to(beNil())
    }

    func testPaywallCloseToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let event: PaywallEvent = .close(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_close"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["offering_id"] as? String) == data.offeringIdentifier
        expect(map["paywall_revision"] as? Int) == data.paywallRevision
        expect(map["session_id"] as? String) == data.sessionIdentifier.uuidString
        expect(map["display_mode"] as? String) == data.displayMode.identifier
        expect(map["locale"] as? String) == data.localeIdentifier
        expect(map["dark_mode"] as? Bool) == data.darkMode
    }

    func testPaywallCancelToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let event: PaywallEvent = .cancel(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_cancel"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["session_id"] as? String) == data.sessionIdentifier.uuidString
    }

    func testPaywallExitOfferToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let exitOfferData = PaywallEvent.ExitOfferData(
            exitOfferType: .dismiss,
            exitOfferingIdentifier: "exit_offering"
        )
        let event: PaywallEvent = .exitOffer(creationData, data, exitOfferData)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_exit_offer"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["session_id"] as? String) == data.sessionIdentifier.uuidString
    }

    func testPaywallLoadedToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
            .withMsSinceConfigure(1234)
            .withLoadingInfo(loadingDurationMs: 850, incompleteReason: "dismissed")
        let event: PaywallEvent = .loaded(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_loaded"
        expect(map["session_id"] as? String) == data.sessionIdentifier.uuidString
        expect(map["ms_since_configure"] as? Int) == 1234
        expect(map["loading_duration_ms"] as? Int) == 850
        expect(map["loading_incomplete_reason"] as? String) == "dismissed"
    }

    func testPaywallImpressionToMapOmitsLoadingFieldsWhenUnset() {
        let event: PaywallEvent = .impression(.random(), .random())
        let map = event.toMap()

        expect(map["ms_since_configure"]).to(beNil())
        expect(map["loading_duration_ms"]).to(beNil())
        expect(map["loading_incomplete_reason"]).to(beNil())
    }

    func testPaywallPurchaseInitiatedToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let event: PaywallEvent = .purchaseInitiated(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_purchase_initiated"
    }

    func testPaywallPurchaseErrorToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let event: PaywallEvent = .purchaseError(creationData, data)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_purchase_error"
    }

    func testPaywallComponentInteractionToMap() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let interaction = PaywallEvent.ComponentInteractionData(componentType: .carousel, componentValue: "1")
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["discriminator"] as? String) == "paywalls"
        expect(map["type"] as? String) == "paywall_component_interacted"
        expect(map["component_type"] as? String) == "carousel"
        expect(map["component_value"] as? String) == "1"
        expect(map["component_url"]).to(beNil())
    }

    func testPaywallComponentInteractionToMap_IncludesComponentURLWhenSet() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let url = URL(string: "https://example.com/terms")!
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .button,
            componentName: "terms",
            componentValue: "navigate_to_terms",
            componentURL: url
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["component_url"] as? String) == url.absoluteString
    }

    func testPaywallComponentInteractionToMap_IncludesNavigationFieldsWhenSet() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .tab,
            componentName: "plans_tabs",
            componentValue: "annual",
            originIndex: 0,
            destinationIndex: 1,
            originContextName: "monthly",
            destinationContextName: "annual",
            defaultIndex: 0
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["origin_index"] as? Int) == 0
        expect(map["destination_index"] as? Int) == 1
        expect(map["origin_context_name"] as? String) == "monthly"
        expect(map["destination_context_name"] as? String) == "annual"
        expect(map["default_index"] as? Int) == 0
    }

    func testPaywallComponentInteractionToMap_IncludesPlanSelectionIdentifiersWhenSet() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .package,
            componentName: "annual_package",
            componentValue: "annual",
            originPackageIdentifier: "monthly",
            destinationPackageIdentifier: "annual",
            defaultPackageIdentifier: "annual",
            originProductIdentifier: "com.monthly",
            destinationProductIdentifier: "com.annual",
            defaultProductIdentifier: "com.annual"
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["component_type"] as? String) == "package"
        expect(map["origin_package_id"] as? String) == "monthly"
        expect(map["destination_package_id"] as? String) == "annual"
        expect(map["default_package_id"] as? String) == "annual"
        expect(map["origin_product_id"] as? String) == "com.monthly"
        expect(map["destination_product_id"] as? String) == "com.annual"
        expect(map["default_product_id"] as? String) == "com.annual"
    }

    func testPaywallComponentInteractionToMap_IncludesPackageSelectionSheetLifecycleFieldsWhenSet() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .packageSelectionSheet,
            componentName: "all_plans_sheet",
            componentValue: "close",
            currentPackageIdentifier: "monthly_standard",
            resultingPackageIdentifier: "annual_premium",
            currentProductIdentifier: "com.example.sub.monthly",
            resultingProductIdentifier: "com.example.sub.annual"
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["component_type"] as? String) == "package_selection_sheet"
        expect(map["component_name"] as? String) == "all_plans_sheet"
        expect(map["component_value"] as? String) == "close"
        expect(map["current_package_id"] as? String) == "monthly_standard"
        expect(map["current_product_id"] as? String) == "com.example.sub.monthly"
        expect(map["resulting_package_id"] as? String) == "annual_premium"
        expect(map["resulting_product_id"] as? String) == "com.example.sub.annual"
    }

    func testPaywallComponentInteractionToMap_TextMarkdownLinkUsesTextComponentType() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let url = URL(string: "https://example.com/help")!
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .text,
            componentName: nil,
            componentValue: "navigate_to_url",
            componentURL: url
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["component_type"] as? String) == "text"
        expect(map["component_value"] as? String) == "navigate_to_url"
        expect(map["component_url"] as? String) == url.absoluteString
    }

    func testPaywallComponentInteractionToMap_TextMarkdownLinkIncludesComponentNameWhenSet() {
        let creationData = PaywallEvent.CreationData.random()
        let data = PaywallEvent.Data.random()
        let url = URL(string: "https://example.com/help")!
        let interaction = PaywallEvent.ComponentInteractionData(
            componentType: .text,
            componentName: "legal_footer",
            componentValue: "navigate_to_url",
            componentURL: url
        )
        let event: PaywallEvent = .componentInteraction(creationData, data, interaction)
        let map = event.toMap()

        expect(map["component_type"] as? String) == "text"
        expect(map["component_name"] as? String) == "legal_footer"
    }

    func testTrackComponentInteractionEventStores() async throws {
        let event: PaywallEvent = .componentInteraction(
            .random(),
            .random(),
            .init(componentType: .button, componentValue: "navigate_back")
        )

        await self.manager.track(featureEvent: event)

        let events = await self.store.storedEvents
        expect(events) == [
            try createStoredFeatureEvent(from: event)
        ]
    }

    // MARK: - toMap (Customer Center Events)

    func testCustomerCenterImpressionToMap() {
        let creationData = CustomerCenterEventCreationData()
        let data = CustomerCenterEvent.Data(
            locale: Locale(identifier: "en_US"),
            darkMode: true,
            isSandbox: false,
            displayMode: .fullScreen
        )
        let event: CustomerCenterEvent = .impression(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "customer_center"
        expect(map["type"] as? String) == "customer_center_impression"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["dark_mode"] as? Bool) == true
        expect(map["locale"] as? String) == "en_US"
        expect(map["display_mode"] as? String) == "full_screen"
    }

    func testCustomerCenterAnswerSubmittedToMap() {
        let creationData = CustomerCenterEventCreationData()
        let data = CustomerCenterAnswerSubmittedEvent.Data(
            locale: Locale(identifier: "es_ES"),
            darkMode: false,
            isSandbox: true,
            displayMode: .sheet,
            path: .cancel,
            url: URL(string: "https://example.com"),
            surveyOptionID: "option_1",
            revisionID: 42
        )
        let event: CustomerCenterAnswerSubmittedEvent = .answerSubmitted(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "customer_center"
        expect(map["type"] as? String) == "customer_center_survey_option_chosen"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["dark_mode"] as? Bool) == false
        expect(map["locale"] as? String) == "es_ES"
        expect(map["display_mode"] as? String) == "sheet"
        expect(map["survey_option_id"] as? String) == "option_1"
        expect(map["path"] as? String) == "CANCEL"
        expect(map["revision_id"] as? Int) == 42
        expect(map["url"] as? String) == "https://example.com"
    }

    func testCustomerCenterAnswerSubmittedToMapWithNilUrl() {
        let creationData = CustomerCenterEventCreationData()
        let data = CustomerCenterAnswerSubmittedEvent.Data(
            locale: Locale(identifier: "en_US"),
            darkMode: true,
            isSandbox: false,
            displayMode: .fullScreen,
            path: .refundRequest,
            url: nil,
            surveyOptionID: "option_2",
            revisionID: 1
        )
        let event: CustomerCenterAnswerSubmittedEvent = .answerSubmitted(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["url"]).to(beNil())
        expect(map["survey_option_id"] as? String) == "option_2"
        expect(map["path"] as? String) == "REFUND_REQUEST"
    }

    // MARK: - toMap (Custom Paywall Events)

    func testCustomPaywallImpressionToMapWithPaywallId() {
        let creationData = CustomPaywallEvent.CreationData()
        let data = CustomPaywallEvent.Data(paywallId: "my_paywall")
        let event = CustomPaywallEvent.impression(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "custom_paywall_event"
        expect(map["type"] as? String) == "custom_paywall_impression"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["paywall_id"] as? String) == "my_paywall"
    }

    func testCustomPaywallImpressionToMapWithoutPaywallId() {
        let creationData = CustomPaywallEvent.CreationData()
        let data = CustomPaywallEvent.Data(paywallId: nil)
        let event = CustomPaywallEvent.impression(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "custom_paywall_event"
        expect(map["type"] as? String) == "custom_paywall_impression"
        expect(map["paywall_id"]).to(beNil())
    }

    func testCustomPaywallImpressionToMapIncludesPlacementAndTargeting() {
        let creationData = CustomPaywallEvent.CreationData()
        let data = CustomPaywallEvent.Data(
            paywallId: "my_paywall",
            offeringId: "my_offering",
            presentedOfferingContext: .init(
                offeringIdentifier: "my_offering",
                placementIdentifier: "onboarding",
                targetingContext: .init(revision: 7, ruleId: "rule_42")
            )
        )
        let event = CustomPaywallEvent.impression(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["offering_id"] as? String) == "my_offering"
        expect(map["placement_identifier"] as? String) == "onboarding"
        expect(map["targeting_revision"] as? Int) == 7
        expect(map["targeting_rule_id"] as? String) == "rule_42"
    }

    func testCustomPaywallImpressionToMapOmitsPlacementAndTargetingWhenNil() {
        let creationData = CustomPaywallEvent.CreationData()
        let data = CustomPaywallEvent.Data(paywallId: "my_paywall")
        let event = CustomPaywallEvent.impression(creationData, data)
        let map = (event as FeatureEvent).toMap()

        expect(map["placement_identifier"]).to(beNil())
        expect(map["targeting_revision"]).to(beNil())
        expect(map["targeting_rule_id"]).to(beNil())
    }

    // MARK: - trackEvent (Custom Paywall Impression)

    func testTrackCustomPaywallImpressionEvent() async throws {
        let event = CustomPaywallEvent.impression(
            .init(),
            .init(paywallId: "test_paywall")
        )

        await self.manager.track(featureEvent: event)
        try await self.waitForPriorityFlush()

        // Custom paywall impression is a priority event, so it triggers an immediate flush.
        // The event should have been stored and then flushed.
        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(1))
        expect(self.api.invokedPostPaywallEventsParameters.first) == [
            try XCTUnwrap(.init(
                event: event,
                userID: Self.userID,
                feature: .customPaywalls,
                appSessionID: self.appSessionID,
                eventDiscriminator: nil
            ))
        ]
        await self.verifyEmptyStore()
    }

    // MARK: - trackEvent (WorkflowEvent)

    func testTrackWorkflowEventStoresWithWorkflowsFeature() async throws {
        let event = WorkflowEvent.stepStarted(
            .init(),
            .init(workflowId: "wfl_abc", stepId: "step-1", entryReason: "start", isFirstStep: true)
        )

        await self.manager.track(featureEvent: event)

        let events = await self.store.storedEvents
        expect(events).to(haveCount(1))
        expect(events.first?.feature) == .workflows
    }

    // MARK: - toMap (WorkflowEvent)

    func testWorkflowStepStartedToMap() {
        let creationData = WorkflowEvent.CreationData(id: UUID(), date: Date())
        let event = WorkflowEvent.stepStarted(
            creationData,
            .init(workflowId: "wfl_abc", stepId: "step-1", localeIdentifier: "en_US")
        )
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "workflows"
        expect(map["type"] as? String) == "workflow_step_started"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["workflow_id"] as? String) == "wfl_abc"
        expect(map["step_id"] as? String) == "step-1"
        expect(map["locale"] as? String) == "en_US"
    }

    func testWorkflowStepCompletedToMap() {
        let creationData = WorkflowEvent.CreationData(id: UUID(), date: Date())
        let event = WorkflowEvent.stepCompleted(
            creationData,
            .init(workflowId: "wfl_abc", stepId: "step-1", toStepId: "step-2")
        )
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "workflows"
        expect(map["type"] as? String) == "workflow_step_completed"
        expect(map["to_step_id"] as? String) == "step-2"
        expect(map["from_step_id"]).to(beNil())
    }

    func testWorkflowCloseToMap() {
        let creationData = WorkflowEvent.CreationData(id: UUID(), date: Date())
        let event = WorkflowEvent.close(
            creationData,
            .init(
                workflowId: "wfl_abc",
                stepId: "step-1",
                localeIdentifier: "en_US",
                traceId: "trace-xyz",
                isFirstStep: true,
                isLastStep: false
            )
        )
        let map = (event as FeatureEvent).toMap()

        expect(map["discriminator"] as? String) == "workflows"
        expect(map["type"] as? String) == "workflow_close"
        expect(map["id"] as? String) == creationData.id.uuidString
        expect(map["timestamp"] as? UInt64) == creationData.date.millisecondsSince1970
        expect(map["workflow_id"] as? String) == "wfl_abc"
        expect(map["step_id"] as? String) == "step-1"
        expect(map["locale"] as? String) == "en_US"
        expect(map["trace_id"] as? String) == "trace-xyz"
        expect(map["is_first_step"] as? Bool) == true
        expect(map["is_last_step"] as? Bool) == false
        expect(map["from_step_id"]).to(beNil())
        expect(map["to_step_id"]).to(beNil())
        expect(map["entry_reason"]).to(beNil())
    }

    func testWorkflowEventToMapIncludesOptionalFields() {
        let event = WorkflowEvent.stepStarted(
            .init(),
            .init(
                workflowId: "wfl_abc",
                stepId: "step-1",
                traceId: "trace-xyz",
                fromStepId: "step-0",
                entryReason: "start",
                isFirstStep: true,
                isLastStep: false,
                workflowBlobRef: "blob-ref-1",
                fallbackOriginalStepId: "step-1-original",
                experiment: .init(
                    experimentId: "exp-1",
                    experimentVariant: "variant-a"
                )
            )
        )
        let map = (event as FeatureEvent).toMap()

        expect(map["trace_id"] as? String) == "trace-xyz"
        expect(map["from_step_id"] as? String) == "step-0"
        expect(map["entry_reason"] as? String) == "start"
        expect(map["is_first_step"] as? Bool) == true
        expect(map["is_last_step"] as? Bool) == false
        expect(map["experiment_id"] as? String) == "exp-1"
        expect(map["experiment_variant"] as? String) == "variant-a"
        expect(map["blob_ref"] as? String) == "blob-ref-1"
        expect(map["fallback_original_step_id"] as? String) == "step-1-original"
    }

    func testWorkflowEventToMapOmitsNilOptionalFields() {
        let event = WorkflowEvent.stepStarted(
            .init(),
            .init(workflowId: "wfl_abc", stepId: "step-1")
        )
        let map = (event as FeatureEvent).toMap()

        expect(map["trace_id"]).to(beNil())
        expect(map["from_step_id"]).to(beNil())
        expect(map["to_step_id"]).to(beNil())
        expect(map["entry_reason"]).to(beNil())
        expect(map["is_first_step"]).to(beNil())
        expect(map["is_last_step"]).to(beNil())
        expect(map["experiment_id"]).to(beNil())
        expect(map["experiment_variant"]).to(beNil())
        expect(map["blob_ref"]).to(beNil())
        expect(map["fallback_original_step_id"]).to(beNil())
    }

    // MARK: - flushAllEvents

    func testFlushEmptyStore() async throws {
        let result = try await self.manager.flushAllEvents(batchSize: 1)
        expect(result) == 0
        expect(self.api.invokedPostPaywallEvents) == false
    }

    func testFlushOneEvent() async throws {
        let event = await self.storeRandomEvent()

        let result = try await self.manager.flushAllEvents(batchSize: 1)
        expect(result) == 1

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [[try createStoredFeatureEvent(from: event)]]

        await self.verifyEmptyStore()
    }

    func testFlushDoesNotReplayEventAfterMalformedRow() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        try await handler.append(line: "not an event")
        let event = await self.storeRandomEvent()

        let result = try await self.manager.flushFeatureEvents(batchSize: 2)

        expect(result) == 1
        expect(self.api.invokedPostPaywallEventsParameters) == [[try self.createStoredFeatureEvent(from: event)]]
    }

    func testFlushContinuesPastMalformedOnlyBatch() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        try await handler.append(line: "not an event")
        try await handler.append(line: "not an event either")
        let event = await self.storeRandomEvent()

        let result = try await self.manager.flushFeatureEvents(batchSize: 2)

        expect(result) == 1
        expect(self.api.invokedPostPaywallEventsParameters) == [[try self.createStoredFeatureEvent(from: event)]]
        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.feature_event_flush_discarding_malformed_rows(2),
            level: .warn,
            expectedCount: 1
        )
    }

    func testFlushAcknowledgesEmptyLines() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        let event1 = await self.storeRandomEvent()
        try await handler.append(line: "")
        let event2 = await self.storeRandomEvent()

        let result = try await self.manager.flushFeatureEvents(batchSize: 2)

        expect(result) == 2
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try self.createStoredFeatureEvent(from: event1)],
            [try self.createStoredFeatureEvent(from: event2)]
        ]
    }

    func testFlushWithLineSeparatorPreservesEventsTrackedWhileUploading() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        let manager = try XCTUnwrap(self.manager)
        let api = try XCTUnwrap(self.api)

        let firstEvent = try XCTUnwrap(StoredFeatureEvent(event: PaywallEvent.close(.random(), .random()),
                                                          userID: "user\u{2028}id",
                                                          feature: .paywalls,
                                                          appSessionID: self.appSessionID,
                                                          eventDiscriminator: nil))
        let nextEvent: PaywallEvent = .close(.random(), .random())
        await FeatureEventStore(handler: handler).store(firstEvent)
        api.stubbedPostPaywallEventsCallback = { completion in
            api.stubbedPostPaywallEventsCallback = nil
            Task {
                await manager.track(featureEvent: nextEvent)
                completion(nil)
            }
        }

        let result = try await manager.flushFeatureEvents(batchSize: 10)

        expect(result) == 2
        expect(api.invokedPostPaywallEventsParameters) == [
            [firstEvent],
            [try self.createStoredFeatureEvent(from: nextEvent)]
        ]
    }

    func testFlushLimitsMalformedOnlyBatches() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        for _ in 0..<EventsManager.maxBatchesPerFlush {
            try await handler.append(line: "not an event")
        }
        let event = await self.storeRandomEvent()

        let firstResult = try await self.manager.flushFeatureEvents(batchSize: 1)
        expect(firstResult) == 0
        expect(self.api.invokedPostPaywallEvents) == false

        let secondResult = try await self.manager.flushFeatureEvents(batchSize: 1)
        expect(secondResult) == 1
        expect(self.api.invokedPostPaywallEventsParameters) == [[try self.createStoredFeatureEvent(from: event)]]
    }

    func testFlushWithSuccessfullySyncedErrorAcknowledgesMalformedRows() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        try await handler.append(line: "not an event")
        let event = await self.storeRandomEvent()
        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(
            .errorResponse(.defaultResponse, .invalidRequest)
        )

        let result = try await self.manager.flushFeatureEvents(batchSize: 2)

        expect(result) == 1
        expect(self.api.invokedPostPaywallEventsParameters) == [[try self.createStoredFeatureEvent(from: event)]]
        let remainingContents = try await handler.readFile()
        expect(remainingContents).to(beEmpty())
    }

    func testFlushWithRetryableErrorRetainsMalformedAndValidRows() async throws {
        let directory = Self.uniqueCachesDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let handler = try self.usePersistedFeatureEventStore(in: directory)
        try await handler.append(line: "not an event")
        let event = await self.storeRandomEvent()
        let originalContents = try await handler.readFile()
        let expectedError: NetworkError = .offlineConnection()
        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(expectedError)

        do {
            _ = try await self.manager.flushFeatureEvents(batchSize: 2)
            fail("Expected error")
        } catch BackendError.networkError(expectedError) {
            // Expected
        } catch {
            throw error
        }

        let remainingContents = try await handler.readFile()
        expect(remainingContents) == originalContents
        expect(self.api.invokedPostPaywallEventsParameters) == [[try self.createStoredFeatureEvent(from: event)]]
    }

    func testFlushTwice() async throws {
        let event1 = await self.storeRandomEvent()
        let event2 = await self.storeRandomEvent()

        let result1 = try await self.manager.flushAllEvents(batchSize: 1)
        let result2 = try await self.manager.flushAllEvents(batchSize: 1)

        expect(result1) == 2
        expect(result2) == 0

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try createStoredFeatureEvent(from: event1)],
            [try createStoredFeatureEvent(from: event2)]
        ]

        await self.verifyEmptyStore()
    }

    func testFlushAllEventsInBatches() async throws {
        let event1 = await self.storeRandomEvent()
        let event2 = await self.storeRandomEvent()
        let event3 = await self.storeRandomEvent()

        let result = try await self.manager.flushAllEvents(batchSize: 1)
        expect(result) == 3

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try createStoredFeatureEvent(from: event1)],
            [try createStoredFeatureEvent(from: event2)],
            [try createStoredFeatureEvent(from: event3)]
        ]

        await self.verifyEmptyStore()
    }

    func testFlushMultipleEventsInLargerBatches() async throws {
        let event1 = await self.storeRandomEvent()
        let event2 = await self.storeRandomEvent()
        let event3 = await self.storeRandomEvent()
        let event4 = await self.storeRandomEvent()
        let event5 = await self.storeRandomEvent()

        let result = try await self.manager.flushAllEvents(batchSize: 2)
        expect(result) == 5

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try createStoredFeatureEvent(from: event1), try createStoredFeatureEvent(from: event2)],
            [try createStoredFeatureEvent(from: event3), try createStoredFeatureEvent(from: event4)],
            [try createStoredFeatureEvent(from: event5)]
        ]

        await self.verifyEmptyStore()
    }

    func testFlushWithUnsuccessfulPostError() async throws {
        let event = await self.storeRandomEvent()
        let storedEvent = try createStoredFeatureEvent(from: event)
        let expectedError: NetworkError = .offlineConnection()

        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(expectedError)
        do {
            _ = try await self.manager.flushAllEvents(batchSize: 1)
            fail("Expected error")
        } catch BackendError.networkError(expectedError) {
            // Expected
        } catch {
            throw error
        }

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [[storedEvent]]

        await self.verifyEvents([storedEvent])
    }

    func testFlushWithSuccessfullySyncedError() async throws {
        _ = await self.storeRandomEvent()

        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(
            .errorResponse(.defaultResponse, .invalidRequest)
        )

        let result = try await self.manager.flushAllEvents(batchSize: 1)

        expect(result) == 1
        expect(self.api.invokedPostPaywallEvents) == true

        await self.verifyEmptyStore()
    }

    func testFlushWithSuccessfullySyncedErrorContinuesToNextBatch() async throws {
        let event1 = await self.storeRandomEvent()
        let event2 = await self.storeRandomEvent()

        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(
            .errorResponse(.defaultResponse, .invalidRequest)
        )

        let result = try await self.manager.flushAllEvents(batchSize: 1)

        expect(result) == 2
        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try createStoredFeatureEvent(from: event1)],
            [try createStoredFeatureEvent(from: event2)]
        ]

        await self.verifyEmptyStore()
    }

    func testFlushWithUnsuccessfulPostErrorStopsAfterFirstBatch() async throws {
        let event1 = await self.storeRandomEvent()
        let event2 = await self.storeRandomEvent()
        let expectedError: NetworkError = .offlineConnection()

        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(expectedError)

        do {
            _ = try await self.manager.flushAllEvents(batchSize: 1)
            fail("Expected error")
        } catch BackendError.networkError(expectedError) {
            // Expected
        } catch {
            throw error
        }

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters) == [
            [try createStoredFeatureEvent(from: event1)]
        ]

        // Both events should still be in the store since the first batch failed
        await self.verifyEvents([
            try createStoredFeatureEvent(from: event1),
            try createStoredFeatureEvent(from: event2)
        ])
    }

    func testFlushLimitsToMaxBatchesPerFlush() async throws {
        // Store 15 batches worth of events (batch size = 2, so 30 events)
        let eventsPerBatch = 2
        let totalBatches = 15
        let totalEvents = eventsPerBatch * totalBatches

        var storedEvents: [PaywallEvent] = []
        for _ in 0..<totalEvents {
            let event = await self.storeRandomEvent()
            storedEvents.append(event)
        }

        // Flush with batch size 2, should only send 10 batches (20 events)
        let result = try await self.manager.flushAllEvents(batchSize: eventsPerBatch)
        let expectedEventsFlushed = eventsPerBatch * EventsManager.maxBatchesPerFlush
        expect(result) == expectedEventsFlushed

        // Verify exactly 10 batches were sent
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(EventsManager.maxBatchesPerFlush))

        // Verify the first 10 batches match expected events
        for batchIndex in 0..<EventsManager.maxBatchesPerFlush {
            let batchStartIndex = batchIndex * eventsPerBatch
            let batchEndIndex = batchStartIndex + eventsPerBatch
            let expectedBatch = try storedEvents[batchStartIndex..<batchEndIndex].map {
                try createStoredFeatureEvent(from: $0)
            }
            expect(self.api.invokedPostPaywallEventsParameters[batchIndex]) == expectedBatch
        }

        // Verify remaining events are still in store
        let remainingEvents = await self.store.storedEvents
        let expectedRemainingCount = totalEvents - expectedEventsFlushed
        expect(remainingEvents).to(haveCount(expectedRemainingCount))
    }

    #if swift(>=5.9)
    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    func testCannotFlushMultipleTimesInParallel() async throws {
        // The way this test is written does not work in iOS 15.
        // The second Task does not start until the first one is done.
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        let event1 = await self.storeRandomEvent()
        _ = await self.storeRandomEvent()

        // Creates a stream and its continuation
        let continuation = AsyncStream<Void>.makeStream()

        // Set up the mock to wait for our signal
        self.api.stubbedPostPaywallEventsCallback = { completion in
            Task {
                // This waits until something is sent through the stream
                await continuation.stream.first { _ in true }
                // Once we receive the signal, call completion
                completion(nil)
            }
        }

        let manager = self.manager!
        async let result1 = manager.flushAllEvents(batchSize: 1)
        async let result2 = manager.flushAllEvents(batchSize: 1)

        // Signal the API call to complete
        continuation.continuation.yield()
        continuation.continuation.finish()

        // Wait for both results
        let results = try await [result1, result2]
        expect(Set(results)) == [2, 0]

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(2))
        expect(self.api.invokedPostPaywallEventsParameters.first) == [
            try createStoredFeatureEvent(from: event1)
        ]

        self.logger.verifyMessageWasLogged(
            Strings.paywalls.event_flush_already_in_progress,
            level: .debug,
            expectedCount: 1
        )
    }
    #endif

    // MARK: - flushAllEvents with ad events

    func testAdFlushPreservesEventsAppendedWhileShortBatchIsUploading() async throws {
        let adStore = AdEventStore(handler: MockFileHandler())
        self.createManagerWithAdEvents(adEventStore: adStore)
        let manager = try XCTUnwrap(self.manager)

        let firstEvent: AdEvent = .randomDisplayedEvent()
        let newEvents: [AdEvent] = [.randomDisplayedEvent(), .randomDisplayedEvent()]
        await manager.track(adEvent: firstEvent)
        self.api.stubbedPostAdEventsCallback = { completion in
            Task {
                for event in newEvents {
                    await manager.track(adEvent: event)
                }
                completion(nil)
            }
        }

        let firstFlush = try await manager.flushAllEvents(batchSize: 10)
        expect(firstFlush) == 1
        let firstBatch = [try self.createStoredAdEvent(from: firstEvent)]
        expect(self.api.invokedPostAdEventsParameters) == [firstBatch]

        self.api.stubbedPostAdEventsCallback = nil
        let secondFlush = try await manager.flushAllEvents(batchSize: 10)
        expect(secondFlush) == newEvents.count
        let secondBatch = try newEvents.map(self.createStoredAdEvent(from:))
        expect(self.api.invokedPostAdEventsParameters) == [firstBatch, secondBatch]
    }

    func testAdFlushWithLineSeparatorPreservesEventsTrackedWhileUploading() async throws {
        self.createManagerWithAdEvents(adEventStore: AdEventStore(handler: MockFileHandler()))
        let manager = try XCTUnwrap(self.manager)

        let firstEvent: AdEvent = .randomDisplayedEvent(placement: "home\u{2028}screen")
        let nextEvent: AdEvent = .randomDisplayedEvent()
        await manager.track(adEvent: firstEvent)
        self.api.stubbedPostAdEventsCallback = { completion in
            Task {
                await manager.track(adEvent: nextEvent)
                completion(nil)
            }
        }

        let firstFlush = try await manager.flushAllEvents(batchSize: 10)
        self.api.stubbedPostAdEventsCallback = nil
        let secondFlush = try await manager.flushAllEvents(batchSize: 10)

        expect(firstFlush) == 1
        expect(secondFlush) == 1
        expect(self.api.invokedPostAdEventsParameters) == [
            [try self.createStoredAdEvent(from: firstEvent)],
            [try self.createStoredAdEvent(from: nextEvent)]
        ]
    }

    func testAdFlushAcknowledgesMalformedRowsWithUploadedEvents() async throws {
        let handler = MockFileHandler()
        self.createManagerWithAdEvents(adEventStore: AdEventStore(handler: handler))
        let firstEvent: AdEvent = .randomDisplayedEvent()
        let secondEvent: AdEvent = .randomDisplayedEvent()
        let nextEvent: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: firstEvent)
        try await handler.append(line: "malformed event")
        await self.manager.track(adEvent: secondEvent)
        await self.manager.track(adEvent: nextEvent)

        let firstFlush = try await self.manager.flushAllEvents(batchSize: 3)
        let secondFlush = try await self.manager.flushAllEvents(batchSize: 3)

        expect(firstFlush) == 2
        expect(secondFlush) == 1
        let firstBatch = try [firstEvent, secondEvent].map(self.createStoredAdEvent(from:))
        expect(self.api.invokedPostAdEventsParameters) == [firstBatch, [try self.createStoredAdEvent(from: nextEvent)]]
    }

    func testAdFlushDiscardsMalformedOnlyBatchWithoutUploading() async throws {
        let handler = MockFileHandler()
        self.createManagerWithAdEvents(adEventStore: AdEventStore(handler: handler))
        try await handler.append(line: "malformed event")
        let event: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: event)

        let firstFlush = try await self.manager.flushAllEvents(batchSize: 1)
        expect(firstFlush) == 0
        expect(self.api.invokedPostAdEvents) == false

        let secondFlush = try await self.manager.flushAllEvents(batchSize: 1)
        expect(secondFlush) == 1
        expect(self.api.invokedPostAdEventsParameters) == [[try self.createStoredAdEvent(from: event)]]
        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.ad_event_flush_discarding_malformed_rows(1),
            level: .warn,
            expectedCount: 1
        )
    }

    func testAdFlushSkipsAcknowledgementWhenReadFails() async throws {
        struct ReadError: Error {}

        let handler = MockFileHandler()
        self.createManagerWithAdEvents(adEventStore: AdEventStore(handler: handler))
        let event: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: event)
        await handler.setReadLinesError(ReadError())

        let firstFlush = try await self.manager.flushAllEvents(batchSize: 10)
        expect(firstFlush) == 0
        expect(self.api.invokedPostAdEvents) == false
        let removeCallCount = await handler.removeFirstLinesCallCount
        expect(removeCallCount) == 0

        let secondFlush = try await self.manager.flushAllEvents(batchSize: 10)
        expect(secondFlush) == 1
        expect(self.api.invokedPostAdEventsParameters) == [[try self.createStoredAdEvent(from: event)]]
    }

    func testAdFlushAcknowledgesOnlyFetchedRowsOnSuccessfullySyncedError() async throws {
        let handler = MockFileHandler()
        self.createManagerWithAdEvents(adEventStore: AdEventStore(handler: handler))
        let manager = try XCTUnwrap(self.manager)
        try await handler.append(line: "malformed event")
        let firstEvent: AdEvent = .randomDisplayedEvent()
        let nextEvent: AdEvent = .randomDisplayedEvent()
        await manager.track(adEvent: firstEvent)
        let error: BackendError = .networkError(.errorResponse(.defaultResponse, .invalidRequest))
        self.api.stubbedPostAdEventsCallback = { completion in
            Task {
                await manager.track(adEvent: nextEvent)
                completion(error)
            }
        }

        await expect { try await manager.flushAllEvents(batchSize: 10) }.to(throwError(error))
        self.api.stubbedPostAdEventsCallback = nil

        let secondFlush = try await manager.flushAllEvents(batchSize: 10)
        expect(secondFlush) == 1
        let firstBatch = [try self.createStoredAdEvent(from: firstEvent)]
        let secondBatch = [try self.createStoredAdEvent(from: nextEvent)]
        expect(self.api.invokedPostAdEventsParameters) == [firstBatch, secondBatch]
    }

    func testAdFlushRetainsEntireBatchOnRetryableError() async throws {
        let handler = MockFileHandler()
        let adStore = AdEventStore(handler: handler)
        self.createManagerWithAdEvents(adEventStore: adStore)
        try await handler.append(line: "malformed event")
        let event: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: event)
        let error: BackendError = .networkError(.offlineConnection())
        self.api.stubbedPostAdEventsCompletionResult = error

        await expect { try await self.manager.flushAllEvents(batchSize: 10) }.to(throwError(error))
        let retainedBatch = await adStore.fetch(10)
        let expectedEvents = [try self.createStoredAdEvent(from: event)]
        expect(retainedBatch.consumedLineCount) == 2
        expect(retainedBatch.events) == expectedEvents

        self.api.stubbedPostAdEventsCompletionResult = nil
        let retriedFlush = try await self.manager.flushAllEvents(batchSize: 10)
        expect(retriedFlush) == 1
        expect(self.api.invokedPostAdEventsParameters) == [expectedEvents, expectedEvents]
        let remainingBatch = await adStore.fetch(10)
        expect(remainingBatch.consumedLineCount) == 0
    }

    func testDisablingRecordingStillUploadsPreviouslyStoredEvents() async throws {
        self.createManagerWithAdEvents()
        let tracker = AdTracker(eventsManager: self.manager, enabled: true)
        await self.manager.track(adEvent: .randomDisplayedEvent())

        tracker.isEnabled = false
        let flushed = try await self.manager.flushAllEvents(batchSize: 10)

        expect(flushed) == 1
        expect(self.api.invokedPostAdEventsParameters.first).to(haveCount(1))
        expect(tracker.isEnabled) == false
    }

    func testFlushAllEventsFlushesFeatureAndAdEvents() async throws {
        self.createManagerWithAdEvents()

        // Store feature events (use non-priority events to avoid auto-flush)
        let featureEvent1: PaywallEvent = .close(.random(), .random())
        let featureEvent2: PaywallEvent = .cancel(.random(), .random())
        await self.manager.track(featureEvent: featureEvent1)
        await self.manager.track(featureEvent: featureEvent2)

        // Store ad events
        let adEvent1: AdEvent = .randomDisplayedEvent()
        let adEvent2: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: adEvent1)
        await self.manager.track(adEvent: adEvent2)

        let result = try await self.manager.flushAllEvents(batchSize: 10)

        // Should have flushed both types
        expect(result) == 4

        // Both stores should be empty
        await self.verifyEmptyStore()
        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostAdEvents) == true
    }

    func testAdFlushSuccessIsLoggedAfterClearingStoredEvents() async throws {
        let logger = try XCTUnwrap(self.logger)
        defer { self.manager = nil }
        self.createManagerWithAdEvents {
            logger.verifyMessageWasNotLogged(EventsManagerStrings.ad_events_flushed_successfully)
        }
        await self.manager.track(adEvent: .randomDisplayedEvent())

        let result = try await self.manager.flushAllEvents(batchSize: 10)

        expect(result) == 1
        self.logger.verifyMessageWasLogged(EventsManagerStrings.ad_events_flushed_successfully)
    }

    func testFlushAllEventsReturnsZeroWhenBothStoresEmpty() async throws {
        self.createManagerWithAdEvents()

        let result = try await self.manager.flushAllEvents(batchSize: 1)
        expect(result) == 0
    }

    func testFlushAllEventsOnlyFlushesFeatureEventsWhenAdStoreEmpty() async throws {
        self.createManagerWithAdEvents()

        let featureEvent: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: featureEvent)

        let result = try await self.manager.flushAllEvents(batchSize: 10)

        expect(result) == 1

        let featureEvents = await self.store.storedEvents
        expect(featureEvents).to(beEmpty())
        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostAdEvents) == false
    }

    func testFlushAllEventsOnlyFlushesAdEventsWhenFeatureStoreEmpty() async throws {
        self.createManagerWithAdEvents()

        let adEvent1: AdEvent = .randomDisplayedEvent()
        let adEvent2: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: adEvent1)
        await self.manager.track(adEvent: adEvent2)

        let result = try await self.manager.flushAllEvents(batchSize: 10)

        expect(result) == 2

        await self.verifyEmptyStore()
        expect(self.api.invokedPostPaywallEvents) == false
        expect(self.api.invokedPostAdEvents) == true
    }

    func testFlushAllEventsThrowsIfFeatureEventsFlushFails() async throws {
        self.createManagerWithAdEvents()

        let featureEvent: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: featureEvent)

        let adEvent: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: adEvent)

        let expectedError: NetworkError = .offlineConnection()
        self.api.stubbedPostPaywallEventsCompletionResult = .networkError(expectedError)

        do {
            _ = try await self.manager.flushAllEvents(batchSize: 10)
            fail("Expected error")
        } catch BackendError.networkError(expectedError) {
            // Expected
        } catch {
            throw error
        }

        // Feature event should still be in store
        let featureEvents = await self.store.storedEvents
        expect(featureEvents).to(haveCount(1))

        // Ad events API should not have been called (not flushed if feature flush failed)
        expect(self.api.invokedPostAdEvents) == false
    }

    func testFlushAllEventsThrowsIfAdEventsFlushFails() async throws {
        self.createManagerWithAdEvents()

        let featureEvent: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: featureEvent)

        let adEvent: AdEvent = .randomDisplayedEvent()
        await self.manager.track(adEvent: adEvent)

        let expectedError: NetworkError = .offlineConnection()
        self.api.stubbedPostAdEventsCompletionResult = .networkError(expectedError)

        do {
            _ = try await self.manager.flushAllEvents(batchSize: 10)
            fail("Expected error")
        } catch BackendError.networkError(expectedError) {
            // Expected
        } catch {
            throw error
        }

        // Feature event should be flushed (succeeded first)
        let featureEvents = await self.store.storedEvents
        expect(featureEvents).to(beEmpty())

        // Ad events should have been attempted
        expect(self.api.invokedPostAdEvents) == true
    }

    // MARK: - isPriorityEvent

    func testPaywallImpressionIsPriorityEvent() {
        let event: PaywallEvent = .impression(.random(), .random())
        expect(event.isPriorityEvent) == true
    }

    func testPaywallCancelIsNotPriorityEvent() {
        let event: PaywallEvent = .cancel(.random(), .random())
        expect(event.isPriorityEvent) == false
    }

    func testPaywallCloseIsNotPriorityEvent() {
        let event: PaywallEvent = .close(.random(), .random())
        expect(event.isPriorityEvent) == false
    }

    func testCustomPaywallImpressionIsPriorityEvent() {
        let event = CustomPaywallEvent.impression(.init(), .init(paywallId: "test"))
        expect(event.isPriorityEvent) == true
    }

    // MARK: - Priority Event Flush

    func testPriorityEventTriggersImmediateFlush() async throws {
        let event: PaywallEvent = .impression(.random(), .random())

        await self.manager.track(featureEvent: event)
        try await self.waitForPriorityFlush()

        expect(self.api.invokedPostPaywallEvents) == true
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(1))
        await self.verifyEmptyStore()

        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_draining,
            level: .debug
        )
    }

    func testNonPriorityEventDoesNotTriggerFlush() async throws {
        let event: PaywallEvent = .close(.random(), .random())

        await self.manager.track(featureEvent: event)

        expect(self.api.invokedPostPaywallEvents) == false
        let events = await self.store.storedEvents
        expect(events).to(haveCount(1))

        self.logger.verifyMessageWasNotLogged(
            EventsManagerStrings.priority_flush_draining,
            level: .debug
        )
    }

    // MARK: - Priority Flush Rate Limiting

    func testPriorityFlushIsRateLimitedAfterExceedingMaxCalls() async throws {
        let rateLimiter = RateLimiter(maxCalls: 2, period: 60)
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: nil,
            priorityFlushRateLimiter: rateLimiter
        )

        // First two priority events should trigger flushes
        let event1: PaywallEvent = .impression(.random(), .random())
        let event2: PaywallEvent = .impression(.random(), .random())
        await self.manager.track(featureEvent: event1)
        try await self.waitForPriorityFlush()
        await self.manager.track(featureEvent: event2)
        try await self.waitForPriorityFlush()

        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(2))
        await self.verifyEmptyStore()

        // Third priority event should be rate-limited: event stored but no flush
        let event3: PaywallEvent = .impression(.random(), .random())
        await self.manager.track(featureEvent: event3)
        try await self.waitForPriorityFlush()

        // No additional flush call
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(2))
        // Event is still stored
        let events = await self.store.storedEvents
        expect(events).to(haveCount(1))

        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_rate_limited(maxCalls: 2, period: 60),
            level: .warn
        )
    }

    func testPriorityFlushProceedsWithinRateLimit() async throws {
        let rateLimiter = RateLimiter(maxCalls: 5, period: 60)
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: nil,
            priorityFlushRateLimiter: rateLimiter
        )

        // Track 5 priority events — all should flush (within the limit)
        for _ in 0..<5 {
            let event: PaywallEvent = .impression(.random(), .random())
            await self.manager.track(featureEvent: event)
            try await self.waitForPriorityFlush()
        }

        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(5))
        await self.verifyEmptyStore()

        self.logger.verifyMessageWasNotLogged(
            EventsManagerStrings.priority_flush_rate_limited(maxCalls: 5, period: 60),
            level: .warn
        )
    }

    #if compiler(>=6)
    func testFlushDuringDrainIsRejected() async throws {
        // The way this test is written does not work in iOS 15.
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        // Store a non-priority event
        let event1: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: event1)

        let apiCallCount = Atomic<Int>(0)
        let firstCallContinuation = AsyncStream<Void>.makeStream()
        let secondCallContinuation = AsyncStream<Void>.makeStream()

        self.api.stubbedPostPaywallEventsCallback = { completion in
            Task {
                let count = apiCallCount.value
                apiCallCount.value = count + 1

                if count == 0 {
                    await firstCallContinuation.stream.first { _ in true }
                } else if count == 1 {
                    await secondCallContinuation.stream.first { _ in true }
                }
                completion(nil)
            }
        }

        let manager = self.manager!

        // Start a flush — held by delayed first API call
        async let flushResult = manager.flushFeatureEvents(batchSize: 50)

        try await Task.sleep(nanoseconds: 50_000_000)

        // Track a priority event while flush is in progress — queues pending flush
        let event2: PaywallEvent = .impression(.random(), .random())
        await manager.track(featureEvent: event2)

        // Complete first API call — drain starts, held by delayed second API call
        firstCallContinuation.continuation.yield()
        firstCallContinuation.continuation.finish()

        try await Task.sleep(nanoseconds: 50_000_000)

        // Drain is now in progress. Launch a concurrent flush in a separate Task
        // so it competes for the actor. It should be rejected because the drain
        // holds the flushInProgress flag.
        let concurrentResult: Atomic<Int?> = .init(nil)
        Task {
            let result = try await manager.flushFeatureEvents(batchSize: 50)
            concurrentResult.value = result
        }

        // Give the concurrent task time to enqueue on the actor
        try await Task.sleep(nanoseconds: 100_000_000)

        // Complete the drain
        secondCallContinuation.continuation.yield()
        secondCallContinuation.continuation.finish()

        _ = try await flushResult

        // Wait for the concurrent task to complete
        try await Task.sleep(nanoseconds: 100_000_000)

        // The concurrent flush should have returned 0 (rejected).
        // If flushInProgress is not held during the drain, this would be nil
        // (task still waiting) or non-zero (flushed concurrently).
        expect(concurrentResult.value) == 0

        self.logger.verifyMessageWasLogged(
            Strings.paywalls.event_flush_already_in_progress,
            level: .debug
        )

        await self.verifyEmptyStore()
    }

    func testPriorityFlushCoalescesWhenFlushInProgress() async throws {
        // The way this test is written does not work in iOS 15.
        // The second Task does not start until the first one is done.
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        // Store a non-priority event so there's something to flush
        let event1: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: event1)

        // Set up the mock to delay the API response
        let continuation = AsyncStream<Void>.makeStream()
        let callCount = Atomic<Int>(0)

        self.api.stubbedPostPaywallEventsCallback = { completion in
            Task {
                let count = callCount.value
                callCount.value = count + 1

                if count == 0 {
                    // Only delay the first call
                    await continuation.stream.first { _ in true }
                }
                completion(nil)
            }
        }

        let manager = self.manager!

        // Start a normal flush — this will be held by the delayed API response
        async let flushResult = manager.flushFeatureEvents(batchSize: 50)

        // Give the flush task time to start
        try await Task.sleep(nanoseconds: 50_000_000)

        // Track a priority event while the flush is in progress
        // This should queue a pending priority flush instead of starting a new one
        let event2: PaywallEvent = .impression(.random(), .random())
        await manager.track(featureEvent: event2)

        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_queued,
            level: .debug
        )

        // Signal the first API call to complete
        continuation.continuation.yield()
        continuation.continuation.finish()

        // Wait for the initial flush to complete
        _ = try await flushResult
        try await self.waitForPriorityFlush()

        // The drain should have picked up and flushed the priority event
        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_draining,
            level: .debug
        )

        // All events should have been flushed
        await self.verifyEmptyStore()
        // First call: event1 from the manual flush; second call: event2 from the drain
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(2))
    }

    func testQueuedPriorityEventsDoNotExhaustRateLimiter() async throws {
        // The way this test is written does not work in iOS 15.
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        // Use a rate limiter with maxCalls=2 so we can verify it's not exhausted
        let rateLimiter = RateLimiter(maxCalls: 2, period: 60)
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: nil,
            priorityFlushRateLimiter: rateLimiter
        )

        // Store a non-priority event to flush
        let event1: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: event1)

        // Set up the mock to delay the API response
        let continuation = AsyncStream<Void>.makeStream()
        let callCount = Atomic<Int>(0)

        self.api.stubbedPostPaywallEventsCallback = { completion in
            Task {
                let count = callCount.value
                callCount.value = count + 1

                if count == 0 {
                    await continuation.stream.first { _ in true }
                }
                completion(nil)
            }
        }

        let manager = self.manager!

        // Start a flush — held by delayed API response
        async let flushResult = manager.flushFeatureEvents(batchSize: 50)

        try await Task.sleep(nanoseconds: 50_000_000)

        // Track 3 priority events while flush is in progress.
        // These should all coalesce into a single pending priority flush,
        // NOT exhaust the rate limiter (which only allows 2 calls).
        for _ in 0..<3 {
            let event: PaywallEvent = .impression(.random(), .random())
            await manager.track(featureEvent: event)
        }

        // Release the first flush
        continuation.continuation.yield()
        continuation.continuation.finish()
        _ = try await flushResult
        try await self.waitForPriorityFlush()

        // The drain should have flushed the 3 queued events
        await self.verifyEmptyStore()

        // Now track another priority event — it should still flush
        // because the rate limiter was only consumed once (by the drain), not 3 times
        let finalEvent: PaywallEvent = .impression(.random(), .random())
        await manager.track(featureEvent: finalEvent)
        try await self.waitForPriorityFlush()

        // Should NOT be rate limited — the rate limiter should have capacity remaining
        self.logger.verifyMessageWasNotLogged(
            EventsManagerStrings.priority_flush_rate_limited(maxCalls: 2, period: 60),
            level: .warn
        )
        await self.verifyEmptyStore()
    }
    func testPendingPriorityFlushDrainsAfterFlushError() async throws {
        // The way this test is written does not work in iOS 15.
        try AvailabilityChecks.iOS16APIAvailableOrSkipTest()

        // Store a non-priority event so there's something to flush
        let event1: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: event1)

        // Set up the mock to delay the API response and fail the first call
        let continuation = AsyncStream<Void>.makeStream()
        let callCount = Atomic<Int>(0)

        self.api.stubbedPostPaywallEventsCallback = { completion in
            Task {
                let count = callCount.value
                callCount.value = count + 1

                if count == 0 {
                    await continuation.stream.first { _ in true }
                    // First call fails with a non-synced error
                    completion(.networkError(.offlineConnection()))
                } else {
                    completion(nil)
                }
            }
        }

        let manager = self.manager!

        // Start a flush — held by delayed API response
        async let flushResult: Int = {
            do {
                return try await manager.flushFeatureEvents(batchSize: 50)
            } catch {
                return -1
            }
        }()

        try await Task.sleep(nanoseconds: 50_000_000)

        // Track a priority event while flush is in progress — should queue
        let event2: PaywallEvent = .impression(.random(), .random())
        await manager.track(featureEvent: event2)

        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_queued,
            level: .debug
        )

        // Complete the first flush (which will fail)
        continuation.continuation.yield()
        continuation.continuation.finish()
        _ = await flushResult
        try await self.waitForPriorityFlush()

        // The drain should have picked up and flushed the remaining events despite the error
        self.logger.verifyMessageWasLogged(
            EventsManagerStrings.priority_flush_draining,
            level: .debug
        )

        await self.verifyEmptyStore()
    }
    #endif

    func testScheduledFlushStillWorksWhenPriorityFlushIsRateLimited() async throws {
        let rateLimiter = RateLimiter(maxCalls: 1, period: 60)
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: self.store,
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID,
            adEventStore: nil,
            priorityFlushRateLimiter: rateLimiter
        )

        // First priority event flushes
        let event1: PaywallEvent = .impression(.random(), .random())
        await self.manager.track(featureEvent: event1)
        try await self.waitForPriorityFlush()
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(1))

        // Second priority event is rate-limited — stored but not flushed
        let event2: PaywallEvent = .impression(.random(), .random())
        await self.manager.track(featureEvent: event2)
        try await self.waitForPriorityFlush()
        expect(self.api.invokedPostPaywallEventsParameters).to(haveCount(1))

        // Scheduled flush should still pick up the stored event
        let result = try await self.manager.flushFeatureEvents(
            batchSize: EventsManager.defaultEventBatchSize
        )
        expect(result) == 1
        await self.verifyEmptyStore()
    }

    // MARK: -

    private static let userID = "nacho"

}

// MARK: - Private

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension EventsManagerTests {

    func usePersistedFeatureEventStore(in directory: URL) throws -> FileHandler {
        let handler = try FileHandler(directory.appendingPathComponent("feature_events"))
        self.manager = .init(
            internalAPI: self.api,
            userProvider: self.userProvider,
            store: FeatureEventStore(handler: handler),
            systemInfo: MockSystemInfo(finishTransactions: true),
            appSessionID: self.appSessionID
        )
        return handler
    }

    /// Waits briefly for fire-and-forget priority flush Tasks to complete.
    func waitForPriorityFlush() async throws {
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Stores a non-priority event that won't trigger an automatic flush.
    func storeRandomEvent() async -> PaywallEvent {
        let event: PaywallEvent = .close(.random(), .random())
        await self.manager.track(featureEvent: event)

        return event
    }

    func verifyEmptyStore(file: FileString = #filePath, line: UInt = #line) async {
        let events = await self.store.storedEvents
        expect(file: file, line: line, events).to(beEmpty())
    }

    func verifyEvents(
        _ expected: [StoredFeatureEvent],
        file: FileString = #filePath,
        line: UInt = #line
    ) async {
        let events = await self.store.storedEvents
        expect(file: file, line: line, events) == expected
    }

    func createStoredFeatureEvent(from event: PaywallEvent) throws -> StoredFeatureEvent {
        return try XCTUnwrap(.init(event: event,
                                   userID: Self.userID,
                                   feature: .paywalls,
                                   appSessionID: self.appSessionID,
                                   eventDiscriminator: nil))
    }

    func createStoredAdEvent(from event: AdEvent) throws -> StoredAdEvent {
        return try XCTUnwrap(.init(event: event, userID: Self.userID, appSessionID: self.appSessionID))
    }

}

// MARK: - MockFeatureEventStore

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private actor MockFeatureEventStore: FeatureEventStoreType {

    var storedEvents: [StoredFeatureEvent] = []

    func store(_ storedEvent: StoredFeatureEvent) {
        self.storedEvents.append(storedEvent)
    }

    func fetch(_ count: Int) -> EventBatch<StoredFeatureEvent> {
        let events = Array(self.storedEvents.prefix(count))
        return .init(events: events, consumedLineCount: events.count)
    }

    func clear(_ count: Int) {
        self.storedEvents.removeFirst(min(count, self.storedEvents.count))
    }

}

// MARK: - MockAdEventStore

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private actor MockAdEventStore: AdEventStoreType {

    var storedEvents: [StoredAdEvent] = []
    private let onClear: @Sendable () -> Void

    init(onClear: @escaping @Sendable () -> Void = {}) {
        self.onClear = onClear
    }

    func store(_ storedEvent: StoredAdEvent) {
        self.storedEvents.append(storedEvent)
    }

    func fetch(_ count: Int) -> EventBatch<StoredAdEvent> {
        let events = Array(self.storedEvents.prefix(count))
        return .init(events: events, consumedLineCount: events.count)
    }

    func clear(_ count: Int) {
        self.storedEvents.removeFirst(min(count, self.storedEvents.count))
        self.onClear()
    }

}
