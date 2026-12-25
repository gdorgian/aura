#if os(iOS)
import SwiftUI
import StrandDesign
import Charts
import StrandFitness

// The pieces Goals is drawn from: the flame, the month of days, a goal's card and its pace graph.
// Colour is meaning here: warm is the streak, green is ahead or earned rest, amber is behind or at risk.

// MARK: - Flame

/// The streak's flame. It grows with the run, glows while the run is alive,
/// breathes slowly on the Goals page, and carries a badge when the day is held by rest, a pause or a freeze.
struct NoopStreakFlame: View {
    let count: Int
    var cover: ActivityStreak.Cover = .trained
    var atRisk = false
    var size: CGFloat = 64
    var breathes = false
    /// A colour to show instead of the one chosen in Rewards (a preview of one just won).
    var skin: NoopFlameSkin? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NoopFlameSkin.storageKey) private var chosen = NoopFlameSkin.ember.id
    @ObservedObject private var motion = NoopMotionState.shared
    /// The breath, like the fire, settles after a while.
    @State private var breathing = false

    private var canBreathe: Bool { breathes && alive && !motion.poseStill(reduceMotion) }

    private var colours: NoopFlameSkin { skin ?? NoopFlameSkin.named(chosen) }

    private var alive: Bool { count > 0 }


    var body: some View {
        ZStack {
            if alive && !atRisk {
                Circle()
                    .fill(RadialGradient(colors: [colours.glow.opacity(0.34), .clear],
                                         center: .center, startRadius: 0, endRadius: size * 0.75))
                    .frame(width: size * 1.6, height: size * 1.6)
                    .accessibilityHidden(true)
            }
            flame
                .noopEndless(breathing, settle: .easeInOut(duration: 1.8)) { Breath(up: NoopSwing.at($0, up: 1.8)) }
            if let badge {
                Image(systemName: badge.symbol)
                    .font(.system(size: size * 0.2, weight: .bold))
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: size * 0.36, height: size * 0.36)
                    .background(badge.color, in: Circle())
                    .overlay(Circle().strokeBorder(NoopHTMLColor.canvas, lineWidth: max(2, size * 0.04)))
                    .offset(x: size * 0.32, y: size * 0.34)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(width: size * 1.1, height: size * 1.1)
        .opacity(atRisk ? 0.72 : 1)
        .accessibilityHidden(true)
        .task(id: canBreathe) {
            breathing = canBreathe
            guard canBreathe else { return }
            // Whole breaths, so it ends at rest: three of 3.6 s, as long as the fire burns.
            try? await Task.sleep(for: .seconds(10.8))
            if !Task.isCancelled { breathing = false }
        }
    }

    private struct Breath: ViewModifier {
        let up: Double

        func body(content: Content) -> some View {
            content.scaleEffect(1 + 0.035 * up, anchor: .bottom).brightness(0.04 * up)
        }
    }

    @ViewBuilder
    private var flame: some View {
        if alive {
            NoopTierFlame(skin: colours, size: size)
        } else {
            Image(systemName: "flame")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(LinearGradient(colors: [NoopHTMLColor.muted, NoopHTMLColor.faint], startPoint: .top, endPoint: .bottom))
        }
    }

    private var badge: (symbol: String, color: Color)? {
        guard alive else { return nil }
        switch cover {
        case .earnedRest: return ("moon.zzz.fill", NoopHTMLColor.green)
        case .paused: return ("pause.fill", NoopHTMLColor.inkSoft)
        default: return nil
        }
    }
}

// MARK: - A goal

/// A goal's card: the conclusion, the figure against the target, and the period's pace graph.
struct NoopGoalCard: View {
    let reading: NoopGoalsStore.GoalReading
    /// Taller for the one goal shown after the fold on a split window (`NoopGoalsScreen`).
    var graphHeight: CGFloat = 92
    let action: () -> Void

