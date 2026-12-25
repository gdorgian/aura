import SwiftUI
import StrandAnalytics
import StrandDesign

// MARK: - Today's rings
//
// Recovery, strain and sleep as three rings, outermost to innermost. Two drawings of the same three
// numbers, offered as separate sections while one is chosen:
//   • Living — each ring is a band of specks streaming toward its head, in the same language as the
//     Trends orb: how far the band reaches is the score, and the band breathes slowly.
//   • Segmented — each ring carries what it is made of: sleep is cut into the night's own stages,
//     strain heats from cool to hot along its length, recovery is a clean gauge over fine ticks.

struct NoopRingValues: Equatable {
    /// 0–100.
    var recovery: Double?
    /// 0–100 (the app's strain scale, StrainScorer).
    var strain: Double?
    /// The sleep score, 0–1; asleep against need (capped) until the engine has scored the night.
    var sleep: Double?
    var sleepMinutes: Double?
    /// The night's stage runs, for the segmented sleep ring.
    var sleepRuns: [NoopRestRecord.StageRun]?
    /// Why recovery is missing today, for the line under an empty score; nil when it exists or on a past day.
    var recoveryGap: RecoveryScorer.Gap?
    /// The line under a score: an early one from a wearable's young baseline, or a slow drift under a fine one
    /// (`NoopRecoveryDrift`); nil on most mornings.
    var recoveryDrift: String?
    /// What the three circles show, and the readings beside the scores that they can (`NoopTodayCircles`): the Energy
    /// level now, the food score, and the last stress level, 0–3.
    var circles = NoopTodayCircles.standard
    var energy: Double?
    var food: FoodQuality?
    var stress: Double?
    /// How far the draw-in has come, for the readings that `scaled` leaves whole.
    var drawn = 1.0

    var recoveryFill: Double { min(1, max(0, (recovery ?? 0) / 100)) }
    var strainFill: Double { min(1, max(0, (strain ?? 0) / 100)) }
    var sleepFill: Double { min(1, max(0, sleep ?? 0)) }

    /// The same readings with every ring drawn `k` of the way: how the draw-in grows them.
    func scaled(_ k: Double) -> NoopRingValues {
        var v = self
        v.recovery = recovery.map { $0 * k }
        v.strain = strain.map { $0 * k }
        v.sleep = sleep.map { $0 * k }
        v.drawn = k
        return v
    }

    /// The three circles as VoiceOver speaks them.
    var accessibilityText: String {
        NoopRingMetric.allCases.map { place in
            switch circles[place] {
            case .recovery: recovery.map { String(localized: "Recovery \(Int($0.rounded())) percent") } ?? String(localized: "Recovery not measured")
            case .strain: strain.map { String(localized: "strain \(noopStrainText($0))") } ?? String(localized: "no strain yet")
            case .sleep: sleepMinutes.map { String(localized: "sleep \(NoopRestRecord.duration($0))") } ?? String(localized: "no sleep recorded")
            case let other: other.name + " " + spoken(other)
            }
        }
        .joined(separator: ", ")
    }

    /// A draw-in with a slight overshoot, from an eased 0…1.
    static func spring(_ x: Double) -> Double { x + 0.1 * sin(.pi * x) * x }

    static let recoveryColor = Color(hex: 0x3DE6A5)
    static let strainCool = NoopHTMLColor.blue
    static let strainHot = Color(hex: 0xFF8A3D)
    static let sleepColor = Color(hex: 0x9AA5FF)
}

/// The one line under the recovery score: why there is none today, or a slow drift under a fine one.
struct NoopRecoveryGapLine: View {
    let text: String
    @Environment(\.noopSkyBehind) private var skyBehind

    init(gap: RecoveryScorer.Gap) { text = Self.text(gap) }
    init(text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(NoopHTMLFont.sans(13, weight: .medium))
            // Faint grey is lost on a bright sky.
            .foregroundStyle(skyBehind ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk()))
            .multilineTextAlignment(.center)
    }

    static func text(_ gap: RecoveryScorer.Gap) -> String {
        switch gap {
        case .noBeatTiming: String(localized: "No beat timing last night, so Recovery can't be scored.")
        case .noSleep: String(localized: "No sleep recorded last night.")
        case .calibrating(let nights, let needed): String(localized: "Calibrating recovery: \(nights) of \(needed) nights")
        }
    }
}

enum NoopRingStyle { case living, segmented, donuts, dials, gyro }

/// Strain as the wearer chose to read it: the stored 0–100 value on the app's 0–100 or WHOOP's 0–21
/// scale (You › Units), one decimal.
func noopStrainText(_ v: Double) -> String { UnitFormatter.effortDisplay(v, scale: noopEffortScale) }
/// A stored 0–100 effort on the chosen scale for a compact read-out: whole numbers out of 100, one
/// decimal out of 21 (where a whole step is too coarse).
func noopStrainShort(_ v: Double) -> String {
    let shown = UnitFormatter.effortValue(v, scale: noopEffortScale)
    return noopEffortScale == .whoop ? String(format: "%.1f", locale: AppLanguage.activeLocale, shown) : "\(Int(shown.rounded()))"
}

