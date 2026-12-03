//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PurchaseParams.swift
//
//  Created by mark on 17/10/24.

import Foundation

#if canImport(UIKit)
import UIKit
#endif

#if canImport(AppKit)
import AppKit
#endif

/**
 * ``PurchaseParams`` can be used to add configuration options when making a purchase.
 * This class follows the builder pattern.
 *
 * Example making a purchase using ``PurchaseParams``:
 *
 * ```swift
 * let params = PurchaseParams.Builder(package: package)
 *                            .with(metadata: ["key": "value"])
 *                            .with(promotionalOffer: promotionalOffer)
 *                            .build()
 * Purchases.shared.purchase(params)
 * ```
 */
@objc(RCPurchaseParams) public final class PurchaseParams: NSObject, Sendable {

    let package: Package?
    let product: StoreProduct?
    let promotionalOffer: PromotionalOffer?
    let quantity: Int?
    let introductoryOfferEligibilityJWS: String?
    let suppressStoreMultiSeatInvitationSheet: Bool?

    #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    let winBackOffer: WinBackOffer?
    let metadata: [String: String]?

    #endif

    #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

    let promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions?

    #endif

    let seats: Int?

    /// The platform UI context where purchase-related UI should be presented.
    let presentationContext: PresentationContext?

    private init(with builder: Builder) {
        self.promotionalOffer = builder.promotionalOffer
        self.product = builder.product
        self.package = builder.package
        self.quantity = builder.quantity
        self.introductoryOfferEligibilityJWS = builder.introductoryOfferEligibilityJWS

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        self.winBackOffer = builder.winBackOffer
        self.metadata = builder.metadata

        #endif

        #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION
        self.promotionalOfferOptions = builder.promotionalOfferOptions
        #endif

        self.seats = builder.seats
        self.suppressStoreMultiSeatInvitationSheet = builder.suppressStoreMultiSeatInvitationSheet
        self.presentationContext = builder.presentationContext
    }

    /// The Builder for ```PurchaseParams```.
    @objc(RCPurchaseParamsBuilder) public class Builder: NSObject {
        private(set) var promotionalOffer: PromotionalOffer?
        private(set) var package: Package?
        private(set) var product: StoreProduct?
        private(set) var quantity: Int?
        private(set) var introductoryOfferEligibilityJWS: String?

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        private(set) var winBackOffer: WinBackOffer?
        private(set) var metadata: [String: String]?

        #endif

        #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        private(set) var promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions?

        #endif

        private(set) var seats: Int?
        private(set) var suppressStoreMultiSeatInvitationSheet: Bool?
        private(set) var presentationContext: PresentationContext?

        /**
         * Create a new builder with a ``Package``.
         *
         * - Parameter package: The ``Package`` the user intends to purchase.
         */
        @objc public init(package: Package) {
            self.package = package
        }

        /**
         * Create a new builder with a ``StoreProduct``.
         *
         * Use this initializer if you are not using the ``Offerings`` system to purchase a ``StoreProduct``.
         * If you are using the ``Offerings`` system, use ``PurchaseParams/Builder/init(package:)`` instead.
         *
         * - Parameter product: The ``StoreProduct`` the user intends to purchase.
         */
        @objc public init(product: StoreProduct) {
            self.product = product
        }

        /**
         * Set `promotionalOffer`.
         * - Parameter promotionalOffer: The ``PromotionalOffer`` to apply to the purchase.
         */
        @objc public func with(promotionalOffer: PromotionalOffer) -> Self {
            self.promotionalOffer = promotionalOffer
            return self
        }

        /// Sets the internal presentation context for purchase-related UI.
        @_spi(Internal) public func with(presentationContext: PresentationContext) -> Self {
            self.presentationContext = presentationContext
            return self
        }

        /**
         * Set `quantity`.
         * - Parameter quantity: The number of items to purchase. Must be between 1 and 10 (inclusive).
         *   If not specified, StoreKit will use its default quantity (typically 1).
         * - Throws: ``ErrorCode/purchaseInvalidError`` if quantity is less than 1 or greater than 10.
         */
        @objc public func with(quantity: Int) -> Self {
            self.quantity = quantity
            return self
        }

        #if !ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        #if ENABLE_TRANSACTION_METADATA
        /**
         * Set `metadata`.
         * - Parameter metadata: Key-value pairs of metadata to attach to the purchase.
         */
        @objc public func with(metadata: [String: String]) -> Self {
            self.metadata = metadata
            return self
        }
        #endif

