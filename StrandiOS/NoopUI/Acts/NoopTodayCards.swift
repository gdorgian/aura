#if os(iOS)
import Charts
import StrandAnalytics
import SwiftUI
import WhoopStore

// MARK: - Last night

/// Today's sleep card (23 Oct 2026). It replaces the one-line "Last night" note and the Rest row:
/// the night gets the room it had as its own tab — time asleep against need, the stage timeline,
/// the four totals and any debt — and the whole card is the door to Rest.
struct NoopTodayNightCard: View {
    let night: NoopRestRecord.Night
    let needMin: Double
    var nightWorker = false
    /// The week the night ends, oldest first and nil where no night was recorded; Glow draws it.
    var week: [NoopRestRecord.Night?] = []
    let action: () -> Void
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    /// The stages' colours on a card: Neon's are lighter, to stand on its fills.
    static func stageColors(neon: Bool) -> [Color] { neon ? NoopNeonStageBars.colors : stageColors }
    static let stageColors: [Color] = [Color.white.opacity(0.32), NoopHTMLColor.nightLight,
                                       Color(hex: 0x4FB8E8), Color(hex: 0x5D6BC4)]

    private var recent: Bool { Date().timeIntervalSince(night.endDate) < 36 * 3600 }
    private var diff: Double { (night.asleepMin - needMin).rounded() }

    private var asleepFigure: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(NoopRestRecord.duration(night.asleepMin))
                .noopCardFont(.outfit(NoopType.title2, weight: .light))
                .tracking(-0.8)
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1)
                .fixedSize()
            Text("asleep").noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1)
                .fixedSize()
        }
    }

    @ViewBuilder private var needLine: some View {
        if needMin > 0 {
            Text(diff >= 0 ? "\(NoopRestRecord.duration(diff)) over your need"
                           : "\(NoopRestRecord.duration(-diff)) short of your need")
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(diff >= 0 ? Color(hex: 0x8FE3B4) : NoopHTMLColor.copy)
        }
    }

    var body: some View {
        Button(action: action) {
            if neon != nil { neonCard } else if let kit { kitCard(kit) } else if glow != nil { glowCard } else { card }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Rest")
    }

    private var title: String { (recent ? (nightWorker ? "Last sleep" : "Last night") : night.longDate).noopLocalized }
    private var need: String? {
        guard needMin > 0 else { return nil }
        return diff >= 0 ? String(localized: "\(NoopRestRecord.duration(diff)) over your need")
                         : String(localized: "\(NoopRestRecord.duration(-diff)) short of your need")
    }

    private var neonCard: some View {
        let edges = night.bed.map { ($0.fellAsleep, $0.finalWake) } ?? night.span.map { ($0.lowerBound, $0.upperBound) }
        return NoopNeonNightCard(title: title, figure: NoopRestRecord.duration(night.asleepMin),
                                 fellAsleep: edges.map { AppClock.hourMinute($0.0) }, woke: edges.map { AppClock.hourMinute($0.1) },
                                 need: need, runs: night.runs ?? NoopNeonStageBars.runs(night.slices ?? []))
    }

    private func kitCard(_ kit: NoopThemeRecipe) -> some View {
        let edges = night.bed.map { ($0.fellAsleep, $0.finalWake) } ?? night.span.map { ($0.lowerBound, $0.upperBound) }
        return NoopKitNightCard(recipe: kit, title: title, figure: NoopRestRecord.duration(night.asleepMin), need: need,
                                fellAsleep: edges.map { AppClock.hourMinute($0.0) }, woke: edges.map { AppClock.hourMinute($0.1) },
                                runs: night.runs ?? NoopNeonStageBars.runs(night.slices ?? []))
    }

    private var glowCard: some View {
        let nights = week.compactMap { $0 }
        // Slots without a night count their weekday from this one's.
        let at = week.firstIndex { $0?.dayKey == night.dayKey } ?? week.count - 1
        let best = nights.count > 1 ? nights.max { $0.asleepMin < $1.asleepMin } : nil
        return NoopGlowNightCard(
            title: title,
            window: night.asleepWindow.noopLocalized, figure: NoopRestRecord.duration(night.asleepMin),
            need: need,
            bars: week.enumerated().map { i, n in
                NoopGlowBar(id: i, value: n?.asleepMin, label: n?.weekdayLetter ?? NoopGlowTrends.letter(Calendar.current.date(byAdding: .day, value: i - at, to: night.endDate) ?? night.endDate),
                            isNow: n?.dayKey == night.dayKey && Calendar.current.isDateInToday(night.endDate),
                            lifted: n != nil && n?.dayKey == best?.dayKey)
            },
            needMin: needMin,
            best: best.map { String(localized: "Best night: \($0.longDate), \(NoopRestRecord.duration($0.asleepMin))") })
    }

    private var card: some View {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: "moon.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.night)
                    NoopSectionLabel(recent ? (nightWorker ? "Last sleep" : "Last night") : night.longDate,
                                     color: NoopHTMLColor.nightLight)
                    Spacer()
                    Text(night.asleepWindow.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption)).monospacedDigit()
                        .foregroundStyle(.noopCardFaint)
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.nightLight.opacity(0.7))
                }
                // One row when it fits; in longer languages the need moves under the figure, which never wraps.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        asleepFigure
                        Spacer(minLength: 6)
                        needLine
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        asleepFigure
                        needLine
                    }
                }
                // The night at a glance: one strip, each slice in its stage's colour.
                if let slices = night.slices, slices.count > 3 {
                    HStack(spacing: 0) {
                        ForEach(Array(slices.enumerated()), id: \.offset) { _, stage in
                            Rectangle().fill(Self.stageColors[min(max(stage, 0), 3)])
                        }
                    }
                    .frame(height: 8)
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(NoopHTMLColor.night.opacity(0.09), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .strokeBorder(NoopHTMLColor.night.opacity(0.22), lineWidth: 0.5))
    }
}

