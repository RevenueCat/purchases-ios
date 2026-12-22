//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  PresentationContextModifier.swift
//
//  Created by Rick van der Linden on 10/9/26.

@_spi(Internal) import RevenueCat
import SwiftUI

#if canImport(UIKit) && !os(watchOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if canImport(UIKit) && !os(watchOS)
typealias PurchasePresentationWindow = UIWindow
#elseif canImport(AppKit)
typealias PurchasePresentationWindow = NSWindow
#endif

#if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class PresentationWindowStore: Sendable {

    // Keep the window weak because its view hierarchy owns the object using this store.
    @MainActor private(set) weak var window: PurchasePresentationWindow?
    @MainActor private weak var owner: AnyObject?

    @MainActor
    var presentationContext: PresentationContext? {
        #if canImport(UIKit) && !os(watchOS)
        return self.window.flatMap {
            PresentationContext(window: $0, allowsDefaultPresentationFallback: true)
        }
        #elseif canImport(AppKit)
        return self.window.map {
            PresentationContext(window: $0, allowsDefaultPresentationFallback: true)
        }
        #endif
    }

    @MainActor
    func update(_ window: PurchasePresentationWindow?, reportedBy owner: AnyObject) {
        if let window {
            self.window = window
            self.owner = owner
        } else if self.owner === owner {
            self.window = nil
            self.owner = nil
        }
    }

}
#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct PresentationContextModifier: ViewModifier {

    #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
    private let onWindowChange: @MainActor (PurchasePresentationWindow?, AnyObject) -> Void
    #endif
    #if os(iOS) && !targetEnvironment(macCatalyst)
    private let onDismiss: (@MainActor () -> Void)?
    #endif

    init(purchaseHandler: PurchaseHandler) {
        #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
        self.onWindowChange = { window, owner in
            purchaseHandler.updatePresentationWindow(window, reportedBy: owner)
        }
        #endif
        #if os(iOS) && !targetEnvironment(macCatalyst)
        self.onDismiss = nil
        #endif
    }

    #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
    init(onWindowChange: @escaping @MainActor (PurchasePresentationWindow?, AnyObject) -> Void) {
        self.onWindowChange = onWindowChange
        #if os(iOS) && !targetEnvironment(macCatalyst)
        self.onDismiss = nil
        #endif
    }
    #endif

    #if os(iOS) && !targetEnvironment(macCatalyst)
    init(onWindowChange: @escaping @MainActor (PurchasePresentationWindow?, AnyObject) -> Void,
         onDismiss: (@MainActor () -> Void)?) {
        self.onWindowChange = onWindowChange
        self.onDismiss = onDismiss
    }
    #endif

    func body(content: Content) -> some View {
        #if (canImport(UIKit) && !os(watchOS)) || canImport(AppKit)
        content.background {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            PresentationContextReader(onWindowChange: self.onWindowChange, onDismiss: self.onDismiss)
                .frame(width: 0, height: 0)
            #else
            PresentationContextReader { window, owner in
                self.onWindowChange(window, owner)
            }
            .frame(width: 0, height: 0)
            #endif
        }
        #else
        content
        #endif
    }

}

#if os(iOS) && !targetEnvironment(macCatalyst)
@MainActor
final class PresentationDismissalConfirmation {

    typealias TransitionCompletion = @MainActor (_ cancelled: Bool) -> Void

    private var isAwaitingTransition = false
    private var didConfirm = false

    func confirm(
        afterTransition: ((@escaping TransitionCompletion) -> Void)?,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        guard !self.isAwaitingTransition, !self.didConfirm else { return }
        guard let afterTransition else {
            self.didConfirm = true
            onDismiss()
            return
        }

        self.isAwaitingTransition = true
        afterTransition { cancelled in
            self.isAwaitingTransition = false
            guard !cancelled, !self.didConfirm else { return }
            self.didConfirm = true
            onDismiss()
        }
    }

}
#endif

#if canImport(UIKit) && !os(watchOS)
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PresentationContextReader: UIViewRepresentable {

    let onWindowChange: @MainActor (UIWindow?, AnyObject) -> Void
    #if os(iOS) && !targetEnvironment(macCatalyst)
    let onDismiss: (@MainActor () -> Void)?
    #endif

    func makeUIView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindowChange = self.onWindowChange
        #if os(iOS) && !targetEnvironment(macCatalyst)
        view.onDismiss = self.onDismiss
        #endif
        return view
    }

    func updateUIView(_ view: WindowReaderView, context: Context) {
        view.onWindowChange = self.onWindowChange
        #if os(iOS) && !targetEnvironment(macCatalyst)
        view.onDismiss = self.onDismiss
        #endif
        view.notifyWindowChange()
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
    static func dismantleUIView(_ view: WindowReaderView, coordinator: ()) {
        // SwiftUI removed the observed content from its view tree. Covering it leaves the reader mounted.
        view.confirmDismissal()
    }
    #endif

    @MainActor
    final class WindowReaderView: UIView {

        var onWindowChange: (@MainActor (UIWindow?, AnyObject) -> Void)?
        #if os(iOS) && !targetEnvironment(macCatalyst)
        var onDismiss: (@MainActor () -> Void)?
        private weak var host: UIViewController?
        private let dismissalConfirmation = PresentationDismissalConfirmation()
        #endif

        override func didMoveToWindow() {
            super.didMoveToWindow()
            self.notifyWindowChange()
            #if os(iOS) && !targetEnvironment(macCatalyst)
            guard self.onDismiss != nil else { return }
            if self.window != nil {
                // Remember the UIKit host while the responder chain is still attached to the window.
                self.host = sequence(first: self as UIResponder, next: { $0.next })
                    .lazy.compactMap { $0 as? UIViewController }.first
            } else if let host = self.host,
                      sequence(first: host, next: { $0.parent })
                        .contains(where: { $0.isBeingDismissed || $0.isMovingFromParent }) {
                // A cover also detaches the window. Only a host dismissal or removal confirms it here.
                self.confirmDismissal()
            }
            #endif
        }

        #if os(iOS) && !targetEnvironment(macCatalyst)
        func confirmDismissal() {
            guard let onDismiss = self.onDismiss else { return }
            guard let coordinator = self.host?.transitionCoordinator else {
                self.dismissalConfirmation.confirm(afterTransition: nil, onDismiss: onDismiss)
                return
            }
            // UIKit can run the completion even if it cannot queue the animation.
            self.dismissalConfirmation.confirm(afterTransition: { completion in
                _ = coordinator.animate(alongsideTransition: nil) { context in
                    completion(context.isCancelled)
                }
            }, onDismiss: onDismiss)
        }
        #endif

        func notifyWindowChange() {
            self.onWindowChange?(self.window, self)
        }

    }

}
#elseif canImport(AppKit)
@available(macOS 12.0, *)
private struct PresentationContextReader: NSViewRepresentable {

    let onWindowChange: @MainActor (NSWindow?, AnyObject) -> Void

    func makeNSView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindowChange = self.onWindowChange
        return view
    }

    func updateNSView(_ view: WindowReaderView, context: Context) {
        view.onWindowChange = self.onWindowChange
        view.notifyWindowChange()
    }

    @MainActor
    final class WindowReaderView: NSView {

        var onWindowChange: (@MainActor (NSWindow?, AnyObject) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            self.notifyWindowChange()
        }

        func notifyWindowChange() {
            self.onWindowChange?(self.window, self)
        }

    }

}
#endif
