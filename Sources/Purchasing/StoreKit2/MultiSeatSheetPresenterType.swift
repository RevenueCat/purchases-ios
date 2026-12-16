//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  MultiSeatSheetPresenterType.swift
//
//  Created by Will Taylor on 11/13/26.

import Foundation
import StoreKit

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Abstraction over StoreKit's multi-seat sheet presentation APIs, so they can be easily mocked in tests.
internal protocol MultiSeatSheetPresenterType: Sendable {

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatInvitationSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws
    #endif

    #if os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatInvitationSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws
    #endif

}

/// Default ``MultiSeatSheetPresenterType`` that forwards to `StoreKit.AppStore`.
internal struct StoreKitMultiSeatSheetPresenter: MultiSeatSheetPresenterType {

    #if (os(iOS) || targetEnvironment(macCatalyst)) && canImport(UIKit)
    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatInvitationSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws {
        #if compiler(>=6.4.4)
        try await StoreKit.AppStore.presentMultiSeatInvitationSheet(
            from: controller,
            originalTransactionID: originalTransactionID
        )
        #else
        throw ErrorUtils.unsupportedError(
            message: "Cannot present Apple multiseat invitation sheet. Please build your app " +
            "with Xcode 27.3+ to present the sheet."
        )
        #endif
    }

    @available(iOS 27.3, *)
    @available(macOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from controller: UIViewController,
        originalTransactionID: UInt64
    ) async throws {
        #if compiler(>=6.4.4)
        try await StoreKit.AppStore.presentMultiSeatDataSharingConsentSheet(
            from: controller,
            originalTransactionID: originalTransactionID
        )
        #else
        throw ErrorUtils.unsupportedError(
            message: Strings.storeKit.sk2_multi_seat_data_sharing_consent_sheet_requires_xcode_27_3.description
        )
        #endif
    }
    #endif

    #if os(macOS) && canImport(AppKit)
    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatInvitationSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws {
        #if compiler(>=6.4.4)
        try await StoreKit.AppStore.presentMultiSeatInvitationSheet(
            from: window,
            originalTransactionID: originalTransactionID
        )
        #else
        throw ErrorUtils.unsupportedError(
            message: "Cannot present Apple multiseat invitation sheet. Please build your app " +
            "with Xcode 27.3+ to present the sheet."
        )
        #endif
    }

    @available(macOS 27.3, *)
    @available(iOS, unavailable)
    @available(watchOS, unavailable)
    @available(tvOS, unavailable)
    @available(visionOS, unavailable)
    @MainActor
    func presentMultiSeatDataSharingConsentSheet(
        from window: NSWindow,
        originalTransactionID: UInt64
    ) async throws {
        #if compiler(>=6.4.4)
        try await StoreKit.AppStore.presentMultiSeatDataSharingConsentSheet(
            from: window,
            originalTransactionID: originalTransactionID
        )
        #else
        throw ErrorUtils.unsupportedError(
            message: Strings.storeKit.sk2_multi_seat_data_sharing_consent_sheet_requires_xcode_27_3.description
        )
        #endif
    }
    #endif

}
