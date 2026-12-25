#if os(iOS)
import SwiftUI

/// Moves one thing a finger turns: gives its rules the finger and, after a flick, the frames. At rest nothing runs.
@MainActor @Observable
final class NoopTurner<Turn: NoopTurning> {
    private(set) var turn: Turn
    /// For a view that UIKit draws.
    @ObservationIgnored var moved: () -> Void = {}
    /// A finger took hold of it.
    @ObservationIgnored var touched: () -> Void = {}
    @ObservationIgnored private let ticker = NoopFrameTicker()
    @ObservationIgnored private var frame: CFTimeInterval?
    @ObservationIgnored private var clicked: CFTimeInterval = 0

    init(_ turn: Turn) { self.turn = turn }

    /// Changes how it stands, then runs until it rests.
    func change(_ how: (inout Turn) -> Void) {
        how(&turn)
        show()
        guard turn.moving, frame == nil else { return }
        frame = CACurrentMediaTime()
        // As fast as the screen: only a finger starts this, and it ends by itself.
        ticker.start(rate: CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)) { [weak self] now in
            guard let self, let last = self.frame, self.turn.moving else { self?.frame = nil; return false }
            self.turn.advance(by: max(0, now - last))
            self.frame = now
            self.show()
            return true
        }
    }

    /// Off screen: no more frames.
    func stop() {
        NoopHaptics.hum(nil)
        ticker.stop()
        frame = nil
    }

    private func show() {
        if let click = turn.click() { play(click) }
        NoopHaptics.hum(turn.hum)
        moved()
    }

    /// 25 a second at most: one that comes sooner is dropped, never played late.
    private func play(_ click: NoopTurnClick) {
        let now = CACurrentMediaTime()
        guard now - clicked >= 0.04 || click == .home else { return }
        clicked = now
        switch click {
        case .edge: NoopHaptics.turned(edge: true)
        case .face: NoopHaptics.turned(edge: false)
        case .notch(let strength, let edge): NoopHaptics.line(Float(strength), Float(edge))
        case .home: NoopHaptics.line(0.42, 0.2)
        }
    }
}

/// The finger on a thing that turns: the one gesture of every medal, chip and dial. While it has not said whom the touch
/// belongs to (`NoopTurnHold`), every pan under the same finger waits: the page's scroll, a paging row, a sheet's
/// pull-down, the swipe back. Once it turns, they stay out until the finger lifts.
final class NoopTurnGrip: UIGestureRecognizer, UIGestureRecognizerDelegate {
    enum Lift { case tap(CGPoint), thrown(CGPoint, CGVector), lost }

    var hold = NoopTurnHold.whole
    /// True if it was running.
    private let grabbed: () -> Bool
    private let turned: (_ from: CGPoint, _ to: CGPoint, CGSize, TimeInterval) -> Void
    private let lifted: (Lift, CGSize) -> Void

    private var finger: UITouch?
    private var start = CGPoint.zero
    private var began: TimeInterval = 0
    /// Up and down are its own too (`NoopTurnHold.winner`).
    private var free = false
    private var path: [(at: CGPoint, time: TimeInterval)] = []
    private var size: CGSize { view?.bounds.size ?? .zero }

    init<Turn: NoopTurning>(_ turner: NoopTurner<Turn>) {
        grabbed = { [weak turner] in
            NoopHaptics.prepare()
            let ran = turner?.turn.runs == true
            turner?.touched()
            turner?.change { $0.grab() }
            return ran
        }
        turned = { [weak turner] a, b, size, time in turner?.change { $0.drag(from: a, to: b, in: size, over: time) } }
        lifted = { [weak turner] lift, size in
            turner?.change {
                switch lift {
                case .tap(let p): $0.tap(at: p, in: size)
                case .thrown(let p, let speed): $0.letGo(at: p, speed: speed, in: size)
                case .lost: $0.letGo(at: .zero, speed: .zero, in: size)
                }
            }
        }
        super.init(target: nil, action: nil)
        delegate = self
    }

    func gestureRecognizer(_ own: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer
    }

    func gestureRecognizer(_ own: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { false }

    /// The finger may take it at `p`. On a page still gliding the touch only stops the page.
    func takes(_ p: CGPoint, on view: UIView) -> Bool {
        hold.holds(p, in: view.bounds.size) && !Self.pages(over: view).contains(where: \.isDecelerating)
    }

    private static func pages(over view: UIView?) -> [UIScrollView] {
        sequence(first: view, next: { $0?.superview }).compactMap { $0 as? UIScrollView }
    }

    /// Something under the finger has more to show above or below.
    private var pageScrolls: Bool {
        Self.pages(over: view).contains {
            $0.contentSize.height + $0.adjustedContentInset.top + $0.adjustedContentInset.bottom > $0.bounds.height + 1
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            guard finger == nil else { ignore(touch, for: event); continue }
            finger = touch
            start = touch.location(in: view)
            began = touch.timestamp
            path = [(start, began)]
            free = grabbed() || !pageScrolls
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let at = finger.location(in: view)
        if state == .possible {
            switch hold.winner(from: start, to: at, in: size, free: free) {
            case nil: return
            case .page?: letGo(.lost); state = .failed; return
            // From here on, not from where the finger came down: it is picked up without a jump.
            case .turns?: state = .began
            }
        } else if let last = path.last {
            turned(last.at, at, size, finger.timestamp - last.time)
            state = .changed
        }
        path.append((at, finger.timestamp))
        if path.count > 24 { path.removeFirst(12) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        let at = finger.location(in: view), now = finger.timestamp
        if state == .possible {
            let winner = hold.winner(from: start, to: at, in: size, free: free)
            guard winner == .turns else {
                letGo(winner == nil && now - began < 0.5 ? .tap(at) : .lost)
                state = .failed
                return
            }
            // A flick so quick that the finger lifted before it was seen to move.
            path.append((at, now))
            state = .began
        }
        letGo(.thrown(at, NoopTurnHold.speed(path, lifted: now)))
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        letGo(.lost)
        state = state == .possible ? .failed : .cancelled
    }

    /// Also when another gesture took the touch: nothing stays standing on its edge.
    override func reset() {
        letGo(.lost)
        path = []
    }

    private func letGo(_ lift: Lift) {
        guard finger != nil else { return }
        finger = nil
        lifted(lift, size)
    }
}

/// Lies over a SwiftUI drawing and takes the finger for it, only where `hold` says the object is. VoiceOver does not see it.
struct NoopTurnPad<Turn: NoopTurning>: UIViewRepresentable {
    let turner: NoopTurner<Turn>
    var hold = NoopTurnHold.whole
    var on = true

    func makeUIView(context: Context) -> Pad { Pad(NoopTurnGrip(turner)) }

    func updateUIView(_ pad: Pad, context: Context) {
        pad.grip.hold = hold
        pad.isUserInteractionEnabled = on
    }

    static func dismantleUIView(_ pad: Pad, coordinator: ()) { pad.grip.isEnabled = false }

    final class Pad: UIView {
        let grip: NoopTurnGrip

        init(_ grip: NoopTurnGrip) {
            self.grip = grip
            super.init(frame: .zero)
            addGestureRecognizer(grip)
        }

        required init?(coder: NSCoder) { fatalError("Use init(_:)") }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { grip.takes(point, on: self) }
    }
}
#endif
