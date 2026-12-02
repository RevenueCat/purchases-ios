//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  Licensed under the MIT License (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      https://opensource.org/licenses/MIT
//
//  WebViewScrollGestureArbitrationTests.swift
//
//  Created by Antonio Pallares.

@testable import RevenueCatUI
import XCTest

#if os(iOS)

import UIKit
import WebKit

@available(iOS 15.0, *)
final class WebViewScrollGestureArbitrationTests: TestCase {

    // Mirrors Android's `DragGestureArbitrationTest` touch-slop value.
    private let slop: CGFloat = 8

    // MARK: - Decision: every drag direction against every set of scrollable directions

    func testEveryDragDirectionAgainstEverySetOfScrollableDirections() {
        // Finger drags and the direction the content needs for each.
        let drags: [(drag: CGSize, needed: WebContentDirections)] = [
            (CGSize(width: 0, height: -50), .down),
            (CGSize(width: 0, height: 50), .up),
            (CGSize(width: -50, height: 0), .right),
            (CGSize(width: 50, height: 0), .left)
        ]
        for rawValue in 0..<16 {
            let scrollable = WebContentDirections(rawValue: rawValue)
            for (drag, needed) in drags {
                let expected: WebViewGestureOutcome = scrollable.contains(needed) ? .own : .release
                XCTAssertEqual(
                    self.outcome(drag: drag, pageClaims: [], scrollable: scrollable),
                    expected,
                    "scrollable=\(rawValue) drag=\(drag)"
                )
            }
        }
    }

    func testEveryDragDirectionAgainstEverySetOfPageClaims() {
        let drags: [(drag: CGSize, needed: WebContentDirections)] = [
            (CGSize(width: 0, height: -50), .down),
            (CGSize(width: 0, height: 50), .up),
            (CGSize(width: -50, height: 0), .right),
            (CGSize(width: 50, height: 0), .left)
        ]
        for rawValue in 0..<16 {
            let claims = WebContentDirections(rawValue: rawValue)
            for (drag, needed) in drags {
                let expected: WebViewGestureOutcome = claims.contains(needed) ? .own : .release
                XCTAssertEqual(
                    self.outcome(drag: drag, pageClaims: claims, scrollable: []),
                    expected,
                    "claims=\(rawValue) drag=\(drag)"
                )
            }
        }
    }

    // MARK: - Decision: page claims

    func testPageKeepingEveryDirectionOwnsRightAwayEvenWithinTouchSlop() {
        XCTAssertEqual(self.outcome(drag: .zero, pageClaims: .all, scrollable: []), .own)
        XCTAssertEqual(self.outcome(drag: CGSize(width: 0, height: 3), pageClaims: .all, scrollable: []), .own)
    }

    func testScrollersMovableEveryWayStillWaitForTheDragDirection() {
        // Unlike a page that keeps every drag, a two-way scroller in its middle only owns once the drag has
        // a direction. Its decision is the same either way, but it doesn't block the paywall for a tap.
        XCTAssertEqual(self.outcome(drag: CGSize(width: 2, height: 2), pageClaims: [], scrollable: .all), .pending)
    }

    // MARK: - Decision: touch slop and axis choice

    func testNoMovementStaysPending() {
        XCTAssertEqual(self.outcome(drag: .zero, pageClaims: [], scrollable: []), .pending)
    }

    func testMovementJustBelowTheSlopStaysPending() {
        let drag = CGSize(width: 0, height: -(self.slop - 0.1))
        XCTAssertEqual(self.outcome(drag: drag, pageClaims: [], scrollable: .down), .pending)
    }

    func testMovementExactlyAtTheSlopDecides() {
        let drag = CGSize(width: 0, height: -self.slop)
        XCTAssertEqual(self.outcome(drag: drag, pageClaims: [], scrollable: .down), .own)
        XCTAssertEqual(self.outcome(drag: drag, pageClaims: [], scrollable: []), .release)
    }

