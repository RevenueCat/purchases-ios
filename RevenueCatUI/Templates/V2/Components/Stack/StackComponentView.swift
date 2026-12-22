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

// swiftlint:disable file_length

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct StackComponentView: View {

    @EnvironmentObject
    private var packageContext: PackageContext

    @EnvironmentObject
    private var introOfferEligibilityContext: IntroOfferEligibilityContext

    @EnvironmentObject
    private var paywallPromoOfferCache: PaywallPromoOfferCache

    @Environment(\.componentViewState)
    private var componentViewState

    @Environment(\.paywallGlassInteractive)
    private var paywallGlassInteractive

    @Environment(\.paywallGlassAvailable)
    private var paywallGlassAvailable

    @Environment(\.screenCondition)
    private var screenCondition

    @Environment(\.paywallWindowSize)
    private var paywallWindowSize

    @Environment(\.colorScheme)
    private var colorScheme

    @Environment(\.customPaywallVariables)
    private var customVariables

    @Environment(\.selectedPackageId)
    private var selectedPackageId

    @Environment(\.paywallStateValues)
    private var paywallStateValues

    @Environment(\.paywallStateDefaults)
    private var paywallStateDefaults

    @Environment(\.paywallRootStackIsZLayer)
    private var paywallRootStackIsZLayer

    @Environment(\.paywallAncestorScrollsVertically)
    private var paywallAncestorScrollsVertically

    @Environment(\.nativePaywallCloseCoordinator) private var nativeCoordinator
    @Environment(\.nativePaywallRegistrationOnly) private var registrationOnly
    @Environment(\.nativePaywallStackRegistrationHandled) private var registrationHandled
    @Environment(\.nativePaywallRegisteredLayoutButtons) private var registeredLayoutButtons
    @Environment(\.nativePaywallInvisibleLayoutButtons) private var registeredInvisibleButtons
    @State private var hiddenNativeButtons: Set<ObjectIdentifier> = []
    @State private var invisibleButtons: Set<ObjectIdentifier> = []

    private let viewModel: StackComponentViewModel
    private let isScrollableByDefault: Bool
    private let isStickyFooter: Bool
    private let isSplitFooter: Bool
    private let onDismiss: () -> Void
    /// Used when this stack needs more padding than defined in the component, e.g. to avoid being drawn in the safe
    /// area when displayed as a sticky footer.
    private let additionalPadding: EdgeInsets
    private let showActivityIndicatorOverContent: Bool
    private let isHeaderContainer: Bool
    @Environment(\.nativePaywallHeaderCollapsed) private var suppressNativeHeaderLayout

    init(
        viewModel: StackComponentViewModel,
        isScrollableByDefault: Bool = false,
        isStickyFooter: Bool = false,
        isSplitFooter: Bool = false,
        onDismiss: @escaping () -> Void,
        additionalPadding: EdgeInsets? = nil,
        showActivityIndicatorOverContent: Bool = false,
        isHeaderContainer: Bool = false
    ) {
        self.viewModel = viewModel
        self.isScrollableByDefault = isScrollableByDefault || isSplitFooter
        self.isStickyFooter = isStickyFooter || isSplitFooter
        self.isSplitFooter = isSplitFooter
        self.onDismiss = onDismiss
        self.additionalPadding = additionalPadding ?? EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
        self.showActivityIndicatorOverContent = showActivityIndicatorOverContent
        self.isHeaderContainer = isHeaderContainer
    }

    private var layoutButtonIdentifiers: Set<ObjectIdentifier> {
        self.viewModel.viewModels.reduce(into: Set<ObjectIdentifier>()) { identifiers, item in
            if case .button(let button) = item { identifiers.insert(ObjectIdentifier(button)) }
            if case .stack(let stack) = item, let nested = stack.nativeButtonContainerIdentifiers {
                identifiers.formUnion(nested)
            }
        }
    }

    private var hiddenLayoutButtons: Set<ObjectIdentifier> {
        self.registrationHandled ? self.registeredLayoutButtons : self.hiddenNativeButtons
    }

    private var invisibleLayoutButtons: Set<ObjectIdentifier> {
        self.registrationHandled ? self.registeredInvisibleButtons : self.invisibleButtons
    }

    private var nativeButtonRegistrations: AnyView {
        AnyView(ForEach(Array(self.viewModel.viewModels.enumerated()), id: \.offset) { _, item in
            switch item {
            case .button(let button):
                ButtonComponentView(viewModel: button, onDismiss: self.onDismiss)
                    .environment(\.nativePaywallRegistrationOnly, true)
            case .stack(let stack) where stack.nativeButtonContainerIdentifiers != nil:
                StackComponentView(viewModel: stack, onDismiss: self.onDismiss)
                    .environment(\.nativePaywallRegistrationOnly, true)
            default: EmptyView()
            }
        })
    }

    var body: some View {
        let isEligibleForIntroOffer = self.introOfferEligibilityContext.isEligible(
            package: self.packageContext.package
        )
        let isEligibleForPromoOffer = self.paywallPromoOfferCache.isMostLikelyEligible(
            for: self.packageContext.package
        )
        viewModel.styles(
            state: self.componentViewState,
            condition: self.screenCondition,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: isEligibleForPromoOffer,
            selectedPackageId: self.selectedPackageId,
            customVariables: self.customVariables,
            stateValues: self.paywallStateValues,
            stateDefaults: self.paywallStateDefaults,
            windowSize: self.paywallWindowSize,
            isSplitFooter: self.isSplitFooter,
            colorScheme: colorScheme,
            isGlassAvailable: self.paywallGlassAvailable
        ) { style in
            if style.visible {
                if self.registrationOnly {
                    self.nativeButtonRegistrations
                } else {
                    self.make(style: style)
                        .redactedWhileOfferEligibilityLoads(
                            self.viewModel,
                            isEligibleForIntroOffer: isEligibleForIntroOffer,
                            isEligibleForPromoOffer: isEligibleForPromoOffer
                        ) { intro, promo in
                            self.viewModel.visible(
                                state: self.componentViewState,
                                condition: self.screenCondition,
                                isEligibleForIntroOffer: intro,
                                isEligibleForPromoOffer: promo,
                                conditionContext: self.viewModel.uiConfigProvider.conditionContext(
                                    selectedPackageId: self.selectedPackageId,
                                    customVariables: self.customVariables,
                                    stateValues: self.paywallStateValues,
                                    stateDefaults: self.paywallStateDefaults,
                                    windowSize: self.paywallWindowSize
                                )
                            )
                        }
                }
            } else if self.registrationOnly, let identifiers = self.viewModel.nativeButtonContainerIdentifiers {
                Color.clear.frame(width: 0, height: 0)
                    .preference(key: NativePaywallInvisibleButtonsKey.self, value: identifiers)
            }
        }
    }

    // swiftlint:disable:next function_body_length
    private func make(style: StackComponentStyle) -> some View {
        let layoutSize: PaywallComponent.Size = self.suppressNativeHeaderLayout
            ? .init(width: .fixed(0), height: .fit(nil)) : style.size
        return StackComponentLayout(
            viewModel: self.viewModel,
            style: style,
            layoutSize: layoutSize,
            suppressNativeHeaderLayout: self.suppressNativeHeaderLayout,
            onDismiss: self.onDismiss
        )
        .environment(
            \.nativePaywallHiddenLayoutButtons, self.hiddenLayoutButtons.intersection(self.layoutButtonIdentifiers)
        )
        .environment(\.nativePaywallRegisteredLayoutButtons, self.hiddenLayoutButtons)
        .environment(\.nativePaywallInvisibleLayoutButtons, self.invisibleLayoutButtons)
        .hidden(if: self.showActivityIndicatorOverContent)
        .padding(self.suppressNativeHeaderLayout ? EdgeInsets() : style.padding.extend(by: style.border?.width ?? 0))
        .padding(additionalPadding)
        .applyIf(self.showActivityIndicatorOverContent, apply: { view in
            view.progressOverlay(for: style.backgroundStyle)
        })
        // Preserve legacy root hints unless this stack explicitly stops scrolling.
        .environment(\.paywallRootStackIsZLayer, self.paywallRootStackIsZLayer && style.scrollable != false)
        .scrollableIfEnabled(
            style.dimension,
            size: layoutSize,
            axis: style.scrollAxis,
            enabled: style.scrollable ?? self.isScrollableByDefault,
            zLayerShouldScroll: PaywallZLayerScrollPolicy.shouldApplyScroll(
                stackScrollPreference: style.scrollable,
                paywallRootStackIsZLayer: self.paywallRootStackIsZLayer || self.isScrollableByDefault,
                ancestorScrollsVertically: self.paywallAncestorScrollsVertically
            )
        )
        .modifier(StackDecorationModifier(
            style: style,
            uiConfigProvider: self.viewModel.uiConfigProvider,
            isStickyFooter: self.isStickyFooter,
            glassInteractive: self.paywallGlassInteractive,
            onDismiss: self.onDismiss
        ))
        .padding(self.suppressNativeHeaderLayout ? EdgeInsets() : style.margin)
        .environment(\.paywallGlassInteractive, false)
        .environment(\.nativePaywallLayoutButtons, self.layoutButtonIdentifiers)
        .background {
            if self.nativeCoordinator != nil && !self.registrationHandled {
                // Keep registration mounted even when a purely structural wrapper leaves the layout.
                self.nativeButtonRegistrations
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .onPreferenceChange(NativePaywallHiddenButtonsKey.self) { self.hiddenNativeButtons = $0 }
        .onPreferenceChange(NativePaywallInvisibleButtonsKey.self) { self.invisibleButtons = $0 }
        .transformPreference(NativePaywallHeaderContentKey.self) { content in
            // Header chrome belongs to its controls; descendant decoration is independent content.
            let hasDecoration = style.backgroundStyle != nil || style.border != nil || style.shadow != nil
                || style.glass != nil
            content.hasVisibleDecoration = content.hasVisibleDecoration || style.badge != nil
                || (!self.isHeaderContainer && hasDecoration)
        }
    }

}

private struct NativePaywallStackRegistrationHandledKey: EnvironmentKey {
    static let defaultValue = false
}

private struct NativePaywallRegisteredLayoutButtonsKey: EnvironmentKey {
    static let defaultValue: Set<ObjectIdentifier> = []
}

extension EnvironmentValues {
    var nativePaywallStackRegistrationHandled: Bool {
        get { self[NativePaywallStackRegistrationHandledKey.self] }
        set { self[NativePaywallStackRegistrationHandledKey.self] = newValue }
    }

    var nativePaywallRegisteredLayoutButtons: Set<ObjectIdentifier> {
        get { self[NativePaywallRegisteredLayoutButtonsKey.self] }
        set { self[NativePaywallRegisteredLayoutButtonsKey.self] = newValue }
    }
}

private extension PaywallComponent.SizeConstraint {

    var isFixed: Bool {
        if case .fixed = self {
            return true
        }
        return false
    }

}

private extension Axis {

    var scrollViewAxis: Axis.Set {
        switch self {
        case .horizontal: return .horizontal
        case .vertical: return .vertical
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct StackDecorationModifier: ViewModifier {

    let style: StackComponentStyle
    let uiConfigProvider: UIConfigProvider
    let isStickyFooter: Bool
    let glassInteractive: Bool
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        if self.isStickyFooter && self.style.glass == nil {
            content.applyStickyFooterDecoration(
                style: self.style,
                uiConfigProvider: self.uiConfigProvider,
                onDismiss: self.onDismiss
            )
        } else {
            // Order matters: clip to the shape, then glass outside the clip so the clip can't cut the press effect,
            // then the badge on top of the glass.
            content.shape(border: nil,
                          shape: self.style.shape,
                          background: self.style.backgroundStyle,
                          uiConfigProvider: self.uiConfigProvider)
                .paywallGlass(self.style.glass, shape: self.style.shape ?? .pill, interactive: self.glassInteractive)
                .apply(badge: self.style.badge,
                       border: self.style.border,
                       shadow: self.style.shadow,
                       shape: self.style.glass == nil ? self.style.shape : nil,
                       onDismiss: self.onDismiss)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
fileprivate extension View {

    @ViewBuilder
    func scrollableIfEnabled(
        _ dimension: PaywallComponent.Dimension,
        size: PaywallComponent.Size,
        axis: Axis?,
        enabled: Bool,
        zLayerShouldScroll: Bool
    ) -> some View {
        switch dimension {
        case .horizontal(let verticalAlignment, let distribution):
            if enabled, let axis {
                self.scrollableIfNecessaryWhenAvailable(
                    axis,
                    size: axis == .vertical ? size.height : size.width,
                    alignment: Alignment(
                        horizontal: distribution.horizontalFrameAlignment.horizontal,
                        vertical: verticalAlignment.frameAlignment.vertical
                    )
                )
                .preservingFixedSize(along: axis, size: size)
            } else {
                self
            }
        case .vertical(let horizontalAlignment, let distribution):
            if enabled, let axis {
                self.scrollableIfNecessaryWhenAvailable(
                    axis,
                    size: axis == .horizontal ? size.width : size.height,
                    alignment: Alignment(
                        horizontal: horizontalAlignment.frameAlignment.horizontal,
                        vertical: distribution.verticalFrameAlignment.vertical
                    )
                )
                .preservingFixedSize(along: axis, size: size)
            } else {
                self
            }
        case .zlayer(let alignment):
            if zLayerShouldScroll, let axis {
                self.scrollableIfNecessaryWhenAvailable(
                    axis,
                    size: .fill,
                    alignment: alignment.stackAlignment
                )
                .preservingFixedSize(along: axis, size: size)
            } else {
                self
            }
        }
    }

    /// A `ScrollView` takes all the space proposed along its axis, which would override a fixed size.
    /// Hug the content instead so the stack keeps its fixed dimension.
    @ViewBuilder
    private func preservingFixedSize(along axis: Axis, size: PaywallComponent.Size) -> some View {
        switch axis {
        case .horizontal where size.width.isFixed:
            self.fixedSize(horizontal: true, vertical: false)
        case .vertical where size.height.isFixed:
            self.fixedSize(horizontal: false, vertical: true)
        default:
            self
        }
    }

    @ViewBuilder
    func applyStickyFooterDecoration(
        style: StackComponentStyle,
        uiConfigProvider: UIConfigProvider,
        onDismiss: @escaping () -> Void
    ) -> some View {
        let background = style.backgroundStyle
        let badge = style.badge
        let border = style.border
        let shadow = style.shadow
        let shape = style.shape
        let clipInset = border?.width ?? 0
        let outerBadge = Self.shouldApplyStickyFooterBadgeOutsideDecoration(badge)
        let usesShapeBasedShadow = Self.usesShapeBasedShadow

        // Apply the content clip before `.background` so only the background's clipShape expands into safe areas.
        let decorated = self
            .applyStickyFooterContentClip(
                badge: outerBadge ? nil : badge,
                clipInset: clipInset,
                shape: shape,
                uiConfigProvider: uiConfigProvider,
                onDismiss: onDismiss
            )
            .background {
                if background != nil || (usesShapeBasedShadow && shadow != nil) {
                    Color.clear
                        .shape(
                            border: nil,
                            shape: shape,
                            background: background,
                            clipInset: clipInset,
                            uiConfigProvider: uiConfigProvider
                        )
                        .applyIf(usesShapeBasedShadow) { view in
                            view.shadow(shadow: shadow, shape: shape?.toInsettableShape())
                        }
                        .ignoresSafeArea()
                }
            }
            .overlay {
                if let border {
                    Color.clear
                        .shape(
                            border: border,
                            shape: shape,
                            background: nil,
                            uiConfigProvider: uiConfigProvider
                        )
                        .allowsHitTesting(false)
                        .ignoresSafeArea()
                }
            }
            .applyIf(!usesShapeBasedShadow) { view in
                // macOS 12–13 fall back to alpha-based `.shadow()`, which requires the rendered footer content.
                view.shadow(shadow: shadow, shape: shape?.toInsettableShape())
            }

        if outerBadge {
            decorated.stackBadge(badge, onDismiss: onDismiss)
        } else {
            decorated
        }
    }

    private static var usesShapeBasedShadow: Bool {
        if #available(macOS 14.0, *) {
            return true
        } else {
            return false
        }
    }

    private static func shouldApplyStickyFooterBadgeOutsideDecoration(_ badge: BadgeModifier.BadgeInfo?) -> Bool {
        switch badge?.style {
        case .overlaid:
            return true
        case .edgeToEdge:
            return badge?.alignment == .top || badge?.alignment == .bottom
        default:
            return false
        }
    }

    @ViewBuilder
    private func applyStickyFooterContentClip(
        badge: BadgeModifier.BadgeInfo?,
        clipInset: CGFloat,
        shape: ShapeModifier.Shape?,
        uiConfigProvider: UIConfigProvider,
        onDismiss: @escaping () -> Void
    ) -> some View {
        switch badge?.style {
        case .nested:
            self.shape(border: nil, shape: shape, uiConfigProvider: uiConfigProvider)
                .stackBadge(badge, onDismiss: onDismiss)
        default:
            self.shape(border: nil, shape: shape, clipInset: clipInset, uiConfigProvider: uiConfigProvider)
                .stackBadge(badge, onDismiss: onDismiss)
        }
    }

    @ViewBuilder
    func apply(badge: BadgeModifier.BadgeInfo?,
               border: ShapeModifier.BorderInfo?,
               shadow: ShadowModifier.ShadowInfo?,
               shape: ShapeModifier.Shape?,
               onDismiss: @escaping () -> Void) -> some View {
        switch badge?.style {
        case .edgeToEdge:
            switch badge?.alignment {
            case .top, .bottom:
                // Some badge types require us to clip so they do not extend outside the bounds of the stack,
                // this requires the badge be added before the shadow so the shadow is not clipped.
                // However for edge-to-edge top/bottom badges, the shadow should be applied first so the badge
                // appears behind the shadow.
                self.shape(border: border, shape: shape)
                    .shadow(shadow: shadow, shape: shape?.toInsettableShape())
                    .stackBadge(badge, onDismiss: onDismiss)
            default:
                self.shape(border: border, shape: shape)
                    .stackBadge(badge, onDismiss: onDismiss)
                    .shadow(shadow: shadow, shape: shape?.toInsettableShape())
            }
        case .nested:
            // For nested badges, we want the border to be applied last so it appears over the badge.
            self.stackBadge(badge, onDismiss: onDismiss)
                .shape(border: border, shape: shape)
                .shadow(shadow: shadow, shape: shape?.toInsettableShape())
        default:
            self.shape(border: border, shape: shape)
                .stackBadge(badge, onDismiss: onDismiss)
                .shadow(shadow: shadow, shape: shape?.toInsettableShape())
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct StackComponentLayout: View {

    @Environment(\.paywallHeroLayout)
    private var heroLayout

    @Environment(\.paywallHeroMediaIdentifier)
    private var heroMediaIdentifier

    let viewModel: StackComponentViewModel
    let style: StackComponentStyle
    let layoutSize: PaywallComponent.Size
    let suppressNativeHeaderLayout: Bool
    let onDismiss: () -> Void

    private var safeAreaExemptChildIndex: Int? {
        if let heroLayout = self.heroLayout {
            return heroLayout.exemptChildIndicesByStack[ObjectIdentifier(self.viewModel)]
        }
        return self.viewModel.firstChildLeadsToHero(self.heroMediaIdentifier) ? 0 : nil
    }

    var body: some View {
        switch self.style.dimension {
        case .vertical(let horizontalAlignment, let distribution):
            VerticalStack(
                style: self.style,
                horizontalAlignment: horizontalAlignment,
                distribution: distribution,
                viewModels: self.viewModel.viewModels,
                onDismiss: self.onDismiss
            )
            .fixedSize(horizontal: self.suppressNativeHeaderLayout, vertical: self.suppressNativeHeaderLayout)
            .size(self.layoutSize,
                  horizontalAlignment: horizontalAlignment.frameAlignment,
                  verticalAlignment: distribution.verticalFrameAlignment)
        case .horizontal(let verticalAlignment, let distribution):
            HorizontalStack(
                style: self.style,
                verticalAlignment: verticalAlignment,
                distribution: distribution,
                viewModels: self.viewModel.viewModels,
                onDismiss: self.onDismiss
            )
            .fixedSize(horizontal: self.suppressNativeHeaderLayout, vertical: self.suppressNativeHeaderLayout)
            .size(self.layoutSize,
                  horizontalAlignment: distribution.horizontalFrameAlignment,
                  verticalAlignment: verticalAlignment.frameAlignment)
        case .zlayer(let alignment):
            ZStack(alignment: alignment.stackAlignment) {
                ComponentsView(
                    componentViewModels: self.viewModel.viewModels,
                    onDismiss: self.onDismiss,
                    safeAreaExemptChildIndex: self.safeAreaExemptChildIndex
                )
            }
            .fixedSize(horizontal: self.suppressNativeHeaderLayout, vertical: self.suppressNativeHeaderLayout)
            .size(self.layoutSize,
                  horizontalAlignment: alignment.stackAlignment,
                  verticalAlignment: alignment.stackAlignment)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct VerticalStack: View {

    let style: StackComponentStyle
    let horizontalAlignment: PaywallComponent.HorizontalAlignment
    let distribution: PaywallComponent.FlexDistribution

    let viewModels: [PaywallComponentViewModel]
    let onDismiss: () -> Void

    var body: some View {
        // This is NOT a final implementation of this
        // There are some horizontal sizing issues with using LazyVStack
        // There are so performance issues with VStack with lots of children

        switch style.vstackStrategy {
        case .normal:
            // VStack when not many things
            VStack(
                // This alignment positions inner items horizontally relative to each other
                alignment: horizontalAlignment.stackAlignment,
                spacing: style.spacing
            ) {
                ComponentsView(
                    componentViewModels: self.viewModels,
                    onDismiss: self.onDismiss
                )
            }
        case .flex:
            FlexVStack(
                alignment: horizontalAlignment.stackAlignment,
                spacing: style.spacing,
                justifyContent: distribution.justifyContent,
                componentViewModels: self.viewModels,
                onDismiss: self.onDismiss
            )
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct HorizontalStack: View {

    let style: StackComponentStyle
    let verticalAlignment: PaywallComponent.VerticalAlignment
    let distribution: PaywallComponent.FlexDistribution

    let viewModels: [PaywallComponentViewModel]
    let onDismiss: () -> Void

    var body: some View {
        switch style.hstackStrategy {
        case .normal:
            HStack(
                // This alignment positions inner items vertically relative to each other
                alignment: verticalAlignment.stackAlignment,
                spacing: style.spacing
            ) {
                ComponentsView(
                    componentViewModels: self.viewModels,
                    onDismiss: self.onDismiss
                )
            }
        case .flex:
            FlexHStack(
                alignment: verticalAlignment.stackAlignment,
                spacing: style.spacing,
                justifyContent: distribution.justifyContent,
                componentViewModels: self.viewModels,
                onDismiss: self.onDismiss
            )
        }
    }

}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
// swiftlint:disable:next type_body_length
struct StackComponentView_Previews: PreviewProvider {
    static var previews: some View {
        // Default - Fill
        StackComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    components: [
                        .text(.init(
                            text: "text_1",
                            color: .init(light: .hex("#000000"))))
                    ],
                    size: .init(
                        width: .fill,
                        height: .fit(nil)
                    ),
                    backgroundColor: .init(light: .hex("#ff0000"))
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "text_1": .string("Hey")
                    ]
                ),
                colorScheme: .light
            ),
            onDismiss: {}
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Default - Fill")

        // Default - Fit
        StackComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    components: [
                        .text(.init(
                            text: "text_1",
                            color: .init(light: .hex("#000000"))))
                    ],
                    size: .init(
                        width: .fit(nil),
                        height: .fit(nil)
                    ),
                    backgroundColor: .init(light: .hex("#ff0000"))
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "text_1": .string("Hey")
                    ]
                ),
                colorScheme: .light
            ),
            onDismiss: {}
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Default - Fit")

        // Default - Fill Fit Fixed Fill
        HStack(spacing: 0) {
            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .text(.init(
                                text: "text_1",
                                color: .init(light: .hex("#000000"))))
                        ],
                        size: .init(
                            width: .fill,
                            height: .fit(nil)
                        ),
                        backgroundColor: .init(light: .hex("#ff0000"))
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )

            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .text(.init(
                                text: "text_1",
                                color: .init(light: .hex("#000000"))))
                        ],
                        size: .init(
                            width: .fit(nil),
                            height: .fit(nil)
                        ),
                        backgroundColor: .init(light: .hex("#0000ff"))
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )

            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .text(.init(
                                text: "text_1",
                                color: .init(light: .hex("#000000"))))
                        ],
                        size: .init(
                            width: .fixed(100),
                            height: .fit(nil)
                        ),
                        backgroundColor: .init(light: .hex("#00ff00"))
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )

            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .text(.init(
                                text: "text_1",
                                color: .init(light: .hex("#000000"))))
                        ],
                        size: .init(
                            width: .fill,
                            height: .fit(nil)
                        ),
                        backgroundColor: .init(light: .hex("#ff0000"))
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )
        }
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Default - Fill Fit Fixed Fill")

        // Scrollable - HStack
        HStack(spacing: 0) {
            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .stack(.init(
                                components: [],
                                size: .init(width: .fixed(300), height: .fixed(50)),
                                backgroundColor: .init(light: .hex("#ff0000"))
                            )),
                            .stack(.init(
                                components: [],
                                size: .init(width: .fixed(300), height: .fixed(50)),
                                backgroundColor: .init(light: .hex("#00ff00"))
                            )),
                            .stack(.init(
                                components: [],
                                size: .init(width: .fixed(300), height: .fixed(50)),
                                backgroundColor: .init(light: .hex("#0000ff"))
                            )),
                            .stack(.init(
                                components: [],
                                size: .init(width: .fixed(300), height: .fixed(50)),
                                backgroundColor: .init(light: .hex("#000000"))
                            ))
                        ],
                        dimension: .horizontal(.center, .start),
                        size: .init(
                            width: .fixed(400),
                            height: .fit(nil)
                        ),
                        spacing: 10,
                        backgroundColor: .init(light: .hex("#ffcc00")),
                        padding: .init(top: 80, bottom: 80, leading: 20, trailing: 20),
                        margin: .init(top: 80, bottom: 80, leading: 20, trailing: 20),
                        shape: .rectangle(.init(topLeading: 20,
                                                topTrailing: 20,
                                                bottomLeading: 20,
                                                bottomTrailing: 20)),
                        border: .init(color: .init(light: .hex("#0000ff")), width: 6),
                        overflow: .scroll
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )
        }
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Scrollable - HStack")

        // Progress
        let colorOptions: [(String, String, PaywallComponent.ColorInfo)] = [
            ("Solid color - white tint", "#ffffff", .hex("#ff0000")),
            ("Solid color - black tint", "#000000", .hex("#f784ff")),
            ("Gradient - white tint", "#ffffff", .linear(0, [
                .init(color: "#1a2494", percent: 0),
                .init(color: "#380303", percent: 80)
            ])),
            ("Gradient - black tint", "#000000", .linear(0, [
                .init(color: "#d6ea92", percent: 0),
                .init(color: "#6cacef", percent: 80)
            ]))
        ]
        ForEach(colorOptions, id: \.self.0) { colorPair in
            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    component: .init(
                        components: [
                            .text(.init(
                                text: "text_1",
                                color: .init(light: .hex(colorPair.1))))
                        ],
                        size: .init(
                            width: .fill,
                            height: .fixed(100)
                        ),
                        backgroundColor: .init(light: colorPair.2)
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "text_1": .string("Hey")
                        ]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {},
                showActivityIndicatorOverContent: true
            )
            .previewRequiredPaywallsV2Properties()
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Progress - \(colorPair.0)")
        }

        // Fits don't expand
        StackComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    components: [
                        .stack(PaywallComponent.StackComponent(
                            components: [
                                .text(PaywallComponent.TextComponent(
                                    text: "text_1",
                                    color: .init(light: .hex("#000000")),
                                    backgroundColor: .init(light: .hex("#ffcc00")),
                                    size: .init(width: .fit(nil), height: .fit(nil)),
                                    margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                                )),
                                .stack(PaywallComponent.StackComponent(
                                    components: [
                                        .text(.init(
                                            text: "text_1",
                                            color: .init(light: .hex("#000000")),
                                            backgroundColor: .init(light: .hex("#ffcc00")),
                                            size: .init(width: .fit(nil), height: .fit(nil)),
                                            margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                                        ))
                                    ],
                                    dimension: .vertical(.center, .center),
                                    size: .init(width: .fit(nil), height: .fit(nil)),
                                    backgroundColor: .init(light: .hex("#dedede")),
                                    margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                                )),
                                .stack(PaywallComponent.StackComponent(
                                    components: [
                                        .text(.init(
                                            text: "text_1",
                                            color: .init(light: .hex("#000000")),
                                            backgroundColor: .init(light: .hex("#ffcc00")),
                                            size: .init(width: .fit(nil), height: .fit(nil)),
                                            margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                                        ))
                                    ],
                                    dimension: .horizontal(.center, .center),
                                    size: .init(width: .fit(nil), height: .fit(nil)),
                                    backgroundColor: .init(light: .hex("#dedede")),
                                    margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                                ))
                            ],
                            dimension: .vertical(.center, .center),
                            size: .init(width: .fit(nil), height: .fit(nil)),
                            backgroundColor: .init(light: .hex("#0000ff")),
                            margin: .init(top: 10, bottom: 10, leading: 10, trailing: 10)
                        ))
                    ],
                    dimension: .vertical(.center, .center),
                    size: .init(
                        width: .fill,
                        height: .fill
                    ),
                    backgroundColor: .init(light: .hex("#ff0000"))
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "text_1": .string("Hey")
                    ]
                ),
                colorScheme: .light
            ),
            onDismiss: {}
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.fixed(width: 400, height: 400))
        .previewDisplayName("Fits don't expand")
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
// swiftlint:disable:next type_body_length
struct StackComponentViewHorizontal_Previews: PreviewProvider {
    static var previews: some View {
        stackAlignmentAndDistributionPreviews(dimensions: [
            .horizontal(.top, .start),
            .horizontal(.center, .center),
            .horizontal(.bottom, .end),
            .horizontal(.top, .spaceAround),
            .horizontal(.center, .spaceBetween),
            .horizontal(.bottom, .spaceEvenly)
        ])
    }
}