        #if canImport(UIKit) && !os(watchOS)
        // Note: This API is intentionally not marked as @objc, because it takes in a platform-specific
        // parameter. If we mark this as @objc, then the auto-generated RevenueCat-Swift.h file will contain
        // references to platform-specific APIs and will not be able to build on all platforms.
        //
        // In this case, UIScene is unavailable on native macOS.
        /**
         * Set `confirmInScene`.
         *
         * - Parameter confirmInScene: The scene the system uses to show the purchase confirmation UI.
         * - Note: Used to anchor StoreKit 2 purchase confirmation UI and the Test Store purchase dialog.
         *   Ignored when using StoreKit 1.
         *
         * Availability: iOS 17.0+, macCatalyst 17.0+, tvOS 17.0+, visionOS 1.0+
         */
        @available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *)
        public func with(confirmInScene: UIScene) -> Self {
            self.presentationContext = PresentationContext(scene: confirmInScene)
            return self
        }
        #endif

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        // Note: This API is intentionally not marked as @objc, because it takes in a platform-specific
        // parameter. If we mark this as @objc, then the auto-generated RevenueCat-Swift.h file will contain
        // references to platform-specific APIs and will not be able to build on all platforms.
        //
        // In this case, NSWindow is unavailable on iOS/visionOS/watchOS.
        /**
         * Set `confirmInWindow`.
         *
         * - Parameter confirmInWindow: The window to show the purchase confirmation UI in proximity to.
         * - Note: Used to anchor StoreKit 2 purchase confirmation UI and the Test Store purchase dialog.
         *   Ignored when using StoreKit 1.
         *
         * Availability: macOS 15.2+
         */
        @available(macOS 15.2, *)
        public func with(confirmInWindow: NSWindow) -> Self {
            self.presentationContext = PresentationContext(window: confirmInWindow)
            return self
        }
        #endif

        /**
         * Sets a win-back offer for the purchase.
         * - Parameter winBackOffer: The ``WinBackOffer`` to apply to the purchase.
         *
         * Fetch a winBackOffer to use with this function with ``Purchases/eligibleWinBackOffers(forProduct:)``
         * or ``Purchases/eligibleWinBackOffers(forProduct:completion)``.
         *
         * Availability: iOS 18.0+, macOS 15.0+, tvOS 18.0+, watchOS 11.0+, visionOS 2.0+
         */
        @available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
        @objc public func with(winBackOffer: WinBackOffer) -> Self {
            self.winBackOffer = winBackOffer
            return self
        }

        #endif

        // swiftlint:disable line_length
        /**
         * Sets an introductoryOfferEligibility JWS to be included with the purchase. StoreKit 2 only.
         * - Parameter introductoryOfferEligibilityJWS: The ``introductoryOfferEligibilityJWS`` to apply to the purchase.
         *
         * Refer to https://developer.apple.com/documentation/storekit/product/purchaseoption/introductoryoffereligibility(compactjws:)
         * for more information.
         *
         * Availability: iOS 15.0+, macOS 15.4+, tvOS 18.4+, watchOS 11.4+, visionOS 2.4+
         */
        @available(iOS 15.0, macOS 15.4, tvOS 18.4, watchOS 11.4, visionOS 2.4, *)
        @objc public func with(introductoryOfferEligibilityJWS: String) -> Self {
            self.introductoryOfferEligibilityJWS = introductoryOfferEligibilityJWS
            return self
        }

        /**
         * Sets the number of seats to purchase for a multiseat subscription.
         *
         * - Parameter seats: The number of seats the purchase should grant.
         *   If not specified, the purchase is made without a seat count.
         *
         * Not supported for Test Store products.
         *
         * Availability: iOS 16.0+, macOS 13.0+, tvOS 16.0+, watchOS 9.0+, visionOS 1.0+
         *
         * Requires that you build your app with Xcode 27.3+. If your app is built with an earlier version
         * of Xcode, purchases that include seats fail with ``ErrorCode/unsupportedError``.
         */
        @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
        @_spi(Experimental) @objc public func with(seats: Int) -> Self {
            self.seats = seats
            return self
        }

        /**
         * Suppresses the store's multiseat invitation sheet that the system presents after
         * a multiseat subscription purchase with Apple-hosted invitations.
         *
         * - Parameter suppressStoreMultiSeatInvitationSheet: Whether to suppress
         *   the system invitation sheet. If not specified, the store's default behavior is used.
         *
         * Only applied to StoreKit 2 purchases. This option is ignored for StoreKit 1 purchases
         * and Test Store products.
         *
         * Availability: iOS 16.0+, macOS 13.0+, tvOS 16.0+, watchOS 9.0+, visionOS 1.0+
         *
         * Suppressing the invitation sheet is supported on iOS 16+, but requires that you
         * build your app with Xcode 27.3+. If your app is built with an earlier version
         * of Xcode, this option is ignored.
         */
        @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *)
        @_spi(Experimental) @objc public func with(
            suppressStoreMultiSeatInvitationSheet: Bool
        ) -> Self {
            self.suppressStoreMultiSeatInvitationSheet = suppressStoreMultiSeatInvitationSheet
            return self
        }

        #if ENABLE_CUSTOM_ENTITLEMENT_COMPUTATION

        // swiftlint:disable line_length
        /**
         * Sets a promotionalOfferOptions to be included with the purchase. StoreKit 2 only.
         * - Parameter promotionalOfferOptions: The ``promotionalOfferOptions`` to apply to the purchase.
         *
         * Refer to https://developer.apple.com/documentation/storekit/product/purchaseoption/promotionaloffer(_:compactjws:)
         * for more information.
         *
         * Availability: iOS 15.0+, macOS 26.0+, tvOS 26.0+, watchOS 26.0+, visionOS 26.0+
         */
        @available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, visionOS 1.0, *)
        @objc public func with(promotionalOfferOptions: StoreKit2PromotionalOfferPurchaseOptions) -> Self {
            self.promotionalOfferOptions = promotionalOfferOptions
            return self
        }

        #endif

        /// Generate a ``Configuration`` object given the values configured by this builder.
        @objc public func build() -> PurchaseParams {
            return PurchaseParams(with: self)
        }
    }
}
