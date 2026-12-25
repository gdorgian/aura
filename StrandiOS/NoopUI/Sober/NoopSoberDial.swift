#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - The Sober dial (22 Dec 2026)
//
// One line for each day, up to the next milestone (`SoberMath.Dial`): days done are lit, today's grows through the
// day. The lines stand where the chip has them (`NoopChipBand`), so the dial becomes the chip line for line. In the first two weeks, while the lines are few, short marks fill the space between them, one an hour at first.
// From a year on the face is closed: 365 lines, the year under way bright over the years before it. So many lines read
// as lines only with a rhythm: every fifth stands tall, the four between it are short and fine.

/// The dial's lines and ring, at any size. It draws again only when its numbers change, or while the lines draw in.
struct NoopSoberDialFace: View, Animatable {
    let dial: SoberMath.Dial
    let tint: Color
    let size: CGFloat
    /// How much of the face is drawn in, 0…1.
    var drawn: Double = 1
    /// Reduce Motion: the lines fade in together.
    var fades = false

    var animatableData: Double {
        get { drawn }
        set { drawn = newValue }
    }

    /// The opening at the top of the ring before the first year, in degrees.
    private static let gap = 24.0

    var body: some View {
        Canvas { ctx, canvas in
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let radius = min(canvas.width, canvas.height) / 2
            let scale = radius / 118
            let closed = dial.years > 0
            let band = NoopChipBand(lines: dial.lines, years: dial.years)
            if fades { ctx.opacity = drawn }
            let shown = fades ? 1 : drawn

            // The ring: how far to the next milestone; full from a year on.
            let ring = radius * 0.93, ringLine = StrokeStyle(lineWidth: max(2, 5 * scale), lineCap: .round)
            // Its end stands over the line of the day. Before a year it keeps its opening, so it closes only then.
            func arc(_ part: Double) -> Path {
                let from = closed ? 0 : Self.gap / 2, to = closed ? 360 * part : min(360 - from, max(from + 0.1, 360 * part))
                return Path { $0.addArc(center: c, radius: ring, startAngle: .degrees(from - 90), endAngle: .degrees(to - 90), clockwise: false) }
            }
            ctx.stroke(arc(1), with: .color(tint.opacity(0.16)), style: ringLine)
            let part = closed ? 1 : (Double(dial.done) + dial.growing) / Double(dial.lines)
            if part * shown > 0 {
                ctx.stroke(arc(part * shown), with: .conicGradient(Gradient(colors: [tint.opacity(0.55), tint, tint.opacity(0.55)]),
                                                                    center: c, angle: .degrees(-90)), style: ringLine)
            }

            // The lines. One path for each brightness, so 365 lines cost as much as one.
            let inner = radius * NoopChipBand.dial.lowerBound, outer = radius * NoopChipBand.dial.upperBound
            let dense = band.dense
            func at(_ degrees: Double, _ r: CGFloat) -> CGPoint {
                let a = (degrees - 90) * .pi / 180
                return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
            }
            func add(_ i: Int, to path: inout Path, grown: Double = 1) {
                guard grown > 0 else { return }
                let from = band.isTall(i) ? 0.0 : NoopChipBand.short, to = from + (1 - from) * grown, a = 360 * band.turn(i)
                path.move(to: at(a, inner + (outer - inner) * from))
                path.addLine(to: at(a, inner + (outer - inner) * to))
            }
            var ahead = Path(), lit = Path(), today = Path(), fineAhead = Path(), fineLit = Path()
            for i in 0..<dial.lines {
                // On Today's small dial the lines between would close up into a band.
                if dense, scale < 0.5, !band.isTall(i) { continue }
                // Each line grows in after the one before it; the last ends with `drawn`.
                let turn = min(1, max(0, (shown * Double(dial.lines + 8) - Double(i)) / 8))
                if i < dial.done {
                    if band.isTall(i) { add(i, to: &lit, grown: turn) } else { add(i, to: &fineLit, grown: turn) }
                } else {
                    if band.isTall(i) { add(i, to: &ahead, grown: turn) } else { add(i, to: &fineAhead, grown: turn) }
                    if i == dial.done { add(i, to: &today, grown: turn * max(0.06, dial.growing)) }
                }
            }
            let line = StrokeStyle(lineWidth: max(0.6, (dense ? 1.1 : dial.width) * scale), lineCap: .round)
            let glow = StrokeStyle(lineWidth: line.lineWidth * 2.6, lineCap: .round)
            let shine = GraphicsContext.Shading.radialGradient(Gradient(colors: [tint.opacity(0.7), tint, tint.mixedWithWhite(0.45)]),
                                                               center: c, startRadius: inner, endRadius: outer)
            if dense {
                // The circle the lines stand on, which finishes the face inside.
                let circle = inner * NoopChipBand.circle
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - circle, y: c.y - circle, width: circle * 2, height: circle * 2)),
                           with: .color(tint.opacity(0.3)), lineWidth: max(0.5, 0.8 * scale))
                // The years behind the wearer, as stones.
                var stones = Path()
                for (i, ten) in band.stones.enumerated() where Double(i) < shown * Double(band.stones.count) {
                    let p = at(360 * band.stoneTurn(i), circle), r = (ten ? 4.6 : 2.8) * scale
                    stones.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                }
                ctx.fill(stones, with: .color(tint.mixedWithWhite(0.6)))
                let fine = StrokeStyle(lineWidth: 0.5)
                ctx.stroke(fineAhead, with: closed ? .color(tint.opacity(0.3)) : .color(.white.opacity(0.1)), style: fine)
                ctx.stroke(fineLit, with: .color(tint.opacity(0.85)), style: fine)
            }
            // Before a year the lines ahead are dim; after it they are the years behind the wearer, so they stay lit.
            ctx.stroke(ahead, with: closed ? .color(tint.opacity(0.42)) : .color(.white.opacity(0.13)), style: line)
            if !closed { ctx.stroke(lit, with: .color(tint.opacity(0.16)), style: glow) }
            ctx.stroke(lit, with: shine, style: line)
            ctx.stroke(today, with: .color(tint.opacity(0.28)), style: glow)
            ctx.stroke(today, with: .color(tint.mixedWithWhite(0.75)), style: line)

            // The first two weeks: short marks between the lines, lit as the hours pass.
            if dial.marksPerDay > 0 {
                let marks = dial.lines * dial.marksPerDay
                let past = Int((Double(dial.done) + dial.growing) * Double(dial.marksPerDay))
                var gone = Path(), next = Path()
                for k in 0..<marks where (k + 1) % dial.marksPerDay != 0 {
                    guard Double(k) / Double(marks) < shown else { break }
                    let a = 360 * Double(k + 1) / Double(marks)
                    var tick = Path()
                    tick.move(to: at(a, radius * 0.755)); tick.addLine(to: at(a, outer))
                    if k < past { gone.addPath(tick) } else { next.addPath(tick) }
                }
                let thin = StrokeStyle(lineWidth: max(0.6, 1.5 * scale), lineCap: .round)
                ctx.stroke(next, with: .color(.white.opacity(0.12)), style: thin)
                ctx.stroke(gone, with: .color(tint.opacity(0.75)), style: thin)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private extension Color {
    func mixedWithWhite(_ part: Double) -> Color {
        let c = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        let p = CGFloat(part)
        return Color(red: r + (1 - r) * p, green: g + (1 - g) * p, blue: b + (1 - b) * p)
    }
}

/// A ring of lines to spin: something for the hands. A finger on the ring turns it, a flick lets it
/// run, a finger stops it, and it always comes to rest with its lines in their place. No score, no count.
/// Its lines are drawn once and only turned; at speed they give way to a band of light, drawn once too.
struct NoopSoberSpinner<Lines: View>: View {
    let tint: Color
    let size: CGFloat
    let notches: Int
    let band: ClosedRange<Double>
    var lit: Double?
    @ViewBuilder let lines: Lines
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @State private var wheel = NoopTurner(NoopWheelTurn())

    var body: some View {
        lines
            .modifier(NoopWheelTurned(wheel: wheel, light: NoopWheelLight(tint: tint, size: size, band: band, lit: lit)))
            .frame(width: size, height: size)
            .overlay { NoopTurnPad(turner: wheel, hold: .rim) }
            .onChange(of: notches, initial: true) { _, n in wheel.change { $0.notches = n } }
            .onChange(of: reduceMotion, initial: true) { _, calm in wheel.change { $0.calm = calm } }
            .onChange(of: pageHidden) { _, hidden in if hidden { still() } }
            .onDisappear { still() }
    }

    private func still() {
        wheel.stop()
        wheel.change { $0.lie() }
    }
}

/// Only this runs again while the wheel turns.
private struct NoopWheelTurned: ViewModifier {
    let wheel: NoopTurner<NoopWheelTurn>
    let light: NoopWheelLight

    func body(content: Content) -> some View {
        let turn = wheel.turn
        ZStack {
            light.opacity(turn.melt * (1 - turn.even))
            light.whole.opacity(turn.melt * turn.even)
            content.opacity(1 - turn.melt * (0.8 + 0.2 * turn.even))
        }
        .rotationEffect(.radians(turn.angle))
        .background {
            // The glow that follows the speed, a gradient so that a frame costs only its opacity.
            Circle().fill(RadialGradient(stops: [.init(color: .clear, location: 0.42), .init(color: light.tint, location: 0.7), .init(color: .clear, location: 1)],
                                         center: .center, startRadius: 0, endRadius: light.size * 0.64))
                .frame(width: light.size * 1.28, height: light.size * 1.28)
                .opacity(0.24 * turn.light)
                .allowsHitTesting(false)
        }
    }
}

/// The lines run together: a soft band in the counter's colour, brighter where the days are done.
/// `whole` is that band at many turns a second, the same all round: nothing light and dark goes round fast enough to flicker.
private struct NoopWheelLight: View {
    let tint: Color
    let size: CGFloat
    /// Where the lines stand, in shares of the radius.
    let band: ClosedRange<Double>
    /// How much of the ring is lit. Nil: all lines are alike, and no ring stands round them.
    let lit: Double?
    private var isWhole = false

    init(tint: Color, size: CGFloat, band: ClosedRange<Double>, lit: Double?) {
        self.tint = tint
        self.size = size
        self.band = band
        self.lit = lit
    }

    var whole: Self {
        var light = self
        light.isWhole = true
        return light
    }

    var body: some View {
        Canvas { ctx, canvas in
            let c = CGPoint(x: canvas.width / 2, y: canvas.height / 2), r = min(canvas.width, canvas.height) / 2
            let width = r * (band.upperBound - band.lowerBound), middle = r * (band.upperBound + band.lowerBound) / 2
            func arc(_ from: Double, _ to: Double) -> Path {
                Path { $0.addArc(center: c, radius: middle, startAngle: .degrees(360 * from - 90), endAngle: .degrees(360 * to - 90), clockwise: false) }
            }
            ctx.addFilter(.blur(radius: r * 0.025))
            ctx.stroke(arc(0, 1), with: .color(tint.opacity(0.16)), lineWidth: width * 0.9)
            let part = lit ?? 1, end = isWhole ? 1 : part, strength = isWhole ? part : 1
            ctx.stroke(arc(0, end), with: .color(tint.opacity(0.42 * strength)), lineWidth: width * 0.86)
            ctx.stroke(arc(0, end), with: .color(tint.mixedWithWhite(0.45).opacity(0.3 * strength)), lineWidth: width * 0.4)
            if isWhole, lit != nil {
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r * 0.93, y: c.y - r * 0.93, width: r * 1.86, height: r * 1.86)),
                           with: .color(tint.opacity(0.12 + 0.12 * part)), lineWidth: r * 0.04)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The dial on the Sober page: the time free, still and upright, in the ring of days, which spins.
struct NoopSoberDial: View {
    let counter: DetoxLog.State
    let now: Int
    static let size: CGFloat = 236

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @ScaledMetric(relativeTo: .largeTitle) private var figure: CGFloat = 56
    @State private var drawn: Double = 0

    var body: some View {
        let seconds = counter.seconds(now: now)
        let dial = SoberMath.Dial(since: counter.since, now: now)
        ZStack {
            NoopSoberSpinner(tint: counter.target.tint, size: Self.size, notches: dial.notches,
                             band: NoopChipBand.dial, lit: Double(dial.done) / Double(dial.lines)) {
                NoopSoberDialFace(dial: dial, tint: counter.target.tint, size: Self.size, drawn: drawn, fades: reduceMotion)
            }
            words(seconds: seconds, dial: dial)
                // The lines' inner edge is a circle 146 pt wide.
                .frame(width: 126, height: 116)
                .allowsHitTesting(false)
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("sober-dial")
        .accessibilityLabel(Text(verbatim: counter.target.title.noopLocalized))
        .accessibilityValue(Text(verbatim: spoken(seconds: seconds)))
        .onChange(of: pageHidden, initial: true) { _, hidden in if !hidden { drawIn() } }
    }

    @ViewBuilder private func words(seconds: Int, dial: SoberMath.Dial) -> some View {
        let text = NoopSoberText.dial(seconds: seconds, dial: dial, waits: counter.waits(now: now))
        VStack(spacing: 0) {
            Text(verbatim: text.figure)
                .font(NoopHTMLFont.outfit200(min(figure, 76))).tracking(-1.6)
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
            Text(verbatim: text.unit)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(counter.target.tint)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: text.rest)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.top, 2)
        }
    }

    private func spoken(seconds: Int) -> String {
        if let waits = counter.waits(now: now) { return String(localized: "Starts in \(NoopSoberText.long(seconds: waits))") }
        return NoopSoberText.long(seconds: seconds) + ". "
            + String(localized: "Next: \(NoopSoberText.milestone(SoberMath.next(since: counter.since, now: now)))")
    }

    /// The lines draw in on the first look of the day, and stand there after it.
    private func drawIn() {
        guard drawn < 1 else { return }
        // The pictures' counters leave no mark behind.
        guard SoberStore.shared.sample == nil else { drawn = 1; return }
        let marks = UserDefaults.bookkeeping(moving: [])
        let key = "noop.sober.drawn." + counter.id, today = Repository.localDayKey(Date())
        guard marks.string(forKey: key) != today else { drawn = 1; return }
        marks.set(today, forKey: key)
        // Reduce Motion fades the lines in, so this one runs with it on too.
        withAnimation(.easeOut(duration: 0.8)) { drawn = 1 }
    }
}

private extension SoberMath.Dial {
    /// Ticks a round: one a line, or one a mark while the lines are few. Past 90 lines the hand would lose them, so it
    /// feels every second one, or every fifth, the tall ones, from a year on.
    var notches: Int {
        let all = lines * max(1, marksPerDay)
        return all <= 90 ? all : lines == 365 ? 73 : all / 2
    }
}

/// What the Sober page and the urge screen stand on: the sky in the themes that wear one, else the theme's own page
/// with the counter's colour glowing behind the dial.
struct NoopSoberGround: ViewModifier {
    let light: DaySky.Light
    let tint: Color
    var glow: CGFloat = 250
    /// A screen of its own, with no page of the shell behind it.
    var screen = false
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    func body(content: Content) -> some View {
        content
            .environment(\.noopSkyBehind, !theme.lightsCards)
            .transformEnvironment(\.noopRecipe) { if screen { $0 = theme.recipe } }
            .transformEnvironment(\.noopTheme) { if screen { $0 = theme } }
            .transformEnvironment(\.noopKitClosed) { if screen { $0 = true } }
            .background {
                if theme.lightsCards {
                    ZStack(alignment: .top) {
                        if screen { NoopSheetGround { NoopHTMLColor.canvas } }
                        EllipticalGradient(colors: [tint.opacity(0.22), tint.opacity(0.07), .clear], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                            .frame(width: 540, height: 540)
                            .offset(y: glow - 270)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .clipped()
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                } else {
                    NoopSoberSky(light: light, tint: tint, glow: glow).ignoresSafeArea()
                }
            }
    }
}

/// Behind the Sober page and the urge screen: Aura's sky for this time of day, darkened so the words read, with the
/// counter's colour glowing behind the dial and stars at night. Still, and drawn once.
struct NoopSoberSky: View {
    let light: DaySky.Light
    let tint: Color
    /// Where the glow sits, in points from the top.
    var glow: CGFloat = 250

    var body: some View {
        Canvas { ctx, size in
            let whole = Path(CGRect(origin: .zero, size: size))
            let sky = NoopWeatherSky.lightSky(light).map { Color(hex: $0) }
            ctx.fill(whole, with: .linearGradient(Gradient(stops: [
                .init(color: sky[0], location: 0), .init(color: sky[1], location: 0.3),
                .init(color: sky[2].opacity(0.55), location: 0.55), .init(color: NoopHTMLColor.canvas, location: 0.86),
            ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let night = light == .night || light == .blue
            ctx.fill(whole, with: .color(.black.opacity(night ? 0.12 : 0.36)))
            if night {
                for i in 0..<46 {
                    let x = CGFloat((i * 73 + 11) % 101) / 101 * size.width
                    let y = CGFloat((i * 37 + 5) % 97) / 97 * size.height * 0.52
                    let side: CGFloat = i % 7 == 0 ? 2 : 1.2
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: side, height: side)),
                             with: .color(.white.opacity(0.22 + Double(i % 4) * 0.14)))
                }
            }
            ctx.fill(whole, with: .radialGradient(Gradient(colors: [tint.opacity(0.26), tint.opacity(0.08), .clear]),
                                                  center: CGPoint(x: size.width / 2, y: glow), startRadius: 0, endRadius: 270))
        }
        .background(NoopHTMLColor.canvas)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// The light outside now; by the clock alone when the weather knows no sky.
    static var now: DaySky.Light {
        if let known = DaySky.now { return known.light() }
        let hour = Calendar.current.component(.hour, from: Date())
        return .at(Date(), isDay: (7..<20).contains(hour), sunrise: nil, sunset: nil)
    }
}
#endif
