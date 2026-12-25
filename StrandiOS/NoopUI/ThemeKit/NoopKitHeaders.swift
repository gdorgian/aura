import SwiftUI

// MARK: - The kit's headers
//
// Today's three rings and the one big ring of Sleep, Recovery and Strain, as the recipe draws them: on the open page
// or on cards. Recovery always has its word beside it. They draw in once and stand still.

/// The day before the one shown, as fractions of each ring; nil where it was not measured.
struct NoopKitBefore: Equatable {
    var sleep: Double? = nil
    var recovery: Double? = nil
    var strain: Double? = nil
    /// The page shows today, so the day before is yesterday.
    var isYesterday = true

    static func name(yesterday: Bool) -> String { yesterday ? String(localized: "Yesterday") : String(localized: "The day before") }
}

extension NoopHeroScore.Kind {
    fileprivate var topic: NoopGlowTopic {
        switch self {
        case .recovery: .energy
        case .strain: .move
        case .sleep: .night
        }
    }
    /// What the score is out of, on the wearer's scale.
    var outOf: String {
        self == .strain && noopEffortScale == .whoop ? String(localized: "of 21") : String(localized: "of 100")
    }
}

/// The white tick a ring has at the day before, and what it is.
private struct NoopKitLegend: View {
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Capsule().fill(.white).frame(width: 2, height: 10).accessibilityHidden(true)
            Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit()
        }
    }
}

/// Today's header.
struct NoopKitHeader: View {
    let recipe: NoopThemeRecipe
    let values: NoopRingValues
    var before = NoopKitBefore()
    var open: (NoopCircle) -> Void = { _ in }
    /// For a header that is a sentence: what it says, and the vitals in a word.
    var day: NoopDaySentence? = nil
    var vitalsLine: String? = nil
    var openVitals: (() -> Void)? = nil
    /// The night's heart rate variability as the app words it ("66 ms"), for a header that has room for it.
    var hrv: String? = nil
    @Environment(\.noopSkyBehind) private var skyBehind

    private var cards: Bool { recipe.header == .cards }

    var body: some View {
        if recipe.ring.glass {
            NoopKitGlassHeader(recipe: recipe, values: values, before: before, hrv: hrv, open: open)
        } else if recipe.header == .sentence, let day {
            NoopKitSentenceHeader(recipe: recipe, values: values, day: day, vitalsLine: vitalsLine, open: open, openVitals: openVitals)
        } else if recipe.header == .panel {
            NoopKitRingPanel(recipe: recipe, values: values, hrv: hrv, open: open)
        } else {
            rings
        }
    }

