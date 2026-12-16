//
//  PresentAppleHostedMultiseatDataSharingConsentSheetButton.swift
//  Shared
//
//  Created by Will Taylor on 12/14/26.
//

import SwiftUI

@_spi(Experimental) import RevenueCat

#if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
import UIKit
#elseif os(macOS) && canImport(AppKit)
import AppKit
#endif

/// Presents the Apple-hosted multiseat data sharing consent sheet for `storeProduct`'s subscription group,
/// showing an alert if presenting it fails.
///
/// When the sheet isn't supported in the current build or OS, the button is disabled and the reason is
/// shown underneath it.
struct PresentAppleHostedMultiseatDataSharingConsentSheetButton: View {

    let storeProduct: StoreProduct

    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                self.presentMultiSeatDataSharingConsentSheetIfSupported()
            } label: {
                Text(Self.title)
                    .multilineTextAlignment(.leading)
            }
            .disabled(Self.unsupportedReason != nil)

            if let unsupportedReason = Self.unsupportedReason {
                Text(unsupportedReason)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .alert(
            "Multiseat Data Sharing Consent Sheet Error",
            isPresented: Binding(
                get: { self.errorMessage != nil },
                set: { if !$0 { self.errorMessage = nil } }
            ),
            presenting: self.errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    private static let title = "Show Apple-hosted Multiseat Data Sharing Consent Sheet"

    /// Why the sheet can't be presented in this build or on this OS, or `nil` if it can.
    private static var unsupportedReason: String? {
        #if !compiler(>=6.4.4)
        return "Requires building with Xcode 27.3+ (Swift 6.4.4+)."
        #elseif os(macOS) && canImport(AppKit)
        if #available(macOS 27.3, *) {
            return nil
        } else {
            return "Requires macOS 27.3+."
        }
        #elseif !((os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit))
        return "Only available on iOS, Mac Catalyst and macOS."
        #else
        if #available(iOS 27.3, *) {
            return nil
        } else {
            return "Requires iOS 27.3+ or Mac Catalyst 27.3+."
        }
        #endif
    }

    private func presentMultiSeatDataSharingConsentSheetIfSupported() {
        #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
        if #available(iOS 27.3, *) {
            self.presentMultiSeatDataSharingConsentSheet()
        }
        #elseif os(macOS) && canImport(AppKit)
        if #available(macOS 27.3, *) {
            self.presentMultiSeatDataSharingConsentSheet()
        }
        #endif
    }

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    private func presentMultiSeatDataSharingConsentSheet() {
        guard let viewController = Self.topViewController else {
            self.errorMessage = "Could not find a view controller to present from."
            return
        }

        Task { @MainActor in
            do {
                try await Purchases.shared.presentMultiSeatDataSharingConsentSheet(
                    for: self.storeProduct,
                    from: viewController
                )
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private static var topViewController: UIViewController? {
        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var viewController = windowScene?.keyWindow?.rootViewController

        while let presented = viewController?.presentedViewController {
            viewController = presented
        }

        return viewController
    }
    #elseif os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    private func presentMultiSeatDataSharingConsentSheet() {
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else {
            self.errorMessage = "Could not find a window to present from."
            return
        }

        Task { @MainActor in
            do {
                try await Purchases.shared.presentMultiSeatDataSharingConsentSheet(
                    for: self.storeProduct,
                    from: window
                )
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }
    #endif

}
