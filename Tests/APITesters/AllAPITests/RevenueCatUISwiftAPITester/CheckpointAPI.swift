//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointAPI.swift
//
//  Created by Rick van der Linden.
//

import RevenueCat
@_spi(Experimental) import RevenueCatUI
#if os(iOS) && !targetEnvironment(macCatalyst)
import UIKit
#endif

func checkCheckpointAPI(_ purchases: Purchases) {
    let literalCustomVariables: [String: CustomVariableValue] = [
        "name": "Rick",
        "points": 120,
        "score": 4.5,
        "subscriber": true
    ]
    let explicitCustomVariables: [String: CustomVariableValue] = [
        "name": .string("Rick"),
        "points": .number(120),
        "score": .number(4.5),
        "subscriber": .bool(true)
    ]

    purchases.checkpoint(
        "test_checkpoint",
        customVariables: literalCustomVariables
    ) { (_: CheckpointResult) in }

    purchases.checkpoint("test_checkpoint") { (_: CheckpointResult) in }
    purchases.checkpoint("test_checkpoint", customVariables: explicitCustomVariables) { _ in }
    purchases.checkpoint("test_checkpoint", presentationMode: .modalFullScreen) { _ in }

    let _: FlowPresentationMode = .default
    let _: FlowPresentationMode = .modalFullScreen
    let _: FlowPresentationMode = .modalSheet

    let entitlement: ObtainedEntitlement? = nil
    let _: EntitlementInfo? = entitlement?.entitlementInfo
    let product: ObtainedProduct? = nil
    let _: StoreProduct? = product?.product
}

#if os(iOS) && !targetEnvironment(macCatalyst)
@MainActor
private func checkCheckpointWindowSceneAPI(_ purchases: Purchases, windowScene: UIWindowScene) {
    purchases.checkpoint("test_checkpoint", in: windowScene) { (_: CheckpointResult) in }
}

@MainActor
private func checkCheckpointListenerAPI(_ purchases: Purchases, windowScene: UIWindowScene) {
    let listener = CheckpointAPIListener()
    purchases.addCheckpointListener(listener)
    purchases.checkpoint("test_checkpoint", listener: listener) { (_: CheckpointResult) in }
    purchases.checkpoint("test_checkpoint", in: windowScene, listener: listener) { (_: CheckpointResult) in }
    purchases.removeCheckpointListener(listener)
}

private final class CheckpointAPIListener: CheckpointListener {

    func onCheckpointHit(_ event: CheckpointListenerEvent.CheckpointHit) {
        let _: CheckpointContext = event.checkpoint
    }

    func onCheckpointResolved(_ event: CheckpointListenerEvent.CheckpointResolved) {
        let _: CheckpointContext = event.checkpoint
        let _: String = event.outcome.rawValue
        let _: CheckpointListenerEvent.CheckpointResolved.Outcome = .matchedFlow
        let _: CheckpointListenerEvent.CheckpointResolved.Outcome = .matchedOffering
        let _: CheckpointListenerEvent.CheckpointResolved.Outcome = .matchedAd
        let _: CheckpointListenerEvent.CheckpointResolved.Outcome = .noMatch
        let _: CheckpointListenerEvent.CheckpointResolved.Outcome = .unknownCheckpoint
    }

    func onCheckpointCompleted(_ event: CheckpointListenerEvent.CheckpointCompleted) {
        let _: CheckpointContext = event.checkpoint
        let _: CheckpointResult = event.result
    }

    func onCheckpointError(_ event: CheckpointListenerEvent.CheckpointError) {
        let _: CheckpointContext = event.checkpoint
        let _: any Error = event.error
        let _: CheckpointFailureKind = event.failureKind
    }

    func onFlowEvent(_ event: CheckpointListenerEvent.FlowEvent) {
        let context: CheckpointContext = event.checkpoint
        let _: String = context.traceID
        let _: String = context.identifier
        let _: [String: CustomVariableValue] = context.customVariables
        let _: String? = event.flowIdentifier
        let _: String? = event.stepIdentifier
        let _: String? = event.stepType
        let _: String = event.type.rawValue
        let _: String? = event.property(for: FlowEvent.Keys.componentValue)
        let _: CheckpointListenerEvent.FlowEvent.EventType = .flowStepStarted
        let _: CheckpointListenerEvent.FlowEvent.EventType = .flowStepCompleted
        let _: CheckpointListenerEvent.FlowEvent.EventType = .flowClosed
        let _: CheckpointListenerEvent.FlowEvent.EventType = .flowComponentInteracted
        let _: CheckpointListenerEvent.FlowEvent.Scope? = event.scope
        let _: CheckpointListenerEvent.FlowEvent.Scope = .flow
        let _: CheckpointListenerEvent.FlowEvent.Scope = .paywall
    }

}
#endif

