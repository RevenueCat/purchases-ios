//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  RootView.swift
//
//  Created by Jay Shortway on 24/10/2024.

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RootView: View {

    @Environment(\.safeAreaInsets)
    private var safeAreaInsets

    @Environment(\.paywallHeroLayout)
    private var heroLayout

    @Environment(\.userInterfaceIdiom)
    private var userInterfaceIdiom

    @Environment(\.workflowRenderingContext)
    private var workflowRenderingContext

    private let viewModel: RootViewModel
    private let onDismiss: () -> Void
    private let defaultPackage: Package?
    private let hasNonSheetPackages: Bool

    @State private var overlaidHeaderHeight: CGFloat = 0
    @State private var nativeHeaderCollapsed = false
    @State private var visibleBodyHero = false
    @State private var overlaidFooterHeight: CGFloat = 0

    internal init(
        viewModel: RootViewModel,
        onDismiss: @escaping () -> Void,
        defaultPackage: Package?,
        hasNonSheetPackages: Bool = true
    ) {
        self.viewModel = viewModel
        self.onDismiss = onDismiss
        self.defaultPackage = defaultPackage
        self.hasNonSheetPackages = hasNonSheetPackages
    }

    // enforce filling the height of the screen to ensure headers and footers
    // appear where they should for all stack dimensions
    private var fillVerticalBounds: some View {
        Color.clear.frame(width: 1)
    }

    private var paywallRootStackIsZLayer: Bool {
        if case .zlayer = self.viewModel.stackViewModel.component.dimension {
            return true
        }
        return false
    }

    private var restoresBodyTopInset: Bool {
        self.nativeHeaderCollapsed && self.viewModel.shouldOverlayHeader
            && !(self.viewModel.firstItemIsFullWidthMedia && self.visibleBodyHero)
    }

    private var backgroundSafeAreaEdges: Edge.Set {
        let hasInsetHeader = self.viewModel.headerViewModel != nil && !self.viewModel.shouldOverlayHeader
        return hasInsetHeader ? [.horizontal, .bottom] : .all
    }

    /// A sheet or window reports no bottom safe area, so the footer needs a minimum of its own.
    static func stickyFooterBottomPadding(safeAreaBottom: CGFloat, idiom: UserInterfaceIdiom) -> CGFloat {
        switch idiom {
        case .pad, .mac, .vision:
            return max(safeAreaBottom, Constants.minimumFooterBottomPadding)
        case .phone, .watch, .unknown:
            // Always full screen.
            return safeAreaBottom
        }
    }

    var body: some View {
        self.content
        .environment(\.paywallRootStackIsZLayer, self.paywallRootStackIsZLayer)
        .onPreferenceChange(NativePaywallCollapsedHeaderKey.self) { self.nativeHeaderCollapsed = $0 }
        .modifier(RootPackageSelectionSheetModifier(
            defaultPackage: self.defaultPackage,
            hasNonSheetPackages: self.hasNonSheetPackages
        ))
        // The body owns this resolution; sheets and footers have independent layout roots.
        .environment(\.paywallHeroLayout, nil)
    }

    @ViewBuilder
    private var content: some View {
        if let footer = self.viewModel.stickyFooterViewModel {
            FooterLayoutReader(resolver: footer.layoutResolver) { layout in
                self.content(footer: footer, layout: layout)
            }
        } else {
            self.mainContent(bottomFooter: nil, bottomPadding: self.overlaidFooterHeight)
        }
    }

    @ViewBuilder
    private func content(
        footer: StickyFooterComponentViewModel,
        layout: PaywallComponent.StickyFooterComponent.Layout
    ) -> some View {
        switch layout {
        case .normal:
            self.mainContent(bottomFooter: footer, bottomPadding: self.overlaidFooterHeight)
        case .splitLeading, .splitTrailing:
            let footerColumn = self.splitFooter(footer)
            let bodyColumn = self.mainContent(bottomFooter: nil, bottomPadding: self.safeAreaInsets.bottom)
            if layout == .splitLeading {
                self.splitColumns(leading: footerColumn, trailing: bodyColumn, footer: footer)
            } else {
                self.splitColumns(leading: bodyColumn, trailing: footerColumn, footer: footer)
            }
        }
    }

    @ViewBuilder
    private func splitColumns(
        leading: some View,
        trailing: some View,
        footer: StickyFooterComponentViewModel
    ) -> some View {
        // Xcode 27 and 27.1 both use Swift 6.4. Check for the newer SDK as well as the OS.
        #if os(iOS) && canImport(SwiftUICore, _version: 8.0.85.29)
        if #available(iOS 27.1, *) {
            GeometryReader { geometry in
                if let division = geometry.divisionWithRoomForBothPanes() {

                    let splitsHorizontally = division.frame.height > division.frame.width
                    && geometry.size.width > geometry.size.height

                    if division.isActive || splitsHorizontally {
                        // Attempt to ensure content aligns to the hinge.
                        let leadingRatio = division.isActive ? nil : division.frame.midX / geometry.size.width
                        ArrangementView {
                            leading.splitArrangementLayoutRatio(idealHorizontal: leadingRatio)
                        } secondary: {
                            trailing
                        }
                        .arrangementViewStyle(.split)
                    } else {
                        self.mainContent(bottomFooter: footer, bottomPadding: self.overlaidFooterHeight)
                    }
                } else {
                    self.flexibleSplitColumns(leading: leading, trailing: trailing)
                }
            }
        } else {
            self.flexibleSplitColumns(leading: leading, trailing: trailing)
        }
        #else
        self.flexibleSplitColumns(leading: leading, trailing: trailing)
        #endif
    }

    private func flexibleSplitColumns(leading: some View, trailing: some View) -> some View {
        HStack(spacing: 0) {
            leading.frame(minWidth: 0, maxWidth: .infinity)
            trailing.frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    private func mainContent(bottomFooter: StickyFooterComponentViewModel?, bottomPadding: CGFloat) -> some View {
        VStack(alignment: .center, spacing: 0) {
            ZStack(alignment: .top) {
                fillVerticalBounds

                StackComponentView(
                    viewModel: viewModel.stackViewModel,
                    isScrollableByDefault: true,
                    onDismiss: onDismiss,
                    additionalPadding: EdgeInsets(top: 0, leading: 0, bottom: bottomPadding, trailing: 0)
                )
                .environment(\.paywallHeroLayout, self.heroLayout)
                .environment(\.overlaidHeaderHeight, overlaidHeaderHeight)
                .environment(\.nativePaywallBodyHeroIdentifier, viewModel.bodyHeroMediaIdentifier)
                .environment(\.paywallHeroMediaIdentifier, viewModel.bodyHeroMediaIdentifier)
                .environment(\.nativePaywallBodySafeAreaRestored, self.restoresBodyTopInset)
                // The header's inset is a safe area too, which backgrounds must not extend into.
                .environment(\.paywallBackgroundSafeAreaEdges, self.backgroundSafeAreaEdges)
                .onPreferenceChange(NativePaywallVisibleBodyHeroKey.self) { self.visibleBodyHero = $0 }
                // An authored hero can be hidden by a rule. Once its native-only header collapses,
                // the body must reclaim the inset that the original overlay configuration removed.
                .padding(.top, self.restoresBodyTopInset ? self.safeAreaInsets.top : 0)
                // An inset rather than a sibling above, so scrolled content passes behind the header.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let headerViewModel = viewModel.headerViewModel,
                       !viewModel.shouldOverlayHeader {
                        HeaderComponentView(
                            viewModel: headerViewModel,
                            onDismiss: onDismiss
                        )
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(self.workflowRenderingContext.pageHeaderSuppressed ? 0 : 1)
                    }
                }

                if let headerViewModel = viewModel.headerViewModel,
                   viewModel.shouldOverlayHeader {
                    HeaderComponentView(
                        viewModel: headerViewModel,
                        onDismiss: onDismiss
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(self.workflowRenderingContext.pageHeaderSuppressed ? 0 : 1)
                    .overlay(GeometryReader { proxy in
                        Color.clear.preference(
                            key: OverlaidHeaderHeightKey.self,
                            value: proxy.size.height
                        )
                    })
                }
            }
            .onPreferenceChange(OverlaidHeaderHeightKey.self) { height in
                overlaidHeaderHeight = height
            }
            // Overlay the footer while reserving its measured height in the main content.
            .overlay(alignment: .bottom) {
                if let bottomFooter {
                    StackComponentView(
                        viewModel: bottomFooter.stackViewModel,
                        isStickyFooter: true,
                        onDismiss: onDismiss,
                        additionalPadding: EdgeInsets(
                            top: 0,
                            leading: 0,
                            bottom: Self.stickyFooterBottomPadding(
                                safeAreaBottom: safeAreaInsets.bottom,
                                idiom: self.userInterfaceIdiom
                            ),
                            trailing: 0
                        )
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .onSizeChange { overlaidFooterHeight = $0.height }
                }
            }
        }
    }

    private func splitFooter(_ footer: StickyFooterComponentViewModel) -> some View {
        StackComponentView(
            viewModel: footer.stackViewModel,
            isStickyFooter: true,
            isSplitFooter: true,
            onDismiss: onDismiss,
            additionalPadding: EdgeInsets(
                top: self.viewModel.ignoresTopSafeArea(heroLayout: self.heroLayout) ? self.safeAreaInsets.top : 0,
                leading: 0,
                bottom: Self.stickyFooterBottomPadding(
                    safeAreaBottom: safeAreaInsets.bottom, idiom: userInterfaceIdiom
                ),
                trailing: 0
            )
        )
        .frame(maxHeight: .infinity)
    }

    /// Keeps the sheet selection when no package is rendered outside the sheet. Otherwise restores
    /// the selection from before the sheet opened, falling back to the page default.
    static func restoredPackageAfterSheetDismissal(
        packageBeforeOpeningSheet: Package?,
        defaultPackage: Package?,
        sheetSelectedPackage: Package?,
        hasNonSheetPackages: Bool
    ) -> Package? {
        guard hasNonSheetPackages else { return sheetSelectedPackage }
        return packageBeforeOpeningSheet ?? defaultPackage
    }

}

#if os(iOS) && canImport(SwiftUICore, _version: 8.0.85.29)
@available(iOS 27.1, *)
private extension GeometryProxy {

    /// The inactive region locates the crease when flat. An edge division can hide a pane.
    func divisionWithRoomForBothPanes() -> ReservedRegion? {
        return self.reservedRegions(kind: .division, options: .includeInactive).first { region in
            let frame = region.frame
            if frame.height > frame.width {
                return frame.minX > 0 && frame.maxX < self.size.width
            }
            return frame.minY > 0 && frame.maxY < self.size.height
        }
    }

}
#endif

/// Owns the sheet selection lifetime independently of the page's layout and tab renderings.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RootPackageSelectionSheetModifier: ViewModifier {

    @Environment(\.safeAreaInsets) private var safeAreaInsets
    @EnvironmentObject
    private var packageContext: PackageContext

    @Environment(\.componentInteractionLogger)
    private var componentInteractionLogger

    @Environment(\.screenCondition) private var screenCondition
    @Environment(\.customPaywallVariables) private var customVariables
    @Environment(\.paywallWindowSize) private var paywallWindowSize
    @Environment(\.sessionPurchaseResult) private var sessionPurchaseResult
    @EnvironmentObject private var introOfferEligibilityContext: IntroOfferEligibilityContext
    @EnvironmentObject private var paywallPromoOfferCache: PaywallPromoOfferCache

    @State private var sheetPackageContext: PackageContext?
    @State private var variableContextBeforeOpeningSheet: PackageContext.VariableContext?
    @State private var sheetViewModel: SheetViewModel?
    @State private var packageSelectionSheetComponentName: String?
    @State private var packageBeforeOpeningSheet: Package?
    let defaultPackage: Package?
    let hasNonSheetPackages: Bool

    func body(content: Content) -> some View {
        content
        .environment(\.openSheet, { sheet in
            if self.sheetViewModel == nil {
                self.packageBeforeOpeningSheet = self.packageContext.package
                self.variableContextBeforeOpeningSheet = self.packageContext.variableContext
            }
            let validator = sheet.packageValidator
            let selectionContext = PackageSelectionContext(
                condition: self.screenCondition,
                customVariables: self.customVariables,
                windowSize: self.paywallWindowSize,
                isEligibleForIntroOffer: { self.introOfferEligibilityContext.isEligible(package: $0) },
                isEligibleForPromoOffer: { self.paywallPromoOfferCache.isMostLikelyEligible(for: $0) }
            )
            self.sheetPackageContext = self.packageContext.activateSheet(
                sheetID: sheet.sheet.id,
                validator: validator,
                selectionContext: selectionContext,
                preserveCurrentSelection: !self.hasNonSheetPackages
            )
            self.sheetViewModel = sheet
        })
        .bottomSheet(
            sheet: $sheetViewModel,
            safeAreaInsets: self.safeAreaInsets,
            onSheetContentAppear: {
                guard let sheetViewModel else { return }
                _ = self.componentInteractionLogger(
                    .paywallPackageSelectionSheetOpen(
                        sheetComponentName: sheetViewModel.sheet.name,
                        rootSelectedPackage: self.packageBeforeOpeningSheet
                    )
                )
            },
            packageContext: self.sheetPackageContext
        )
        .onChangeOf(self.sessionPurchaseResult) { result in
            // A purchase made from inside the sheet only requests a dismissal of the whole paywall, which does
            // nothing when the paywall is embedded, so close the sheet here. Every purchase changes the result,
            // so this also covers purchases after the first.
            guard case .purchased = result else { return }
            self.sheetViewModel = nil
        }
        .onChangeOf(sheetViewModel) { newValue in
            if let newValue {
                self.packageSelectionSheetComponentName = newValue.sheet.name
            } else {
                // Reset package selection when sheet is dismissed; snapshot sheet name before clear for analytics.
                let selectionInSheetContext = self.sheetPackageContext?.package
                let restoredPackage = RootView.restoredPackageAfterSheetDismissal(
                    packageBeforeOpeningSheet: self.packageBeforeOpeningSheet,
                    defaultPackage: self.defaultPackage,
                    sheetSelectedPackage: selectionInSheetContext,
                    hasNonSheetPackages: self.hasNonSheetPackages
                )
                self.packageContext.update(
                    package: restoredPackage,
                    variableContext: self.hasNonSheetPackages
                        ? self.variableContextBeforeOpeningSheet ?? self.packageContext.variableContext
                        : self.sheetPackageContext?.variableContext ?? self.packageContext.variableContext,
                    isReconcile: true
                )
                self.packageContext.dismissSheet(retainingSelection: !self.hasNonSheetPackages)
                self.sheetPackageContext = nil
                self.variableContextBeforeOpeningSheet = nil
                self.packageBeforeOpeningSheet = nil
                let resultingRootPackage = self.packageContext.package
                let sheetName = self.packageSelectionSheetComponentName
                self.packageSelectionSheetComponentName = nil
                _ = self.componentInteractionLogger(
                    .paywallPackageSelectionSheetClose(
                        sheetComponentName: sheetName,
                        sheetSelectedPackage: selectionInSheetContext,
                        resultingRootPackage: resultingRootPackage
                    )
                )
            }
        }
    }

}

/// PreferenceKey that propagates the measured height of the overlaid header.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct OverlaidHeaderHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Environment key for the overlaid header height so child views can adjust their layout.
private struct OverlaidHeaderHeightEnvironmentKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

struct NativePaywallVisibleBodyHeroKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct NativePaywallBodyHeroIdentifierKey: EnvironmentKey {
    static let defaultValue: ObjectIdentifier? = nil
}

private struct PaywallHeroMediaIdentifierKey: EnvironmentKey {
    static let defaultValue: ObjectIdentifier? = nil
}

private struct NativePaywallBodySafeAreaRestoredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The hero media that bleeds into the top safe area. ZStacks whose first child leads to it push their
    /// other children, the overlays, below the safe area.
    var paywallHeroMediaIdentifier: ObjectIdentifier? {
        get { self[PaywallHeroMediaIdentifierKey.self] }
        set { self[PaywallHeroMediaIdentifierKey.self] = newValue }
    }

    var nativePaywallBodySafeAreaRestored: Bool {
        get { self[NativePaywallBodySafeAreaRestoredKey.self] }
        set { self[NativePaywallBodySafeAreaRestoredKey.self] = newValue }
    }

    var nativePaywallBodyHeroIdentifier: ObjectIdentifier? {
        get { self[NativePaywallBodyHeroIdentifierKey.self] }
        set { self[NativePaywallBodyHeroIdentifierKey.self] = newValue }
    }

    var overlaidHeaderHeight: CGFloat {
        get { self[OverlaidHeaderHeightEnvironmentKey.self] }
        set { self[OverlaidHeaderHeightEnvironmentKey.self] = newValue }
    }
}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private enum RootViewPreviewData {

    static let safeAreaInsets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    static let heroImageURL = Self.makeLocalPreviewImageURL(
        filename: "root-view-preview-hero.png",
        base64: [
            "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAD0lEQVR4nGNgYPjP",
            "wMDAAAAKAgEBrGv0XwAAAABJRU5ErkJggg=="
        ].joined()
    )

    static let offering = Offering(
        identifier: "preview",
        serverDescription: "",
        availablePackages: [],
        webCheckoutUrl: nil
    )

    static let localizationProvider: LocalizationProvider = .init(
        locale: .current,
        localizedStrings: [
            "paywall_title": .string("Unlock your smartest study routine"),
            "paywall_subtitle": .string("The first root image should extend through the top safe area."),
            "header_title": .string("This text header should start below the safe area")
        ]
    )

    static let uiConfigProvider = UIConfigProvider(uiConfig: PreviewUIConfig.make())
    static let rootHeroPreviewName = "RootView: first root image ignores top safe area"
    static let textHeaderPreviewName = "RootView: text header respects top safe area"
    static let multiZLayoutTitle = "Multi-Z lays out first in safe area, and the rest outside of it"
    static let multiZLayoutPreviewName = "Multi-Z layout"
    static let rootHeroPreviewTitle = "Root image fills the highlighted top guide"
    static let rootHeroPreviewSubtitle =
        "The tinted top band marks the safe area. The first root image should fill it."
    static let textHeaderPreviewTitle = "Text header clears the highlighted top guide"
    static let textHeaderPreviewSubtitle =
        "The tinted top band marks the safe area. A non-image header should begin below it."

    static func makeLocalPreviewImageURL(
        filename: String,
        base64: String
    ) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)

        if !FileManager.default.fileExists(atPath: url.path) {
            guard let data = Data(base64Encoded: base64) else {
                fatalError("Invalid base64 preview image for RootView preview")
            }

            do {
                try data.write(to: url, options: .atomic)
            } catch {
                fatalError("Failed to write RootView preview image: \(error)")
            }
        }

        return url
    }

    static func contentStack(
        topMargin: CGFloat = 0
    ) -> PaywallComponent.StackComponent {
        .init(
        components: [
            .stack(.init(
                components: [
                    .text(.init(
                        text: "paywall_title",
                        fontWeight: .black,
                        color: .init(light: .hex("#151515")),
                        padding: .zero,
                        margin: .zero,
                        fontSize: 32,
                        horizontalAlignment: .center
                    )),
                    .text(.init(
                        text: "paywall_subtitle",
                        color: .init(light: .hex("#5C5C5C")),
                        padding: .zero,
                        margin: .zero,
                        fontSize: 16,
                        horizontalAlignment: .center
                    ))
                ],
                dimension: .vertical(.center, .start),
                size: .init(width: .fill, height: .fit(nil)),
                spacing: 12,
                backgroundColor: .init(light: .hex("#FFFFFF")),
                padding: .init(top: 28, bottom: 28, leading: 24, trailing: 24),
                margin: .init(top: topMargin, bottom: 0, leading: 0, trailing: 0)
            ))
        ],
        dimension: .vertical(.center, .start),
        size: .init(width: .fill, height: .fill),
        spacing: 0,
        backgroundColor: .init(light: .hex("#FFFFFF"))
    )
    }

    static let heroRootStack = PaywallComponent.StackComponent(
        components: [
            .image(
                .init(
                    source: .init(
                        light: .init(
                            width: 750,
                            height: 530,
                            original: heroImageURL,
                            heic: heroImageURL,
                            heicLowRes: heroImageURL
                        )
                    ),
                    size: .init(width: .fill, height: .fixed(300)),
                    fitMode: .fill
                )
            ),
            .stack(Self.contentStack())
        ],
        dimension: .vertical(.center, .start),
        size: .init(width: .fill, height: .fill),
        spacing: 0,
        backgroundColor: .init(light: .hex("#FFFFFF"))
    )

    static let multiZStackRootStack = PaywallComponent.StackComponent(
        components: [
            .image(
                .init(
                    source: .init(
                        light: .init(
                            width: 750,
                            height: 530,
                            original: heroImageURL,
                            heic: heroImageURL,
                            heicLowRes: heroImageURL
                        )
                    ),
                    size: .init(width: .fill, height: .fixed(300)),
                    fitMode: .fill
                )
            ),
            .stack(.init(components: [
                .stack(.init(components: [
                    .image(
                    .init(
                        source: .init(
                            light: .init(
                                width: 100,
                                height: 100,
                                original: heroImageURL,
                                heic: heroImageURL,
                                heicLowRes: heroImageURL
                            )
                        ),
                        size: .init(width: .fill, height: .fixed(100)),
                        fitMode: .fill,
                        colorOverlay: .init(light: .hex("#00FF00")),
                        border: .init(color: .init(light: .hex("#FF0000")), width: 2)
                    ))
                    ], dimension: .zlayer(.top)))
                ], dimension: .zlayer(.top))
            ),
            .stack(.init(components: [
                .image(
                .init(
                    source: .init(
                        light: .init(
                            width: 100,
                            height: 100,
                            original: heroImageURL,
                            heic: heroImageURL,
                            heicLowRes: heroImageURL
                        )
                    ),
                    size: .init(width: .fill, height: .fixed(50)),
                    fitMode: .fill,
                    colorOverlay: .init(light: .hex("#0000FF")),
                    border: .init(color: .init(light: .hex("#00F0F0")), width: 2)
                ))
                ], dimension: .zlayer(.top)))
        ],
        dimension: .zlayer(.top),
        size: .init(width: .fill, height: .fill),
        spacing: 0,
        backgroundColor: .init(light: .hex("#FFFFFF"))
    )

    static let textHeaderStack = PaywallComponent.StackComponent(
        components: [
            .text(.init(
                text: "header_title",
                fontWeight: .bold,
                color: .init(light: .hex("#FFFFFF")),
                backgroundColor: .init(light: .hex("#2D5BFF")),
                padding: .init(top: 20, bottom: 20, leading: 24, trailing: 24),
                margin: .zero,
                fontSize: 18,
                horizontalAlignment: .center
            ))
        ],
        dimension: .vertical(.center, .start),
        size: .init(width: .fill, height: .fit(nil)),
        spacing: 0
    )

    static let headerBodyStack = Self.contentStack()

    static func rootViewModel(
        stack: PaywallComponent.StackComponent,
        headerStack: PaywallComponent.StackComponent
    ) -> RootViewModel {
        self.rootViewModel(stack: stack, headerStack: .some(headerStack))
    }

    static func rootViewModel(
        stack: PaywallComponent.StackComponent,
        headerStack: PaywallComponent.StackComponent?
    ) -> RootViewModel {
        var factory = ViewModelFactory()

        do {
            return try factory.toRootViewModel(
                componentsConfig: .init(
                    stack: stack,
                    header: headerStack.map { .init(stack: $0) },
                    stickyFooter: nil,
                    background: .color(.init(light: .hex("#FFFFFF")))
                ),
                offering: self.offering,
                localizationProvider: self.localizationProvider,
                uiConfigProvider: self.uiConfigProvider,
                colorScheme: .light
            )
        } catch {
            fatalError("Invalid RootView preview configuration: \(error)")
        }
    }

    static func preview(
        stack: PaywallComponent.StackComponent,
        headerStack: PaywallComponent.StackComponent,
        title: String,
        subtitle: String,
        name: String
    ) -> some View {
        self.preview(
            stack: stack,
            headerStack: .some(headerStack),
            title: title,
            subtitle: subtitle,
            name: name
        )
    }

    static func preview(
        stack: PaywallComponent.StackComponent,
        headerStack: PaywallComponent.StackComponent?,
        title: String,
        subtitle: String,
        name: String
    ) -> some View {
        SafeAreaPreviewShell(
            title: title,
            subtitle: subtitle,
            previewDisplayName: name,
            safeAreaInsets: self.safeAreaInsets
        ) {
            RootView(
                viewModel: self.rootViewModel(stack: stack, headerStack: headerStack),
                onDismiss: {},
                defaultPackage: nil
            )
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct RootView_Previews: PreviewProvider {

    static var previews: some View {
        Group {
            RootViewPreviewData.preview(
                stack: RootViewPreviewData.heroRootStack,
                headerStack: nil,
                title: RootViewPreviewData.rootHeroPreviewTitle,
                subtitle: RootViewPreviewData.rootHeroPreviewSubtitle,
                name: RootViewPreviewData.rootHeroPreviewName
            )

            RootViewPreviewData.preview(
                stack: RootViewPreviewData.headerBodyStack,
                headerStack: RootViewPreviewData.textHeaderStack,
                title: RootViewPreviewData.textHeaderPreviewTitle,
                subtitle: RootViewPreviewData.textHeaderPreviewSubtitle,
                name: RootViewPreviewData.textHeaderPreviewName
            )

            RootViewPreviewData.preview(
                stack: RootViewPreviewData.multiZStackRootStack,
                headerStack: nil,
                title: RootViewPreviewData.multiZLayoutTitle,
                subtitle: RootViewPreviewData.rootHeroPreviewSubtitle,
                name: RootViewPreviewData.multiZLayoutPreviewName
            )
        }
    }

}

#endif

#endif
