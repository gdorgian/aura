import StrandDesign
import SwiftUI

// MARK: - What the cards of Trends, Vitals and Heart are about

extension NoopGlowTopic {
    /// A Trends section's light.
    static func trends(_ section: String) -> NoopGlowTopic {
        switch section {
        case "changes": .energy
        case "bloodwork": .heart
        case "experiments": .night
        case "explore": .body
        case "summaries": .breath
        default: .neutral
        }
    }

    /// A marker's light, by its key, then by its category: the catalogue holds far more than the score pages show.
    static func of(marker key: String, category: String) -> NoopGlowTopic {
        switch key {
        case "max_hr", "scale_heart_rate": .heart
        case "vo2max", "vo2max_est", "stress", "mood": .breath
        case "active_kcal", "scale_metabolism": .energy
        case "steps_est", "body_age", "fitness_age", "vitality", "scale_body_age": .neutral
        default:
            switch category {
            case "Health", "Body composition": .body
            case "Rest": .night
            default: of(measure: key)
            }
        }
    }

    /// One of the five overnight signals, by `NoopVital.key`.
    static func of(vital key: String) -> NoopGlowTopic { of(measure: key == "resp" ? "resp_rate" : key == "skin" ? "skin_temp" : key) }
}

extension NeonTopic {
    /// A Trends section's drawing.
    static func trends(_ section: String) -> NeonTopic {
        switch section {
        case "changes": .vitals
        // The past, on a clock.
        case "then-now": .alarm
        case "bloodwork": .heart
        case "experiments": .bedtime
        // Signals against each other, and what was written down.
        case "explore": .hrv
        case "summaries": .journal
        default: .day
        }
    }

    /// A marker's drawing, by its key, then by its category.
    static func of(marker key: String, category: String) -> NeonTopic {
        switch key {
        case "max_hr", "scale_heart_rate": .heart
        case "vo2max", "vo2max_est": .breathing
        case "steps_est": .steps
        case "active_kcal", "scale_metabolism": .energy
        case "stress": .stress
        case "mood": .journal
        case "body_age", "fitness_age", "vitality", "scale_body_age": .day
        case "scale_water", "scale_water_pct": .water
        case "scale_protein", "scale_protein_pct": .food
        case "lean_mass", "scale_fat_free", "scale_muscle", "scale_skeletal": .workout
        case "hours_vs_needed_pct", "restorative_min": .sleep
        default:
            switch category {
            case "Nutrition": .food
            case "Health", "Body composition": .weight
            default: of(measure: key).topic
            }
        }
    }

    /// One of the five overnight signals, by `NoopVital.key`.
    static func of(vital key: String) -> NeonTopic { of(measure: key == "resp" ? "resp_rate" : key == "skin" ? "skin_temp" : key).topic }
}

extension View {
    /// Tabs on a Neon card pick in white: the page's accent says how body age stands, and in Neon a card's colour only
    /// says its topic.
    func noopNeonTabs(_ neon: NeonTopic?) -> some View {
        transformEnvironment(\.noopAccent) { if neon != nil { $0 = NoopAccent(fill: .white) } }
    }
}

// MARK: - Body age

extension NeonRing {
    /// Pink to violet, younger or older. Half the ring is the wearer's own age and either end is ten years from it, so an
    /// arc that stops short of the lighter stretch is a younger body. In two hundredths, as the scores.
    static func bodyAge(_ age: Double?, own: Double) -> NeonRing {
        let fill = age.map { own > 0 ? min(1, max(0.02, 0.5 + ($0 - own) / 20)) : 0.5 }.map { ($0 * 200).rounded() / 200 }
        return NeonRing(fill: fill, hues: [0xFFE0EC, 0xFFB8D6, 0xFF8FC2, 0xF56DB8, 0xD85CCB, 0xAE55DC], target: age != nil && own > 0 ? 0.485...0.515 : nil)
    }
}

