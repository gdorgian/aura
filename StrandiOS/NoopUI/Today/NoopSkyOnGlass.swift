#if os(iOS)
import SwiftUI
import StrandDesign

// The weather on Today's glass, as Apple Weather does it (technique only, all drawn here):
// rain splashes on the top card's edge and snow settles on it; drops sit and slide on the glass in front of
// the sky; frost creeps in from the screen's edges on a freezing day. Each moving part is drawn off the main
// thread (`NoopInk`) and rests with the sky (scrolled away, another page, Reduce Motion, Low Power).

extension EnvironmentValues {
    /// The weather Today's sky shows, for the cards it lands on; nil when the sky is off.
    @Entry var noopSkyWeather: DaySky.Now? = nil
    /// How frozen Today's glass is, 0...1 (`NoopGlassFrost.amount`): 0 when it is above freezing or the sky is off.
    @Entry var noopSkyFrost: Double = 0
}

extension View {
    /// Rain splashes on this card's top edge, or snow settles there, when Today's sky shows it.
    func noopCardWeather() -> some View { modifier(NoopCardWeather()) }
    /// Frost around the inside of this shape's rim on a freezing day, as on the glass.
    func noopFrostRim<S: Shape>(_ shape: S) -> some View { modifier(NoopFrostRim(shape: shape)) }
}

private struct NoopFrostRim<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.noopSkyFrost) private var frost

    func body(content: Content) -> some View {
        content.overlay {
            if frost > 0 {
                GeometryReader { g in
                    // Deeper the colder, in proportion to the shape, so a button and a ring freeze alike.
                    let w = min(g.size.width, g.size.height) * (0.04 + 0.05 * frost)
                    Rectangle()
                        .fill(.white)
                        .colorEffect(ShaderLibrary.noopFrostTexture())
                        .mask { shape.stroke(.white, lineWidth: w * 2).blur(radius: w * 0.4) }
                        .clipShape(shape)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 3), value: frost > 0)
    }
}