var noopEffortScale: EffortScale {
    EffortScale(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.effortScaleKey) ?? "") ?? .hundred
}

/// Today's three scores, which also name the three places of its circles, outermost first.
enum NoopRingMetric: CaseIterable { case recovery, strain, sleep }

struct NoopTodayRings: View {
    let values: NoopRingValues
    let style: NoopRingStyle
    /// Opens a reading's own page; a tap on the drawing itself opens the outer ring's, whose figure is in its middle.
    var open: (NoopCircle) -> Void = { _ in }
    private var action: () -> Void { { open(values.circles[.recovery]) } }

    @State private var onScreen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            switch style {
            case .donuts: NoopDonutRings(values: values, open: open)
            case .dials: NoopDialRings(values: values, open: open)
            case .gyro: NoopGyroRings(values: values, open: open)
            case .living, .segmented: concentric
            }
            // An empty recovery ring reads as broken; say why it is empty. A fine one can hide a slow drift.
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
    }

    private var concentric: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                ZStack {
                    switch style {
                    case .living:
                        // The one ring design that never stops: its clock runs in a graph of its own.
                        NoopOwnGraph {
                            NoopSlotClock { t, reveal in
                                let v = values.scaled(NoopRingValues.spring(reveal))
                                let outer = flow(.recovery), middle = flow(.strain), inner = flow(.sleep)
                                Rectangle().colorEffect(ShaderLibrary.noopFlowRings(
                                    .float2(CGSize(width: 252, height: 252)), .float(Float(t)),
                                    .float(Float(v.fill(v.circles[.recovery]))), .float(Float(v.fill(v.circles[.strain]))),
                                    .float(Float(v.fill(v.circles[.sleep]))),
                                    .color(outer.0), .color(outer.1), .color(middle.0), .color(middle.1), .color(inner.0), .color(inner.1)))
                            }
                        }
                    default:
                        NoopSlotClock(continuous: false) { _, reveal in
                            Canvas { context, size in
                                NoopSegmentedRings.draw(in: &context, size: size, values: values.scaled(NoopRingValues.spring(reveal)))
                            }
                        }
                    }
                    centre
                }
                .frame(width: 252, height: 252)
                .noopFrostRim(Circle())
                legend
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .onScrollVisibilityChangeIfAvailable { onScreen = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(values.accessibilityText.noopLocalized)
        .modifier(NoopRingsOpen(circles: values.circles, open: open))
        .noopCircleMenu(nil)
    }

    /// The two colours a ring of specks runs between.
    private func flow(_ place: NoopRingMetric) -> (Color, Color) {
        switch values.circles[place] {
        case .recovery: (Color(hex: 0x1FC98A), Color(hex: 0x8FFFD0))
        case .strain: (Color(hex: 0xFFC46B), NoopRingValues.strainHot)
        case .sleep: (Color(hex: 0x6F7BFF), NoopRingValues.sleepColor)
        case let other: (values.shades(other).deep, values.shades(other).pale)
        }
    }

    private var centre: some View { NoopRingsCentre(values: values) }

    private var legend: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(NoopRingMetric.allCases, id: \.self) { place in
                let circle = values.circles[place]
                Button { open(circle) } label: { row(circle.title, values.legend(circle), values.ringColor(circle)) }
                    .buttonStyle(NoopHTMLPressStyle())
            }
        }
    }

    private func row(_ title: String, _ value: String?, _ color: Color) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                NoopRingLabel(title: title, caps: true, tracking: 1.1)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
            }
            Text(value ?? "—")
                .font(NoopHTMLFont.outfit(NoopType.title3))
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
        }
        .frame(maxWidth: .infinity)
    }
}

extension NoopRingValues {
    /// A circle's figure in the row under the rings.
    fileprivate func legend(_ circle: NoopCircle) -> String? { text(circle).map { circle == .recovery ? $0 + "%" : $0 } }

    fileprivate func ringColor(_ circle: NoopCircle) -> Color {
        switch circle {
        case .recovery: Self.recoveryColor
        case .strain: Self.strainHot
        case .sleep: Self.sleepColor
        case let other: tint(other) ?? NoopHTMLColor.faint
        }
    }
}

/// The figure in the middle of the rings: the outer one's.
private struct NoopRingsCentre: View {
    let values: NoopRingValues

    var body: some View {
        let circle = values.circles[.recovery]
        VStack(spacing: 0) {
            if circle == .recovery, let r = values.recovery {
                NoopCountUp(value: r, font: .outfit(NoopType.title1)).foregroundStyle(NoopHTMLColor.ink)
            } else if let text = values.text(circle) {
                Text(verbatim: text).font(NoopHTMLFont.outfit(NoopType.title1)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 104)
            } else {
                Text("—").font(NoopHTMLFont.outfit(NoopType.title1)).foregroundStyle(NoopQuietInk())
            }
            Group { if circle == .recovery { Text("RECOVERY") } else { Text(verbatim: circle.title.noopLocalized.noopCaps) } }
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(1.2)
                .foregroundStyle(NoopQuietInk())
        }
    }
}

