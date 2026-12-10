//
//  Copyright RevenueCat Inc. All Rights Reserved.
//

@_spi(Internal) import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest
#if canImport(UIKit)
import UIKit
#endif

#if !os(tvOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class FooterLayoutTests: TestCase {
    private typealias Footer = PaywallComponent.StickyFooterComponent

    func testLegacyFooterHasNoLayoutOrOverrides() throws {
        let footer = try decode(#"{"stack":{"type":"stack","components":[]}}"#)
        XCTAssertNil(footer.layout)
        XCTAssertNil(footer.overrides)
    }

    func testLayoutValuesRoundTrip() throws {
        for layout in [Footer.Layout.normal, .splitLeading, .splitTrailing] {
            let footer = Footer(stack: .init(components: []), layout: layout)
            let data = try JSONEncoder().encode(footer)
            XCTAssertEqual(try JSONDecoder().decode(Footer.self, from: data), footer)
        }
    }

    func testUnknownLayoutFallsBackToNormal() throws {
        for layout in ["hidden", "future"] {
            let footer = try self.decode(#"{"layout":"\#(layout)","stack":{"type":"stack","components":[]}}"#)
            XCTAssertEqual(footer.layout, .normal)
        }
    }

    func testUnknownLayoutOverrideFallsBackToNormal() throws {
        let footer = try self.decode(#"""
        {"layout":"split_leading","stack":{"type":"stack","components":[]},"overrides":[
          {"conditions":[{"type":"window_width_condition","operator":">=","value":700}],
           "properties":{"layout":"hidden"}}
        ]}
        """#)
        let resolver = FooterLayoutResolver(component: footer, discardRules: false)

        XCTAssertEqual(resolver.resolve(condition: .compact, windowSize: CGSize(width: 390, height: 600)),
                       .splitLeading)
        XCTAssertEqual(resolver.resolve(condition: .compact, windowSize: CGSize(width: 800, height: 600)),
                       .normal)
    }

    func testViewportOverrideUsesFullPaywallBoundsAndResetsOnResize() throws {
        let footer = try decode(#"""
        {"stack":{"type":"stack","components":[]},"overrides":[
          {"conditions":[{"type":"window_width_condition","operator":">=","value":700}],
           "properties":{"layout":"split_trailing"}}
        ]}
        """#)
        let resolver = FooterLayoutResolver(component: footer, discardRules: false)
        func resolved(width: CGFloat) -> Footer.Layout {
            resolver.resolve(condition: .compact, windowSize: CGSize(width: width, height: 600))
        }
        XCTAssertEqual(resolved(width: 390), .normal)
        XCTAssertEqual(resolved(width: 800), .splitTrailing)
        XCTAssertEqual(resolved(width: 390), .normal)
    }

    func testNonViewportConditionsCannotChangeFooterLayout() {
        let width = PaywallComponent.ExtendedCondition.windowWidth(operator: .greaterThanOrEqual, value: 700)
        let footer = Footer(stack: .init(components: []), layout: .normal, overrides: [
            .init(extendedConditions: [width], properties: .init(layout: .splitTrailing)),
            .init(
                extendedConditions: [
                    width,
                    .variable(operator: .notEquals, variable: "plan", value: .string("annual"))
                ],
                properties: .init(layout: .splitLeading)
            ),
            .init(extendedConditions: [.introOfferCondition(operator: .equals, value: false)],
                  properties: .init(layout: .splitLeading)),
            .init(extendedConditions: [], properties: .init(layout: .splitLeading))
        ])
        let resolver = FooterLayoutResolver(component: footer, discardRules: false)

        XCTAssertEqual(resolver.resolve(condition: .compact, windowSize: CGSize(width: 800, height: 600)),
                       .splitTrailing)
        XCTAssertEqual(resolver.resolve(condition: .compact, windowSize: CGSize(width: 390, height: 600)),
                       .normal)
    }

    func testUnsupportedFooterConditionDiscardsRules() throws {
        let footer = try decode(#"""
        {"stack":{"type":"stack","components":[]},"overrides":[
          {"conditions":[{"type":"future_condition"}],"properties":{"layout":"split_leading"}}
        ]}
        """#)
        XCTAssertTrue(PaywallComponent.stickyFooter(footer).containsUnsupportedConditions())
        XCTAssertTrue(footer.overrides?.toPresentedOverrides(discardRules: true).isEmpty == true)
    }

    #if canImport(UIKit) && !os(watchOS)
    @MainActor
    func testSplitFooterBackgroundFillsColumn() throws {
        try self.assertSplitFooterColumns(layoutDirection: .leftToRight)
    }

    @MainActor
    func testSplitLeadingAndTrailingMirrorInRightToLeftLayout() throws {
        try self.assertSplitFooterColumns(layoutDirection: .rightToLeft)
    }

    @MainActor
    private func assertSplitFooterColumns(layoutDirection: LayoutDirection) throws {
        let size = CGSize(width: 800, height: 600)
        for layout in [Footer.Layout.splitLeading, .splitTrailing] {
            let footer = PaywallComponent.StackComponent(
                components: [.stack(.init(
                    components: [], size: .init(width: .fill, height: .fixed(40)),
                    backgroundColor: .init(light: .hex("#00FF00"))
                ))],
                dimension: .vertical(.center, .center),
                size: .init(width: .fill, height: .fit(nil)),
                backgroundColor: .init(light: .hex("#FF0000"))
            )
            let viewModel = try PaywallsV2LayoutFixtures.makeRootViewModel(componentsConfig: .init(
                stack: .init(
                    components: [], size: .init(width: .fill, height: .fill),
                    backgroundColor: .init(light: .hex("#0000FF"))
                ),
                stickyFooter: .init(stack: footer, layout: layout),
                background: .color(.init(light: .hex("#0000FF")))
            ))
            let window = self.makeWindow(viewModel: viewModel, size: size, layoutDirection: layoutDirection)
            defer { window.isHidden = true }
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
                window.layer.render(in: context.cgContext)
            }
            let footerIsOnLeft = (layout == .splitLeading) == (layoutDirection == .leftToRight)
            let columnX = footerIsOnLeft ? 200 : 600
            try assertRedPixel(image, column: columnX, row: 4)
            try assertRedPixel(image, column: columnX, row: 596)
            let footerEdge = footerIsOnLeft ? 399 : 400
            let bodyEdge = footerIsOnLeft ? 400 : 399
            try assertRedPixel(image, column: footerEdge, row: 100)
            try assertPixel(image, column: bodyEdge, row: 100, expected: [0, 0, 255])
        }
    }

    @MainActor
    func testSplitFooterContentClearsTopSafeAreaOnce() throws {
        let size = CGSize(width: 400, height: 600)
        for hasHeader in [false, true] {
            let view = try self.makeSplitPaywallView(hasHeader: hasHeader)
            let window = self.makeWindow(
                view: view,
                size: size,
                additionalSafeAreaInsets: UIEdgeInsets(top: 60, left: 0, bottom: 0, right: 0)
            )
            defer { window.isHidden = true }
            let topInset = try XCTUnwrap(window.rootViewController).view.safeAreaInsets.top
            XCTAssertGreaterThanOrEqual(topInset, 60)

            let image = self.render(window)
            try self.assertRedPixel(image, column: 300, row: Int(topInset) + 5)
        }
    }

    @MainActor
    func testSplitFooterBackgroundExtendsIntoTrailingSafeAreaWhenClipped() throws {
        let size = CGSize(width: 800, height: 600)
        let roundedCorners = PaywallComponent.Shape.rectangle(
            .init(topLeading: 24, topTrailing: 24, bottomLeading: 0, bottomTrailing: 0)
        )
        let border = PaywallComponent.Border(color: .init(light: .hex("#00FFFF")), width: 2)
        let cases: [(PaywallComponent.Shape?, PaywallComponent.Border?, Bool)] = [
            (roundedCorners, nil, true),
            (nil, border, false),
            (roundedCorners, border, true)
        ]

        for (shape, border, hasRoundedTopTrailing) in cases {
            let content = PaywallComponent.stack(.init(
                components: [],
                size: .init(width: .fill, height: .fixed(100)),
                backgroundColor: .init(light: .hex("#00FF00")),
                shape: .rectangle(.init(topLeading: 12, topTrailing: 12, bottomLeading: 12, bottomTrailing: 12))
            ))
            let footer = PaywallComponent.StackComponent(
                components: [content],
                dimension: .vertical(.center, .center),
                size: .init(width: .fill, height: .fit(nil)),
                backgroundColor: .init(light: .hex("#FF0000")),
                shape: shape,
                border: border,
                overflow: .default
            )
            let view = try self.makeLoadedPaywallView(componentsConfig: .init(
                stack: .init(components: []),
                stickyFooter: .init(stack: footer, layout: .splitTrailing),
                background: .color(.init(light: .hex("#0000FF")))
            ))
            let window = self.makeWindow(
                view: view,
                size: size,
                additionalSafeAreaInsets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 60)
            )
            defer { window.isHidden = true }
            let rightInset = Int(try XCTUnwrap(window.rootViewController).view.safeAreaInsets.right)
            XCTAssertGreaterThanOrEqual(rightInset, 60)

            let image = self.render(window)
            let trailingSafeAreaX = Int(size.width) - rightInset / 2
            let contentSafeX = Int(size.width) - rightInset - 20

            // Footer background extends behind trailing safe area, while content stays inside the safe area.
            try self.assertRedPixel(image, column: trailingSafeAreaX, row: 300)
            try self.assertPixel(image, column: contentSafeX, row: 300, expected: [0, 255, 0])
            // Rounded top-trailing corner is at the physical edge, not at the safe-area seam.
            if hasRoundedTopTrailing {
                try self.assertPixel(image, column: Int(size.width) - 1, row: 1, expected: [0, 0, 255])
            }
            if border != nil {
                try self.assertPixel(image, column: Int(size.width) - 1, row: 300, expected: [0, 255, 255])
            }
            // Body column retains paywall background.
            try self.assertPixel(image, column: 20, row: 300, expected: [0, 0, 255])
        }
    }

    @MainActor
    func testSplitLeadingFooterBackgroundExtendsIntoLeadingSafeAreaWhenClipped() throws {
        let size = CGSize(width: 800, height: 600)
        let content = PaywallComponent.stack(.init(
            components: [],
            size: .init(width: .fill, height: .fixed(100)),
            backgroundColor: .init(light: .hex("#00FF00"))
        ))
        let footer = PaywallComponent.StackComponent(
            components: [content],
            dimension: .vertical(.center, .center),
            size: .init(width: .fill, height: .fit(nil)),
            backgroundColor: .init(light: .hex("#FF0000")),
            shape: .rectangle(.init(topLeading: 24, topTrailing: 24, bottomLeading: 0, bottomTrailing: 0)),
            overflow: .default
        )
        let view = try self.makeLoadedPaywallView(componentsConfig: .init(
            stack: .init(components: []),
            stickyFooter: .init(stack: footer, layout: .splitLeading),
            background: .color(.init(light: .hex("#0000FF")))
        ))
        let window = self.makeWindow(
            view: view,
            size: size,
            additionalSafeAreaInsets: UIEdgeInsets(top: 0, left: 60, bottom: 0, right: 0)
        )
        defer { window.isHidden = true }
        let leftInset = Int(try XCTUnwrap(window.rootViewController).view.safeAreaInsets.left)
        XCTAssertGreaterThanOrEqual(leftInset, 60)

        let image = self.render(window)
        try self.assertRedPixel(image, column: leftInset / 2, row: 300)
        try self.assertPixel(image, column: leftInset + 20, row: 300, expected: [0, 255, 0])
        try self.assertPixel(image, column: Int(size.width) - 20, row: 300, expected: [0, 0, 255])
    }

    @MainActor
    func testNormalFooterBackgroundExtendsIntoTrailingSafeAreaWithoutAffectingContentOrBody() throws {
        let size = CGSize(width: 400, height: 600)
        let bodyCard = PaywallComponent.stack(.init(
            components: [],
            size: .init(width: .fill, height: .fixed(100)),
            backgroundColor: .init(light: .hex("#FFFF00")),
            shape: .rectangle(.init(topLeading: 16, topTrailing: 16, bottomLeading: 16, bottomTrailing: 16))
        ))
        let footerContent = PaywallComponent.stack(.init(
            components: [],
            size: .init(width: .fill, height: .fixed(80)),
            backgroundColor: .init(light: .hex("#00FF00")),
            shape: .rectangle(.init(topLeading: 12, topTrailing: 12, bottomLeading: 12, bottomTrailing: 12))
        ))
        let footer = PaywallComponent.StackComponent(
            components: [footerContent],
            dimension: .vertical(.center, .start),
            size: .init(width: .fill, height: .fit(nil)),
            backgroundColor: .init(light: .hex("#FF0000")),
            padding: .init(top: 24, bottom: 24, leading: 0, trailing: 0),
            shape: .rectangle(.init(topLeading: 24, topTrailing: 24, bottomLeading: 0, bottomTrailing: 0)),
            overflow: .default
        )
        let view = try self.makeLoadedPaywallView(componentsConfig: .init(
            stack: .init(components: [bodyCard], dimension: .vertical(.center, .start)),
            stickyFooter: .init(stack: footer, layout: .normal),
            background: .color(.init(light: .hex("#0000FF")))
        ))
        let window = self.makeWindow(
            view: view,
            size: size,
            additionalSafeAreaInsets: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 60)
        )
        defer { window.isHidden = true }
        let rightInset = Int(try XCTUnwrap(window.rootViewController).view.safeAreaInsets.right)
        let topInset = Int(try XCTUnwrap(window.rootViewController).view.safeAreaInsets.top)
        XCTAssertGreaterThanOrEqual(rightInset, 60)

        let image = self.render(window)
        let trailingSafeAreaX = Int(size.width) - rightInset / 2
        let contentSafeX = Int(size.width) - rightInset - 20
        let footerContentRow = Int(size.height) - 64

        // Footer background extends behind trailing safe area, while footer content stays inside safe area.
        try self.assertRedPixel(image, column: trailingSafeAreaX, row: footerContentRow)
        try self.assertPixel(image, column: contentSafeX, row: footerContentRow, expected: [0, 255, 0])
        // Body rounded stack does NOT extend into trailing safe area.
        let bodyRow = topInset + 50
        try self.assertPixel(image, column: contentSafeX, row: bodyRow, expected: [255, 255, 0])
        try self.assertPixel(image, column: trailingSafeAreaX, row: bodyRow, expected: [0, 0, 255])
    }

    @MainActor
    private func makeSplitPaywallView(hasHeader: Bool) throws -> some View {
        let marker = PaywallComponent.stack(.init(
            components: [], size: .init(width: .fill, height: .fixed(20)),
            backgroundColor: .init(light: .hex("#FF0000"))
        ))
        let footer = PaywallComponent.StackComponent(
            components: [marker], dimension: .vertical(.center, .start), overflow: .default
        )
        return try self.makeLoadedPaywallView(componentsConfig: .init(
            stack: .init(components: []),
            header: hasHeader ? .init(stack: .init(components: [marker])) : nil,
            stickyFooter: .init(stack: footer, layout: .splitTrailing),
            background: .color(.init(light: .hex("#FFFFFF")))
        ))
    }

    @MainActor
    private func makeLoadedPaywallView(
        componentsConfig: PaywallComponentsData.PaywallComponentsConfig
    ) throws -> some View {
        let provider = PaywallsV2LayoutFixtures.uiConfigProvider
        let state = try PaywallsV2View.createPaywallState(
            componentsConfig: componentsConfig,
            componentsLocalizations: ["en_US": [:]],
            preferredLocales: [Locale(identifier: "en_US")],
            defaultLocale: "en_US",
            uiConfigProvider: provider,
            offering: PaywallsV2LayoutFixtures.offering,
            introEligibilityChecker: BaseSnapshotTest.eligibleChecker,
            showZeroDecimalPlacePrices: false,
            colorScheme: .light
        ).get()
        let intro = IntroOfferEligibilityContext(introEligibilityChecker: BaseSnapshotTest.eligibleChecker)
        return LoadedPaywallsV2View(
            introOfferEligibilityContext: intro,
            paywallState: state,
            uiConfigProvider: provider,
            selectedPackageContext: .init(package: nil, variableContext: .init(packages: [])),
            workflowDefaultPackage: nil,
            onDismiss: {}
        )
        .environmentObject(intro)
        .environmentObject(PaywallPromoOfferCache(subscriptionHistoryTracker: SubscriptionHistoryTracker()))
        .environmentObject(PurchaseHandler.mock())
        .environment(\.colorScheme, .light)
        .environment(\.layoutDirection, .leftToRight)
    }

    @MainActor
    private func render(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
    }

    @MainActor
    func testHorizontalSplitFooterScrollAxisHonorsOverflow() throws {
        let size = CGSize(width: 800, height: 600)
        let cases: [(PaywallComponent.StackComponent.Overflow?, Axis?)] = [
            (nil, .vertical), (.scroll, .horizontal), (.default, nil)
        ]
        for (overflow, expectedAxis) in cases {
            let footer = PaywallComponent.StackComponent(
                components: [.stack(.init(
                    components: [], size: .init(width: .fixed(1200), height: .fixed(1200))
                ))],
                dimension: .horizontal(.top, .start),
                overflow: overflow
            )
            let viewModel = try PaywallsV2LayoutFixtures.makeRootViewModel(componentsConfig: .init(
                stack: .init(components: []),
                stickyFooter: .init(stack: footer, layout: .splitTrailing),
                background: .color(.init(light: .hex("#FFFFFF")))
            ))
            let window = self.makeWindow(viewModel: viewModel, size: size)
            defer { window.isHidden = true }
            let scrollViews = self.scrollViews(in: window).filter {
                $0.convert($0.bounds, to: window).midX > size.width / 2
            }
            if let expectedAxis {
                let scrollView = try XCTUnwrap(scrollViews.first)
                XCTAssertEqual(scrollView.contentSize.height > scrollView.bounds.height, expectedAxis == .vertical)
                XCTAssertEqual(scrollView.contentSize.width > scrollView.bounds.width, expectedAxis == .horizontal)
            } else {
                XCTAssertTrue(scrollViews.isEmpty)
            }
        }
    }

    @MainActor
    private func makeWindow(
        viewModel: RootViewModel,
        size: CGSize,
        layoutDirection: LayoutDirection = .leftToRight
    ) -> UIWindow {
        let view = PaywallsV2LayoutFixtures.makeRootView(viewModel: viewModel, size: size)
            .environment(\.layoutDirection, layoutDirection)
            .ignoresSafeArea()
        return self.makeWindow(view: view, size: size)
    }

    @MainActor
    private func makeWindow(
        view: some View,
        size: CGSize,
        additionalSafeAreaInsets: UIEdgeInsets = .zero
    ) -> UIWindow {
        let controller = UIHostingController(rootView: view)
        controller.additionalSafeAreaInsets = additionalSafeAreaInsets
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        window.layoutIfNeeded()
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        return window
    }

    @MainActor
    private func scrollViews(in view: UIView) -> [UIScrollView] {
        return (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap { self.scrollViews(in: $0) }
    }

    private func assertRedPixel(_ image: UIImage, column: Int, row: Int) throws {
        try self.assertPixel(image, column: column, row: row, expected: [255, 0, 0])
    }

    private func assertPixel(_ image: UIImage, column: Int, row: Int, expected: [UInt8]) throws {
        let cgImage = try XCTUnwrap(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: cgImage.width * cgImage.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: cgImage.width, height: cgImage.height, bitsPerComponent: 8,
            bytesPerRow: cgImage.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        let offset = (row * cgImage.width + column) * 4
        XCTAssertEqual(Array(pixels[offset..<(offset + 3)]), expected, "Pixel at \(column), \(row)")
    }
    #endif

    private func decode(_ json: String) throws -> Footer {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let stack = try JSONEncoder().encode(PaywallComponent.StackComponent(components: []))
        let stackJSON = try XCTUnwrap(String(data: stack, encoding: .utf8))
        let payload = json.replacingOccurrences(of: #"{"type":"stack","components":[]}"#, with: stackJSON)
        return try decoder.decode(Footer.self, from: Data(payload.utf8))
    }
}

#endif
