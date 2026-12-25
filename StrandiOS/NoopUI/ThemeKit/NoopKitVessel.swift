import SwiftUI

// MARK: - A score as a liquid in a round glass
//
// The level is the score. Strain's target is a pale mark on the rim, at the height the liquid would have. The level rises
// once, when it comes into view, and then stands still. Every colour is worked out from the score's own.

/// Plain numbers, so the drawing can be checked away from the app.
struct NoopKitLiquid: Equatable {
    struct Tone: Equatable {
        var red, green, blue: Double
        init(_ red: Double, _ green: Double, _ blue: Double) { self.red = red; self.green = green; self.blue = blue }
        init(_ hex: UInt32) { self.init(Double(hex >> 16 & 0xff) / 255, Double(hex >> 8 & 0xff) / 255, Double(hex & 0xff) / 255) }
        var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
        var hex: UInt32 { [red, green, blue].reduce(0) { $0 << 8 | UInt32((min(1, max(0, $1)) * 255).rounded()) } }
        var light: Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        func times(_ k: Double) -> Tone { Tone(red * k, green * k, blue * k) }
        func toWhite(_ part: Double) -> Tone { Tone(red + (1 - red) * part, green + (1 - green) * part, blue + (1 - blue) * part) }
    }

    let top, foot, rim: Tone

    /// Colours chosen by eye; any other colour is worked out.
    private static let chosen: [UInt32: (UInt32, UInt32, UInt32)] = [
        0x43D08F: (0x2F9A69, 0x1F7C56, 0x8FF0C3), 0xF2C75C: (0xB07F22, 0x86590F, 0xF6DB95), 0xFF8078: (0xC4524F, 0x92333A, 0xFFB9B2),
        0xB5A6FA: (0x8872DC, 0x6049B4, 0xCFC5FF), 0x74A7FF: (0x4C7BDE, 0x3459B4, 0xA9C9FF), 0x62CBEA: (0x2583A3, 0x17627F, 0xA5E4F7),
        0xF5AD62: (0xB06C26, 0x864D16, 0xFFD5A3), 0xD9CBB0: (0x857A62, 0x655B47, 0xEDE3CD),
    ]

    /// Deeper than the score's colour, so a pale figure reads on it.
    init(_ tone: Tone) {
        if let own = Self.chosen[tone.hex] {
            top = Tone(own.0); foot = Tone(own.1); rim = Tone(own.2)
        } else {
            let k = min(0.73, pow(0.23 / max(0.01, tone.light), 1 / 2.4))
            top = tone.times(k); foot = tone.times(k * 0.73); rim = tone.toWhite(0.45)
        }
    }

    /// No reading: grey glass.
    static let empty = NoopKitLiquid(top: Tone(0x51626D), foot: Tone(0x3C4B55), rim: Tone(0x93A2AC))
    private init(top: Tone, foot: Tone, rim: Tone) { self.top = top; self.foot = foot; self.rim = rim }
}

extension NoopKitLiquid.Tone {
    init(of color: Color) {
        let c = color.resolve(in: EnvironmentValues())
        self.init(Double(c.red), Double(c.green), Double(c.blue))
    }
}

enum NoopKitGlass {
    /// How far the light goes past the glass, as a part of its width.
    static let reach = 0.16

