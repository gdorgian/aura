#if os(iOS)
import Charts
import Combine
import StrandAnalytics
import StrandDesign
import SwiftUI
import WhoopProtocol
import WhoopStore

/// Stress on the shared 0–3 scale: low under 1, medium under 2, high from 2 (`DaytimeStress.highBandFloor`).
enum NoopStressPalette {
    /// The theme's own, for one that colours stress itself.
    private static var own: NoopThemeRecipe.Stress? { NoopHeroFamily.current.recipe?.stress }
    private static let aura = (low: Color(hex: 0x5B9BE0), medium: Color(hex: 0x5FCF9A), high: Color(hex: 0xF2A65C))
    static var low: Color { own.map { Color(hex: $0.low) } ?? aura.low }
    static var medium: Color { own.map { Color(hex: $0.medium) } ?? aura.medium }
    static var high: Color { own.map { Color(hex: $0.high) } ?? aura.high }
    /// The night and a workout behind the day's stress. In such a theme they are the ones of its other charts.
    static var asleep: Color { own == nil ? NoopHTMLColor.night : NoopGlowTopic.night.bright(NoopHeroFamily.current.recipe) }
    static var workout: Color { own == nil ? NoopHTMLColor.warm : NoopGlowTopic.move.bright(NoopHeroFamily.current.recipe) }

    static func color(_ level: Double) -> Color {
        level >= DaytimeStress.highBandFloor ? high : level >= 1 ? medium : low
    }

    /// `color`, with the theme read once: for a chart that asks for every bar.
    static var scale: (Double) -> Color {
        let (low, medium, high) = (low, medium, high)
        return { $0 >= DaytimeStress.highBandFloor ? high : $0 >= 1 ? medium : low }
    }

    /// The band's name in its colour. A theme with colours of its own keeps High white, too near its buttons' colour.
    static func word(_ level: Double) -> Color {
        own != nil && level >= DaytimeStress.highBandFloor ? NoopHTMLColor.ink : color(level)
    }

    /// The level as a one-decimal figure, cut rather than rounded so 1.97 shows 1.9, not a
    /// 2.0 that would sit in a different band from its own name.
    static func shown(_ level: Double) -> Double { (level * 10).rounded(.down) / 10 }

    static func name(_ level: Double) -> String {
        level >= DaytimeStress.highBandFloor ? "High" : level >= 1 ? "Medium" : "Low"
    }
}

/// Minutes in each band, from non-overlapping scored hours (each one a full hour).
struct NoopStressBands: Equatable {
    var low = 0, medium = 0, high = 0, moving = 0
    var scored: Int { low + medium + high }

    init() {}
    init(hours: [(level: Double?, masked: Bool)]) {
        for h in hours {
            if let l = h.level {
                if l >= DaytimeStress.highBandFloor { high += 60 } else if l >= 1 { medium += 60 } else { low += 60 }
            } else if h.masked { moving += 60 }
        }
    }
}

/// One day of stress, as the page draws it: the half-step curve, the scored hours, the night and the
/// sessions that fell in it. Today's comes from Today's own record; earlier days are scored here.
struct NoopStressDay {
    let start: Date
    let end: Date
    let timeline: [(time: Date, level: Double?, masked: Bool)]
    let hours: [(start: Date, level: Double?, masked: Bool)]
    let sleep: (start: Date, end: Date)?
    let sessions: [(start: Date, end: Date, sport: String)]
    let personal: Bool
    let isToday: Bool

    var bands: NoopStressBands { NoopStressBands(hours: hours.map { ($0.level, $0.masked) }) }

    /// The hours inside the night, or outside it.
    func bands(asleep: Bool) -> NoopStressBands {
        guard let sleep else { return asleep ? NoopStressBands() : bands }
        return NoopStressBands(hours: hours.filter { h in
            let mid = h.start.addingTimeInterval(TimeInterval(DaytimeStress.bucketSeconds / 2))
            return (mid >= sleep.start && mid < sleep.end) == asleep
        }.map { ($0.level, $0.masked) })
    }

    var average: Double? {
        let l = hours.compactMap(\.level)
        return l.isEmpty ? nil : l.reduce(0, +) / Double(l.count)
    }

    /// Mean of the scored hours inside the night, or outside it.
    func average(asleep: Bool) -> Double? {
        guard let sleep else { return asleep ? nil : average }
        let l = hours.filter { h in
            let mid = h.start.addingTimeInterval(TimeInterval(DaytimeStress.bucketSeconds / 2))
            return (mid >= sleep.start && mid < sleep.end) == asleep
        }.compactMap(\.level)
        return l.isEmpty ? nil : l.reduce(0, +) / Double(l.count)
    }

    var latest: (time: Date, level: Double)? {
        timeline.last(where: { $0.level != nil }).map { ($0.time, $0.level!) }
    }

    /// The level the gauge shows: the latest reading today, the day's average before it.
    var shown: Double? { (isToday ? latest?.level : average).map(NoopStressPalette.shown) }
}

/// One day of stress as it is kept on disk (`DayResultStore`).
struct NoopStoredStressDay: Codable {
    struct Point: Codable { let t: Double; let level: Double?; let masked: Bool }
    struct Session: Codable { let start: Double; let end: Double; let sport: String }
    let start: Double
    let end: Double
    let timeline: [Point]
    let hours: [Point]
    let sleepStart: Double?
    let sleepEnd: Double?
    let sessions: [Session]
    let personal: Bool

    init(_ d: NoopStressDay) {
        start = d.start.timeIntervalSince1970
        end = d.end.timeIntervalSince1970
        timeline = d.timeline.map { Point(t: $0.time.timeIntervalSince1970, level: $0.level, masked: $0.masked) }
        hours = d.hours.map { Point(t: $0.start.timeIntervalSince1970, level: $0.level, masked: $0.masked) }
        sleepStart = d.sleep?.start.timeIntervalSince1970
        sleepEnd = d.sleep?.end.timeIntervalSince1970
        sessions = d.sessions.map { Session(start: $0.start.timeIntervalSince1970, end: $0.end.timeIntervalSince1970, sport: $0.sport) }
        personal = d.personal
    }

    var day: NoopStressDay {
        func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
        let sleep: (start: Date, end: Date)? = if let sleepStart, let sleepEnd { (date(sleepStart), date(sleepEnd)) } else { nil }
        return NoopStressDay(start: date(start), end: date(end),
                             timeline: timeline.map { (date($0.t), $0.level, $0.masked) },
                             hours: hours.map { (date($0.t), $0.level, $0.masked) },
                             sleep: sleep,
                             sessions: sessions.map { (date($0.start), date($0.end), $0.sport) },
                             personal: personal, isToday: false)
    }
}

/// Finished days of stress, scored once and kept on disk. Every reader of an earlier day comes here: the
/// Stress page and its week strip, the same-weekday yardstick, the trend cards and a past day on Today.
/// A day is shown from what is kept, then checked away from the page, and scored again only when its heart
/// rate, R-R, gravity, nights or sessions changed (2 Dec 2026: each day change read 8 to 11 s of rows).
@MainActor
enum NoopStressDays {
    private static let store = DayResultStore<NoopStoredStressDay>(name: "stress-day", version: 1)
    private static var inFlight: [String: Task<(day: NoopStressDay?, changed: Bool), Never>] = [:]
    /// The raw-change check and the refresh each day was last validated under. While no row of the day
    /// changed after that check and the refresh holds, nothing it is made from can have changed, and the
    /// check costs nothing. A live strap's rows touch today only, so an earlier day stays vouched for.
    private static var checked: [String: (seq: Int, refresh: Int)] = [:]

    /// What is kept for the day starting at `start`: nil when it was never scored, `.some(nil)` when it was
    /// and had too little to show.
    static func kept(_ start: Date) -> NoopStressDay?? {
        store.entry(Repository.localDayKey(start)).map { $0.value?.day }
    }

    /// What is kept for the day starting at `start` when it is already in memory, with no read of its file.
    static func held(_ start: Date) -> NoopStressDay?? {
        store.inMemory(Repository.localDayKey(start)).map { $0.value?.day }
    }

    /// Reads what is kept for these days away from the main thread, so `kept` finds it in memory.
    static func preload(_ starts: [Date]) async {
        await store.preload(starts.map(Repository.localDayKey))
    }

