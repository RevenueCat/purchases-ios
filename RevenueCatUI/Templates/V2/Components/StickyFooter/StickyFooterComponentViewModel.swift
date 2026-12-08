//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StickyFooterComponentViewModel.swift
//
//  Created by Jay Shortway on 24/10/2024.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class StickyFooterComponentViewModel {

    let component: PaywallComponent.StickyFooterComponent
    let stackViewModel: StackComponentViewModel
    let layoutResolver: FooterLayoutResolver

    init(
        component: PaywallComponent.StickyFooterComponent,
        stackViewModel: StackComponentViewModel,
        discardRules: Bool
    ) {
        self.component = component
        self.stackViewModel = stackViewModel
        self.layoutResolver = FooterLayoutResolver(component: component, discardRules: discardRules)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct FooterLayoutResolver {

    private let layout: PaywallComponent.StickyFooterComponent.Layout
    private let overrides: PresentedOverrides<PaywallComponent.PartialStickyFooterComponent>?

    init(component: PaywallComponent.StickyFooterComponent, discardRules: Bool) {
        self.layout = component.layout ?? .normal
        self.overrides = component.overrides?.toPresentedOverrides(discardRules: discardRules).filter { override in
            !override.conditions.isEmpty && override.conditions.allSatisfy { condition in
                switch condition {
                case .compact, .medium, .expanded, .windowWidth, .windowHeight, .windowAspectRatio:
                    return true
                default:
                    return false
                }
            }
        }
    }

    func resolve(condition: ScreenCondition, windowSize: CGSize?) -> PaywallComponent.StickyFooterComponent.Layout {
        let partial = PaywallComponent.PartialStickyFooterComponent.buildPartial(
            state: .default,
            condition: condition,
            isEligibleForIntroOffer: false,
            isEligibleForPromoOffer: false,
            conditionContext: .init(windowSize: windowSize),
            with: self.overrides
        )
        return partial?.layout ?? self.layout
    }

}

extension PaywallComponent.PartialStickyFooterComponent: PresentedPartial {
    static func combine(_ base: PaywallComponent.PartialStickyFooterComponent?,
                        with other: PaywallComponent.PartialStickyFooterComponent?)
    -> PaywallComponent.PartialStickyFooterComponent {
        .init(layout: other?.layout ?? base?.layout)
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct FooterLayoutReader<Content: View>: View {
    @Environment(\.screenCondition) private var screenCondition
    @Environment(\.paywallWindowSize) private var windowSize

    let resolver: FooterLayoutResolver
    @ViewBuilder var content: (PaywallComponent.StickyFooterComponent.Layout) -> Content

    var body: some View {
        let layout = self.resolver.resolve(
            condition: self.screenCondition,
            windowSize: self.windowSize
        )
        self.content(layout)
    }
}

#endif
