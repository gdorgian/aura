#if os(iOS)
import SwiftUI
import StrandDesign

/// Soft confetti that drifts down once over a moment the wearer reached: a streak milestone, a chest opened, a
/// perfect week. Its clock runs only while it falls and the view leaves when it lands; Reduce Motion shows none.
private struct NoopConfettiFall: View {
    let start: Date
    static let life = 2.6
    private static let count = 44
    private static let colors: [Color] = [NoopHTMLColor.warm, NoopHTMLColor.green, NoopHTMLColor.blueLight,
                                          NoopHTMLColor.gold, Color.white]

    var body: some View {
        NoopAnimatedTimeline { tl in
            let t = tl.date.timeIntervalSince(start)
            Canvas { ctx, size in
                guard t < Self.life else { return }
                for i in 0..<Self.count {
                    let tt = t - 0.35 * rnd(i, 1)
                    guard tt > 0 else { continue }
                    let fall = 120 + 150 * rnd(i, 2)
                    let x = size.width * rnd(i, 3) + sin(tt * (1.6 + 1.8 * rnd(i, 4)) + 6 * rnd(i, 5)) * 22
                    let y = -16 + fall * tt + 30 * tt * tt
                    // Fades over the last 0.8 s of its own fall.
                    let fade = min(1, max(0, (Self.life - t) / 0.8))
                    var c = ctx
                    c.opacity = 0.85 * fade
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(tt * (1.5 + 3 * rnd(i, 6)) + 6 * rnd(i, 7)))
                    // The paper turns over as it falls: its width breathes.
                    c.scaleBy(x: max(0.15, abs(cos(tt * (3 + 4 * rnd(i, 8))))), y: 1)
                    let w = 6 + 4 * rnd(i, 9)
                    c.fill(Path(roundedRect: CGRect(x: -w / 2, y: -w / 4, width: w, height: w / 2), cornerRadius: w / 6, style: .continuous),
                           with: .color(Self.colors[i % Self.colors.count]))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A fixed pseudo-random number in 0..<1 for piece `i`, so a fall looks the same each time.
    private func rnd(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return x - x.rounded(.down)
    }
}

private struct NoopConfettiModifier: ViewModifier {
    let trigger: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start: Date?

    func body(content: Content) -> some View {
        content
            .overlay { if let start { NoopConfettiFall(start: start) } }
            .onChange(of: trigger) { old, new in
                guard !old, new, !reduceMotion, start == nil else { return }
                let now = Date()
                start = now
                Task {
                    try? await Task.sleep(for: .seconds(NoopConfettiFall.life))
                    if start == now { start = nil }
                }
            }
    }
}

extension View {
    /// Soft confetti falls over this view once each time `trigger` turns true.
    func noopConfetti(_ trigger: Bool) -> some View { modifier(NoopConfettiModifier(trigger: trigger)) }
}
#endif
