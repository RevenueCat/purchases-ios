//
//  MultiSeatTieredPricingView.swift
//  PurchaseTester
//
//  Created by Will Taylor on 12/8/26.
//

import SwiftUI

@_spi(Experimental) import RevenueCat

/// Shows the seat tiers of a multiseat subscription and the price of one seat in each.
@available(iOS 27.3, macOS 27.3, tvOS 27.3, watchOS 27.3, visionOS 27.3, *)
struct MultiSeatTieredPricingView: View {

    let multiSeatTieredPricing: MultiSeatTieredPricing

    // Sorted by minimum seats in the SDK.
    private var tiers: [MultiSeatPriceTier] { self.multiSeatTieredPricing.priceTiers }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Multiseat tiered pricing", systemImage: "person.3.fill")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                Text(self.pricingModelDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 0) {
                ForEach(Array(self.tiers.enumerated()), id: \.offset) { index, tier in
                    if index > 0 {
                        Divider()
                    }

                    self.row(for: tier)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))
            )
        }
        .padding(.vertical, 6)
    }

    private func row(for tier: MultiSeatPriceTier) -> some View {
        HStack(spacing: 8) {
            Text(Self.seatRange(for: tier))
                .font(.subheadline)

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(tier.localizedPricePerSeatString)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                + Text(" / seat")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text(tier.currencyCode ?? "No currency code")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    /// Matches App Store Connect's names for the two seat-based pricing models.
    private var pricingModelDescription: String {
        return self.tiers.count > 1 ? "Volume discount · \(self.tiers.count) tiers" : "Per-seat"
    }

    private static func seatRange(for tier: MultiSeatPriceTier) -> String {
        guard let maximumSeats = tier.maximumSeats else {
            return "\(tier.minimumSeats)+ seats"
        }

        if maximumSeats == tier.minimumSeats {
            return maximumSeats == 1 ? "1 seat" : "\(maximumSeats) seats"
        }

        return "\(tier.minimumSeats)–\(maximumSeats) seats"
    }
}
