import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

extension View {
    /// A Breathe session fills the phone: the HTML's 56 pt header offset below the status bar, the
    /// window's own width (the shell can propose more during a transition), and the home indicator.
    func sessionFrame() -> some View {
        modifier(NoopBreatheSessionFrame())
    }
}

private struct NoopBreatheSessionFrame: ViewModifier {
    @Environment(\.noopWindow) private var window

    func body(content: Content) -> some View {
        content
            .padding(.top, 58)
            .frame(width: window.fullIfMeasured)
            .frame(maxHeight: .infinity)
    }
}

/// `viewBox 0 0 340 76`, `preserveAspectRatio: none`: the pace band, the dashed pace line, the heart.
struct NoopBreatheTrace: View {
    let heart: [Double]
    let pace: [Double]

    var body: some View {
        Canvas { context, size in
            let sx = size.width / 340, sy = size.height / 76
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }
            let paceY = pace.map { 62 - $0 * 46 }
            let xs = (0..<max(heart.count, pace.count)).map { Double($0) / 95 * 340 }

            var band = Path()
            band.move(to: pt(0, 72))
            if paceY.count > 2 {
                for (i, y) in paceY.enumerated() { band.addLine(to: pt(xs[i], y)) }
            }
            band.addLine(to: pt(340, 72))
            band.closeSubpath()
            context.fill(band, with: .color(NoopHTMLColor.blue.opacity(0.10)))

            if paceY.count > 1 {
                var line = Path()
                for (i, y) in paceY.enumerated() {
                    i == 0 ? line.move(to: pt(xs[i], y)) : line.addLine(to: pt(xs[i], y))
                }
                context.stroke(line, with: .color(Color(hex: 0x9FE2FB).opacity(0.34)),
                               style: StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
            }
            if heart.count > 1 {
                var line = Path()
                for (i, v) in heart.enumerated() {
                    let y = max(6, min(70, 68 - (v - 54) / 24 * 60))
                    i == 0 ? line.move(to: pt(xs[i], y)) : line.addLine(to: pt(xs[i], y))
                }
                context.stroke(line, with: .color(Color(hex: 0x9FE2FB)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

/// `viewBox 0 0 320 128`: the response curve, a dashed drop-line at the peak, a dot per candidate.
struct NoopBreatheCurve: View {
    let sweep: NoopBreatheSweep
    /// Demo only: the HTML's hand-placed candidate positions, not ones derived from amplitudes.
    var htmlPoints = false
    private static let html: [(Double, Double)] = [(14, 106), (112, 40), (168, 34), (258, 98), (306, 106)]

    var body: some View {
        Canvas { context, size in
            // Default preserveAspectRatio (xMidYMid meet): uniform scale, centred.
            let scale = min(size.width / 320, size.height / 128)
            let ox = (size.width - 320 * scale) / 2, oy = (size.height - 128 * scale) / 2
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * scale, y: oy + y * scale) }

            let ordered = sweep.points.sorted { $0.bpm > $1.bpm }
            let scored = ordered.compactMap(\.amplitude)
            let lo = scored.min() ?? 0, hi = scored.max() ?? 1
            let n = max(ordered.count - 1, 1)
            let placed: [(x: Double, y: Double, point: NoopBreatheSweep.Point)] = ordered.enumerated().compactMap { i, p in
                guard let a = p.amplitude else { return nil }
                if htmlPoints, i < Self.html.count { return (Self.html[i].0, Self.html[i].1, p) }
                let x = 14 + Double(i) / Double(n) * 292
                let y = hi > lo ? 106 - (a - lo) / (hi - lo) * 72 : 70
                return (x, y, p)
            }
            if placed.count > 1 {
                // Catmull-Rom through the scored candidates, as a smooth response curve.
                var curve = Path()
                curve.move(to: pt(placed[0].x, placed[0].y))
                for i in 0..<(placed.count - 1) {
                    let p0 = placed[max(0, i - 1)], p1 = placed[i], p2 = placed[i + 1], p3 = placed[min(placed.count - 1, i + 2)]
                    let c1 = pt(p1.x + (p2.x - p0.x) / 6, p1.y + (p2.y - p0.y) / 6)
                    let c2 = pt(p2.x - (p3.x - p1.x) / 6, p2.y - (p3.y - p1.y) / 6)
                    curve.addCurve(to: pt(p2.x, p2.y), control1: c1, control2: c2)
                }
                context.stroke(curve, with: .color(Color(hex: 0x9FE2FB).opacity(0.3)), lineWidth: 1.6 * scale)
            }
            let peak = sweep.peak
            if let peak, let top = placed.first(where: { $0.point == peak }) {
                var drop = Path()
                drop.move(to: pt(top.x, top.y))
                drop.addLine(to: pt(top.x, 112))
                context.stroke(drop, with: .color(Color(hex: 0x9FE2FB).opacity(0.35)),
                               style: StrokeStyle(lineWidth: 1 * scale, dash: [3 * scale, 4 * scale]))
            }
            for p in placed {
                let isPeak = p.point == peak
                let r = (isPeak ? 6.5 : 4) * scale
                let c = pt(p.x, p.y)
                context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                             with: .color(isPeak ? Color(hex: 0x9FE2FB) : Color(hex: 0x3E6B80)))
            }
            // Rates at the peak and at both ends.
            func label(_ text: String, x: Double, color: Color) {
                context.draw(Text(text.noopLocalized).font(NoopHTMLFont.sans(10 * scale)).foregroundStyle(color),
                             at: pt(x, 126), anchor: UnitPoint(x: 0.5, y: 0.78))
            }
            if let first = ordered.first { label(NoopBreatheWords.rate(first.bpm), x: 14, color: NoopHTMLColor.faint) }
            if let last = ordered.last, ordered.count > 1 { label(NoopBreatheWords.rate(last.bpm), x: 306, color: NoopHTMLColor.faint) }
            if let peak, let top = placed.first(where: { $0.point == peak }) {
                label(NoopBreatheWords.rate(peak.bpm), x: top.x, color: Color(hex: 0x9FE2FB))
            }
        }
    }
}
