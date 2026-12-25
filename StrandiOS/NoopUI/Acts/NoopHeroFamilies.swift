import SwiftUI

// MARK: - Header families
//
// The theme (`NoopTheme`) sets the look of every page: Dials gives Recovery, Strain and Sleep dial rings, Donuts donut
// rings, Glance its spheres of dots and dotted cards, Glow its dials of ticks and glowing cards, Outline its thick rings in outlined
// cards, Neon its rings from pale to deep and filled cards, and Aura its own drawings. A header the wearer put on a page draws in its own look, over the theme's
// background and cards.

enum NoopHeroFamily: Hashable, CaseIterable, RawRepresentable {
    case noop, dials, donut, glance, glow, outline, neon
    /// A theme written as a recipe, by its id.
    case kit(String)

    static let allCases: [NoopHeroFamily] = [.noop, .dials, .donut, .glance, .glow, .outline, .neon] + NoopThemeRecipe.all.map { .kit($0.id) }

    /// The stored value. One this build does not know is no theme, so the app draws as Aura and leaves it stored.
    init?(rawValue: String) {
        guard let family = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = family
    }

    /// Never by comparing families: `==` itself reads this name.
    var rawValue: String {
        switch self {
        case .noop: "noop"
        case .dials: "dials"
        case .donut: "donut"
        case .glance: "glance"
        case .glow: "glow"
        case .outline: "outline"
        case .neon: "neon"
        case .kit(let id): id
        }
    }

    /// The weather sky was drawn for these three; every other theme has a background of its own.
    var wearsSky: Bool { self == .noop || self == .dials || self == .donut }

    /// How a recipe theme is drawn; nil for Aura's own, but for Glance, whose cards are a recipe under its own headers.
    var recipe: NoopThemeRecipe? {
        switch self {
        case .kit(let id): .named(id)
        case .glance: .glance
        default: nil
        }
    }

    /// The theme. A page that stays open reads `NoopTheme.key` with `@AppStorage` instead, so it changes with it.
    static var current: NoopHeroFamily {
        UserDefaults.standard.string(forKey: NoopTheme.key).flatMap(NoopHeroFamily.init) ?? .noop
    }

    /// The look of the header on a page with these sections: the first one decides, and the plain "hero" is the theme's.
    static func forPage(_ sections: [String]) -> NoopHeroFamily {
        switch sections.first(where: { $0.hasPrefix("hero") }) {
        case "hero-dials": return .dials
        case "hero-donut": return .donut
        case "hero-glance": return .glance
        case "hero-glow": return .glow
        case "hero-outline": return .outline
        case "hero-neon": return .neon
        case nil, "hero": return current
        default: return .noop
        }
    }
}

private struct NoopPageFamilyKey: EnvironmentKey { static let defaultValue = NoopHeroFamily.noop }

extension EnvironmentValues {
    /// The theme, as the page being drawn has it.
    var noopPageFamily: NoopHeroFamily {
        get { self[NoopPageFamilyKey.self] }
        set { self[NoopPageFamilyKey.self] = newValue }
    }
}

extension NoopHeroFamily {
    /// Outline's drawings, which a recipe theme shares: they hand over to the kit's parts, or take its values.
    var outlines: Bool { self == .outline || recipe != nil }

    /// Glow, Outline, Neon and every recipe draw every card on their own surface; the others only have headers and a background.
    var lightsCards: Bool { self == .glow || self == .outline || self == .neon || recipe != nil }

