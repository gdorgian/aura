import SwiftUI
import StrandAnalytics

// MARK: - Rings · Glance
//
// Today's three scores read at a glance: recovery as a sphere of light, strain and sleep as dot meters beside
// it, the vitals in one line under them. The sphere gathers itself from scattered light on the first view,
// then turns and breathes slowly; the meters light up from the left, then a soft shimmer runs along what is
// lit. Under Reduce Motion everything stands still at its final drawing.

struct NoopGlanceHeader: View {
    let values: NoopRingValues
    /// The day's burn so far, kcal; nil until measured.
    var kcal: Double?
    /// Last night's sleep need, minutes.
    var sleepNeedMin: Double?
    /// "all in zone", "one to watch"…; nil while no vital has a zone yet.
    var vitalsLine: String?
    var vitalsOut: Int = 0
    var open: (NoopCircle) -> Void = { _ in }
    var openVitals: () -> Void = {}
    @Environment(\.noopSkyBehind) private var skyBehind
    /// Words and marks without a reading: faint grey is lost on a bright sky.
    private var quiet: Color { skyBehind ? NoopHTMLColor.ink : NoopHTMLColor.faint }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            HStack(alignment: .center, spacing: NoopSpace.m) {
                Button { open(.recovery) } label: { recovery }
                    .buttonStyle(NoopHTMLPressStyle())
                    .noopCircleMenu(nil, recoveryFixed: true)
                VStack(alignment: .leading, spacing: NoopSpace.m) {
                    place(.strain)
                    place(.sleep)
                }
            }
            if let vitalsLine {
                Button(action: openVitals) { vitals(vitalsLine) }
                    .buttonStyle(NoopHTMLPressStyle())
                    .noopCircleMenu(nil, recoveryFixed: true)
            }
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
        .padding(.vertical, 4)
    }

    private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place]
        return Button { open(circle) } label: {
            switch circle {
            case .strain: strainRow
            case .sleep: sleepRow
            case let other: row(other)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .noopCircleMenu(place, recoveryFixed: true)
    }

    /// Energy, food or stress beside the sphere.
    private func row(_ circle: NoopCircle) -> some View {
        let shades = values.shades(circle), fill = values.fill(circle)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                figure(values.text(circle) ?? "—", lit: values.text(circle) != nil)
                caption(LocalizedStringKey(circle.title))
                Spacer(minLength: 4)
                if let word = values.word(circle) {
                    Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            NoopInk(drawing: NoopGlanceMeter(fill: fill, from: shades.deep, to: shades.pale))
                .frame(height: NoopGlanceMeter.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: values.spoken(circle)))
    }

    // MARK: Recovery

    private var recoveryColor: Color {
        guard let r = values.recovery else { return quiet }
        return NoopHeroFamily.noop.dayColor(.recovery, r)
    }

    private static let ball: CGFloat = 128

    private var recovery: some View {
        VStack(spacing: 6) {
            ZStack {
                NoopInk(drawing: NoopGlanceSmallBall(ball: Self.ball, ink: recoveryColor.noopInk, lit: values.recovery != nil),
                        room: NoopGlanceSphere.room(Self.ball))
                if let r = values.recovery {
                    NoopCountUp(value: r, font: .outfit(NoopType.title1, weight: .light))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .shadow(color: .black.opacity(0.6), radius: 8)
                } else {
                    Text("—").font(NoopHTMLFont.outfit(NoopType.title1, weight: .light)).foregroundStyle(quiet)
                }
            }
            .frame(width: Self.ball, height: Self.ball)
            caption("Recovery")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Recovery"))
        .accessibilityValue(Text(values.recovery.map { "\(Int($0.rounded())) percent" } ?? String(localized: "not scored yet")))
    }

    // MARK: Strain and sleep

    private var strainRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                figure(values.strain.map(noopStrainShort) ?? "—", lit: values.strain != nil)
                caption("Strain")
                Spacer(minLength: 4)
                if let kcal {
                    Text("\(Int(kcal.rounded()).formatted()) kcal")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                }
            }
            NoopInk(drawing: NoopGlanceMeter(fill: values.strainFill, from: Color(hex: 0x1F6FE0), to: NoopHTMLColor.blueLight,
                                             tick: values.strainTarget.map { ($0.lowerBound + $0.upperBound) / 2 }))
                .frame(height: NoopGlanceMeter.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Strain"))
        .accessibilityValue(Text(values.strain.map(noopStrainShort) ?? String(localized: "none yet")))
    }

    /// Asleep against need; the score fills the meter only when there is no need to read against.
    private var sleepFill: Double {
        if let m = values.sleepMinutes, let need = sleepNeedMin, need > 0 { return min(1, m / need) }
        return values.sleepFill
    }

    private var metNeed: Bool? {
        guard let m = values.sleepMinutes, let need = sleepNeedMin, need > 0 else { return nil }
        return m >= need * 0.95
    }

    private var sleepRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                figure(values.sleepMinutes.map { NoopRestRecord.duration($0) } ?? "—", lit: values.sleepMinutes != nil)
                caption("Sleep")
                if let score = values.sleep {
                    Text("\(Int((min(1, score) * 100).rounded()))")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 4)
                if let metNeed {
                    Circle()
                        .fill(metNeed ? NoopHeroFamily.noop.dayColor(.recovery, 100) : NoopHTMLColor.warm)
                        .frame(width: 7, height: 7)
                        .accessibilityLabel(Text(metNeed ? "Need met" : "Short of your need"))
                }
            }
            NoopInk(drawing: NoopGlanceMeter(fill: sleepFill, from: Color(hex: 0x6F7BFF), to: NoopRingValues.sleepColor))
                .frame(height: NoopGlanceMeter.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Sleep"))
        .accessibilityValue(Text(values.sleepMinutes.map { NoopRestRecord.duration($0) } ?? String(localized: "no sleep recorded")))
    }

    // MARK: Vitals

    private func vitals(_ line: String) -> some View {
        HStack(spacing: NoopSpace.s) {
            Text("Vitals")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 0)
            Circle().fill(vitalsOut > 0 ? NoopHTMLColor.warm : NoopHeroFamily.noop.dayColor(.recovery, 100))
                .frame(width: 7, height: 7)
            Text(line)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .noopCapsTracking(1.0)
                .foregroundStyle(NoopHTMLColor.copy)
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(minHeight: 52)
        // The theme's own card under it, as the page's cards.
        .background { NoopKitSurface(recipe: .glance) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Type

    private func figure(_ text: String, lit: Bool) -> some View {
        Text(text)
            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
            .monospacedDigit()
            .foregroundStyle(lit ? NoopHTMLColor.ink : quiet)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .noopCapsTracking(1.2)
            .textCase(String.noopHasCaps ? .uppercase : nil)
            .foregroundStyle(quiet)
    }
}

// MARK: - Drawings

/// The sphere of light: points spread evenly over a ball (a Fibonacci lattice), turning slowly about a tilted
/// axis and breathing a little. Nearer points are larger and brighter, so it reads as a solid of light. On the
/// draw-in each point travels in from a scattered start. Today draws it small and in one colour (`NoopGlanceSmallBall`); a
/// score page draws it large, its dots gathered in groups of neighbouring shades (`NoopGlanceBall`).
enum NoopGlanceSphere {
    static let count = 900
    static let pageCount = 1_200

    struct Dot {
        var x: Double, y: Double, z: Double
        let seed: Double
        /// Its shade in `Shades.colors`; only the page's sphere has more than one.
        var shade = 0
    }

    private static func lattice(_ count: Int) -> [Dot] {
        let golden = Double.pi * (3 - 5.0.squareRoot())
        return (0..<count).map { i in
            let y = 1 - 2 * (Double(i) + 0.5) / Double(count)
            let r = (1 - y * y).squareRoot()
            let a = golden * Double(i)
            let seed = (sin(Double(i) * 12.9898) * 43_758.5453).truncatingRemainder(dividingBy: 1)
            return Dot(x: cos(a) * r, y: y, z: sin(a) * r, seed: abs(seed))
        }
    }

    /// Unit-sphere points and a per-point scatter seed, built once.
    fileprivate static let points = lattice(count)

    /// The page's points: each drawn part of the way to the nearest of a few centres, which carry the shades, so
    /// the ball is made of loose groups with darker seams between them.
    fileprivate static let pagePoints: [Dot] = {
        let centres = lattice(34)
        return lattice(pageCount).map { dot in
            var dot = dot
            func reach(_ c: Dot) -> Double { c.x * dot.x + c.y * dot.y + c.z * dot.z + (c.seed - 0.5) * 0.10 }
            let near = centres.indices.max { reach(centres[$0]) < reach(centres[$1]) } ?? 0
            let c = centres[near], pull = 0.08 + 0.18 * dot.seed
            let x = dot.x + (c.x - dot.x) * pull, y = dot.y + (c.y - dot.y) * pull, z = dot.z + (c.z - dot.z) * pull
            let length = (x * x + y * y + z * z).squareRoot()
            (dot.x, dot.y, dot.z) = (x / length, y / length, z / length)
            // Mostly the group's own shade; one dot in six strays to the next one.
            dot.shade = (near + (dot.seed > 0.84 ? 1 : 0)) % Shades.count
            return dot
        }
    }()

    /// Room for the dots while they drift in: their cloud is wider than the ball, and cut at the ball's own frame it
    /// showed as a square.
    static func room(_ ball: CGFloat) -> CGFloat { (ball * 0.65).rounded() }

    /// The ball at one moment: where a dot falls on screen, how near it is and how far it has arrived.
    fileprivate struct Pose {
        let c: CGPoint, radius: Double, reveal: Double
        let cs: Double, sn: Double, ct: Double, st: Double

        init(size: CGSize, ball: CGFloat, time t: Double, reveal: Double) {
            c = CGPoint(x: size.width / 2, y: size.height / 2)
            radius = ball / 2 * 0.86 * (1 + 0.025 * sin(t * 0.9))
            self.reveal = reveal
            let spin = t * 0.22, tilt = 0.38
            (cs, sn, ct, st) = (cos(spin), sin(spin), cos(tilt), sin(tilt))
        }

        func place(_ p: Dot) -> (x: Double, y: Double, depth: Double, arrive: Double, down: Double) {
            // Turn about y, then tilt about x.
            let x1 = p.x * cs + p.z * sn
            let z1 = -p.x * sn + p.z * cs
            let y2 = p.y * ct - z1 * st
            let z2 = p.y * st + z1 * ct
            // Each point arrives on its own beat, from up to 1.7 radii out.
            let arrive = min(1, max(0, reveal * 1.35 - p.seed * 0.35))
            let spread = 1 + (1 - arrive) * (0.7 + p.seed)
            // A little radial grain, so the edge is soft rather than a drawn circle.
            let grain = 1 + (p.seed - 0.5) * 0.12
            return (c.x + x1 * radius * spread * grain, c.y + y2 * radius * spread * grain, (z2 + 1) / 2, arrive, y2)
        }
    }

    /// A score's colour and its near neighbours, worked out once per score and never per frame.
    struct Shades {
        static let count = 4
        let colors: [Color]

        init(_ color: Color) {
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            func near(_ turn: Double, _ sat: Double, _ light: Double) -> Color {
                Color(hue: (Double(h) + turn + 1).truncatingRemainder(dividingBy: 1),
                      saturation: min(1, Double(s) * sat), brightness: min(1, Double(b) * light))
            }
            colors = [color, near(0.028, 0.92, 0.94), near(0, 0.52, 1.08), near(-0.03, 1.08, 0.84)]
        }
    }
}

/// The sphere in one colour.
struct NoopGlanceSmallBall: NoopInkDrawing {
    let ball: CGFloat
    let ink: NoopInkPen.Ink
    let lit: Bool

    func draw(_ pen: inout NoopInkPen, size: CGSize, time: Double, reveal: Double) {
        let pose = NoopGlanceSphere.Pose(size: size, ball: ball, time: time, reveal: reveal)
        var ink = ink
        for p in NoopGlanceSphere.points {
            let at = pose.place(p)
            let dot = 0.6 + 1.3 * at.depth
            ink.w = self.ink.w * Float((0.18 + 0.82 * at.depth) * at.arrive * (lit ? 1 : 0.225))
            pen.oval(x: at.x, y: at.y, width: dot, height: dot, ink)
        }
    }
}

/// The page's sphere. `level` is how much of the ball is lit, from the bottom: on a ball the share of the height is the
/// share of the dots, so a strain of 60 lights 60 dots in a hundred. The dots lie in layers, one per shade and brightness.
struct NoopGlanceBall: NoopInkDrawing {
    let ball: CGFloat
    /// The shades, then the quiet one of a dot that is not lit.
    private let inks: [NoopInkPen.Ink]
    let level: Double

    init(ball: CGFloat, shades: NoopGlanceSphere.Shades, level: Double) {
        self.ball = ball
        self.level = level
        inks = (shades.colors + [NoopHTMLColor.copy]).map(\.noopInk)
    }

    func draw(_ pen: inout NoopInkPen, size: CGSize, time: Double, reveal: Double) {
        let pose = NoopGlanceSphere.Pose(size: size, ball: ball, time: time, reveal: reveal)
        let steps = 8, quiet = inks.count - 1
        var layers = [[(x: Double, y: Double, width: Double)]](repeating: [], count: inks.count * (steps + 1))
        // A part-lit ball fills as it gathers; a whole one arrives in colour.
        let line = level >= 1 ? -1 : 1 - 2 * max(0, level) * reveal
        for p in NoopGlanceSphere.pagePoints {
            let at = pose.place(p)
            let on = level > 0 && at.down >= line
            // Dimmer and finer behind the figure, so it stays readable.
            let dx = (at.x - pose.c.x) / (pose.radius * 0.66), dy = (at.y - pose.c.y) / (pose.radius * 0.36)
            let clear = min(1, max(0, dx * dx + dy * dy - 0.35))
            let alpha = min(1, 0.24 + 0.92 * at.depth) * at.arrive * (0.22 + 0.78 * clear) * (on ? 1 : 0.34)
            let step = Int((alpha * Double(steps)).rounded())
            guard step > 0 else { continue }
            let dot = (1.1 + 2.1 * at.depth + (p.seed > 0.93 ? 0.9 : 0)) * (0.72 + 0.28 * clear)
            layers[(on ? p.shade : quiet) * (steps + 1) + step].append((at.x, at.y, dot))
        }
        for (i, layer) in layers.enumerated() {
            let (shade, step) = i.quotientAndRemainder(dividingBy: steps + 1)
            var ink = inks[shade]
            ink.w *= Float(step) / Float(steps)
            for dot in layer { pen.oval(x: dot.x, y: dot.y, width: dot.width, height: dot.width, ink) }
        }
    }
}

/// A meter of dots, four rows deep, lit from the left to `fill`, the colour running `from` → `to` along it. A
/// soft brightness wave crosses the lit part every few seconds. `tick` marks a target, 0…1; `range` marks a span
/// of it, its unlit dots brighter between two ticks.
struct NoopGlanceMeter: NoopInkDrawing {
    static let rows = 4
    static let dot: CGFloat = 3
    static let gap: CGFloat = 2.4
    static var height: CGFloat { CGFloat(rows) * dot + CGFloat(rows - 1) * gap }

    let fill: Double
    private let from, to: NoopInkPen.Ink
    let tick: Double?
    let range: ClosedRange<Double>?
    /// A part of the fill in a colour of its own, over it: the picked stage of a night.
    private var part: Double?
    private var partInk = NoopInkPen.white(0)
    private let mark = NoopHTMLColor.ink.noopInk

    init(fill: Double, from: Color, to: Color, tick: Double? = nil, range: ClosedRange<Double>? = nil, part: (fill: Double, color: Color)? = nil) {
        (self.fill, self.from, self.to, self.tick, self.range) = (fill, from.noopInk, to.noopInk, tick, range)
        self.part = part?.fill
        if let part { partInk = part.color.noopInk }
    }

    func draw(_ pen: inout NoopInkPen, size: CGSize, time: Double, reveal: Double) {
        run(&pen, size, fill, from, to, time, reveal)
        for tick in [tick, range?.lowerBound, range?.upperBound].compactMap({ $0 }) {
            let x = min(1, max(0, tick)) * size.width
            var ink = mark
            ink.w = Float(0.85 * reveal)
            pen.streak(from: CGPoint(x: x, y: -2.25), to: CGPoint(x: x, y: size.height + 2.25), width: 1.5, ink, ink)
        }
        if let part { run(&pen, size, part, partInk, partInk, time, reveal) }
    }

    private func run(_ pen: inout NoopInkPen, _ size: CGSize, _ fill: Double, _ from: NoopInkPen.Ink, _ to: NoopInkPen.Ink, _ time: Double, _ reveal: Double) {
        let dot = Self.dot, gap = Self.gap, columns = max(1, Int((size.width + gap) / (dot + gap)))
        let lit = Double(columns) * min(1, max(0, fill)) * reveal
        let wave = (time * 0.35).truncatingRemainder(dividingBy: 1) * (lit + 12) - 6
        for col in 0..<columns {
            let x = CGFloat(col) * (dot + gap)
            var ink = NoopInkPen.white(range?.contains((x + dot / 2) / size.width) == true ? 0.30 : 0.09)
            if Double(col) < lit {
                ink = from + (to - from) * Float(Double(col) / max(1, lit))
                ink.w = Float(0.75 + max(0, 1 - abs(Double(col) - wave) / 5) * 0.35)
            }
            for row in 0..<Self.rows {
                pen.oval(x: x + dot / 2, y: CGFloat(row) * (dot + gap) + dot / 2, width: dot, height: dot, ink)
            }
        }
    }
}
