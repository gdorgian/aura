#if os(iOS)
import Charts
import StrandAnalytics
import SwiftUI
import WhoopStore

/// Energy (19 Dec 2026): the waking day's battery from `EnergyLevel`, fed from Today's own record so it cannot
/// disagree with Your day, Stress or the Bedtime tile. A Today card; its sheet is the one Energy sheet (`.energy`).
enum NoopEnergyLevel {
    /// The day's Energy, or nil without a measured wake and this cycle's own morning Charge (never an older one).
    @MainActor
    static func make(record r: NoopDayRecord, charge: Double?, naps: [EnergyLevel.Span], restingHR: Double?, maxHR: Double,
                     female: Bool, now: Date) -> EnergyLevel.Day? {
        guard let wake = r.ribbonSleep?.end, wake < now, let charge, let restingHR else { return nil }
        return EnergyLevel.day(EnergyLevel.Input(
            wake: wake, now: now, bedtime: bedtime(after: wake, record: r, now: now), morningCharge: charge,
            restingHR: restingHR, maxHR: maxHR, female: female,
            heart: r.ribbonPoints.filter { $0.time >= wake }.map { EnergyLevel.HeartPoint(time: $0.time, bpm: $0.bpm) },
            stress: r.stressTimeline.map { EnergyLevel.StressPoint(time: $0.time, level: $0.level, masked: $0.masked) },
            sessions: r.ribbonSessions.map { EnergyLevel.Session(start: $0.start, end: $0.end, sport: $0.sport) },
            naps: naps, caffeineLead: TimeInterval(LogTimeline.lateCaffeineLead * 60)))
    }

    /// What last night means for the hours after it; nil without a night of this day.
    @MainActor
    static func ahead(record r: NoopDayRecord, naps: [EnergyLevel.Span], now: Date) -> DayAhead? {
        guard let wake = r.ribbonSleep?.end, wake < now, let night = r.rest.current else { return nil }
        // The base need: the night's own also carries debt and strain, which would call eight hours a short night.
        let need = r.rest.needMin
        guard need > 0 else { return nil }
        var usualWake: Date?, usualBed: Date?
        // The body clock needs a few nights to read, and a jet lag plan is moving it.
        if let advice = NoopTodayTileSheet.advice(day: r), !advice.jetLag, advice.nights.count >= 3,
           let up = LogTimeline.usualMinute(advice.nights.map { NoopTodayTileSheet.minuteOfDay($0.end) }),
           let down = LogTimeline.usualMinute(advice.nights.map { NoopTodayTileSheet.minuteOfDay($0.start) }) {
            usualWake = Calendar.current.date(bySettingHour: up / 60, minute: up % 60, second: 0, of: wake)
            usualBed = usualWake?.addingTimeInterval(TimeInterval((down - up + 1440) % 1440 * 60))
        }
        return DayAhead(wake: wake, asleepMin: night.asleepMin, needMin: need,
                        nappedMin: naps.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60 },
                        bedtime: bedtime(after: wake, record: r, now: now), usualWake: usualWake, usualBed: usualBed, now: now)
    }

    /// The Bedtime tile's time, as the first such clock time after waking.
    @MainActor
    private static func bedtime(after wake: Date, record: NoopDayRecord, now: Date) -> Date? {
        // Only tonight has an alarm: a day gone by keeps its own bedtime.
        let alarm = Calendar.current.isDateInToday(now) ? AppModel.shared?.nextWakeAlarm : nil
        guard let plan = NoopTodayTileSheet.bedtimePlan(day: record, alarm: alarm, now: now) else { return nil }
        let cal = Calendar.current
        guard var bed = cal.date(byAdding: .minute, value: plan.bed, to: cal.startOfDay(for: wake)) else { return nil }
        if bed < wake.addingTimeInterval(4 * 3600) { bed = cal.date(byAdding: .day, value: 1, to: bed) ?? bed }
        return bed
    }

    #if DEBUG
    /// `--aura-energy-demo`: a made-up day for the simulator: woke 9 h ago at 74, a run, a tense stretch, the strap
    /// off for 40 min, a nap, and bedtime 6 h ahead.
    static func demo(now: Date) -> EnergyLevel.Day {
        let wake = now.addingTimeInterval(-9 * 3600)
        func at(_ h: Double) -> Date { wake.addingTimeInterval(h * 3600) }
        let heart = stride(from: 0.0, to: 9, by: 1.0 / 12).compactMap { h -> EnergyLevel.HeartPoint? in
            if h >= 4.3 && h < 5 { return nil }
            return EnergyLevel.HeartPoint(time: at(h), bpm: h >= 1.5 && h < 2.3 ? 158 : 68 + 4 * sin(h * 2))
        }
        let stress = stride(from: 0.25, to: 9, by: 0.5).map { h in
            EnergyLevel.StressPoint(time: at(h), level: h >= 1.5 && h < 2.3 ? nil : h >= 2.5 && h < 4 ? 2.5 : h >= 7.5 ? 1.3 : 1.7,
                                    masked: h >= 1.5 && h < 2.3)
        }
        return EnergyLevel.day(EnergyLevel.Input(
            wake: wake, now: now, bedtime: now.addingTimeInterval(6 * 3600), morningCharge: 74,
            restingHR: 54, maxHR: 186, female: false, heart: heart, stress: stress,
            sessions: [EnergyLevel.Session(start: at(1.5), end: at(2.3), sport: "Running")],
            naps: [EnergyLevel.Span(start: at(6), end: at(6.5))], caffeineLead: 8 * 3600))
    }
    #endif

    /// The same bands as Charge: high from 67, low under 34.
    static func color(_ level: Double) -> Color {
        level >= 67 ? NoopHTMLColor.green : level >= 34 ? NoopHTMLColor.warm : NoopHTMLColor.red
    }

    static func shown(_ level: Double) -> String { Int(level.rounded()).formatted() }

    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
}