    /// The day starting at `start`, from what is kept while that still holds, else scored now and kept.
    /// `changed` is false when the kept day stands, so a page that already shows it need not draw again.
    static func refresh(_ start: Date, repo: Repository) async -> (day: NoopStressDay?, changed: Bool) {
        let key = Repository.localDayKey(start)
        if let running = inFlight[key] { return await running.value }
        let task = Task { @MainActor in await check(start, key: key, repo: repo) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    private static func check(_ start: Date, key: String, repo: Repository) async -> (day: NoopStressDay?, changed: Bool) {
        let calendar = Calendar.current
        guard let end = calendar.date(byAdding: .day, value: 1, to: start).map(calendar.startOfDay) else { return (nil, false) }
        #if DEBUG
        // `--noop-stress-demo`: synthetic earlier days for a sim check, where the demo seed has no raw heart rate.
        if ProcessInfo.processInfo.arguments.contains("--noop-stress-demo") {
            let back = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: Date())).day ?? 1
            return (NoopStressHistory.demoDay(back: back, start: start, end: end), true)
        }
        #endif
        await store.preload([key])
        let kept = store.entry(key)
        let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970) - 1
        let stamp = await repo.rawChangeSeq().map { (seq: $0, refresh: repo.refreshSeq) }
        if let kept, let last = checked[key], last.refresh == repo.refreshSeq,
           !repo.rawChanged(from: from, to: to, since: last.seq) { return (kept.value?.day, false) }

        let back = max(0, calendar.dateComponents([.day], from: start, to: Date()).day ?? 0)
        let nights = await repo.allSleepSessions(days: back + 3)
            .filter { $0.endTs >= from && $0.effectiveStartTs <= to }
        // Start, end and sport only: no heart rate is read for them.
        let workouts = await repo.workoutRows(days: back + 2, reconcileHrCap: 0).filter { $0.endTs > from && $0.startTs < to }
        let tz = TimeZone.current.secondsFromGMT(for: start)
        let streams = await repo.dayStreamFingerprintUnion(from: from, to: to)
        let token = "\(tz)|\(streams)|"
            + nights.map { "\($0.effectiveStartTs)-\($0.endTs)" }.joined(separator: ",") + "|"
            + workouts.map { "\($0.startTs)-\($0.endTs)-\($0.sport)" }.joined(separator: ",")
        if let kept, kept.token == token {
            checked[key] = stamp
            return (kept.value?.day, false)
        }

        let day = await NoopPerf.time("stress.score") {
            await score(start: start, end: end, tz: tz, nights: nights, workouts: workouts, repo: repo)
        }
        // Nothing to show is kept too, under its token: a late offload moves the token and asks again.
        let shown = day.flatMap { $0.hours.contains(where: { $0.level != nil }) ? $0 : nil }
        store.keep(key, token: token, value: shown.map(NoopStoredStressDay.init))
        checked[key] = stamp
        return (shown, true)
    }

    /// Scores one earlier day from raw heart rate; nil when the day has too little to score.
    private static func score(start: Date, end: Date, tz: Int, nights: [CachedSleepSession], workouts: [WorkoutRow],
                              repo: Repository) async -> NoopStressDay? {
        let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970) - 1
        let hr = await repo.hrSamples(from: from, to: to, limit: 200_000)
        guard hr.count >= DaytimeStress.minHourHRSamples else { return nil }
        let rr = await repo.rrIntervals(from: from, to: to, limit: 200_000)
        let gravity = await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
        let asleep = nights.map { $0.effectiveStartTs...$0.endTs }
        let mode = await DaytimeStressMode.selected(repo: repo, startOfToday: start, personalBaseline: true)
        let personal: Bool = if case .baselineRelative = mode { true } else { false }
        let result = await Task.detached(priority: .utility) {
            DaytimeStress.analyze(hr: hr, rr: rr, gravity: gravity, tzOffsetSeconds: tz, mode: mode,
                                  includeTimeline: true, asleep: asleep)
        }.value
        // The longest night that touches the day is the one drawn, as on Today.
        let night = nights.max { ($0.endTs - $0.effectiveStartTs) < ($1.endTs - $1.effectiveStartTs) }
        let half = TimeInterval(DaytimeStress.bucketSeconds / 2)
        return NoopStressDay(
            start: start, end: end,
            timeline: result.timeline.map { (Date(timeIntervalSince1970: TimeInterval($0.startTs) + half), $0.level, $0.maskedForActivity) },
            hours: result.hours.map { (Date(timeIntervalSince1970: TimeInterval($0.startTs)), $0.level, $0.maskedForActivity) },
            sleep: night.map { (Date(timeIntervalSince1970: TimeInterval($0.effectiveStartTs)), Date(timeIntervalSince1970: TimeInterval($0.endTs))) },
            sessions: workouts.map { (Date(timeIntervalSince1970: TimeInterval($0.startTs)), Date(timeIntervalSince1970: TimeInterval($0.endTs)), $0.sport) },
            personal: personal, isToday: false)
    }

    /// For a reset of the app's data.
    static func forget() {
        checked = [:]
        store.removeAll()
    }
}

/// The earlier days the Stress page shows, for the week strip and for swiping back through days. Each comes
/// from `NoopStressDays`: what is kept shows at once, and is checked once in the life of the page.
@MainActor
@Observable
final class NoopStressHistory {
    private(set) var days: [Int: NoopStressDay] = [:]
    private(set) var empty: Set<Int> = []
    @ObservationIgnored private var loading: Set<Int> = []
    @ObservationIgnored private var checked: Set<Int> = []

    static let reach = 27

    /// Opens on what is already in memory for the strip's days, so a sheet opened again draws them in its first
    /// pass instead of a pass of their own as it rises (11 Dec 2026). Writes only: a read here would be tracked by
    /// the view that makes the sheet.
    init() {
        var days: [Int: NoopStressDay] = [:], empty: Set<Int> = []
        for back in 1...6 {
            guard let start = Self.start(back: back), let kept = NoopStressDays.held(start) else { continue }
            if let kept { days[back] = kept } else { empty.insert(back) }
        }
        if !days.isEmpty { self.days = days }
        if !empty.isEmpty { self.empty = empty }
    }

    private static func start(back: Int) -> Date? {
        let calendar = Calendar.current
        return calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: Date())).map(calendar.startOfDay)
    }

    /// Shows what is kept for these days, with no read of the database.
    func showKept(_ backs: ClosedRange<Int>) async {
        let starts = backs.filter { $0 > 0 && days[$0] == nil && !empty.contains($0) }
            .compactMap { back in Self.start(back: back).map { (back: back, start: $0) } }
        await NoopStressDays.preload(starts.map(\.start))
        // A day checked while the files were read keeps what the check found.
        for (back, start) in starts where days[back] == nil && !empty.contains(back) {
            if let kept = NoopStressDays.kept(start) { show(back, kept) }
        }
    }

    private func show(_ back: Int, _ day: NoopStressDay?) {
        if NoopAutoScroll.logsBodies { print("NoopStressHistory: show day \(back)") }
        // Each write redraws the sheet, an equal one too: only what changes is written.
        if let day {
            days[back] = day
            if empty.contains(back) { empty.remove(back) }
        } else {
            if days[back] != nil { days[back] = nil }
            if !empty.contains(back) { empty.insert(back) }
        }
    }

    /// `back`: days before today; 0 is today, which Today hands in.
    func load(_ back: Int, repo: Repository) async {
        guard back > 0, let start = Self.start(back: back) else { return }
        await showKept(back...back)
        guard !checked.contains(back), !loading.contains(back) else { return }
        loading.insert(back)
        defer { loading.remove(back) }
        let result = await NoopStressDays.refresh(start, repo: repo)
        checked.insert(back)
        NoopStressTrendStore.shared.record(back: back, day: result.day)
        if result.changed || (days[back] == nil && !empty.contains(back)) { show(back, result.day) }
    }

    /// One earlier day, scored or from what is kept; nil when the day has too little to score.
    static func score(back: Int, repo: Repository) async -> NoopStressDay? {
        guard let start = start(back: back) else { return nil }
        return await NoopStressDays.refresh(start, repo: repo).day
    }

    #if DEBUG
    static func demoDay(back: Int, start: Date, end: Date) -> NoopStressDay {
        let sleep = (start.addingTimeInterval(-1800), start.addingTimeInterval(7 * 3600))
        let walk = (start.addingTimeInterval(12 * 3600), start.addingTimeInterval(13 * 3600))
        let run = (start.addingTimeInterval(18 * 3600), start.addingTimeInterval(19 * 3600))
        let seed = Double(back) * 1.7
        let timeline: [(time: Date, level: Double?, masked: Bool)] = stride(from: start.addingTimeInterval(900), to: end, by: 1800).map { t in
            if t > walk.0 && t < walk.1 { return (t, nil, true) }
            if t > run.0 && t < run.1 { return (t, nil, true) }
            let h = t.timeIntervalSince(start) / 3600
            let asleep = t < sleep.1
            let base = asleep ? 0.45 + 0.25 * sin(h + seed) : 1.1 + 0.7 * sin(h * 0.55 + seed) + 0.35 * sin(h * 2.3 + seed)
            return (t, min(2.9, max(0.1, base + Double(back % 3) * 0.15)), false)
        }
        return NoopStressDay(start: start, end: end, timeline: timeline,
                             hours: timeline.enumerated().filter { $0.offset % 2 == 0 }.map { ($0.element.time.addingTimeInterval(-900), $0.element.level, $0.element.masked) },
                             sleep: sleep, sessions: [(run.0, run.1, "Running")], personal: true, isToday: false)
    }
    #endif
}

