//
//  Copyright RevenueCat Inc. All Rights Reserved.
//
//  WebViewScrollGestureArbitration.swift
//
//  Created by Antonio Pallares.
//

// A web_view component embedded in a scrollable paywall competes for drag gestures with the paywall
// scroll — on whichever axis the paywall scrolls (vertical for a typical paywall, horizontal for a
// paged/carousel container). iOS resolves nested *native* scroll views on its own (the inner web
// scroll wins when it can scroll), but content that pans via JavaScript — an SVG map with
// `touch-action: none` — is invisible to that arbitration, so a drag
// both pans the content *and* scrolls the paywall ("double scroll").
//
// So each drag gets one owner, picked by the recognizer below from two sources:
// - Native scroll views. WebKit backs the page and every inner scroller (`overflow: auto`) with a native
//   scroll view, and the touch lists the ones under the finger. Their offsets say exactly which ways each
//   one can still move, whatever the CSS layout (reversed, right-to-left, vertical text, inside shadow DOM
//   or an iframe), and also during bounce and momentum.
// - A script, for what native views can't show: the page panning content itself (`touch-action`, e.g.
//   an interactive map) and `overscroll-behavior: contain`, which keeps a drag in a scroller at its edge.
// If the web content owns the drag, the paywall scroll is blocked. If the paywall owns it, the inner
// scroll views that couldn't use the drag are stopped.

#if os(iOS) && canImport(WebKit)

import Foundation
@_spi(Internal) import RevenueCat
import UIKit.UIGestureRecognizerSubclass
import WebKit

// MARK: - Probe

@available(iOS 15.0, *)
enum WebViewGestureProbe {

    /// Message handler name the probe posts verdicts to. Distinct from the bridge's
    /// ``WebViewEnvelope/messageHandlerName`` so gesture traffic never touches the app channel.
    static let messageHandlerName = "rcPaywallGestureProbe"

