#if os(iOS)
import SwiftUI
import Charts
import StrandAnalytics
import WhoopStore

// MARK: - Unusual nights
//
// A night whose reading sits outside your own usual range is marked where you look for it: one line under the
// night on Sleep ("Short for you · likely the 1:50 AM bedtime"), and on the overnight charts a ringed point with a
// small glass pill ("14.2 · late bedtime", or a dimmer "?" when nothing Aura knows lines up). Both open the same
// sheet: the value against the usual range, the likely cause, what else happened, the wearer's answer and the
// night itself. The rules are `NightOutliers`; the words are here, made when the label is, never in a body.

/// One unusual night, worded when it is found so nothing is formatted while a chart or page draws.
struct NoopNightLabel: Identifiable, Equatable {
    struct Line: Equatable {
        let cause: NightCause
        let title: String
        let detail: String?
    }

    /// The night's point on the chart (its wake day).
    let date: Date
    let wakeDay: String
    let value: Double
    let above: Bool
    /// The usual range the value is read against.
    let low: Double
    let high: Double
    /// "14.2 · late bedtime".
    let chip: String
    /// The Sleep page line: "Short for you · likely the 1:50 AM bedtime".
    let line: String
    /// "52 ms".
    let reading: String
    /// "61 ms" and "74 ms", the ends of the usual range.
    let lowText: String
    let highText: String
    /// The cause most likely behind it, nil for a "?" night.
    let likely: Line?
    /// Everything else that happened that night: "Alcohol and Hard day", or nil.
    let also: String?
    /// The measure's name: "Time asleep".
    let title: String
    /// "Thu 12 Nov".
    let dayText: String
    /// The day as VoiceOver reads it.
    let spokenDay: String
    let answer: NightAnswer?
    var id: Date { date }

    init(metric: NoopMetric, date: Date, value: Double, normal: PersonalNormal, measure: NightMeasure,
         found: [NightFinding], links: [NightCause: Double], answer: NightAnswer?) {
        self.date = date
        wakeDay = Repository.localDayKey(date)
        self.value = value
        above = value > normal.high
        low = normal.low
        high = normal.high
        self.answer = answer
        let ranked = NightOutliers.rank(found, measure: measure, above: above, links: links, answer: answer)
        let top = ranked.likely.first
        likely = top.map { Line(cause: $0.cause, title: Self.title($0.cause), detail: Self.detail($0)) }
        let others = ranked.likely.dropFirst().map(\.cause) + ranked.also.map(\.cause)
        also = others.isEmpty ? nil : others.map(Self.title).formatted(.list(type: .and))
        title = metric.title
        dayText = date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        spokenDay = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let unit = metric.shownUnit.isEmpty ? "" : " \(metric.shownUnit)"
        chip = "\(metric.format(value)) · \(top.map { Self.short($0.cause) } ?? "?")"
        reading = metric.format(value) + unit
        lowText = metric.format(normal.low) + unit
        highText = metric.format(normal.high) + unit
        let read = Self.read(measure, above: above, short: metric.short.noopLocalized)
        line = top.map { "\(read) · \(Self.likelyPhrase($0))" } ?? read
    }

    /// "Short for you", "HRV low for you".
    static func read(_ measure: NightMeasure, above: Bool, short: String) -> String {
        switch measure {
        case .asleep: above ? String(localized: "Long for you") : String(localized: "Short for you")
        default: above ? String(localized: "\(short) high for you") : String(localized: "\(short) low for you")
        }
    }

    /// "likely the 1:50 AM bedtime", "likely alcohol".
    static func likelyPhrase(_ f: NightFinding) -> String {
        if f.cause == .lateBedtime, let t = f.time {
            return String(localized: "likely the \(AppClock.hourMinute(unix: t)) bedtime")
        }
        return String(localized: "likely \(short(f.cause))")
    }

    static func title(_ c: NightCause) -> String {
        switch c {
        case .illness: String(localized: "Feeling ill")
        case .alcohol: String(localized: "Alcohol")
        case .lateBedtime: String(localized: "Late bedtime")
        case .hardDay: String(localized: "Hard day")
        case .lateMeal: String(localized: "Late meal")
        case .lateCaffeine: String(localized: "Late caffeine")
        case .travel: String(localized: "Travel")
        case .warmSkin: String(localized: "Warm skin")
        }
    }

