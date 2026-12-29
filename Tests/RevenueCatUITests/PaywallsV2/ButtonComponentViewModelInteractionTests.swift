import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import XCTest

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class ButtonComponentViewModelInteractionTests: TestCase {

    func testUnknownActionInteractionValueIsUnknown() {
        let action: ButtonComponentViewModel.Action = .unknown

        expect(action.paywallComponentInteractionValue) == "unknown"
        expect(action.paywallComponentInteractionURL).to(beNil())
    }

    func testKnownActionInteractionValuesRemainUnchanged() {
        let action: ButtonComponentViewModel.Action = .navigateBack

        expect(action.paywallComponentInteractionValue) == "navigate_back"
        expect(action.paywallComponentInteractionURL).to(beNil())
    }

    func testCloseWorkflowInteractionValue() {
        let action: ButtonComponentViewModel.Action = .closeWorkflow

        expect(action.paywallComponentInteractionValue) == "close_workflow"
        expect(action.paywallComponentInteractionURL).to(beNil())
    }

    func testWorkflowTriggerInteractionValue() {
        let action: ButtonComponentViewModel.Action = .workflowTrigger

        expect(action.paywallComponentInteractionValue) == "workflow"
        expect(action.paywallComponentInteractionURL).to(beNil())
    }

    func testWorkflowTriggerSendsOneFlowOnlyInteractionBeforeTriggering() throws {
        for consumed in [true, false] {
            let recorder = Recorder()

            expect(try recorder.tap(action: .workflowTrigger, consumed: consumed)) == consumed

            expect(recorder.calls) == ["flow_only:workflow", "trigger:continue_button"]
            expect(recorder.interactions.map(\.componentType)) == [.button]
            expect(recorder.interactions.map(\.componentName)) == ["Continue"]
        }
    }

    func testOtherActionsAreLoggedOnlyWhenTheWorkflowDoesNotConsumeTheTap() throws {
        let ignored = Recorder()
        expect(try ignored.tap(action: .navigateBack, consumed: false)) == false
        expect(ignored.calls) == ["trigger:continue_button", "logged:navigate_back"]

        let consumed = Recorder()
        expect(try consumed.tap(action: .navigateBack, consumed: true)) == true
        expect(consumed.calls) == ["trigger:continue_button"]
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class Recorder {

    private(set) var calls: [String] = []
    private(set) var interactions: [PaywallEvent.ComponentInteractionData] = []

    func tap(action: PaywallComponent.ButtonComponent.Action, consumed: Bool) throws -> Bool {
        let stack = PaywallComponent.StackComponent(components: [])
        let localizationProvider = LocalizationProvider(locale: .init(identifier: "en_US"), localizedStrings: [:])
        let viewModel = try ButtonComponentViewModel(
            component: .init(name: "Continue", id: "continue_button", action: action, stack: stack),
            localizationProvider: localizationProvider,
            offering: TestData.offeringWithIntroOffer,
            stackViewModel: .init(
                component: stack,
                localizationProvider: localizationProvider,
                colorScheme: .light
            ),
            uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
        )
        return ButtonComponentView.trackInteractionAndTriggerWorkflow(
            viewModel: viewModel,
            triggerWorkflow: {
                self.calls.append("trigger:\($0)")
                return consumed
            },
            interactionLogger: .init(action: {
                self.record("logged", $0)
                return true
            }, flowOnlyAction: {
                self.record("flow_only", $0)
            })
        )
    }

    private func record(_ kind: String, _ interaction: PaywallEvent.ComponentInteractionData) {
        self.calls.append("\(kind):\(interaction.componentValue)")
        self.interactions.append(interaction)
    }

}

#endif
