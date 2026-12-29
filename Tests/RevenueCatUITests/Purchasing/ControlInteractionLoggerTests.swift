//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  ComponentInteractionLoggerTests.swift
//
//  Created by RevenueCat on 4/6/26.
//

import Foundation
import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
@MainActor
class ComponentInteractionLoggerTests: TestCase {

    func testTracking() async throws {
        let trackedEvents: Atomic<[PaywallEvent]> = .init([])

        let tracker = PaywallEventTracker(
            purchases: MockPurchases(
                purchase: { _, _, _ in
                    (transaction: nil, customerInfo: TestData.customerInfo, userCancelled: false)
                },
                restorePurchases: { TestData.customerInfo },
                trackEvent: { event in
                    trackedEvents.modify { $0.append(event) }
                },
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

        let interactionData = PaywallEvent.ComponentInteractionData(
            componentType: .text,
            componentName: "link_copy",
            componentValue: "navigate_to_url",
            componentURL: URL(string: "https://example.com/docs")
        )

        let logger = tracker.componentInteractionLogger(sessionID: eventData.sessionIdentifier)

        expect(logger(interactionData)) == false

        tracker.trackPaywallImpression(eventData)

        expect(logger(interactionData)) == true

        await Task(priority: .low) {
            await Task.yield()
        }.value

        let interactionEvent = try XCTUnwrap(trackedEvents.value.first(where: {
            if case .componentInteraction = $0 { return true }
            return false
        }))

        guard case let .componentInteraction(_, data, interaction) = interactionEvent else {
            fail("Expected componentInteraction event")
            return
        }

        expect(data.sessionIdentifier) == eventData.sessionIdentifier
        expect(interaction.componentType) == .text
        expect(interaction.componentName) == "link_copy"
        expect(interaction.componentValue) == "navigate_to_url"
        expect(interaction.componentURL) == URL(string: "https://example.com/docs")
    }

    func testOnInteractionHandlerReceivesContractKeysOnlyAfterImpression() async throws {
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
        let interactionData = PaywallEvent.ComponentInteractionData(
            componentType: .tab,
            componentName: "plans",
            componentValue: "annual",
            originIndex: 0,
            destinationIndex: 1
        )
        let received: Atomic<[PaywallInteractionEvent]> = .init([])
        let logger = tracker.componentInteractionLogger(
            sessionID: eventData.sessionIdentifier,
            onInteraction: .init { event in received.modify { $0.append(event) } }
        )

        expect(logger(interactionData)) == false
        await Task.yield()
        expect(received.value).to(beEmpty())

        tracker.trackPaywallImpression(eventData)
        expect(logger(interactionData)) == true
        await expect(received.value).toEventually(haveCount(1))

        let event = try XCTUnwrap(received.value.first)
        expect(Set(event.rawProperties.keys).isSubset(of: PaywallInteractionEvent.Keys.all)) == true
        expect(event.property(for: PaywallInteractionEvent.Keys.sessionId)) == eventData.sessionIdentifier.uuidString
        expect(event.property(for: PaywallInteractionEvent.Keys.offeringId)) == eventData.offeringIdentifier
        expect(event.property(for: PaywallInteractionEvent.Keys.componentType))
            == PaywallInteractionEvent.ComponentTypes.tab
        expect(event.property(for: PaywallInteractionEvent.Keys.componentValue)) == "annual"
        expect(event.property(for: PaywallInteractionEvent.Keys.componentName)) == "plans"
        expect(event.property(for: PaywallInteractionEvent.Keys.originIndex)) == 0
        expect(event.property(for: PaywallInteractionEvent.Keys.destinationIndex)) == 1
        expect(event.property(for: PaywallInteractionEvent.Keys.darkMode)) == false
        expect(event.property(for: PaywallInteractionEvent.Keys.timestamp)).toNot(beNil())
        expect(event.property(for: PaywallInteractionEvent.Keys.componentUrl)).to(beNil())
    }

    func testOnInteractionHandlerReceivesEveryContractKeyWhenFullyPopulated() async throws {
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
            paywallIdentifier: "pw_123",
            offeringIdentifier: TestData.offeringWithIntroOffer.identifier,
            paywallRevision: 7,
            sessionID: .init(),
            displayMode: .fullScreen,
            localeIdentifier: "en_US",
            darkMode: false
        )
        let interactionData = PaywallEvent.ComponentInteractionData(
            componentType: .carousel,
            componentName: "hero",
            componentValue: "page_change",
            componentURL: URL(string: "https://example.com"),
            originIndex: 0,
            destinationIndex: 1,
            originContextName: "first",
            destinationContextName: "second",
            defaultIndex: 0,
            originPackageIdentifier: "monthly",
            destinationPackageIdentifier: "annual",
            defaultPackageIdentifier: "monthly",
            originProductIdentifier: "com.app.monthly",
            destinationProductIdentifier: "com.app.annual",
            defaultProductIdentifier: "com.app.monthly",
            currentPackageIdentifier: "monthly",
            resultingPackageIdentifier: "annual",
            currentProductIdentifier: "com.app.monthly",
            resultingProductIdentifier: "com.app.annual"
        )
        let received: Atomic<[PaywallInteractionEvent]> = .init([])
        let logger = tracker.componentInteractionLogger(
            sessionID: eventData.sessionIdentifier,
            onInteraction: .init { event in received.modify { $0.append(event) } }
        )

        tracker.trackPaywallImpression(eventData)
        expect(logger(interactionData)) == true
        await expect(received.value).toEventually(haveCount(1))

        let event = try XCTUnwrap(received.value.first)
        expect(Set(event.rawProperties.keys)) == PaywallInteractionEvent.Keys.all
        expect(event.property(for: PaywallInteractionEvent.Keys.paywallId)) == "pw_123"
        expect(event.property(for: PaywallInteractionEvent.Keys.componentUrl)) == "https://example.com"
        expect(event.property(for: PaywallInteractionEvent.Keys.resultingProductId)) == "com.app.annual"
    }

    func testInteractionOnNonPaywallStepSendsOnlyAFlowEvent() async throws {
        let fixture = Self.makeFixture()
        let logger = fixture.makeLogger(sessionID: nil, flowStep: Self.flowStep)

        expect(logger(Self.tabInteraction)) == false

        await expect(fixture.flowEvents.value).toEventually(haveCount(1))
        expect(fixture.trackedEvents.value).to(beEmpty())
        expect(fixture.interactions.value).to(beEmpty())

        let event = try XCTUnwrap(fixture.flowEvents.value.first)
        expect(Set(event.rawProperties.keys)) == [
            "event_type", "event_id", "timestamp", "locale", "flow_id", "flow_name", "step_id", "step_type",
            "screen_type", "screen_name", "trace_id", "component_type", "component_name", "component_value",
            "origin_index", "destination_index"
        ]
        expect(event.property(for: FlowEvent.Keys.eventType)) == FlowEvent.EventTypes.flowComponentInteracted
        expect(event.property(for: FlowEvent.Keys.flowId)) == "wf_1"
        expect(event.property(for: FlowEvent.Keys.flowName)) == "Onboarding"
        expect(event.property(for: FlowEvent.Keys.stepId)) == "step_1"
        expect(event.property(for: FlowEvent.Keys.stepType)) == "screen"
        expect(event.property(for: FlowEvent.Keys.screenType)) == ["survey"]
        expect(event.property(for: FlowEvent.Keys.screenName)) == "Question"
        expect(event.property(for: FlowEvent.Keys.traceId)) == "trace_1"
        expect(event.property(for: FlowEvent.Keys.componentType)) == PaywallInteractionEvent.ComponentTypes.tab
        expect(event.property(for: FlowEvent.Keys.componentValue)) == "three_days"
        expect(event.property(for: FlowEvent.Keys.destinationIndex)) == 1
    }

    func testInteractionOnPaywallStepSendsBothEventsWithTheSameIdAndTimestamp() async throws {
        let fixture = Self.makeFixture()
        let eventData = Self.makeEventData()
        let logger = fixture.makeLogger(sessionID: eventData.sessionIdentifier, flowStep: Self.flowStep)
        fixture.handler.trackPaywallImpression(eventData)

        expect(logger(Self.tabInteraction)) == true

        await expect(fixture.flowInteractions).toEventually(haveCount(1))
        await expect(fixture.interactions.value).toEventually(haveCount(1))
        await expect(fixture.trackedInteractions).toEventually(haveCount(1))

        let tracked = try XCTUnwrap(fixture.trackedInteractions.first)
        let interaction = try XCTUnwrap(fixture.interactions.value.first)
        let flowEvent = try XCTUnwrap(fixture.flowInteractions.first)
        let eventID = tracked.creationData.id.uuidString
        expect(interaction.property(for: PaywallInteractionEvent.Keys.eventId)) == eventID
        expect(flowEvent.property(for: FlowEvent.Keys.eventId)) == eventID
        expect(flowEvent.property(for: FlowEvent.Keys.timestamp)).toNot(beNil())
        expect(flowEvent.property(for: FlowEvent.Keys.timestamp))
            == interaction.property(for: PaywallInteractionEvent.Keys.timestamp)
        expect(flowEvent.property(for: FlowEvent.Keys.stepId)) == "step_1"
        expect(flowEvent.property(for: FlowEvent.Keys.sessionId)) == eventData.sessionIdentifier.uuidString
        expect(flowEvent.property(for: FlowEvent.Keys.offeringId)) == eventData.offeringIdentifier
    }

    func testInteractionCallbackIsCalledBeforeTheFlowEventCallback() async {
        let fixture = Self.makeFixture()
        let eventData = Self.makeEventData()
        fixture.handler.trackPaywallImpression(eventData)
        let callbacks: Atomic<[String]> = .init([])
        fixture.handler.setFlowEventNotifier(.init { _ in callbacks.modify { $0.append("onFlowEvent") } })
        let logger = fixture.handler.componentInteractionLogger(
            sessionID: eventData.sessionIdentifier,
            flowStep: Self.flowStep,
            onInteraction: .init { _ in callbacks.modify { $0.append("onInteraction") } }
        )

        logger(Self.tabInteraction)

        await expect(callbacks.value).toEventually(equal(["onInteraction", "onFlowEvent"]))
    }

    func testRepeatedInteractionsHaveDifferentEventIds() async {
        let fixture = Self.makeFixture()
        let logger = fixture.makeLogger(sessionID: nil, flowStep: Self.flowStep)

        logger(Self.tabInteraction)
        logger(Self.tabInteraction)

        await expect(fixture.flowEvents.value).toEventually(haveCount(2))
        expect(Set(fixture.flowEvents.value.compactMap { $0.property(for: FlowEvent.Keys.eventId) })).to(haveCount(2))
    }

    func testInteractionOnStandalonePaywallOmitsFlowKeys() async throws {
        let fixture = Self.makeFixture()
        let eventData = Self.makeEventData()
        let logger = fixture.makeLogger(sessionID: eventData.sessionIdentifier, flowStep: nil)
        fixture.handler.trackPaywallImpression(eventData)

        logger(Self.tabInteraction)

        await expect(fixture.flowInteractions).toEventually(haveCount(1))
        let event = try XCTUnwrap(fixture.flowInteractions.first)
        expect(event.rawProperties.keys).toNot(contain("flow_id"))
        expect(event.rawProperties.keys).toNot(contain("step_id"))
        expect(event.property(for: FlowEvent.Keys.sessionId)) == eventData.sessionIdentifier.uuidString
        expect(event.property(for: FlowEvent.Keys.componentValue)) == "three_days"
    }

    func testInteractionOutsideThePaywallSessionIsDroppedInBothCallbacks() {
        let fixture = Self.makeFixture()
        let eventData = Self.makeEventData()
        var checkpointEventTypes: [String?] = []
        fixture.handler.checkpointFlowEventHandler = {
            checkpointEventTypes.append($0.property(for: FlowEvent.Keys.eventType))
        }
        let logger = fixture.makeLogger(sessionID: eventData.sessionIdentifier, flowStep: Self.flowStep)

        expect(logger(Self.tabInteraction)) == false
        fixture.handler.trackPaywallImpression(eventData)
        fixture.handler.trackPaywallClose()
        expect(logger(Self.tabInteraction)) == false

        expect(checkpointEventTypes).toNot(contain(FlowEvent.EventTypes.flowComponentInteracted))
        expect(fixture.flowInteractions).to(beEmpty())
        expect(fixture.trackedInteractions).to(beEmpty())
        expect(fixture.interactions.value).to(beEmpty())
    }

    func testFlowOnlyInteractionOnPaywallStepIsNotTrackedNorSentToTheInteractionCallback() async throws {
        let fixture = Self.makeFixture()
        let eventData = Self.makeEventData()
        let logger = fixture.makeLogger(sessionID: eventData.sessionIdentifier, flowStep: Self.flowStep)
        var checkpointInteractions: [FlowEvent] = []
        fixture.handler.checkpointFlowEventHandler = { event in
            guard event.property(for: FlowEvent.Keys.eventType) == FlowEvent.EventTypes.flowComponentInteracted
            else { return }
            checkpointInteractions.append(event)
        }

        logger.sendFlowEventOnly(Self.nextStepInteraction)
        fixture.handler.trackPaywallImpression(eventData)
        logger.sendFlowEventOnly(Self.nextStepInteraction)
        fixture.handler.trackPaywallClose()
        logger.sendFlowEventOnly(Self.nextStepInteraction)

        expect(checkpointInteractions).to(haveCount(1))
        await expect(fixture.flowInteractions).toEventually(haveCount(1))
        await expect(fixture.trackedEvents.value).toEventually(haveCount(2))
        expect(fixture.trackedInteractions).to(beEmpty())
        expect(fixture.interactions.value).to(beEmpty())

        let event = try XCTUnwrap(fixture.flowInteractions.first)
        expect(event.property(for: FlowEvent.Keys.componentType)) == PaywallInteractionEvent.ComponentTypes.button
        expect(event.property(for: FlowEvent.Keys.componentName)) == "Continue"
        expect(event.property(for: FlowEvent.Keys.componentValue)) == "workflow"
        expect(event.property(for: FlowEvent.Keys.stepId)) == "step_1"
        expect(event.property(for: FlowEvent.Keys.sessionId)) == eventData.sessionIdentifier.uuidString
    }

    func testFlowOnlyInteractionOnNonPaywallStepIsSent() async throws {
        let fixture = Self.makeFixture()

        fixture.makeLogger(sessionID: nil, flowStep: Self.flowStep).sendFlowEventOnly(Self.nextStepInteraction)

        await expect(fixture.flowInteractions).toEventually(haveCount(1))
        let event = try XCTUnwrap(fixture.flowInteractions.first)
        expect(event.property(for: FlowEvent.Keys.componentValue)) == "workflow"
        expect(event.rawProperties.keys).toNot(contain("session_id"))
    }

    func testCheckpointHandlerReceivesTheInteractionBeforeTheLoggerReturns() {
        let fixture = Self.makeFixture()
        var received: [FlowEvent] = []
        fixture.handler.checkpointFlowEventHandler = { received.append($0) }
        let logger = fixture.makeLogger(sessionID: nil, flowStep: Self.flowStep)

        logger(Self.tabInteraction)

        expect(received.map { $0.property(for: FlowEvent.Keys.eventType) })
            == [FlowEvent.EventTypes.flowComponentInteracted]
        expect(received.first?.property(for: FlowEvent.Keys.componentValue)) == "three_days"
    }

    func testComponentTypeConstantsMatchWireValues() {
        typealias WireType = ComponentInteractionType
        typealias Constants = PaywallInteractionEvent.ComponentTypes

        expect(Constants.tab) == WireType.tab.rawValue
        expect(Constants.switch) == WireType.toggleSwitch.rawValue
        expect(Constants.carousel) == WireType.carousel.rawValue
        expect(Constants.button) == WireType.button.rawValue
        expect(Constants.text) == WireType.text.rawValue
        expect(Constants.package) == WireType.package.rawValue
        expect(Constants.packageSelectionSheet) == WireType.packageSelectionSheet.rawValue
        expect(Constants.purchaseButton) == WireType.purchaseButton.rawValue
    }

    // MARK: - paywallPurchaseButtonAction factory

    func testPurchaseButtonActionFactory_setsComponentTypeToPurchaseButton() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: "buy_button",
            componentValue: "in_app_checkout"
        )