/// What the sheet reads beyond today's curve: the same weekday over the last four weeks, scored the
/// same way as today, and the overnight stress model (resting pulse and HRV against a 30-day normal).
@MainActor
@Observable
final class NoopStressReport {
    private(set) var typical: NoopStressBands?
    private(set) var typicalDays = 0
    private(set) var overnight: StressModel?
    private(set) var loaded = false
    /// Which build of `NoopStressOvernight` `overnight` is, so the same one is not written again.
    @ObservationIgnored private var overnightBuild: Int?

    static let weeksBack = 4

    /// Opens on today's yardstick and overnight model when they are already in memory, so a sheet opened again
    /// draws them in its first pass instead of a pass of their own as it rises (11 Dec 2026). Writes only: a read
    /// here would be tracked by the view that makes the sheet.
    init() {
        let kept = Self.starts(Date()).map(NoopStressDays.held)
        if kept.allSatisfy({ $0 != nil }) {
            let next = Self.typical(kept.map { $0 ?? nil })
            if next.bands != nil { typical = next.bands }
            if next.days != 0 { typicalDays = next.days }
            loaded = true
        }
        if let held = NoopStressOvernight.held() {
            if held.model != nil { overnight = held.model }
            overnightBuild = held.build
        }
    }

    /// The same weekday as `day` over the four weeks before it.
    fileprivate static func starts(_ day: Date) -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: day)
        return (1...weeksBack).compactMap {
            calendar.date(byAdding: .day, value: -7 * $0, to: today).map(calendar.startOfDay)
        }
    }

    /// `day`: the day being compared; its weekday over the four weeks before it. Each of those days is the
    /// one its own page shows (`NoopStressDays`), so what is kept shows at once.
    func load(repo: Repository, day: Date = Date()) async {
        let calendar = Calendar.current
        let starts = Self.starts(day)
        await NoopStressDays.preload(starts)
        if Task.isCancelled { return }
        let kept = starts.map(NoopStressDays.kept)
        // Only a whole answer is shown early: an average of the weeks kept so far would change as the rest land.
        if kept.allSatisfy({ $0 != nil }) {
            show(kept.map { $0 ?? nil })
        } else {
            if NoopAutoScroll.logsBodies, typical != nil || typicalDays != 0 || loaded {
                print("NoopStressReport: typical cleared")
            }
            if typical != nil { typical = nil }
            if typicalDays != 0 { typicalDays = 0 }
            if loaded { loaded = false }
        }
        if calendar.isDateInToday(day) {
            let made = await NoopStressOvernight.model(repo: repo)
            if made.build != overnightBuild {
                if NoopAutoScroll.logsBodies { print("NoopStressReport: overnight set") }
                overnight = made.model
                overnightBuild = made.build
            }
        }
        var days: [NoopStressDay?] = []
        for start in starts {
            days.append(await NoopStressDays.refresh(start, repo: repo).day)
            if Task.isCancelled { return }
        }
        show(days)
    }

    private func show(_ days: [NoopStressDay?]) {
        let next = Self.typical(days)
        if NoopAutoScroll.logsBodies, typical != next.bands || typicalDays != next.days || !loaded {
            print("NoopStressReport: typical set")
        }
        if typical != next.bands { typical = next.bands }
        if typicalDays != next.days { typicalDays = next.days }
        if !loaded { loaded = true }
    }

    /// The average day of those with three scored hours or more, and how many there were.
    private static func typical(_ days: [NoopStressDay?]) -> (bands: NoopStressBands?, days: Int) {
        let bands = days.compactMap { $0?.bands }.filter { $0.scored >= 180 }
        guard !bands.isEmpty else { return (nil, 0) }
        var avg = NoopStressBands()
        avg.low = bands.map(\.low).reduce(0, +) / bands.count
        avg.medium = bands.map(\.medium).reduce(0, +) / bands.count
        avg.high = bands.map(\.high).reduce(0, +) / bands.count
        return (avg, bands.count)
    }
}

/// The overnight stress model the Stress sheet shows today, kept between opens. It is made on the main thread
/// from every day's row, with a date parsed for each, and was made again at every open (11 Dec 2026). It is
/// made again only when the days or the stored stress series changed.
@MainActor
enum NoopStressOvernight {
    private struct Kept {
        let days: [DailyMetric]
        let stored: [(day: String, value: Double)]
        let model: StressModel?
        let build: Int
    }

    private static var kept: Kept?
    private static var builds = 0
    /// Drops what is kept as soon as the days change, so `held` needs no look at them.
    private static var watch: AnyCancellable?

    /// What was made for the days as they stand, with no read; nil when nothing is kept.
    static func held() -> (model: StressModel?, build: Int)? {
        kept.map { ($0.model, $0.build) }
    }

    /// Today's model: the kept one while its days and stored series are the same, else made again.
    static func model(repo: Repository) async -> (model: StressModel?, build: Int) {
        if watch == nil {
            watch = repo.daysPublisher.sink { days in
                MainActor.assumeIsolated {
                    if let k = NoopStressOvernight.kept, k.days != days { NoopStressOvernight.kept = nil }
                }
            }
        }
        let days = repo.days
        let stored = await repo.series(key: "stress", source: "my-whoop")
        if let kept, kept.days == days,
           kept.stored.elementsEqual(stored, by: { $0.day == $1.day && $0.value == $1.value }) {
            return (kept.model, kept.build)
        }
        builds += 1
        let made = Kept(days: days, stored: stored, model: StressModel(days: days, stored: stored), build: builds)
        // A change to the days while the series was read leaves nothing kept.
        if days == repo.days { kept = made }
        return (made.model, made.build)
    }
}

/// The Stress page (rebuilt 19 Nov 2026), opened from Your day as a sheet and from the Stress row as a page.
/// A week of days in a strip to tap or swipe through, the chosen day's gauge and curve with the gaps
/// explained, the day split into awake and asleep, and the same weekday as a yardstick.
struct NoopStressSheet: View {
    let timeline: [(time: Date, level: Double?, masked: Bool)]
    let scoredHours: [(start: Date, level: Double?, masked: Bool)]
    let sleep: (start: Date, end: Date)?
    let sessions: [(start: Date, end: Date, sport: String)]
    let personal: Bool
    /// The day the sheet opens on, in days before today: Today's own when it shows a past day.
    let startBack: Int
    var onBreathe: (() -> Void)? = nil
    /// Starts a breath at once, for the theme whose card does.
    var onBreatheNow: (() -> Void)? = nil
    /// For Svea's note, which opens her chat from here.
    var navigation: NoopNavigation? = nil

    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var report = NoopStressReport()
    @State private var history = NoopStressHistory()
    /// Days before today being shown; 0 is today.
    @State private var back: Int
    @State private var step = 1
    @State private var methodShown = false
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    init(timeline: [(time: Date, level: Double?, masked: Bool)], scoredHours: [(start: Date, level: Double?, masked: Bool)],
         sleep: (start: Date, end: Date)?, sessions: [(start: Date, end: Date, sport: String)], personal: Bool,
         startBack: Int = 0, onBreathe: (() -> Void)? = nil, onBreatheNow: (() -> Void)? = nil, navigation: NoopNavigation? = nil) {
        self.timeline = timeline
        self.scoredHours = scoredHours
        self.sleep = sleep
        self.sessions = sessions
        self.personal = personal
        self.startBack = startBack
        self.onBreathe = onBreathe
        self.onBreatheNow = onBreatheNow
        self.navigation = navigation
        _back = State(initialValue: startBack)
    }

    /// How far back the sheet steps: four weeks, or to the day it opened on.
    private var reach: Int { max(NoopStressHistory.reach, startBack) }

    /// The first open of a launch, made ready after Trends (`trends-ready`): the strip's six days and the four
    /// weekdays read into memory away from the main thread, the overnight model made, and the trend summaries
    /// read, so the sheet's first pass already holds them, as a repeat open does. Each is kept, so a return to
    /// the front reads only what changed.
    @MainActor static func prepare(repo: Repository) async {
        _ = NoopStressTrendStore.shared
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let strip = (1...6).compactMap { calendar.date(byAdding: .day, value: -$0, to: today).map(calendar.startOfDay) }
        await NoopStressDays.preload(strip + NoopStressReport.starts(Date()))
        _ = await NoopStressOvernight.model(repo: repo)
        if NoopAutoScroll.logsBodies { print("NoopStressSheet: prepared") }
    }