/// The pages of the two inner rings, for VoiceOver: the drawing is one element, and a tap opens the outer one's.
private struct NoopRingsOpen: ViewModifier {
    let circles: NoopTodayCircles
    let open: (NoopCircle) -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: name(circles[.strain])) { open(circles[.strain]) }
            .accessibilityAction(named: name(circles[.sleep])) { open(circles[.sleep]) }
    }

    private func name(_ circle: NoopCircle) -> Text {
        switch circle {
        case .strain: Text("Open Strain")
        case .sleep: Text("Open Sleep")
        case let other: Text("Open \(other.name)")
        }
    }
}

/// The three ring radii, outermost first, and the band each is drawn in.
private enum NoopRingGeometry {
    static func radii(_ size: CGSize) -> [CGFloat] {
        let r = min(size.width, size.height) / 2
        return [r - 10, r - 34, r - 58]
    }
    static let band: CGFloat = 16
}

// MARK: Segmented

private enum NoopSegmentedRings {
    static func draw(in context: inout GraphicsContext, size: CGSize, values: NoopRingValues) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let radii = NoopRingGeometry.radii(size)
        let w = NoopRingGeometry.band
        func arc(_ r: CGFloat, _ from: Double, _ to: Double) -> Path {
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .radians(-.pi / 2 + from * 2 * .pi),
                     endAngle: .radians(-.pi / 2 + to * 2 * .pi), clockwise: false)
            return p
        }
        // Tracks.
        for r in radii {
            context.stroke(arc(r, 0, 1), with: .color(.white.opacity(0.06)), style: StrokeStyle(lineWidth: w))
        }

        for (place, r) in zip(NoopRingMetric.allCases, radii) {
            let circle = values.circles[place], fill = values.fill(circle)
            // The outer ring stands over fine ticks.
            if place == .recovery {
                for i in 0..<60 {
                    let a = -.pi / 2 + Double(i) / 60 * 2 * .pi
                    var tick = Path()
                    tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r - 3), y: c.y + CGFloat(sin(a)) * (r - 3)))
                    tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r + 3), y: c.y + CGFloat(sin(a)) * (r + 3)))
                    context.stroke(tick, with: .color(.white.opacity(i % 5 == 0 ? 0.22 : 0.1)), lineWidth: 1)
                }
            }
            guard fill > 0 else { continue }
            switch circle {
            case .recovery:
                context.stroke(arc(r, 0, fill), with: .color(NoopRingValues.recoveryColor), style: StrokeStyle(lineWidth: w - 4, lineCap: .round))
            // Heats along its length.
            case .strain:
                let gradient = Gradient(stops: [
                    .init(color: NoopRingValues.strainCool, location: 0),
                    .init(color: Color(hex: 0xB58CFF), location: 0.5),
                    .init(color: NoopRingValues.strainHot, location: 1)
                ])
                context.stroke(arc(r, 0, fill), with: .conicGradient(gradient, center: c, angle: .radians(-.pi / 2)),
                               style: StrokeStyle(lineWidth: w, lineCap: .round))
            // The night's own stages, laid along the part of the ring it filled.
            case .sleep where values.sleepRuns?.isEmpty == false:
                let colors = NoopTodayNightCard.stageColors
                for run in values.sleepRuns ?? [] {
                    let from = run.from * fill, to = run.to * fill
                    guard to - from > 0.001 else { continue }
                    context.stroke(arc(r, from + 0.002, to - 0.002),
                                   with: .color(run.stage == 0 ? Color.white.opacity(0.35) : colors[run.stage]),
                                   style: StrokeStyle(lineWidth: w, lineCap: .butt))
                }
            default:
                context.stroke(arc(r, 0, fill), with: .color(values.ringColor(circle)), style: StrokeStyle(lineWidth: w, lineCap: .round))
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func onScrollVisibilityChangeIfAvailable(_ action: @escaping (Bool) -> Void) -> some View {
        if #available(iOS 18.0, *) {
            onScrollVisibilityChange(threshold: 0.02, action)
        } else {
            self
        }
    }
}

extension NoopRingValues {
    /// Today's strain target, as fractions of the ring: easier after a low recovery, harder after a
    /// high one. Nil until recovery is scored.
    var strainTarget: ClosedRange<Double>? {
        guard let band = StrainTargetNotifier.auraTarget(recovery: recovery) else { return nil }
        return (band.lowerBound / 100)...(band.upperBound / 100)
    }
}

// MARK: - Donuts
//
// Three rings side by side, each a see-through disc with a sunken groove at its edge, the arc
// filling the groove with a plain rounded end, the number in a slightly raised middle. Strain also shows
// today's target as a light-striped band in the groove (lighter after a low recovery, harder after a high
// one); strain heats pale yellow to red along the whole ring, the target striped over the arc between white ticks.

