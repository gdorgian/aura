import Observation
import SwiftUI
import UIKit

// MARK: - Back swipe
//
// A rightward swipe anywhere on a page goes back, the way Settings does: the page follows the finger with
// the real page before it live underneath, as UINavigationController keeps its previous screen (not a
// picture of it, which came out blank whenever a page had been reached without a push). The shell keeps
// the page a back lands on alive, hidden, beneath the page in front, and shows it while a back is under
// way; when the back lands it is the same page that comes to the front (13 Nov 2026).
//
// A UIKit recognizer rather than a SwiftUI drag, because it can ask what is under the finger: whatever
// already owns the touch (a chart being read, a slider) keeps it, and a sideways list only gives way
// once it is back at its start.

/// Only where the page is, kept apart so a finger move redraws the views that follow it and not the whole
/// shell. Published on the model, every frame of a swipe re-ran the shell's body, the kept Today page
/// beneath included: 24 dropped frames in a 1.6 s slow swipe on the phone (19 Nov 2026).
@MainActor
@Observable
final class NoopBackSwipeTrack {
    fileprivate(set) var offset: CGFloat = 0
}

@MainActor
@Observable
final class NoopBackSwipeModel {
    let track = NoopBackSwipeTrack()
    private(set) var offset: CGFloat {
        get { track.offset }
        set { track.offset = newValue }
    }
    /// The page is being dragged, or has just landed: the page underneath is showing.
    private(set) var active = false
    /// Landed: the page underneath stays on top for a moment, while the shell's own settles in behind it.
    private(set) var covering = false
    /// A pop is underway: the page changes without its usual arrival, and without animation, under the cover.
    /// Not observed: it is read as a page arrives, and it was never published.
    @ObservationIgnored private(set) var landing = false

    /// Where a swipe would land, drawn underneath while it lasts.
    private(set) var standIn: NoopNavigation?
    /// The pages' width, how far a page slides to leave. Kept by the shell as the window changes, and read
    /// only when a back control starts a slide.
    @ObservationIgnored var pageWidth: CGFloat = 0

    /// The glide under way, stopped if a finger takes the page again.
    @ObservationIgnored private var gliding: NoopFrameTicker?
    /// Where the page was when the finger took it: a page caught mid-glide carries on from there, not from
    /// the edge.
    @ObservationIgnored private var grabbedAt: CGFloat = 0

    func began(revealing standIn: NoopNavigation?) {
        gliding?.stop()
        gliding = nil
        grabbedAt = offset
        self.standIn = standIn
        active = true
    }

    func moved(to x: CGFloat) { offset = max(0, grabbedAt + x) }

