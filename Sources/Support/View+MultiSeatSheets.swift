//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  View+MultiSeatSheets.swift
//
//  Created by Will Taylor on 12/10/26.

#if os(iOS) || os(macOS)

import StoreKit
import SwiftUI

// MARK: - Invitation sheet

@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
extension View {

    /// Presents the App Store sheet that lets the customer invite people to a multiseat subscription
    /// they purchased, when `storeProduct` is set.
    ///
    /// RevenueCat looks up the original transaction ID of the customer's active subscription in the
    /// product's subscription group, then presents StoreKit's
    /// `multiSeatInvitationSheet(isPresented:originalTransactionID:onCompletion:)`.
    ///
    /// Changes to `storeProduct`
    /// while a request is in progress are ignored: the system draws the sheet out of process, so it can't be
    /// dismissed or replaced from the app.
    ///
    /// You must build your app with Xcode 27.3+ to use this view modifier.
    ///
    /// Usage:
    /// ```swift
    /// @State private var invitationSheetProduct: StoreProduct?
    ///
    /// var body: some View {
    ///     Button("Invite people") {
    ///         self.invitationSheetProduct = storeProduct
    ///     }
    ///     .multiSeatInvitationSheet(storeProduct: self.$invitationSheetProduct) { result in
    ///         if case let .failure(error) = result {
    ///             print("Couldn't present the invitation sheet: \(error)")
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - storeProduct: A binding to the multiseat subscription product the customer purchased. Setting it
    ///   presents the sheet.
    ///   - onCompletion: Called when the sheet is dismissed, or when it can't be presented. The result is a
    ///   `.success` if the customer dismissed the sheet. Otherwise, it's a `.failure` with:
    ///     - ``ErrorCode/itemNotPurchasedError`` if the customer has no active subscription they purchased
    ///     themselves in the product's subscription group.
    ///     - ``ErrorCode/unsupportedError`` if the product doesn't support multiseat purchases.
    ///     - ``ErrorCode/featureNotSupportedWithStoreKit1`` if the SDK isn't configured to use StoreKit 2.
    ///     - ``ErrorCode/configurationError`` if `Purchases` hasn't been configured.
    ///     - Any error StoreKit returns while presenting the sheet.
    @_spi(Experimental)
    public func multiSeatInvitationSheet(
        storeProduct: Binding<StoreProduct?>,
        onCompletion: @escaping @MainActor (Result<Void, PublicError>) -> Void = { _ in }
    ) -> some View {
        return self.modifier(
            MultiSeatInvitationSheetModifier(
                storeProduct: storeProduct,
                onCompletion: onCompletion
            )
        )
    }

    /// Presents the App Store sheet that lets the customer invite people to a multiseat subscription
    /// they purchased, when `package` is set.
    ///
    /// RevenueCat looks up the original transaction ID of the customer's active subscription in the
    /// subscription group of the package's product, then presents StoreKit's
    /// `multiSeatInvitationSheet(isPresented:originalTransactionID:onCompletion:)`.
    ///
    /// Changes to `package`
    /// while a request is in progress are ignored: the system draws the sheet out of process, so it can't be
    /// dismissed or replaced from the app.
    ///
    /// You must build your app with Xcode 27.3+ to use this view modifier.
    ///
    /// Usage:
    /// ```swift
    /// @State private var invitationSheetPackage: Package?
    ///
    /// var body: some View {
    ///     Button("Invite people") {
    ///         self.invitationSheetPackage = package
    ///     }
    ///     .multiSeatInvitationSheet(package: self.$invitationSheetPackage) { result in
    ///         if case let .failure(error) = result {
    ///             print("Couldn't present the invitation sheet: \(error)")
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - package: A binding to the package containing the multiseat subscription product the customer
    ///   purchased. Setting it presents the sheet.
    ///   - onCompletion: Called when the sheet is dismissed, or when it can't be presented. The result is a
    ///   `.success` if the customer dismissed the sheet. Otherwise, it's a `.failure` with:
    ///     - ``ErrorCode/itemNotPurchasedError`` if the customer has no active subscription they purchased
    ///     themselves in the subscription group of the package's product.
    ///     - ``ErrorCode/unsupportedError`` if the package's product doesn't support multiseat purchases.
    ///     - ``ErrorCode/featureNotSupportedWithStoreKit1`` if the SDK isn't configured to use StoreKit 2.
    ///     - ``ErrorCode/configurationError`` if `Purchases` hasn't been configured.
    ///     - Any error StoreKit returns while presenting the sheet.
    @_spi(Experimental)
    public func multiSeatInvitationSheet(
        package: Binding<Package?>,
        onCompletion: @escaping @MainActor (Result<Void, PublicError>) -> Void = { _ in }
    ) -> some View {
        return self.multiSeatInvitationSheet(
            storeProduct: Binding(
                get: { package.wrappedValue?.storeProduct },
                set: { storeProduct in
                    // The modifier only ever clears the binding.
                    if storeProduct == nil {
                        package.wrappedValue = nil
                    }
                }
            ),
            onCompletion: onCompletion
        )
    }

}

// MARK: - Coordinator

/// Runs one multiseat invitation sheet request at a time: looks up the original transaction ID, presents
/// StoreKit's sheet with it, and reports the result once.
///
/// A request starts with ``start(for:completion:)`` and ends when the lookup fails or StoreKit reports the
/// sheet's completion. Calls to ``start(for:completion:)`` while a request is in progress are ignored.
@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
@MainActor
internal final class MultiSeatInvitationSheetCoordinator: ObservableObject {