private struct NoopCardWeather: ViewModifier {
    @Environment(\.noopSkyWeather) private var sky

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let sky, NoopCardEdgeWeather.shows(sky.condition), !DaySky.testOff.contains("edges") {
                NoopCardEdgeWeather(now: sky)
                    .frame(height: NoopCardEdgeWeather.band)
                    .offset(y: -NoopCardEdgeWeather.band + 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The strip just above a card's top edge, where the weather lands. The edge is the strip's bottom less 2 pt.
struct NoopCardEdgeWeather: View {
    let now: DaySky.Now

    static let band: CGFloat = 30
    static func shows(_ c: DaySky.Condition) -> Bool { [.drizzle, .rain, .downpour, .storm, .snow].contains(c) }

    var body: some View {
        if now.condition == .snow {
            // The settled snow lies still under the flakes.
            Canvas { ctx, size in Self.rim(in: ctx, size: size, more: NoopWeatherSky.snowStrength(perHour: now.snowPerHour)) }
                .overlay { NoopInk(drawing: Flakes(now: now), perSecond: 15) }
        } else {
            NoopInk(drawing: Splashes(now: now))
        }
    }

    /// Drops land along the edge, off the rounded corners: a flat crown spreads and fades while two or three
    /// droplets jump up and fall back. How many and how big follow the rain measured now.
    private struct Splashes: NoopInkDrawing {
        let now: DaySky.Now

        func draw(_ pen: inout NoopInkPen, size: CGSize, time t: Double, reveal: Double) {
            let heavy = now.condition == .downpour || now.condition == .storm
            let fine = now.condition == .drizzle
            let (more, _) = NoopWeatherSky.rainStrength(perHour: now.rainPerHour, fine: fine, heavy: heavy)
            let edge = Double(size.height) - 2
            let inset = 20.0, span = Double(size.width) - 2 * inset
            guard span > 0 else { return }
            let life = 0.36, gravity = 420.0
            let scale = fine ? 0.6 : heavy ? 1.2 : 1
            for i in 0..<Int((8 * more).rounded()) {
                let period = 0.6 + 0.9 * unit(Double(i) * 1.7)
                let k = t / period + unit(Double(i) * 3.1)
                let cycle = floor(k)
                let u = (k - cycle) * period / life
                // The drop on its way down, the last few points before it lands, so a splash reads as rain hitting
                // the card rather than a spark.
                let toImpact = period * (1 - (k - cycle))
                if toImpact < 0.07 {
                    let next = Double(i) * 13.7 + (cycle + 1) * 1.31
                    let nx = inset + span * unit(next)
                    let head = edge - 1 - 260 * toImpact
                    pen.streak(from: CGPoint(x: nx, y: head - 9 * scale), to: CGPoint(x: nx, y: head), width: 1.1 * scale,
                               NoopInkPen.white(0), NoopInkPen.white(0.55))
                }
                guard u < 1 else { continue }
                let seed = Double(i) * 13.7 + cycle * 1.31
                let x = inset + span * unit(seed)
                let s = scale * (1.0 + 0.8 * unit(seed + 2))
                let w = (4 + 14 * u) * s
                pen.oval(x: x, y: edge - 0.1, width: w, height: 2.6, NoopInkPen.white(0.65 * (1 - u) * (1 - u)))
                let tau = u * life
                for j in 0..<3 {
                    let sj = seed + Double(j) * 5.3
                    let vx = (unit(sj) * 2 - 1) * 42 * s
                    let vy = (50 + 40 * unit(sj + 1)) * s
                    let py = edge - 1 - vy * tau + 0.5 * gravity * tau * tau
                    guard py <= edge else { continue }
                    let r = (0.7 + 0.5 * unit(sj + 2)) * s
                    pen.oval(x: x + vx * tau, y: py, width: r * 2, height: r * 2, NoopInkPen.white(0.9 * (1 - u)))
                }
            }
        }
    }

    /// The top of the settled snow: a thin uneven rim along the edge, thicker the harder it snows.
    private nonisolated static func rimTop(_ x: Double, size: CGSize, more: Double) -> Double {
        let w = Double(size.width), inset = 12.0
        let taper = min(1, (x - inset) / 18, (w - inset - x) / 18)
        let lump = 0.7 + 0.18 * sin(x / 23 + 1.3) + 0.12 * sin(x / 8.7)
        return Double(size.height) - 1.4 - rimDepth(more) * max(0, taper) * lump
    }

    private nonisolated static func rimDepth(_ more: Double) -> Double { 1.4 + 1.3 * min(1.5, more) }

    private static func rim(in ctx: GraphicsContext, size: CGSize, more: Double) {
        let foot = Double(size.height) - 1.4, w = Double(size.width), inset = 12.0
        guard w > 2 * inset + 20 else { return }
        var rim = Path()
        rim.move(to: CGPoint(x: inset, y: foot))
        for x in stride(from: inset, through: w - inset, by: 3) { rim.addLine(to: CGPoint(x: x, y: rimTop(x, size: size, more: more))) }
        rim.addLine(to: CGPoint(x: w - inset, y: foot))
        rim.closeSubpath()
        ctx.fill(rim, with: .linearGradient(Gradient(colors: [.white.opacity(0.85), .white.opacity(0.5)]),
                                            startPoint: CGPoint(x: 0, y: foot - 0.6 - rimDepth(more)), endPoint: CGPoint(x: 0, y: foot)))
    }

    /// Flakes that land on the rim, sit, and melt away.
    private struct Flakes: NoopInkDrawing {
        let now: DaySky.Now

        func draw(_ pen: inout NoopInkPen, size: CGSize, time t: Double, reveal: Double) {
            let more = NoopWeatherSky.snowStrength(perHour: now.snowPerHour)
            let w = Double(size.width), inset = 12.0
            guard w > 2 * inset + 20 else { return }
            for i in 0..<Int((6 * more).rounded()) {
                let period = 3.5 + 2.5 * unit(Double(i) * 2.9)
                let k = t / period + unit(Double(i) * 6.1)
                let cycle = floor(k)
                let f = (k - cycle) * period
                let seed = Double(i) * 9.1 + cycle * 2.7
                let x0 = inset + 10 + (w - 2 * inset - 20) * unit(seed)
                let r = 1.1 + 0.7 * unit(seed + 1)
                let fall = 1.1
                let rest = rimTop(x0, size: size, more: more) - r * 0.4
                let y: Double, x: Double, a: Double
                if f < fall {
                    let p = f / fall
                    y = rest - 22 * (1 - p)
                    x = x0 + sin(f * 3 + seed) * 2.5 * (1 - p)
                    a = min(1, p * 4) * 0.8
                } else {
                    y = rest
                    x = x0
                    a = 0.8 * max(0, 1 - (f - fall) / (period - fall))
                }
                pen.oval(x: x, y: y, width: r * 2, height: r * 2, NoopInkPen.white(a))
            }
        }
    }

    nonisolated static func unit(_ x: Double) -> Double { let v = sin(x * 12.9898 + 4.1414) * 43_758.5453; return v - floor(v) }
}

/// Raindrops on the glass in front of the sky. Each one lands, sits, and either dries away or, once it is big
/// enough, runs down, quicker as it goes, leaving a line of tiny droplets behind. More drops in harder rain.
/// A drop is a small lens: it shows the sky upside down, dark at its top and bright at its foot.
struct NoopGlassDrops: NoopInkDrawing {
    let now: DaySky.Now

    func draw(_ pen: inout NoopInkPen, size: CGSize, time t: Double, reveal: Double) {
        let heavy = now.condition == .downpour || now.condition == .storm
        let fine = now.condition == .drizzle
        let (more, _) = NoopWeatherSky.rainStrength(perHour: now.rainPerHour, fine: fine, heavy: heavy)
        let w = Double(size.width), h = Double(size.height) * 0.8
        let u = NoopCardEdgeWeather.unit
        // Lightning lights every drop on the glass at once.
        let glint = now.condition == .storm ? NoopWeatherSky.flashStrength(t) : 0
        for i in 0..<Int((26 * more).rounded()) {
            let period = 9 + 10 * u(Double(i) * 2.3)
            let k = t / period + u(Double(i) * 4.7)
            let cycle = floor(k)
            let f = (k - cycle) * period
            let seed = Double(i) * 7.1 + cycle * 3.3
            let x0 = w * u(seed), y0 = h * 0.9 * u(seed + 1)
            var r = (fine ? 1.2 : 1.6) + 3.2 * pow(u(seed + 2), 2)
            let runs = r > 3 && u(seed + 3) < 0.6
            let sitEnd = period * (0.35 + 0.3 * u(seed + 4))
            var x = x0, y = y0
            var a = min(1, f / 0.12)
            if runs && f > sitEnd {
                let s = f - sitEnd
                let speed = 60 + 90 * u(seed + 5)
                let travel = speed * (s - 0.5 * (1 - exp(-s / 0.5)))
                y = y0 + travel
                x = x0 + sin(s * 2.6 + seed) * 1.6
                r *= max(0.6, 1 - s * 0.12)
                a *= max(0, 1 - max(0, y - h) / 40)
                // The trail: droplets left behind, drying from the oldest.
                var ty = y0 + 6
                while ty < y - r * 2 {
                    let age = (ty - y0) / max(1, travel)
                    let tr = r * (0.22 + 0.18 * u(ty + seed))
                    let ta = 0.8 * (0.35 + 0.65 * age) * max(0, 1 - (f - sitEnd) / (period - sitEnd))
                    lens(&pen, x: x0 + sin((ty - y0) / speed * 2.6 + seed) * 1.6, y: ty, r: tr, a: ta, glint: glint)
                    ty += 7 + 6 * u(ty * 0.37 + seed)
                }
            } else {
                // Dries away over the last second and a half.
                a *= min(1, max(0, (period - f) / 1.5))
            }
            // A drop that just hit the glass spreads a faint ring as it settles.
            if f < 0.3 {
                let p = f / 0.3, rr = r * (1.2 + 1.6 * p)
                pen.oval(x: x0, y: y0, width: rr * 2, height: rr * 2, NoopInkPen.white(0.28 * (1 - p)), line: 0.7)
            }
            if a > 0.01 { lens(&pen, x: x, y: y, r: r, a: a, glint: glint) }
        }
    }

    private func lens(_ pen: inout NoopInkPen, x: Double, y: Double, r: Double, a: Double, glint: Double) {
        pen.oval(x: x, y: y, width: r * 2, height: r * 2.2, NoopInkPen.black(0.22 * a), foot: NoopInkPen.white(0.3 * a))
        pen.oval(x: x, y: y, width: r * 2, height: r * 2.2, NoopInkPen.black(0.16 * a), line: 0.6)
        let hr = max(0.5, r * 0.32), hx = x - r * 0.42, hy = y - r * 0.6
        pen.oval(x: hx, y: hy, width: hr, height: hr, NoopInkPen.white(0.75 * a))
        if glint > 0 {
            // A flash: the drop's rim and highlight catch the light.
            pen.oval(x: x, y: y, width: r * 2, height: r * 2.2, NoopInkPen.white(0.55 * glint * a), line: 0.8)
            pen.oval(x: hx, y: hy, width: hr * 2, height: hr * 2, NoopInkPen.white(0.9 * glint * a))
        }
    }
}

/// Frost on the glass on a freezing day: crystals from the screen's top and sides, deepest in the corners,
/// reaching further the colder it is. It creeps in once when the sky appears, then holds still and costs
/// nothing per frame.
struct NoopGlassFrost: View {
    /// 0...1: how far in it reaches.
    let amount: Double
    @State private var shown = 0.0
    /// How far the drawing starts left of the screen (the sky reaches past both sides).
    @State private var lead: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How much frost a temperature brings: none above 0 °C, some at 0 °C, all of it from -11 °C.
    static func amount(tempC: Double) -> Double { tempC > 0 ? 0 : min(1, 0.35 + -tempC * 0.06) }

    var body: some View {
        Rectangle()
            .fill(.white)
            .modifier(NoopFrostEffect(amount: shown, lead: lead))
            // Sideways only: scrolling never changes it, so it never redraws the frost.
            .onGeometryChange(for: CGFloat.self) { -$0.frame(in: .global).minX } action: { lead = max(0, $0) }
            .onAppear { grow(to: amount, over: 6) }
            .onChange(of: amount) { _, a in grow(to: a, over: 3) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func grow(to a: Double, over seconds: Double) {
        if reduceMotion { shown = a } else { withAnimation(.easeOut(duration: seconds)) { shown = a } }
    }
}

private struct NoopFrostEffect: ViewModifier, Animatable {
    var amount: Double
    let lead: CGFloat
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func body(content: Content) -> some View {
        let a = Float(amount), l = Float(lead)
        return content.visualEffect { view, proxy in
            // The screen is the drawing less what hangs past each side.
            let screen = Float(proxy.size.width) - 2 * l
            return view.colorEffect(ShaderLibrary.noopGlassFrost(.float(l), .float(screen), .float(a)))
        }
    }
}
#endif