    func cancelled(width: CGFloat) {
        glide(to: 0, duration: Self.duration(for: offset, width: width)) { [self] in
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                active = false
                standIn = nil
            }
        }
    }

    /// A tap on a back control: the page slides off by itself, as a finger would move it, then lands as a
    /// released swipe does.
    func slideOff(width: CGFloat, pop: @escaping () -> Void) {
        glide(to: width, duration: 0.32) { [self] in land(pop) }
    }

    /// A released swipe: the page leaves from where the finger let go, at the finger's speed, and lands once
    /// it is fully off. The glide eases out from three times its mean speed, so a fast flick gets a short one.
    func finish(width: CGFloat, velocity: CGFloat, pop: @escaping () -> Void) {
        let distance = width - offset
        var duration = Self.duration(for: distance, width: width)
        if velocity > 0 { duration = min(duration, max(0.12, 3 * Double(distance / velocity))) }
        glide(to: width, duration: duration) { [self] in land(pop) }
    }

    /// The rest of the way, in proportion to how far is left.
    private static func duration(for distance: CGFloat, width: CGFloat) -> Double {
        min(0.3, max(0.12, 0.3 * Double(distance / max(width, 1))))
    }

    /// Moves the page to `target` frame by frame, easing out, and calls `done` with it exactly there. A spring
    /// reported itself done while the page was still a few percent short: the landing then snapped the rest,
    /// the page beneath jumped its last 20 pt into place and its shade went at once, the shadow seen after
    /// every back (5 Nov 2026). It also never drew from rest, so a tap on Back cut.
    private func glide(to target: CGFloat, duration: Double, done: @escaping () -> Void) {
        let from = offset, start = CACurrentMediaTime()
        gliding?.stop()
        let ticker = NoopFrameTicker()
        gliding = ticker
        ticker.start { [weak self] _ in
            guard let self else { return false }
            let t = min(1, (CACurrentMediaTime() - start) / duration)
            self.offset = from + (target - from) * (1 - pow(1 - t, 3))
            guard t >= 1 else { return true }
            self.gliding = nil
            done()
            return false
        }
    }

    /// The page has left: the one beneath takes its place under the cover, which then clears.
    private func land(_ pop: () -> Void) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            landing = true
            covering = true
            offset = 0
        }
        // Without animation, so the page leaving goes in this frame, under the cover. Animated, it faded
        // out over the next 0.3 s and showed through the cover as that cleared: a double page for a moment
        // after every back swipe (5 Nov 2026).
        withTransaction(quiet) { pop() }
        landing = false
        // The page beneath was drawn exactly as the shell draws the page that took over (its backdrop and
        // glow included), so the swap shows nothing and the cover goes in the same frame. Faded out, it
        // dimmed the page and the tab bar's glass for a moment as it cleared (5 Nov 2026).
        withTransaction(quiet) {
            active = false
            covering = false
            standIn = nil
        }
    }
}

/// A page following a back swipe: the page in front moves with the finger, the page beneath a third as far,
/// under a shade that lifts as it comes. Only this re-runs as the finger moves, not the page inside it.
struct NoopBackSwipeFollow: ViewModifier {
    var track: NoopBackSwipeTrack
    let front: Bool
    let sliding: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        let progress = min(1, track.offset / max(width, 1))
        content
            .overlay {
                if !front && sliding {
                    Color.black.opacity(0.22 * (1 - progress)).ignoresSafeArea().allowsHitTesting(false)
                }
            }
            .offset(x: front ? track.offset : (sliding ? -width * 0.3 * (1 - progress) : 0))
    }
}

/// Re-reads `content` as a back swipe moves, without redrawing the view around it.
struct NoopBackSwipeReader<Content: View>: View {
    var track: NoopBackSwipeTrack
    var system: NoopSystemBackSwipe
    @ViewBuilder let content: () -> Content

    var body: some View {
        // Read here, so every frame of either swipe redraws this reader, whatever `content` reads.
        _ = (track.offset, system.progress, system.beneath)
        return content()
    }
}

/// Apple's back swipe on a system navigation stack: how far the page has gone, and the route it reveals.
/// `beneath` is nil when no back is under way.
@MainActor
@Observable
final class NoopSystemBackSwipe {
    fileprivate(set) var progress: Double = 0
    fileprivate(set) var beneath: NoopRoute?
}

/// Sits in a system navigation stack's root page and reports its back swipe to `swipe`, by reading where
/// the leaving page is on screen each frame while the swipe and its finish run.
struct NoopNavigationProbe: UIViewRepresentable {
    let swipe: NoopSystemBackSwipe
    /// The route a back from the page in front lands on; nil when that page may not be swiped back from.
    let beneath: () -> NoopRoute?

