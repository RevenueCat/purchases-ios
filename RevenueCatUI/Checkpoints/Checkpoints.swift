//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  Checkpoints.swift
//
//  Created by Rick van der Linden.
//

import Foundation
@_spi(Internal) import RevenueCat

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension CustomVariableValue {

    var coreCheckpointValue: RevenueCat.CheckpointValue {
        return self.map(
            string: { .string($0) },
            number: { .double($0) },
            boolean: { .boolean($0) }
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class CheckpointCallParams: @unchecked Sendable {

    // These parameters are created at the checkpoint entry point, before validation.
    let traceID = UUID().uuidString
    let customVariables: [String: CustomVariableValue]
    let localPaywallPresentationHandler: PaywallPresentationHandler?
    let presentationMode: FlowPresentationMode
    let localErrorPresentationHandler: ErrorPresentationHandler?
    let localErrorDialogFactory: ErrorDialogFactory?
    let presentationContext: PresentationContext?

    init(
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .default,
        paywallPresenter: PaywallPresentationHandler? = nil,
        errorPresenter: ErrorPresentationHandler? = nil,
        errorDialogFactory: ErrorDialogFactory?,
        presentationContext: PresentationContext?
    ) {
        self.customVariables = RevenueCat.CustomVariableKeyValidator.validateAndFilter(customVariables)
        self.presentationMode = presentationMode.resolved
        self.localPaywallPresentationHandler = paywallPresenter
        self.localErrorPresentationHandler = errorPresenter
        self.localErrorDialogFactory = errorDialogFactory
        self.presentationContext = presentationContext
    }

    var coreParams: RevenueCat.CheckpointParams {
        return .init(customVariables: self.customVariables.mapValues(\.coreCheckpointValue))
    }

}
