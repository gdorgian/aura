#if os(iOS)
import SwiftUI

/// A small celebration for a moment worth a beat of joy (a set done, an exercise finished, a supplement taken,
/// the water goal met): a sweep of colour across the control, then a few of the moment's own symbols rising
/// and fading. One shared look, kept to occasional moments; Reduce Motion keeps only a soft colour flash.
struct NoopCelebration: Equatable {
    let id = UUID()
    var symbol: String
    var tint: Color
    /// How many symbols rise: 3 for a small win, 5 to 7 for a bigger one.
    var count: Int = 3
    /// Whether colour sweeps across the control first.
    var sweep: Bool = false
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

private struct NoopCelebrateModifier<S: Shape>: ViewModifier {
    let celebration: NoopCelebration?
    let shape: S
    /// Where the symbols rise from, as a share of the width (0 leading, 1 trailing).
    let originX: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if let c = celebration, c.sweep {
                    sweep(c).id(c.id).allowsHitTesting(false)
                }
            }
            .overlay {
                if let c = celebration, !reduceMotion {
                    GeometryReader { g in
                        ForEach(0..<c.count, id: \.self) { i in
                            NoopCelebrateSymbol(symbol: c.symbol, tint: c.tint, index: i, count: c.count)
                                .position(x: g.size.width * originX, y: g.size.height * 0.3)
                        }
                    }
                    .id(c.id)
                    .allowsHitTesting(false)
                }
            }
    }

    private func sweep(_ c: NoopCelebration) -> some View {
        NoopCelebrateSweep(shape: shape, tint: c.tint, instant: reduceMotion)
    }
}

/// Colour fills the shape from the leading edge, holds a beat, then fades.
private struct NoopCelebrateSweep<S: Shape>: View {
    let shape: S
    let tint: Color
    /// Reduce Motion: the colour appears whole instead of sweeping.
    let instant: Bool
    @State private var go = false

    private struct Frame { var progress: CGFloat = 0; var opacity: Double = 0 }

    var body: some View {
        shape.fill(LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.3)], startPoint: .leading, endPoint: .trailing))
            .keyframeAnimator(initialValue: Frame(), trigger: go) { view, f in
                view
                    .mask(alignment: .leading) {
                        GeometryReader { g in Rectangle().frame(width: g.size.width * f.progress) }
                    }
                    .opacity(f.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.progress) {
                    if instant { LinearKeyframe(1, duration: 0.01) } else { CubicKeyframe(1, duration: 0.32) }
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1, duration: 0.01)
                    LinearKeyframe(1, duration: 0.7)
                    CubicKeyframe(0, duration: 0.5)
                }
            }
            .onAppear { go = true }
    }
}

/// One rising symbol. Its drift, size and timing come from its index, so a burst never looks like a grid
/// and is the same each time it plays.
private struct NoopCelebrateSymbol: View {
    let symbol: String
    let tint: Color
    let index: Int
    let count: Int

    private struct Frame { var y: CGFloat = 0; var x: CGFloat = 0; var opacity: Double = 0; var scale: CGFloat = 0.6; var turn: Double = 0 }
    /// Flipped when the symbol appears: a keyframe animator plays on a change, not on appearing.
    @State private var go = false

    var body: some View {
        let spread = CGFloat(index) - CGFloat(count - 1) / 2
        let drift = spread * 16 + (index.isMultiple(of: 2) ? 4 : -4)
        let rise: CGFloat = 46 + CGFloat((index * 37) % 28)
        let delay = Double(index) * 0.045
        let size: CGFloat = 13 + CGFloat((index * 5) % 6)
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint)
            .shadow(color: tint.opacity(0.5), radius: 4)
            .keyframeAnimator(initialValue: Frame(), trigger: go) { view, f in
                view.offset(x: f.x, y: f.y).opacity(f.opacity).scaleEffect(f.scale).rotationEffect(.degrees(f.turn))
            } keyframes: { _ in
                KeyframeTrack(\.y) {
                    LinearKeyframe(0, duration: delay)
                    CubicKeyframe(-rise, duration: 0.9)
                }
                KeyframeTrack(\.x) {
                    LinearKeyframe(0, duration: delay)
                    CubicKeyframe(drift, duration: 0.9)
                }
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(0, duration: delay)
                    LinearKeyframe(1, duration: 0.12)
                    LinearKeyframe(1, duration: 0.35)
                    CubicKeyframe(0, duration: 0.45)
                }
                KeyframeTrack(\.scale) {
                    LinearKeyframe(0.6, duration: delay)
                    SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                }
                KeyframeTrack(\.turn) {
                    LinearKeyframe(0, duration: delay)
                    CubicKeyframe(Double(spread) * 12, duration: 0.9)
                }
            }
            .onAppear { go = true }
    }
}

extension View {
    /// Plays `celebration` over this control each time a new one is set. `originX` is where the symbols rise
    /// from across the width (0.5 the middle, 0.9 near a trailing button).
    func noopCelebrate<S: Shape>(_ celebration: NoopCelebration?, in shape: S, originX: CGFloat = 0.5) -> some View {
        modifier(NoopCelebrateModifier(celebration: celebration, shape: shape, originX: originX))
    }

    func noopCelebrate(_ celebration: NoopCelebration?, originX: CGFloat = 0.5) -> some View {
        modifier(NoopCelebrateModifier(celebration: celebration, shape: Capsule(), originX: originX))
    }
}
#endif
