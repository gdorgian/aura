import SwiftUI

// MARK: - The kit's header that is a sentence
//
// Today and the pages in it open with what the readings say, on a panel that comes down from the page's top edge, and
// what the scores were drawn as is poured from sand under it. The three places of Today's circles are the two bars on
// the panel and the tall one below it, so they show what the wearer chose for them.

// MARK: The panel

private struct NoopKitTopKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The recipe's top panel on a page: from above the page's content to the end of the header that asked for it. A page
/// whose header the wearer chose, or that lies split at the fold, has none.
private struct NoopKitTop: ViewModifier {
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopWindow) private var window
    /// Past the top of the content, for the status bar; then plain, for a pull.
    private static let above: CGFloat = 140, pull: CGFloat = 900

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(NoopKitTopKey.self) { end in
            if let top = recipe?.page.top, let end, !window.splits {
                GeometryReader { proxy in
                    let height = proxy[end].maxY + Self.above
                    VStack(spacing: 0) {
                        Color(hex: top.fill).frame(height: Self.pull)
                        NoopKitTopPanel(top: top).frame(height: max(0, height))
                    }
                    .noopPageWideBackdrop()
                    .offset(y: -Self.above - Self.pull)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// Its colour and light, drawn once.
struct NoopKitTopPanel: View {
    let top: NoopThemeRecipe.Top
    var corner: CGFloat = 44

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner, style: .continuous)
        func light(_ alpha: Double, _ at: CGFloat) -> Gradient.Stop { .init(color: Color(hex: top.light, alpha: alpha), location: at) }
        // The light's five steps, measured as a share of its brightest over the panel's colour.
        return shape.fill(Color(hex: top.fill))
            .overlay {
                shape.fill(EllipticalGradient(stops: [light(1, 0), light(0.82, 0.22), light(0.38, 0.48), light(0.1, 0.74), light(0, 1)],
                                              center: UnitPoint(x: 0.9, y: 0.93), startRadiusFraction: 0, endRadiusFraction: 0.86))
            }
            .overlay {
                shape.stroke(.white.opacity(0.13), lineWidth: 1)
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: UnitPoint(x: 0.5, y: 0.7), endPoint: .bottom))
            }
    }
}

extension View {
    /// On a page's content: draws the recipe's top panel behind its title row and header.
    func noopKitTop() -> some View { modifier(NoopKitTop()) }
    /// The end of what lies on that panel.
    func noopKitTopEnd(_ on: Bool = true) -> some View { anchorPreference(key: NoopKitTopKey.self, value: .bounds) { on ? $0 : nil } }
    /// The recipe's colours on a page about food.
    func noopKitFood() -> some View { transformEnvironment(\.noopRecipe) { $0 = $0?.forFood } }
}

// MARK: Today