    /// A day's colour in this family's own colours, for the month sheet and the share cards, so both read like
    /// the header they were opened from. `value` is the score, 0–100 (strain on its stored scale).
    func dayColor(_ kind: NoopHeroScore.Kind, _ value: Double) -> Color {
        switch (kind, self) {
        case (_, .kit): return recipe?.score(kind, value) ?? NoopHeroFamily.noop.dayColor(kind, value)
        case (.recovery, .dials):
            return value >= 67 ? Color(hex: 0x16EC06) : value >= 34 ? Color(hex: 0xFFDE00) : Color(hex: 0xFF0026)
        case (.recovery, .noop), (.recovery, .donut), (.recovery, .glance), (.recovery, .glow), (.recovery, .outline):
            return value >= 67 ? Color(hex: 0x5BF0A6) : value >= 34 ? Color(hex: 0xF7D86A) : Color(hex: 0xF57A72)
        // The bright middle of each of Neon's rings, which have one colour family per score.
        case (.recovery, .neon):
            return value >= 67 ? Color(hex: 0x74F88B) : value >= 34 ? Color(hex: 0xFFC94A) : Color(hex: 0xFF7460)
        case (.strain, .neon): return Color(hex: 0x55C0FF)
        case (.sleep, .neon): return Color(hex: 0x9C74FA)
        case (.strain, .dials): return Color(hex: 0x0093E7)
        case (.strain, .noop), (.strain, .donut): return Color(hex: 0xF0A43C)
        case (.strain, .glance), (.strain, .glow), (.strain, .outline): return NoopStrainBand(value).color
        case (.sleep, .dials): return Color(hex: 0x7C93A8)
        case (.sleep, .noop), (.sleep, .donut): return Color(hex: 0x9C8CFF)
        case (.sleep, .glance), (.sleep, .glow), (.sleep, .outline): return NoopSleepBand(value).color
        }
    }
}

/// Where a sleep score sits: poor, sufficient from 70, optimal from 85.
enum NoopSleepBand: Int, CaseIterable {
    case poor, sufficient, optimal

    init(_ score: Double) { self = score >= 85 ? .optimal : score >= 70 ? .sufficient : .poor }

    var color: Color {
        switch self {
        case .poor: Color(hex: 0xF2445B)
        case .sufficient: Color(hex: 0xF5CF3B)
        case .optimal: Color(hex: 0x2BD94F)
        }
    }
}

/// How hard a day was, at the limits `StrainGauge.stateLabel` names (6, 10, 14 and 18 of 21), from the stored
/// 0–100 strain, so the wearer's choice of scale never moves a colour. Calm blue to hot.
enum NoopStrainBand: Int, CaseIterable {
    case light, moderate, strenuous, high, allOut

    init(_ strain: Double) {
        switch strain / 100 {
        case ..<(6.0 / 21): self = .light
        case ..<(10.0 / 21): self = .moderate
        case ..<(14.0 / 21): self = .strenuous
        case ..<(18.0 / 21): self = .high
        default: self = .allOut
        }
    }

    var color: Color {
        switch self {
        case .light: Color(hex: 0x3D8BFF)
        case .moderate: Color(hex: 0x4FD0E8)
        case .strenuous: NoopHTMLColor.warm
        case .high: NoopRingValues.strainHot
        case .allOut: Color(hex: 0xFF4F3A)
        }
    }
}

/// What a score header shows: the figure, its fill, its colours and its word.
struct NoopHeroScore {
    enum Kind { case recovery, strain, sleep }
    let kind: Kind
    /// 0…1 of the ring.
    let fill: Double
    /// The figure as text, nil when not measured.
    let text: String?
    /// Shown after the figure ("%"), empty for none.
    var suffix = "%"
    /// For strain: today's target as fractions of the ring.
    var target: ClosedRange<Double>? = nil
    /// For strain: the target as the wearer reads it ("39 – 77%").
    var targetText: String? = nil
}

// MARK: Flat dials

/// A large ring with a flat-ended arc from the top on a grey track; in the middle a heavy figure, a
/// tracked label, and for sleep a three-band marker of where the night sits.
struct NoopDialsHero: View {
    let score: NoopHeroScore
    var recovery: Double? = nil

    private var color: Color {
        switch score.kind {
        case .sleep: return Color(hex: 0x7C93A8)
        case .strain: return Color(hex: 0x0093E7)
        case .recovery:
            guard let r = recovery else { return Color(hex: 0x6E7780) }
            return r >= 67 ? Color(hex: 0x16EC06) : r >= 34 ? Color(hex: 0xFFDE00) : Color(hex: 0xFF0026)
        }
    }

    private var label: String {
        switch score.kind {
        case .sleep: "SLEEP\nSCORE"
        case .strain: "STRAIN"
        case .recovery: "RECOVERY"
        }
    }

