//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  CheckpointInternalAPI.swift
//
//  Created by Rick van der Linden.
//

import RevenueCat
@_spi(Experimental) @_spi(Internal) import RevenueCatUI

@MainActor
private func checkErrorDialogFactoryAPI(_ purchases: Purchases) {
    let dialog = CheckpointErrorDialog(message: "Something went wrong.", dismissButtonTitle: "OK")
    let _: String = dialog.dismissButtonTitle
    let factory: ErrorDialogFactory = { _, completion in
        let _: ErrorDialogFactoryOutcome = .show(dialog)
        let _: ErrorDialogFactoryOutcome = .useDefault
        let _: ErrorDialogFactoryOutcome = .suppress
        completion.complete(with: .show(dialog))
    }

    purchases.checkpoint("test_checkpoint", errorDialogFactory: factory) { _ in }
    purchases.checkpoint("test_checkpoint", errorDialogFactory: nil) { _ in }
}

private func checkCheckpointFlowMetadataAPI(_ event: CheckpointListenerEvent.FlowEvent) {
    let _: String? = event.property(for: FlowEvent.Keys.paywallId)
}
