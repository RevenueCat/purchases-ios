//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  StackComponentView.swift
//
//  Created by James Borthwick on 2024-08-20.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

typealias PresentedStackPartial = PaywallComponent.PartialStackComponent

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct BadgeContents {

    let badge: PaywallComponent.Badge

    /// One per component in `badge.stack`.
    let viewModels: [PaywallComponentViewModel]

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
class StackComponentViewModel: OfferEligibilityVisibilityDependency {

    let component: PaywallComponent.StackComponent
    let uiConfigProvider: UIConfigProvider
    private let presentedOverrides: PresentedOverrides<PresentedStackPartial>?
    let dependsOnOfferEligibility: Bool

    let viewModels: [PaywallComponentViewModel]

    let badgeViewModels: [BadgeContents]

    /// Only undecorated, unconditional wrappers can disappear with their promoted buttons.
    /// An authored empty stack, decoration, or an uncertain override keeps its existing layout.
    var nativeButtonContainerIdentifiers: Set<ObjectIdentifier>? {
        guard !self.viewModels.isEmpty,
              self.component.background == nil, self.component.backgroundColor == nil,
              self.component.border == nil, self.component.shadow == nil, self.component.badge == nil,
              !self.hasGlassEffect,
              self.component.overrides == nil else { return nil }
        var identifiers: Set<ObjectIdentifier> = []
        for item in self.viewModels {
            switch item {
            case .button(let button): identifiers.insert(ObjectIdentifier(button))
            case .stack(let stack):
                guard let nested = stack.nativeButtonContainerIdentifiers else { return nil }
                identifiers.formUnion(nested)
            default: return nil
            }
        }
        return identifiers
    }

    /// Whether this stack's first child leads to the paywall's hero media, which bleeds into the top safe area.
    /// The remaining children are then overlays that ZStack rendering pushes below the safe area.
    func firstChildLeadsToHero(_ heroIdentifier: ObjectIdentifier?) -> Bool {
        guard let heroIdentifier else { return false }
        return self.viewModels.first?.firstNativeMediaIdentifier == heroIdentifier
    }

    /// Whether this stack renders anything a screen reader can announce, at any depth.
    /// Anything uncertain counts as `true`, so a derived label never overrides wording that works.
    var containsAnnounceableContent: Bool {
        guard self.component.visible ?? true else {
            return false
        }

        return self.viewModels.contains(where: Self.announces)
            || self.badgeViewModels.contains { $0.viewModels.contains(where: Self.announces) }
    }

    private static func announces(_ viewModel: PaywallComponentViewModel) -> Bool {
        switch viewModel {
        case .text(let text):
            return text.announcesText
        case .stack(let stack):
            return stack.containsAnnounceableContent
        case .stickyFooter(let footer):
            return footer.stackViewModel.containsAnnounceableContent

        // Composites that own text of their own, or a subtree we do not walk.
        case .root, .button, .package, .purchaseButton, .timeline, .tabs, .tabControl,
             .tabControlButton, .tabControlToggle, .carousel, .countdown:
            return true

        // Purely visual.
        case .icon, .image, .video, .webView:
            return false
        }
    }

    private let discardRules: Bool

    init(
        component: PaywallComponent.StackComponent,
        viewModels: [PaywallComponentViewModel],
        badgeViewModels: [BadgeContents],
        uiConfigProvider: UIConfigProvider,
        discardRules: Bool = false
    ) {
        self.component = component
        self.viewModels = viewModels
        self.uiConfigProvider = uiConfigProvider
        self.badgeViewModels = badgeViewModels
        self.discardRules = discardRules
        let presentedOverrides = component.overrides?.toPresentedOverrides(discardRules: discardRules)
        self.presentedOverrides = presentedOverrides
        self.dependsOnOfferEligibility = presentedOverrides?.contains(where: \.dependsOnOfferEligibility) ?? false
    }

    /// Overrides only change glass, they never add or remove it, so the base stack decides if there is glass.
    var hasGlassEffect: Bool {
        return GlassSupport.isAvailable && self.component.glassEffect != nil
    }

    func copy(withViewModels newViewModels: [PaywallComponentViewModel]) -> StackComponentViewModel {
        return StackComponentViewModel(
            component: self.component,
            viewModels: newViewModels,
            badgeViewModels: self.badgeViewModels,
            uiConfigProvider: self.uiConfigProvider,
            discardRules: self.discardRules
        )
    }

    // swiftlint:disable:next function_parameter_count
    func styles(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        selectedPackageId: String?,
        customVariables: [String: CustomVariableValue],
        stateValues: [String: PaywallComponent.ConditionValue] = [:],
        stateDefaults: [String: PaywallComponent.ConditionValue] = [:],
        windowSize: CGSize? = nil,
        isSplitFooter: Bool = false,
        colorScheme: ColorScheme,
        isGlassAvailable: Bool = GlassSupport.isAvailable
    ) -> StackComponentStyle {
        let conditionContext = self.uiConfigProvider.conditionContext(
            selectedPackageId: selectedPackageId,
            customVariables: customVariables,
            stateValues: stateValues,
            stateDefaults: stateDefaults,
            windowSize: windowSize
        )

        let partial = PresentedStackPartial.buildPartial(
            state: state,
            condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: isEligibleForPromoOffer,
            conditionContext: conditionContext,
            with: self.presentedOverrides
        )

        let presentedBadge = partial?.badge ?? self.component.badge
        let presentedBadgeViewModels = presentedBadge
            .flatMap { badge in self.badgeViewModels.first { $0.badge === badge }?.viewModels } ?? []

        return StackComponentStyle(
            uiConfigProvider: self.uiConfigProvider,
            badgeViewModels: presentedBadgeViewModels,
            visible: partial?.visible ?? self.component.visible ?? true,
            dimension: partial?.dimension ?? self.component.dimension,
            size: partial?.size ?? self.component.size,
            spacing: partial?.spacing ?? self.component.spacing,
            backgroundColor: partial?.backgroundColor ?? self.component.backgroundColor,
            background: partial?.background ?? self.component.background,
            padding: partial?.padding ?? self.component.padding,
            margin: partial?.margin ?? self.component.margin,
            shape: partial?.shape ?? self.component.shape,
            border: partial?.border ?? self.component.border,
            shadow: partial?.shadow ?? self.component.shadow,
            badge: presentedBadge,
            overflow: partial?.overflow ?? self.component.overflow,
            isSplitFooter: isSplitFooter,
            glassEffect: self.component.glassEffect?.restyled(with: partial?.glassEffect),
            isGlassAvailable: isGlassAvailable,
            colorScheme: colorScheme
        )
    }

    @ViewBuilder
    // swiftlint:disable:next function_parameter_count
    func styles(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        selectedPackageId: String?,
        customVariables: [String: CustomVariableValue],
        stateValues: [String: PaywallComponent.ConditionValue] = [:],
        stateDefaults: [String: PaywallComponent.ConditionValue] = [:],
        windowSize: CGSize? = nil,
        isSplitFooter: Bool = false,
        colorScheme: ColorScheme,
        isGlassAvailable: Bool = GlassSupport.isAvailable,
        @ViewBuilder apply: @escaping (StackComponentStyle) -> some View
    ) -> some View {
        let style = styles(
            state: state,
            condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: isEligibleForPromoOffer,
            selectedPackageId: selectedPackageId,
            customVariables: customVariables,
            stateValues: stateValues,
            stateDefaults: stateDefaults,
            windowSize: windowSize,
            isSplitFooter: isSplitFooter,
            colorScheme: colorScheme,
            isGlassAvailable: isGlassAvailable
        )
        apply(style)
    }

    func visible(
        state: ComponentViewState,
        condition: ScreenCondition,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool,
        conditionContext: ConditionContext
    ) -> Bool {
        let partial = PresentedStackPartial.buildPartial(
            state: state,
            condition: condition,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: isEligibleForPromoOffer,
            conditionContext: conditionContext,
            with: self.presentedOverrides
        )
        return partial?.visible ?? self.component.visible ?? true
    }

}

extension PresentedStackPartial: PresentedPartial {

    static func combine(
        _ base: PaywallComponent.PartialStackComponent?,
        with other: PaywallComponent.PartialStackComponent?
    ) -> Self {

        let name = other?.name ?? base?.name
        let visible = other?.visible ?? base?.visible
        let dimension = other?.dimension ?? base?.dimension
        let size = other?.size ?? base?.size
        let spacing = other?.spacing ?? base?.spacing
        let background = other?.background ?? base?.background
        let backgroundColor = other?.backgroundColor ?? base?.backgroundColor
        let padding = other?.padding ?? base?.padding
        let margin = other?.margin ?? base?.margin
        let shape = other?.shape ?? base?.shape
        let border = other?.border ?? base?.border
        let shadow = other?.shadow ?? base?.shadow
        let overflow = other?.overflow ?? base?.overflow
        let badge = other?.badge ?? base?.badge
        let glassEffect = base?.glassEffect?.restyled(with: other?.glassEffect) ?? other?.glassEffect

        return .init(
            name: name,
            visible: visible,
            dimension: dimension,
            size: size,
            spacing: spacing,
            backgroundColor: backgroundColor,
            background: background,
            padding: padding,
            margin: margin,
            shape: shape,
            border: border,
            shadow: shadow,
            overflow: overflow,
            glassEffect: glassEffect,
            badge: badge
        )
    }

}

private extension PaywallComponent.GlassEffect {

    func restyled(with override: PaywallComponent.GlassEffect?) -> PaywallComponent.GlassEffect {
        guard let override else {
            return self
        }
        return .init(style: override.style, tint: override.tint ?? self.tint)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct StackComponentStyle {

    enum StackStrategy {
        case normal, flex
    }

    let visible: Bool
    let dimension: PaywallComponent.Dimension
    let size: PaywallComponent.Size
    let spacing: CGFloat?
    let backgroundStyle: BackgroundStyle?
    let padding: EdgeInsets
    let margin: EdgeInsets
    let shape: ShapeModifier.Shape?
    let border: ShapeModifier.BorderInfo?
    let shadow: ShadowModifier.ShadowInfo?
    let badge: BadgeModifier.BadgeInfo?
    let glass: GlassEffectModifier.GlassInfo?
    let scrollable: Bool?
    let scrollAxis: Axis?

    init(
        uiConfigProvider: UIConfigProvider,
        badgeViewModels: [PaywallComponentViewModel],
        visible: Bool,
        dimension: PaywallComponent.Dimension,
        size: PaywallComponent.Size,
        spacing: CGFloat?,
        backgroundColor: PaywallComponent.ColorScheme?,
        background: PaywallComponent.Background?,
        padding: PaywallComponent.Padding,
        margin: PaywallComponent.Padding,
        shape: PaywallComponent.Shape?,
        border: PaywallComponent.Border?,
        shadow: PaywallComponent.Shadow?,
        badge: PaywallComponent.Badge?,
        overflow: PaywallComponent.StackComponent.Overflow?,
        isSplitFooter: Bool,
        glassEffect: PaywallComponent.GlassEffect?,
        isGlassAvailable: Bool,
        colorScheme: ColorScheme
    ) {
        let glass = isGlassAvailable ? glassEffect.map { glassEffect in
            GlassEffectModifier.GlassInfo(
                style: glassEffect.style,
                tint: glassEffect.tint?.asDisplayable(uiConfigProvider: uiConfigProvider)
            )
        } : nil
        let usesGlassInsteadOfFill = glass != nil

        self.glass = glass
        self.visible = visible
        self.dimension = dimension
        // Fill the column with the footer's background and border even when its content is short.
        self.size = isSplitFooter ? .init(width: size.width, height: .fill) : size
        self.spacing = spacing
        self.backgroundStyle = usesGlassInsteadOfFill
            ? nil
            : (background?.asDisplayable(uiConfigProvider: uiConfigProvider) ??
                backgroundColor?.asDisplayable(uiConfigProvider: uiConfigProvider).backgroundStyle)
        self.padding = padding.edgeInsets
        self.margin = margin.edgeInsets
        self.shape = usesGlassInsteadOfFill
            ? ShapeModifier.Shape.glassShape(for: shape?.shape).squaringCorners(nextTo: badge)
            : shape?.shape
        self.border = usesGlassInsteadOfFill ? nil : border?.border(uiConfigProvider: uiConfigProvider)
        self.shadow = usesGlassInsteadOfFill
            ? nil
            : shadow?.shadow(uiConfigProvider: uiConfigProvider, colorScheme: colorScheme)
        self.badge = badge?.badge(stackShape: self.shape,
                                  stackUsesGlassInsteadOfFill: usesGlassInsteadOfFill,
                                  stackBorder: badge?.stack.border?.border(uiConfigProvider: uiConfigProvider),
                                  badgeViewModels: badgeViewModels,
                                  uiConfigProvider: uiConfigProvider)

        let authoredAxis: Axis
        switch self.dimension {
        case .horizontal: authoredAxis = .horizontal
        case .vertical, .zlayer: authoredAxis = .vertical
        }
        switch overflow {
        case .default:
            self.scrollable = false
            self.scrollAxis = nil
        case .scroll:
            self.scrollable = true
            self.scrollAxis = authoredAxis
        case nil:
            self.scrollable = nil
            self.scrollAxis = isSplitFooter ? .vertical : authoredAxis
        }
    }

    var vstackStrategy: StackStrategy {
        // Ensure vertical
        guard case let .vertical(_, distribution) = self.dimension else {
            return .normal
        }

        switch distribution {
        case .start, .center, .end:
            return .normal
        case .spaceBetween, .spaceAround, .spaceEvenly:
            // We dont want to use a flex stack if its axis is set to fit.
            // Otherwise we would be adding Spacer()'s which would make the stack act as fill.
            switch self.size.height {
            case .fit:
                return .normal
            default:
                return .flex
            }
        }
    }

    var hstackStrategy: StackStrategy {
        // Ensure horizontal
        guard case let .horizontal(_, distribution) = self.dimension else {
            return .normal
        }

        switch distribution {
        case .start, .center, .end:
            return .normal
        case .spaceBetween, .spaceAround, .spaceEvenly:
            // We dont want to use a flex stack if its axis is set to fit.
            // Otherwise we would be adding Spacer()'s which would make the stack act as fill.
            switch self.size.width {
            case .fit:
                return .normal
            default:
                return .flex
            }
        }
    }

}

#endif