        expect(data.componentType) == .purchaseButton
    }

    func testPurchaseButtonActionFactory_setsComponentName() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: "my_button",
            componentValue: "in_app_checkout"
        )

        expect(data.componentName) == "my_button"
    }

    func testPurchaseButtonActionFactory_nilComponentNameIsPreserved() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "in_app_checkout"
        )

        expect(data.componentName).to(beNil())
    }

    func testPurchaseButtonActionFactory_setsComponentValue() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "web_checkout"
        )

        expect(data.componentValue) == "web_checkout"
    }

    func testPurchaseButtonActionFactory_setsComponentURL() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/checkout"))

        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "custom_web_checkout",
            componentURL: url
        )

        expect(data.componentURL) == url
    }

    func testPurchaseButtonActionFactory_nilComponentURLIsPreserved() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "in_app_checkout",
            componentURL: nil
        )

        expect(data.componentURL).to(beNil())
    }

    func testPurchaseButtonActionFactory_setsCurrentPackageIdentifier() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "in_app_checkout",
            currentPackageIdentifier: "annual"
        )

        expect(data.currentPackageIdentifier) == "annual"
    }

    func testPurchaseButtonActionFactory_setsCurrentProductIdentifier() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "in_app_checkout",
            currentProductIdentifier: "com.app.annual"
        )

        expect(data.currentProductIdentifier) == "com.app.annual"
    }

    func testPurchaseButtonActionFactory_nilPackageAndProductIdentifiersArePreserved() {
        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: nil,
            componentValue: "in_app_checkout"
        )

        expect(data.currentPackageIdentifier).to(beNil())
        expect(data.currentProductIdentifier).to(beNil())
    }

    func testPurchaseButtonActionFactory_allFieldsPopulated() throws {
        let url = try XCTUnwrap(URL(string: "https://rc.example.com/checkout"))

        let data = PaywallEvent.ComponentInteractionData.paywallPurchaseButtonAction(
            componentName: "cta_button",
            componentValue: "custom_web_checkout",
            componentURL: url,
            currentPackageIdentifier: "monthly",
            currentProductIdentifier: "com.app.monthly"
        )

        expect(data.componentType) == .purchaseButton
        expect(data.componentName) == "cta_button"
        expect(data.componentValue) == "custom_web_checkout"
        expect(data.componentURL) == url
        expect(data.currentPackageIdentifier) == "monthly"
        expect(data.currentProductIdentifier) == "com.app.monthly"
    }

}