    /// The chart label's lower-case word.
    static func short(_ c: NightCause) -> String {
        switch c {
        case .illness: String(localized: "feeling ill")
        case .alcohol: String(localized: "alcohol")
        case .lateBedtime: String(localized: "late bedtime")
        case .hardDay: String(localized: "hard day")
        case .lateMeal: String(localized: "late meal")
        case .lateCaffeine: String(localized: "late caffeine")
        case .travel: String(localized: "travel")
        case .warmSkin: String(localized: "warm skin")
        }
    }

    static func symbol(_ c: NightCause) -> String {
        switch c {
        case .illness: "facemask"
        case .alcohol: "wineglass"
        case .lateBedtime: "moon"
        case .hardDay: "flame"
        case .lateMeal: "fork.knife"
        case .lateCaffeine: "cup.and.saucer"
        case .travel: "airplane"
        case .warmSkin: "thermometer.medium"
        }
    }

    /// "Asleep at 01:50, 1h 15m later than usual"; the time of a log; a plain line for the rest.
    static func detail(_ f: NightFinding) -> String? {
        let clock = f.time.map { AppClock.hourMinute(unix: $0) }
        switch f.cause {
        case .lateBedtime:
            let later = NoopDurationText.short(minutes: Int((f.lateMin ?? 0).rounded()))
            return clock.map { String(localized: "Asleep at \($0), \(later) later than usual") }
                ?? String(localized: "\(later) later than usual")
        case .hardDay: return String(localized: "One of your hardest days for Effort")
        case .warmSkin: return String(localized: "Skin temperature above your usual that night")
        case .travel: return String(localized: "On a trip")
        case .illness: return String(localized: "Logged that evening or the morning after")
        case .alcohol, .lateMeal, .lateCaffeine:
            return clock.map { String(localized: "Logged at \($0)") } ?? String(localized: "Logged that evening")
        }
    }
}

extension NoopNightLabel {
    /// The overnight readings the Sleep page judges, most familiar first; the first unusual one by the most wins.
    @MainActor private static func sleepPageMetrics(_ days: [DailyMetric]) -> [NoopMetric] {
        [.asleep, .efficiency, .deep, .rem, .disturbances, .hrv, .restingHR, .respiration, .spo2]
            + (NoopMetric.skinLeadsAbsolute(days) ? [] : [.skinTemp])
    }

    /// The night that ended on `wakeDay`, worded, when one of its readings sits outside the wearer's usual range
    /// (the 30 days up to it, as the charts draw it); nil when every reading is usual. Reads the evidence only then.
    @MainActor static func unusual(wakeDay: String, repo: Repository) async -> NoopNightLabel? {
        let days = repo.days
        guard let from = CorrelationEngine.shiftDay(wakeDay, by: -30), let date = Repository.dayKeyDate(wakeDay),
              let tonight = days.first(where: { $0.day == wakeDay }) else { return nil }
        let window = days.filter { $0.day > from && $0.day <= wakeDay }
        var best: (metric: NoopMetric, measure: NightMeasure, value: Double, normal: PersonalNormal)?
        var bestBeyond = 0.0
        for metric in sleepPageMetrics(days) {
            guard let measure = NightOutlierStore.measure(for: metric.id), let value = metric.value(tonight),
                  let normal = PersonalNormal(window.compactMap(metric.value)),
                  normal.status(value) != .within else { continue }
            let beyond = (value > normal.high ? value - normal.high : normal.low - value) / max((normal.high - normal.low) / 2, .ulpOfOne)
            if beyond > bestBeyond { best = (metric, measure, value, normal); bestBeyond = beyond }
        }
        guard let best else { return nil }
        let outcome = NoopMetricSheet.patternOutcome(for: best.metric.id)?.rawValue
        let findings = outcome == nil ? [] : await repo.personalInsights().findings.filter { $0.outcome == outcome }
        let evidence = await repo.nightEvidence()
        return NoopNightLabel(metric: best.metric, date: date, value: best.value, normal: best.normal, measure: best.measure,
                              found: NightOutliers.happened(wakeDay: wakeDay, evidence: evidence),
                              links: NightOutlierStore.links(findings), answer: NightOutlierStore.answers()[wakeDay])
    }
}