    /// `fill` nil draws the empty glass. `side` is the glass, in the middle of `size`.
    static func draw(_ g: GraphicsContext, _ size: CGSize, side: CGFloat, fill: Double?, tone: NoopKitLiquid.Tone?, target: ClosedRange<Double>?,
                     mark: Color, light: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = side / 2, far = side * reach
        let liquid = tone.map(NoopKitLiquid.init) ?? .empty
        let box = CGRect(x: c.x - r, y: c.y - r, width: side, height: side), ball = Path(ellipseIn: box)
        if let color = tone?.color, fill != nil, light > 0 {
            let edge = r / (r + far)
            g.fill(Path(ellipseIn: box.insetBy(dx: -far, dy: -far)), with: .radialGradient(Gradient(stops: [
                .init(color: color.opacity(0), location: edge - 0.02), .init(color: color.opacity(0.42 * light), location: edge),
                .init(color: color.opacity(0.17 * light), location: edge + (1 - edge) * 0.4), .init(color: color.opacity(0), location: 1),
            ]), center: c, startRadius: 0, endRadius: r + far))
        }
        let night = Color(.sRGB, red: 0.039, green: 0.094, blue: 0.125)
        g.fill(ball, with: .color(Color(.sRGB, red: 0.078, green: 0.141, blue: 0.176).opacity(0.5)))
        g.fill(ball, with: .color(liquid.rim.color.opacity(0.16)))
        if let fill {
            let y = box.maxY - side * min(0.975, max(0.03, fill)), sway = side * 0.022
            func surface(_ up: CGFloat, _ turn: Double, closed: Bool) -> Path {
                Path { p in
                    for i in 0...40 {
                        let t = Double(i) / 40, at = CGPoint(x: box.minX + side * t, y: y - up + sway * sin(t * 2.1 * .pi + turn))
                        if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                    }
                    guard closed else { return }
                    p.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
                    p.addLine(to: CGPoint(x: box.minX, y: box.maxY))
                    p.closeSubpath()
                }
            }
            var inside = g
            inside.clip(to: ball)
            inside.fill(surface(side * 0.012, 2.6, closed: true), with: .color(liquid.foot.color.opacity(0.85)))
            let water = surface(0, -0.5, closed: true)
            inside.fill(water, with: .linearGradient(Gradient(colors: [liquid.top.color, liquid.foot.color]), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: box.maxY)))
            // A small figure needs a deeper liquid.
            if side < 60 { inside.fill(water, with: .color(night.opacity(0.26))) }
            inside.stroke(surface(0, -0.5, closed: false), with: .color(liquid.rim.color.opacity(0.95)), lineWidth: max(1.2, side * 0.011))
        }
        // The glass: a darker shoulder inside the rim, the rim, and two lights.
        g.fill(ball, with: .radialGradient(Gradient(stops: [.init(color: night.opacity(0), location: 0.8), .init(color: night.opacity(0.24), location: 1)]),
                                           center: c, startRadius: 0, endRadius: r))
        let line = max(1.8, side * 0.02)
        g.stroke(Path(ellipseIn: box.insetBy(dx: line / 2, dy: line / 2)), with: .color(liquid.rim.color.opacity(fill == nil ? 0.55 : 0.92)), lineWidth: line)
        for (x, y, wide, high, turn, strength) in [(-0.44, -0.7, 0.125, 0.055, -32.0, 0.72), (0.47, -0.7, 0.07, 0.034, 32, 0.4)] {
            var q = g
            q.translateBy(x: c.x + x * r, y: c.y + y * r)
            q.rotate(by: .degrees(turn))
            q.fill(Path(ellipseIn: CGRect(x: -wide * r, y: -high * r, width: 2 * wide * r, height: 2 * high * r)),
                   with: .linearGradient(Gradient(colors: [.white.opacity(strength), .white.opacity(strength * 0.45)]),
                                         startPoint: CGPoint(x: 0, y: -high * r), endPoint: CGPoint(x: 0, y: high * r)))
        }
        if let target {
            // A height on the glass, as an angle on its right side.
            func angle(_ v: Double) -> Angle { .radians(-asin(2 * min(1, max(0, v)) - 1)) }
            var arc = Path()
            arc.addArc(center: c, radius: r + side * 0.045, startAngle: angle(target.lowerBound), endAngle: angle(target.upperBound), clockwise: true)
            g.stroke(arc, with: .color(mark), style: StrokeStyle(lineWidth: max(3, side * 0.026), lineCap: .round))
        }
    }
}

struct NoopKitVessel: View {
    let recipe: NoopThemeRecipe
    let fill: Double
    /// Nil when not measured: the empty glass.
    let color: Color?
    var target: ClosedRange<Double>? = nil

    var body: some View {
        let tone = color.map(NoopKitLiquid.Tone.init(of:))
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { frame in
                    let side = min(frame.size.width, frame.size.height), far = side * NoopKitGlass.reach
                    NoopSlotClock(continuous: false) { _, reveal in
                        Canvas { g, size in
                            NoopKitGlass.draw(g, size, side: side, fill: tone == nil ? nil : min(1, max(0, fill)) * reveal, tone: tone, target: target,
                                              mark: recipe.letters, light: side < 100 ? 0.6 : 1)
                        }
                    }
                    .padding(-far)
                }
            }
            .accessibilityHidden(true)
    }
}

extension View {
    /// A figure on the glass: pale, with a dark shadow, so it holds on air and on liquid.
    func noopKitOnGlass(_ recipe: NoopThemeRecipe) -> some View {
        foregroundStyle(recipe.letters).shadow(color: Color(hex: 0x0A1C24).opacity(0.75), radius: 4, y: 1)
    }
}
