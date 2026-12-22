//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  TextComponentView.swift
//
//  Created by Josh Holtz on 6/11/24.

// swiftlint:disable file_length

import Foundation
@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct TextComponentView: View {

    private let viewModel: TextComponentViewModel

    init(viewModel: TextComponentViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        if self.viewModel.dependsOnComponentViewState {
            SelectedTextComponentView { state in
                self.content(state: state)
            }
        } else {
            self.content(state: .default)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension TextComponentView {

    @ViewBuilder
    func content(state: ComponentViewState) -> some View {
        if self.viewModel.dependsOnSelectedPackageId {
            SelectedPackageTextComponentView { selectedPackageId in
                TextComponentContent(
                    viewModel: self.viewModel,
                    componentViewState: state,
                    selectedPackageId: selectedPackageId
                )
            }
        } else {
            TextComponentContent(viewModel: self.viewModel, componentViewState: state, selectedPackageId: nil)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct SelectedTextComponentView<Content: View>: View {

    @Environment(\.componentViewState)
    private var componentViewState

    let content: (ComponentViewState) -> Content

    var body: some View {
        self.content(self.componentViewState)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct SelectedPackageTextComponentView<Content: View>: View {

    @Environment(\.selectedPackageId)
    private var selectedPackageId

    let content: (String?) -> Content

    var body: some View {
        self.content(self.selectedPackageId)
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct PackageDependentTextComponentView<Content: View>: View {

    @EnvironmentObject
    private var packageContext: PackageContext

    @EnvironmentObject
    private var introOfferEligibilityContext: IntroOfferEligibilityContext

    @EnvironmentObject
    private var paywallPromoOfferCache: PaywallPromoOfferCache

    let content: (PackageContext, Bool, PromotionalOffer?) -> Content

    var body: some View {
        self.content(
            self.packageContext,
            self.introOfferEligibilityContext.isEligible(package: self.packageContext.package),
            self.paywallPromoOfferCache.get(for: self.packageContext.package)
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private struct TextComponentContent: View {

    @Environment(\.workflowRenderingContext) private var workflowRenderingContext

    @Environment(\.screenCondition)
    private var screenCondition

    @Environment(\.paywallWindowSize)
    private var paywallWindowSize

    @Environment(\.countdownTime)
    private var countdownTime: CountdownTime?

    @Environment(\.customPaywallVariables)
    private var customVariables

    @Environment(\.paywallStateValues)
    private var paywallStateValues

    @Environment(\.paywallStateDefaults)
    private var paywallStateDefaults

    // Observing dynamicTypeSize triggers view rebuilds when Dynamic Type settings change,
    // which causes fonts to be recreated with the correct scaled size.
    @Environment(\.dynamicTypeSize)
    private var dynamicTypeSize

    @Environment(\.redactionReasons) private var redactionReasons

    @Environment(\.offerEligibilityLoading)
    private var offerEligibilityLoading

    @Environment(\.offerEligibilityAvailability)
    private var offerEligibilityAvailability

    @Environment(\.accessibilityVoiceOverEnabled)
    private var accessibilityVoiceOverEnabled

#if DEBUG
    @Environment(\.voiceOverEnabledOverride)
    private var voiceOverEnabledOverride
#endif

    private var isVoiceOverRunning: Bool {
#if DEBUG
        if let override = self.voiceOverEnabledOverride {
            return override
        }
#endif
        return self.accessibilityVoiceOverEnabled
    }

    let viewModel: TextComponentViewModel
    let componentViewState: ComponentViewState
    let selectedPackageId: String?

    var body: some View {
        if self.viewModel.dependsOnPackageContext {
            PackageDependentTextComponentView { packageContext, isEligibleForIntroOffer, promoOffer in
                self.render(
                    packageContext: packageContext,
                    isEligibleForIntroOffer: isEligibleForIntroOffer,
                    promoOffer: promoOffer
                )
            }
        } else {
            self.render(packageContext: nil, isEligibleForIntroOffer: false, promoOffer: nil)
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension TextComponentContent {

    func shouldRedactWhileLoading(
        packageContext: PackageContext?,
        isEligibleForIntroOffer: Bool,
        isEligibleForPromoOffer: Bool
    ) -> Bool {
        guard !self.offerEligibilityLoading.isEmpty else {
            return false
        }

        return self.viewModel.redactsWhileOfferEligibilityLoads(
            state: self.componentViewState,
            condition: self.screenCondition,
            offerEligibility: .init(
                isEligibleForIntroOffer: isEligibleForIntroOffer,
                isEligibleForPromoOffer: isEligibleForPromoOffer,
                loading: self.offerEligibilityAvailability.loading(
                    self.offerEligibilityLoading,
                    for: packageContext?.package
                )
            ),
            conditionContext: self.viewModel.uiConfigProvider.conditionContext(
                selectedPackageId: self.selectedPackageId,
                customVariables: self.customVariables,
                stateValues: self.paywallStateValues,
                stateDefaults: self.paywallStateDefaults,
                windowSize: self.paywallWindowSize
            )
        )
    }

    @MainActor
    func render(
        packageContext: PackageContext?,
        isEligibleForIntroOffer: Bool,
        promoOffer: PromotionalOffer?
    ) -> some View {
        let shouldRedactWhileLoading = self.shouldRedactWhileLoading(
            packageContext: packageContext,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            isEligibleForPromoOffer: promoOffer != nil
        )
        return self.viewModel.styles(
            state: self.componentViewState,
            condition: self.screenCondition,
            selectedPackageId: self.selectedPackageId,
            packageContext: packageContext,
            isEligibleForIntroOffer: isEligibleForIntroOffer,
            promoOffer: promoOffer,
            countdownTime: countdownTime,
            customVariables: self.customVariables,
            stateValues: self.paywallStateValues,
            stateDefaults: self.paywallStateDefaults,
            windowSize: self.paywallWindowSize,
            isVoiceOverRunning: self.isVoiceOverRunning
        ) { style in
            if style.visible {
                NonLocalizedMarkdownText(
                    text: style.text,
                    accessibilityText: style.accessibilityText,
                    font: style.font,
                    fontWeight: style.fontWeight,
                    componentName: style.name
                )
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(style.textAlignment)
                    .foregroundColorScheme(style.color)
                    .redacted(reason: shouldRedactWhileLoading ? .placeholder : self.redactionReasons)
                    .padding(style.padding)
                    .size(style.size,
                          horizontalAlignment: style.horizontalAlignment)
                    .backgroundStyle(style.backgroundStyle)
                    .padding(style.margin)
                    .background {
                        // Empty text can still have a size, so it must not keep the header expanded.
                        if self.workflowRenderingContext.isHeader,
                           !style.text.isEmpty || style.backgroundStyle != nil {
                            NativePaywallHeaderContentReporter(identifier: ObjectIdentifier(self.viewModel))
                        }
                    }
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
/// Parses markdown using AttributedString and does not use bundle assets for localization
struct NonLocalizedMarkdownText: View {

    @Environment(\.componentInteractionLogger)
    private var componentInteractionLogger

    @Environment(\.openURL)
    private var parentOpenURL

    @Environment(\.urlOpenedNotifier)
    private var urlOpenedNotifier

    let text: String
    /// Spoken replacement for `text` when the displayed form reads poorly (e.g. "$1.24/mo").
    var accessibilityText: String?
    let font: Font
    let fontWeight: Font.Weight
    let componentName: String?

    init(
        text: String,
        accessibilityText: String? = nil,
        font: Font,
        fontWeight: Font.Weight,
        componentName: String? = nil
    ) {
        self.text = text
        self.accessibilityText = accessibilityText
        self.font = font
        self.fontWeight = fontWeight
        self.componentName = componentName
    }

    var markdownText: AttributedString? {
        let key = MarkdownCache.Key(text: self.text, font: self.font, fontWeight: self.fontWeight)
        if let hit = MarkdownCache.shared[key] {
            return hit
        }
        guard let parsed = self.parseMarkdown() else { return nil }
        MarkdownCache.shared[key] = parsed
        return parsed
    }

    var body: some View {
        Group {
            if let markdownText = self.markdownText {
                // Use markdown if we can successfully parse it
                Text(markdownText)
                    .environment(\.openURL, OpenURLAction { url in
                        self.openLink(url)
                        return .handled
                    })
                    .applyIfLet(self.spokenAccessibilityLabel) { view, label in
                        view.accessibilityLabel(label)
                    }
                    .markdownLinkAccessibilityActions(
                        Self.markdownLinks(in: markdownText),
                        openLink: self.openLink
                    )
            } else {
                // Display text as is because markdown is priority
                Text(self.text)
                    .font(self.font)
                    .fontWeight(self.fontWeight)
                    .applyIfLet(self.spokenAccessibilityLabel) { view, label in
                        view.accessibilityLabel(label)
                    }
            }
        }
    }

    private func parseMarkdown() -> AttributedString? {
        /*
         The intended behavior is:
         * If the font weight of the text is <= Bold, Markdown bold should be Bold
         * If the font weight of the text is > Bold, Markdown bold should be the same as the whole text (no difference)

         We need to implement this behavior manually because AttributedString encodes Markdown bold as an
         `inlinePresentationIntent` (.stronglyEmphasized) rather than an absolute `.bold` font. When a
         view-level font weight is applied (e.g., `.fontWeight(.ultraLight)`), SwiftUI treats that as a
         hard override for the entire run and no longer “promotes” the strong intent to a heavier face.
         As a result, bold inside the attributed string is lost for non-regular base weights.
         */
        guard var attrString = try? AttributedString(
            markdown: self.text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnly)
        ) else {
            return nil
        }

        var fontAttribute = AttributeContainer()
        fontAttribute.font = self.font.weight(self.fontWeight)
        attrString.mergeAttributes(fontAttribute, mergePolicy: .keepNew)

        if self.fontWeight.canBeBolded {
            attrString.runs.filter {
                $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
            }.forEach { run in
                var substring = attrString[run.range]
                substring.font = self.font.weight(.bold)
                attrString[run.range] = substring
            }
        }

        // Handle underline with <u>text</u> syntax
        attrString = MarkdownUnderlineFormatter.apply(to: attrString)

        return attrString
    }

    private func openLink(_ url: URL) {
        _ = self.componentInteractionLogger(.paywallTextMarkdownLinkTap(
            componentName: self.componentName,
            url: url
        ))
#if os(watchOS)
        // watchOS doesn't report whether opening succeeded, so we notify right away.
        self.parentOpenURL(url)
        self.urlOpenedNotifier(url)
#else
        self.parentOpenURL(url) { success in
            if success {
                self.urlOpenedNotifier(url)
            }
        }
#endif
    }

    /// One run per link: `.inlineOnly` parsing drops emphasis intents inside link text, so styling
    /// there cannot split a link into several partial actions.
    static func markdownLinks(in attrString: AttributedString) -> [MarkdownLink] {
        attrString.runs.compactMap { run in
            guard let url = run.link else {
                return nil
            }

            return MarkdownLink(
                title: String(attrString[run.range].characters),
                url: url
            )
        }
    }

    /// A `Text` rather than a `String`: the spoken variant is built from the source copy, so it
    /// still carries markdown, and `Text` is what knows how to drop it.
    private var spokenAccessibilityLabel: Text? {
        guard let accessibilityText = self.accessibilityText else {
            return nil
        }

        guard let markdown = try? AttributedString(
            markdown: accessibilityText,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnly)
        ) else {
            return Text(accessibilityText)
        }

        // `<u>` is ours, not markdown, so the parser leaves the tags in the characters.
        return Text(MarkdownUnderlineFormatter.apply(to: markdown))
    }
}

struct MarkdownLink {
    let title: String
    let url: URL
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension View {

    /// `Text` links are reachable only through the Links rotor, where focus can fall back to the
    /// enclosing paragraph before the link is activated. Custom actions always reach them.
    ///
    /// Covered by a VoiceOver pass on device, not a test: custom actions are not inspectable from
    /// SwiftUI and XCUITest cannot enumerate them. `markdownLinks(in:)` is unit tested.
    @ViewBuilder
    func markdownLinkAccessibilityActions(
        _ links: [MarkdownLink],
        openLink: @escaping (URL) -> Void
    ) -> some View {
        if links.isEmpty {
            self
        } else if #available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *) {
            self.accessibilityActions {
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    Button(link.title) {
                        openLink(link.url)
                    }
                }
            }
        } else {
            self
        }
    }

}

/// Bounds the number of retained strings, including changing countdown text.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private final class MarkdownCache {

    static let shared = MarkdownCache()

    private let cache = NSCache<Key, Entry>()

    private init() {
        self.cache.countLimit = 256
    }

    subscript(key: Key) -> AttributedString? {
        get { self.cache.object(forKey: key)?.value }
        set {
            if let newValue {
                self.cache.setObject(Entry(value: newValue), forKey: key)
            } else {
                self.cache.removeObject(forKey: key)
            }
        }
    }

    final class Key: NSObject {

        let text: String
        let font: Font
        let fontWeight: Font.Weight

        init(text: String, font: Font, fontWeight: Font.Weight) {
            self.text = text
            self.font = font
            self.fontWeight = fontWeight
        }

        override var hash: Int {
            var hasher = Hasher()
            hasher.combine(self.text)
            hasher.combine(self.font)
            hasher.combine(self.fontWeight)
            return hasher.finalize()
        }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? Key else { return false }
            return self.text == other.text && self.font == other.font && self.fontWeight == other.fontWeight
        }

    }

    private final class Entry {

        let value: AttributedString

        init(value: AttributedString) {
            self.value = value
        }

    }

}

private extension Font.Weight {

    var canBeBolded: Bool {
        switch self {
        case .ultraLight, .thin, .light, .regular, .medium, .semibold:
            return true
        case .bold, .heavy, .black:
            return false
        default:
            return false
        }
    }
}

#if DEBUG

// Needed for Xcode 14 since there are more than 10 previews
#if swift(>=5.9)

// swiftlint:disable type_body_length
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct TextComponentView_Previews: PreviewProvider {
    private static var platformPreview: some View {
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string(ProcessInfo.processInfo.platformString)
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)

    }

    private static var defaultPreview: some View {
        // Default
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Hello, world")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)

    }

    static var previews: some View {
        defaultPreview
        .previewDisplayName("Default")

        platformPreview
        .previewDisplayName("Detected Platform")

        defaultPreview
        .environment(\.offerEligibilityLoading, [.intro, .promo])
        .previewDisplayName("Default (Loading, static text)")

        platformPreview
        .environment(\.offerEligibilityLoading, [.intro, .promo])
        .previewDisplayName("Detected Platform (Loading, static text)")

        // Markdown
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        // swiftlint:disable:next line_length
                        "id_1": .string("Hello, world\n**bold**\n_italic_ \n`code`\n<u>underline</u>\n<u>**_underlined italic bold_**</u>\n[RevenueCat](https://revenuecat.com)")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Markdown")

        // Markdown - Extra light
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        // swiftlint:disable:next line_length
                        "id_1": .string("Hello, world\n**bold**\n_italic_ \n`code`\n[RevenueCat](https://revenuecat.com)")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    fontWeight: .extraLight,
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Markdown - Extra light")

        // Markdown - Black
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        // swiftlint:disable:next line_length
                        "id_1": .string("Hello, world\n**bold**\n_italic_ \n`code`\n[RevenueCat](https://revenuecat.com)")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    fontWeight: .black,
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Markdown - Black")

        // Markdown - Invalid
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Hello, world\n**bold\n_italic\n`code \n[RevenueCat](https://revenuecat.com")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Markdown - Invalid")

        // Blank line
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Before blank line.\n\nAfter blank line.")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000"))
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Blank line")

        // Custom Font
        VStack {
            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                    component: .init(
                        text: "id_1",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "primary": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "Chalkduster"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "primary",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "primary": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "Chalkduster"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "This font name is not configured",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "primary": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "This Font Does Not Exist"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "primary",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )
        }
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Custom Font")

        // Custom Font - Generic
        VStack {
            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "generic": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "serif"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "generic",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "generic": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "sans-serif"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "generic",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Hello, world")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        fonts: [
                            "generic": UIConfig.FontsConfig(ios: UIConfig.FontInfo(name: "monospace"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        fontName: "generic",
                        color: .init(light: .hex("#000000")),
                        fontSize: 40
                    )
                )
            )
        }
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Custom Font - Generic")

        // Custom Color
        VStack {
            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Red bg, yellow fg")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        colors: [
                            "primary": .init(light: .hex("#ff0000")),
                            "secondary": .init(light: .hex("#ffcc00"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        color: .init(light: .alias("secondary")),
                        backgroundColor: .init(light: .alias("primary")),
                        fontSize: 40
                    )
                )
            )

            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string("Clear bg and default fg")
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make(
                        colors: [
                            "primary": .init(light: .hex("#ff0000")),
                            "secondary": .init(light: .hex("#ffcc00"))
                        ]
                    )),
                    component: .init(
                        text: "id_1",
                        color: .init(light: .alias("not a thing")),
                        backgroundColor: .init(light: .alias("also not a thing")),
                        fontSize: 40
                    )
                )
            )
        }
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Custom Color")

        // Gradient
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Hello, world")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: PaywallComponent.ColorScheme(
                        light: .linear(30, [
                            .init(color: "#0433FF", percent: 0),
                            .init(color: "#FF40FF", percent: 50),
                            .init(color: "#00FDFF", percent: 100)
                        ]),
                        dark: .linear(30, [
                            .init(color: "#0433FF", percent: 0),
                            .init(color: "#FF40FF", percent: 50),
                            .init(color: "#00FDFF", percent: 100)
                        ])
                      ),
                    fontSize: 40
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Gradient")

        // Customizations
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Hello, world")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    fontName: nil,
                    fontWeight: .black,
                    color: .init(light: .hex("#ff0000")),
                    backgroundColor: .init(light: .hex("#dedede")),
                    padding: .init(top: 10,
                                   bottom: 10,
                                   leading: 20,
                                   trailing: 20),
                    margin: .init(top: 20,
                                  bottom: 20,
                                  leading: 10,
                                  trailing: 10),
                    fontSize: 13,
                    horizontalAlignment: .leading
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Customizations")

        // State - Selected
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Hello, world")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000")),
                    overrides: [
                        .init(conditions: [
                            .selected
                        ], properties: .init(
                            fontWeight: .black,
                            color: .init(light: .hex("#ff0000")),
                            backgroundColor: .init(light: .hex("#0000ff")),
                            padding: .init(top: 10,
                                           bottom: 10,
                                           leading: 10,
                                           trailing: 10),
                            margin: .init(top: 10,
                                          bottom: 10,
                                          leading: 10,
                                          trailing: 10),
                            fontSize: 34
                        ))
                    ]
                )
            )
        )
        .previewRequiredPaywallsV2Properties(
            componentViewState: .selected
        )
        .previewLayout(.sizeThatFits)
        .previewDisplayName("State - Selected")

        // Condition - Medium
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("THIS TEXT SHOULDN'T SHOW"),
                        "id_2": .string("Showing medium condition")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000")),
                    overrides: [
                        .init(conditions: [
                            .medium
                        ], properties: .init(
                            text: "id_2"
                        ))
                    ]
                )
            )
        )
        .previewRequiredPaywallsV2Properties(
            screenCondition: .medium
        )
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Condition - Medium")

        // Condition - Has medium but not medium
        TextComponentView(
            // swiftlint:disable:next force_try
            viewModel: try! .init(
                localizationProvider: .init(
                    locale: Locale.current,
                    localizedStrings: [
                        "id_1": .string("Showing compact condition"),
                        "id_2": .string("SHOULDN'T SHOW MEDIUM")
                    ]
                ),
                uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                component: .init(
                    text: "id_1",
                    color: .init(light: .hex("#000000")),
                    overrides: [
                        .init(conditions: [
                            .medium
                        ], properties: .init(
                            text: "id_2"
                        ))
                    ]
                )
            )
        )
        .previewRequiredPaywallsV2Properties()
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Condition - Has medium but not medium")

        VStack {
            // Process variable (V2)
            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string(
                                "{{ product.store_product_name }} is " +
                                "{{ product.price_per_period }} " +
                                "({{ product.relative_discount }})"
                            )
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                    component: .init(
                        text: "id_1",
                        color: .init(light: .hex("#000000"))
                    )
                )
            )

            // Process variable (V1)
            TextComponentView(
                // swiftlint:disable:next force_try
                viewModel: try! .init(
                    localizationProvider: .init(
                        locale: Locale.current,
                        localizedStrings: [
                            "id_1": .string(
                                "{{ product_name }} is " +
                                "{{ price_per_period_full }} " +
                                "({{ sub_relative_discount }})"
                            )
                        ]
                    ),
                    uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()),
                    component: .init(
                        text: "id_1",
                        color: .init(light: .hex("#000000"))
                    )
                )
            )
        }
        .previewRequiredPaywallsV2Properties(
            packageContext: .init(
                package: PreviewMock.annualStandardPackage,
                variableContext: .init(packages: [
                    PreviewMock.monthlyStandardPackage,
                    PreviewMock.annualStandardPackage
                ])
            )
        )
        .previewLayout(.sizeThatFits)
        .previewDisplayName("Process variable")

    }
}

#endif

#endif

#endif
