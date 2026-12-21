//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WorkflowPaywallTransitionTests.swift

import Nimble
@_spi(Internal) @testable import RevenueCat
@_spi(Internal) @testable import RevenueCatUI
import SwiftUI
import XCTest

#if !os(tvOS)

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class WorkflowPaywallTransitionTests: TestCase {

    private static func transitionGeometry(width: CGFloat, scale: CGFloat) -> WorkflowTransitionGeometry {
        return WorkflowTransitionGeometry(
            size: CGSize(width: width, height: 640),
            safeAreaInsets: .init(),
            displayScale: scale
        )
    }

    func testTransitionStateStartsWithoutOutgoingPage() {
        let state = WorkflowPageTransitionState(currentPage: "step_1")

        expect(state.currentPage) == "step_1"
        expect(state.outgoingPage).to(beNil())
        expect(state.isTransitioning) == false
        expect(state.progress) == 1
    }

    func testForwardTransitionKeepsOutgoingPageOnTopWhileItSlidesLeft() {
        var state = WorkflowPageTransitionState(currentPage: "step_1")

        let geometry = Self.transitionGeometry(width: 320, scale: 2)
        state.beginTransition(to: "step_2", direction: .forward)

        expect(state.currentPage) == "step_2"
        expect(state.outgoingPage) == "step_1"
        expect(state.progress) == 0
        expect(state.translation(for: .current, geometry: geometry).offset) == 320
        expect(state.translation(for: .outgoing, geometry: geometry).offset) == 0
        expect(state.zIndex(for: .current)) == 0
        expect(state.zIndex(for: .outgoing)) == 1
        expect(state.headerButtonOpacity(for: .current)) == 0
        expect(state.headerButtonOpacity(for: .outgoing)) == 1

        state.advanceAnimation()

        expect(state.translation(for: .current, geometry: geometry).offset) == 0
        expect(state.translation(for: .outgoing, geometry: geometry).offset) == -320
        expect(state.headerButtonOpacity(for: .current)) == 1
        expect(state.headerButtonOpacity(for: .outgoing)) == 0
    }

    func testBackTransitionKeepsOutgoingPageOnTopWhileItSlidesRight() {
        var state = WorkflowPageTransitionState(currentPage: "step_2")

        let geometry = Self.transitionGeometry(width: 320, scale: 2)
        state.beginTransition(to: "step_1", direction: .back)

        expect(state.currentPage) == "step_1"
        expect(state.outgoingPage) == "step_2"
        expect(state.translation(for: .current, geometry: geometry).offset) == -320
        expect(state.translation(for: .outgoing, geometry: geometry).offset) == 0
        expect(state.zIndex(for: .current)) == 0
        expect(state.zIndex(for: .outgoing)) == 1
        expect(state.headerButtonOpacity(for: .current)) == 0
        expect(state.headerButtonOpacity(for: .outgoing)) == 1

        state.advanceAnimation()

        expect(state.translation(for: .current, geometry: geometry).offset) == 0
        expect(state.translation(for: .outgoing, geometry: geometry).offset) == 320
        expect(state.headerButtonOpacity(for: .current)) == 1
        expect(state.headerButtonOpacity(for: .outgoing)) == 0
    }

    func testSlidingPagesMeetOnTheSamePixelAtFractionalOffsets() {
        let screens: [(width: CGFloat, scale: CGFloat)] = [(393, 1), (375, 2), (375, 3), (393, 3), (402, 3), (466, 3)]
        let directions: [WorkflowPageTransitionState<String>.Direction] = [.forward, .back]

        for (width, scale) in screens {
            let geometry = Self.transitionGeometry(width: width, scale: scale)
            for direction in directions {
                var state = WorkflowPageTransitionState(currentPage: "step_1")
                state.beginTransition(to: "step_2", direction: direction)
                let spacing = direction == .forward ? width : -width
                var incoming = state.translation(for: .current, geometry: geometry)
                var outgoing = state.translation(for: .outgoing, geometry: geometry)

                // The two offsets used to round to different pixels at 7%, 14% and 7/12.
                for progress: CGFloat in [0, 0.07, 0.14, 0.25, 0.5, 7.0 / 12.0, 0.75, 1] {
                    incoming.animatableData = progress
                    outgoing.animatableData = progress
                    let currentX = incoming.effectValue(size: geometry.size).m31
                    let outgoingX = outgoing.effectValue(size: geometry.size).m31
                    let context = "\(direction) at \(progress), width \(width), scale \(scale)"

                    XCTAssertEqual(currentX - outgoingX, spacing, accuracy: 0.0001, context)
                    XCTAssertEqual(outgoingX, -spacing * progress, accuracy: 0.5 / scale + 0.0001, context)
                    XCTAssertEqual(outgoingX * scale, (outgoingX * scale).rounded(), accuracy: 0.0001, context)
                }
            }
        }
    }

    func testChildTransitionsAreSuppressedOnlyDuringPageTransitions() {
        var environment = EnvironmentValues()
        XCTAssertFalse(environment.shouldSuppressChildTransitions)

        environment.workflowRenderingContext = WorkflowRenderingContext(
            pageTransition: .init(pageOffset: 0, headerButtonOpacity: 1, isTransitioning: true)
        )
        XCTAssertTrue(environment.shouldSuppressChildTransitions)

        environment.workflowRenderingContext = .identity
        XCTAssertFalse(environment.shouldSuppressChildTransitions)
    }

    func testCompletingTransitionDropsOutgoingPage() {
        var state = WorkflowPageTransitionState(currentPage: "step_1")

        state.beginTransition(to: "step_2", direction: .forward)
        state.advanceAnimation()
        state.completeTransition()

        expect(state.currentPage) == "step_2"
        expect(state.outgoingPage).to(beNil())
        expect(state.isTransitioning) == false
        expect(state.progress) == 1
    }

    func testInvalidTargetSkipsAnimationAndClearsTheCurrentPage() {
        var state = WorkflowPageTransitionState(currentPage: "step_1")

        state.beginTransition(to: nil, direction: .forward)

        expect(state.currentPage).to(beNil())
        expect(state.outgoingPage).to(beNil())
        expect(state.isTransitioning) == false
        expect(state.progress) == 1
    }

}