private struct NoopDonutRings: View {
    let values: NoopRingValues
    let open: (NoopCircle) -> Void

    var body: some View {
        do {
            HStack(spacing: 0) {
                place(.strain)
                place(.recovery)
                place(.sleep)
            }
            // The rings sit on the page itself, with no card or lines between them.
            .padding(.top, 8).padding(.bottom, 12)
        }
    }

    private var strainTarget: ClosedRange<Double>? { values.strainTarget }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place]
        Group {
            switch circle {
            // The ring colours. Strain heats along the whole ring, pale
            // yellow to red, so its end shows how hard the day was; the others shade from their start to their end.
            case .strain:
                column(circle, value: values.strain.map { _ in values.strainFill * 100 },
                       colors: [Color(hex: 0xFDE8A2), Color(hex: 0xF39A48)], target: strainTarget, heat: NoopDonut.strainHeat)
            case .recovery:
                column(circle, value: values.recovery, colors: [Color(hex: 0xE9F06A), Color(hex: 0x6DB33F)])
            case .sleep:
                column(circle, value: values.sleep.map { min(1, $0) * 100 }, colors: [Color(hex: 0xB8CCF9), Color(hex: 0x5A4FD6)])
            case .energy, .food, .stress:
                column(circle, value: nil, text: values.text(circle), colors: [values.shades(circle).pale, values.tint(circle) ?? NoopHTMLColor.copy])
            }
        }
        .noopCircleMenu(place)
    }

    /// `text` instead of `value` for a reading that is no share of a hundred.
    private func column(_ circle: NoopCircle, value: Double?, text: String? = nil, colors: [Color],
                        target: ClosedRange<Double>? = nil, heat: [(at: Double, hex: UInt32)]? = nil) -> some View {
        Button { open(circle) } label: {
            columnBody(circle.title, fill: values.fill(circle), value: value, text: text, colors: colors, target: target, heat: heat)
        }
            .buttonStyle(NoopHTMLPressStyle())
    }

    private func columnBody(_ title: String, fill: Double, value: Double?, text: String?, colors: [Color], target: ClosedRange<Double>?,
                            heat: [(at: Double, hex: UInt32)]?) -> some View {
        // Proportions: a 90 pt ring with a slim track,
        // the figure in a medium weight a shade under white, the name in a softer grey under it
        // (112 pt with a 15 pt track read too big).
        VStack(spacing: 10) {
            ZStack {
                // The well, track and target are drawn once; the arc and its tip are shapes animated by
                // SwiftUI, so the draw-in never depends on a timeline being on screen.
                Canvas { context, size in
                    NoopDonut.draw(in: &context, size: size, fill: 0, colors: colors, target: target)
                }
                NoopDonutArc(fill: fill, colors: colors, heat: heat, target: target)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    if let value {
                        // The figure stands still while the ring fills, as on the score pages.
                        Text("\(Int(value.rounded()))").font(NoopHTMLFont.sans(22, weight: .medium)).monospacedDigit()
                    } else if let text {
                        Text(verbatim: text).font(NoopHTMLFont.sans(22, weight: .medium)).monospacedDigit()
                    } else {
                        Text("—").font(NoopHTMLFont.sans(22, weight: .medium))
                    }
                    if value != nil { Text("%").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)) }
                }
                .foregroundStyle(value == nil && text == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink.opacity(0.9))
            }
            .frame(width: 90, height: 90)
            .noopFrostRim(Circle())
            NoopRingLabel(title: title).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .frame(maxWidth: .infinity)
    }
}

private enum NoopDonut {
    /// Strain's colour along the whole ring, read: pale yellow at
    /// the top, amber a quarter round, orange at half, red-orange by three quarters.
    static let strainHeat: [(at: Double, hex: UInt32)] = [(0, 0xFDE8A2), (0.25, 0xF7C15C), (0.5, 0xF39A48),
                                                          (0.72, 0xEF5427), (1, 0xE63B1E)]

    /// The colour `heat` reaches at `at`, mixed between its two nearest stops.
    static func heatColor(_ heat: [(at: Double, hex: UInt32)], at: Double) -> Color {
        guard let hi = heat.firstIndex(where: { $0.at >= at }), hi > 0 else { return Color(hex: heat.first?.hex ?? 0) }
        let a = heat[hi - 1], b = heat[hi]
        let t = (at - a.at) / max(0.0001, b.at - a.at)
        func ch(_ h: UInt32, _ shift: UInt32) -> Double { Double((h >> shift) & 0xFF) / 255 }
        func mix(_ shift: UInt32) -> Double { ch(a.hex, shift) + (ch(b.hex, shift) - ch(a.hex, shift)) * t }
        return Color(red: mix(16), green: mix(8), blue: mix(0))
    }

