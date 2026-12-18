//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockOfflineEntitlementsManager.swift
//
//  Created by Nacho Soto on 3/22/23.

import Foundation
@testable import RevenueCat

class MockOfflineEntitlementsManager: OfflineEntitlementsManager {

    init() {
        super.init(deviceCache: MockDeviceCache(),
                   systemInfo: MockSystemInfo(finishTransactions: false))
    }

    var invokedUpdateProductsEntitlementsCache = false
    var invokedUpdateProductsEntitlementsCacheCount = 0
    var invokedUpdateProductsEntitlementsCacheParameters: Bool?
    var invokedUpdateProductsEntitlementsCacheParametersList = [Bool]()
    var updateProductsEntitlementsCacheHandler: (() -> Void)?

    override func updateProductsEntitlementsCache(isAppBackgrounded: Bool) -> Task<Void, Never>? {
        self.updateProductsEntitlementsCacheHandler?()
        self.invokedUpdateProductsEntitlementsCache = true
        self.invokedUpdateProductsEntitlementsCacheCount += 1
        self.invokedUpdateProductsEntitlementsCacheParameters = isAppBackgrounded
        self.invokedUpdateProductsEntitlementsCacheParametersList.append(isAppBackgrounded)
        return nil
    }

    var stubbedShouldComputeOfflineCustomerInfo: Bool = false

    override func shouldComputeOfflineCustomerInfo(appUserID: String) -> Bool {
        return self.stubbedShouldComputeOfflineCustomerInfo
    }

}