    private var todayDay: NoopStressDay {
        let start = Calendar.current.startOfDay(for: Date())
        return NoopStressDay(start: [sleep?.start, timeline.first?.time].compactMap { $0 }.min().map { min($0, start) } ?? start,
                             end: Date(), timeline: timeline, hours: scoredHours, sleep: sleep, sessions: sessions,
                             personal: personal, isToday: true)
    }
    private var day: NoopStressDay? { back == 0 ? todayDay : history.days[back] }
    private var dayDate: Date { Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date() }
    private var weekday: String { dayDate.formatted(.dateTime.weekday(.wide)) }
    private var tone: Color { day?.shown.map(NoopStressPalette.color) ?? NoopStressPalette.low }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        ScrollView {
            stack
                .noopThemeCards(theme, .breath, neon: .stress).environment(\.noopOutlineFigures, true)
                .padding(.horizontal, NoopSpace.l)
                .padding(.top, NoopSpace.xs)
                .padding(.bottom, 30 + 56)
        }
        .noopSheetHeader { header }
        // Svea in her one look, today only: an earlier day shows other figures than the ones she read.
        .overlay(alignment: .bottom) {
            if back == 0, let navigation {
                NoopSveaPageFloat(page: .stress, navigation: navigation)
                    .padding(.bottom, NoopSpace.s)
            }
        }
        .background(NoopCanvasFill())
        // Stress's own colour, not the page's it opened from.
        .background {
            // A theme with pages of its own keeps its page: no drawing of a theme tints it with the level.
            NoopSheetGround {
                ZStack(alignment: .top) {
                    NoopHTMLColor.canvas
                    LinearGradient(colors: [NoopStressPalette.medium.opacity(0.18), NoopStressPalette.medium.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom)
                    // The chosen day's band colour as a soft dawn from the sheet's top edge. Drawn here, behind the
                    // pinned header, not in the scroll content: there it began under the header and cut a hard line
                    // across the sheet at the first card.
                    RadialGradient(colors: [tone.opacity(0.22), tone.opacity(0.06), .clear], center: .top, startRadius: 10, endRadius: 420)
                        .frame(height: 520)
                        .animation(.smooth(duration: 0.5), value: back)
                        .allowsHitTesting(false)
                }
            }
            .ignoresSafeArea()
        }
        .noopPageAccent(NoopAccent(fill: NoopStressPalette.medium))
        .sensoryFeedback(.selection, trigger: back)
        .task {
            await history.showKept(1...6)
            for b in 1...6 { await history.load(b, repo: repo) }
        }
        .task(id: back) {
            NoopPerf.event("stress.day")
            // The chosen day first: it is what the wearer is looking at.
            await history.load(back, repo: repo)
            await report.load(repo: repo, day: dayDate)
            // The day before, ahead of the next step back.
            if !Task.isCancelled, back < reach { await history.load(back + 1, repo: repo) }
        }
    }

