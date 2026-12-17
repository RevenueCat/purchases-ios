//
//  OtherAPI.swift
//  SwiftAPITester
//
//  Created by Nacho Soto on 5/31/23.
//

import Foundation

@_spi(Internal) @_spi(Experimental) import RevenueCat
import StoreKit
import SwiftUI

#if os(iOS) || os(tvOS) || VISION_OS
import UIKit

func checkUIApplicationSPIAPI() {
    Task { @MainActor in
        let _: UIViewController? = UIApplication.shared.currentPresentationViewController
    }
}

#endif

#if DEBUG && (os(iOS) || os(macOS) || VISION_OS)

@available(iOS 16.0, macOS 13.0, *)
struct AppView: View {

    @State private var debugOverlayVisible: Bool = false

    var body: some View {
        EmptyView()
            .debugRevenueCatOverlay()
            .debugRevenueCatOverlay(isPresented: self.$debugOverlayVisible)
    }

}

#endif

#if DEBUG && os(iOS)

@available(iOS 16.0, *)
func debugViewController() {
    let _: UIViewController = DebugViewController()
    UIViewController().presentDebugRevenueCatOverlay()
    UIViewController().presentDebugRevenueCatOverlay(animated: false)
}

#endif

#if swift(>=5.9)

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
struct PaywallViews: View {

    let offering: Offering

    var body: some View {
        StoreView.forOffering(self.offering)
        StoreView.forOffering(self.offering, prefersPromotionalIcon: true)

        StoreView.forOffering(
            self.offering,
            prefersPromotionalIcon: true,
            icon: { (_: Product) in Text("") },
            placeholderIcon: { Text("") }
        )

        SubscriptionStoreView.forOffering(self.offering)
        SubscriptionStoreView.forOffering(self.offering) {
            Text("Marketing content")
        }
    }

}

#endif

#if os(iOS) || os(macOS)

@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
struct MultiSeatSheetsViews: View {

    @State private var storeProduct: StoreProduct?
    @State private var package: Package?

    var body: some View {
        EmptyView()
            .multiSeatInvitationSheet(storeProduct: self.$storeProduct)
            .multiSeatInvitationSheet(storeProduct: self.$storeProduct) { (_: Result<Void, PublicError>) in }
            .multiSeatInvitationSheet(package: self.$package)
            .multiSeatInvitationSheet(package: self.$package) { (_: Result<Void, PublicError>) in }
            .multiSeatDataSharingConsentSheet(storeProduct: self.$storeProduct)
            .multiSeatDataSharingConsentSheet(storeProduct: self.$storeProduct) { (_: Result<Void, PublicError>) in }
            .multiSeatDataSharingConsentSheet(package: self.$package)
            .multiSeatDataSharingConsentSheet(package: self.$package) { (_: Result<Void, PublicError>) in }
    }

}

#endif
