//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MockStoreKit2ProductPurchaser.swift
//
//  Created by Will Taylor on 2/25/25.

import Foundation
@_spi(Internal) @testable import RevenueCat
import StoreKit

class MockStoreKit2ProductPurchaser: StoreKit2ProductPurchaserType {

    private(set) var invokedPurchaseCount = 0
    private(set) var receivedPresentationContext: PresentationContext?
    private(set) var receivedPresentationContexts: [PresentationContext?] = []
    var purchaseWithPresentationContextError: Error?

    // This mock is also constructed by tests that support OS versions before StoreKit 2.
    private var _stubbedPurchaseResult: Any?
    private var _receivedProduct: Any?
    private var _receivedOptions: Any?

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var receivedProduct: (any PurchasableSK2Product)? {
        return self._receivedProduct as? any PurchasableSK2Product
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var receivedOptions: Set<StoreKit.Product.PurchaseOption>? {
        return self._receivedOptions as? Set<StoreKit.Product.PurchaseOption>
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    var stubbedPurchaseResult: Box<Result<StoreKit.Product.PurchaseResult, Error>> {
        get {
            return self._stubbedPurchaseResult as? Box<Result<StoreKit.Product.PurchaseResult, Error>>
                ?? .init(.success(.pending))
        }
        set {
            self._stubbedPurchaseResult = newValue
        }
    }

    @available(iOS 15.0, tvOS 15.0, macOS 12.0, watchOS 8.0, *)
    func purchase(
        product: any RevenueCat.PurchasableSK2Product,
        options: Set<StoreKit.Product.PurchaseOption>,
        presentationContext: RevenueCat.PresentationContext?
    ) async throws -> StoreKit.Product.PurchaseResult {
        self.invokedPurchaseCount += 1
        self._receivedProduct = product
        self._receivedOptions = options
        self.receivedPresentationContext = presentationContext
        self.receivedPresentationContexts.append(presentationContext)
        if presentationContext != nil, let purchaseWithPresentationContextError {
            throw purchaseWithPresentationContextError
        }
        return try self.stubbedPurchaseResult.value.get()
    }
}
