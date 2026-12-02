//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PromotionalOfferViewModel.swift
//
//
//  Created by Cesar de la Vega on 17/6/24.
//

import Foundation
import SwiftUI

import RevenueCat

#if os(iOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@available(macOS, unavailable)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@MainActor
final class PromotionalOfferViewModel: ObservableObject {

    @Published
    private(set) var promotionalOfferData: PromotionalOfferData?

    @Published
    private(set) var error: Error?

    @Published
    private(set) var isPurchasing = false

    private var purchasesProvider: CustomerCenterPurchasesType
    private let actionWrapper: CustomerCenterActionWrapper

    /// Callback to be called when the promotional offer is  purchased
    internal var onPromotionalOfferPurchaseFlowComplete: ((PromotionalOfferViewAction) -> Void)?

    init(
        promotionalOfferData: PromotionalOfferData?,
        purchasesProvider: CustomerCenterPurchasesType,
        actionWrapper: CustomerCenterActionWrapper,
        onPromotionalOfferPurchaseFlowComplete: ((PromotionalOfferViewAction) -> Void)? = nil
    ) {
        self.promotionalOfferData = promotionalOfferData
        self.purchasesProvider = purchasesProvider
        self.actionWrapper = actionWrapper
        self.onPromotionalOfferPurchaseFlowComplete = onPromotionalOfferPurchaseFlowComplete
    }

    func declineOffer() {
        guard !self.isPurchasing else { return }
        self.onPromotionalOfferPurchaseFlowComplete?(.declinePromotionalOffer)
    }

    func purchasePromo() async {
        guard !self.isPurchasing else { return }
        guard let promotionalOffer = self.promotionalOfferData?.promotionalOffer,
              let product = self.promotionalOfferData?.product else {
            Logger.warning(Strings.promo_offer_not_loaded)
            return
        }

        self.isPurchasing = true
        defer { self.isPurchasing = false }

        let productId = product.productIdentifier
        let offerId = promotionalOffer.signedData.identifier

        do {
            Logger.debug(Strings.purchasing_promotional_offer(productId, offerId))

            let result = try await self.purchasesProvider.purchase(
                product: product,
                promotionalOffer: promotionalOffer
            )

            if result.userCancelled {
                Logger.debug(Strings.promo_offer_purchase_cancelled(productId, offerId))
                self.onPromotionalOfferPurchaseFlowComplete?(.declinePromotionalOffer)
            } else {
                let transactionId = result.transaction?.transactionIdentifier ?? "-"
                Logger.debug(Strings.promo_offer_purchase_succeeded(productId, offerId, transactionId))
                if let transaction = result.transaction {
                    // The new handler requires a transaction. Dispatching `.promotionalOfferSucceeded`
                    // also fires the deprecated `promotionalOfferSuccess` publisher for backward compat.
                    self.actionWrapper.handleAction(
                        .promotionalOfferSucceeded(result.customerInfo, transaction, offerId)
                    )
                } else {
                    // No transaction available — fire only the legacy void handler so that existing
                    // consumers of `onCustomerCenterPromotionalOfferSuccess` still receive the callback.
                    // `promotionalOfferSuccess` has no CustomerCenterInternalAction case and is not part
                    // of the legacy CustomerCenterAction enum, so we fire the publisher directly rather
                    // than via handleAction.
                    Logger.warning(Strings.promo_offer_nil_transaction(productId, offerId))
                    self.actionWrapper.promotionalOfferSuccess.send(())
                }
                self.onPromotionalOfferPurchaseFlowComplete?(.successfullyRedeemedPromotionalOffer(result))
            }
        } catch {
            if (error as NSError).domain == ErrorCode.errorDomain,
               (error as NSError).code == ErrorCode.purchaseCancelledError.rawValue {
                self.onPromotionalOfferPurchaseFlowComplete?(.declinePromotionalOffer)
                return
            }
            Logger.error(Strings.promo_offer_purchase_failed(productId, offerId, error))
            self.error = error
            self.onPromotionalOfferPurchaseFlowComplete?(.promotionalCodeRedemptionFailed(error))
        }
    }
}

#endif