    private var stack: some View {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if theme.recipe?.header == .sentence {
                    NoopSayText(say: NoopPageSentence.stress(day?.shown, text: day?.shown?.formatted(.number.precision(.fractionLength(1))) ?? "—"), quiet: true)
                }
                weekStrip
                dayHeader
                Group {
                    if let day, day.hours.contains(where: { $0.level != nil }) || day.isToday {
                        // Erased: with every theme's drawing inside, this page's one type grew so deep that reading
                        // it overflowed the main thread's stack when the sheet opened (25 Dec 2026).
                        AnyView(dayContent(day))
                    } else if history.empty.contains(back) {
                        emptyDay
                    } else {
                        // The day's chart as a shape while its hours are read.
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopSkeletonBlock(width: 140, height: 22)
                            NoopSkeletonBlock(height: 200, radius: NoopRadius.card)
                            NoopSkeletonBlock(width: 200, height: 12)
                        }
                        .frame(minHeight: 260, alignment: .top)
                        .noopSkeleton()
                    }
                }
                .id(back)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: step > 0 ? .leading : .trailing).combined(with: .opacity),
                                                                   removal: .opacity))
                NoopStressTrendCards(today: todayDay)
                if let onBreatheNow, back == 0, NoopThemeCards.shows(NoopBreathCard.section) {
                    NoopBreathCard(hasPace: NoopBreatheSession.shared.lockedPace != nil) {
                        dismiss()
                        NoopSheetExit.then(onBreatheNow)
                    }
                } else if let onBreathe, back == 0 { breatheCard(onBreathe).noopNeonTopic(.breathing) }
                // The note opens the method page.
                Button { methodShown = true } label: {
                    HStack(spacing: NoopSpace.s) {
                        Text(methodNote.noopLocalized)
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                            .lineSpacing(3).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(.noopCardFaint)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint(Text("Shows how this score is made"))
                .sheet(isPresented: $methodShown) { NoopMethodSheet(method: .stress).noopSheet() }
            }
    }

    // MARK: Pieces

    private var header: some View {
        NoopSheetHeader(title: "Stress", subtitle: dayDate.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
            dismiss()
        }
    }

    private func go(to target: Int) {
        let t = min(max(target, 0), reach)
        guard t != back else { return }
        step = t > back ? 1 : -1
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.38)) { back = t }
    }

    /// A section of the sheet: open under a hairline, as on the metric sheet (12 Nov 2026).
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content().modifier(NoopStressCard(filled: filled))
    }

    /// These themes draw every section on their own card.
    private var filled: Bool { theme == .neon || theme == .glow || theme == .outline || dotted != nil }

    /// The recipe of a theme that draws in dots.
    private var dotted: NoopThemeRecipe? { theme.recipe.flatMap { $0.dotted ? $0 : nil } }

    /// A section with its name on the card, or over it where the theme writes names so.
    private func card<T: View, C: View>(spacing: CGFloat, @ViewBuilder title: () -> T, @ViewBuilder _ content: () -> C) -> some View {
        NoopStressTitledCard(over: dotted != nil, filled: filled, spacing: spacing,
                             title: title(), content: content())
    }

    @ViewBuilder private func heading(_ text: String) -> some View {
        if dotted != nil { NoopKitHeading(text) } else { label(text) }
    }

    private func label(_ text: String) -> some View {
        Text(text.noopLocalized)
            .noopCardFont(.sans(NoopType.body, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.ink)
    }

    // MARK: Week strip

    /// Days before today at the strip's right edge: the week that holds the chosen day.
    private var windowEnd: Int { (back / 7) * 7 }

    /// Seven days as stacked bars, high on top: the quick look across a week, and the way to a day.
    private var weekStrip: some View {
        let window = (0..<7).map { windowEnd + 6 - $0 }
        let loaded = window.compactMap { b in (b == 0 ? todayDay : history.days[b]).map(\.bands) }.filter { $0.scored > 0 }
        let avgHigh = loaded.isEmpty ? nil : loaded.map(\.high).reduce(0, +) / loaded.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if dotted != nil { NoopKitWords(text: (windowEnd == 0 ? "Last 7 days" : "Earlier week").noopLocalized) } else {
                Text((windowEnd == 0 ? "Last 7 days" : "Earlier week").noopLocalized.noopCaps)
                    .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.3)
                    .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
                if let avgHigh {
                    HStack(spacing: 5) {
                        swatch(NoopStressPalette.high, 8)
                        Text("\(NoopStressSheet.clock(avgHigh)) high a day")
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                }
            }
            HStack(spacing: 6) {
                ForEach(window, id: \.self) { b in dayColumn(b) }
            }
        }
        .padding(14)
        .noopCardGround(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: 14)
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
    }

    private func dayColumn(_ b: Int) -> some View {
        let d = b == 0 ? todayDay : history.days[b]
        let bands = d?.bands
        let date = Calendar.current.date(byAdding: .day, value: -b, to: Date()) ?? Date()
        let on = b == back
        let total = CGFloat(max(bands?.scored ?? 0, 1))
        return Button { go(to: b) } label: {
            VStack(spacing: 6) {
                if let dotted {
                    NoopKitStressDay(recipe: dotted, bands: bands, on: on)
                } else if let recipe = theme.recipe, recipe.sand != nil {
                    highColumn(b, bands, recipe)
                } else {
                GeometryReader { g in
                    VStack(spacing: 2) {
                        Spacer(minLength: 0)
                        if let bands, bands.scored > 0 {
                            ForEach([(bands.high, NoopStressPalette.high), (bands.medium, NoopStressPalette.medium), (bands.low, NoopStressPalette.low)],
                                    id: \.1.description) { minutes, color in
                                if minutes > 0 {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(color.opacity(on ? 1 : 0.75))
                                        .frame(height: max(4, (g.size.height - 4) * CGFloat(minutes) / total))
                                }
                            }
                        } else {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.white.opacity(history.empty.contains(b) ? 0.05 : 0.09))
                                .frame(height: history.empty.contains(b) ? 6 : g.size.height * 0.5)
                                .opacity(history.empty.contains(b) || b == 0 ? 1 : 0.6)
                        }
                    }
                }
                .frame(width: 14, height: 56)
                }
                Text(b == 0 ? String(localized: "Today") : date.formatted(.dateTime.weekday(.abbreviated)))
                    .noopCardFont(.sans(NoopType.eyebrow, weight: on ? .semibold : .regular))
                    .foregroundStyle(NoopCardInk(on ? NoopHTMLColor.ink : NoopHTMLColor.faint))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(on && dotted == nil ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on && dotted == nil ? tone.opacity(0.45) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month()))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A day's high stress alone, poured to its share of the week's highest.
    private func highColumn(_ b: Int, _ bands: NoopStressBands?, _ recipe: NoopThemeRecipe) -> some View {
        let week = (windowEnd..<windowEnd + 7).compactMap { ($0 == 0 ? todayDay : history.days[$0])?.bands.high }, high = bands?.high ?? 0
        return VStack(spacing: 4) {
            Spacer(minLength: 0)
            Text(verbatim: (bands?.scored ?? 0) > 0 ? Self.clock(high) : "—").font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit()
                .foregroundStyle(b == back ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
            NoopKitColumn(ramp: recipe.ramp(Color(hex: recipe.scores.low)), width: 28, height: 40 * CGFloat(high) / CGFloat(max(1, week.max() ?? 1)), seed: 40 + b)
            Rectangle().fill(.white.opacity(0.35)).frame(width: 28, height: 1)
        }
        .frame(height: 64)
    }

    /// The day by name, with a step either way; the gauge below also swipes.
    private var dayHeader: some View {
        HStack {
            Button { go(to: back + 1) } label: {
                NoopFixedChevron(direction: .left, color: back < reach ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(NoopPlainHitStyle())
            .disabled(back >= reach)
            Spacer()
            Text(back == 0 ? String(localized: "Today") : back == 1 ? String(localized: "Yesterday")
                 : dayDate.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .contentTransition(.opacity)
            Spacer()
            Button { go(to: back - 1) } label: {
                NoopFixedChevron(direction: .right, color: back > 0 ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(NoopPlainHitStyle())
            .disabled(back == 0)
        }
        .padding(.bottom, -NoopSpace.s)
    }

    /// A sideways swipe steps a day. A UIKit pan that only begins sideways: a SwiftUI DragGesture here
    /// took vertical drags from the sheet's scroll view, so the page would not scroll from the gauge.
    private var swipe: NoopSidewaysSwipeModifier {
        NoopSidewaysSwipeModifier { dx in go(to: back + (dx > 0 ? 1 : -1)) }
    }

    private var emptyDay: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.path.ecg").font(.system(size: 26, weight: .light)).foregroundStyle(.noopCardFaint)
            Text("No stress scored this day")
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
            Text(NoopStraps.fitbitOnly(app?.deviceRegistry?.devices ?? []) ? "Stress isn't scored from a Fitbit's heart rate."
                 : "The strap needs about an hour of heart rate while you're still. Off the wrist or moving all day leaves nothing to score.")
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
        .contentShape(Rectangle())
        .modifier(swipe)
    }

    // MARK: One day

    @ViewBuilder private func dayContent(_ d: NoopStressDay) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            gauge(d)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .modifier(swipe)
            card {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    label(d.isToday ? "Today" : "Across the day")
                    chart(d).frame(height: dotted == nil ? 240 : 190)
                    chartKey(d)
                }
            }
            insight(d)
            // Today only: an earlier day shows other figures than the ones the note read.
            splitCard(d)
            comparisonCard(d)
            if d.isToday { overnightCard }
        }
    }

    @ViewBuilder private func gauge(_ d: NoopStressDay) -> some View {
        let note = d.isToday ? nil : String(localized: "Average of the day"), comparison = gaugeComparison(d)
        switch theme {
        case .neon:
            NoopNeonStressRing(level: d.shown, updated: d.latest?.time, comparison: comparison, note: note)
        case .glow:
            NoopGlowPageDial(topic: .breath, figure: d.shown.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—",
                             caption: d.shown.map { NoopStressPalette.name($0).noopLocalized } ?? String(localized: "Stress"),
                             line: note ?? d.latest.map { String(localized: "Updated \(AppClock.hourMinuteFormatter().string(from: $0.time))") } ?? String(localized: "No scored hour yet today"),
                             fill: d.shown.map { $0 / 3 }, color: d.shown.map(NoopStressPalette.color), mark: d.isToday ? NoopGlowColor.now : .white,
                             ends: ("0", "3"), note: comparison,
                             spoken: (d.shown.map { String(localized: "Stress \($0.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name($0))") } ?? String(localized: "No stress score yet")))
        case .glance:
            NoopKitStress(recipe: .glance, level: d.shown,
                          line: note ?? d.latest.map { String(localized: "Updated \(AppClock.hourMinuteFormatter().string(from: $0.time))") } ?? String(localized: "No scored hour yet today"),
                          comparison: comparison)
        case .outline, .kit:
            NoopOutlineStress(level: d.shown, updated: d.latest?.time, comparison: comparison, note: note)
        default:
            NoopStressGauge(level: d.shown, updated: d.latest?.time, comparison: comparison, note: note)
        }
    }

    /// Under the gauge: how the day compares with a typical one of the same weekday.
    private func gaugeComparison(_ d: NoopStressDay) -> String? {
        let today = d.bands
        guard let typical = report.typical, today.scored > 0, typical.scored > 0 else { return nil }
        let t = Double(today.high) / Double(today.scored), u = Double(typical.high) / Double(typical.scored)
        if abs(t - u) < 0.1 { return String(localized: "About as much high stress as a typical \(weekday)") }
        return t > u ? String(localized: "More high stress than a typical \(weekday)") : String(localized: "Less high stress than a typical \(weekday)")
    }

    private func insight(_ d: NoopStressDay) -> some View {
        let b = d.bands
        let text: String
        if b.scored == 0 {
            text = d.isToday ? "No hour has been scored yet today. It needs about an hour of heart rate while you're awake and still."
                             : "No hour was scored this day."
        } else {
            let dominant = [("low", b.low), ("medium", b.medium), ("high", b.high)].max { $0.1 < $1.1 }!.0
            var t = d.isToday ? String(localized: "Most of your scored time today was \(dominant) stress.")
                              : String(localized: "Most of the scored time this day was \(dominant) stress.")
            var best: (start: Date, count: Int)?, run: (start: Date, count: Int)?
            for h in d.hours {
                if let l = h.level, l >= DaytimeStress.highBandFloor {
                    run = run.map { ($0.start, $0.count + 1) } ?? (h.start, 1)
                    if (run?.count ?? 0) > (best?.count ?? 0) { best = run }
                } else { run = nil }
            }
            if let best {
                t += " " + String(localized: "The longest high stretch began at \(AppClock.hourMinuteFormatter().string(from: best.start)) and lasted \(String(localized: "\(best.count) hours")).")
            } else {
                t += " " + String(localized: "Nothing reached high.")
            }
            if let peak = d.hours.filter({ $0.level != nil }).max(by: { $0.level! < $1.level! }), let l = peak.level {
                t += String(localized: " Peak \(l.formatted(.number.precision(.fractionLength(1)))) at \(AppClock.hourMinuteFormatter().string(from: peak.start)).")
            }
            text = t
        }
        return Text(text.noopLocalized)
            .noopCardFont(.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(
                RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                    .fill(NoopThemeFade([tone.opacity(0.12)], from: .topLeading, to: .bottomTrailing))
            )
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .strokeBorder(LinearGradient(colors: [NoopStressPalette.low.opacity(0.5), NoopStressPalette.medium.opacity(0.4),
                                                      NoopStressPalette.high.opacity(0.5)],
                                             startPoint: .leading, endPoint: .trailing), lineWidth: 0.8))
    }

    // MARK: Awake and asleep

    /// The day three ways: all of it, the waking part, and the night.
    private func splitCard(_ d: NoopStressDay) -> some View {
        card(spacing: 16) {
            heading("Where it sat")
        } _: {
            splitRow("Whole day", symbol: "circle.lefthalf.filled", tint: NoopHTMLColor.inkSoft, d.bands)
            if let dotted { NoopKitLine(recipe: dotted) }
            splitRow("Awake", symbol: "sun.max.fill", tint: NoopHTMLColor.warm, d.bands(asleep: false))
            if let dotted { NoopKitLine(recipe: dotted) }
            splitRow("Asleep", symbol: "moon.fill", tint: NoopHTMLColor.nightLight, d.bands(asleep: true),
                     note: d.sleep == nil ? String(localized: "No night recorded this day") : nil)
        }
    }

    private func splitRow(_ title: String, symbol: String, tint: Color, _ b: NoopStressBands, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: dotted == nil ? 12 : 15, weight: .semibold)).foregroundStyle(dotted == nil ? tint : .white)
                    .frame(width: 24, height: 24).background(Circle().fill(tint.opacity(dotted == nil ? 0.14 : 0)))
                Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text(note ?? (b.scored > 0 ? String(localized: "\(NoopRestRecord.duration(Double(b.scored))) scored") : String(localized: "nothing scored")))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint).monospacedDigit()
            }
            bandBar(b, dim: false)
            if b.scored > 0 {
                HStack(spacing: 0) {
                    ForEach([("Low", b.low, NoopStressPalette.low), ("Medium", b.medium, NoopStressPalette.medium), ("High", b.high, NoopStressPalette.high)],
                            id: \.0) { name, minutes, color in
                        HStack(spacing: 5) {
                            swatch(color, 7)
                            Text(NoopStressSheet.clock(minutes)).noopCardFont(.sans(NoopType.caption, weight: .semibold))
                                .monospacedDigit().foregroundStyle(NoopCardInk(minutes > 0 ? NoopHTMLColor.inkSoft : NoopHTMLColor.faint))
                            Text(name.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: Against a typical weekday

    private func comparisonCard(_ d: NoopStressDay) -> some View {
        let today = d.bands
        return card(spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    heading(d.isToday ? "Today" : "This day")
                    if dotted != nil { Spacer(minLength: 0) }
                    Text("vs a typical \(weekday)")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                }
        } _: {
                bandBar(today, dim: false)
                if let typical = report.typical { bandBar(typical, dim: true) }
                HStack(alignment: .top, spacing: 0) {
                    column("Low", today.low, report.typical?.low, NoopStressPalette.low, higherIsBetter: true)
                    column("Medium", today.medium, report.typical?.medium, NoopStressPalette.medium, higherIsBetter: nil)
                    column("High", today.high, report.typical?.high, NoopStressPalette.high, higherIsBetter: false)
                }
                Text(report.typical != nil
                     ? (report.typicalDays == 1
                        ? String(localized: "Upper bar this day, lower bar the \(weekday) before, whole day.")
                        : String(localized: "Upper bar this day, lower bar the average of the same weekday in the \(report.typicalDays) weeks before it, whole days."))
                     : report.loaded
                        ? String(localized: "No earlier \(weekday) has enough scored hours yet. The comparison appears once one does.")
                        : String(localized: "Reading the same weekday in the \(NoopStressReport.weeksBack) weeks before…"))
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                    .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A band's colour beside its name.
    private func swatch(_ color: Color, _ side: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: dotted == nil ? 2 : side / 2, style: .continuous).fill(dotted?.said(color) ?? color).frame(width: side, height: side)
    }

    @ViewBuilder private func bandBar(_ b: NoopStressBands, dim: Bool) -> some View {
        if let dotted {
            NoopKitDotShares(parts: [(b.low, NoopStressPalette.low), (b.medium, NoopStressPalette.medium), (b.high, NoopStressPalette.high)]
                .map { (Double($0.0), dotted.said($0.1)) }, rows: dim ? 2 : 3, light: dim ? 0.45 : 1)
        } else if let stress = theme.recipe?.stress, theme.recipe?.sand != nil {
            NoopKitStrip(parts: [(b.low, stress.low), (b.medium, stress.medium), (b.high, stress.high)], height: dim ? 10 : 14, strength: dim ? 55 : 100)
        } else {
            solidBar(b, dim: dim)
        }
    }

    private func solidBar(_ b: NoopStressBands, dim: Bool) -> some View {
        GeometryReader { proxy in
            let total = CGFloat(max(b.scored, 1))
            HStack(spacing: 3) {
                ForEach([(b.low, NoopStressPalette.low), (b.medium, NoopStressPalette.medium), (b.high, NoopStressPalette.high)],
                        id: \.1.description) { minutes, color in
                    if minutes > 0 {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(color.opacity(dim ? 0.38 : 1))
                            .frame(width: max(6, (proxy.size.width - 6) * CGFloat(minutes) / total))
                    }
                }
                if b.scored == 0 {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.06))
                }
            }
        }
        .frame(height: dim ? 7 : 12)
    }

    private func column(_ name: String, _ minutes: Int, _ typical: Int?, _ color: Color, higherIsBetter: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(NoopStressSheet.clock(minutes))
                .noopCardFont(.outfit(NoopType.title3)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
            if let typical, typical > 0 {
                let delta = Double(minutes - typical) / Double(typical)
                let good = higherIsBetter.map { $0 == (delta >= 0) }
                HStack(spacing: 3) {
                    Image(systemName: delta >= 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill").font(.system(size: 7))
                    Text("\(Int(abs(delta * 100).rounded()))%").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                }
                .foregroundStyle(good == nil ? NoopHTMLColor.inkSoft : good! ? dotted.map { Color(hex: $0.scores.high) } ?? Color(hex: 0x8FE3B4) : dotted == nil ? NoopStressPalette.high : NoopHTMLColor.warm)
                .padding(.horizontal, dotted == nil ? 6 : 0).frame(minHeight: 20)
                .background(Color.white.opacity(dotted == nil ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            HStack(spacing: 5) {
                swatch(color, 8)
                Text(dotted == nil ? name.noopLocalized.noopCaps : name.noopLocalized).noopCardFont(.sans(NoopType.eyebrow, weight: dotted == nil ? .semibold : .regular)).noopCapsTracking(dotted == nil ? 0.8 : 0)
                    .foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func clock(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }

    // MARK: Overnight

    @ViewBuilder private var overnightCard: some View {
        if let m = report.overnight {
            card(spacing: 12) {
                    HStack {
                        heading("Coming into today")
                        Spacer()
                        Text("\(m.score.formatted(.number.precision(.fractionLength(1)))) \u{00B7} \(NoopStressPalette.name(m.score))")
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(dotted == nil ? NoopNeonInk(NoopStressPalette.word(m.score), neon: m.score < 1 ? Color(hex: 0x9CC6F5) : nil) : NoopNeonInk(NoopHTMLColor.copy))
                            .padding(.horizontal, dotted == nil ? 9 : 0).frame(minHeight: 24)
                            .background(NoopStressPalette.color(m.score).opacity(dotted == nil ? 0.13 : 0), in: Capsule())
                    }
            } _: {
                    Text(m.explanation.noopLocalized)
                        .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 0) {
                        overnightStat("Resting pulse", m.rhrToday.map { "\($0)" }, "bpm",
                                      m.rhrDelta.map { String(format: "%+.0f vs normal".noopLocalized, locale: AppLanguage.activeLocale, $0) })
                        overnightStat("HRV", m.hrvToday.map { String(format: "%.0f", locale: AppLanguage.activeLocale, $0) }, "ms",
                                      m.hrvDelta.map { String(format: "%+.0f vs normal".noopLocalized, locale: AppLanguage.activeLocale, $0) })
                        overnightStat("Calm days", m.calmTimeValue, nil, m.calmTimeCaption)
                    }
                    if m.sparkValues.count >= 3 {
                        VStack(alignment: .leading, spacing: 5) {
                            let color = NoopStressPalette.scale
                            Chart {
                                ForEach(Array(m.sparkValues.enumerated()), id: \.offset) { i, v in
                                    BarMark(x: .value("Night", i), y: .value("Stress", v), width: .fixed(9))
                                        .foregroundStyle(color(v).opacity(dotted != nil ? 0 : i == m.sparkValues.count - 1 ? 1 : 0.55))
                                        .cornerRadius(3)
                                }
                            }
                            .chartYScale(domain: 0...3)
                            .chartXAxis(.hidden).chartYAxis(.hidden)
                            .background {
                                if let dotted { NoopKitDotBars(bars: m.sparkValues.map { NoopKitDotBar(part: $0 / 3, color: dotted.said(NoopStressPalette.color($0))) }, height: 60) }
                            }
                            .noopChart(x: Int.self, snap: Array(m.sparkValues.indices)) { i in
                                m.sparkValues.indices.contains(i)
                                    ? NoopChartReadout(value: NoopStressPalette.name(m.sparkValues[i]),
                                                       detail: i == m.sparkValues.count - 1 ? "Last night"
                                                           : String(localized: "\(m.sparkValues.count - 1 - i) nights ago"))
                                    : nil
                            }
                            .noopChartVoice(String(localized: "Overnight stress")) {
                                let last = m.sparkValues.count - 1
                                return NoopChartVoice(title: String(localized: "Overnight stress"),
                                                      points: m.sparkValues.enumerated().map { (x: Double($0.offset), y: $0.element) },
                                                      value: Self.spokenLevel) { x in
                                    let ago = last - Int(x.rounded())
                                    return ago == 0 ? String(localized: "Last night") : String(localized: "\(ago) nights ago")
                                }
                            }
                            .frame(height: dotted == nil ? 46 : 60)
                            Text("Last \(m.sparkValues.count) nights").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
                        }
                    }
            }
        }
    }

    private func overnightStat(_ name: String, _ value: String?, _ unit: String?, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value ?? "\u{2014}").noopCardFont(.outfit(NoopType.title3)).monospacedDigit().foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                if let unit, value != nil { Text(unit.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint) }
            }
            if let note { Text(note.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func breatheCard(_ open: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            NoopSheetExit.then(open)
        } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(RadialGradient(colors: [NoopHTMLColor.blueLight, NoopHTMLColor.blue.opacity(0.4)],
                                         center: .center, startRadius: 2, endRadius: 22))
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bring it down").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text("Breathe with the orb: four in, four held, four out, four held.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(16)
            .noopCardGround(NoopHTMLColor.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.blue.opacity(0.24), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var methodNote: String {
        let d = day
        var t = (d?.personal ?? personal)
            ? String(localized: "Each waking hour's heart rate is compared with your own calm daytime level over the last 30 days.")
            : String(localized: "There isn't enough history for your own baseline yet, so each waking hour is compared with that day's calmest waking hours. It switches to your 30-day baseline on its own once it has the days.")
        t += " " + String(localized: "Sleep is scored and drawn, but never used as the calm reference. Hours you were moving are left out, because exertion is not stress")
        let moving = d?.bands.moving ?? 0
        t += moving > 0 ? String(localized: " (\(NoopRestRecord.duration(Double(moving))) of moving that day).") : "."
        t += " " + String(localized: "Coming into today reads last night's resting pulse and HRV against your 30-day normal. Estimates, not a diagnosis.")
        return t
    }

    // MARK: Chart

    private func segments(_ d: NoopStressDay) -> [[(time: Date, level: Double)]] {
        var out: [[(time: Date, level: Double)]] = [[]]
        for p in d.timeline {
            if let level = p.level { out[out.count - 1].append((p.time, level)) }
            else if !(out.last ?? []).isEmpty { out.append([]) }
        }
        return out.filter { !$0.isEmpty }
    }

    /// Runs of half-hours left out because the wearer was moving, outside any logged session.
    private func movingSpans(_ d: NoopStressDay) -> [(start: Date, end: Date)] {
        let half = TimeInterval(DaytimeStress.bucketSeconds / 4)
        var out: [(start: Date, end: Date)] = []
        for p in d.timeline where p.masked && p.level == nil {
            if d.sessions.contains(where: { p.time >= $0.start && p.time <= $0.end }) { continue }
            let from = p.time.addingTimeInterval(-half), to = p.time.addingTimeInterval(half)
            if let last = out.last, from.timeIntervalSince(last.end) <= 60 { out[out.count - 1].end = to } else { out.append((from, to)) }
        }
        return out
    }

    private func chartStart(_ d: NoopStressDay) -> Date {
        let first = d.timeline.first(where: { $0.level != nil })?.time.addingTimeInterval(-1800)
        return [d.sleep?.start, first].compactMap { $0 }.min() ?? d.start
    }

    private func chartEnd(_ d: NoopStressDay) -> Date {
        d.isToday ? Date() : (d.timeline.last(where: { $0.level != nil })?.time.addingTimeInterval(1800)).map { min($0, d.end) } ?? d.end
    }

    /// What the bands and gaps on the curve mean, so a missing hour is never a mystery.
    private func chartKey(_ d: NoopStressDay) -> some View {
        HStack(spacing: 12) {
            if d.sleep != nil { keyItem(dotted?.tone(.night) ?? NoopStressPalette.asleep, "Asleep") }
            if !d.sessions.isEmpty { keyItem(dotted.map { Color(hex: $0.scores.strain) } ?? NoopStressPalette.workout, "Workout") }
            if !movingSpans(d).isEmpty { keyItem(dotted == nil ? NoopStressPalette.high.opacity(0.45) : NoopKitDots.aim, "Moving, left out") }
            if dotted == nil {
            HStack(spacing: 5) {
                Rectangle().fill(.clear).frame(width: 14, height: 1)
                    .overlay(Rectangle().stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
                Text("No reading").noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
            }
            Spacer(minLength: 0)
        }
    }

    private func keyItem(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: dotted == nil ? 2 : 4, style: .continuous).fill(color.opacity(dotted == nil ? 0.7 : 1)).frame(width: 8, height: 8)
            Text(text.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
        }
    }

    /// Room under the scale's 0 for the rows that say asleep and workout, in levels.
    private static let under = 0.2

    private func hours(_ d: NoopStressDay, from start: Date, to end: Date, _ recipe: NoopThemeRecipe) -> [NoopKitStressHours.Hour] {
        let length = end.timeIntervalSince(start), hour = TimeInterval(DaytimeStress.bucketSeconds)
        return d.hours.compactMap { h in
            let from = h.start.timeIntervalSince(start) / length, to = from + hour / length, middle = h.start.addingTimeInterval(hour / 2)
            guard from >= -0.001, from < 1 else { return nil }
            let slept = d.sleep.map { middle >= $0.start && middle < $0.end } == true
            let moved = d.sessions.contains { $0.start < h.start.addingTimeInterval(hour) && $0.end > h.start }
            return .init(from: max(0, from), to: to, level: h.level, color: h.level.map { recipe.said(NoopStressPalette.color($0)) } ?? (h.masked ? NoopKitDots.aim : NoopKitDots.unlit),
                         mark: slept ? recipe.tone(.night) : moved ? Color(hex: recipe.scores.strain) : nil)
        }
    }

    private func chart(_ d: NoopStressDay) -> some View {
        let _ = NoopAutoScroll.logsBodies ? print("NoopStressSheet: chart built") : ()
        let start = chartStart(d), end = max(chartEnd(d), start.addingTimeInterval(3600))
        // Only the whole day is poured: a stretch pulled wide is a line, as in every theme.
        let sand = theme.recipe?.sand == nil ? nil : theme.recipe?.stress
        return NoopChartZoomReader { zoom in Chart {
            if let sleep = d.sleep, sleep.end > start, dotted == nil {
                bandMarks(from: max(sleep.start, start), to: min(sleep.end, end), tint: NoopStressPalette.asleep, symbol: "moon.fill")
            }
            ForEach(Array((dotted == nil ? d.sessions : []).enumerated()), id: \.offset) { _, s in
                bandMarks(from: s.start, to: max(s.end, s.start.addingTimeInterval(600)), tint: NoopStressPalette.workout,
                          symbol: NoopFitnessCardioLive.symbol(for: s.sport))
            }
            ForEach(Array((dotted == nil ? movingSpans(d) : []).enumerated()), id: \.offset) { _, m in
                RectangleMark(xStart: .value("From", m.start), xEnd: .value("To", m.end), yStart: .value("Floor", 0), yEnd: .value("Top", 3))
                    .foregroundStyle(NoopStressPalette.high.opacity(0.07))
            }
            let runs = dotted == nil ? segments(d) : []
            ForEach(Array(runs.enumerated()), id: \.offset) { index, seg in
                // One gradient per run: it is the same for every point, and was made once per point.
                let gradient = sand != nil && zoom <= 1.001 ? LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom) : Self.levelGradient(seg.map(\.level))
                ForEach(Array(seg.enumerated()), id: \.offset) { _, p in
                    LineMark(x: .value("Time", p.time), y: .value("Stress", p.level), series: .value("Run", "run\(index)"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(gradient)
                }
            }
            // Where no reading was taken, the runs are joined by the dim dashed bridge every chart uses.
            ForEach(Array(runs.indices.dropFirst()), id: \.self) { k in
                if let a = runs[k - 1].last, let b = runs[k].first {
                    ForEach([a, b], id: \.time) { p in
                        LineMark(x: .value("Time", p.time), y: .value("Stress", p.level), series: .value("Run", "gap\(k)"))
                            .foregroundStyle(NoopChartGaps.bridgeStyle)
                            .lineStyle(NoopChartGaps.bridgeStroke)
                    }
                }
            }
        }
        .chartBackground { proxy in
            if let dotted {
                GeometryReader { geo in
                    if let frame = proxy.plotFrame {
                        let plot = geo[frame]
                        NoopKitStressHours(hours: hours(d, from: start, to: end, dotted), foot: Self.under / (3 + Self.under)).equatable()
                            .frame(width: plot.width, height: plot.height).offset(x: plot.minX, y: plot.minY)
                    }
                }
            }
        }
        .padding(.top, dotted == nil ? 22 : 0)
        .chartXScale(domain: start...end)
        .chartYScale(domain: (dotted == nil ? 0 : -Self.under)...3)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 1, 2, 3]) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0).0") }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: NoopChartAxis.ticks(4, zoom))) { _ in
                AxisValueLabel(format: .dateTime.hour()).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
        }
        .chartBackground { proxy in
            if let sand, zoom <= 1.001 { sandDay(d, start, end, sand, proxy) }
        }
        }
        // The shared touch: press and drag to read, pinch to zoom; a plain drag still scrolls the page.
        .noopChart(x: Date.self, snap: d.timeline.compactMap { $0.level == nil ? nil : $0.time }) { t in
            guard let p = d.timeline.first(where: { $0.time == t }), let level = p.level else { return nil }
            return NoopChartReadout(value: "\(level.formatted(.number.precision(.fractionLength(1)))) · \(NoopStressPalette.name(level))",
                                    detail: AppClock.hourMinuteFormatter().string(from: t), y: level, tint: dotted?.said(NoopStressPalette.color(level)) ?? NoopStressPalette.color(level))
        }
        .noopChartVoice(String(localized: "Stress through the day")) {
            NoopChartVoice(title: String(localized: "Stress through the day"),
                           dated: d.timeline.compactMap { p in p.level.map { (p.time, $0) } }, value: Self.spokenLevel)
        }
    }

    /// The scored runs as sand, each stretch in the colour of its band.
    private func sandDay(_ d: NoopStressDay, _ start: Date, _ end: Date, _ colors: NoopThemeRecipe.Stress, _ proxy: ChartProxy) -> some View {
        let span = end.timeIntervalSince(start), at = { (t: Date) in t.timeIntervalSince(start) / span }
        var points: [(x: Double, y: Double, starts: Bool)] = [], parts: [(from: Double, to: Double, color: NoopKitColor)] = []
        for run in segments(d) {
            for (i, p) in run.enumerated() {
                points.append((at(p.time), p.level / 3, i == 0))
                guard i > 0 else { continue }
                let color = p.level < 1 ? colors.low : p.level < DaytimeStress.highBandFloor ? colors.medium : colors.high
                if let last = parts.last, last.color == color, last.to == at(run[i - 1].time) { parts[parts.count - 1].to = at(p.time) }
                else { parts.append((at(run[i - 1].time), at(p.time), color)) }
            }
        }
        return NoopKitPlot(proxy: proxy) { NoopKitSandLine(points: points, parts: parts) }
    }

    /// "1.4 of 3, Medium".
    private static func spokenLevel(_ v: Double) -> String {
        String(localized: "\(v.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name(v))")
    }

    /// A gradient pinned to the 0–3 scale rather than to the segment's own height. Swift Charts
    /// stretches a series' gradient over that series' bounds, so the stops are placed where each
    /// band edge falls inside this segment's range.
    static func levelGradient(_ levels: [Double]) -> LinearGradient {
        let lo = levels.min() ?? 0, hi = levels.max() ?? 3
        let span = max(hi - lo, 0.001)
        func at(_ level: Double) -> Double { min(1, max(0, (hi - level) / span)) }   // 0 = top
        let stops: [Gradient.Stop] = [
            .init(color: NoopStressPalette.color(hi), location: 0),
            .init(color: NoopStressPalette.high, location: at(DaytimeStress.highBandFloor)),
            .init(color: NoopStressPalette.medium, location: at(DaytimeStress.highBandFloor - 0.001)),
            .init(color: NoopStressPalette.medium, location: at(1)),
            .init(color: NoopStressPalette.low, location: at(0.999)),
            .init(color: NoopStressPalette.color(lo), location: 1),
        ].sorted { $0.location < $1.location }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }

    @ChartContentBuilder
    private func bandMarks(from: Date, to: Date, tint: Color, symbol: String) -> some ChartContent {
        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to), yStart: .value("Floor", 0), yEnd: .value("Top", 3))
            .foregroundStyle(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.04)], startPoint: .top, endPoint: .bottom))
        RectangleMark(xStart: .value("From", from), xEnd: .value("To", to), yStart: .value("Edge", 2.96), yEnd: .value("Top", 3))
            .foregroundStyle(tint.opacity(0.9))
            .annotation(position: .top, alignment: .center, spacing: 5) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint == NoopHTMLColor.night ? NoopHTMLColor.nightLight : tint)
            }
    }
}

// MARK: - Gauge

/// A 240° dial in three bands. The bands sit dim; the part up to now is lit in its band's colour
/// with a soft glow, ticks mark every half point, and a thin needle tip rides the outer edge.
struct NoopStressGauge: View {
    let level: Double?
    let updated: Date?
    let comparison: String?
    /// Replaces the "Updated" line, as on an earlier day ("Average of the day").
    var note: String? = nil

    private static let sweep = 240.0
    private static let startAngle = 150.0          // degrees, clockwise from 3 o'clock
    private let size: CGFloat = 230
    private let line: CGFloat = 14

    private func angle(_ v: Double) -> Double { Self.startAngle + Self.sweep * min(max(v, 0), 3) / 3 }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        ZStack {
            ForEach(0..<3, id: \.self) { band in
                let from = Double(band), to = Double(band + 1)
                let color = [NoopStressPalette.low, NoopStressPalette.medium, NoopStressPalette.high][band]
                arc(from: from + (band == 0 ? 0 : 0.04), to: to - (band == 2 ? 0 : 0.04))
                    .stroke(color.opacity(0.16), style: StrokeStyle(lineWidth: line, lineCap: .round))
                if let level, level > from {
                    arc(from: from + (band == 0 ? 0 : 0.04), to: min(level, to - (band == 2 ? 0 : 0.04)))
                        .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .shadow(color: color.opacity(level < to ? 0.7 : 0.25), radius: level < to ? 9 : 3)
                }
            }
            ForEach(0...6, id: \.self) { i in
                let a = angle(Double(i) / 2) * .pi / 180
                let r1 = size / 2 + line / 2 + 5, r2 = r1 + (i % 2 == 0 ? 7 : 4)
                Path { p in
                    p.move(to: CGPoint(x: size / 2 + cos(a) * r1, y: size / 2 + sin(a) * r1))
                    p.addLine(to: CGPoint(x: size / 2 + cos(a) * r2, y: size / 2 + sin(a) * r2))
                }
                .stroke(Color.white.opacity(i % 2 == 0 ? 0.35 : 0.18), lineWidth: 1.2)
            }
            if let level {
                let a = angle(level) * .pi / 180
                let r = size / 2
                Circle()
                    .fill(NoopHTMLColor.ink)
                    .frame(width: line - 4, height: line - 4)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .position(x: size / 2 + cos(a) * r, y: size / 2 + sin(a) * r)
            }
            VStack(spacing: 2) {
                Text(level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "\u{2014}")
                    .font(NoopHTMLFont.outfit(58, weight: .light)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                if let level {
                    Text(NoopStressPalette.name(level).noopCaps)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold)).noopCapsTracking(2)
                        .foregroundStyle(NoopStressPalette.word(level))
                }
                Text(note ?? updated.map { String(localized: "Updated \(AppClock.hourMinuteFormatter().string(from: $0))") } ?? String(localized: "No scored hour yet today"))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    .padding(.top, 2)
            }
            .offset(y: 6)
            HStack {
                Text("0")
                Spacer()
                Text("3")
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopQuietInk())
            .frame(width: size * 0.62)
            .offset(y: size * 0.42)
        }
        .frame(width: size, height: size)
        .padding(.bottom, -size * 0.06)
        .overlay(alignment: .bottom) {
            if let comparison {
                Text(comparison.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 5).frame(minHeight: 28)
                    // Capsule ends on one line; a wrapped translation stays a rounded box, not a blob.
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .circular))
                    .offset(y: 30)
            }
        }
        .padding(.bottom, comparison == nil ? 0 : 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.map { String(localized: "Stress \($0.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name($0))") } ?? String(localized: "No stress score yet"))
    }

    private func arc(from: Double, to: Double) -> Path {
        Path { p in
            p.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: size / 2,
                     startAngle: .degrees(angle(from)), endAngle: .degrees(angle(to)), clockwise: false)
        }
    }
}
/// The sideways swipe on iOS 18 and later (`NoopHorizontalPan`); iOS 17 keeps a SwiftUI drag, which
/// scrolls there.
struct NoopSidewaysSwipeModifier: ViewModifier {
    let onSwipe: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(NoopHorizontalPan(onEnded: { dx in if abs(dx) > 50 { onSwipe(dx) } }))
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { v in
                guard abs(v.translation.width) > abs(v.translation.height), abs(v.translation.width) > 50 else { return }
                onSwipe(v.translation.width)
            })
        }
    }
}

/// The ground of a section on the Stress sheet. Its own type, so a section's content is written into the page's type
/// once, not once for each way a theme draws the ground.
private struct NoopStressCard: ViewModifier {
    let filled: Bool

    func body(content: Content) -> some View {
        if filled {
            content.padding(NoopSpace.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        } else {
            content.modifier(NoopMetricSection(flat: true))
        }
    }
}

private struct NoopStressTitledCard<Title: View, Inside: View>: View {
    /// The name stands over the card, not on it.
    let over: Bool
    let filled: Bool
    let spacing: CGFloat
    let title: Title
    let content: Inside

    var body: some View {
        if over {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                title.padding(.horizontal, NoopSpace.xs).padding(.top, NoopSpace.l)
                VStack(alignment: .leading, spacing: spacing) { content }.modifier(NoopStressCard(filled: filled))
            }
        } else {
            VStack(alignment: .leading, spacing: spacing) { title; content }.modifier(NoopStressCard(filled: filled))
        }
    }
}
#endif