/// The Sleep page's line under the night: shown only for an unusual night, it opens the night's sheet.
struct NoopNightLine: View {
    let label: NoopNightLabel
    let open: () -> Void
    @Environment(\.noopAccent) private var accent
    @Environment(\.noopNeon) private var neon

    var body: some View {
        Button(action: open) {
            let line = HStack(spacing: NoopSpace.xs) {
                Image(systemName: label.likely.map { NoopNightLabel.symbol($0.cause) } ?? "questionmark.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent.words)
                    .accessibilityHidden(true)
                Text(verbatim: label.line)
                    .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: NoopSpace.xxs)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.noopCardFaint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, NoopSpace.s)
            if let neon {
                line.background { NoopNeonGround(topic: neon) }
            } else {
                line.modifier(NoopTintedGlass(shape: Capsule(style: .continuous)))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityHint(Text("Shows what happened that night"))
    }
}

/// Clear glass with the page's colour in it, solid where transparency is reduced.
private struct NoopTintedGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var dim = false
    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.clear.tint(dim ? Color.black.opacity(0.25) : accent.fill.opacity(0.22)), in: shape)
        } else {
            content
                .background(NoopThemeFill(), in: shape)
                .overlay(shape.strokeBorder(dim ? NoopHTMLColor.border : accent.fill.opacity(0.5), lineWidth: 0.5))
        }
    }
}

/// The pills over the chart, above the touch layer so they take their own taps. A pill sits under a high point and
/// over a low one, inside the plot, which clips anything past its edge. A "?" pill is dimmer than one with a cause.
struct NoopNightLabels: View {
    let proxy: ChartProxy
    let labels: [NoopNightLabel]
    let open: (NoopNightLabel) -> Void

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let plot = geo[frame]
                let spots = spots(in: plot)
                ForEach(Array(labels.enumerated()), id: \.element.id) { index, label in
                    if let at = spots[index] {
                        Button { open(label) } label: {
                            Text(verbatim: label.chip)
                                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(label.likely == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                                .lineLimit(1)
                                .padding(.horizontal, NoopSpace.xs).padding(.vertical, NoopSpace.xxs)
                                .modifier(NoopTintedGlass(shape: Capsule(style: .continuous), dim: label.likely == nil))
                                .opacity(label.likely == nil ? 0.75 : 1)
                                .fixedSize()
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .position(at)
                        .accessibilityLabel(Text(verbatim: label.spokenDay))
                        .accessibilityValue(Text(label.likely.map { String(localized: "\(label.reading), unusual, likely \($0.title)") }
                                                 ?? String(localized: "\(label.reading), unusual, no likely cause found")))
                        .accessibilityHint(Text("Shows what happened that night"))
                    }
                }
            }
        }
    }

    /// Where each label sits: off its point, inside the plot, and one row further off for each label already
    /// placed close beside it, so two nights a few days apart do not cover each other.
    private func spots(in plot: CGRect) -> [CGPoint?] {
        var placed: [CGPoint] = []
        return labels.map { label in
            guard let x = proxy.position(forX: Calendar.current.startOfDay(for: label.date).addingTimeInterval(43_200)),
                  let y = proxy.position(forY: label.value) else { return nil }
            let step: CGFloat = label.above ? 30 : -30
            let px = min(max(plot.minX + x, plot.minX + 48), plot.maxX - 48)
            var py = plot.minY + y + (label.above ? 24 : -24)
            while placed.contains(where: { abs($0.x - px) < 130 && abs($0.y - py) < 26 }) { py += step }
            let at = CGPoint(x: px, y: min(max(py, plot.minY + 14), plot.maxY - 14))
            placed.append(at)
            return at
        }
    }
}