private func checkCheckpointResultAPI(_ result: CheckpointResult) {
    let _: FlowResult? = result.flow
    let _: CustomerInfo = result.customer
    let _: ObtainedEntitlement? = result.obtainedEntitlement("pro")
    let _: Bool = result.didObtainEntitlement("pro")
    let _: ObtainedProduct? = result.obtainedProduct("monthly")
    let _: Bool = result.didObtainProduct("monthly")
    let _: Bool = result.hasEntitlement("pro")
}

private func checkFlowResultAPI(_ result: FlowResult) {
    let _: Set<ObtainedEntitlement> = result.obtainedEntitlements
    let _: Set<ObtainedProduct> = result.obtainedProducts
    let _: ObtainedEntitlement? = result.obtainedEntitlement("pro")
    let _: Bool = result.didObtainEntitlement("pro")
    let _: ObtainedProduct? = result.obtainedProduct("monthly")
    let _: Bool = result.didObtainProduct("monthly")
}

@MainActor
private func checkPaywallPresentationAPI(
    _ purchases: Purchases
) {
    let globalPresenter = CheckpointAPIPaywallPresenter()
    purchases.paywallPresenter = globalPresenter
    let _: PaywallPresenter? = purchases.paywallPresenter

    let presenter: PaywallPresentationHandler = { params, completion in
        let _: String = params.checkpointIdentifier
        let _: [String: CustomVariableValue] = params.customVariables
        let _: FlowPresentationMode = params.presentationMode
        let _: Offering = params.offering
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let _: UIWindowScene? = params.windowScene
        #endif
        completion(.continued)
    }

    purchases.checkpoint("test_checkpoint", paywallPresenter: presenter) { _ in }

    let _: PaywallPresentationResult = .continued
    let _: PaywallPresentationResult = .closed
    let _: PaywallPresentationResult = .navigatedBack
}

@MainActor
private func checkErrorPresentationAPI(_ purchases: Purchases) {
    let globalPresenter = CheckpointAPIErrorPresenter()
    purchases.errorPresenter = globalPresenter
    let _: ErrorPresenter? = purchases.errorPresenter

    let presenter: ErrorPresentationHandler = { params, completion in
        let _: String = params.checkpointIdentifier
        let _: any Error = params.error
        let _: [String: CustomVariableValue] = params.customVariables
        let _: CheckpointFailureKind = params.kind
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let _: UIWindowScene? = params.windowScene
        #endif
        completion.complete()
    }

    let _: CheckpointFailureKind = .flowCouldNotBeShown
    let _: CheckpointFailureKind = .flowActionFailed
    let _: CheckpointFailureKind = .flowResultSyncFailed
    let _: ErrorPresentationHandler = presenter
    purchases.checkpoint("test_checkpoint", errorPresenter: presenter) { _ in }
}

@MainActor
private final class CheckpointAPIPaywallPresenter: PaywallPresenter {

    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    ) {
        completion(.continued)
    }

}

@MainActor
private final class CheckpointAPIErrorPresenter: ErrorPresenter {

    func present(params: ErrorPresentationParams, completion: ErrorPresentationCompletion) {
        completion.complete()
    }

}

@MainActor
private func checkAdPresentationAPI(
    _ purchases: Purchases
) {
    let presenter = CheckpointAPIAdPresenter()
    purchases.adPresenter = presenter
    let _: AdPresenter? = purchases.adPresenter

    let error: PublicError = NSError(domain: "", code: 0)
    let _: AdPresentationResult = .shown
    let _: AdPresentationResult = .rewardNotEarned
    let _: AdPresentationResult = .failed(error: error)
    let _: Bool = AdPresentationResult.shown == AdPresentationResult.shown
}

@MainActor
private final class CheckpointAPIAdPresenter: AdPresenter {

    func present(
        params: AdPresentationParams,
        completion: @escaping AdPresentationCompletion
    ) {
        let _: String = params.checkpointIdentifier
        let _: String = params.adIdentifier
        let _: MediatorName = params.mediator
        let _: AdFormat = params.adFormat
        let _: Bool = params.rewardVerificationEnabled
        #if os(iOS) && !targetEnvironment(macCatalyst)
        let _: UIWindowScene? = params.windowScene
        #endif
        completion(.shown)
    }

}
