import SwiftUI

/// The wear streak's flame: on You, and its picture in What's New.
struct NoopFlameFire: View {
    let skin: NoopFlameSkin
    let lit: Bool
    let w: CGFloat
    let h: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            // Outer: the skin's deepest colour, darker toward the base.
            NoopFlameShape().fill(skin.outer[2])
            NoopFlameShape().fill(LinearGradient(colors: [.clear, .black.opacity(0.24)], startPoint: .center, endPoint: .bottom))
            // Middle and core, each sitting on the base.
            NoopFlameShape()
                .fill(LinearGradient(colors: [skin.outer[1], skin.outer[0]], startPoint: .top, endPoint: .bottom))
                .frame(width: w * 0.74, height: h * 0.76)
            NoopFlameShape()
                .fill(LinearGradient(colors: [skin.core[1], skin.core[0]], startPoint: .top, endPoint: .bottom))
                .frame(width: w * 0.52, height: h * 0.54)
            // The gloss: a soft light down the left shoulder.
            Ellipse()
                .fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                .frame(width: w * 0.13, height: h * 0.36)
                .rotationEffect(.degrees(-24))
                .offset(x: -w * 0.24, y: -h * 0.36)
        }
        .frame(width: w, height: h)
        .mask(NoopFlameShape())
        .saturation(lit ? 1 : 0.7)
        .opacity(lit ? 1 : 0.5)
    }
}

/// A flame: a round base, a lick on the left shoulder and a tip leaning a little right.
struct NoopFlameShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.54, 0))
        path.addCurve(to: p(0.94, 0.64), control1: p(0.66, 0.16), control2: p(0.98, 0.38))
        path.addCurve(to: p(0.5, 1), control1: p(0.92, 0.88), control2: p(0.74, 1))
        path.addCurve(to: p(0.06, 0.64), control1: p(0.26, 1), control2: p(0.06, 0.86))
        path.addCurve(to: p(0.28, 0.24), control1: p(0.06, 0.46), control2: p(0.18, 0.34))
        path.addCurve(to: p(0.4, 0.42), control1: p(0.3, 0.33), control2: p(0.34, 0.39))
        path.addCurve(to: p(0.54, 0), control1: p(0.38, 0.26), control2: p(0.46, 0.1))
        path.closeSubpath()
        return path
    }
}
