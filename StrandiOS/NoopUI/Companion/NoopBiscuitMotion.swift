#if os(iOS)
import StrandDesign
import SwiftUI

/// Biscuit's moves about the bar. Nobody starts them with a finger, so they keep to 30 a second, or 60 when a touch
/// calls it back, whatever the screen can do: a SwiftUI animation would run at the screen's full rate
/// (`NoopEndless`). The clock stands only while something moves.
@MainActor
@Observable
final class NoopBiscuitMotion {
    enum Part: CaseIterable { case x, tilt, peek, spin, squash, lie, hop, fog }

    enum Curve {
        case spring(Double, bounce: Double = 0)
        case eased(UnitCurve, Double)
    }

    private struct Move {
        let from: Double, to: Double, velocity: Double, start: Date, curve: Curve

        var seconds: Double {
            switch curve {
            case .spring(let duration, let bounce):
                Spring(duration: duration, bounce: bounce)
                    .settlingDuration(target: to - from, initialVelocity: velocity, epsilon: max(abs(to - from) * 0.005, 0.0005))
            case .eased(_, let seconds): seconds
            }
        }

        func value(at now: Date) -> Double {
            let t = max(0, now.timeIntervalSince(start))
            return switch curve {
            case .spring(let duration, let bounce):
                from + Spring(duration: duration, bounce: bounce).value(target: to - from, initialVelocity: velocity, time: t)
            case .eased(let curve, let seconds): from + (to - from) * curve.value(at: min(1, t / seconds))
            }
        }

        func velocity(at now: Date) -> Double {
            guard case .spring(let duration, let bounce) = curve else { return 0 }
            return Spring(duration: duration, bounce: bounce)
                .velocity(target: to - from, initialVelocity: velocity, time: max(0, now.timeIntervalSince(start)))
        }
    }

    private var values: [Part: Double] = [:]
    private(set) var moving = false
    /// Called back by a touch, it moves at 60 a second.
    private(set) var touched = false
    /// The side it bumps into, and lying under its blanket, which keeps it rounder. Set before the move that shows them.
    var bumpSide: Double = 1
    var snug = false
    @ObservationIgnored private var moves: [Part: Move] = [:]
    @ObservationIgnored private var landing: Task<Void, Never>?

    /// What is drawn now.
    subscript(_ part: Part) -> Double { values[part] ?? 0 }

    /// Where it is, or is going.
    func target(_ part: Part) -> Double { moves[part]?.to ?? values[part] ?? 0 }

    /// Moves `part` on from where it is; at once without a curve.
    func move(_ part: Part, to: Double, _ curve: Curve?, touched: Bool = false) {
        let now = Date()
        // At once, too, where the clock is held: Low Power Mode, heat, a wearer who wants it still.
        guard let curve, !NoopMotionState.shared.poseStill(false) else {
            moves[part] = nil
            if self[part] != to { values[part] = to }
            return
        }
        let old = moves[part]
        let from = old?.value(at: now) ?? self[part]
        guard from != to || old != nil else { return }
        moves[part] = Move(from: from, to: to, velocity: old?.velocity(at: now) ?? 0, start: now, curve: curve)
        if self.touched != touched { self.touched = touched }
        if !moving { moving = true }
        // Lands on time even if the clock stops on the way (another page, the app in the background).
        let end = moves.values.map { $0.start.addingTimeInterval($0.seconds) }.max() ?? now
        landing?.cancel()
        landing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.land()
        }
    }

    fileprivate func step(_ now: Date) {
        for (part, move) in moves { values[part] = move.value(at: now) }
    }

    private func land() {
        for (part, move) in moves { values[part] = move.to }
        moves = [:]
        moving = false
        touched = false
    }
}

/// Beside the drawing, not around it: the drawing stays the same view as the clock comes and goes.
struct NoopBiscuitMotionClock: View {
    let motion: NoopBiscuitMotion

    var body: some View {
        if motion.moving {
            NoopAnimatedTimeline(minimumInterval: motion.touched ? 1.0 / 60 : 1.0 / 30) { context in
                Color.clear.onChange(of: context.date) { _, now in motion.step(now) }
            }
            // The bar decides itself when it may move.
            .environment(\.noopOnSheet, true)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }
}

/// How the moves turn and squash it. Only these small modifiers follow the clock, never the bar.
struct NoopBiscuitMoved: ViewModifier {
    let motion: NoopBiscuitMotion
    /// How far it sinks to lie along the bar's bottom edge instead of in the middle of the glass.
    private static let lieDrop = 12.0

    func body(content: Content) -> some View {
        let lie = motion[.lie], squash = motion[.squash]
        content
            .scaleEffect(x: 1 + (motion.snug ? 0.05 : 0.22) * lie, y: 1 - (motion.snug ? 0.06 : 0.3) * lie, anchor: .bottom)
            .offset(y: Self.lieDrop * lie)
            .rotationEffect(.degrees(motion[.spin]))
            .rotationEffect(.degrees(motion[.peek]), anchor: .bottom)
            .rotationEffect(.degrees(motion[.tilt]))
            .scaleEffect(x: 1 - 0.18 * squash, y: 1 + 0.08 * squash, anchor: motion.bumpSide > 0 ? .trailing : .leading)
            .offset(y: -16 * motion[.hop])
    }
}

/// Carried along by one part of the moves: Biscuit across the bar, its thought down with it as it lies.
struct NoopBiscuitCarried: ViewModifier {
    let motion: NoopBiscuitMotion
    let part: NoopBiscuitMotion.Part
    let by: CGSize

    func body(content: Content) -> some View {
        let at = motion[part]
        content.offset(x: by.width * at, y: by.height * at)
    }
}
#endif