    func testAnExactDiagonalCountsAsVertical() {
        XCTAssertEqual(WebContentDirections.needed(forFingerDrag: CGSize(width: -20, height: -20)), .down)
        XCTAssertEqual(self.outcome(drag: CGSize(width: -20, height: -20), pageClaims: [], scrollable: .right),
                       .release)
    }

    func testAlmostDiagonalDragsUseTheLargerAxis() {
        XCTAssertEqual(WebContentDirections.needed(forFingerDrag: CGSize(width: -21, height: -20)), .right)
        XCTAssertEqual(WebContentDirections.needed(forFingerDrag: CGSize(width: -20, height: -21)), .down)
    }

    // MARK: - Decision: waiting for the probe

    func testMissingVerdictWaitsWhenNothingCanScroll() {
        // A page that pans content itself may still claim the drag, so don't hand it to the paywall yet.
        XCTAssertEqual(self.outcome(drag: CGSize(width: 0, height: -50), pageClaims: nil, scrollable: []), .pending)
    }

    func testMissingVerdictDoesNotDelayAScrollerThatCanMove() {
        XCTAssertEqual(self.outcome(drag: CGSize(width: 0, height: -50), pageClaims: nil, scrollable: .down), .own)
    }

    func testMissingVerdictAfterTheTimeoutHandsTheDragToThePaywall() {
        XCTAssertEqual(
            webViewGestureOutcome(
                drag: CGSize(width: 0, height: -50),
                touchSlop: self.slop,
                pageClaims: nil,
                verdictTimedOut: true,
                scrollableDirections: []
            ),
            .release
        )
    }

    func testEmptyVerdictIsNotTheSameAsNoVerdict() {
        XCTAssertEqual(self.outcome(drag: CGSize(width: 0, height: -50), pageClaims: [], scrollable: []), .release)
        XCTAssertEqual(self.outcome(drag: CGSize(width: 0, height: -50), pageClaims: nil, scrollable: []), .pending)
    }

    // MARK: - Native scroll view directions