/// A stepped hypnogram: four lanes (awake on top, deep at the bottom), each run of one stage a
/// rounded bar in its lane, joined by hairlines where the night changed stage. The Sleep chart setting draws
/// it as rows or as one ribbon instead.
struct NoopStageTimeline: View {
    let slices: [Int]
    let colors: [Color]
    /// When set, every other stage is drawn faint.
    var selected: Int? = nil
    @AppStorage(NoopSleepChart.key) private var chart = NoopSleepChart.stepped
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    var body: some View {
        if kit?.dotted == true { dots } else { drawing }
    }

    /// In dots the night always stands in its lanes.
    private var dots: some View {
        let count = Double(max(1, slices.count))
        return NoopKitDotStages(runs: slices.enumerated().map { .init(stage: min(max($1, 0), 3), from: Double($0) / count, to: Double($0 + 1) / count) },
                                lanes: [0, 2, 1, 3], colors: colors, picked: selected)
    }

    private var drawing: some View {
        Canvas { context, size in
            let laneH = size.height / 4
            let barH = max(6, laneH * 0.62)
            let w = size.width / CGFloat(slices.count)
            // Lanes top to bottom: awake, REM, light, deep.
            func laneY(_ stage: Int) -> CGFloat { CGFloat([0, 2, 1, 3][min(max(stage, 0), 3)]) * laneH + laneH / 2 }
            // Runs of the same stage.
            var runs: [(stage: Int, from: Int, to: Int)] = []
            for (i, s) in slices.enumerated() {
                if let last = runs.last, last.stage == s { runs[runs.count - 1].to = i } else { runs.append((s, i, i)) }
            }
            if chart == .ribbon {
                let band = NoopSleepChart.band(size)
                context.clip(to: Path(roundedRect: band, cornerRadius: 8, style: .continuous))
                for run in runs {
                    let rect = CGRect(x: CGFloat(run.from) * w, y: band.minY,
                                      width: max(1, CGFloat(run.to - run.from + 1) * w), height: band.height)
                    context.fill(Path(rect), with: .color(selected == nil || selected == run.stage
                                                          ? colors[min(max(run.stage, 0), 3)] : Color.white.opacity(0.07)))
                }
                return
            }
            if chart == .rows { NoopSleepChart.tracks(context, size, thick: barH) }
            // Lane guides.
            for lane in 0..<4 where chart == .stepped {
                var guide = Path()
                guide.move(to: CGPoint(x: 0, y: CGFloat(lane) * laneH + laneH / 2))
                guide.addLine(to: CGPoint(x: size.width, y: CGFloat(lane) * laneH + laneH / 2))
                context.stroke(guide, with: .color(.white.opacity(0.04)), lineWidth: 1)
            }
            // Transitions.
            for i in 1..<max(runs.count, 1) where runs.count > 1 && chart == .stepped {
                let x = CGFloat(runs[i].from) * w
                var link = Path()
                link.move(to: CGPoint(x: x, y: laneY(runs[i - 1].stage)))
                link.addLine(to: CGPoint(x: x, y: laneY(runs[i].stage)))
                context.stroke(link, with: .color(.white.opacity(0.16)), lineWidth: 1)
            }
            for run in runs {
                let rect = CGRect(x: CGFloat(run.from) * w, y: laneY(run.stage) - barH / 2,
                                  width: max(2, CGFloat(run.to - run.from + 1) * w), height: barH)
                let base = colors[min(max(run.stage, 0), 3)]
                let color = selected == nil || selected == run.stage ? base : Color.white.opacity(0.07)
                if neon == nil, run.stage == 3 && (selected == nil || selected == 3) {
                    var glow = context
                    glow.addFilter(.shadow(color: color.opacity(0.8), radius: 5))
                    glow.fill(Path(roundedRect: rect, cornerRadius: barH / 2, style: .continuous), with: .color(color))
                } else {
                    context.fill(Path(roundedRect: rect, cornerRadius: barH / 2, style: .continuous), with: .color(color))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Your day

/// Today's heart card (23 Oct 2026), replacing "The day so far" and the Heart row: one line from
/// last night's bedtime to now, so the night's low runs straight into the day. Sleep is shaded,
/// recorded sessions are marked, the resting line is dashed, and a finger scrubs any moment.
struct NoopTodayDayRibbon: View {
    let points: [NoopDayRecord.HeartPoint]
    let sleep: NoopDayRecord.Span?
    let sessions: [NoopDayRecord.Session]
    let resting: Double?
    /// The minute on the clock: a new one moves the chart's right edge on to now.
    let minute: Date
    /// Today's stress on the 0–3 scale, summarised in a row under the stats that opens the Stress sheet.
    var stress: [NoopDayRecord.StressPoint] = []
    var onStress: (() -> Void)? = nil
    /// After midnight, before the next sleep: the day did not start at midnight (`NoopCycleDay`).
    var openPastMidnight = false
    /// Times the strap sat on the charger off the wrist (`NoopChargeSpans`).
    var charging: [NoopDayRecord.Span] = []
    let action: () -> Void

    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit
    @State private var selected: Date?
    /// `selected` lies where the strap was off, between two readings.
    @State private var selectedGap = false

    /// A bolt for each heart-rate gap that the charger covers for five minutes or more, centred on the
    /// charging part and sitting on the dashed bridge.
    private var chargeMarks: [(time: Date, bpm: Double)] {
        guard !charging.isEmpty, points.count >= 2 else { return [] }
        let runs = NoopChartGaps.runs(points.map(\.time), minimum: 15 * 60)
        return points.indices.dropFirst().compactMap { i -> (time: Date, bpm: Double)? in
            guard runs[i] != runs[i - 1] else { return nil }
            let a = points[i - 1], b = points[i]
            let best = charging.map { (max($0.start, a.time), min($0.end, b.time)) }
                .max { $0.1.timeIntervalSince($0.0) < $1.1.timeIntervalSince($1.0) }
            guard let best, best.1.timeIntervalSince(best.0) >= 5 * 60 else { return nil }
            let mid = best.0.addingTimeInterval(best.1.timeIntervalSince(best.0) / 2)
            let f = mid.timeIntervalSince(a.time) / b.time.timeIntervalSince(a.time)
            return (mid, a.bpm + (b.bpm - a.bpm) * f)
        }
    }

    private var hasStress: Bool { stress.contains { $0.level != nil } }

    private var start: Date { sleep?.start ?? points.first?.time ?? Calendar.current.startOfDay(for: Date()) }
    /// Without a night or a reading there is no start to name, only the day itself.
    private var hasRecord: Bool { sleep != nil || !points.isEmpty }
    /// Set on a past day, whose chart ends with it.
    var until: Date? = nil
    private var now: Date { until ?? Date() }
    private var peak: NoopDayRecord.HeartPoint? {
        let awake = points.filter { p in sleep.map { p.time >= $0.end } ?? true }
        return awake.max { $0.bpm < $1.bpm }
    }
    private var sleepLow: Double? {
        guard let sleep else { return nil }
        return points.filter { $0.time >= sleep.start && $0.time <= sleep.end }.map(\.bpm).min()
    }
    /// The plot's top is the day's highest reading (to the next 5 bpm), so the line fills the
    /// height and the sleep and session bands' top edge sits right above it, as a ceiling.
    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.bpm) + [resting].compactMap { $0 }
        let lo = ((values.min() ?? 50) - 2) / 5, hi = ((values.max() ?? 120) + 1) / 5
        // Columns stand on one scale every day, wider only when a reading asks for it.
        if kit?.dotted == true { return min(40, max(20, lo.rounded(.down) * 5))...max(140, hi.rounded(.up) * 5) }
        let floor = lo.rounded(.down) * 5, ceil = hi.rounded(.up) * 5
        return max(30, floor)...max(floor + 15, ceil)
    }
    private var selectedPoint: NoopDayRecord.HeartPoint? {
        guard let selected, !selectedGap else { return nil }
        return points.min { abs($0.time.timeIntervalSince(selected)) < abs($1.time.timeIntervalSince(selected)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: action) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        NoopSectionLabel("Your day")
                        Text(hasRecord ? (until == nil ? String(localized: "\(AppClock.hourMinuteFormatter().string(from: start)) \u{2192} now") : String(localized: "\(AppClock.hourMinuteFormatter().string(from: start)) \u{2192} midnight")) : openPastMidnight ? String(localized: "Until you sleep") : String(localized: "Since midnight"))
                            .noopCardFont(.sans(NoopType.caption)).monospacedDigit()
                            .foregroundStyle(.noopCardFaint)
                    }
                    Spacer()
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .noopKitHead(inset: NoopSpace.cardPadding)

            // A workout is part of the day whether or not the strap was on for it.
            if points.count >= 2 || !sessions.isEmpty {
                chart.frame(height: 176)
            }
            if points.count >= 2 {
                stats
                if hasStress, let onStress { stressRow(onStress) }
            } else {
                Text(until != nil
                     ? "No heart rate recorded this day."
                     : hasRecord
                     ? "No heart rate recorded since \(AppClock.hourMinuteFormatter().string(from: start)). It fills in after the next sync."
                     : "No heart rate recorded today yet. It fills in after the next sync.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 16)
        .padding(.bottom, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardFill(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .noopKitHeaded()
    }

    // Built once, not once per point.
    private static let areaFill = LinearGradient(colors: [Color(hex: 0x6FCFB4).opacity(0.16), Color(hex: 0x6FCFB4).opacity(0)],
                                                 startPoint: .top, endPoint: .bottom)
    private static let lineFill = LinearGradient(colors: [Color(hex: 0xF29A5C), Color(hex: 0xC8B27A), Color(hex: 0x6FCFB4), Color(hex: 0x5FB8A8)],
                                                 startPoint: .top, endPoint: .bottom)

    /// Neon's line runs from cream at rest to pink at the peak, over a lilac night and blue workouts.
    private static let neonArea = LinearGradient(colors: [Color(hex: 0xFFA98C).opacity(0.13), Color(hex: 0xFFA98C).opacity(0)], startPoint: .top, endPoint: .bottom)
    private static let neonLine = LinearGradient(colors: [Color(hex: 0xFF8CA8), Color(hex: 0xFFA98C), Color(hex: 0xFFE3BE)], startPoint: .top, endPoint: .bottom)

    private var chart: some View {
        let neon = self.neon != nil, dotted = kit?.dotted == true
        let axis = neon ? NoopNeonType.words(NoopType.eyebrow) : NoopHTMLFont.sans(NoopType.eyebrow)
        let axisInk = neon ? NoopHTMLColor.copy : NoopHTMLColor.faint
        // The scale and its floor are read once for the whole chart: as computed properties inside
        // the loop they rescanned every point for every point (25 Oct 2026, profiled on device).
        let domain = yDomain
        let floor = domain.lowerBound
        let peak = self.peak
        let selectedPoint = self.selectedPoint
        // What the rule says: the reading, or that there is none where the finger is.
        let mark: (time: Date, title: String)? = selectedPoint.map { ($0.time, String(localized: "\(Int($0.bpm.rounded())) bpm")) }
            ?? selected.flatMap { selectedGap ? ($0, String(localized: "No data")) : nil }
        let now = self.now
        let scale = dotted ? Array(stride(from: 40, through: domain.upperBound, by: 40)) : NoopChartAxis.yValues(domain)
        return NoopChartZoomReader { zoom in Chart {
            // Sleep and sessions as bands: a soft fill, a bright top edge, and the icon centred
            // above it, so either reads at a glance across the whole line.
            if let sleep {
                band(from: sleep.start, to: min(sleep.end, now), tint: neon ? Color(hex: 0xB9A4FF) : kit?.tone(.night) ?? NoopHTMLColor.night, symbol: "moon.fill")
            }
            ForEach(Array(sessions.enumerated()), id: \.offset) { _, s in
                band(from: s.start, to: max(s.end, s.start.addingTimeInterval(600)), tint: neon ? Color(hex: 0x7CC4FF) : dotted ? Color(hex: kit?.scores.strain ?? 0) : kit?.tone(.move) ?? NoopHTMLColor.warm,
                     symbol: NoopFitnessCardioLive.symbol(for: s.sport))
            }
            if let resting, points.count >= 2, !dotted {
                RuleMark(y: .value("Resting", resting))
                    .foregroundStyle(Color.white.opacity(0.22))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .annotation(position: .bottom, alignment: .trailing, spacing: 1) {
                        Text("resting \(Int(resting.rounded()))")
                            .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                    }
            }
            // A strap off for a quarter hour or more reads as a gap, not a straight line across it.
            // Poured as sand instead, until it is pulled wide. In dots the readings stand behind the chart.
            let sand = kit?.sand != nil && zoom <= 1.001
            NoopGapAwareLine(points: dotted ? [] : points.map { ($0.time, $0.bpm) }, tint: Color(hex: 0x6FCFB4), floor: floor,
                             lineWidth: 1.8, minimumGap: 15 * 60,
                             lineStyle: kit.map { AnyShapeStyle(sand ? .clear : $0.tone(.heart)) } ?? AnyShapeStyle(neon ? Self.neonLine : Self.lineFill),
                             areaStyle: kit.map { AnyShapeStyle($0.tone(.heart).opacity(sand ? 0 : 0.1)) } ?? AnyShapeStyle(neon ? Self.neonArea : Self.areaFill))
            // A gap the strap spent charging says so; any other gap stays a plain dashed bridge.
            ForEach(Array(chargeMarks.enumerated()), id: \.offset) { _, m in
                PointMark(x: .value("Time", m.time), y: .value("bpm", m.bpm))
                    .symbol {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.noopCardFaint)
                            .padding(3)
                            .background(NoopThemeFill(), in: Circle())
                            .accessibilityLabel("Charging")
                    }
            }
            if let last = points.last, selected == nil, !dotted {
                PointMark(x: .value("Time", last.time), y: .value("bpm", last.bpm))
                    .symbolSize(38)
                    .foregroundStyle(neon ? .white : kit?.tone(.heart) ?? Color(hex: 0x6FCFB4))
            }
            // Inside a session the band already marks it; the label would sit on the band's edge.
            if let peak, selected == nil, !dotted, !sessions.contains(where: { peak.time >= $0.start && peak.time <= $0.end }) {
                PointMark(x: .value("Time", peak.time), y: .value("bpm", peak.bpm))
                    .symbolSize(22)
                    .foregroundStyle(NoopHTMLColor.warm)
                    .annotation(position: .trailing, spacing: 3) {
                        Text("\(Int(peak.bpm.rounded()))").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.warm)
                    }
            }
            if let mark {
                RuleMark(x: .value("Time", mark.time))
                    .foregroundStyle(Color.white.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(spacing: 1) {
                            Text(verbatim: mark.title).noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            Text(AppClock.hourMinuteFormatter().string(from: mark.time)).noopCardFont(.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(NoopThemeFill(part: .raised), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
            }
            if let p = selectedPoint {
                PointMark(x: .value("Time", p.time), y: .value("bpm", p.bpm))
                    .symbolSize(40).foregroundStyle(NoopHTMLColor.ink)
            }
        }
        .padding(.top, 22)
        .chartXScale(domain: start...max(now, start.addingTimeInterval(3600)))
        .chartYScale(domain: domain)
        .chartBackground { proxy in
            if dotted, let kit, points.count >= 2 {
                GeometryReader { geo in
                    if let frame = proxy.plotFrame {
                        let plot = geo[frame]
                        NoopKitDayDots(recipe: kit, points: points, sleep: sleep, sessions: sessions, start: start, end: max(now, start.addingTimeInterval(3600)),
                                       scale: domain, width: plot.width.rounded())
                            .equatable()
                            .frame(width: plot.width, height: plot.height).offset(x: plot.minX, y: plot.minY)
                    }
                }
            }
        }
        .chartYAxis {
            // Sessions alone draw no heart rate, so a bpm scale would label nothing.
            if points.count >= 2 {
                AxisMarks(position: .trailing, values: scale) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.white.opacity(0.05))
                    AxisValueLabel().font(axis)
                        .foregroundStyle(zoom > 1.001 ? Color.clear : axisInk)
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: NoopChartAxis.ticks(5, zoom))) { _ in
                AxisValueLabel(format: .dateTime.hour()).font(axis).foregroundStyle(axisInk)
            }
        }
        .chartBackground { proxy in
            if let kit, kit.sand != nil, zoom <= 1.001, points.count >= 2 { NoopKitPlot(proxy: proxy) { sandLine(kit, domain) } }
        }
        .chartOverlay { proxy in
            if points.count >= 2 { NoopPinnedYAxisLabels(proxy: proxy, values: scale, tint: axisInk) { "\(Int($0))" } }
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    // Press, then drag to read, as every chart does: a plain drag scrolls Today. An
                    // immediate DragGesture here took every drag that started on the card.
                    .modifier(NoopScrubGesture(
                        began: { x in pick(x, proxy: proxy, geo: geo) },
                        changed: { x in pick(x, proxy: proxy, geo: geo) },
                        ended: { noopWithAnimation(NoopMotion.fade) { selected = nil } },
                        fallback: LongPressGesture(minimumDuration: 0.14, maximumDistance: 14)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                guard case .second(true, let drag?) = value else { return }
                                pick(drag.location.x, proxy: proxy, geo: geo)
                            }
                            .onEnded { _ in noopWithAnimation(NoopMotion.fade) { selected = nil } }))
            }
        }
        .sensoryFeedback(.selection, trigger: selectedPoint?.time) { _, _ in MainActor.assumeIsolated { NoopHaptics.tickDue() } }
        }
        .noopChartZoom()
        .noopChartVoice(String(localized: "Heart rate")) {
            let bpm: (Double) -> String = { String(localized: "\(Int($0.rounded())) bpm") }
            return NoopChartVoice(title: String(localized: "Heart rate"), dated: points.map { ($0.time, $0.bpm) },
                                  usual: resting.map { String(localized: "Resting \(bpm($0))") }, value: bpm)
        }
    }

    /// The day's pulse in white sand, asleep in violet and training in blue.
    private func sandLine(_ kit: NoopThemeRecipe, _ domain: ClosedRange<Double>) -> some View {
        let span = max(now, start.addingTimeInterval(3600)).timeIntervalSince(start), tall = domain.upperBound - domain.lowerBound
        let at = { (t: Date) in t.timeIntervalSince(start) / span }
        let runs = NoopChartGaps.runs(points.map(\.time), minimum: 15 * 60)
        return NoopKitSandLine(points: points.indices.map { (at(points[$0].time), (points[$0].bpm - domain.lowerBound) / tall, $0 == 0 || runs[$0] != runs[$0 - 1]) },
                               parts: sessions.map { (at($0.start), at($0.end), kit.tones.move) } + (sleep.map { [(at($0.start), at($0.end), kit.tones.night)] } ?? []))
    }

    private func pick(_ x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        guard let frame = proxy.plotFrame else { return }
        guard let date: Date = proxy.value(atX: x - geo[frame].origin.x) else { return }
        let dates = points.map(\.time)
        selectedGap = NoopChartGaps.inGap(date, among: dates, limit: NoopChartGaps.threshold(dates, minimum: 15 * 60),
                                          reach: proxy.noopGapReach)
        selected = date
    }

    private func stressRow(_ open: @escaping () -> Void) -> some View {
        let current = stress.last(where: { $0.level != nil })?.level
        let highHalfHours = stress.filter { ($0.level ?? 0) >= DaytimeStress.highBandFloor }.count
        return Button(action: open) {
            HStack(spacing: 8) {
                if kit?.dotted != true {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(LinearGradient(colors: [NoopStressPalette.low, NoopStressPalette.medium, NoopStressPalette.high],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 18, height: 6)
                }
                Text("Stress").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                // A past day has no "now".
                if until == nil, let current, kit?.spaced != true {
                    Text("\(NoopStressPalette.name(current)) now").noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopStressPalette.word(current))
                }
                if highHalfHours > 0 {
                    Text("· high for about \(NoopRestRecord.duration(Double(highHalfHours * 30)))")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 4)
                if let kit, kit.spaced, until == nil, let current {
                    NoopKitVerdict(text: String(localized: "\(NoopStressPalette.name(current).noopLocalized) now"), color: kit.said(NoopStressPalette.color(current)))
                }
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .padding(.top, 2)
    }

    @ChartContentBuilder
    private func band(from: Date, to: Date, tint: Color, symbol: String) -> some ChartContent {
        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to),
                      yStart: .value("Floor", yDomain.lowerBound), yEnd: .value("Top", yDomain.upperBound))
            .foregroundStyle(LinearGradient(colors: [tint.opacity(kit?.dotted == true ? 0 : 0.22), tint.opacity(kit?.dotted == true ? 0 : 0.04)], startPoint: .top, endPoint: .bottom))
        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to),
                      yStart: .value("Edge", yDomain.upperBound - (yDomain.upperBound - yDomain.lowerBound) * 0.012),
                      yEnd: .value("Top", yDomain.upperBound))
            .foregroundStyle(tint.opacity(kit?.dotted == true ? 0 : 0.9))
            .annotation(position: .top, alignment: .center, spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint == NoopHTMLColor.night ? NoopHTMLColor.nightLight : tint)
            }
    }

    private var stats: some View {
        let items: [(String, String, String?)] = [
            (String(localized: "Resting"), resting.map { "\(Int($0.rounded()))" } ?? "\u{2014}", nil),
            (String(localized: "Asleep low"), sleepLow.map { "\(Int($0.rounded()))" } ?? "\u{2014}", nil),
            (String(localized: "Peak"), peak.map { "\(Int($0.bpm.rounded()))" } ?? "\u{2014}",
             peak.map { AppClock.hourMinuteFormatter().string(from: $0.time) }),
        ]
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in
                VStack(alignment: .leading, spacing: 2) {
                    if kit?.dotted != true { Text(item.0).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy) }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(item.1).noopCardFont(.outfit(kit?.dotted == true ? 26 : NoopType.title3, weight: kit?.dotted == true ? .light : .regular)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                        Text(item.2 ?? "bpm".noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                    }
                    // In dots the figure comes first, as in the cards around it.
                    if kit?.dotted == true { Text(item.0).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if i < items.count - 1, kit?.dotted != true {
                    Rectangle().fill(NoopHTMLColor.border).frame(width: 0.5, height: 28).padding(.trailing, 10)
                }
            }
        }
    }
}
#endif

/// When the strap sat on the charger off the wrist, from its banked events. The pack's CONNECTED→REMOVED
/// and the CHARGING_ON→OFF pulses inside it (about every 7 minutes) merge into one span. A span counts only
/// when a WRIST_OFF→WRIST_ON stretch overlaps it, so a pack worn on the wrist never marks a gap.
enum NoopChargeSpans {
    static func offWrist(edges: [(ts: Int, kind: String)], until: Int) -> [NoopDayRecord.Span] {
        func pairs(on: String, off: String) -> [(Int, Int)] {
            var out: [(Int, Int)] = [], open: Int?
            for e in edges {
                if e.kind.hasPrefix(on) { open = open ?? e.ts }
                else if e.kind.hasPrefix(off), let s = open { out.append((s, e.ts)); open = nil }
            }
            if let s = open { out.append((s, until)) }
            return out
        }
        var merged: [(Int, Int)] = []
        for s in (pairs(on: "BATTERY_PACK_CONNECTED", off: "BATTERY_PACK_REMOVED")
                  + pairs(on: "CHARGING_ON", off: "CHARGING_OFF")).sorted(by: { $0.0 < $1.0 }) {
            if let last = merged.last, s.0 <= last.1 + 600 { merged[merged.count - 1].1 = max(last.1, s.1) }
            else { merged.append(s) }
        }
        let wristOff = pairs(on: "WRIST_OFF", off: "WRIST_ON")
        return merged.filter { c in wristOff.contains { $0.0 <= c.1 && $0.1 >= c.0 } }
            .map { NoopDayRecord.Span(start: Date(timeIntervalSince1970: TimeInterval($0.0)), end: Date(timeIntervalSince1970: TimeInterval($0.1))) }
    }
}
