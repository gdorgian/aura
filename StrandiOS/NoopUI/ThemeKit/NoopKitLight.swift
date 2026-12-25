import SwiftUI

// MARK: - Light round a ring or a control
//
// Light is a gradient that falls off steeply from the edge it belongs to: a few plain fills, no blur and no shadow.

enum NoopKitLight {
    /// How bright it is, by share of its reach.
    private static let fall: [(at: Double, alpha: Double)] = [(0, 0.46), (0.08, 0.37), (0.18, 0.28), (0.3, 0.2), (0.45, 0.125), (0.6, 0.07), (0.78, 0.026), (1, 0)]

    /// From the middle of a shape: even up to its edge at `edge`, then the fall.
    static func out(_ color: Color, edge: Double, strength: Double) -> [Gradient.Stop] {
        [.init(color: color.opacity(fall[0].alpha * strength), location: 0)] + after(color, edge, strength)
    }

    /// Both ways from the edge, half as bright inwards; `inwards` off leaves the inside dark.
    static func both(_ color: Color, edge: Double, strength: Double, inwards: Bool) -> [Gradient.Stop] {
        (inwards ? fall.reversed().map { .init(color: color.opacity($0.alpha * 0.5 * strength), location: edge * (1 - $0.at)) }
                 : [.init(color: .clear, location: 0), .init(color: .clear, location: edge)]) + after(color, edge, strength)
    }

    /// The page's light, by share of its way down.
    static func page(_ color: Color) -> [Gradient.Stop] {
        (0...12).map { i in
            let t = Double(i) / 12
            return .init(color: color.opacity(0.27 * (1 - t) * (1 - t) * (1 + 2 * t)), location: t)
        }
    }

    private static func after(_ color: Color, _ edge: Double, _ strength: Double) -> [Gradient.Stop] {
        fall.map { .init(color: color.opacity($0.alpha * strength), location: edge + $0.at * (1 - edge)) }
    }
}

extension GraphicsContext {
    /// The light of a ring's arc, angles in radians: one wide stroke, and half a disc at each end of an open arc.
    func kitLight(_ center: CGPoint, _ radius: CGFloat, width: CGFloat, reach: CGFloat, from start: Double, to end: Double,
                  color: Color, strength: Double) {
        let half = width / 2 + reach, out = NoopKitLight.out(color, edge: width / 2 / half, strength: strength)
        let across = out.reversed().map { Gradient.Stop(color: $0.color, location: 0.5 - $0.location / 2) }
            + out.map { Gradient.Stop(color: $0.color, location: 0.5 + $0.location / 2) }
        var arc = Path()
        arc.addArc(center: center, radius: radius, startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        stroke(arc, with: .radialGradient(Gradient(stops: across), center: center, startRadius: radius - half, endRadius: radius + half),
               style: StrokeStyle(lineWidth: 2 * half, lineCap: .butt))
        guard end - start < 2 * .pi - 0.001 else { return }
        for (angle, from) in [(start, start - .pi), (end, end)] {
            let at = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            var cap = Path()
            cap.addArc(center: at, radius: half, startAngle: .radians(from), endAngle: .radians(from + .pi), clockwise: false)
            cap.closeSubpath()
            fill(cap, with: .radialGradient(Gradient(stops: out), center: at, startRadius: 0, endRadius: half))
        }
    }
}

/// A still light from the middle of the page's top edge.
struct NoopKitTopLight: View {
    let color: NoopKitColor
    var height: CGFloat = 250

    var body: some View {
        EllipticalGradient(stops: NoopKitLight.page(Color(hex: color)), center: .top, startRadiusFraction: 0, endRadiusFraction: 0.96)
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// The light round a box: four strips and four quarter discs.
struct NoopKitEdgeLight: View {
    let color: Color
    let corner: CGFloat
    var strength = 1.0
    var inwards = true
    private static let reach: CGFloat = 9

    var body: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size).insetBy(dx: Self.reach, dy: Self.reach)
            let corner = min(corner, min(box.width, box.height) / 2), far = corner + Self.reach
            let light = Gradient(stops: NoopKitLight.both(color, edge: corner / far, strength: strength, inwards: inwards)), inner = box.insetBy(dx: corner, dy: corner)
            for (x, y, angle) in [(inner.minX, inner.minY, 180.0), (inner.maxX, inner.minY, 270), (inner.maxX, inner.maxY, 0), (inner.minX, inner.maxY, 90)] {
                let c = CGPoint(x: x, y: y)
                var quarter = Path()
                quarter.move(to: c)
                quarter.addArc(center: c, radius: far, startAngle: .degrees(angle), endAngle: .degrees(angle + 90), clockwise: false)
                quarter.closeSubpath()
                context.fill(quarter, with: .radialGradient(light, center: c, startRadius: 0, endRadius: far))
            }
            func strip(_ rect: CGRect, _ from: CGPoint, _ to: CGPoint) {
                context.fill(Path(rect), with: .linearGradient(light, startPoint: from, endPoint: to))
            }
            strip(CGRect(x: inner.minX, y: inner.minY - far, width: inner.width, height: far), CGPoint(x: 0, y: inner.minY), CGPoint(x: 0, y: inner.minY - far))
            strip(CGRect(x: inner.minX, y: inner.maxY, width: inner.width, height: far), CGPoint(x: 0, y: inner.maxY), CGPoint(x: 0, y: inner.maxY + far))
            strip(CGRect(x: inner.minX - far, y: inner.minY, width: far, height: inner.height), CGPoint(x: inner.minX, y: 0), CGPoint(x: inner.minX - far, y: 0))
            strip(CGRect(x: inner.maxX, y: inner.minY, width: far, height: inner.height), CGPoint(x: inner.maxX, y: 0), CGPoint(x: inner.maxX + far, y: 0))
        }
        .padding(-Self.reach)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension NoopThemeRecipe {
    /// The corners of a lit control.
    static let litCorner: CGFloat = 10
    /// What the buttons at the top of a page and the selected tab glow in.
    var light: Color { Color(hex: selected ?? tones.neutral) }
}

private struct NoopKitLit: ViewModifier {
    let inner: Bool
    @Environment(\.noopRecipe) private var recipe

    func body(content: Content) -> some View {
        content.background {
            if let recipe, recipe.lit {
                let box = RoundedRectangle(cornerRadius: NoopThemeRecipe.litCorner, style: .circular)
                ZStack {
                    NoopKitEdgeLight(color: recipe.light, corner: NoopThemeRecipe.litCorner, strength: inner ? 0.6 : 1)
                    box.fill(Color(hex: recipe.card.fill))
                    if inner {
                        // Behind the sign.
                        box.fill(RadialGradient(colors: [recipe.light.opacity(0.3), recipe.light.opacity(0.13), recipe.light.opacity(0)],
                                                center: .center, startRadius: 0, endRadius: 17))
                    }
                    box.strokeBorder(recipe.light.opacity(0.42), lineWidth: 1)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// A control at the top of a page, for a recipe that lights them; `inner` on every page but Today.
    func noopKitLit(inner: Bool = false) -> some View { modifier(NoopKitLit(inner: inner)) }
}