    var body: some View {
        let g = reading.goal, p = reading.progress
        let verdict = NoopGoalsText.verdict(reading)
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 10) {
                NoopGoalSportDisc(sport: g.sport, tone: NoopGoalsText.tone(verdict.tone))
                VStack(alignment: .leading, spacing: 2) {
                    Text(NoopGoalsText.title(g))
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(2)
                    Text(subtitle(p, g))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(NoopGoalsText.amount(p.done, g.metric, unit: g.metric == .time))
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light)).tracking(-1)
                        .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                        .contentTransition(.numericText(value: p.done))
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("of \(NoopGoalsText.amount(p.target, g.metric))")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
                Text(verdict.text.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopGoalsText.tone(verdict.tone))
                    .fixedSize(horizontal: false, vertical: true)
            }
            NoopGoalPaceGraph(progress: p, metric: g.metric, tone: NoopGoalsText.tone(verdict.tone))
                .frame(height: graphHeight)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .noopPressableCard(action)
        .accessibilityElement(children: .combine)
        // The card's own words say where the goal stands; the days behind it are the audio graph.
        .noopAudioGraph {
            var voice = NoopChartVoice(title: NoopGoalsText.title(g), dated: NoopGoalPaceGraph.points(p),
                                       usual: String(localized: "Target \(NoopGoalsText.amount(p.target, g.metric))")) {
                NoopGoalsText.amount($0, g.metric)
            }
            voice.saysTrend = false
            return voice
        }
        .accessibilityLabel("\(NoopGoalsText.title(g)). \(NoopGoalsText.amount(p.done, g.metric)) of \(NoopGoalsText.amount(p.target, g.metric)). \(verdict.text).")
        .accessibilityHint("Edit the goal")
    }

    private func subtitle(_ p: PeriodGoal.Progress, _ g: PeriodGoal) -> String {
        let left = p.daysLeft == 0 ? String(localized: "ended") : p.daysLeft == 1 ? String(localized: "last day") : String(localized: "\(p.daysLeft) days left")
        return "\(NoopGoalsText.period(g.period)) · \(left)"
    }
}

struct NoopGoalSportDisc: View {
    let sport: String?
    var tone: Color = NoopHTMLColor.warm
    var size: CGFloat = 36

    var body: some View {
        Group {
            if let sport {
                NoopSportIcon(sport: sport, size: size * 0.42, color: tone)
            } else {
                Image(systemName: "figure.mixed.cardio").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(tone)
            }
        }
        .frame(width: size, height: size)
        .background(tone.opacity(0.14), in: Circle())
        .accessibilityHidden(true)
    }
}

/// Strava's goal graph, in Aura's hand: what you have done day by day, against the even pace that ends on
/// the target, with today marked.
struct NoopGoalPaceGraph: View {
    let progress: PeriodGoal.Progress
    let metric: PeriodGoal.Metric
    let tone: Color

    var body: some View {
        let p = progress
        let start = p.interval.start, end = p.interval.end
        let points = Self.points(p)
        let top = max(p.target, p.done) * 1.08
        Chart {
            // The even pace, from nothing to the target.
            LineMark(x: .value("Day", start), y: .value("Pace", 0), series: .value("Line", "pace"))
                .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            LineMark(x: .value("Day", end), y: .value("Pace", p.target), series: .value("Line", "pace"))
                .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            RuleMark(y: .value("Target", p.target))
                .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.18))
                .lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(points.indices, id: \.self) { i in
                AreaMark(x: .value("Day", points[i].date), y: .value("Done", points[i].value))
                    .foregroundStyle(LinearGradient(colors: [tone.opacity(0.26), tone.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.stepEnd)
                LineMark(x: .value("Day", points[i].date), y: .value("Done", points[i].value), series: .value("Line", "done"))
                    .foregroundStyle(tone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.stepEnd)
            }
            if let last = points.last, p.daysLeft > 0 {
                PointMark(x: .value("Day", last.date), y: .value("Done", last.value))
                    .foregroundStyle(tone).symbolSize(44)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(top, 1))
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: axisDates) { _ in
                AxisValueLabel(format: axisFormat)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .accessibilityHidden(true)
    }

    /// What was done by the end of each day, from nothing at the start.
    static func points(_ p: PeriodGoal.Progress) -> [(date: Date, value: Double)] {
        [(p.interval.start, 0)] + p.daily.enumerated().compactMap { i, v in
            NoopGoalsStore.cal.date(byAdding: .day, value: i + 1, to: p.interval.start).map { (min($0, Date()), v) }
        }
    }

    private var axisDates: [Date] {
        let p = progress, cal = NoopGoalsStore.cal
        switch p.interval.duration {
        case ..<(8 * 86_400):
            return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: p.interval.start) }
        case ..<(32 * 86_400):
            return [0, 7, 14, 21, 28].compactMap { cal.date(byAdding: .day, value: $0, to: p.interval.start) }.filter { $0 < p.interval.end }
        default:
            return [0, 3, 6, 9].compactMap { cal.date(byAdding: .month, value: $0, to: p.interval.start) }
        }
    }

    private var axisFormat: Date.FormatStyle {
        switch progress.interval.duration {
        case ..<(8 * 86_400): .dateTime.weekday(.narrow)
        case ..<(32 * 86_400): .dateTime.day()
        default: .dateTime.month(.abbreviated)
        }
    }
}

