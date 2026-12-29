//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TabsComponentView.swift
//
//  Created by Josh Holtz on 1/9/25.

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct TabControlButtonComponentView: View {

    @EnvironmentObject
    private var introOfferEligibilityContext: IntroOfferEligibilityContext

    @EnvironmentObject
    private var packageContext: PackageContext

    @Environment(\.componentViewState)
    private var componentViewState

    @Environment(\.screenCondition)
    private var screenCondition

    @EnvironmentObject
    private var tabControlContext: TabControlContext

    @Environment(\.componentInteractionLogger)
    private var componentInteractionLogger

    @Environment(\.selectionHapticFeedback)
    private var hapticFeedback

    private let viewModel: TabControlButtonComponentViewModel
    private let onDismiss: () -> Void

    private var selectedState: ComponentViewState {
        return self.tabControlContext.selectedTabId == self.viewModel.component.tabId ? .selected : .default
    }

    private var hapticFeedbackEnabled: Bool {
        self.viewModel.component.hapticFeedbackEnabled ?? true
    }

    init(viewModel: TabControlButtonComponentViewModel, onDismiss: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
    }

    var body: some View {
        Button {
            let originTabId = self.tabControlContext.selectedTabId
            let destinationTabId = self.viewModel.component.tabId

            self.tabControlContext.selectedTabId = destinationTabId
            Self.trackTabInteraction(
                context: self.tabControlContext,
                originTabId: originTabId,
                destinationTabId: destinationTabId,
                interactionLogger: self.componentInteractionLogger
            )

            if Self.shouldTriggerHapticFeedback(
                originTabId: originTabId,
                destinationTabId: destinationTabId,
                hapticFeedbackEnabled: self.hapticFeedbackEnabled
            ) {
                self.hapticFeedback()
            }
        } label: {
            StackComponentView(
                viewModel: self.viewModel.stackViewModel,
                onDismiss: self.onDismiss
            )
            .environmentObject(
                self.tabControlContext.textPackageContextsByTabId[self.viewModel.component.tabId] ?? self.packageContext
            )
            .environment(\.componentViewState, self.selectedState)
        }
        .onAppear {
            if self.hapticFeedbackEnabled {
                self.hapticFeedback.prepare()
            }
        }
    }

    static func trackTabInteraction(
        context: TabControlContext,
        originTabId: String,
        destinationTabId: String,
        interactionLogger: ComponentInteractionLogger
    ) {
        guard originTabId != destinationTabId else { return }

        interactionLogger(.paywallTabControlButtonSelection(
            componentName: context.name,
            destinationTabId: destinationTabId,
            metadata: .init(
                originIndex: context.index(for: originTabId),
                destinationIndex: context.index(for: destinationTabId),
                originContextName: context.contextName(for: originTabId),
                destinationContextName: context.contextName(for: destinationTabId),
                defaultIndex: context.defaultTabIndex
            )
        ))
    }

    static func shouldTriggerHapticFeedback(
        originTabId: String,
        destinationTabId: String,
        hapticFeedbackEnabled: Bool
    ) -> Bool {
        return hapticFeedbackEnabled && originTabId != destinationTabId
    }

}

#endif