    func makeCoordinator() -> Coordinator { Coordinator(swipe: swipe) }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { context.coordinator.beneath = beneath }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var responder: UIResponder? = self
            while let next = responder?.next, !(next is UIViewController) { responder = next }
            if let controller = responder?.next as? UIViewController, let nav = controller.navigationController {
                coordinator?.attach(nav)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let swipe: NoopSystemBackSwipe
        var beneath: () -> NoopRoute? = { nil }
        private weak var nav: UINavigationController?
        private var link: CADisplayLink?

        init(swipe: NoopSystemBackSwipe) { self.swipe = swipe }

        func attach(_ nav: UINavigationController) {
            guard self.nav !== nav else { return }
            self.nav = nav
            var pans: [UIGestureRecognizer] = [nav.interactivePopGestureRecognizer].compactMap { $0 }
            if #available(iOS 26.0, *) {
                pans += [nav.interactiveContentPopGestureRecognizer].compactMap { $0 }
            }
            for pan in pans {
                pan.addTarget(self, action: #selector(panned(_:)))
                // With the system bar hidden, UIKit's own delegate refuses the swipe. Ours lets it start
                // whenever there is a page to go back to.
                pan.delegate = self
                pan.isEnabled = true
            }
        }

        @objc private func panned(_ pan: UIGestureRecognizer) {
            guard pan.state == .began, link == nil, let route = beneath() else { return }
            swipe.beneath = route
            swipe.progress = 0
            startedAt = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func step() {
            guard let nav, let coordinator = nav.transitionCoordinator,
                  let leaving = coordinator.view(forKey: .from) ?? coordinator.viewController(forKey: .from)?.view else {
                // Not started yet, or done: give a starting swipe a few frames to begin its transition.
                if swipe.progress > 0 || CACurrentMediaTime() - startedAt > 0.25 { finish() }
                return
            }
            // UIKit moves a wrapper around the page, so read the outermost view inside the transition's
            // container, as drawn on screen this frame (its model frame jumps to the end when a swipe lets go).
            var moving = leaving
            while let parent = moving.superview, parent !== coordinator.containerView { moving = parent }
            let width = max(moving.bounds.width, 1)
            let x = moving.layer.presentation()?.frame.minX ?? moving.frame.minX
            swipe.progress = min(1, max(0, Double(x / width)))
        }

        private var startedAt: CFTimeInterval = 0

        private func finish() {
            link?.invalidate()
            link = nil
            swipe.beneath = nil
            swipe.progress = 0
        }
    }
}

extension NoopNavigationProbe.Coordinator: UIGestureRecognizerDelegate {
    nonisolated func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated {
            guard let nav else { return false }
            // No page to land on (a forward-only state, a sheet open over the page): the swipe stays put.
            return beneath() != nil && nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
        }
    }
}

/// Calls `tick` once per screen refresh, with the time that frame shows, until it returns false.
@MainActor
final class NoopFrameTicker: NSObject {
    private var link: CADisplayLink?
    private var tick: ((CFTimeInterval) -> Bool)?

    func start(rate: CAFrameRateRange = .default, _ tick: @escaping (CFTimeInterval) -> Bool) {
        stop()
        self.tick = tick
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = rate
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        if tick?(link.targetTimestamp) != true { stop() }
    }

    func stop() {
        link?.invalidate()
        link = nil
        tick = nil
    }
}

// MARK: - The recognizer