/// A goal in a few points of height, for the Fitness card: a bar, the pace tick on it, and the figure.
struct NoopGoalBar: View {
    let reading: NoopGoalsStore.GoalReading
    @Environment(\.noopKit) private var kit

    var body: some View {
        let g = reading.goal, p = reading.progress
        let tone = NoopGoalsText.tone(NoopGoalsText.verdict(reading).tone)
        HStack(spacing: 10) {
            NoopGoalSportDisc(sport: g.sport, tone: tone, size: 26)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(NoopGoalsText.title(g)).noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(NoopGoalsText.amount(p.done, g.metric, unit: false)) / \(NoopGoalsText.amount(p.target, g.metric))")
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy).fixedSize()
                }
                if kit?.dotted == true {
                    let pace = min(1, max(0, p.elapsed))
                    NoopKitDotAmount(fill: p.fraction, color: tone, aim: !p.complete && p.daysLeft > 0 ? pace...pace : nil, rows: 2)
                } else {
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.07))
                        Capsule().fill(tone).frame(width: max(5, w * min(1, p.fraction)))
                        if !p.complete, p.daysLeft > 0 {
                            // Where an even pace would have you by now.
                            // A dark halo keeps it readable on the fill as well as the track.
                            Capsule().fill(NoopHTMLColor.ink).frame(width: 2.5, height: 10)
                                .overlay(Capsule().stroke(NoopThemeFill(), lineWidth: 1.5))
                                .offset(x: min(w - 2.5, w * min(1, p.elapsed)) - 1.25)
                        }
                    }
                }
                .frame(height: 5)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NoopGoalsText.title(g)): \(NoopGoalsText.amount(p.done, g.metric)) of \(NoopGoalsText.amount(p.target, g.metric)), \(NoopGoalsText.verdict(reading).text)")
    }
}

/// Body-age targets set in Your ages, beside the training goals: each factor's progress this week toward
/// its target and what reaching it is worth. Read from the snapshot Your ages keeps; tapping opens it.
struct NoopBodyAgeTargetsSection: View {
    let open: () -> Void
    private var targets: AgesTargets { AgesTargets.shared }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !targets.snapshot.isEmpty {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionHeader("Body age targets")
                VStack(spacing: NoopSpace.s) {
                    ForEach(targets.snapshot) { t in
                        Button(action: open) { card(t) }.buttonStyle(NoopHTMLPressStyle())
                    }
                }
            }
        }
    }

    private func card(_ t: AgesTargets.Reading) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(t.name.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 8)
                Text(t.reached ? String(localized: "Reached") : String(localized: "worth \(t.worth.formatted(.number.precision(.fractionLength(1)))) yr"))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.green)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(NoopHTMLColor.green).frame(width: max(6, g.size.width * t.progress))
                }
            }
            .frame(height: 6)
            .animation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0), value: t.progress)
            HStack {
                Text("\(t.nowText) now").monospacedDigit()
                Spacer()
                Text("target \(t.targetText)").monospacedDigit()
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
    }
}
#endif