@available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
private extension ComponentInteractionLoggerTests {

    struct Fixture {
        let handler: PurchaseHandler
        let trackedEvents: Atomic<[PaywallEvent]>
        let flowEvents: Atomic<[FlowEvent]>
        let interactions: Atomic<[PaywallInteractionEvent]>

        var trackedInteractions: [PaywallEvent] {
            return self.trackedEvents.value.filter { $0.componentInteractionData != nil }
        }

        var flowInteractions: [FlowEvent] {
            return self.flowEvents.value.filter {
                $0.property(for: FlowEvent.Keys.eventType) == FlowEvent.EventTypes.flowComponentInteracted
            }
        }

        func makeLogger(
            sessionID: PaywallEvent.SessionID?,
            flowStep: FlowEvent.Step?
        ) -> ComponentInteractionLogger {
            return self.handler.componentInteractionLogger(
                sessionID: sessionID,
                flowStep: flowStep,
                onInteraction: .init { [interactions] event in interactions.modify { $0.append(event) } }
            )
        }
    }

    static let tabInteraction = PaywallEvent.ComponentInteractionData(
        componentType: .tab,
        componentName: "reminder",
        componentValue: "three_days",
        originIndex: 0,
        destinationIndex: 1
    )

    static let nextStepInteraction = PaywallEvent.ComponentInteractionData.paywallNonPurchaseButtonAction(
        componentName: "Continue",
        componentValue: "workflow"
    )