/// A fixed 22x22 pill stack must stay a circle even with `overflow: scroll`. Before the fix the
/// ScrollView wrapper took the row height and the ring rendered as a vertical capsule.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct StackComponentViewFixedPillOverflow_Previews: PreviewProvider {

    static let green = "#7CB518"

    static func radioRing(overflow: PaywallComponent.StackComponent.Overflow?) -> PaywallComponent {
        .stack(.init(
            components: [
                .stack(.init(
                    components: [],
                    size: .init(width: .fixed(10), height: .fixed(10)),
                    backgroundColor: .init(light: .hex(green)),
                    shape: .pill
                ))
            ],
            dimension: .vertical(.center, .center),
            size: .init(width: .fixed(22), height: .fixed(22)),
            shape: .pill,
            border: .init(color: .init(light: .hex(green)), width: 2),
            overflow: overflow
        ))
    }

    static func packageRow(text: String, overflow: PaywallComponent.StackComponent.Overflow?) -> some View {
        StackComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    components: [
                        radioRing(overflow: overflow),
                        .text(.init(text: "label",
                                    color: .init(light: .hex("#000000")),
                                    horizontalAlignment: .leading))
                    ],
                    dimension: .horizontal(.center, .start),
                    size: .init(width: .fill, height: .fit(nil)),
                    spacing: 12,
                    padding: .init(top: 16, bottom: 16, leading: 16, trailing: 16),
                    shape: .rectangle(.init(topLeading: 12, topTrailing: 12, bottomLeading: 12, bottomTrailing: 12)),
                    border: .init(color: .init(light: .hex("#C7C7CC")), width: 1)
                ),
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: ["label": .string(text)]
                ),
                colorScheme: .light
            ),
            onDismiss: {}
        )
    }

    static var previews: some View {
        VStack(spacing: 16) {
            packageRow(text: "Overflow: default\nRing stays a 22x22 circle", overflow: nil)
            packageRow(text: "Overflow: scroll\nRing must stay a 22x22 circle too", overflow: .scroll)
        }
        .padding()
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Fixed pill + overflow scroll")
    }

}

