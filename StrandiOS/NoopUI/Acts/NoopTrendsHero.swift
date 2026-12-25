import StrandAnalytics
import SwiftUI

// MARK: - Trends hero
//
// The top of Trends: the page name, the body-age orb, and the pace-of-aging card rising out of the
// orb's glow, closed by the door to Your ages.

struct NoopTrendsHero: View {
    /// Which drawing holds the age: 0 the orb, 1 tree rings, 2 a breathing field.
    var style = 0
    var bodyAge: Double?
    /// This week's figure while Body Age calibrates: drawn greyed, never coloured or compared.
    var provisionalAge: Double? = nil
    /// Exact years (`NoopAgesRecord.exactChronoAge`).
    var chronoAge: Double
    var pace: AgingPace.Result?
    var paceWeeks: Int
    /// Body age now against a week ago (negative is younger), so progress shows without opening the sheet.
    var weekChange: Double? = nil
    /// Shown in the orb while there is no age yet.
    var waitingReason: String
    /// How much this body age rests on: "11 of 13 measures · blood 8 months old". Nil hides it.
    var freshness: String? = nil
    /// Opens the full list of what body age read (the freshness line's tap).
    var openInputs: (() -> Void)? = nil
    var openAges: () -> Void
    @Environment(\.noopWindow) private var window
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// Set on the orb's section only: the tree rings and the field keep their own look on a Neon page.
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopGlows) private var glows
    /// Glow's header takes the orb's place; the tree rings and the field stay.
    private var glowing: Bool { glows && style == 0 }

    /// Edge to edge: the orb's frame is the full screen width, past the page gutters.
    /// Sized so the visible orb (the frame less its inset for the moving outline) matches the other
    /// pages' heroes; the drifting specks still reach past it.
    private var orbSide: CGFloat { min(window.fullIfMeasured ?? .infinity, NoopPageHeroMetrics.heroSide / 0.79) }
    /// How far the card rises behind the orb.
    private var overlap: CGFloat { orbSide * 0.36 }
    /// Type inside the orb follows its size.
    private var typeScale: CGFloat { orbSide / 330 }

    private var yearsDifference: Double? {
        guard let bodyAge, chronoAge > 0 else { return nil }
        return bodyAge - chronoAge
    }

    /// Green under your age, amber over it, the blues only in the year either side of it.
    var colorScore: Double { NoopAuraOrbModel.colorScore(yearsDifference: yearsDifference) }

    /// A faster pace makes the outline lumpier; without a pace yet, the distance from your age does.
    private var shapeScore: Double {
        if let pace, pace.isDefensible { return min(max((pace.pace - 0.4) / 2.0, 0), 1) }
        return min(max(0.3 + (yearsDifference ?? 0) / 12, 0), 1)
    }

    var body: some View {
        if neon != nil {
            VStack(spacing: NoopSpace.xl) {
                NoopNeonAgeHero(age: bodyAge, provisional: provisionalAge, own: chronoAge, standing: deltaLine.noopLocalized,
                                weekChange: weekChange, spoken: spoken)
                paceCard
            }
        } else if glowing {
            VStack(spacing: NoopSpace.cardGap) {
                NoopGlowAgeHero(age: bodyAge, provisional: provisionalAge, own: chronoAge, standing: deltaLine.noopLocalized,
                                weekChange: weekChange, color: NoopAuraOrbModel.palette(colorScore).bottom, spoken: spoken)
                paceCard
            }
        } else if style == 0, let recipe = theme.recipe, recipe.dotted {
            NoopKitAges(hero: self, recipe: recipe)
        } else if style == 0, theme.outlines {
            // The tree rings and the field are the wearer's own choice, whatever the theme.
            NoopOutlineAges(hero: self)
        } else {
            ZStack(alignment: .top) {
                paceCard
                    .padding(.top, orbSide - overlap)
                Color.clear
                    .frame(height: orbSide)
                    .overlay { orb.frame(width: orbSide, height: orbSide) }
            }
        }
    }

    // MARK: Orb

    private var orb: some View {
        let palette = NoopAuraOrbModel.palette(colorScore)
        return ZStack {
            Group {
                switch style {
                case 1: NoopAgeTreeRings(bodyAge: bodyAge, chronoAge: Int(chronoAge), palette: palette)
                case 2: NoopAgeField(palette: palette, shapeScore: shapeScore)
                default: NoopAuraOrb(shapeScore: shapeScore, colorScore: colorScore, paused: bodyAge == nil, drift: 0.55)
                }
            }
            .transition(.opacity)
            VStack(spacing: 6) {
                // One decimal, as Your ages shows the same estimate.
                Text((bodyAge ?? provisionalAge).map { AgesFormat.plain($0) } ?? "\u{2014}")
                    .font(NoopHTMLFont.outfit(50 * typeScale, weight: .semibold))
                    .tracking(-0.5)
                    .monospacedDigit()
                    .foregroundStyle(bodyAge == nil ? NoopHTMLColor.muted : .white)
                Text("BODY AGE")
                    .font(NoopHTMLFont.sans(NoopType.caption * typeScale, weight: .semibold))
                    .noopCapsTracking(2.2)
                    .foregroundStyle(.white)
                Text(deltaLine.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead * typeScale, weight: .semibold))
                    .foregroundStyle(bodyAge == nil ? NoopHTMLColor.copy : palette.bottom)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
                if bodyAge != nil, let change = weekChange, abs(change) >= 0.05 {
                    HStack(spacing: 4) {
                        Image(systemName: change < 0 ? "arrow.down" : "arrow.up")
                            .font(.system(size: 10 * typeScale, weight: .bold))
                        Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week")
                            .monospacedDigit()
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption * typeScale, weight: .semibold))
                    .foregroundStyle(change < 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.35)))
                    .padding(.top, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 10)
            .frame(maxWidth: orbSide * 0.55)
            .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// What VoiceOver reads for the age.
    var spoken: String {
        bodyAge.map { String(localized: "Body age \(AgesFormat.plain($0)), \(deltaLine)") + weekWords } ?? String(localized: "Body age, \(waitingReason)")
    }

    private var weekWords: String {
        guard let c = weekChange, abs(c) >= 0.05 else { return "" }
        return String(localized: ", \(abs(c).formatted(.number.precision(.fractionLength(1)))) years \(c < 0 ? "down" : "up") this week")
    }

    var deltaLine: String {
        guard bodyAge != nil else { return waitingReason }
        guard let d = yearsDifference else { return "from the last 7 days" }
        let years = AgesFormat.plain(abs(d))
        if abs(d) < 0.05 { return String(localized: "right on your age") }
        return d > 0 ? String(localized: "\(years) years older") : String(localized: "\(years) years younger")
    }

    // MARK: Pace card

    var paceIsShown: Bool { pace?.isDefensible == true }

    private var paceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("PACE OF AGING")
                    .noopCardFont(.sans(11.5, weight: .bold))
                    .noopCapsTracking(1.6)
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 8)
                statusChip
            }
            .padding(.top, neon == nil && !glowing ? overlap - 14 : 18)

            ZStack(alignment: .top) {
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.white.opacity(0.28))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                            .frame(width: 13, height: 13)
                        Text("Slow")
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Text(String(localized: "speed.fast", defaultValue: "Fast"))
                        NoopAuraFastGlyph().frame(width: 15, height: 15)
                    }
                }
                .noopCardFont(.sans(13, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)

                valueReadout
                    .frame(height: 26)
                    .padding(.top, 9)
            }
            .padding(.top, 22)

            NoopAuraPaceRuler(pace: paceIsShown ? pace?.pace : nil, glowing: glowing)
                .padding(.top, 6)

            if let freshness, bodyAge != nil {
                Button { openInputs?() } label: {
                    HStack(spacing: 4) {
                        Text(freshness).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .noopCardFont(.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .padding(.top, 8)
                .accessibilityLabel(Text("Body age reads \(freshness)"))
                .accessibilityHint(Text("Shows each measure"))
            }

            Button(action: openAges) {
                Text("YOUR AGES")
                    .noopCardFont(.sans(11.5, weight: .bold))
                    .noopCapsTracking(1.6)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 40)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(NoopHTMLPressStyle())
            .padding(.top, freshness != nil && bodyAge != nil ? 4 : 24)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.bottom, 16)
        .background {
            if let neon { NoopNeonGround(topic: neon) } else if glowing { NoopGlowSurface(topic: .neutral) } else {
                // The card has no top edge: it fades up into the orb's glow.
                RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                    .fill(LinearGradient(stops: [
                        .init(color: Color.white.opacity(0), location: 0),
                        .init(color: Color.white.opacity(0.025), location: 0.4),
                        .init(color: Color.white.opacity(0.06), location: 1)
                    ], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                    .strokeBorder(LinearGradient(stops: [
                        .init(color: Color.white.opacity(0), location: 0.25),
                        .init(color: Color.white.opacity(0.08), location: 0.7),
                        .init(color: Color.white.opacity(0.10), location: 1)
                    ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }

    /// The pace in words, or how far it is from having one.
    var paceWords: String {
        if let pace, pace.isDefensible {
            return pace.direction == .slower ? String(localized: "slower than real time") : pace.direction == .faster ? String(localized: "faster than real time") : String(localized: "in step with real time")
        } else if paceWeeks >= AgingPace.minPoints {
            // Enough weeks, but they still disagree too much to put a number on.
            return "still settling"
        } else {
            return String(localized: "\(paceWeeks) of \(AgingPace.minPoints) weeks")
        }
    }

    private var statusChip: some View {
        HStack(spacing: 6) {
            Circle().fill(NoopHTMLColor.ink).frame(width: 6, height: 6)
            Text(paceWords.noopLocalized)
                .noopCardFont(.sans(11.5, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    /// The value sits over its own place on the ruler, clear of the two end labels.
    private var valueReadout: some View {
        GeometryReader { geo in
            let value = paceIsShown ? pace?.pace : nil
            let at = CGFloat(((min(max(value ?? 1, -1), 3)) + 1) / 4)
            Text(value.map { $0.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" } ?? "\u{2014}")
                .noopCardFont(.outfit(20, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize()
                .position(x: min(max(geo.size.width * at, 80), geo.size.width - 80), y: geo.size.height / 2)
        }
    }
}

/// The "fast" end of the scale drawn as a small lumpy blob, the orb's own restless state.
private struct NoopAuraFastGlyph: View {
    var body: some View {
        let shape = NoopAmoebaShape(offsets: NoopAuraVector([6, -5, 7, -3, 5, -7, 4]), inset: 2.5, unit: 0.2)
        shape.fill(Color.white.opacity(0.28)).overlay(shape.stroke(Color.white.opacity(0.45), lineWidth: 1))
    }
}

/// −1× to 3×: a tick every 1/12×, every whole number brighter; a lit marker at the value.
struct NoopAuraPaceRuler: View {
    let pace: Double?
    var glowing = false
    private let ticks = 49

    var body: some View {
        VStack(spacing: 8) {
            if glowing {
                NoopGlowRuler(value: pace.map { (min(max($0, -1), 3) + 1) / 4 }, from: 0.5, color: .white, whole: 12, ticks: ticks, drawsIn: false)
            } else {
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        ForEach(0..<ticks, id: \.self) { i in
                            Rectangle()
                                .fill(Color.white.opacity(i % 12 == 0 ? 0.38 : 0.17))
                                .frame(width: 2, height: 23)
                                .offset(x: w * CGFloat(i) / CGFloat(ticks - 1) - 1)
                        }
                        if let pace {
                            let at = CGFloat((min(max(pace, -1), 3) + 1) / 4)
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(Color.white)
                                .frame(width: 2, height: 31)
                                .offset(x: w * at - 1)
                        }
                    }
                    .frame(height: 31)
                }
                .frame(height: 31)
            }

            HStack {
                Text("\u{2212}1.0\u{00D7}")
                Spacer()
                Text("1.0\u{00D7}")
                Spacer()
                Text("3.0\u{00D7}")
            }
            .noopCardFont(.sans(11.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.noopCardFaint)
            .padding(.horizontal, -6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pace.map { String(localized: "Pace of aging \($0.formatted(.number.precision(.fractionLength(1)))) times real time") } ?? String(localized: "Pace of aging not available yet"))
    }
}