    /// Runs at document start in the main frame. On the first finger of a `touchstart` it walks from the
    /// touched element up its ancestors (through open shadow roots) and posts the directions the page
    /// keeps for itself, as letters: `u` (up), `d` (down), `l` (left), `r` (right).
    /// - `touch-action: none` (e.g. a map): all directions.
    /// - A scroller with `overscroll-behavior: contain` or `none` on an axis it overflows: both directions
    ///   of that axis, so a drag at its edge bounces instead of moving the paywall.
    /// It also posts when the touch happened, so the recognizer can ignore a verdict from an earlier
    /// touch. Passive, so it never blocks the page's own handling.
    static var userScript: WKUserScript {
        let source = """
        (function () {
          function isRootScroller(n) {
            return n === document.scrollingElement || n === document.documentElement || n === document.body;
          }
          function keepsDrag(behavior) {
            return behavior === 'contain' || behavior === 'none';
          }
          function overflows(n, s) {
            return {
              x: (s.overflowX === 'auto' || s.overflowX === 'scroll') && n.scrollWidth > n.clientWidth,
              y: (s.overflowY === 'auto' || s.overflowY === 'scroll') && n.scrollHeight > n.clientHeight
            };
          }
          // `path` is the touch event's composed path: the touched element first, then its ancestors,
          // through any open shadow roots.
          function pageClaims(path) {
            var keepX = false, keepY = false, pastFirstScroller = false;
            for (var i = 0; i < path.length; i++) {
              var n = path[i];
              if (!n || n.nodeType !== Node.ELEMENT_NODE) continue;
              var s = getComputedStyle(n);
              // Like a browser, `touch-action` applies from the touched element up to the first scroller,
              // including `body` and `html`. Only `none` means the page handles every drag itself (e.g. a
              // map). `pan-x`/`pan-y` don't mean the page handles the other axis, so claiming it would
              // block the paywall.
              if (!pastFirstScroller && s.touchAction === 'none') return 'udlr';
              // The root scroller is the web view's own scroll view, which is read natively.
              if (isRootScroller(n)) continue;
              var scrolls = overflows(n, s);
              // Containment applies on every level: an outer scroller that contains a drag keeps it from
              // the paywall once an inner one hands it off.
              if (scrolls.x && keepsDrag(s.overscrollBehaviorX)) keepX = true;
              if (scrolls.y && keepsDrag(s.overscrollBehaviorY)) keepY = true;
              if (scrolls.x || scrolls.y) pastFirstScroller = true;
            }
            return (keepY ? 'ud' : '') + (keepX ? 'lr' : '');
          }
          function post(verdict) {
            try {
              window.webkit.messageHandlers.\(messageHandlerName).postMessage(verdict);
            } catch (e) {}
          }
          document.addEventListener('touchstart', function (event) {
            // Only the first finger of a sequence: the recognizer tracks the primary touch, so a second
            // finger's verdict must not overwrite the primary's while the gesture is still undecided.
            if (event.touches.length > 1) return;
            post({ claims: pageClaims(event.composedPath()), time: Date.now() });
          }, { passive: true, capture: true });
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// The probe's verdict for one touch.
    struct Verdict: Equatable {
        /// Directions the page keeps for itself.
        var claims: WebContentDirections
        /// When the probe ran.
        var time: Date
    }

    /// Reads a message the probe posted. Returns `nil` for anything malformed.
    static func verdict(fromMessageBody body: Any) -> Verdict? {
        guard let body = body as? [String: Any],
              let claims = body["claims"] as? String,
              let time = (body["time"] as? NSNumber)?.doubleValue else {
            return nil
        }
        return Verdict(claims: Self.directions(fromLetters: claims), time: Date(timeIntervalSince1970: time / 1000))
    }

    /// Converts letters (`u`, `d`, `l`, `r`) to directions.
    static func directions(fromLetters letters: String) -> WebContentDirections {
        var directions: WebContentDirections = []
        if letters.contains("u") { directions.insert(.up) }
        if letters.contains("d") { directions.insert(.down) }
        if letters.contains("l") { directions.insert(.left) }
        if letters.contains("r") { directions.insert(.right) }
        return directions
    }

}

/// Directions web content can scroll, or keeps for itself. `down` means it can show more content below,
/// which is what a finger dragging up needs.
struct WebContentDirections: OptionSet, Equatable {

    let rawValue: Int

    // swiftlint:disable:next identifier_name
    static let up = WebContentDirections(rawValue: 1 << 0)
    static let down = WebContentDirections(rawValue: 1 << 1)
    static let left = WebContentDirections(rawValue: 1 << 2)
    static let right = WebContentDirections(rawValue: 1 << 3)
    static let all: WebContentDirections = [.up, .down, .left, .right]

    /// The direction content has to scroll for a finger moving by `drag`, on the drag's main axis. A finger
    /// moving up or left scrolls the content toward its end (down or right). A tie counts as vertical.
    static func needed(forFingerDrag drag: CGSize) -> WebContentDirections {
        if abs(drag.height) >= abs(drag.width) {
            return drag.height < 0 ? .down : .up
        } else {
            return drag.width < 0 ? .right : .left
        }
    }

}

// MARK: - Decision

/// The recognizer's resolution for the current movement.
enum WebViewGestureOutcome: Equatable {
    /// The web view claims the drag (block the paywall scroll).
    case own
    /// Hand the drag to the paywall scroll.
    case release
    /// Not enough information yet — keep waiting for more movement or the probe verdict.
    case pending
}

/// Decides who owns the drag.
/// - The page keeping every direction (e.g. `touch-action: none`) owns it right away.
/// - Otherwise nothing is decided until the finger moves past `touchSlop`. Then the web view owns the drag
///   if the page keeps that direction, or if a scroll view under the finger can still move that way.
/// - If none of that holds, the paywall gets the drag. While the probe verdict is pending, that waits for
///   it (the page may keep the drag) unless `verdictTimedOut`.
/// `scrollableDirections` are the directions the scroll views under the finger, including the page's
/// own, can still move.
@available(iOS 15.0, *)
func webViewGestureOutcome(
    drag: CGSize,
    touchSlop: CGFloat,
    pageClaims: WebContentDirections?,
    verdictTimedOut: Bool,
    scrollableDirections: WebContentDirections
) -> WebViewGestureOutcome {
    if pageClaims == .all { return .own }
    guard abs(drag.width) >= touchSlop || abs(drag.height) >= touchSlop else { return .pending }

    let needed = WebContentDirections.needed(forFingerDrag: drag)
    if scrollableDirections.contains(needed) || (pageClaims?.contains(needed) ?? false) { return .own }
    if pageClaims == nil && !verdictTimedOut { return .pending }
    return .release
}

// MARK: - Recognizer

/// Installed on the web view; makes any *ancestor* paywall scroll view wait for it to fail (via
/// ``gestureRecognizer(_:shouldBeRequiredToFailBy:)``). It recognizes — and so blocks that scroll —
/// only when the drag belongs to the web content, per ``webViewGestureOutcome(...)``. It never cancels
/// touches, so the page still receives them for panning, taps and links.
@available(iOS 15.0, *)
final class WebViewScrollOwnershipRecognizer: UIGestureRecognizer,
                                              UIGestureRecognizerDelegate,
                                              WKScriptMessageHandler {

    // Points a finger may drift before we commit to a verdict. Roughly UIKit's own pan slop.
    private static let touchSlop: CGFloat = 10
    // How long to wait for the probe verdict once the finger has moved, before deciding without it (the
    // page may be loading or busy).
    static let verdictTimeout: TimeInterval = 0.15

    private weak var webView: WKWebView?

    var startLocation: CGPoint = .zero
    /// When the current sequence started.
    var startTime = Date()
    /// `nil` until the probe reports for this sequence. Then, the directions the page keeps for itself.
    var pageClaims: WebContentDirections?
    /// Set when the probe verdict didn't arrive in time, so the decision goes ahead without it.
    var verdictTimedOut = false
    /// Once we pick `.began` or `.failed` for a gesture we don't revisit it (UIKit can't un-fail).
    var decided = false
    /// `true` while a single touch sequence is being arbitrated: set on the first finger down and
    /// cleared once the gesture resolves or resets. Guards a second finger from re-initializing state
    /// mid-gesture, and a late/stale probe verdict from applying between gestures.
    var isTracking = false
    /// The latest drag translation of the current sequence, kept so a probe verdict arriving after the
    /// finger has already moved can be re-evaluated against where it is now.
    var latestTranslation: CGSize = .zero
    /// The scroll views inside the web view that receive this touch (the ones under the finger).
    var innerScrollViews = WeakScrollViews()
    /// The finger that started the sequence. Arbitration follows only this touch, so a secondary finger
    /// moving, lifting, or being cancelled can't corrupt the deltas or end the gesture early. Weak: a
    /// `UITouch` is owned by UIKit and reused, so it must never be retained past its sequence.
    private weak var trackedTouch: UITouch?
    /// Identifies the current sequence, so a timer started for an earlier one does nothing.
    private var sequence = 0
    private var verdictTimerSequence: Int?
    /// The arbitration commit for the current sequence (`own` -> `.began`, `release` -> `.failed`), `nil`
    /// while undecided. Mirrors the intent behind `state`, which UIKit only honors on a recognizer inside
    /// a live touch cycle — so `state` is unreliable to observe outside one (notably in tests).
    private(set) var committedDecision: WebViewGestureOutcome?

    init(webView: WKWebView) {
        self.webView = webView
        super.init(target: nil, action: nil)
        self.delegate = self
        // Arbitrate only; let the web view keep every touch so JS panning, taps and links still work.
        self.cancelsTouchesInView = false
        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    // MARK: Touch tracking

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        // Only the first finger starts a sequence; a second finger landing mid-gesture is ignored.
        guard !self.isTracking, let touch = touches.first else { return }
        self.trackedTouch = touch
        self.beginSequence(
            at: touch.location(in: self.view),
            time: Date(timeIntervalSinceNow: touch.timestamp - ProcessInfo.processInfo.systemUptime),
            innerScrollViews: self.innerScrollViews(receiving: touch)
        )
        // Stay `.possible`: the ancestor scroll (required to fail by us) waits until we resolve.
    }

    /// Initialize arbitration state for a new touch sequence. Only the first finger takes effect: a
    /// second finger landing mid-gesture must not reset `decided` (which could force an illegal
    /// `.began` -> `.failed` transition) nor re-anchor `startLocation` (which corrupts the drag deltas).
    func beginSequence(at location: CGPoint, time: Date = Date(), innerScrollViews: [UIScrollView] = []) {
        guard !self.isTracking else { return }
        self.isTracking = true
        self.sequence += 1
        self.startLocation = location
        self.startTime = time
        self.latestTranslation = .zero
        self.innerScrollViews = WeakScrollViews(innerScrollViews)
        self.pageClaims = nil
        self.verdictTimedOut = false
        self.decided = false
        self.committedDecision = nil
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        // Follow only the tracked finger, measured from its own start, so a second finger can't skew
        // the deltas.
        guard !self.decided, let touch = self.trackedTouch, touches.contains(touch) else { return }
        let location = touch.location(in: self.view)
        self.latestTranslation = CGSize(
            width: location.x - self.startLocation.x,
            height: location.y - self.startLocation.y
        )
        self.evaluate()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        // Resolve only when the tracked finger lifts; a secondary finger lifting must not end the drag.
        guard let touch = self.trackedTouch, touches.contains(touch) else { return }
        self.finish(with: self.state == .began || self.state == .changed ? .ended : .failed)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch = self.trackedTouch, touches.contains(touch) else { return }
        self.finish(with: self.state == .began || self.state == .changed ? .cancelled : .failed)
    }

    override func reset() {
        super.reset()
        self.isTracking = false
        self.trackedTouch = nil
        self.innerScrollViews = WeakScrollViews()
        self.pageClaims = nil
        self.verdictTimedOut = false
        self.decided = false
        self.committedDecision = nil
    }

    // MARK: Verdict

    /// Receives the probe verdict. May arrive a frame or two after `touchstart`, so `applyProbeVerdict`
    /// decides whether it's still relevant to the live gesture.
    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.frameInfo.isMainFrame,
              let verdict = WebViewGestureProbe.verdict(fromMessageBody: message.body) else { return }
        self.applyProbeVerdict(verdict)
    }

    /// Apply a probe verdict to the live gesture. Ignored unless a sequence is actively being
    /// arbitrated and still undecided, so a verdict that arrives after the gesture ended (or was
    /// handed to the paywall) can't retroactively claim it or leak into the next gesture. A verdict from
    /// an earlier touch (it ran before this touch started) is ignored too.
    func applyProbeVerdict(_ verdict: WebViewGestureProbe.Verdict) {
        guard self.isTracking, !self.decided,
              verdict.time.timeIntervalSince(self.startTime) > -0.05 else { return }
        self.pageClaims = verdict.claims
        // Content that keeps every direction claims right away. Otherwise we need the drag direction: if
        // the finger already moved past slop before the verdict arrived, this decides now.
        self.evaluate()
    }

    /// Stops waiting for the probe verdict for this sequence.
    func verdictDidTimeOut() {
        guard self.isTracking, !self.decided else { return }
        self.verdictTimedOut = true
        self.evaluate()
    }

    // MARK: Arbitration

    func evaluate() {
        switch webViewGestureOutcome(
            drag: self.latestTranslation,
            touchSlop: Self.touchSlop,
            pageClaims: self.pageClaims,
            verdictTimedOut: self.verdictTimedOut,
            scrollableDirections: self.scrollableDirections()
        ) {
        case .own:
            self.claimGesture()
        case .release:
            self.releaseGesture()
        case .pending:
            // Within slop, or past slop while the probe verdict is still pending: stay `.possible`,
            // awaiting the verdict or more movement rather than releasing prematurely. Past slop, decide
            // without the verdict if it doesn't arrive in time.
            let pastSlop = max(abs(self.latestTranslation.width), abs(self.latestTranslation.height))
                >= Self.touchSlop
            if pastSlop, self.pageClaims == nil, self.verdictTimerSequence != self.sequence {
                self.startVerdictTimer()
            }
        }
    }

    private func startVerdictTimer() {
        let sequence = self.sequence
        self.verdictTimerSequence = sequence
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.verdictTimeout) { [weak self] in
            guard let self, self.sequence == sequence else { return }
            self.verdictDidTimeOut()
        }
    }

    /// Directions the drag can still go inside the web view right now. On each axis, WebKit gives the drag
    /// to the innermost scroll view under the finger that scrolls on that axis. At its edge, WebKit passes
    /// the drag only to the scroll view directly around it, not further out. So a list inside a carousel
    /// inside another list never passes a vertical drag to the outer list. We read the same two scroll
    /// views, plus the web view's own.
    func scrollableDirections() -> WebContentDirections {
        var directions = self.webView?.scrollView.scrollableDirections ?? []
        // Innermost first. The scroll views under one finger are all on one chain of superviews.
        let scrollViews = self.innerScrollViews.all.sorted { $0.depth > $1.depth }
        for axis: WebContentDirections in [[.up, .down], [.left, .right]] {
            guard let index = scrollViews.firstIndex(where: { $0.scrolls(on: axis) }) else { continue }
            for scrollView in scrollViews[index...].prefix(2) {
                directions.formUnion(scrollView.scrollableDirections.intersection(axis))
            }
        }
        return directions
    }

    /// The web view claims the drag: recognize (`.began`) so the required-to-fail ancestor scroll is
    /// blocked for this sequence.
    private func claimGesture() {
        self.decided = true
        self.committedDecision = .own
        self.state = .began
    }

    /// Hand the drag to the paywall: fail so the ancestor scroll, which was required to fail by us, is
    /// free to begin.
    private func releaseGesture() {
        self.decided = true
        self.committedDecision = .release
        self.stopInnerScrollViews()
        self.state = .failed
    }

    /// An inner scroll view can start tracking a drag it can't use (e.g. a `column-reverse` list at its
    /// start) and so keep the paywall from scrolling. When we hand the drag to the paywall, stop the ones
    /// under the finger that can't move in the drag's direction. One that can move is left alone, and so is
    /// one already disabled.
    func stopInnerScrollViews() {
        let needed = WebContentDirections.needed(forFingerDrag: self.latestTranslation)
        for scrollView in self.innerScrollViews.all
        where scrollView.panGestureRecognizer.isEnabled && !scrollView.scrollableDirections.contains(needed) {
            // Toggling `isEnabled` is UIKit's way to cancel a gesture recognizer's current gesture.
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.panGestureRecognizer.isEnabled = true
        }
    }

    /// The scroll views inside the web view that receive `touch`. The web view's own scroll view is left
    /// out: it's read separately.
    private func innerScrollViews(receiving touch: UITouch) -> [UIScrollView] {
        guard let webView = self.webView else { return [] }
        var scrollViews: [UIScrollView] = []
        for recognizer in touch.gestureRecognizers ?? [] {
            guard let scrollView = recognizer.view as? UIScrollView,
                  scrollView !== webView.scrollView,
                  scrollView.isDescendant(of: webView),
                  !scrollViews.contains(where: { $0 === scrollView }) else { continue }
            scrollViews.append(scrollView)
        }
        return scrollViews
    }

    private func finish(with endState: UIGestureRecognizer.State) {
        self.isTracking = false
        self.decided = true
        self.state = endState
    }

    // MARK: UIGestureRecognizerDelegate

    /// Make an ancestor paywall scroll view's pan wait for us: it only begins if we fail (release), so
    /// recognizing (own) blocks it. Scoped to scroll views that actually contain the web view, and not
    /// the web view's own scroll view.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard otherGestureRecognizer is UIPanGestureRecognizer,
              let scrollView = otherGestureRecognizer.view as? UIScrollView,
              let webView = self.webView,
              scrollView !== webView.scrollView,
              webView.isDescendant(of: scrollView) else {
            return false
        }
        return true
    }

    /// Coexist with the web view's own recognizers (its scroll view pan, taps); we only gate the
    /// ancestor paywall scroll, via the failure requirement above.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

}

/// Scroll views held weakly: WebKit creates and removes them as the page changes.
struct WeakScrollViews {

    private var boxes: [WeakBox]

    init(_ scrollViews: [UIScrollView] = []) {
        self.boxes = scrollViews.map { WeakBox(scrollView: $0) }
    }

    var all: [UIScrollView] { self.boxes.compactMap(\.scrollView) }

    private struct WeakBox {
        weak var scrollView: UIScrollView?
    }

}

@available(iOS 15.0, *)
extension UIScrollView {

    /// Directions the scroll view can still move. `adjustedContentInset` widens the offset range (safe
    /// area, keyboard, WebKit adjustments). During a bounce the offset is past an edge, so that way counts
    /// as unable to move.
    var scrollableDirections: WebContentDirections {
        let inset = self.adjustedContentInset
        let maxX = self.contentSize.width + inset.right - self.bounds.width
        let maxY = self.contentSize.height + inset.bottom - self.bounds.height
        var directions: WebContentDirections = []
        if self.contentOffset.y > -inset.top + 0.5 { directions.insert(.up) }
        if self.contentOffset.y < maxY - 0.5 { directions.insert(.down) }
        if self.contentOffset.x > -inset.left + 0.5 { directions.insert(.left) }
        if self.contentOffset.x < maxX - 0.5 { directions.insert(.right) }
        return directions
    }

    /// Whether the content is larger than the scroll view on `axis` (`[.up, .down]` or `[.left, .right]`),
    /// wherever it is now.
    func scrolls(on axis: WebContentDirections) -> Bool {
        let inset = self.adjustedContentInset
        if axis.contains(.up) {
            return self.contentSize.height + inset.top + inset.bottom > self.bounds.height + 0.5
        }
        return self.contentSize.width + inset.left + inset.right > self.bounds.width + 0.5
    }

    fileprivate var depth: Int {
        var depth = 0
        var view = self.superview
        while let current = view {
            depth += 1
            view = current.superview
        }
        return depth
    }

}

#endif