    var body: some View {
        let side = NoopPageHeroMetrics.heroSide
        NoopSlotClock(continuous: false) { _, reveal in
            ZStack {
                // Proportions from the reference: the stroke is about a sixteenth of the ring's width.
                Circle().stroke(Color(hex: 0x3A4148), lineWidth: 17)
                // Strain's target: a lighter stretch of track under the arc.
                if score.kind == .strain, let target = score.target {
                    Circle().trim(from: target.lowerBound, to: target.upperBound)
                        .stroke(Color(hex: 0x5A5F62), style: StrokeStyle(lineWidth: 17, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
                Circle().trim(from: 0, to: min(1, score.fill) * NoopRingValues.spring(reveal))
                    .stroke(color, style: StrokeStyle(lineWidth: 17, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                // And a white tick across the track at the optimal strain.
                if score.kind == .strain, let target = score.target {
                    GeometryReader { g in
                        Capsule().fill(.white)
                            .frame(width: 3, height: 17)
                            .offset(y: -g.size.height / 2)
                            .rotationEffect(.degrees(360 * (target.lowerBound + target.upperBound) / 2))
                            .frame(width: g.size.width, height: g.size.height)
                    }
                    .allowsHitTesting(false)
                }
                VStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(score.text ?? "—").font(NoopHTMLFont.sans(64, weight: .heavy)).monospacedDigit()
                        if score.text != nil, !score.suffix.isEmpty {
                            Text(score.suffix.noopLocalized).font(NoopHTMLFont.sans(30, weight: .heavy))
                        }
                    }
                    .foregroundStyle(score.text == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                    Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).noopCapsTracking(2)
                        .multilineTextAlignment(.center).foregroundStyle(NoopHTMLColor.inkSoft)
                    if score.kind == .sleep { bands.padding(.top, 4) }
                }
            }
            .padding(8)
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label.replacingOccurrences(of: "\n", with: " ").capitalized) \(score.text ?? String(localized: "not measured"))\(score.text == nil ? "" : score.suffix)")
    }

    /// Poor, sufficient, optimal: the band the night sits in is lit.
    private var bands: some View {
        let lit = NoopSleepBand(score.fill * 100)
        return HStack(spacing: 3) {
            ForEach(NoopSleepBand.allCases, id: \.self) { band in
                Capsule().fill(band == lit ? band.color : Color.white.opacity(0.18))
                    .frame(width: 20, height: 3)
            }
        }
    }
}

// MARK: Donut style

/// A thick recessed track with a rounded arc inside it, a raised inner disc, the figure in the score's
/// colour with its word beneath; strain adds a hatched target band and the target written under the
/// ring.
struct NoopDonutHero: View {
    let score: NoopHeroScore

    private var colors: [Color] {
        switch score.kind {
        case .strain: [Color(hex: 0xFFE3A3), Color(hex: 0xF0A43C)]
        case .recovery: [Color(hex: 0xE6F27A), Color(hex: 0x8BCB3C)]
        case .sleep: [Color(hex: 0xB9B3FF), Color(hex: 0x7468E0)]
        }
    }

    private var word: String {
        switch score.kind {
        case .strain: "Strain"
        case .recovery: "Recovered"
        case .sleep: "Quality"
        }
    }

    var body: some View {
        let side = NoopPageHeroMetrics.heroSide
        VStack(spacing: 10) {
            NoopSlotClock(continuous: false) { _, reveal in
                ZStack {
                    Canvas { context, size in draw(&context, size, reveal: reveal) }
                    VStack(spacing: 0) {
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(score.text ?? "—").font(NoopHTMLFont.sans(54, weight: .semibold)).monospacedDigit()
                            if score.text != nil, !score.suffix.isEmpty {
                                Text(score.suffix.noopLocalized).font(NoopHTMLFont.sans(26, weight: .semibold))
                            }
                        }
                        .foregroundStyle(score.text == nil ? NoopHTMLColor.faint : colors[1])
                        Text(word.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
            }
            .frame(width: side - (score.targetText == nil ? 0 : 26), height: side - (score.targetText == nil ? 0 : 26))
            if let t = score.targetText {
                (Text("Target Strain: ").foregroundStyle(NoopHTMLColor.copy) + Text(t.noopLocalized).foregroundStyle(NoopHTMLColor.ink))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(word) \(score.text ?? String(localized: "not measured"))\(score.text == nil ? "" : score.suffix)")
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = min(size.width, size.height) / 2
        let width = outer * 0.2, r = outer - width / 2 - 6
        func arc(_ a: Double, _ b: Double) -> Path {
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .radians(-.pi / 2 + a * 2 * .pi), endAngle: .radians(-.pi / 2 + b * 2 * .pi), clockwise: false)
            return p
        }
        // The outer disc, a little lighter than the page.
        context.fill(Path(ellipseIn: CGRect(x: c.x - outer, y: c.y - outer, width: 2 * outer, height: 2 * outer)),
                     with: .linearGradient(Gradient(colors: [Color(hex: 0x2C303A), Color(hex: 0x1D2028)]),
                                           startPoint: CGPoint(x: c.x, y: c.y - outer), endPoint: CGPoint(x: c.x, y: c.y + outer)))
        // The recessed track: darker, with a shadow along its inner top edge.
        context.stroke(arc(0, 1), with: .color(Color(hex: 0x14161C)), lineWidth: width)
        var shade = context
        shade.addFilter(.blur(radius: 3))
        shade.stroke(arc(0, 1).offsetBy(dx: 0, dy: 2), with: .color(.black.opacity(0.45)), lineWidth: 3)
        // The raised inner disc.
        let inner = r - width / 2 - 4
        var lift = context
        lift.addFilter(.shadow(color: .black.opacity(0.5), radius: 8, y: 4))
        lift.fill(Path(ellipseIn: CGRect(x: c.x - inner, y: c.y - inner, width: 2 * inner, height: 2 * inner)),
                  with: .linearGradient(Gradient(colors: [Color(hex: 0x30343F), Color(hex: 0x23262E)]),
                                        startPoint: CGPoint(x: c.x, y: c.y - inner), endPoint: CGPoint(x: c.x, y: c.y + inner)))
        context.stroke(Path(ellipseIn: CGRect(x: c.x - inner, y: c.y - inner, width: 2 * inner, height: 2 * inner)),
                       with: .color(.white.opacity(0.06)), lineWidth: 1)
        // Strain's target: hatched, inside the track.
        if let t = score.target {
            let band = arc(t.lowerBound * reveal, t.upperBound * reveal).strokedPath(StrokeStyle(lineWidth: width - 8, lineCap: .round))
            var hatch = context
            hatch.clip(to: band)
            hatch.fill(band, with: .color(colors[1].opacity(0.22)))
            var lines = Path()
            var x = c.x - outer
            while x < c.x + outer {
                lines.move(to: CGPoint(x: x, y: c.y + outer)); lines.addLine(to: CGPoint(x: x + 2 * outer, y: c.y - outer))
                x += 5
            }
            hatch.stroke(lines, with: .color(colors[1].opacity(0.5)), lineWidth: 1.2)
        }
        // The score: a rounded arc inside the track, shaded along its length.
        let f = min(1, score.fill) * NoopRingValues.spring(reveal)
        guard f > 0.004 else { return }
        context.stroke(arc(0, f), with: noopArcShading(colors[0], colors[1], center: c, fill: f, radius: r, lineWidth: width - 8),
                       style: StrokeStyle(lineWidth: width - 8, lineCap: .round))
    }
}

/// A colour run along a rounded arc from the top: it starts under the start cap and ends under the
/// end cap, so neither cap picks up the other end's colour where a full-circle gradient wraps.
func noopArcShading(_ from: Color, _ to: Color, center: CGPoint, fill: Double, radius: CGFloat, lineWidth: CGFloat) -> GraphicsContext.Shading {
    let cap = Double(lineWidth / 2 / max(radius, 1))
    let span = min(1, (fill * 2 * .pi + 2 * cap) / (2 * .pi))
    return .conicGradient(Gradient(stops: [.init(color: from, location: 0), .init(color: to, location: span)]),
                          center: center, angle: .radians(-.pi / 2 - cap))
}
