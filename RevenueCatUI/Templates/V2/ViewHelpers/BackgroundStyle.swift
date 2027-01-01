//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  BackgroundStyle.swift
//
//  Created by Josh Holtz on 11/20/24.

@_spi(Internal) import RevenueCat
import SwiftUI

#if !os(tvOS) // For Paywalls V2

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
enum BackgroundStyle: Hashable {

    case color(DisplayableColorScheme)
    case image(PaywallComponent.ThemeImageUrls, PaywallComponent.FitMode, DisplayableColorScheme?)
    case video(VideoComponentViewModel, DisplayableColorScheme?)

}

private struct PaywallBackgroundSafeAreaEdgesKey: EnvironmentKey {
    static let defaultValue: Edge.Set = .all
}

extension EnvironmentValues {

    /// The safe area edges that component backgrounds extend into.
    var paywallBackgroundSafeAreaEdges: Edge.Set {
        get { self[PaywallBackgroundSafeAreaEdgesKey.self] }
        set { self[PaywallBackgroundSafeAreaEdgesKey.self] = newValue }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct BackgroundStyleModifier: ViewModifier {

    @Environment(\.colorScheme)
    var colorScheme

    @Environment(\.paywallBackgroundSafeAreaEdges)
    private var safeAreaEdges

    var backgroundStyle: BackgroundStyle?
    var alignment: Alignment

    func body(content: Content) -> some View {
        if let backgroundStyle {
            content
                .apply(
                    backgroundStyle: backgroundStyle,
                    colorScheme: colorScheme,
                    alignment: alignment,
                    safeAreaEdges: safeAreaEdges
                )
        } else {
            content
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
fileprivate extension View {

    @ViewBuilder
    func apply(
        backgroundStyle: BackgroundStyle,
        colorScheme: ColorScheme,
        alignment: Alignment,
        safeAreaEdges: Edge.Set
    ) -> some View {
        switch backgroundStyle {
        case .color(let color):
            self.background(
                color
                    .toView(colorScheme: colorScheme)
                    .ignoresSafeArea(edges: safeAreaEdges)
            )
        case let .image(imageInfo, fitMode, colorOverlay):
            self.background(alignment: alignment) {
                ZStack(alignment: .top) {
                    RemoteImage(source: imageInfo) { (image, _) in
                        image
                            .resizable()
                            .aspectRatio(contentMode: fitMode.contentMode)
                    }
                    // Align "fit" images to top so they overlap with the transparent portion of the gradient.
                    // The zero minimums keep the frame from growing to a "fill" image that is larger than
                    // the view, so `clipped` cuts the overflow (it made a footer look taller by drawing over the body).
                    .frame(
                        minWidth: 0,
                        maxWidth: .infinity,
                        minHeight: 0,
                        maxHeight: .infinity,
                        alignment: fitMode == .fill ? alignment : .top
                    )
                    .clipped()

                    // Color overlay fills the full container, not just the image bounds.
                    // This matches the web builder behavior where overlays cover 100% of the viewport.
                    if let colorOverlay {
                        colorOverlay
                            .toView(colorScheme: colorScheme)
                    }
                }
                .ignoresSafeArea(edges: safeAreaEdges)
                // Clipping affects drawing only, so a "fill" image overflowing its container would
                // still swallow taps on the components it overlaps.
                .allowsHitTesting(false)
                .paywallDecorativeMedia()
            }
        case let .video(viewModel, colorOverlay):
            self.background(alignment: alignment) {
                ZStack {
                    VideoComponentView(viewModel: viewModel)
                        // Same clipping as the image background above.
                        .frame(
                            minWidth: 0,
                            maxWidth: .infinity,
                            minHeight: 0,
                            maxHeight: .infinity,
                            alignment: alignment
                        )
                        .clipped()

                    // Color overlay fills the full container, not just the video bounds.
                    // This matches the web builder behavior where overlays cover 100% of the viewport.
                    if let colorOverlay {
                        colorOverlay
                            .toView(colorScheme: colorScheme)
                    }
                }
                .ignoresSafeArea(edges: safeAreaEdges)
                // Same reason as the image background above.
                .allowsHitTesting(false)
            }
        }
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension DisplayableColorScheme {
    @ViewBuilder
    func toView(colorScheme: ColorScheme) -> some View {
        switch self.effectiveColor(for: colorScheme) {
        case .hex:
            toDynamicColor(with: colorScheme)
        case .linear(let degrees, _):
            GradientView(
                lightGradient: light.toGradient(),
                darkGradient: dark?.toGradient(),
                gradientStyle: .linear(degrees)
            )
        case .radial:
            GradientView(
                lightGradient: light.toGradient(),
                darkGradient: dark?.toGradient(),
                gradientStyle: .radial
            )
        }
    }
}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension View {

    func backgroundStyle(_ backgroundStyle: BackgroundStyle?, alignment: Alignment = .center ) -> some View {
        self.modifier(BackgroundStyleModifier(backgroundStyle: backgroundStyle, alignment: alignment))
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
extension DisplayableColorScheme {

    var backgroundStyle: BackgroundStyle {
        return .color(self)
    }

}

#if DEBUG

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
struct BackgrounDStyle_Previews: PreviewProvider {

    static let lightUrl = URL(string: "https://assets.pawwalls.com/954459_1701163461.jpg")!
    static let darkUrl = URL(string: "https://assets.pawwalls.com/954459_1710750526.jpeg")!

    static var testContent: some View {
        ZStack(alignment: .center) {
            Text("Text")
                .padding()
                .foregroundStyle(.black)
                .background(.white)
                .cornerRadius(8)
        }
        .frame(width: 200, height: 200)
    }

    static var previews: some View {
        // Color - Light (should be red)
        testContent
            .backgroundStyle(.color(.init(
                light: .hex("#ff0000"),
                dark: .hex("#ffcc00")
            )))
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Color - Light (should be red)")

        // Color - Dark (should be red)
        testContent
            .backgroundStyle(.color(.init(
                light: .hex("#ff0000"),
                dark: .hex("#ffcc00")
            )))
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Color - Dark (should be yellow)")

        // Color - Dark (should be red because fallback)
        testContent
            .backgroundStyle(.color(.init(
                light: .hex("#ff0000")
            )))
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Color - Dark (should be red because fallback)")

        // Images
        Group {
            // Image (Fill) - Light (should be pink cat)
            testContent
                .backgroundStyle(.image(.init(
                    light: .init(
                        width: 750,
                        height: 530,
                        original: lightUrl,
                        heic: lightUrl,
                        heicLowRes: lightUrl
                    ),
                    dark: .init(
                        width: 1024,
                        height: 853,
                        original: darkUrl,
                        heic: darkUrl,
                        heicLowRes: darkUrl
                    )
                ), .fill, nil))
                .previewLayout(.sizeThatFits)
                .previewDisplayName("Image (Fill) - Light (should be pink cat)")

            // Image (Fill) - Dark (should be japan cats)
            testContent
                .backgroundStyle(.image(.init(
                    light: .init(
                        width: 750,
                        height: 530,
                        original: lightUrl,
                        heic: lightUrl,
                        heicLowRes: lightUrl
                    ),
                    dark: .init(
                        width: 1024,
                        height: 853,
                        original: darkUrl,
                        heic: darkUrl,
                        heicLowRes: darkUrl
                    )
                ), .fill, nil))
                .preferredColorScheme(.dark)
                .previewLayout(.sizeThatFits)
                .previewDisplayName("Image - Dark (should be japan cats)")

            // Image (Fill) - Light - with overlay gradient
            testContent
                .backgroundStyle(
                    .image(
                        .init(
                            light: .init(
                                width: 750,
                                height: 530,
                                original: lightUrl,
                                heic: lightUrl,
                                heicLowRes: lightUrl
                            )
                        ),
                        .fill,
                        .init(light: .linear(0, [
                            .init(color: "#ff000088", percent: 30),
                            .init(color: "#00000000", percent: 100)
                        ]))
                    )
                )
                .previewLayout(.sizeThatFits)
                .previewDisplayName("Image (Fill) - Light - with overlay gradient")

            // Image (Fit) - Light (should be pink cat)
            testContent
                .backgroundStyle(.image(.init(
                    light: .init(
                        width: 750,
                        height: 530,
                        original: lightUrl,
                        heic: lightUrl,
                        heicLowRes: lightUrl
                    ),
                    dark: .init(
                        width: 1024,
                        height: 853,
                        original: darkUrl,
                        heic: darkUrl,
                        heicLowRes: darkUrl
                    )
                ), .fit, nil))
                .previewLayout(.sizeThatFits)
                .previewDisplayName("Image (Fit) - Light (should be pink cat)")
        }

        testContent
            .backgroundStyle(
                BackgroundStyle.color(
                    PaywallComponent.ColorScheme.init(
                        light: .linear(30, [
                            .init(color: "#000000", percent: 0),
                            .init(color: "#ffffff", percent: 100)
                        ]),
                        dark: .linear(30, [
                            .init(color: "#ff0000", percent: 0),
                            .init(color: "#E58984", percent: 100)
                        ])
                    ).asDisplayable(uiConfigProvider: .init(uiConfig: PreviewUIConfig.make())
                ))
            )
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Linear Gradient - Dark (should be red)")

        testContent
            .backgroundStyle(
                BackgroundStyle.color(
                    PaywallComponent.ColorScheme.init(
                        light: .linear(30, [
                            .init(color: "#000000", percent: 0),
                            .init(color: "#ffffff", percent: 100)
                        ]),
                        dark: .linear(30, [
                            .init(color: "#00E519", percent: 0),
                            .init(color: "#9DEAD3", percent: 100)
                        ])
                    ).asDisplayable(uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()))
                )
            )
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Linear Gradient - Light (should be green")

        testContent
            .backgroundStyle(
                BackgroundStyle.color(
                    PaywallComponent.ColorScheme.init(
                        light: .radial([
                            .init(color: "#000000", percent: 0),
                            .init(color: "#ffffff", percent: 100)
                        ]),
                        dark: .radial([
                            .init(color: "#ff0000", percent: 0),
                            .init(color: "#E58984", percent: 100)
                        ])
                      ).asDisplayable(uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()))
                )
            )
            .preferredColorScheme(.dark)
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Radial Gradient - Dark (should be red)")

        testContent
            .backgroundStyle(
                BackgroundStyle.color(
                    PaywallComponent.ColorScheme.init(
                        light: .radial([

                            .init(color: "#00E519", percent: 0),
                            .init(color: "#9DEAD3", percent: 100)
                        ]),
                        dark: .radial([
                            .init(color: "#000000", percent: 0),
                            .init(color: "#ffffff", percent: 100)
                        ])
                      ).asDisplayable(uiConfigProvider: .init(uiConfig: PreviewUIConfig.make()))
                )
            )
            .previewLayout(.sizeThatFits)
            .previewDisplayName("Radial Gradient - Light (should be green")
    }
}

#endif

#endif
