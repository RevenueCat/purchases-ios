//
//  OfferingDetailView.swift
//  PurchaseTester
//
//  Created by Josh Holtz on 2/1/22.
//

import Foundation
import SwiftUI
@_spi(Experimental) import RevenueCat

#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
import AppKit
#endif

struct OfferingDetailView: View {

    let offering: RevenueCat.Offering
    @State var isPurchasing = false
    
    var body: some View {
        VStack(alignment: .leading) {
            List(offering.availablePackages) { package in
                Section {
                    PackageItem(package: package, isPurchasing: self.$isPurchasing)
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .navigationTitle(offering.serverDescription)
    }
    
    struct PackageItem: View {

        let package: RevenueCat.Package
        @Binding var isPurchasing: Bool

        @EnvironmentObject private var observerModeManager: ObserverModeManager
        @EnvironmentObject private var customerData: RevenueCatCustomerData
        @State private var eligibility: IntroEligibilityStatus? = nil
        
        @State private var error: Error?
        @State private var purchaseSucceeded: Bool = false

        @State private var seats: Int? = nil
        @State private var isShowingSeatsAlert: Bool = false
        @State private var seatsInput: String = ""

        private func checkIntroEligibility() async {
            guard self.eligibility == nil else { return }
            
            let productIdentifier = self.package.storeProduct.productIdentifier
            let results = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: [productIdentifier])

            self.eligibility = results[productIdentifier]?.status ?? .unknown
        }
        
        var body: some View {
            VStack(alignment: .center) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading) {
                        Text("**Title:** \(package.storeProduct.localizedTitle)")
                        Text("**Desc:** \(package.storeProduct.localizedDescription)")
                        Text("**Pkg Id:** \(package.identifier)")
                        Text("**Sub Group:** \(package.storeProduct.subscriptionGroupIdentifier ?? "-")")
                        Text("**Package type:** \(package.display)")

                        if let period = package.storeProduct.subscriptionPeriod {
                            Text("**\(period.debugDescription)**")
                        } else {
                            Text("**Sub Period:** -")
                        }
                        
                        if let eligibility = self.eligibility {
                            Text("**Intro Elig:** \(eligibility.description)")
                        } else {
                            Text("**Intro Elig:** <loading>")
                        }

                        if let seats = self.seats {
                            Text("**Seats:** \(seats)")
                        }
                    }
                    
                    Spacer()
                    
                    Text("\(package.storeProduct.localizedPriceString)")

                }

                if #available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *),
                   let multiSeatTieredPricing = package.storeProduct.multiSeatTieredPricing {
                    Divider()

                    MultiSeatTieredPricingView(multiSeatTieredPricing: multiSeatTieredPricing)
                }

                Divider()

                #if compiler(>=6.4.4)
                if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
                    Button("Set Seats") {
                        self.seatsInput = self.seats.map(String.init) ?? ""
                        self.isShowingSeatsAlert = true
                    }
                    .foregroundColor(.blue)
                    .padding(.vertical, 10)
                    .modifier(SeatsAlertModifier(isPresented: self.$isShowingSeatsAlert,
                                                 input: self.$seatsInput,
                                                 seats: self.$seats))

                    Divider()
                }
                #endif

                self.purchaseButton("Buy as Package") {
                    return await self.purchaseAsPackage()
                }

                Divider()

                self.purchaseButton("Buy as Product") {
                    return await self.purchaseAsProduct()
                }

                #if canImport(UIKit) && !os(watchOS)
                if #available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *),
                   let scene = self.currentScene {
                    Divider()

                    self.purchaseButton("Purchase w/ UIScene") {
                        return await self.purchaseAsPackage(confirmInScene: scene)
                    }
                }
                #endif

                #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                if #available(macOS 15.2, *), let window = self.currentWindow {
                    Divider()

                    self.purchaseButton("Purchase w/ NSWindow") {
                        return await self.purchaseAsPackage(confirmInWindow: window)
                    }
                }
                #endif

                Divider()

                if self.observerModeManager.observerModeEnabled {
                    self.purchaseButton("Buy directly from SK1 (w/o RevenueCat)") {
                        return await self.purchaseAsSK1Product()
                    }

                    #if !os(visionOS)
                    self.purchaseButton("Buy directly from SK2 (w/o RevenueCat)") {
                        return await self.purchaseAsSK2Product()
                    }
                    #endif

                    Divider()
                }
                    
