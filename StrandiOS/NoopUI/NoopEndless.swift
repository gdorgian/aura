#if os(iOS)
import StrandDesign
import SwiftUI

// MARK: - Motion that repeats, at 60 a second at most

/// Applies `look` at the seconds since `on` became true, for as long as it holds.
///
/// Since the app may draw at 120 Hz (`CADisableMinimumFrameDurationOnPhone`), a SwiftUI animation runs as
/// fast as the screen, and it has no setting to slow it. That speed is for motion a finger starts, so a
/// drawing that moves by itself takes this clock instead of `repeatForever` or `phaseAnimator`. Counted by
/// `PageLoopCensusTests` like those. At second 0 the look is the drawing at rest.
struct NoopEndless<Look: ViewModifier>: ViewModifier {
    let on: Bool
    /// How it comes to rest when `on` goes.
    let settle: Animation?
    let look: (TimeInterval) -> Look
    @State private var elapsed: TimeInterval = 0

    func body(content: Content) -> some View {
        content
            .animation(on ? nil : settle) { $0.modifier(look(on ? elapsed : 0)) }
            // Beside the drawing, not around it: the drawing stays the same view as the clock comes and goes.
            .background { if on { NoopEndlessClock(elapsed: $elapsed) } }
    }
}

private struct NoopEndlessClock: View {
    @Binding var elapsed: TimeInterval
    @State private var start = Date()

    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1.0 / 60.0) { context in
            Color.clear.onChange(of: context.date) { _, now in elapsed = max(0, now.timeIntervalSince(start)) }
        }
        // `on` already says when it may move, on a sheet and on a page alike.
        .environment(\.noopOnSheet, true)
        .onDisappear { elapsed = 0 }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// A size, a turn and an opacity: what most repeating motion moves.
struct NoopPose: ViewModifier {
    var scale = CGSize(width: 1, height: 1)
    var anchor = UnitPoint.center
    var degrees = 0.0
    var opacity = 1.0

    func body(content: Content) -> some View {
        content.scaleEffect(scale, anchor: anchor).rotationEffect(.degrees(degrees)).opacity(opacity)
    }
}

/// Up and down again, for ever: 0 at second 0, 1 after `up`, back at 0 after `down`, each way eased.
enum NoopSwing {
    static func at(_ t: TimeInterval, up: TimeInterval, down: TimeInterval? = nil, curve: UnitCurve = .easeInOut) -> Double {
        let down = down ?? up
        let u = t.truncatingRemainder(dividingBy: up + down)
        return u < up ? curve.value(at: u / up) : 1 - curve.value(at: (u - up) / down)
    }
}

extension View {
    func noopEndless<Look: ViewModifier>(_ on: Bool, settle: Animation? = .easeInOut(duration: 0.3),
                                         _ look: @escaping (TimeInterval) -> Look) -> some View {
        modifier(NoopEndless(on: on, settle: settle, look: look))
    }
}

extension CAFrameRateRange {
    /// Motion nobody started: never above 60 a second, on a 120 Hz screen too.
    static let noopAmbient = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
}
#endif
