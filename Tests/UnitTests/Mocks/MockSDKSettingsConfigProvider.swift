//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockSDKSettingsConfigProvider.swift
//
//  Created by Antonio Pallares on 24/9/26.

import Foundation
@testable import RevenueCat

final class MockSDKSettingsConfigProvider: SDKSettingsConfigProviderType {

    var stubbedSettings = SDKSettings()
    var stubbedCachedSettings: SDKSettings?

    weak var delegate: SDKSettingsConfigProviderDelegate?

    private let readPolicies = Atomic<[RemoteConfigReadPolicy]>([])
    var invokedSettingsPolicies: [RemoteConfigReadPolicy] { self.readPolicies.value }

    func settings(policy: RemoteConfigReadPolicy) async -> SDKSettings {
        self.readPolicies.modify { $0.append(policy) }
        return self.stubbedSettings
    }

    func cachedSettings() -> SDKSettings? {
        return self.stubbedCachedSettings
    }

    func remoteConfigEventReceived(_: RemoteConfigLifecycleEvent) {}

}

extension MockSDKSettingsConfigProvider: @unchecked Sendable {}

extension SDKSettings {

    static func mock(
        externalPurchases: ExternalPurchases = SDKSettings().externalPurchases,
        diagnostics: Diagnostics? = nil,
        paywalls: Paywalls? = nil
    ) -> SDKSettings {
        return .init(externalPurchases: externalPurchases, diagnostics: diagnostics, paywalls: paywalls)
    }

    static func allowingExternalPurchases(in storefronts: Set<String>) -> SDKSettings {
        return .mock(
            externalPurchases: .init(appStore: .init(storefrontsAllowedWithoutStoreEligibility: storefronts))
        )
    }

}