    private var rings: some View {
        VStack(spacing: NoopSpace.s) {
            HStack(alignment: .top, spacing: cards ? NoopSpace.xs : NoopSpace.s) {
                place(.sleep)
                place(.recovery)
                place(.strain)
            }
            // The cards are as high as the tallest, whatever height the page offers.
            .fixedSize(horizontal: false, vertical: true)
            if ticked {
                NoopKitLegend(text: NoopKitBefore.name(yesterday: before.isYesterday)).foregroundStyle(label)
            }
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
        .padding(.vertical, 4)
        .noopKit(recipe, .neutral)
    }

    /// Grey is lost on a bright sky.
    private var label: Color { skyBehind ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft }

    /// Whether a circle on the page has the day before to mark: energy, food and stress have none.
    private var ticked: Bool {
        let shown = values.circles
        return before.sleep != nil && shown.place(of: .sleep) != nil || before.recovery != nil && shown.place(of: .recovery) != nil
            || before.strain != nil && shown.place(of: .strain) != nil
    }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place]
        Group {
            switch circle {
            case .sleep:
                let score = values.sleep.map { min(1, $0) * 100 }
                column(circle, .night, score.map { "\(Int($0.rounded()))" }, color: score.map { recipe.score(.sleep, $0) }, before: before.sleep)
            case .recovery:
                column(circle, .energy, values.text(circle), color: values.recovery.map { recipe.score(.recovery, $0) },
                       word: values.recovery.map(NoopThemeRecipe.band), before: before.recovery)
            case .strain:
                column(circle, .move, values.strain.map(noopStrainShort), color: values.strain.map { recipe.score(.strain, $0) },
                       outOf: NoopHeroScore.Kind.strain.outOf, before: before.strain, target: values.strainTarget)
            case .energy, .food, .stress:
                column(circle, circle == .energy ? .energy : circle == .food ? .move : .breath, values.text(circle), color: values.tint(circle),
                       word: values.word(circle))
            }
        }
        .noopCircleMenu(place)
    }

    private func column(_ circle: NoopCircle, _ topic: NoopGlowTopic, _ text: String?, color: Color?, word: String? = nil,
                        outOf: String = String(localized: "of 100"), before: Double? = nil, target: ClosedRange<Double>? = nil) -> some View {
        let aim = target.map { "\(noopStrainShort($0.lowerBound * 100)) – \(noopStrainShort($0.upperBound * 100))" }
        return Button { open(circle) } label: {
            VStack(spacing: NoopSpace.xs) {
                if cards {
                    HStack {
                        Image(systemName: circle.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color ?? unread(circle, topic)).accessibilityHidden(true)
                        Spacer(minLength: 0)
                        NoopFixedChevron(direction: .right, color: label).scaleEffect(0.8)
                    }
                    .padding(.horizontal, NoopSpace.xxs)
                    .frame(height: 16)
                }
                ZStack {
                    if skyBehind, !cards { Circle().fill(Color(hex: recipe.page.foot).opacity(0.62)) }
                    NoopKitRing(recipe: recipe, fill: values.fill(circle), color: color, target: target, before: text == nil ? nil : before, seed: NoopThreadSeed.of(circle))
                    if recipe.ring.inside {
                        inside(circle, text, color, fact: circle == .sleep ? values.sleepMinutes.map(NoopRestRecord.duration) : word ?? outOf)
                    } else {
                        VStack(spacing: 0) {
                            let ink = (cards || recipe.ring.white) && color != nil ? NoopHTMLColor.ink : color ?? recipe.quiet
                            NoopOutlineFigure(text: text.map { circle == .recovery ? $0 + "%" : $0 } ?? "—", size: 30, unitColor: ink).foregroundStyle(ink)
                            Text(verbatim: word ?? (text == nil ? " " : outOf)).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                                .textCase(cards ? nil : .uppercase)
                                .foregroundStyle(word != nil && !cards ? ink : NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .padding(.horizontal, NoopSpace.m)
                    }
                }
                .frame(maxWidth: 124)
                if !recipe.ring.inside {
                    HStack(spacing: 3) {
                        // One line in every language: a second one would break a long name in the middle.
                        ViewThatFits(in: .horizontal) {
                            Text(verbatim: NoopRingLabel.text(circle.title).noopCaps).noopCapsTracking(1.2)
                            Text(verbatim: NoopRingLabel.text(circle.title)).minimumScaleFactor(0.65)
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).lineLimit(1)
                        if !cards { NoopFixedChevron(direction: .right, color: label).scaleEffect(0.8) }
                    }
                }
                if let aim, recipe.ring.label {
                    NoopKitTargetLabel(recipe: recipe, aim: aim).padding(.top, -NoopSpace.xs)
                } else if let aim {
                    Text("Target \(aim)").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(label)
            .padding(.vertical, cards ? NoopSpace.s : 0).padding(.horizontal, cards ? NoopSpace.xs : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background { if cards { NoopKitSurface(recipe: recipe) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: [NoopOutlineHeader.spoken(circle, text, circle == .recovery ? "%" : "", target: target), word]
            .compactMap { $0 }.joined(separator: ", ")))
    }

    /// A circle's icon without a score: recovery's colour says how good it is, so it has none yet.
    private func unread(_ circle: NoopCircle, _ topic: NoopGlowTopic) -> Color { circle == .recovery ? recipe.quiet : recipe.tone(topic) }

    /// The figure, the score's name and one fact, in the ring.
    private func inside(_ circle: NoopCircle, _ text: String?, _ color: Color?, fact: String?) -> some View {
        VStack(spacing: 1) {
            NoopOutlineFigure(text: text.map { circle == .recovery ? $0 + "%" : $0 } ?? "—", size: 30, unitColor: color ?? recipe.quiet)
                .foregroundStyle(color ?? recipe.quiet)
            ViewThatFits(in: .horizontal) {
                Text(verbatim: NoopRingLabel.text(circle.title).noopCaps).noopCapsTracking(0.8)
                Text(verbatim: NoopRingLabel.text(circle.title)).minimumScaleFactor(0.75)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(color ?? NoopHTMLColor.inkSoft)
            Text(verbatim: text == nil ? " " : fact ?? " ").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft).minimumScaleFactor(0.75)
        }
        .lineLimit(1)
        .padding(.horizontal, NoopSpace.m)
    }
}

/// The theme's glass behind a header the wearer kept from another theme, so its small words hold over the landscape.
/// A header that brings a ground of its own stays as it is.
struct NoopKitHeaderGround: ViewModifier {
    /// The theme on, while its landscape shows.
    let recipe: NoopThemeRecipe?
    let section: String
    /// The room a section of rings leaves under itself.
    let gap: CGFloat

    static func needed(_ section: String, in recipe: NoopThemeRecipe) -> Bool {
        if section == recipe.headerID || section == "rings-outline" || section == "heart-big" { return false }
        guard let own = NoopThemeRecipe.header(section) else { return true }
        return !own.ring.glass && own.header != .cards && own.header != .panel
    }

    func body(content: Content) -> some View {
        if let recipe, Self.needed(section, in: recipe) {
            let under = section.hasPrefix("rings") ? gap : 0
            let sheet = content.padding(.bottom, -under).padding(.horizontal, NoopSpace.s).padding(.vertical, NoopSpace.m)
            Group {
                if recipe.page.scene == .mountains { sheet.modifier(NoopKitFrost(recipe: recipe, corner: 32)) } else { sheet.background { NoopLakeGlass() } }
            }
            .padding(.bottom, under)
        } else {
            content
        }
    }
}

/// Today's three rings on one sheet of dark glass (`Header.panel`): the score in the ring, its name and one fact under it.
private struct NoopKitRingPanel: View {
    let recipe: NoopThemeRecipe
    let values: NoopRingValues
    let hrv: String?
    let open: (NoopCircle) -> Void

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            HStack(alignment: .top, spacing: 0) {
                ForEach([NoopRingMetric.sleep, .recovery, .strain], id: \.self) { place in
                    column(values.circles[place]).noopCircleMenu(place)
                }
            }
            Group {
                if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
                else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
            }
            .padding(.horizontal, NoopSpace.m)
        }
        .padding(.horizontal, NoopSpace.xxs).padding(.top, 31).padding(.bottom, 18)
        .background(NoopLakeGlass())
        .noopKit(recipe, .neutral)
    }

    private func column(_ circle: NoopCircle) -> some View {
        let text = values.short(circle), fact = values.fact(circle, hrv: hrv), word = circle == .recovery ? values.recovery.map(NoopThemeRecipe.band) : nil
        return Button { open(circle) } label: {
            VStack(spacing: 0) {
                NoopKitRing(recipe: recipe, fill: values.fill(circle), color: recipe.color(circle, values), seed: NoopThreadSeed.of(circle))
                    .overlay {
                        Text(verbatim: text ?? "—").font(.system(size: 38, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(text == nil ? recipe.quiet : NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.6)
                            // Holds on the sparks.
                            .shadow(color: .black.opacity(0.55), radius: 4)
                            .padding(.horizontal, NoopSpace.m)
                    }
                    .frame(maxWidth: 108)
                HStack(spacing: 5) {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: NoopRingLabel.text(circle.title).noopCaps).noopCapsTracking(1.75)
                        Text(verbatim: NoopRingLabel.text(circle.title)).minimumScaleFactor(0.65)
                    }
                    .font(NoopHTMLFont.sans(12.5, weight: .medium)).lineLimit(1)
                    NoopFixedChevron(direction: .right, color: Color(hex: 0xB4B4BC)).scaleEffect(0.8)
                }
                .foregroundStyle(Color(hex: 0xD0D0D6)).padding(.top, 21)
                Text(verbatim: fact ?? " ").font(NoopHTMLFont.sans(NoopType.caption, weight: .regular)).monospacedDigit()
                    .foregroundStyle(Color(hex: 0xC2C2CA)).lineLimit(1).minimumScaleFactor(0.65).padding(.top, 7)
            }
            .padding(.horizontal, NoopSpace.xs)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: [NoopOutlineHeader.spoken(circle, text, circle == .recovery ? "%" : "", target: circle == .strain ? values.strainTarget : nil),
                                            word, circle == .strain || text == nil ? nil : fact].compactMap { $0 }.joined(separator: ", ")))
    }
}

extension NoopRingValues {
    /// The line under a circle's name where the ring holds only the figure.
    func fact(_ circle: NoopCircle, hrv: String?) -> String? {
        switch circle {
        case .sleep: sleepMinutes.map(NoopRestRecord.duration)
        case .recovery: hrv.map { "\("HRV".noopLocalized) \($0)" }
        case .strain: strainTarget.map { String(localized: "Target \("\(noopStrainShort($0.lowerBound * 100))–\(noopStrainShort($0.upperBound * 100))")") }
            ?? NoopHeroScore.Kind.strain.outOf
        case .energy, .food, .stress: word(circle)
        }
    }

    /// A circle's figure where the ring holds one number: the sleep score, not the hours, and strain in short.
    func short(_ circle: NoopCircle) -> String? {
        switch circle {
        case .sleep: sleep.map { "\(Int((min(1, $0) * 100).rounded()))" }
        case .strain: strain.map(noopStrainShort)
        case .recovery, .energy, .food, .stress: text(circle)
        }
    }
}

extension NoopThemeRecipe {
    /// A circle in the theme's score colours; energy, food and stress keep their own. Nil when not measured.
    func color(_ circle: NoopCircle, _ values: NoopRingValues) -> Color? {
        switch circle {
        case .sleep: values.sleep.map { score(.sleep, min(1, $0) * 100) }
        case .recovery: values.recovery.map { score(.recovery, $0) }
        case .strain: values.strain.map { score(.strain, $0) }
        case .energy, .food, .stress: values.tint(circle)
        }
    }
}

/// A score page's header.
struct NoopKitHero: View {
    let recipe: NoopThemeRecipe
    let score: NoopHeroScore
    /// The score of the day before: 0…1, and as the wearer reads it.
    var before: (fill: Double, text: String)? = nil
    var isYesterday = true
    var details: [NoopOutlineHero.Detail] = []
    /// What a header that is a sentence says, and the night under it.
    var say: NoopSay? = nil
    var runs: [NoopRestRecord.StageRun] = []

    private var words: NoopOutlineHero { NoopOutlineHero(score: score, details: details) }
    private var color: Color? { score.text == nil ? nil : recipe.score(score.kind, score.fill * 100) }
    private var band: String? { score.kind == .recovery && score.text != nil ? NoopThemeRecipe.band(score.fill * 100) : nil }
    private var beforeText: String? {
        before.map { isYesterday ? String(localized: "Yesterday, \($0.text)") : String(localized: "The day before, \($0.text)") }
    }

    var body: some View {
        Group {
            if recipe.header == .sentence, let say {
                NoopKitSentenceHero(recipe: recipe, score: score, say: say, before: before?.fill, runs: runs) {
                    if score.kind != .sleep, score.targetText != nil || before != nil { notes }
                    times
                }
            } else if recipe.ring.glass {
                glass
            } else if recipe.header == .cards {
                card
            } else {
                open
            }
        }
        .noopKit(recipe, score.kind.topic)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: words.title.noopLocalized))
        .accessibilityValue(Text(verbatim: [say?.plain ?? words.spoken, band, beforeText].compactMap { $0 }.joined(separator: ", ")))
    }

    private var glass: some View {
        NoopKitGlassHero(recipe: recipe, score: score, title: words.title, color: color, band: band, details: details)
    }

    private var threads: Bool { recipe.ring.style == .threads }

    private var ring: NoopKitRing {
        NoopKitRing(recipe: recipe, fill: score.fill, color: color, target: score.target, before: score.text == nil ? nil : before?.fill,
                    large: true, seed: NoopThreadSeed.of(score.kind))
    }

    private var open: some View {
        // A lit ring's light falls past the frame.
        let across = CGFloat(recipe.ring.page), side = across + (recipe.ring.glow > 0 ? 0 : 2 * recipe.ringRoom(recipe.dialWidth(across), large: true))
        return VStack(spacing: NoopSpace.m) {
            ZStack {
                ring
                if recipe.ring.inside {
                    inside
                } else {
                    VStack(spacing: 0) {
                        figure(threads ? 54 : 76)
                        if !threads { Text(verbatim: recipe.ring.white ? band ?? score.kind.outOf : score.kind.outOf).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft) }
                    }
                    .frame(maxWidth: 0.72 * across)
                }
            }
            .frame(width: side, height: side)
            // The light of the threads falls this far past the ring.
            .padding(.vertical, threads ? 0.26 * across : 0)
            if threads { Text(verbatim: band ?? score.kind.outOf).font(NoopHTMLFont.sans(NoopType.title3, weight: .medium)).foregroundStyle(band == nil ? NoopHTMLColor.inkSoft : color ?? NoopHTMLColor.ink) }
            if recipe.ring.label, let aim = score.targetText { NoopKitTargetLabel(recipe: recipe, aim: aim, large: true).padding(.top, -NoopSpace.s) }
            if !recipe.ring.inside, !recipe.ring.white, let band { Text(verbatim: band).font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold)).foregroundStyle(color ?? NoopHTMLColor.ink) }
            notes
            if !recipe.ring.inside, recipe.ring.scale { scale }
            times
        }
        .frame(maxWidth: .infinity)
        .padding(.top, recipe.ring.glow > 0 ? NoopSpace.xs : 0)
    }

    /// The figure, the score's name and what it says, in the ring.
    private var inside: some View {
        VStack(spacing: 2) {
            figure(66)
            Text(verbatim: words.title.noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).noopCapsTracking(1.1)
                .foregroundStyle(color ?? NoopHTMLColor.inkSoft)
            Text(verbatim: score.text == nil ? " " : band ?? score.kind.outOf).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                .foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: 0.7 * CGFloat(recipe.ring.page))
    }

    /// The end of strain's scale, as the wearer reads it.
    private static var top: String { noopEffortScale == .whoop ? "21" : "100" }

    /// Where the reading stands: recovery between low, medium and high, strain beside its target.
    @ViewBuilder private var scale: some View {
        if score.text != nil {
            if score.kind == .recovery {
                VStack(spacing: NoopSpace.xxs) {
                    NoopKitBandBar(recipe: recipe, fill: score.fill)
                    NoopKitScale(marks: [(0, "0"), (0.34, "34"), (0.67, "67"), (1, "100")])
                }
            } else if let target = score.target, let color {
                let bar = NoopKitBar(recipe: recipe, fill: score.fill, color: color, range: target)
                if recipe.bars.inline {
                    HStack(spacing: NoopSpace.xs) {
                        Text(verbatim: "0")
                        bar
                        Text(verbatim: Self.top)
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
                } else {
                    VStack(spacing: NoopSpace.xxs) {
                        bar
                        NoopKitScale(marks: [(0, "0"), (target.lowerBound, noopStrainShort(target.lowerBound * 100)),
                                             (target.upperBound, noopStrainShort(target.upperBound * 100)), (1, Self.top)])
                    }
                }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(spacing: NoopSpace.m) {
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    NoopKitTitle(recipe: recipe, text: words.title.noopLocalized, topic: score.kind.topic, tint: color ?? (score.kind == .recovery ? recipe.quiet : nil))
                    figure(64)
                    Text(verbatim: band ?? score.kind.outOf).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(band == nil ? NoopHTMLColor.inkSoft : color ?? NoopHTMLColor.inkSoft)
                }
                Spacer(minLength: 0)
                ring.frame(width: 128, height: 128)
            }
            if score.targetText != nil || before != nil { notes }
            times
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            NoopKitSurface(recipe: recipe).overlay {
                // The score's colour, coming in from the right.
                if let color, recipe.card.wash > 0 {
                    RoundedRectangle(cornerRadius: recipe.card.corner, style: .continuous)
                        .fill(LinearGradient(colors: [color.opacity(0), color.opacity(recipe.card.wash)], startPoint: .leading, endPoint: .bottomTrailing))
                }
            }
        }
    }

    private func figure(_ size: CGFloat) -> some View {
        NoopOutlineFigure(text: score.text.map { recipe.ring.inside && score.kind == .recovery ? $0 + "%" : $0 } ?? "—", size: size, unitColor: recipe.ring.inside ? color ?? recipe.quiet : NoopHTMLColor.inkSoft)
            .foregroundStyle(score.text == nil ? recipe.quiet : (score.kind == .recovery || recipe.ring.inside) && recipe.header == .open && !recipe.ring.white ? color ?? NoopHTMLColor.ink : NoopHTMLColor.ink)
    }

    /// Strain's target and the day before.
    private var notes: some View {
        HStack(spacing: NoopSpace.m) {
            if let aim = score.targetText, !recipe.ring.label {
                HStack(spacing: 6) {
                    if !threads { Capsule().fill(recipe.ring.outer ? (color ?? recipe.quiet).opacity(0.65) : Color(hex: recipe.ring.range)).frame(width: 14, height: recipe.ring.outer ? 2.5 : 8)
                        .accessibilityHidden(true) }
                    Text("Target \(aim)").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit()
                }
            }
            // A ring of threads has no tick to explain.
            if let beforeText {
                if threads { Text(verbatim: beforeText).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit() } else { NoopKitLegend(text: beforeText) }
            }
        }
        .foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.7)
    }

    @ViewBuilder private var times: some View {
        if !details.isEmpty {
            HStack(alignment: .top, spacing: NoopSpace.xs) {
                ForEach(details, id: \.title) { detail in
                    VStack(spacing: 2) {
                        NoopOutlineFigure(text: detail.figure ?? "—", size: 20)
                            .foregroundStyle(detail.figure == nil ? recipe.quiet : NoopHTMLColor.ink)
                        Text(verbatim: detail.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                    }
                    .padding(.vertical, NoopSpace.xs).padding(.horizontal, 6)
                    .frame(maxWidth: .infinity)
                    .background(recipe.card.open ? .clear : Color(hex: recipe.card.raised), in: RoundedRectangle(cornerRadius: min(18, recipe.card.corner), style: .continuous))
                }
            }
        }
    }
}