    typealias OriginalTransactionIDLookup = @MainActor (StoreProduct) async throws -> UInt64
    typealias Completion = @MainActor (Result<Void, PublicError>) -> Void

    /// Whether StoreKit's sheet is presented. It's only `true` while ``originalTransactionID`` is set.
    @Published var isSheetPresented = false

    /// The original transaction ID for StoreKit's sheet, once the lookup for the current request finishes.
    @Published private(set) var originalTransactionID: UInt64?

    private let lookUpOriginalTransactionID: OriginalTransactionIDLookup

    /// The current request's completion. It's non-`nil` while a request is in progress.
    private var completion: Completion?

    /// The current request's original transaction ID lookup. It's non-`nil` until the lookup finishes.
    private var lookupTask: Task<Void, Never>?

    init(lookUpOriginalTransactionID: @escaping OriginalTransactionIDLookup) {
        self.lookUpOriginalTransactionID = lookUpOriginalTransactionID
    }

    /// Starts a request for `product`, unless one is already in progress.
    /// - Parameter completion: Called once, when the request ends.
    func start(for product: StoreProduct, completion: @escaping Completion) {
        guard self.completion == nil else { return }
        self.completion = completion

        self.lookupTask = Task<Void, Never> {
            do {
                let originalTransactionID = try await self.lookUpOriginalTransactionID(product)
                // A cancelled lookup's request already ended in `cancelLookup()`.
                guard !Task.isCancelled else { return }

                self.lookupTask = nil
                self.originalTransactionID = originalTransactionID
                self.isSheetPresented = true
            } catch {
                guard !Task.isCancelled else { return }

                self.finish(with: .failure(ErrorUtils.purchasesError(withUntypedError: error).asPublicError))
            }
        }
    }

    /// Ends the current request with a failure if its lookup hasn't finished yet, since the sheet can no longer
    /// be presented once the view is gone. Does nothing once the sheet is presented.
    func cancelLookup() {
        guard let lookupTask = self.lookupTask else { return }

        lookupTask.cancel()
        self.finish(with: .failure(ErrorUtils.purchasesError(withUntypedError: CancellationError()).asPublicError))
    }

    /// Called with the result StoreKit reports when the sheet completes.
    func sheetCompleted(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            self.finish(with: .success(()))
        case let .failure(error):
            if let mappedError = MultiSeatSheetsHelper.mapMultiSeatSheetError(error) {
                self.finish(with: .failure(mappedError.asPublicError))
            } else {
                // The customer dismissed the sheet, which isn't an error.
                self.finish(with: .success(()))
            }
        }
    }

}

@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
private extension MultiSeatInvitationSheetCoordinator {

    func finish(with result: Result<Void, PublicError>) {
        guard let completion = self.completion else { return }

        self.completion = nil
        self.lookupTask = nil
        self.isSheetPresented = false
        self.originalTransactionID = nil
        completion(result)
    }

}

// MARK: - Modifier

/// Starts a ``MultiSeatInvitationSheetCoordinator`` request when `storeProduct` is set, and clears
/// `storeProduct` when the request ends.
@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
private struct MultiSeatInvitationSheetModifier: ViewModifier {

    @Binding var storeProduct: StoreProduct?
    let onCompletion: @MainActor (Result<Void, PublicError>) -> Void

    @StateObject private var coordinator = MultiSeatInvitationSheetCoordinator { storeProduct in
        guard Purchases.isConfigured else {
            throw ErrorUtils.configurationError(
                message: "Purchases must be configured before presenting a multiseat invitation sheet."
            )
        }
        return try await Purchases.shared.originalTransactionIDForMultiSeatSheet(for: storeProduct)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: self.storeProduct?.productIdentifier, initial: true) {
                self.startRequestIfNeeded()
            }
            .onDisappear {
                self.coordinator.cancelLookup()
            }
            .storeKitMultiSeatInvitationSheet(
                isPresented: self.$coordinator.isSheetPresented,
                originalTransactionID: self.coordinator.originalTransactionID,
                onCompletion: self.coordinator.sheetCompleted
            )
    }

}

@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
private extension MultiSeatInvitationSheetModifier {

    func startRequestIfNeeded() {
        guard let storeProduct = self.storeProduct else { return }

        let binding = self.$storeProduct
        let onCompletion = self.onCompletion
        self.coordinator.start(for: storeProduct) { result in
            binding.wrappedValue = nil
            onCompletion(result)
        }
    }

}

@available(iOS 27.3, macOS 27.3, *)
@available(tvOS, unavailable)
@available(watchOS, unavailable)
@available(visionOS, unavailable)
private extension View {

    @ViewBuilder
    func storeKitMultiSeatInvitationSheet(
        isPresented: Binding<Bool>,
        originalTransactionID: UInt64?,
        onCompletion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> some View {
        #if compiler(>=6.4.4)
        // StoreKit's modifier only presents when `isPresented` changes to `true` while it's attached: it
        // ignores `isPresented` if it's already `true` when the modifier is first applied. So it's always
        // attached, and needs an ID before the lookup finishes. `isPresented` is only `true` while
        // `originalTransactionID` is set, so StoreKit never presents the sheet with the placeholder `0`.
        self.multiSeatInvitationSheet(
            isPresented: isPresented,
            originalTransactionID: originalTransactionID ?? 0,
            onCompletion: onCompletion
        )
        #else
        // StoreKit's modifier isn't available. The original transaction ID lookup fails with an
        // `unsupportedError` on these compilers, so the sheet is never requested.
        self
        #endif
    }

}

#endif