    /// The groove's centre radius and width for a ring of `outer` radius: a 10 pt groove at the ring's edge
    /// on a 96 pt ring, scaled with the ring.
    static func groove(_ outer: CGFloat) -> (radius: CGFloat, width: CGFloat) {
        let k = outer / 48
        return (outer - 6.5 * k, 10 * k)
    }

    static func draw(in context: inout GraphicsContext, size: CGSize, fill: Double, colors: [Color], target: ClosedRange<Double>?) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = min(size.width, size.height) / 2
        // The groove at the ring's edge, which the arc fills.
        let width = NoopDonut.groove(outer).width, r = NoopDonut.groove(outer).radius
        func arc(_ from: Double, _ to: Double, radius: CGFloat = r) -> Path {
            var p = Path()
            p.addArc(center: c, radius: radius, startAngle: .radians(-.pi / 2 + from * 2 * .pi),
                     endAngle: .radians(-.pi / 2 + to * 2 * .pi), clockwise: false)
            return p
        }
        // A rim, the recessed track, and a slightly raised middle.
        context.fill(Path(ellipseIn: CGRect(x: c.x - outer, y: c.y - outer, width: 2 * outer, height: 2 * outer)),
                     with: .color(.white.opacity(0.05)))
        context.stroke(arc(0, 1), with: .color(.black.opacity(0.28)), lineWidth: width)
        var shade = context
        shade.addFilter(.blur(radius: 2))
        shade.stroke(arc(0, 1, radius: r - width / 2 + 1), with: .color(.black.opacity(0.35)), lineWidth: 2)
        let inner = r - width / 2 - 1
        context.fill(Path(ellipseIn: CGRect(x: c.x - inner, y: c.y - inner, width: 2 * inner, height: 2 * inner)),
                     with: .color(.white.opacity(0.06)))
        // The target band: light stripes on a dim band, rounded at both ends.
        if let target {
            var band = context
            let span = arc(target.lowerBound, target.upperBound).strokedPath(StrokeStyle(lineWidth: width, lineCap: .round))
            band.clip(to: span)
            band.fill(span,
                      with: .color(colors[1].opacity(0.22)))
            var lines = Path()
            var x = c.x - outer
            while x < c.x + outer {
                lines.move(to: CGPoint(x: x, y: c.y + outer)); lines.addLine(to: CGPoint(x: x + 2 * outer, y: c.y - outer))
                x += 6
            }
            band.stroke(lines, with: .color(.white.opacity(0.5)), lineWidth: 2)
        }
        guard fill > 0.004 else { return }
        // The arc, shaded along its length, with a plain rounded end.
        context.stroke(arc(0, fill), with: noopArcShading(colors[0], colors[1], center: c, fill: fill, radius: r, lineWidth: width),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
        let a = -.pi / 2 + fill * 2 * .pi
        let tip = CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
        context.fill(Path(ellipseIn: CGRect(x: tip.x - width / 2, y: tip.y - width / 2, width: width, height: width)),
                     with: .color(colors[1]))
    }
}

// MARK: - Dials
//
// Three plain dials in a row: a thin track, a thin arc from the top, the number in heavy type in the
// middle, and a tracked capital label with a chevron. Recovery takes the colour of its band.

private struct NoopDialRings: View {
    let values: NoopRingValues
    let open: (NoopCircle) -> Void

    var body: some View {
        do {
            HStack(spacing: 0) {
                place(.sleep)
                place(.recovery)
                place(.strain)
            }
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place]
        Group {
            switch circle {
            case .sleep:
                dial(circle, text: values.sleep.map { String(localized: "\(Int((min(1, $0) * 100).rounded()))") }, percent: true, color: Color(hex: 0x7FA6C4))
            case .recovery: dial(circle, text: values.text(circle), percent: true, color: recoveryColor)
            case .strain: dial(circle, text: values.text(circle), color: Color(hex: 0x0093E7), target: values.strainTarget)
            case .energy, .food, .stress: dial(circle, text: values.text(circle), color: values.tint(circle) ?? .white)
            }
        }
        .noopCircleMenu(place)
    }

    private var recoveryColor: Color {
        guard let r = values.recovery else { return .white }
        return r >= 67 ? Color(hex: 0x16EC06) : r >= 34 ? Color(hex: 0xFFDE00) : Color(hex: 0xFF0026)
    }

    private func dial(_ circle: NoopCircle, text: String?, percent: Bool = false, color: Color, target: ClosedRange<Double>? = nil) -> some View {
        Button { open(circle) } label: { dialBody(circle.title, fill: values.fill(circle), text: text, percent: percent, color: color, target: target) }
            .buttonStyle(NoopHTMLPressStyle())
    }

