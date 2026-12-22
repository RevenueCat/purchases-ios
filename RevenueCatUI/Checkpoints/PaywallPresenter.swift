//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PaywallPresenter.swift
//
//  Created by Rick van der Linden.
//

import Foundation
@_spi(Internal) import RevenueCat
#if os(iOS) && !targetEnvironment(macCatalyst)
import UIKit
#endif

/// Reports how a custom paywall presentation ended.
///
/// Call this once when the presentation ends. RevenueCat ignores later calls for the same checkpoint.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public typealias PaywallPresentationCompletion = @MainActor (PaywallPresentationResult) -> Void

/// Presents a custom paywall for an offering selected by a checkpoint.
///
/// Set an instance on ``Purchases/paywallPresenter`` to use it for all checkpoint-selected offerings.
/// The presenter owns its UI and reports how the presentation ended; RevenueCat owns purchase synchronization and
/// determines which entitlements were obtained while the checkpoint was presented.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
public protocol PaywallPresenter: AnyObject {

    /// Presents a checkpoint-selected offering and reports how the presentation ended through `completion`.
    ///
    /// The checkpoint remains pending until `completion` is called. Only the first reported result is used;
    /// later calls are ignored.
    func present(
        params: PaywallPresentationParams,
        completion: @escaping PaywallPresentationCompletion
    )

}

/// Presents a checkpoint-selected offering using a custom paywall.
///
/// The checkpoint remains pending until the completion closure is called. Only the first reported result is used;
/// later calls are ignored. Pass this closure to
/// ``Purchases/checkpoint(_:customVariables:presentationMode:paywallPresenter:errorPresenter:_:)`` to override the
/// global presenter for one checkpoint call. RevenueCat synchronizes purchases and determines which entitlements were
/// obtained after the presentation ends.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
public typealias PaywallPresentationHandler = @MainActor (
    PaywallPresentationParams,
    @escaping PaywallPresentationCompletion
) -> Void

/// Context for a custom checkpoint paywall presentation.
///
/// This separate type keeps the presenter's method signature extensible as presentation context grows.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
public struct PaywallPresentationParams {

    /// The identifier of the checkpoint that selected this offering.
    public let checkpointIdentifier: String

    /// The custom variables supplied to the checkpoint.
    public let customVariables: [String: CustomVariableValue]

    /// How the checkpoint requested that its UI be presented.
    ///
    /// This is always either ``FlowPresentationMode/modalFullScreen`` or ``FlowPresentationMode/modalSheet``;
    /// ``FlowPresentationMode/default`` is resolved by the SDK before the custom presenter is called.
    public let presentationMode: FlowPresentationMode

    /// The offering for which to present the paywall.
    public let offering: Offering

    #if os(iOS) && !targetEnvironment(macCatalyst)
    /// The window scene passed to the checkpoint call, if any.
    public var windowScene: UIWindowScene? {
        return self.presentationContext?.windowScene
    }
    #endif

    /// The handler used to present errors from this paywall's checkpoint flow.
    let errorPresentationHandler: ErrorPresentationHandler?

    /// The presentation context in which the SDK presents this paywall.
    let presentationContext: PresentationContext?

    /// The handler used by the SDK presenter to forward paywall lifecycle events to checkpoint listeners.
    let onFlowEvent: (@MainActor (FlowEvent) -> Void)?
    var afterPresentationSlotRelease: (@MainActor (@escaping @MainActor () -> Void) -> Void)?

    /// Creates presentation context for an offering selected by a checkpoint.
    ///
    /// - Parameters:
    ///   - checkpointIdentifier: The identifier of the checkpoint that selected the offering.
    ///   - customVariables: The custom variables supplied to the checkpoint.
    ///   - offering: The offering for which to present the paywall.
    init(
        checkpointIdentifier: String,
        customVariables: [String: CustomVariableValue] = [:],
        presentationMode: FlowPresentationMode = .modalSheet,
        offering: Offering,
        errorPresentationHandler: ErrorPresentationHandler? = nil,
        presentationContext: PresentationContext?,
        onFlowEvent: (@MainActor (FlowEvent) -> Void)? = nil
    ) {
        self.checkpointIdentifier = checkpointIdentifier
        self.customVariables = customVariables
        self.presentationMode = presentationMode
        self.offering = offering
        self.errorPresentationHandler = errorPresentationHandler
        self.presentationContext = presentationContext
        self.onFlowEvent = onFlowEvent
    }

}

/// Describes how a custom checkpoint paywall presentation ended.
///
/// After ``continued`` or ``closed``, RevenueCat synchronizes purchases and refreshes customer information before
/// completing the checkpoint. ``navigatedBack`` skips synchronization and does not invoke the checkpoint's passed
/// callback.
@_spi(Experimental)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@MainActor
public struct PaywallPresentationResult: Hashable {

    private let rawValue: Int

    private init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// The customer went through the custom paywall presentation and the checkpoint should continue: they purchased,
    /// restored access, or chose to continue without purchasing.
    ///
    /// RevenueCat synchronizes purchases and refreshes customer information before completing the checkpoint.
    public static let continued = Self(rawValue: 0)

    /// The customer closed the custom paywall and the checkpoint should continue.
    ///
    /// RevenueCat synchronizes purchases and refreshes customer information before completing the checkpoint.
    public static let closed = Self(rawValue: 1)

    /// The customer backed out of the paywall.
    ///
    /// RevenueCat does not synchronize purchases or invoke the checkpoint's passed callback, leaving the app at the
    /// point from which it presented the checkpoint.
    public static let navigatedBack = Self(rawValue: 2)

    /// Internal: The SDK-provided paywall could not complete its presentation.
    static let failed = Self(rawValue: 3)

}