#endif // !os(tvOS)

// MARK: - Landscape safe area

#if canImport(UIKit) && !os(tvOS) && !os(watchOS) && !os(macOS)

/// A workflow paywall must paint all the way to the screen edges in landscape, where the device
/// reports left and right safe area insets (both are 0 in portrait). The same screen rendered
/// without the workflow container is the control.
@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
final class WorkflowLandscapeSafeAreaTests: TestCase, WorkflowPaywallTestFixtures {

    /// iPhone 14 Pro Max in landscape: 932x430pt.
    fileprivate enum Landscape {
        static let size = CGSize(width: 932, height: 430)
        /// Both sides inset by the same amount.
        static let symmetricSafeArea = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)
        /// Only one side inset. A mask that just widens and centres passes the symmetric case but
        /// still cuts off half the inset here.
        static let asymmetricSafeArea = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 0)
        /// Top and bottom insets, to cover the vertical half of the mask.
        static let verticalSafeArea = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }

    /// The fixture screen's root background: `#220000ff`.
    fileprivate static let backgroundColor = PixelColor(red: 0x22, green: 0x00, blue: 0x00)

    /// Sliding by only `size.width` leaves part of the off-screen page inside the clip mask, so a
    /// strip of the wrong page shows at the edge while the animation runs. Both roles and both
    /// directions, since each is a separate call into the same offset code.
    func testTransitionedPageSlidesFarEnoughToClearTheClipMask() {
        let directions: [WorkflowPageTransitionState<String>.Direction] = [.forward, .back]

        for safeArea in [Landscape.symmetricSafeArea, Landscape.asymmetricSafeArea] {
            for direction in directions {
                let geometry = Self.geometry(safeArea: safeArea)

                // The incoming page starts one full width out (progress 0); the outgoing page ends
                // one full width out (progress 1). Each is the moment that page is fully off-screen.
                var incoming = WorkflowPageTransitionState<String>(currentPage: "step_a")
                incoming.beginTransition(to: "step_b", direction: direction)

                var outgoing = incoming
                outgoing.advanceAnimation()

                let offsets = [
                    ("current", incoming.translation(for: .current, geometry: geometry).offset),
                    ("outgoing", outgoing.translation(for: .outgoing, geometry: geometry).offset)
                ]

                for (role, offset) in offsets {
                    expect(abs(offset)).to(
                        beGreaterThanOrEqualTo(geometry.screenWidth),
                        description: "\(role) page slid by \(offset) still overlaps the clip mask "
                            + "(direction \(direction), insets \(safeArea))"
                    )
                }
            }
        }
    }

    /// The safe-area box the pages lay out in, plus the insets, must add back up to the screen.
    func testTransitionWidthIsTheFullScreenWidth() {
        for safeArea in [Landscape.symmetricSafeArea, Landscape.asymmetricSafeArea] {
            expect(Self.geometry(safeArea: safeArea).screenWidth) == Landscape.size.width
        }
    }

    func testParkedPageDoesNotAnimateDuringASlide() {
        let geometry = Self.geometry(safeArea: Landscape.symmetricSafeArea)
        var transitionState = WorkflowPageTransitionState<String>(currentPage: "step_a")
        transitionState.beginTransition(to: "step_b", direction: .forward)

        let start = transitionState.translation(for: .current, geometry: geometry, isHidden: true)
        transitionState.advanceAnimation()
        let end = transitionState.translation(for: .current, geometry: geometry, isHidden: true)

        XCTAssertEqual(start.offset, 0)
        XCTAssertEqual(end.offset, 0)
        XCTAssertEqual(start.animatableData, end.animatableData)
    }

    @MainActor
    func testSlidingPagesMeetHalfwayWithAsymmetricSafeArea() throws {
        let safeArea = Landscape.asymmetricSafeArea
        let geometry = Self.geometry(safeArea: safeArea)
        // The incoming background must still extend into its leading safe area halfway across
        // the screen. Otherwise the white window shows through between the two pages.
        let pages = Self.slidingPages(geometry: geometry, direction: .forward, progress: 0.5)
        let image = try Self.renderInLandscape(pages, safeArea: safeArea)
        let pixels = try PixelSampler(image: image)
        let blue = PixelColor(red: 0, green: 0, blue: 255)
        for column in 0..<pixels.width {
            let expected = column < pixels.width / 2 ? blue : Self.backgroundColor
            let actual = try pixels.color(column: column, row: pixels.height / 2)
            guard actual == expected else {
                XCTFail("Column \(column) was \(actual), expected \(expected)")
                return
            }
        }
    }

    /// Renders every step of a slide at the device's scale. Each pixel across the screen has to
    /// belong to one of the two pages: white is a gap, any other colour is a seam where both pages
    /// only partly cover a pixel. Covers the wide gap from side insets and the one-pixel seam from
    /// fractional offsets, whatever part of the page causes them.
    @MainActor
    func testSlidingPagesNeverShowAGapOrSeam() throws {
        let screens: [(name: String, width: CGFloat, safeArea: UIEdgeInsets, scale: CGFloat)] = [
            ("iPhone 17 portrait", 402, .zero, 3),
            ("2x portrait", 375, .zero, 2),
            ("landscape", Landscape.size.width, Landscape.symmetricSafeArea, 3),
            ("landscape, one side inset", Landscape.size.width, Landscape.asymmetricSafeArea, 3)
        ]
        let directions: [WorkflowPageTransitionState<String>.Direction] = [.forward, .back]
        // Only a horizontal strip matters, so keep the window short to render fast. Much shorter
        // and the hosting controller draws nothing.
        let height: CGFloat = 200
        let outgoingColor = PixelColor(red: 0, green: 0, blue: 255)
        let pageColors = [outgoingColor, Self.backgroundColor]

        for screen in screens {
            let size = CGSize(width: screen.width, height: height)
            let geometry = WorkflowTransitionGeometry(
                size: CGSize(width: screen.width - screen.safeArea.left - screen.safeArea.right, height: height),
                safeAreaInsets: EdgeInsets(
                    top: 0,
                    leading: screen.safeArea.left,
                    bottom: 0,
                    trailing: screen.safeArea.right
                ),
                displayScale: screen.scale
            )
            let safeArea = UIEdgeInsets(top: 0, left: screen.safeArea.left, bottom: 0, right: screen.safeArea.right)

            for direction in directions {
                for step in 0...100 {
                    let progress = CGFloat(step) / 100
                    let pages = Self.slidingPages(geometry: geometry, direction: direction, progress: progress)
                    let image = try Self.render(pages, size: size, safeArea: safeArea, scale: screen.scale) {
                        pageColors.contains($0)
                    }
                    let pixels = try PixelSampler(image: image)
                    for column in 0..<pixels.width {
                        let actual = try pixels.color(column: column, row: pixels.height / 2)
                        guard pageColors.contains(actual) else {
                            XCTFail("\(screen.name), \(direction) at \(progress): pixel \(column) was \(actual)")
                            break
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testWorkflowPageBackgroundReachesHorizontalScreenEdgesInLandscape() throws {
        try Self.expectBackgroundAtEdges(
            of: try Self.renderWorkflowInLandscape(safeArea: Landscape.symmetricSafeArea),
            axis: .horizontal,
            label: "workflow, symmetric insets"
        )
    }

    @MainActor
    func testWorkflowPageBackgroundReachesHorizontalScreenEdgesWithAsymmetricLandscapeInsets() throws {
        try Self.expectBackgroundAtEdges(
            of: try Self.renderWorkflowInLandscape(safeArea: Landscape.asymmetricSafeArea),
            axis: .horizontal,
            label: "workflow, asymmetric insets"
        )
    }

    /// A frame from the middle of an animation. The page carries `isTransitioning`, which used to
    /// stop backgrounds painting sideways into the safe areas for as long as a transition ran.
    @MainActor
    func testWorkflowPageBackgroundReachesHorizontalScreenEdgesWhileTransitioning() throws {
        try Self.expectBackgroundAtEdges(
            of: try Self.renderScreenInLandscape(isTransitioning: true),
            axis: .horizontal,
            label: "workflow, mid-transition"
        )
    }

    @MainActor
    func testEnteringWorkflowHeaderClearsSplitFooter() async throws {
        try await self.assertSplitFooterClearsWorkflowHeader(leaving: false)
    }

    @MainActor
    func testLeavingWorkflowHeaderClearsSplitFooter() async throws {
        try await self.assertSplitFooterClearsWorkflowHeader(leaving: true)
    }

    @MainActor
    private func assertSplitFooterClearsWorkflowHeader(leaving: Bool) async throws {
        let animationsWereEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(true)
        defer { UIView.setAnimationsEnabled(animationsWereEnabled) }

        let coordinator = NativePaywallCloseCoordinator()
        let bridge = PaywallPresentationBridge()
        let workflow = try Self.makeContext(
            singleStepFallbackId: "step_terminal",
            initialScreenJSON: Self.splitFooterScreenJSON(hasHeader: leaving),
            initialStepJSON: Self.workflowStepJSON(
                id: "step_initial", screenId: "screen_initial", componentId: "continue_button"
            ),
            terminalScreenJSON: Self.splitFooterScreenJSON(hasHeader: !leaving)
        )
        let view = WorkflowPaywallView(
            context: workflow, purchaseHandler: .mock(),
            introEligibilityChecker: .producing(eligibility: .eligible),
            showZeroDecimalPlacePrices: false, displayCloseButton: false, promoOfferCache: nil,
            onDismiss: { XCTFail("The button should advance the workflow") }, presentationBridge: bridge
        )
        .environment(\.nativePaywallCloseEnabled, true)
        .environment(\.nativePaywallCloseCoordinator, coordinator)
        .environment(\.colorScheme, .light)

        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(origin: .zero, size: Landscape.size))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        await expect(coordinator.action(for: .close)?.isEnabled).toEventually(equal(true))
        try await XCTUnwrap(coordinator.action(for: .close)).perform()

        let footerPixels = try await Self.footerPixelsWhileWorkflowHeaderIsVisible(in: window, coordinator: coordinator)
        XCTAssertFalse(footerPixels.isEmpty, "The test must observe the header during the transition")
        await expect(bridge.displayedOffering?.internalPaywallComponents?.data.id).toEventually(
            equal("screen_terminal")
        )

        XCTExpectFailure("PWENG-1098: A workflow transition header can cover the split footer.") {
            let headerPixelInFooter = footerPixels.first { $0.green > max($0.red, $0.blue) }
            XCTAssertNil(headerPixelInFooter, "The header should stay inside the body column")
        }
    }

    /// The mask grows on all four edges. The other tests use a zero top inset and sample the middle
    /// row, so they would not catch a mistake in the top or bottom growth.
    @MainActor
    func testWorkflowPageBackgroundReachesVerticalScreenEdges() throws {
        try Self.expectBackgroundAtEdges(
            of: try Self.renderWorkflowInLandscape(safeArea: Landscape.verticalSafeArea),
            axis: .vertical,
            label: "workflow, vertical insets"
        )
    }

    /// Control: the same screen without the workflow container, so any difference above belongs to
    /// the container.
    @MainActor
    func testLegacyPaywallBackgroundReachesHorizontalScreenEdgesInLandscape() throws {
        try Self.expectBackgroundAtEdges(
            of: try Self.renderScreenInLandscape(isTransitioning: false),
            axis: .horizontal,
            label: "legacy"
        )
    }

}

@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)
private extension WorkflowLandscapeSafeAreaTests {

    @MainActor
    static func slidingPages(
        geometry: WorkflowTransitionGeometry,
        direction: WorkflowPageTransitionState<String>.Direction,
        progress: CGFloat
    ) -> some View {
        var state = WorkflowPageTransitionState(currentPage: "step_a")
        state.beginTransition(to: "step_b", direction: direction)
        var outgoing = state.translation(for: .outgoing, geometry: geometry)
        var incoming = state.translation(for: .current, geometry: geometry)
        outgoing.animatableData = progress
        incoming.animatableData = progress

        return ZStack {
            Color.clear
                .background(Color(red: 34.0 / 255, green: 0, blue: 0).ignoresSafeArea())
                .workflowPageSlide(geometry: geometry, translation: incoming, isHidden: false)
            Color.clear
                .background(Color(red: 0, green: 0, blue: 1).ignoresSafeArea())
                .workflowPageSlide(geometry: geometry, translation: outgoing, isHidden: false)
        }
    }

    static func splitFooterScreenJSON(hasHeader: Bool) throws -> String {
        let stack = Self.stackJSON(components: "[]")
        let buttonJSON = """
        { "type": "button", "id": "continue_button",
          "action": { "type": "close_workflow", "use_native_if_possible": true },
          "stack": \(stack) }
        """
        let button = try JSONDecoder.default.decode(PaywallComponent.self, from: Data(buttonJSON.utf8))
        let config = PaywallComponentsData.PaywallComponentsConfig(
            stack: .init(components: [button], size: .init(width: .fill, height: .fill)),
            header: hasHeader ? .init(stack: .init(
                components: [],
                size: .init(width: .fill, height: .fixed(120)),
                backgroundColor: .init(light: .hex("#00FF00"))
            )) : nil,
            stickyFooter: .init(
                stack: .init(
                    components: [], size: .init(width: .fill, height: .fill),
                    backgroundColor: .init(light: .hex("#FF0000"))
                ),
                layout: .splitTrailing
            ),
            background: .color(.init(light: .hex("#0000FF")))
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        var screen = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(Self.makeScreenJSON().utf8)
        ) as? [String: Any])
        screen["components_config"] = ["base": try JSONSerialization.jsonObject(with: encoder.encode(config))]
        screen["components_localizations"] = ["en_US": ["continue": "Continue"]]
        return try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: screen), encoding: .utf8))
    }

    @MainActor
    static func footerPixelsWhileWorkflowHeaderIsVisible(
        in window: UIWindow,
        coordinator: NativePaywallCloseCoordinator
    ) async throws -> [PixelColor] {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        var footerPixels: [PixelColor] = []
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            guard coordinator.action(for: .close)?.isEnabled == false else {
                if !footerPixels.isEmpty { break }
                continue
            }
            window.layoutIfNeeded()
            let image = renderer.image { context in window.layer.render(in: context.cgContext) }
            let pixels = try PixelSampler(image: image)
            let bodyPixel = try pixels.color(column: pixels.width / 4, row: 60)
            if bodyPixel.green > max(bodyPixel.red, bodyPixel.blue) {
                footerPixels.append(try pixels.color(column: pixels.width * 3 / 4, row: 60))
            }
        }
        return footerPixels
    }

    enum Axis {
        case horizontal
        case vertical

        var edgeNames: (String, String) {
            switch self {
            case .horizontal: return ("left", "right")
            case .vertical: return ("top", "bottom")
            }
        }
    }

    /// Samples both edges along `axis`, halfway along the other one. Both have to be the paywall's
    /// background; anything else means it stopped at the safe area and the view behind shows.
    static func expectBackgroundAtEdges(of image: UIImage, axis: Axis, label: String) throws {
        let expected = Self.backgroundColor
        let pixels = try PixelSampler(image: image)
        let midColumn = pixels.width / 2
        let midRow = pixels.height / 2

        let (first, second): (PixelColor, PixelColor)
        switch axis {
        case .horizontal:
            first = try pixels.color(column: 0, row: midRow)
            second = try pixels.color(column: pixels.width - 1, row: midRow)
        case .vertical:
            first = try pixels.color(column: midColumn, row: 0)
            second = try pixels.color(column: midColumn, row: pixels.height - 1)
        }

        let (firstName, secondName) = axis.edgeNames
        for (edge, color) in [(firstName, first), (secondName, second)] {
            expect(color).to(
                equal(expected),
                description: "\(label): \(edge) edge pixel is \(color), expected the paywall "
                    + "background \(expected). It does not reach the \(edge) screen edge."
            )
        }
    }

    /// Matches what the real `GeometryReader` reports: `size` is the safe-area box, not the screen,
    /// so the insets come off it. Using the full screen size here would make `screenWidth` bigger
    /// than any real device.
    static func geometry(safeArea: UIEdgeInsets) -> WorkflowTransitionGeometry {
        return .init(
            size: CGSize(
                width: Landscape.size.width - safeArea.left - safeArea.right,
                height: Landscape.size.height - safeArea.top - safeArea.bottom
            ),
            safeAreaInsets: EdgeInsets(
                top: safeArea.top,
                leading: safeArea.left,
                bottom: safeArea.bottom,
                trailing: safeArea.right
            ),
            displayScale: 3
        )
    }

    /// The fixture screen without the workflow container, optionally with the transition flag set.
    @MainActor
    static func renderScreenInLandscape(isTransitioning: Bool) throws -> UIImage {
        let context = try Self.makeLandscapeContext()
        let screen = try XCTUnwrap(context.workflow.screens[Self.landscapeScreenId])
        let offering = try XCTUnwrap(context.offering(for: screen.offeringIdentifier))

        return try Self.renderInLandscape(
            PaywallsV2View(
                paywallComponents: WorkflowScreenMapper.toPaywallComponents(
                    screen: screen,
                    uiConfig: context.uiConfig
                ),
                offering: offering,
                purchaseHandler: .mock(),
                introEligibilityChecker: .producing(eligibility: .eligible),
                showZeroDecimalPlacePrices: false,
                onDismiss: {},
                failedToLoadFont: { _ in },
                colorScheme: .light
            )
            .environment(
                \.workflowRenderingContext,
                WorkflowRenderingContext(
                    pageTransition: .init(
                        pageOffset: 0,
                        headerButtonOpacity: 1,
                        isTransitioning: isTransitioning
                    )
                )
            ),
            safeArea: Landscape.symmetricSafeArea
        )
    }

    @MainActor
    static func renderWorkflowInLandscape(safeArea: UIEdgeInsets) throws -> UIImage {
        let context = try Self.makeLandscapeContext()

        return try Self.renderInLandscape(
            WorkflowPaywallView(
                context: context,
                purchaseHandler: .mock(),
                introEligibilityChecker: .producing(eligibility: .eligible),
                showZeroDecimalPlacePrices: false,
                displayCloseButton: false,
                promoOfferCache: nil,
                onDismiss: {}
            ),
            safeArea: safeArea
        )
    }

    /// Puts `view` in a landscape-sized window with the given safe area insets and draws it at
    /// scale 1, so one pixel is one point.
    @MainActor
    static func renderInLandscape(_ view: some View, safeArea: UIEdgeInsets) throws -> UIImage {
        return try Self.render(view, size: Landscape.size, safeArea: safeArea, scale: 1) {
            $0 == Self.backgroundColor
        }
    }

    /// Puts `view` in a window of `size` with the given safe area insets and draws it at `scale`.
    /// `isDrawn` is checked on the centre pixel to tell when the view has rendered.
    @MainActor
    static func render(
        _ view: some View,
        size: CGSize,
        safeArea: UIEdgeInsets,
        scale: CGFloat,
        isDrawn: (PixelColor) -> Bool
    ) throws -> UIImage {
        UIView.setAnimationsEnabled(false)

        let controller = UIHostingController(rootView: view)
        controller.additionalSafeAreaInsets = safeArea
        // White stands in for whatever would be behind the paywall, so anything it fails to cover
        // reads as white instead of as a see-through pixel.
        controller.view.backgroundColor = .white

        // This target has no host application, so there is no scene to attach to. That is fine for
        // `layer.render(in:)`, which does not need the window on screen.
        let window = UIWindow(frame: .init(origin: .zero, size: size))
        window.isHidden = false
        window.backgroundColor = .white
        window.rootViewController = controller
        window.makeKeyAndVisible()

        controller.view.frame = window.bounds
        window.setNeedsLayout()
        window.layoutIfNeeded()
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = scale
        let render = {
            // `layer.render(in:)` rather than `drawHierarchy(in:afterScreenUpdates:)`: the latter
            // needs the window genuinely on screen and yields an all-black image under XCTest.
            UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
                window.layer.render(in: context.cgContext)
            }
        }

        // Run the loop until the paywall has drawn instead of sleeping a fixed time: it usually
        // settles in a few frames.
        var image = render()
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline,
              (try? PixelSampler(image: image).color(
                  column: Int(size.width * scale / 2),
                  row: Int(size.height * scale / 2)
              )).map(isDrawn) != true {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            image = render()
        }

        window.rootViewController = nil
        window.resignKey()
        window.isHidden = true

        return image
    }

    /// The screen id `makeContext` gives the workflow's first step.
    static let landscapeScreenId = "screen_initial"

    /// A workflow whose first screen is a flat `#220000ff` stack that fills the screen, so edge
    /// pixels are easy to check.
    static func makeLandscapeContext() throws -> WorkflowContext {
        return try Self.makeContext(singleStepFallbackId: nil)
    }

}