/// Sits in the shell and puts the pan on the window, so it sees touches on every part of the page.
struct NoopBackSwipeRecognizer: UIViewRepresentable {
    /// The swipe has somewhere to go, given where the finger came down. Asked as it starts.
    let canStart: (_ startX: CGFloat) -> Bool
    let began: () -> Void
    let moved: (CGFloat) -> Void
    /// Whether it was far or fast enough, the width it needs to leave, and the finger's speed at release.
    let ended: (_ commit: Bool, _ width: CGFloat, _ velocity: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: NoopBackSwipeRecognizer
        let pan = UIPanGestureRecognizer()
        private var touchAtStart: UITouch?
        private var touchDownAt: TimeInterval = 0
        /// Where the finger came down. The pan's own translation leaves out its first few points of travel.
        private var touchDownX: CGFloat = 0
        /// A finger that moves off this soon is swiping, not pressing: a chart starts reading at 0.14 s.
        private let settledPress: TimeInterval = 0.12
        /// A swipe that starts this close to the left edge always goes back, even over a chart, as
        /// Apple's own edge swipe does (11-05).
        private let edge: CGFloat = 24
        /// Velocity past which a short swipe still counts, as UIKit's own pop does.
        private let flick: CGFloat = 400

        init(_ parent: NoopBackSwipeRecognizer) {
            self.parent = parent
            super.init()
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            pan.addTarget(self, action: #selector(handle))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // A presented sheet has its own gestures and its own way down.
            guard g.view?.window?.rootViewController?.presentedViewController == nil else { return false }
            touchAtStart = touch
            touchDownAt = touch.timestamp
            touchDownX = touch.location(in: g.view).x
            return true
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === pan, let view = pan.view else { return false }
            let velocity = pan.velocity(in: view)
            // Rightward, and more sideways than up or down.
            guard velocity.x > 0, abs(velocity.x) > abs(velocity.y) * 1.2,
                  parent.canStart(pan.location(in: view).x - pan.translation(in: view).x) else { return false }
            // Something already acting on a held touch keeps it: a chart being read, a control held.
            // A row's press does not: SwiftUI's button recognizer (named `Button<…>`) begins on a held
            // touch, and keeping it opened the row when a swipe started after a short hold (11-05).
            // A swipe from the edge is always a back swipe.
            if touchDownX > edge, ProcessInfo.processInfo.systemUptime - touchDownAt > settledPress,
               touchAtStart?.gestureRecognizers?.contains(where: { other in
                other !== pan && !(other.view is UIScrollView)
                    && !(other.name?.hasPrefix("Button<") ?? false)
                    && (other.state == .began || other.state == .changed)
            }) == true { return false }
            var hit = view.hitTest(pan.location(in: view), with: nil)
            while let current = hit {
                if current is UISlider || current is UISwitch { return false }
                if let list = current as? UIScrollView,
                   list.contentSize.width > list.bounds.width + 1,
                   list.contentOffset.x > -list.adjustedContentInset.left + 1 { return false }
                hit = current.superview
            }
            return true
        }

        /// Alongside a scroll view's own pan, which is stopped when this one starts. From the edge, alongside
        /// anything: a chart's hold would otherwise win the touch outright, and the edge always goes back.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (other.view is UIScrollView && other is UIPanGestureRecognizer) || (g === pan && touchDownX <= edge)
        }

        @objc private func handle(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let x = g.translation(in: view).x
            switch g.state {
            case .began:
                stopScrolling(under: g.location(in: view), in: view)
                if touchDownX <= edge { stopOthers() }
                parent.began()
                parent.moved(x)
            case .changed:
                parent.moved(x)
            case .ended:
                let velocity = g.velocity(in: view).x
                let width = view.bounds.width
                parent.ended(velocity > flick || (x > width * 0.5 && velocity > -flick), width, velocity)
            case .cancelled, .failed:
                parent.ended(false, view.bounds.width, 0)
            default:
                break
            }
        }

        /// A swipe from the edge takes the touch from whatever else held it, such as a chart being read.
        private func stopOthers() {
            for other in touchAtStart?.gestureRecognizers ?? [] where other !== pan && !(other.view is UIScrollView) {
                guard other.isEnabled else { continue }
                other.isEnabled = false
                other.isEnabled = true
            }
        }

        private func stopScrolling(under point: CGPoint, in view: UIView) {
            var hit = view.hitTest(point, with: nil)
            while let current = hit {
                if let list = current as? UIScrollView {
                    list.panGestureRecognizer.isEnabled = false
                    list.panGestureRecognizer.isEnabled = true
                }
                hit = current.superview
            }
        }
    }

    final class Anchor: UIView {
        var pan: UIPanGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let pan else { return }
            pan.view?.removeGestureRecognizer(pan)
            window?.addGestureRecognizer(pan)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.pan = context.coordinator.pan
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: Coordinator) {
        coordinator.pan.view?.removeGestureRecognizer(coordinator.pan)
    }
}