    static let flowStep = FlowEvent.Step(
        flowId: "wf_1",
        stepId: "step_1",
        stepType: "screen",
        screenType: ["survey"],
        traceId: "trace_1",
        names: .init(flowName: "Onboarding", screenName: "Question")
    )

    static func makeEventData() -> PaywallEvent.Data {
        return .init(
            offering: TestData.offeringWithIntroOffer,
            paywall: TestData.paywallWithIntroOffer,
            sessionID: .init(),
            displayMode: .fullScreen,
            locale: .init(identifier: "en_US"),
            darkMode: false,
            source: nil
        )
    }

    static func makeFixture() -> Fixture {
        let trackedEvents: Atomic<[PaywallEvent]> = .init([])
        let purchases = MockPurchases(
            purchase: { _, _, _ in
                (transaction: nil, customerInfo: TestData.customerInfo, userCancelled: false)
            },
            restorePurchases: { TestData.customerInfo },
            trackEvent: { event in trackedEvents.modify { $0.append(event) } },
            customerInfo: { TestData.customerInfo }
        )
        let handler = PurchaseHandler(
            purchases: purchases,
            eventTracker: .init(purchases: purchases, eventDispatcher: PaywallEventTrackerTestDispatcher.value),
            onNativeCheckoutCancelled: { _, _, _, _ in }
        )
        let flowEvents: Atomic<[FlowEvent]> = .init([])
        handler.setFlowEventNotifier(.init { event in flowEvents.modify { $0.append(event) } })
        return .init(handler: handler, trackedEvents: trackedEvents, flowEvents: flowEvents, interactions: .init([]))
    }

}