// MARK: The picker

/// Today in small, in a recipe's own colours: a new theme needs no picture of its own.
struct NoopKitMiniature: View {
    let recipe: NoopThemeRecipe

    var body: some View { if recipe.header == .sentence { sentence } else { rings } }

    /// Lines of words on the panel, its two bars, the tall one and a card without a ground.
    private var sentence: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([1, 0.92, 0.5], id: \.self) { part in
                Capsule().fill(Color(hex: 0xC8C8CC)).frame(height: 3).scaleEffect(x: part, anchor: .leading)
            }
            HStack(spacing: 4) { sand(0.72, .recovery, 5); sand(0.86, .sleep, 5) }.padding(.top, 4)
            sand(0.45, .strain, 8).padding(.top, 14)
            HStack(spacing: 6) {
                ForEach([NoopGlowTopic.night, .move, .heart], id: \.self) { topic in
                    VStack(alignment: .leading, spacing: 3) {
                        Capsule().fill(recipe.quiet).frame(width: 16, height: 2)
                        Capsule().fill(recipe.figure(topic)).frame(width: 11, height: 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 8)
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 122, alignment: .topLeading)
        .background(alignment: .top) {
            Color(hex: recipe.page.today)
            if let top = recipe.page.top { NoopKitTopPanel(top: top, corner: 14).frame(height: 48) }
        }
        .accessibilityHidden(true)
    }

    private func sand(_ fill: Double, _ kind: NoopHeroScore.Kind, _ height: CGFloat) -> some View {
        NoopSandBar(fill: fill, ramp: recipe.ramp(recipe.score(kind, fill * 100)), height: height)
    }

    private var rings: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                ring(0.86, .sleep, 86)
                ring(0.72, .recovery, 72)
                ring(0.45, .strain, 45)
            }
            .frame(maxWidth: .infinity).frame(height: 58)
            VStack(spacing: 6) {
                HStack(spacing: 6) { block(.move); block(.night) }.frame(height: 24)
                block(.heart)
            }
        }
        .padding(8)
        .background {
            ZStack(alignment: .bottom) {
                if recipe.page.scene == .mountains {
                    NoopKitSmallScene(recipe: recipe)
                } else {
                    LinearGradient(colors: [Color(hex: recipe.page.today), Color(hex: recipe.page.foot)], startPoint: .topLeading, endPoint: UnitPoint(x: 1, y: 0.7))
                }
                if recipe.page.scene == .lake { NoopLakePreview() }
                if let light = recipe.page.light { NoopKitTopLight(color: light, height: 70) }
                if let panel = recipe.page.panel {
                    UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9, style: .continuous).fill(Color(hex: panel)).frame(height: 66)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func block(_ topic: NoopGlowTopic) -> some View {
        let shape = RoundedRectangle(cornerRadius: recipe.card.corner * 0.34, style: .continuous)
        return shape.fill(Color(hex: recipe.card.fill)).overlay(shape.strokeBorder(.white.opacity(recipe.card.rim), lineWidth: 0.5))
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(recipe.titles == .quiet ? recipe.quiet : recipe.titles == .toned ? recipe.tone(topic) : NoopHTMLColor.ink).frame(width: 13, height: 2)
                    Capsule().fill(recipe.figure(topic)).frame(width: 8, height: 5)
                }
                .padding(.leading, 6)
            }
    }

    /// A still ring: a grid of live ones would run a clock each.
    @ViewBuilder private func ring(_ fill: CGFloat, _ kind: NoopHeroScore.Kind, _ value: Double) -> some View {
        if recipe.ring.glass {
            Canvas { g, size in NoopKitGlass.draw(g, size, side: 25, fill: fill, tone: NoopKitLiquid.Tone(of: recipe.score(kind, value)), target: nil, mark: .clear, light: 0) }
                .frame(width: 25, height: 25).padding(.vertical, 6).padding(.horizontal, 1)
        } else {
            line(fill, kind, value)
        }
    }

    private func line(_ fill: CGFloat, _ kind: NoopHeroScore.Kind, _ value: Double) -> some View {
        let width = max(1.8, 25 * recipe.ring.width), color = recipe.score(kind, value)
        return ZStack {
            if recipe.ring.style == .threads {
                NoopThreadMark(life: fill, color: color, seed: NoopThreadSeed.of(kind))
            } else {
            Circle().inset(by: width / 2).stroke(Color(hex: recipe.ring.track), lineWidth: width)
            if recipe.ring.glow > 0 {
                Circle().inset(by: width / 2).trim(from: 0, to: fill)
                    .stroke(color.opacity(recipe.ring.glow * 0.35), style: StrokeStyle(lineWidth: width * (1 + recipe.ring.reach), lineCap: .round)).rotationEffect(.degrees(-90))
            }
            Circle().inset(by: width / 2).trim(from: 0, to: fill)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 25, height: 25)
        .padding(.vertical, 6).padding(.horizontal, 1)
        .background { if recipe.header == .cards { NoopKitSurface(recipe: recipe).clipShape(RoundedRectangle(cornerRadius: 7)) } }
    }
}