struct NoopKitSentenceHeader: View {
    let recipe: NoopThemeRecipe
    let values: NoopRingValues
    let day: NoopDaySentence
    var vitalsLine: String? = nil
    let open: (NoopCircle) -> Void
    var openVitals: (() -> Void)? = nil
    @Environment(\.noopSkyBehind) private var sky

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSayText(say: day.say)
                HStack(alignment: .bottom, spacing: NoopSpace.s) {
                    bar(.recovery)
                    bar(.sleep)
                }
            }
            .padding(.bottom, NoopSpace.l)
            .noopKitTopEnd(!sky)
            line.padding(.top, NoopSpace.xs).frame(maxWidth: .infinity)
            strain.padding(.top, NoopSpace.xs)
        }
        .noopKit(recipe, .neutral)
        .animation(NoopMotion.fade, value: day)
    }

    /// The scores have their colour, food and stress their own; energy says nothing about you.
    private func ramp(_ circle: NoopCircle) -> NoopSandRamp {
        switch circle {
        case .recovery: recipe.ramp(values.recovery.map { recipe.score(.recovery, $0) } ?? recipe.quiet)
        case .sleep: recipe.ramp(recipe.score(.sleep, 0))
        case .strain: recipe.ramp(recipe.score(.strain, 0))
        case .food, .stress, .energy: recipe.ramp(values.tint(circle) ?? recipe.quiet)
        }
    }

    private func figure(_ circle: NoopCircle) -> String? { values.text(circle).map { circle == .recovery ? $0 + "%" : $0 } }
    private func fill(_ circle: NoopCircle) -> Double? { values.text(circle) == nil ? nil : values.fill(circle) }

    /// The sentence names sleep and recovery; any other reading on the panel says what it is.
    private func bar(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place]
        return Button { open(circle) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if circle != .recovery, circle != .sleep {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: circle.title.noopLocalized)
                        Spacer(minLength: NoopSpace.xxs)
                        Text(verbatim: figure(circle) ?? "—").monospacedDigit()
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                }
                NoopSandBar(fill: fill(circle), ramp: ramp(circle), height: 14, lit: !sky, seed: place == .sleep ? 3 : 5)
            }
            .frame(minHeight: 28, alignment: .bottom)
            .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .modifier(NoopKitCircle(circle: circle, values: values))
        .noopCircleMenu(place)
    }

    /// The vitals in a word, or how far the first recovery is.
    @ViewBuilder private var line: some View {
        if let vitalsLine, let openVitals {
            Button(action: openVitals) {
                HStack(spacing: 6) {
                    Text("Vitals: \(vitalsLine)")
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(sky ? NoopHTMLColor.ink : recipe.quiet)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        } else if values.recovery == nil, case .calibrating? = values.recoveryGap, let gap = values.recoveryGap {
            NoopRecoveryGapLine(gap: gap).frame(minHeight: 44)
        } else if let drift = values.recoveryDrift {
            NoopRecoveryGapLine(text: drift).frame(minHeight: 44)
        }
    }

    /// The tall bar: strain and its target, or what the wearer put in its place.
    private var strain: some View {
        let circle = values.circles[.strain], target = circle == .strain ? values.strainTarget : nil
        return Button { open(circle) } label: {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: circle.name).font(recipe.sectionTitle).foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: NoopSpace.xs)
                    if let word = values.word(circle) {
                        Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(values.tint(circle) ?? recipe.quiet)
                    }
                    NoopOutlineFigure(text: figure(circle) ?? "—", size: 20, unitColor: recipe.quiet).foregroundStyle(NoopHTMLColor.ink)
                }
                NoopSandBar(fill: fill(circle), ramp: ramp(circle), height: 17, zone: target, mark: target.map { ($0.lowerBound + $0.upperBound) / 2 })
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .modifier(NoopKitCircle(circle: circle, values: values))
        .noopCircleMenu(.strain)
    }
}

/// How VoiceOver reads a bar in the place of a circle.
private struct NoopKitCircle: ViewModifier {
    let circle: NoopCircle
    let values: NoopRingValues

    func body(content: Content) -> some View {
        content.accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: circle.name))
            .accessibilityValue(Text(verbatim: NoopOutlineHeader.spoken(circle, values.text(circle), circle == .recovery ? "%" : "",
                                                                        target: circle == .strain ? values.strainTarget : nil)))
    }
}

// MARK: A score's page

/// Sleep, Recovery and Strain: the sentence on the panel, then the score on its scale of sand.
struct NoopKitSentenceHero<Notes: View>: View {
    let recipe: NoopThemeRecipe
    let score: NoopHeroScore
    let say: NoopSay
    var before: Double? = nil
    var runs: [NoopRestRecord.StageRun] = []
    /// What stands under the scale: the times, the target, the day before.
    @ViewBuilder var notes: Notes

    private var fill: Double? { score.text == nil ? nil : score.fill }
    private var color: Color { recipe.score(score.kind, score.fill * 100) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSayText(say: say)
                if score.kind == .sleep { NoopSandBar(fill: fill, ramp: recipe.ramp(color), height: 14, lit: true) }
            }
            .padding(.bottom, NoopSpace.l)
            .noopKitTopEnd()
            VStack(spacing: NoopSpace.s) {
                switch score.kind {
                case .recovery: band
                case .strain: bar
                case .sleep: if runs.count > 1 { NoopKitStages(recipe: recipe, runs: runs, large: true).padding(.top, NoopSpace.l) }
                }
                notes
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Low, medium and high on the curved band: the one the score is in is lit.
    private var band: some View {
        let at = score.fill * 100, lit = fill == nil ? -1 : at >= 67 ? 2 : at >= 34 ? 1 : 0
        let parts = [(340, recipe.scores.low), (670, recipe.scores.medium), (1000, recipe.scores.high)].enumerated()
            .map { NoopSandPart(to: $1.0, color: $1.1, amount: $0 == lit ? 100 : 42) }
        return NoopKitCurve(parts: parts, mark: fill == nil ? nil : before, place: fill, color: color,
                            labels: [(0, "0"), (0.34, "34"), (0.67, "67"), (1, "100")])
    }

    /// Today's bar grown to the page's whole width.
    private var bar: some View {
        VStack(spacing: NoopSpace.xs) {
            NoopSandWide(height: 128, bleeds: true) { width in
                let wide = CGFloat(width)
                NoopSandBar(fill: fill, ramp: recipe.ramp(color), height: 96, zone: score.target, mark: score.target.map { ($0.lowerBound + $0.upperBound) / 2 }, corner: 0, seed: 15)
                    .padding(.top, 25)
                    .overlay(alignment: .topLeading) {
                        if let fill { NoopSandPointer(color: color).offset(x: wide * CGFloat(fill) - 24, y: -6) }
                    }
            }
            let scale: [Double] = noopEffortScale == .whoop ? [0, 7, 14, 21] : [0, 25, 50, 75, 100]
            NoopKitScale(marks: scale.map { ($0 / (scale.last ?? 1), "\(Int($0))") })
        }
    }
}

// MARK: The curved band

/// The band across the page, with a white line at what you compare with and the lit pointer at you.
struct NoopKitCurve: View {
    let parts: [NoopSandPart]
    /// Both 0…1 of the band.
    var mark: Double? = nil
    var place: Double? = nil
    var color: Color = .white
    var labels: [(at: Double, text: String)] = []
    var seed = 14

