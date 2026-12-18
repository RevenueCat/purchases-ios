//
//  EntitlementView.swift
//  Maestro
//
//  Created by Rick van der Linden on 10/11/2025.
//  Copyright © 2025 RevenueCat, Inc. All rights reserved.
//

@_spi(Internal) @testable import RevenueCat
import SwiftUI

struct EntitlementView: View {
    let identifier: String
    let fetchCurrentCustomerInfo: Bool

    init(identifier: String, fetchCurrentCustomerInfo: Bool = false) {
        self.identifier = identifier
        self.fetchCurrentCustomerInfo = fetchCurrentCustomerInfo
    }

    var entitlement: EntitlementInfo? {
        customerInfo?.entitlements.all[identifier]
    }

    @State private var customerInfo: CustomerInfo?
    @State private var errorDescription: String?
    @State private var cachedMapping: [String: [String]]?

    var body: some View {
        VStack {
            if let entitlement {
                if entitlement.isActive {
                    Text("entitlement (\(entitlement.identifier)): active")
                        .task(id: entitlement.productIdentifier) {
                            await observeCachedMapping(for: entitlement.productIdentifier)
                        }
                } else {
                    Text("entitlement (\(entitlement.identifier)): inactive")
                }
            } else {
                Text("entitlement (\(identifier)): nil")
            }

            if let entitlement {
                Text("verification: " + entitlement.verification.stringValue)
                if cachedMapping?[entitlement.productIdentifier]?.contains(identifier) == true {
                    Text("cached mapping: " + identifier)
                }
            }
            if let customerInfo {
                Text("customer info source: " + customerInfo.originalSource.rawValue)
            }
            if let errorDescription {
                Text("customer info error: " + errorDescription)
            }
        }
        .padding()
        .background(Color.gray.opacity(0.5))
        .padding()
        .task {
            if fetchCurrentCustomerInfo {
                self.cachedMapping = Purchases.shared.cachedProductEntitlementMapping
                do {
                    self.customerInfo = try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent)
                } catch {
                    self.errorDescription = error.localizedDescription
                }
            } else {
                for await customerInfo in Purchases.shared.customerInfoStream {
                    self.customerInfo = customerInfo
                }
            }
        }
    }

    private func observeCachedMapping(for productIdentifier: String) async {
        guard !fetchCurrentCustomerInfo, UserDefaults.standard.bool(forKey: "maestro_wait_for_cached_mapping") else {
            return
        }

        // Observe the SDK's own cache write without triggering a refresh before the offline restart.
        while !Task.isCancelled {
            let mapping = Purchases.shared.cachedProductEntitlementMapping
            if mapping?[productIdentifier]?.contains(identifier) == true {
                self.cachedMapping = mapping
                return
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

fileprivate extension VerificationResult {
    var stringValue: String {
        switch self {
        case .notRequested:
            return "not_requested"
        case .verified:
            return "verified"
        case .verifiedOnDevice:
            return "verified_on_device"
        case .failed:
            return "failed"
        }
    }
}
