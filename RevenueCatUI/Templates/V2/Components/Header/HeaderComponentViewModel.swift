//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  HeaderComponentViewModel.swift
//
//  Created by Facundo Menzella on 02/04/2026.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class HeaderComponentViewModel {

    let component: PaywallComponent.HeaderComponent
    let stackViewModel: StackComponentViewModel
    let firstItemIgnoresSafeArea: Bool

    init(
        component: PaywallComponent.HeaderComponent,
        stackViewModel: StackComponentViewModel,
        firstItemIgnoresSafeArea: Bool
    ) {
        self.component = component
        self.stackViewModel = stackViewModel
        self.firstItemIgnoresSafeArea = firstItemIgnoresSafeArea
    }

    /// The header's first image when it bleeds into the top safe area. Other media get the header's top padding.
    var heroMediaIdentifier: ObjectIdentifier? {
        guard self.firstItemIgnoresSafeArea else { return nil }
        return self.stackViewModel.viewModels.first?.firstNativeMediaIdentifier
    }

}

struct NativePaywallHeaderContentKey: PreferenceKey {
    struct Value: Equatable {
        var hasNativeButtons = false
        var hasVisibleDecoration = false
        var renderedContent: Set<ObjectIdentifier> = []
        var sizedContent: Set<ObjectIdentifier> = []
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.hasNativeButtons = value.hasNativeButtons || next.hasNativeButtons
        value.hasVisibleDecoration = value.hasVisibleDecoration || next.hasVisibleDecoration
        value.renderedContent.formUnion(next.renderedContent)
        value.sizedContent.formUnion(next.sizedContent)
    }
}

/// Reports the header content it's the background of, and whether it currently has a size.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct NativePaywallHeaderContentReporter: View {
    let identifier: ObjectIdentifier

    var body: some View {
        GeometryReader { geometry in
            let hasSize = geometry.size.width > 0 && geometry.size.height > 0
            Color.clear.preference(
                key: NativePaywallHeaderContentKey.self,
                value: .init(
                    renderedContent: [self.identifier],
                    sizedContent: hasSize ? [self.identifier] : []
                )
            )
        }
    }
}

struct NativePaywallCollapsedHeaderKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

#endif