                NavigationLink(destination: PromoOfferDetailsView(package: package)) {
                    Text("View Promo Offers")
                        .foregroundColor(.blue)
                        .padding(.vertical, 10)
                }
            }
            .disabled(self.isPurchasing)
            .alert(isPresented: self.$purchaseSucceeded) {
                Alert(title: Text("Purchased!"))
            }
            .alert(
                isPresented: .init(get: { self.error != nil },
                                   set: { if $0 == false { self.error = nil } }),
                error: self.error.map(LocalizedAlertError.init),
                actions: { _ in
                    Button("OK") {
                        self.error = nil
                    }
                },
                message: { Text($0.subtitle) }
            )
            .task {
                await self.checkIntroEligibility()
            }
        }
        
        private func purchaseAsPackage() async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            let result: PurchaseResult
            do {
                let resultData: PurchaseResultData
                if self.hasCustomPurchaseParams {
                    let params = self.applyingCustomPurchaseParams(to: PurchaseParams.Builder(package: package)).build()
                    resultData = try await Purchases.shared.purchase(params)
                } else {
                    resultData = try await Purchases.shared.purchase(package: self.package)
                }

                self.completedPurchase(resultData)
                if resultData.userCancelled {
                    result = .userCancelled
                } else {
                    result = .success
                }
            } catch {
                result = .failure(error)
            }

            return result
        }
        
        private func purchaseAsProduct() async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            let result: PurchaseResult
            do {
                let resultData: PurchaseResultData
                if self.hasCustomPurchaseParams {
                    let builder = PurchaseParams.Builder(product: self.package.storeProduct)
                    let params = self.applyingCustomPurchaseParams(to: builder).build()
                    resultData = try await Purchases.shared.purchase(params)
                } else {
                    resultData = try await Purchases.shared.purchase(product: self.package.storeProduct)
                }

                self.completedPurchase(resultData)
                if resultData.userCancelled {
                    result = .userCancelled
                } else {
                    result = .success
                }
            } catch {
                result = .failure(error)
            }

            return result
        }

        #if canImport(UIKit) && !os(watchOS)
        @available(iOS 17.0, macCatalyst 17.0, tvOS 17.0, visionOS 1.0, *)
        private func purchaseAsPackage(confirmInScene scene: UIScene) async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            do {
                let params = self.applyingCustomPurchaseParams(to: PurchaseParams.Builder(package: self.package))
                    .with(confirmInScene: scene)
                    .build()
                let resultData = try await Purchases.shared.purchase(params)
                self.completedPurchase(resultData)

                return resultData.userCancelled ? .userCancelled : .success
            } catch {
                return .failure(error)
            }
        }

        private var currentScene: UIScene? {
            return UIApplication.shared.connectedScenes.first(where: {
                $0.activationState == .foregroundActive
            })
        }
        #endif

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        @available(macOS 15.2, *)
        private func purchaseAsPackage(confirmInWindow window: NSWindow) async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            do {
                let params = self.applyingCustomPurchaseParams(to: PurchaseParams.Builder(package: self.package))
                    .with(confirmInWindow: window)
                    .build()
                let resultData = try await Purchases.shared.purchase(params)
                self.completedPurchase(resultData)

                return resultData.userCancelled ? .userCancelled : .success
            } catch {
                return .failure(error)
            }
        }

        private var currentWindow: NSWindow? {
            return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first
        }
        #endif

        private func purchaseAsSK1Product() async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            return await self.observerModeManager.purchaseAsSK1Product(self.package.storeProduct)
        }

        #if !os(visionOS)
        private func purchaseAsSK2Product() async -> PurchaseResult {
            self.isPurchasing = true
            defer { self.isPurchasing = false }

            return await self.observerModeManager.purchaseAsSK2Product(self.package.storeProduct)
        }
        #endif

        /// Whether any user-configured purchase params (metadata, seats) are set.
        private var hasCustomPurchaseParams: Bool {
            return self.customerData.metadata != nil || self.seats != nil
        }

        /// Applies user-configured purchase params (metadata, seats) to the builder.
        /// Params that aren't set are not passed in.
        private func applyingCustomPurchaseParams(to builder: PurchaseParams.Builder) -> PurchaseParams.Builder {
            var builder = builder

            if let metadata = self.customerData.metadata {
                #if ENABLE_TRANSACTION_METADATA
                builder = builder.with(metadata: metadata)
                #else
                _ = metadata
                print("⚠️ Warning - ENABLE_TRANSACTION_METADATA feature flag is not enabled")
                print("⚠️ Warning - Metadata will not be sent with the purchase")
                #endif
            }

            if let seats = self.seats {
                #if compiler(>=6.4.4)
                if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *) {
                    builder = builder.with(seats: seats)
                } else {
                    print("⚠️ Warning - Seats require iOS 16.0+, macOS 13.0+, tvOS 16.0+ or watchOS 9.0+")
                    print("⚠️ Warning - Seats will not be sent with the purchase")
                }
                #else
                _ = seats
                print("⚠️ Warning - Seats require building with Xcode 27.3+ (Swift 6.4.4+)")
                print("⚠️ Warning - Seats will not be sent with the purchase")
                #endif
            }

            return builder
        }

        private func completedPurchase(_ data: PurchaseResultData) {
            print("🚀 Info 💁‍♂️ - Transaction: \(data.transaction?.description ?? "")")
            print("🚀 Info 💁‍♂️ - Info: \(data.customerInfo)")
            print("🚀 Info 💁‍♂️ - User Cancelled: \(data.userCancelled)")
        }

        private func purchaseButton(_ title: String, purchaseAction: @escaping () async -> PurchaseResult) -> some View {
            Button(title) {
                Task<Void, Never> {
                    let purchaseResult = await purchaseAction()
                    switch purchaseResult {
                    case .success:
                        self.purchaseSucceeded = true
                    case .userCancelled:
                        break
                    case .failure(let error):
                        self.error = error
                        print("🚀 Error: \(error)")
                    }
                }
            }
            .foregroundColor(.blue)
            .padding(.vertical, 10)
        }
    }
}

@available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
private struct SeatsAlertModifier: ViewModifier {

    @Binding var isPresented: Bool
    @Binding var input: String
    @Binding var seats: Int?

    func body(content: Content) -> some View {
        content
            .alert("Set Seats", isPresented: self.$isPresented) {
                TextField("Number of seats", text: self.$input)
                    #if os(iOS) || os(visionOS)
                    .keyboardType(.numberPad)
                    #endif
                Button("Set") {
                    let trimmed = self.input.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.seats = trimmed.isEmpty ? nil : Int(trimmed)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Enter the number of seats to purchase. Leave empty to clear.")
            }
    }

}

enum PurchaseResult {
    case success
    case userCancelled
    case failure(Error)
}