    private func dialBody(_ title: String, fill: Double, text: String?, percent: Bool, color: Color,
                          target: ClosedRange<Double>?) -> some View {
        // WHOOP's Home, measured on a 440 pt screen: an 88 pt ring with a 6 pt rounded arc on a grey
        // track, a 28 pt heavy figure, and an 11 pt tracked label just under the ring.
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color(hex: 0x32383D), lineWidth: 6)
                // Strain's target: a lighter stretch of track, under the arc.
                if let target {
                    Circle().trim(from: target.lowerBound, to: target.upperBound)
                        .stroke(Color(hex: 0x5A5F62), style: StrokeStyle(lineWidth: 6, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                NoopSlotClock(continuous: false) { _, reveal in
                    Circle().trim(from: 0, to: min(1, fill * NoopRingValues.spring(reveal)))
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                // And a white tick across the track at the optimal strain, over everything.
                if let target {
                    GeometryReader { g in
                        Capsule().fill(.white)
                            .frame(width: 2, height: 6)
                            .offset(y: -g.size.height / 2)
                            .rotationEffect(.degrees(360 * (target.lowerBound + target.upperBound) / 2))
                            .frame(width: g.size.width, height: g.size.height)
                    }
                    .allowsHitTesting(false)
                }
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(text ?? "—").font(NoopHTMLFont.sans(28, weight: .heavy)).monospacedDigit()
                    if percent, text != nil { Text("%").font(NoopHTMLFont.sans(17, weight: .heavy)) }
                }
                .foregroundStyle(text == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
            }
            .padding(3)
            .frame(width: 88, height: 88)
            .noopFrostRim(Circle())
            HStack(spacing: 4) {
                NoopRingLabel(title: title, caps: true, tracking: 2)
                    .font(NoopHTMLFont.sans(11, weight: .bold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy)).foregroundStyle(NoopQuietInk())
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Gyro
//
// Aura's own: the three rings as tilted orbits around a glowing core, slowly turning like a
// gyroscope. Each orbit's lit length is its score, ending in a bright bead; the half of an orbit
// that passes behind the core is dimmer and thinner, the half in front brighter and fuller, so the
// three read as one object in space rather than three flat circles.

private struct NoopGyroRings: View {
    let values: NoopRingValues
    let open: (NoopCircle) -> Void
    private var action: () -> Void { { open(values.circles[.recovery]) } }

    @State private var onScreen = true
    @State private var appeared: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopDrawFinished) private var drawFinished

    /// 0…1 over the first 1.6 s on screen, eased out.
    private func gyroReveal(_ now: Date) -> Double {
        if reduceMotion || drawFinished || !onScreen { return 1 }
        let x = min(1, max(0, (appeared.map { now.timeIntervalSince($0) } ?? 0) / 1.6))
        return 1 - pow(1 - x, 3)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 14) {
                ZStack {
                    NoopOwnGraph {
                        NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0, paused: !onScreen || reduceMotion) { timeline in
                            Canvas { context, size in
                                NoopGyro.draw(in: &context, size: size, values: values.scaled(NoopRingValues.spring(gyroReveal(timeline.date))),
                                              colors: NoopRingMetric.allCases.map(color),
                                              t: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600))
                            }
                        }
                    }
                    NoopRingsCentre(values: values)
                }
                .frame(height: 260)
                .noopFrostRim(Circle())
                HStack(spacing: 0) {
                    ForEach(NoopRingMetric.allCases, id: \.self) { place in
                        let circle = values.circles[place]
                        Button { open(circle) } label: { legend(circle.title, values.legend(circle), color(place)) }
                            .buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(values.accessibilityText.noopLocalized)
        .modifier(NoopRingsOpen(circles: values.circles, open: open))
        .noopCircleMenu(nil)
        .modifier(NoopGyroVisibility(onScreen: $onScreen))
        .onAppear { if appeared == nil { appeared = Date() } }
    }

    private func color(_ place: NoopRingMetric) -> Color {
        switch values.circles[place] {
        case .recovery: Color(hex: 0x3DE6A5)
        case .strain: Color(hex: 0xFF9F5A)
        case .sleep: Color(hex: 0x8F9BFF)
        case let other: values.ringColor(other)
        }
    }

    private func legend(_ title: String, _ value: String?, _ color: Color) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Capsule().fill(color).frame(width: 12, height: 3)
                NoopRingLabel(title: title, caps: true, tracking: 1.1).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
            }
            Text(value ?? "—").font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct NoopGyroVisibility: ViewModifier {
    @Binding var onScreen: Bool
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) { content.onScrollVisibilityChange(threshold: 0.02) { onScreen = $0 } } else { content }
    }
}

private enum NoopGyro {
    /// `colors`: each orbit's, outermost first.
    static func draw(in context: inout GraphicsContext, size: CGSize, values: NoopRingValues, colors: [Color], t: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let base = min(size.width, size.height) / 2 - 8
        // Radius, tilt from face-on, the turn of its axis, and how fast that axis drifts.
        let orbits: [(r: Double, tilt: Double, phase: Double, drift: Double, fill: Double)] = [
            (Double(base), 1.12, 0.0, 0.05, values.fill(values.circles[.recovery])),
            (Double(base) * 0.86, 1.18, 2.1, -0.07, values.fill(values.circles[.strain])),
            (Double(base) * 0.72, 1.05, 4.2, 0.09, values.fill(values.circles[.sleep]))
        ]
        typealias Seg = (a: CGPoint, b: CGPoint, depth: Double, lit: Double, k: Int)
        var segs: [Seg] = []
        var beads: [(p: CGPoint, depth: Double, k: Int)] = []
        let steps = 160
        for (k, o) in orbits.enumerated() {
            let spin = o.phase + t * o.drift
            func point(_ th: Double) -> (CGPoint, Double) {
                let x = o.r * cos(th), y = o.r * sin(th) * cos(o.tilt), z = o.r * sin(th) * sin(o.tilt)
                let px = x * cos(spin) - y * sin(spin), py = x * sin(spin) + y * cos(spin)
                return (CGPoint(x: c.x + CGFloat(px), y: c.y + CGFloat(py)), z / o.r)
            }
            let start = -Double.pi / 2
            for i in 0..<steps {
                let u0 = Double(i) / Double(steps), u1 = Double(i + 1) / Double(steps)
                let (a, d0) = point(start + u0 * 2 * .pi), (b, d1) = point(start + u1 * 2 * .pi)
                let lit = u1 <= o.fill ? 0.35 + 0.65 * (u1 / max(o.fill, 0.001)) : 0
                segs.append((a, b, (d0 + d1) / 2, lit, k))
            }
            if o.fill > 0.004 {
                let (p, d) = point(start + o.fill * 2 * .pi)
                beads.append((p, d, k))
            }
        }
        func drawSeg(_ s: Seg) {
            var path = Path(); path.move(to: s.a); path.addLine(to: s.b)
            let front = (s.depth + 1) / 2
            if s.lit > 0 {
                let w = 3 + 5 * front
                context.stroke(path, with: .color(colors[s.k].opacity((0.35 + 0.65 * front) * s.lit)),
                               style: StrokeStyle(lineWidth: w, lineCap: .round))
            } else {
                context.stroke(path, with: .color(.white.opacity(0.04 + 0.08 * front)), lineWidth: 1 + front)
            }
        }
        func drawBead(_ b: (p: CGPoint, depth: Double, k: Int)) {
            let front = (b.depth + 1) / 2, g = 9 + 7 * front
            context.fill(Path(ellipseIn: CGRect(x: b.p.x - g, y: b.p.y - g, width: 2 * g, height: 2 * g)),
                         with: .radialGradient(Gradient(colors: [colors[b.k].opacity(0.9), colors[b.k].opacity(0)]),
                                               center: b.p, startRadius: 0, endRadius: g))
            let s = 3 + 2.5 * front
            context.fill(Path(ellipseIn: CGRect(x: b.p.x - s, y: b.p.y - s, width: 2 * s, height: 2 * s)), with: .color(.white))
        }
        context.blendMode = .plusLighter
        // Behind the core, then the core, then in front of it.
        for s in segs where s.depth < 0 { drawSeg(s) }
        for b in beads where b.depth < 0 { drawBead(b) }
        let core = base * 0.42
        context.fill(Path(ellipseIn: CGRect(x: c.x - core, y: c.y - core, width: 2 * core, height: 2 * core)),
                     with: .radialGradient(Gradient(colors: [colors[0].opacity(0.22), colors[2].opacity(0.08), .clear]),
                                           center: c, startRadius: 0, endRadius: core))
        context.blendMode = .normal
        context.fill(Path(ellipseIn: CGRect(x: c.x - core * 0.62, y: c.y - core * 0.62, width: core * 1.24, height: core * 1.24)),
                     with: .color(NoopHTMLColor.canvas.opacity(0.75)))
        context.blendMode = .plusLighter
        for s in segs where s.depth >= 0 { drawSeg(s) }
        for b in beads where b.depth >= 0 { drawBead(b) }
    }
}

/// The donut's arc: shaded from start to end, a plain rounded end, springing out from the top when
/// it first appears.
private struct NoopDonutArc: View {
    let fill: Double
    let colors: [Color]
    /// Colour by place on the ring rather than shaded over the arc (strain), so the end shows how far it went.
    var heat: [(at: Double, hex: UInt32)]? = nil
    /// Strain's target: striped over the arc where the arc covers it.
    var target: ClosedRange<Double>? = nil

    @State private var drawn: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopDrawFinished) private var drawFinished
    @Environment(\.noopReturning) private var returning
    @Environment(\.noopStandIn) private var standIn
    /// The shell keeps a page alive beneath pushed pages; its rings fill again each time it comes back into view.
    @Environment(\.noopVisits) private var visits

    /// The page that takes over after a back slide: the slide's stand-in already played the fill, so this
    /// one shows it filled. Playing it again read as a double take.
    private var landedAfterBack: Bool { returning && !standIn }

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            let r = NoopDonut.groove(side / 2).radius, width = NoopDonut.groove(side / 2).width
            // A share card is drawn by ImageRenderer, where onAppear never runs: it asks for the whole arc.
            let f = min(1, max(0, fill)) * (drawFinished ? 1 : drawn)
            // Always in the view, so a fill animates as a sweep: inserted only when filled, the arc used to
            // fade in whole instead. The tip hides while there is nothing to fill.
            ZStack {
                Circle()
                    .trim(from: 0, to: f)
                    .stroke(AngularGradient(stops: heat.map { $0.map { Gradient.Stop(color: Color(hex: $0.hex), location: $0.at) } }
                                                ?? [.init(color: colors[0], location: 0), .init(color: colors[1], location: max(0.01, fill))],
                                            center: .center, startAngle: .degrees(-2), endAngle: .degrees(358)),
                            style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .frame(width: 2 * r, height: 2 * r)
                    .rotationEffect(.degrees(-90))
                if let target, f > target.lowerBound {
                    Canvas { context, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        var band = Path()
                        band.addArc(center: c, radius: r, startAngle: .radians(-.pi / 2 + target.lowerBound * 2 * .pi),
                                    endAngle: .radians(-.pi / 2 + min(target.upperBound, f) * 2 * .pi), clockwise: false)
                        let span = band.strokedPath(StrokeStyle(lineWidth: width, lineCap: .butt))
                        context.clip(to: span)
                        var lines = Path()
                        var x = c.x - r - width
                        while x < c.x + r + width {
                            lines.move(to: CGPoint(x: x, y: c.y + r + width)); lines.addLine(to: CGPoint(x: x + 2 * (r + width), y: c.y - r - width))
                            x += 6
                        }
                        context.stroke(lines, with: .color(.white.opacity(0.35)), lineWidth: 2)
                    }
                }
                // A white tick across the groove at each end of the target, over the arc.
                if let target {
                    Canvas { context, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        for end in [target.lowerBound, target.upperBound] {
                            let a = -.pi / 2 + end * 2 * .pi
                            var tick = Path()
                            tick.move(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r - width / 2), y: c.y + CGFloat(sin(a)) * (r - width / 2)))
                            tick.addLine(to: CGPoint(x: c.x + CGFloat(cos(a)) * (r + width / 2), y: c.y + CGFloat(sin(a)) * (r + width / 2)))
                            context.stroke(tick, with: .color(.white.opacity(0.9)), lineWidth: 1.5)
                        }
                    }
                }
                // The arc's round start cap reaches back past 12 o'clock, where the shading has wrapped to
                // the end colour: a darker blob at the start. Cap it in the start colour.
                Circle().fill(colors[0])
                    .frame(width: width, height: width)
                    .offset(y: -r)
                    .opacity(f > 0.004 ? 1 : 0)
                Circle().fill(heat.map { NoopDonut.heatColor($0, at: f) } ?? colors[1])
                    .frame(width: width, height: width)
                    .offset(y: -r)
                    .rotationEffect(.degrees(360 * f))
                    .opacity(fill > 0.004 ? 1 : 0)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .allowsHitTesting(false)
        .onAppear {
            // The fill plays each time Today comes back, as on Recovery, Strain and Sleep.
            if reduceMotion || landedAfterBack { drawn = 1; return }
            drawn = 0
            DispatchQueue.main.async { withAnimation(.spring(response: 1.2, dampingFraction: 0.8).delay(0.1)) { drawn = 1 } }
        }
        // Today shows the ring before its value has loaded; the fill plays when the value arrives, rather
        // than having played on an empty ring and then jumping to the number.
        // The fill plays each time the kept page comes back, as onAppear did when every back built it anew.
        .onChange(of: visits) { _, _ in
            guard !reduceMotion else { return }
            drawn = 0
            DispatchQueue.main.async { withAnimation(.spring(response: 1.2, dampingFraction: 0.8).delay(0.1)) { drawn = 1 } }
        }
        .onChange(of: fill > 0.004) { _, has in
            guard has, !reduceMotion, !landedAfterBack else { return }
            drawn = 0
            DispatchQueue.main.async { withAnimation(.spring(response: 1.2, dampingFraction: 0.8).delay(0.05)) { drawn = 1 } }
        }
    }
}


/// The name under a ring. Rings have their own catalog entries ("ring.recovery" …) so a language can give a
/// short form where the full word does not fit (Russian "Восстановление", 7 Dec 2026); any other title reads
/// as elsewhere. A name that still does not fit first loses its letter spacing, then takes a second line:
/// its size never changes, and a name that fits is drawn exactly as before.
struct NoopRingLabel: View {
    let title: String
    var caps = false
    var tracking: CGFloat = 0

    static func text(_ title: String) -> String {
        let key = "ring." + title.lowercased()
        let short = Bundle.main.localizedString(forKey: key, value: nil, table: nil)
        return short == key ? title.noopLocalized : short
    }

    private var shown: String { caps ? Self.text(title).noopCaps : Self.text(title) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: shown).noopCapsTracking(tracking).lineLimit(1)
            Text(verbatim: shown).lineLimit(1)
            Text(verbatim: shown).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}