    /// Where a share of the scale stands on a band this wide: the band runs on a little past both ends.
    static func x(_ part: Double, _ width: CGFloat) -> CGFloat { 18 + (width - 36) * CGFloat(min(1, max(0, part))) }

    var body: some View {
        NoopSandWide(height: NoopSandBand.height, bleeds: true) { width in
            let wide = CGFloat(width)
            ZStack(alignment: .topLeading) {
                NoopSandImage(picture: .band(width: width, parts: parts, seed: seed))
                if let mark {
                    let x = Self.x(mark, wide)
                    Rectangle().fill(.white).frame(width: 2, height: 66).position(x: x, y: NoopSandBand.middle(x, wide))
                }
                if let place {
                    let x = Self.x(place, wide)
                    NoopSandPointer(color: color).position(x: x, y: NoopSandBand.middle(x, wide) - NoopSandBand.thick / 2 - 8)
                }
                ForEach(labels, id: \.text) { label in
                    let x = Self.x(label.at, wide)
                    Text(verbatim: label.text).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft).fixedSize()
                        .position(x: min(wide - 22, max(22, x)), y: NoopSandBand.middle(x, wide) + 55)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Body age as a large figure over the band: your own age is the white line in its middle, ten years either way.
struct NoopKitAgeBand: View {
    let recipe: NoopThemeRecipe
    let hero: NoopTrendsHero
    let place: Double?

    var body: some View {
        let known = place != nil, older = (place ?? 0) > 0.5
        let color = Color(hex: older ? recipe.scores.medium : recipe.sand?.fresh.from ?? recipe.scores.high)
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—").font(recipe.font(50)).monospacedDigit()
                Text("years").font(.system(size: 22, weight: .medium, design: .rounded))
            }
            .foregroundStyle(known ? NoopHTMLColor.ink : recipe.quiet)
            NoopKitCurve(parts: [NoopSandPart(to: 1000, color: 0xE6E6E6)], mark: known ? 0.5 : nil, place: place, color: color, seed: 11)
                .padding(.top, -NoopSpace.s)
            HStack(spacing: 10) {
                Text(verbatim: hero.deltaLine.noopLocalized).foregroundStyle(known ? color : NoopHTMLColor.inkSoft)
                if known, let change = hero.weekChange, abs(change) >= 0.05 {
                    HStack(spacing: 4) {
                        Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 12, weight: .bold))
                        Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                    }
                    .foregroundStyle(NoopHTMLColor.ink)
                }
            }
            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).lineLimit(2).minimumScaleFactor(0.7)
            .padding(.top, -28)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.spoken)
    }
}

/// The pace of aging on sand that thickens with speed; real time is the white line in its middle.
struct NoopKitPace: View {
    /// 0…1 of the ruler; nil without a pace.
    let value: Double?
    let color: Color

    var body: some View {
        NoopSandWide(height: 40) { width in
            let wide = CGFloat(width)
            NoopSandImage(picture: .ruler(width: width, color: 0xC8C8CC))
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(.white).frame(width: 2, height: 20).position(x: wide / 2, y: 28)
                    if let value { NoopSandPointer(color: color).position(x: wide * CGFloat(min(1, max(0, value))), y: 12) }
                }
        }
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}