/// Today's Energy card: the level now, where it heads by bedtime, and the day so far as a small line.
struct NoopEnergyLevelCard: View {
    let day: EnergyLevel.Day?
    let open: () -> Void
    @Environment(\.noopOutline) private var outline

    var body: some View {
        let tone = day.map { NoopEnergyLevel.color($0.now) } ?? NoopHTMLColor.green
        Group {
            if outline { NoopOutlineEnergy(day: day) } else { plain(tone) }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(tint: tone))
        .noopPressableCard { if day != nil { open() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Energy"))
        .accessibilityValue(day.map { d in
            d.asOf.map { Text(verbatim: "\(NoopEnergyLevel.shown(d.now)), ") + Text("as of \(NoopEnergyLevel.clock($0))") }
                ?? Text(verbatim: NoopEnergyLevel.shown(d.now))
        } ?? Text(verbatim: "—"))
        .noopAudioGraph { NoopEnergyLevelChart.voice(day) }
    }

    private func plain(_ tone: Color) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: "bolt.fill").font(.system(size: NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(tone)
                    .frame(width: 28, height: 28).background(tone.opacity(0.16), in: Circle())
                Text("Energy").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                NoopChevron()
            }
            if let day {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(verbatim: NoopEnergyLevel.shown(day.now))
                        .noopCardFont(.outfit(NoopType.title2, weight: .light)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                    Group {
                        // A held level says when it was last measured, never "now" (audit 2026-12-19, A14.2).
                        if let at = day.asOf { Text("as of \(NoopEnergyLevel.clock(at))") } else { Text("now") }
                    }
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardCopy)
                    Spacer()
                    if let bed = day.atBedtime, let at = day.bedtime {
                        Text("About \(NoopEnergyLevel.shown(bed)) at \(at.formatted(date: .omitted, time: .shortened))")
                            .noopCardFont(.sans(NoopType.caption)).monospacedDigit().foregroundStyle(.noopCardCopy)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                NoopEnergyLevelChart(day: day, compact: true).frame(height: 44)
            } else {
                Text("Energy starts each morning from your Charge, once Aura has read your night.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardCopy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The day's line: measured runs solid, the strap-off gaps left open, the way to bedtime dashed. The full chart
/// adds naps as refills, sessions, the caffeine cut-off, the wind-down and the clock axis.
struct NoopEnergyLevelChart: View {
    let day: EnergyLevel.Day
    var compact = false
    /// How the wearer said they felt (`FeltEnergy`), drawn as dots on the same axis.
    var felt: [FeltEnergy.Point] = []
    @Environment(\.noopOutline) private var outline

    var body: some View {
        let tone = NoopEnergyLevel.color(day.now)
        // Outline's line has the colour of the level at every height, as on its Today card.
        let outline = outline && !compact, line = outline ? AnyShapeStyle(NoopOutlineEnergyRing.levels) : AnyShapeStyle(tone)
        let end = day.projection.last?.time ?? day.runs.last?.last?.time ?? day.wake
        Chart {
            if !compact {
                ForEach(Array(day.changes.enumerated()), id: \.offset) { _, c in
                    if c.cause == .nap || c.cause == .session {
                        RectangleMark(xStart: .value("From", c.start), xEnd: .value("To", c.end), yStart: .value("Low", 0), yEnd: .value("High", 100))
                            .foregroundStyle((c.cause == .nap ? NoopHTMLColor.green : NoopHTMLColor.amber).opacity(0.14))
                    }
                }
                if let cut = day.caffeineCutoff, cut > day.wake {
                    RuleMark(x: .value("Caffeine cut-off", cut))
                        .foregroundStyle(NoopHTMLColor.warm.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                if let wind = day.windDown, wind > day.wake {
                    RuleMark(x: .value("Wind-down", wind))
                        .foregroundStyle(NoopHTMLColor.night.opacity(0.8)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            ForEach(Array(day.runs.enumerated()), id: \.offset) { i, run in
                ForEach(Array(run.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("Time", p.time), yStart: .value("Low", 0), yEnd: .value("Energy", p.level),
                             series: .value("Run", "area\(i)"))
                        .foregroundStyle(LinearGradient(colors: [tone.opacity(0.28), tone.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", p.time), y: .value("Energy", p.level), series: .value("Run", "line\(i)"))
                        .foregroundStyle(line).lineStyle(StrokeStyle(lineWidth: compact ? 1.5 : outline ? 2.5 : 2, lineCap: .round)).alignsMarkStylesWithPlotArea(outline)
                }
            }
            ForEach(Array(day.projection.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Time", p.time), y: .value("Energy", p.level), series: .value("Run", "ahead"))
                    .foregroundStyle(tone.opacity(0.55)).lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
            }
            if let last = day.runs.last?.last {
                PointMark(x: .value("Time", last.time), y: .value("Energy", last.level))
                    .foregroundStyle(tone).symbolSize(compact ? 24 : 40)
            }
            ForEach(Array(felt.enumerated()), id: \.offset) { _, p in
                PointMark(x: .value("Time", p.time), y: .value("Felt", FeltEnergy.level(p.score)))
                    .symbol(.circle).symbolSize(28).foregroundStyle(NoopHTMLColor.ink)
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: day.wake...max(end, day.wake.addingTimeInterval(3600)))
        .chartXAxis(compact ? .hidden : .automatic)
        .chartYAxis {
            if !compact {
                AxisMarks(values: [0, 50, 100]) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel().foregroundStyle(.noopCardFaint)
                }
            }
        }
        .noopChartVoice(String(localized: "Energy")) { Self.voice(day) }
        // The card says its own level, and carries the audio graph itself.
        .accessibilityHidden(compact)
    }

    /// The measured part of the day; where it heads by bedtime is a sentence of its own beside the chart.
    static func voice(_ day: EnergyLevel.Day?) -> NoopChartVoice {
        NoopChartVoice(title: String(localized: "Energy"), dated: day?.runs.flatMap { $0 }.map { ($0.time, $0.level) } ?? [],
                       value: NoopEnergyLevel.shown)
    }
}

/// The Energy sheet's top (one sheet for Energy and Calories): the level now, the curve from
/// wake to bedtime and "How do you feel now?". `NoopVerifiedEnergyScreen` draws it above the day's calories.
struct NoopEnergyLevelNow: View {
    let day: EnergyLevel.Day?
    /// Today's alone: when grogginess lifts, and a nap after a short night.
    var ahead: DayAhead?
    /// False for a past day: "now" belongs to today only.
    var canLog = true

    @Environment(Repository.self) private var repo
    @State private var felt: [FeltEnergy.Point] = []
    /// The newest answer from this sheet; while it can still be corrected, its step shows chosen.
    @State private var lastRow: LogEntryRow?
    @State private var logged = 0
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopGlows) private var glows

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            if let day { content(day) } else {
                if neon != nil {
                    NoopNeonPageRing(figure: "—", caption: String(localized: "Energy"), ring: .page(nil, NoopNeonHues.energy))
                } else if outline {
                    NoopOutlineEnergyRing(day: nil)
                } else if glows {
                    NoopGlowPageDial(topic: .energy, figure: "—", caption: String(localized: "Energy"), fill: nil)
                }
                Text("Energy starts each morning from your Charge, once Aura has read your night.")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(.noopCardCopy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .noopFrontTask(id: day?.wake) { await loadFelt() }
    }

    private func loadFelt() async {
        guard let day else { return }
        let from = Repository.localDayKey(day.wake)
        let to = Repository.localDayKey(day.wake.addingTimeInterval(86_400))
        let rows = await repo.feltEnergy(from: from, to: to)
        let now = Date()
        felt = FeltEnergy.points(rows).filter { $0.time >= day.wake && $0.time <= now }
        lastRow = FeltEnergy.lastSheetRow(rows)
    }

    private func log(_ score: Int) {
        Task {
            let row = await repo.logFeltEnergyNow(day: NoopCycleDay.today(repo), score: score)
            if row != nil { logged += 1 }
            await loadFelt()
        }
    }

    /// The step shown chosen: the last answer, while a tap still corrects it.
    private var chosen: Int? {
        guard let lastRow, FeltEnergy.isCorrectable(lastRow, now: Int(Date().timeIntervalSince1970)) else { return nil }
        return lastRow.amount.map { Int($0.rounded()) }
    }

    private var feelRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(String(localized: "How do you feel now?"))
            HStack(spacing: NoopSpace.xs) {
                ForEach(Array(FeltEnergy.scale), id: \.self) { v in
                    NoopChip(title: "\(v)", isOn: chosen == v, size: .medium) { log(v) }
                        .accessibilityLabel(FeltEnergy.label(v))
                }
            }
            Group {
                if let chosen, let at = lastRow?.start {
                    Text("\(FeltEnergy.label(chosen)), logged at \(NoopEnergyLevel.clock(Date(timeIntervalSince1970: TimeInterval(at))))")
                } else {
                    Text("1 is drained, 5 is full of energy. Each answer shows as a dot on the curve.")
                }
            }
            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardCopy)
            .fixedSize(horizontal: false, vertical: true)
        }
        .sensoryFeedback(.success, trigger: logged)
    }

    @ViewBuilder private func content(_ day: EnergyLevel.Day) -> some View {
        let tone = NoopEnergyLevel.color(day.now)
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            if neon != nil {
                NoopNeonPageRing(figure: NoopEnergyLevel.shown(day.now), value: day.now, caption: String(localized: "Energy"),
                                 line: ([String(localized: "of 100")] + (day.asOf.map { [String(localized: "as of \(NoopEnergyLevel.clock($0))")] } ?? [])).joined(separator: " · "),
                                 ring: .page(day.now / 100, NoopNeonHues.energy))
                    .padding(.bottom, NoopSpace.m)
            } else if outline {
                NoopOutlineEnergyRing(day: day)
            } else if glows {
                NoopGlowPageDial(topic: .energy, figure: NoopEnergyLevel.shown(day.now), caption: String(localized: "Energy"),
                                 line: ([String(localized: "of 100")] + (day.asOf.map { [String(localized: "as of \(NoopEnergyLevel.clock($0))")] } ?? [])).joined(separator: " · "),
                                 fill: day.now / 100, color: tone, mark: canLog && day.asOf == nil ? NoopGlowColor.now : nil)
                    .padding(.bottom, NoopSpace.m)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(verbatim: NoopEnergyLevel.shown(day.now))
                        .noopCardFont(.outfit200(NoopType.title2 * 2)).tracking(-2).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                    Text("of 100").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(tone)
                    if let at = day.asOf {
                        Text("as of \(NoopEnergyLevel.clock(at))").noopCardFont(.sans(NoopType.footnote)).foregroundStyle(.noopCardCopy)
                    }
                }
            }
            Text("Started at \(NoopEnergyLevel.shown(day.start)) when you woke at \(NoopEnergyLevel.clock(day.wake)).")
                .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(.noopCardCopy)
            if let bed = day.atBedtime, let at = day.bedtime {
                Text("At this pace, about \(NoopEnergyLevel.shown(bed)) by bedtime at \(NoopEnergyLevel.clock(at)).")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(.noopCardCopy)
            }
            if let ahead { morning(ahead) }
        }
        .noopOutlineTop()
        .accessibilityElement(children: .combine)

        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopEnergyLevelChart(day: day, felt: felt).frame(height: 200)
            HStack(spacing: NoopSpace.m) {
                if let cut = day.caffeineCutoff { marker(String(localized: "Caffeine cut-off"), NoopEnergyLevel.clock(cut), NoopHTMLColor.warm) }
                if let wind = day.windDown { marker(String(localized: "Wind-down"), NoopEnergyLevel.clock(wind), NoopHTMLColor.night) }
                if !felt.isEmpty {
                    HStack(spacing: NoopSpace.xxs) {
                        Circle().fill(NoopHTMLColor.ink).frame(width: 6, height: 6)
                        Text("How you felt").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardCopy)
                    }
                }
            }
        }
        .padding(NoopSpace.cardPadding)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

        if let rhythm = ahead?.rhythm { NoopEnergyRhythmRow(rhythm: rhythm) }
        if canLog { feelRow }
    }

    /// Grogginess is said for the first hours only; the nap until it would come too late.
    @ViewBuilder private func morning(_ ahead: DayAhead) -> some View {
        let now = Date()
        Group {
            if now < ahead.groggyUntil.addingTimeInterval(2 * 3600) {
                Text("Grogginess after waking usually lifts by about \(NoopEnergyLevel.clock(ahead.groggyUntil)).")
            }
            if let nap = ahead.nap, now < nap.latest {
                let latest = NoopEnergyLevel.clock(nap.latest)
                if let at = nap.at, at > now {
                    Text("Short night. A 10 to 20 minute nap around \(NoopEnergyLevel.clock(at)) can help you stay alert. After \(latest) it can cost you sleep tonight.")
                } else {
                    Text("Short night. A 10 to 20 minute nap now can help you stay alert. After \(latest) it can cost you sleep tonight.")
                }
            }
        }
        .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(.noopCardCopy)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func marker(_ title: String, _ time: String, _ color: Color) -> some View {
        HStack(spacing: NoopSpace.xxs) {
            Capsule().fill(color).frame(width: 10, height: 2)
            Text(verbatim: "\(title) \(time)").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardCopy)
        }
    }
}

/// The Energy sheet's end, under the day's calories: what moved the level, a session with its own calories beside
/// its Energy ("Running · 520 kcal · −34"), then how Energy works.
struct NoopEnergyLevelMoves: View {
    let day: EnergyLevel.Day?
    /// The day's sessions with their calories (`NoopDayRecord.ribbonSessions`), matched to a change by its span.
    let sessions: [NoopDayRecord.Session]

    var body: some View {
        if let day {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if !day.changes.isEmpty {
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopSectionLabel("What moved it")
                        VStack(spacing: 0) {
                            ForEach(Array(day.changes.enumerated()), id: \.offset) { i, c in
                                if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                                row(c)
                            }
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    }
                }
                NoopMethodNote(text: "Energy starts each morning at your Charge. Time awake drains it along sleep pressure, workouts by their heart-rate load and stress while you are still; naps and calm stretches refill it. When no heart rate comes in, it holds. The dashed line keeps today's pace to bedtime. Caffeine counts as late from 8 hours before bedtime; wind-down starts an hour before it.", method: .energy)
            }
        }
    }

    private func row(_ c: EnergyLevel.Change) -> some View {
        let (symbol, title): (String, String) = switch c.cause {
        case .awake: ("sun.max.fill", String(localized: "Time awake"))
        case .session: ("figure.run", (c.sport ?? "Workout").noopLocalized)
        case .moving: ("figure.walk", String(localized: "Moving about"))
        case .stress: ("gauge.with.dots.needle.67percent", String(localized: "Stress while still"))
        case .rest: ("leaf.fill", String(localized: "Calm stretches"))
        case .nap: ("moon.zzz.fill", String(localized: "Nap"))
        }
        let kcal = c.cause == .session ? sessions.first { $0.start == c.start && $0.end == c.end }?.kcal : nil
        let up = c.amount > 0
        return HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol).font(.system(size: NoopType.caption, weight: .semibold))
                .foregroundStyle(up ? NoopHTMLColor.green : NoopHTMLColor.copy).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                if c.cause == .session || c.cause == .nap {
                    Text(verbatim: "\(NoopEnergyLevel.clock(c.start)) – \(NoopEnergyLevel.clock(c.end))").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                }
            }
            Spacer()
            if let kcal, kcal > 0 {
                Text("\(Int(kcal.rounded()).formatted()) kcal").noopCardFont(.sans(NoopType.footnote)).monospacedDigit()
                    .foregroundStyle(.noopCardCopy)
            }
            Text(verbatim: Int(c.amount.rounded()).formatted(.number.sign(strategy: .always())))
                .noopCardFont(.sans(NoopType.body, weight: .semibold)).monospacedDigit()
                .foregroundStyle(up ? NoopHTMLColor.green : NoopHTMLColor.ink)
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }
}
#endif