#if os(iOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct StackComponentViewGlass_Previews: PreviewProvider {

    static var previews: some View {
        Group {
            stylesGrid
                .emergeRenderingMode(.window)
                .environment(\.colorScheme, .light)
                .previewDisplayName("Glass - Light")

            stylesGrid
                .emergeRenderingMode(.window)
                .environment(\.colorScheme, .dark)
                .previewDisplayName("Glass - Dark")

            stylesGrid
                .environment(\.paywallGlassAvailable, false)
                .environment(\.colorScheme, .light)
                .previewDisplayName("Glass fallback - Light")

            stylesGrid
                .environment(\.paywallGlassAvailable, false)
                .environment(\.colorScheme, .dark)
                .previewDisplayName("Glass fallback - Dark")

            stack(.init(style: .regular), text: "Regular", badge: edgeToEdgeBadge)
                .padding(24)
                .frame(width: 200, height: 180)
                .environment(\.paywallGlassAvailable, false)
                .previewRequiredPaywallsV2Properties()
                .previewLayout(.sizeThatFits)
                .previewDisplayName("Glass fallback - Edge to edge badge")
        }
    }

    private static var stylesGrid: some View {
        let tint = PaywallComponent.ColorScheme(light: .hex("#FF000066"), dark: .hex("#0000FF66"))
        let row = HStack(spacing: 16) {
            stack(.init(style: .regular), text: "Regular")
            stack(.init(style: .clear, tint: tint), text: "Clear")
        }
        return VStack(spacing: 0) {
            row
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .background(stripes)
            row
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .background(Color(red: 0.2, green: 0.6, blue: 0.4))
        }
        .frame(width: 360)
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
    }

    private static var stripes: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach([Color.red, .orange, .yellow, .green, .blue, .purple], id: \.self) { color in
                    color
                }
            }
            HStack(spacing: 20) {
                ForEach(0..<8) { index in
                    Circle()
                        .fill(Color.white)
                        .frame(width: 24, height: 24)
                        .offset(y: CGFloat(index % 3 - 1) * 36)
                }
            }
        }
    }

    private static let edgeToEdgeBadge = PaywallComponent.Badge(
        style: .edgeToEdge,
        alignment: .top,
        stack: .init(
            components: [.text(.init(text: "badge", color: .init(light: .hex("#000000"))))],
            backgroundColor: .init(light: .hex("#FFB800")),
            padding: .init(top: 4, bottom: 4, leading: 8, trailing: 8)
        )
    )

    private static func stack(
        _ glass: PaywallComponent.GlassEffect,
        text: String,
        badge: PaywallComponent.Badge? = nil
    ) -> some View {
        StackComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                component: .init(
                    components: [
                        .text(.init(text: "text", color: .init(light: .hex("#000000"), dark: .hex("#FFFFFF"))))
                    ],
                    size: .init(width: .fixed(140), height: .fixed(90)),
                    backgroundColor: .init(light: .hex("#FFFFFF"), dark: .hex("#222222")),
                    padding: .init(top: 8, bottom: 8, leading: 8, trailing: 8),
                    shape: .rectangle(.init(topLeading: 16, topTrailing: 16, bottomLeading: 16, bottomTrailing: 16)),
                    border: .init(color: .init(light: .hex("#0074F3")), width: 2),
                    shadow: .init(color: .init(light: .hex("#00000080")), radius: 4, x: 0, y: 4),
                    badge: badge,
                    glassEffect: glass
                ),
                localizationProvider: .init(
                    locale: Locale(identifier: "en_US"),
                    localizedStrings: ["text": .string(text), "badge": .string("Best value")]
                ),
                colorScheme: .light
            ),
            onDismiss: {}
        )
    }

}

