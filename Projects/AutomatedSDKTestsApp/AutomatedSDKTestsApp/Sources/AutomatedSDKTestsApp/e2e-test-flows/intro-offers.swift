//
//  intro-offers.swift
//  Maestro
//
//  Copyright © 2026 RevenueCat, Inc. All rights reserved.
//

import RevenueCat
import SwiftUI

extension E2ETestFlowView {
    /// Loads the products in the comma-separated `product_ids` launch argument and shows each product
    /// and its introductory offer as the SDK reports them, with a button to buy it.
    ///
    /// Each line starts with the product identifier so the flow can assert one product's values when
    /// several products share them.
    struct IntroOffers: View {

        private enum ProductsState {
            case loading
            case loaded([StoreProduct])
            case failed(String)
        }

        private let productIdentifiers = (UserDefaults.standard.string(forKey: "product_ids") ?? "")
            .split(separator: ",")
            .map(String.init)

        @State private var productsState: ProductsState = .loading
        @State private var purchaseError: String?

        var body: some View {
            ScrollView {
                VStack(spacing: 4) {
                    switch self.productsState {
                    case .loading:
                        Text("Loading products...")
                    case .loaded(let products):
                        Text("products loaded: \(products.count)")
                        ForEach(products, id: \.productIdentifier) { product in
                            self.productView(product)
                        }
                    case .failed(let message):
                        Text("Error: \(message)")
                            .foregroundColor(.red)
                    }

                    if let purchaseError = self.purchaseError {
                        Text("purchase error: \(purchaseError)")
                            .foregroundColor(.red)
                    }

                    EntitlementView(identifier: "pro")
                }
                .font(.footnote)
            }
            .task { await self.loadProducts() }
        }

        private func productView(_ product: StoreProduct) -> some View {
            let productID = product.productIdentifier
            let discount = product.introductoryDiscount

            return VStack(spacing: 2) {
                Text("\(productID) price: \(product.localizedPriceString)")
                Text("\(productID) period: \(Self.describe(product.subscriptionPeriod))")
                Text("\(productID) intro payment mode: \(discount?.paymentMode.name ?? "none")")
                Text("\(productID) intro price: \(discount?.localizedPriceString ?? "none")")
                Text("\(productID) intro period: \(Self.describe(discount?.subscriptionPeriod))")
                Text("\(productID) intro number of periods: \(discount.map { "\($0.numberOfPeriods)" } ?? "none")")
                Button("Buy \(productID)") {
                    Task { await self.purchase(product) }
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        }

        @MainActor
        private func loadProducts() async {
            let products = await Purchases.shared.products(self.productIdentifiers)
            let productsByIdentifier = Dictionary(uniqueKeysWithValues: products.map { ($0.productIdentifier, $0) })
            let missingIdentifiers = self.productIdentifiers.filter { productsByIdentifier[$0] == nil }

            if missingIdentifiers.isEmpty {
                self.productsState = .loaded(self.productIdentifiers.compactMap { productsByIdentifier[$0] })
            } else {
                self.productsState = .failed("products not found: \(missingIdentifiers.joined(separator: ", "))")
            }
        }

        @MainActor
        private func purchase(_ product: StoreProduct) async {
            do {
                _ = try await Purchases.shared.purchase(product: product)
            } catch {
                self.purchaseError = error.localizedDescription
            }
        }

        private static func describe(_ period: SubscriptionPeriod?) -> String {
            guard let period else { return "none" }
            return "\(period.value) \(period.unit.debugDescription)"
        }
    }
}

private extension StoreProductDiscount.PaymentMode {

    var name: String {
        switch self {
        case .payAsYouGo:
            return "payAsYouGo"
        case .payUpFront:
            return "payUpFront"
        case .freeTrial:
            return "freeTrial"
        }
    }

}
