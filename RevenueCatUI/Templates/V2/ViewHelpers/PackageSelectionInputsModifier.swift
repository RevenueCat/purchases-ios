//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PackageSelectionInputsModifier.swift
//

import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

    func onPackageSelectionInputsChange(_ action: @escaping () -> Void) -> some View {
        self.modifier(PackageSelectionInputsModifier(action: action))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PackageSelectionInputsModifier: ViewModifier {

    @Environment(\.offerEligibilityLoading) private var offerEligibilityLoading
    @Environment(\.offerEligibilityAvailability) private var offerEligibilityAvailability
    @Environment(\.paywallWindowSize) private var paywallWindowSize
    @Environment(\.customPaywallVariables) private var customVariables
    @Environment(\.screenCondition) private var screenCondition

    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onChangeOf(self.offerEligibilityLoading) { _ in self.action() }
            .onChangeOf(self.offerEligibilityAvailability) { _ in self.action() }
            .onChangeOf(self.paywallWindowSize) { _ in self.action() }
            .onChangeOf(self.customVariables) { _ in self.action() }
            .onChangeOf(self.screenCondition) { _ in self.action() }
    }

}

#endif