private struct PixelColor: Equatable, CustomStringConvertible {

    let red: UInt8
    let green: UInt8
    let blue: UInt8

    var description: String {
        return String(format: "#%02X%02X%02X", self.red, self.green, self.blue)
    }

}

/// Reads the raw pixels of a rendered image so single coordinates can be checked.
private struct PixelSampler {

    let width: Int
    let height: Int

    private let bytesPerRow: Int
    private let bytes: [UInt8]

    init(image: UIImage) throws {
        let cgImage = try XCTUnwrap(image.cgImage)
        self.width = cgImage.width
        self.height = cgImage.height
        self.bytesPerRow = cgImage.width * 4

        var buffer = [UInt8](repeating: 0, count: cgImage.width * 4 * cgImage.height)
        let context = try XCTUnwrap(
            CGContext(
                data: &buffer,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(
            cgImage,
            in: .init(origin: .zero, size: .init(width: cgImage.width, height: cgImage.height))
        )
        self.bytes = buffer
    }

    func color(column: Int, row: Int) throws -> PixelColor {
        guard column >= 0, column < self.width, row >= 0, row < self.height else {
            throw XCTSkip("Pixel (\(column), \(row)) is outside the \(self.width)x\(self.height) render.")
        }

        let offset = row * self.bytesPerRow + column * 4
        return .init(
            red: self.bytes[offset],
            green: self.bytes[offset + 1],
            blue: self.bytes[offset + 2]
        )
    }

}

#endif