/// What happened around one unusual night, the wearer's answer, and the night itself. The one sheet for a night,
/// from the chart's pill and from the Sleep page's line.
struct NoopNightOutlierSheet: View {
    let label: NoopNightLabel
    /// Saves the answer; the labels are worded again with it.
    let answer: (NightAnswer) -> Void
    /// Opens the night on Sleep; nil where the sheet is already on it.
    let openNight: (() -> Void)?

    @State private var saved: NightAnswer?
    @Environment(\.noopAccent) private var accent

    /// The floating sheet's height, the same from every entry point.
    static let height: CGFloat = 520

    private var current: NightAnswer? { saved ?? label.answer }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                Text(verbatim: "\(label.title.noopLocalized) · \(label.dayText)")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(verbatim: label.reading)
                        .font(NoopHTMLFont.sans(NoopType.title2, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(label.above ? String(localized: "Above your usual") : String(localized: "Below your usual"))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(accent.words)
                }
                NoopNightRangeBar(label: label)
            }
            .accessibilityElement(children: .combine)

            if let likely = label.likely {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    NoopSectionLabel("Likely")
                    HStack(alignment: .center, spacing: NoopSpace.s) {
                        Image(systemName: NoopNightLabel.symbol(likely.cause))
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent.words)
                            .frame(width: 40, height: 40)
                            .modifier(NoopTintedGlass(shape: Circle()))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: likely.title)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            if let detail = likely.detail {
                                Text(verbatim: detail)
                                    .font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit()
                                    .foregroundStyle(NoopHTMLColor.copy)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Text("Likely what moved it. A link, not proof.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
            } else {
                Text("Nothing Aura knows of lines up with this night.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let also = label.also {
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    NoopSectionLabel("Also that night")
                    Text(verbatim: also)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let top = label.likely {
                if let current, current.confirmed == top.cause || current.rejected.contains(top.cause) {
                    Text(current.confirmed == top.cause ? String(localized: "Saved. Aura will lead with \(NoopNightLabel.short(top.cause)) for this night.")
                                                        : String(localized: "Saved. Aura won't suggest \(NoopNightLabel.short(top.cause)) for this night."))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: NoopSpace.s) {
                        NoopActionButton(title: String(localized: "That fits"), variant: .secondary, size: .medium) {
                            record(NightAnswer(confirmed: top.cause, rejected: current?.rejected ?? []))
                        }
                        NoopActionButton(title: String(localized: "Not that"), variant: .secondary, size: .medium) {
                            var next = current ?? NightAnswer()
                            next.rejected.insert(top.cause)
                            if next.confirmed == top.cause { next.confirmed = nil }
                            record(next)
                        }
                    }
                }
            }

            if let openNight {
                NoopActionButton(title: String(localized: "Open this night"), systemImage: "moon.fill", variant: .plain, size: .small,
                                 action: openNight)
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .sensoryFeedback(.success, trigger: saved) { old, new in old == nil && new != nil }
    }

    private func record(_ next: NightAnswer) {
        saved = next
        answer(next)
    }
}

/// The night's value as a dot on a short track, the usual range lit on it, its two ends written under it.
private struct NoopNightRangeBar: View {
    let label: NoopNightLabel
    @Environment(\.noopAccent) private var accent

    var body: some View {
        // The track runs a half range past whichever is further out, the value or the range, on each side.
        let pad = max(label.high - label.low, .ulpOfOne) / 2
        let lo = min(label.low, label.value) - pad, hi = max(label.high, label.value) + pad
        let x = { (v: Double) in CGFloat((v - lo) / (hi - lo)) }
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(NoopHTMLColor.border).frame(height: 6)
                    Capsule().fill(accent.fill.opacity(0.35))
                        .frame(width: max(6, w * (x(label.high) - x(label.low))), height: 6)
                        .offset(x: w * x(label.low))
                    Circle().fill(NoopHTMLColor.canvas)
                        .overlay(Circle().strokeBorder(accent.fill, lineWidth: 3))
                        .frame(width: 16, height: 16)
                        .offset(x: w * x(label.value) - 8)
                }
                .frame(height: 16)
            }
            .frame(height: 16)
            Text(String(localized: "Your usual: \(label.lowText)–\(label.highText)"))
                .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.copy)
        }
        .padding(.top, NoopSpace.xxs)
    }
}
#endif