#endif

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
// swiftlint:disable:next type_body_length
struct StackComponentViewVertical_Previews: PreviewProvider {
    static var previews: some View {
        stackAlignmentAndDistributionPreviews(dimensions: [
            .vertical(.leading, .start),
            .vertical(.center, .center),
            .vertical(.trailing, .end),
            .vertical(.leading, .spaceAround),
            .vertical(.center, .spaceBetween),
            .vertical(.trailing, .spaceEvenly)
        ])
    }
}
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
@ViewBuilder
func stackAlignmentAndDistributionPreviews(dimensions: [PaywallComponent.Dimension]) -> some View {
    ForEach(dimensions, id: \.self) { dimension in
        let overflows: [PaywallComponent.StackComponent.Overflow] = [.default, .scroll]

        ForEach(overflows, id: \.self) { overflow in
            StackComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! StackComponentViewModel(
                    component: PaywallComponent.StackComponent(
                        components: innerStacks(dimension: dimension),
                        dimension: dimension,
                        size: .init(width: .fill, height: .fixed(150)),
                        spacing: 10,
                        backgroundColor: .init(light: .hex("#ff0000")),
                        padding: .init(top: 10, bottom: 10, leading: 10, trailing: 10),
                        overflow: overflow
                    ),
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [:]
                    ),
                    colorScheme: .light
                ),
                onDismiss: {}
            )
            .previewRequiredPaywallsV2Properties()
            .previewLayout(.sizeThatFits)
            .previewDisplayName(displayName(dimension: dimension,
                                            overflow: overflow))
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
func displayName(dimension: PaywallComponent.Dimension, overflow: PaywallComponent.StackComponent.Overflow) -> String {
    switch dimension {
    case .vertical(let horizontalAlignment, let flexDistribution):
        // swiftlint:disable:next line_length
        return "Vertical (\(horizontalAlignment.rawValue), \(flexDistribution.rawValue)) - Overflow (\(overflow.rawValue))"
    case .horizontal(let verticalAlignment, let flexDistribution):
        // swiftlint:disable:next line_length
        return "Horizontal (\(verticalAlignment.rawValue), \(flexDistribution.rawValue)) - Overflow (\(overflow.rawValue))"
    case .zlayer:
        return ""
    @unknown default:
        return ""
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
func innerStacks(dimension: PaywallComponent.Dimension) -> [PaywallComponent] {
    var sizes: [PaywallComponent.Size]
    switch dimension {
    case .vertical:
        sizes = [
            .init(width: .fixed(100), height: .fixed(20)),
            .init(width: .fixed(50), height: .fixed(20)),
            .init(width: .fixed(70), height: .fixed(20))
        ]
    case .horizontal:
        sizes = [
            .init(width: .fixed(20), height: .fixed(100)),
            .init(width: .fixed(20), height: .fixed(50)),
            .init(width: .fixed(20), height: .fixed(70))
        ]
    case .zlayer:
        sizes = []
    @unknown default:
        sizes = []
    }
    return sizes.map { size in
        .stack(.init(components: [], size: size, backgroundColor: .init(light: .hex("#ffcc00"))))
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension StackComponentViewModel {

    convenience init(
        component: PaywallComponent.StackComponent,
        localizationProvider: LocalizationProvider,
        colorScheme: ColorScheme
    ) throws {
        let validator = PackageValidator()
        let factory = ViewModelFactory()
        let offering = Offering(identifier: "",
                                serverDescription: "",
                                availablePackages: [],
                                webCheckoutUrl: nil)
        let uiConfigProvider = UIConfigProvider(uiConfig: PreviewUIConfig.make())

        let viewModels = try component.components.map { component in
            try factory.toViewModel(
                component: component,
                packageValidator: validator,
                offering: offering,
                localizationProvider: localizationProvider,
                uiConfigProvider: uiConfigProvider,
                colorScheme: colorScheme
            )
        }

        let badgeViewModels = try component.badge?.stack.components.map { component in
            try factory.toViewModel(
                component: component,
                packageValidator: validator,
                offering: offering,
                localizationProvider: localizationProvider,
                uiConfigProvider: uiConfigProvider,
                colorScheme: colorScheme
            )
        }

        var badgeViewModelPairs: [BadgeContents] = []
        if let badge = component.badge, let badgeViewModels {
            badgeViewModelPairs.append(BadgeContents(badge: badge, viewModels: badgeViewModels))
        }

        self.init(
            component: component,
            viewModels: viewModels,
            badgeViewModels: badgeViewModelPairs,
            uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
        )
    }

}

#endif

#endif