/// Trends' header: body age in one big ring, and under it how it stands against the wearer's own.
struct NoopNeonAgeHero: View {
    let age: Double?
    /// This week's figure while body age calibrates, in grey over an empty ring.
    let provisional: Double?
    let own: Double
    /// "3.4 years younger", or what body age waits for.
    let standing: String
    let weekChange: Double?
    let spoken: String

    var body: some View {
        VStack(spacing: NoopSpace.xl) {
            VStack(spacing: 3) {
                Text(verbatim: (age ?? provisional).map { AgesFormat.plain($0) } ?? "—").font(NoopNeonType.figure(70))
                    .tracking(-1).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(age == nil ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                Text("BODY AGE").noopCardFont(.sans(14, weight: .medium)).noopCapsTracking(0.6)
                    .foregroundStyle(NoopNeonRingView.quiet).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 160)
            .frame(width: NoopNeonHero.side, height: NoopNeonHero.side)
            .background { NoopNeonRingView(ring: .bodyAge(age, own: own), side: NoopNeonHero.side) }
            // The ring's light runs past its frame, onto the page.
            .padding(.top, NoopSpace.m)
            VStack(spacing: NoopSpace.xs) {
                Text(verbatim: standing).noopCardFont(.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if age != nil, own > 0 {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: NoopSpace.m) { ownAge; week }
                        VStack(spacing: NoopSpace.xxs) { ownAge; week }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    /// What the lighter stretch of the ring is.
    private var ownAge: some View {
        HStack(spacing: NoopSpace.xs) {
            Capsule().fill(Color(hex: 0x575F66)).frame(width: 20, height: 9)
            Text(verbatim: "Your age".noopLocalized + " " + AgesFormat.plain(own))
        }
        .modifier(Small())
    }

    @ViewBuilder private var week: some View {
        if let change = weekChange, abs(change) >= 0.05 {
            HStack(spacing: NoopSpace.xxs) {
                Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .semibold))
                Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week")
            }
            .modifier(Small())
        }
    }

    private struct Small: ViewModifier {
        func body(content: Content) -> some View {
            content.noopCardFont(.sans(NoopType.subhead, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1)
        }
    }
}

// MARK: - Heart

/// Heart's header: the pulse in large figures under the heart's drawing. Only the figure beats; the drawing is one
/// still, with room for three digits, so a new pulse never asks for another.
struct NoopNeonPulseHero: View {
    let anchor: Date
    let bpm: Int?
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let foot: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            // The page keeps the figure's place and its words; the one that beats has a graph of its own, with room to grow.
            figure.opacity(0).overlay {
                NoopOwnGraph {
                    NoopAnimatedTimeline(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0, paused: bpm == nil) { timeline in
                        let beat = Act2HeartbeatSample(elapsed: max(0, timeline.date.timeIntervalSince(anchor)), reduceMotion: reduceMotion || bpm == nil)
                        figure.scaleEffect(beat.scale, anchor: .leading).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(.white)
                }
                .padding(.trailing, -24).padding(.vertical, -8)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Text(verbatim: caption.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.78).multilineTextAlignment(.leading)
                .frame(minHeight: Self.foot, alignment: .bottomLeading)
                .padding(.trailing, NoopNeonRow.art)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, NoopNeonTile.side).padding(.vertical, NoopSpace.m)
        .frame(maxWidth: .infinity, minHeight: NoopNeonTile.height(.large), alignment: .leading)
        .background {
            NoopNeonGround(topic: .heart, lit: bpm != nil) { size in
                NeonWords(areas: [CGRect(x: 0, y: size.height - NoopSpace.m - Self.foot, width: size.width - NoopNeonRow.art + 6, height: Self.foot)],
                          figures: [CGRect(x: 0, y: NoopSpace.m + 10, width: 172, height: 74)])
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(bpm.map(String.init) ?? "—"), \(caption.noopLocalized)"))
    }

    private var figure: some View {
        Text(verbatim: bpm.map(String.init) ?? "—").font(NoopNeonType.figure(84)).tracking(-1).monospacedDigit()
            .lineLimit(1).fixedSize()
    }
}