    @MainActor
    func testScrollViewDirectionsAtItsEdgesAndMiddle() {
        let scrollView = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))

        scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertEqual(scrollView.scrollableDirections, .down)
        scrollView.contentOffset = CGPoint(x: 0, y: 100)
        XCTAssertEqual(scrollView.scrollableDirections, [.up, .down])
        scrollView.contentOffset = CGPoint(x: 0, y: 200)
        XCTAssertEqual(scrollView.scrollableDirections, .up)
    }

    @MainActor
    func testScrollViewDirectionsJustInsideAndJustOutsideTheTolerance() {
        let scrollView = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))

        scrollView.contentOffset = CGPoint(x: 0, y: 199.6)
        XCTAssertEqual(scrollView.scrollableDirections, .up, "Within half a point of the end counts as the end")
        scrollView.contentOffset = CGPoint(x: 0, y: 199.4)
        XCTAssertEqual(scrollView.scrollableDirections, [.up, .down])
    }

    @MainActor
    func testScrollViewBouncingPastAnEdgeCanOnlyMoveBack() {
        let scrollView = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))

        scrollView.contentOffset = CGPoint(x: 0, y: -30)
        XCTAssertEqual(scrollView.scrollableDirections, .down, "Bouncing past the top")
        scrollView.contentOffset = CGPoint(x: 0, y: 230)
        XCTAssertEqual(scrollView.scrollableDirections, .up, "Bouncing past the bottom")
    }

    @MainActor
    func testScrollViewThatFitsOrOverflowsByLessThanHalfAPointCannotMove() {
        XCTAssertEqual(self.makeScrollView(contentSize: CGSize(width: 300, height: 200)).scrollableDirections, [])
        XCTAssertEqual(self.makeScrollView(contentSize: CGSize(width: 300, height: 200.4)).scrollableDirections, [])
        XCTAssertEqual(self.makeScrollView(contentSize: CGSize(width: 100, height: 50)).scrollableDirections, [])
    }

    @MainActor
    func testScrollViewMovingBothWays() {
        let scrollView = self.makeScrollView(contentSize: CGSize(width: 900, height: 900))
        scrollView.contentOffset = CGPoint(x: 300, y: 300)

        XCTAssertEqual(scrollView.scrollableDirections, .all)
    }

    @MainActor
    func testScrollViewDirectionsIncludeTheContentInsets() {
        let scrollView = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))
        scrollView.contentInset = UIEdgeInsets(top: 40, left: 0, bottom: 40, right: 0)

        scrollView.contentOffset = CGPoint(x: 0, y: -40)
        XCTAssertEqual(scrollView.scrollableDirections, .down)
        scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertEqual(scrollView.scrollableDirections, [.up, .down])
        scrollView.contentOffset = CGPoint(x: 0, y: 240)
        XCTAssertEqual(scrollView.scrollableDirections, .up)
    }

    // MARK: - Recognizer: inner scroll views under the finger

    @MainActor
    func testInnerScrollViewThatCanMoveOwnsTheDrag() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        inner.contentOffset = CGPoint(x: 0, y: 100)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.evaluate()

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    @MainActor
    func testInnerScrollViewAtItsEdgeHandsANewDragToThePaywall() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        inner.contentOffset = CGPoint(x: 0, y: 200) // at the end
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .release)
    }

    @MainActor
    func testNestedScrollViewsOwnTheDragIfEitherCanMove() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        inner.contentOffset = CGPoint(x: 0, y: 200) // inner at its end
        let outer = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))
        outer.contentOffset = CGPoint(x: 0, y: 0) // outer can still move down
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner, outer])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.evaluate()

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    @MainActor
    func testOuterListAroundACarouselDoesNotGetADragFromAListInsideIt() {
        // A list at its end, in a carousel card, in an outer list that can still move. WebKit passes the
        // drag only to the carousel, which can't move vertically, so the paywall gets it.
        let (recognizer, outer) = self.makeRecognizerWithInnerScrollView()
        let carousel = self.makeScrollView(contentSize: CGSize(width: 900, height: 200))
        let inner = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))
        inner.contentOffset = CGPoint(x: 0, y: 200) // at its end
        outer.addSubview(carousel)
        carousel.addSubview(inner)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [outer, carousel, inner])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .release)
    }

    @MainActor
    func testVerticalDragOnACarouselReadsTheListAroundIt() {
        let (recognizer, outer) = self.makeRecognizerWithInnerScrollView()
        let carousel = self.makeScrollView(contentSize: CGSize(width: 900, height: 200))
        outer.addSubview(carousel)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [carousel, outer])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.evaluate()

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    // MARK: - Recognizer: the probe verdict

    @MainActor
    func testProbeVerdictIsIgnoredWhenNoSequenceIsBeingTracked() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())

        recognizer.applyProbeVerdict(self.verdict(claims: .all))

        XCTAssertFalse(recognizer.decided)
        XCTAssertNil(recognizer.pageClaims)
    }

    @MainActor
    func testVerdictForThisTouchIsApplied() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: CGPoint(x: 20, y: 30))

        recognizer.applyProbeVerdict(self.verdict(claims: .all))

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    @MainActor
    func testVerdictFromAnEarlierTouchIsIgnored() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        let start = Date()
        recognizer.beginSequence(at: CGPoint(x: 20, y: 30), time: start)

        // Gesture A's late verdict: same spot, but it ran before this touch started.
        recognizer.applyProbeVerdict(self.verdict(claims: .all, time: start - 0.3))

        XCTAssertNil(recognizer.pageClaims)
        XCTAssertFalse(recognizer.decided)
    }

    @MainActor
    func testResetClearsTrackingSoLaterVerdictsAreIgnored() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)

        recognizer.reset()
        recognizer.applyProbeVerdict(self.verdict(claims: .all))

        XCTAssertFalse(recognizer.isTracking)
        XCTAssertNil(recognizer.pageClaims)
    }

    @MainActor
    func testVerdictAfterTheDecisionDoesNotChangeIt() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)
        recognizer.latestTranslation = CGSize(width: 0, height: -50)
        recognizer.verdictDidTimeOut()
        XCTAssertEqual(recognizer.committedDecision, .release)

        recognizer.applyProbeVerdict(self.verdict(claims: .all))

        XCTAssertEqual(recognizer.committedDecision, .release)
    }

    @MainActor
    func testSecondVerdictForTheSameTouchIsIgnoredOnceDecided() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)
        recognizer.applyProbeVerdict(self.verdict(claims: .all))

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    @MainActor
    func testVerdictBeforeAnyMovementWaitsForTheDragDirection() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)

        recognizer.applyProbeVerdict(self.verdict(claims: [.left, .right]))

        XCTAssertFalse(recognizer.decided)
        XCTAssertEqual(recognizer.pageClaims, [.left, .right])
    }

    @MainActor
    func testVerdictAfterTheFingerMovedPastTheSlopDecidesRightAway() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)
        recognizer.latestTranslation = CGSize(width: -50, height: 0)
        recognizer.evaluate()
        XCTAssertFalse(recognizer.decided, "Nothing can scroll, so it waits for the verdict")

        recognizer.applyProbeVerdict(self.verdict(claims: [.left, .right]))

        XCTAssertEqual(recognizer.committedDecision, .own)
    }

    @MainActor
    func testNoVerdictInTimeHandsTheDragToThePaywall() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.evaluate()
        XCTAssertFalse(recognizer.decided)

        let decided = self.expectation(description: "decided without a verdict")
        DispatchQueue.main.asyncAfter(deadline: .now() + WebViewScrollOwnershipRecognizer.verdictTimeout + 0.1) {
            XCTAssertEqual(recognizer.committedDecision, .release)
            decided.fulfill()
        }
        self.wait(for: [decided], timeout: 2)
    }

    @MainActor
    func testTimerFromAnEarlierTouchDoesNothing() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: .zero)
        recognizer.latestTranslation = CGSize(width: 0, height: -50)
        recognizer.evaluate() // starts the timer for this touch
        recognizer.reset()
        recognizer.beginSequence(at: .zero) // the next touch, which hasn't moved yet

        let waited = self.expectation(description: "timer fired")
        DispatchQueue.main.asyncAfter(deadline: .now() + WebViewScrollOwnershipRecognizer.verdictTimeout + 0.1) {
            XCTAssertFalse(recognizer.verdictTimedOut)
            XCTAssertFalse(recognizer.decided)
            waited.fulfill()
        }
        self.wait(for: [waited], timeout: 2)
    }

    @MainActor
    func testMalformedMessagesAreIgnored() {
        XCTAssertNil(WebViewGestureProbe.verdict(fromMessageBody: "udlr"))
        XCTAssertNil(WebViewGestureProbe.verdict(fromMessageBody: 42))
        XCTAssertNil(WebViewGestureProbe.verdict(fromMessageBody: ["claims": "udlr"]))
        XCTAssertNil(WebViewGestureProbe.verdict(fromMessageBody: ["claims": 1, "time": 0]))
    }

    func testWellFormedMessageIsRead() {
        let verdict = WebViewGestureProbe.verdict(
            fromMessageBody: ["claims": "lr", "time": 1_700_000_000_000.0]
        )

        XCTAssertEqual(verdict?.claims, [.left, .right])
        XCTAssertEqual(verdict?.time, Date(timeIntervalSince1970: 1_700_000_000))
    }

    // MARK: - Recognizer failure-requirement wiring

    @MainActor
    func testAncestorPaywallScrollViewIsRequiredToFailByTheRecognizer() {
        let scrollView = UIScrollView()
        let webView = WKWebView()
        scrollView.addSubview(webView)
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertTrue(
            recognizer.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: scrollView.panGestureRecognizer)
        )
    }

    @MainActor
    func testWebViewsOwnScrollViewIsNotGated() {
        let webView = WKWebView()
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertFalse(
            recognizer.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: webView.scrollView.panGestureRecognizer)
        )
    }

    @MainActor
    func testScrollViewNotContainingTheWebViewIsNotGated() {
        let unrelatedScrollView = UIScrollView()
        let webView = WKWebView()
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertFalse(
            recognizer.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: unrelatedScrollView.panGestureRecognizer)
        )
    }

    @MainActor
    func testNonPanRecognizerOnAncestorScrollViewIsNotGated() {
        let scrollView = UIScrollView()
        let webView = WKWebView()
        scrollView.addSubview(webView)
        let tap = UITapGestureRecognizer()
        scrollView.addGestureRecognizer(tap)
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertFalse(recognizer.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: tap))
    }

    @MainActor
    func testPanRecognizerOnANonScrollViewIsNotGated() {
        let container = UIView()
        let webView = WKWebView()
        container.addSubview(webView)
        let pan = UIPanGestureRecognizer()
        container.addGestureRecognizer(pan)
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertFalse(recognizer.gestureRecognizer(recognizer, shouldBeRequiredToFailBy: pan))
    }

    @MainActor
    func testRecognizesSimultaneouslyWithOtherRecognizers() {
        let scrollView = UIScrollView()
        let webView = WKWebView()
        scrollView.addSubview(webView)
        let recognizer = WebViewScrollOwnershipRecognizer(webView: webView)

        XCTAssertTrue(
            recognizer.gestureRecognizer(recognizer, shouldRecognizeSimultaneouslyWith: scrollView.panGestureRecognizer)
        )
    }

    // MARK: - Touch-sequence tracking (multi-touch + stale-verdict hardening)

    @MainActor
    func testBeginSequenceInitializesTrackingState() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())

        recognizer.beginSequence(at: CGPoint(x: 4, y: 9))

        XCTAssertTrue(recognizer.isTracking)
        XCTAssertEqual(recognizer.startLocation, CGPoint(x: 4, y: 9))
        XCTAssertFalse(recognizer.decided)
    }

    @MainActor
    func testSecondFingerDoesNotResetAnOngoingSequence() {
        let recognizer = WebViewScrollOwnershipRecognizer(webView: WKWebView())
        recognizer.beginSequence(at: CGPoint(x: 4, y: 9))
        recognizer.decided = true // pretend a verdict already committed

        recognizer.beginSequence(at: CGPoint(x: 40, y: 90)) // a second finger lands mid-gesture

        XCTAssertTrue(recognizer.decided, "A mid-gesture second finger must not clear the decision")
        XCTAssertEqual(
            recognizer.startLocation,
            CGPoint(x: 4, y: 9),
            "startLocation must stay anchored to the first finger"
        )
    }

    // MARK: - Recognizer: stopping inner scroll views on release

    @MainActor
    func testReleaseStopsAnInnerScrollViewThatCannotMoveThatWay() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        let cancels = PanCancellationCounter(inner.panGestureRecognizer)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner])
        // Finger moves down: the content would need to scroll up, but the list is at its top.
        recognizer.latestTranslation = CGSize(width: 0, height: 50)

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .release)
        XCTAssertEqual(cancels.count, 1)
        XCTAssertTrue(inner.panGestureRecognizer.isEnabled)
    }

    @MainActor
    func testReleaseLeavesAnInnerScrollViewThatCanMoveThatWay() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        let cancels = PanCancellationCounter(inner.panGestureRecognizer)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner])
        recognizer.latestTranslation = CGSize(width: 0, height: -50)

        recognizer.stopInnerScrollViews()

        XCTAssertEqual(cancels.count, 0)
    }

    @MainActor
    func testReleaseLeavesScrollViewsThatDontReceiveTheTouch() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        let cancels = PanCancellationCounter(inner.panGestureRecognizer)
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [])
        recognizer.latestTranslation = CGSize(width: 0, height: 50)

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .release)
        XCTAssertEqual(cancels.count, 0)
    }

    @MainActor
    func testReleaseKeepsADisabledInnerScrollViewDisabled() {
        let (recognizer, inner) = self.makeRecognizerWithInnerScrollView()
        inner.panGestureRecognizer.isEnabled = false
        recognizer.beginSequence(at: CGPoint(x: 50, y: 50), innerScrollViews: [inner])
        recognizer.latestTranslation = CGSize(width: 0, height: 50)

        recognizer.applyProbeVerdict(self.verdict(claims: []))

        XCTAssertEqual(recognizer.committedDecision, .release)
        XCTAssertFalse(inner.panGestureRecognizer.isEnabled)
    }

    @MainActor
    func testInnerScrollViewsAreHeldWeakly() {
        let (recognizer, _) = self.makeRecognizerWithInnerScrollView()
        var removed: UIScrollView? = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))
        recognizer.beginSequence(at: .zero, innerScrollViews: [removed!])

        removed = nil

        XCTAssertTrue(recognizer.innerScrollViews.all.isEmpty)
    }

    // MARK: - Probe user script

    func testLetterParsing() {
        XCTAssertEqual(WebViewGestureProbe.directions(fromLetters: ""), [])
        XCTAssertEqual(WebViewGestureProbe.directions(fromLetters: "u"), .up)
        XCTAssertEqual(WebViewGestureProbe.directions(fromLetters: "lr"), [.left, .right])
        XCTAssertEqual(WebViewGestureProbe.directions(fromLetters: "udlr"), .all)
    }

    @MainActor
    func testProbeUserScriptRunsAtDocumentStartOnTheMainFrameOnly() {
        let script = WebViewGestureProbe.userScript

        XCTAssertEqual(script.injectionTime, .atDocumentStart)
        XCTAssertTrue(script.isForMainFrameOnly)
    }

    // MARK: - Helpers

    private func outcome(
        drag: CGSize,
        pageClaims: WebContentDirections?,
        scrollable: WebContentDirections
    ) -> WebViewGestureOutcome {
        webViewGestureOutcome(
            drag: drag,
            touchSlop: self.slop,
            pageClaims: pageClaims,
            verdictTimedOut: false,
            scrollableDirections: scrollable
        )
    }

    private func verdict(
        claims: WebContentDirections,
        time: Date = Date()
    ) -> WebViewGestureProbe.Verdict {
        WebViewGestureProbe.Verdict(claims: claims, time: time)
    }

    /// A 300x200 scroll view, like WebKit's native view for an inner scroller.
    @MainActor
    private func makeScrollView(contentSize: CGSize) -> UIScrollView {
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentSize = contentSize
        return scrollView
    }

    /// A web view whose own scroll view holds a 200pt tall inner scroll view with 400pt of content.
    @MainActor
    private func makeRecognizerWithInnerScrollView() -> (WebViewScrollOwnershipRecognizer, UIScrollView) {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let inner = self.makeScrollView(contentSize: CGSize(width: 300, height: 400))
        webView.scrollView.addSubview(inner)
        return (WebViewScrollOwnershipRecognizer(webView: webView), inner)
    }

}

/// Counts how many times a gesture recognizer was disabled, which is how the recognizer cancels it.
private final class PanCancellationCounter {

    private(set) var count = 0
    private var observation: NSKeyValueObservation?

    init(_ recognizer: UIGestureRecognizer) {
        self.observation = recognizer.observe(\.isEnabled, options: [.new]) { [weak self] _, change in
            if change.newValue == false { self?.count += 1 }
        }
    }

}

#endif
