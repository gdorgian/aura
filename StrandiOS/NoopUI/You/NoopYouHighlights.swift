#if os(iOS)
import StrandAnalytics
import StrandFitness
import SwiftUI
import WhoopStore

/// One lift's records, and how many it has broken over its life.
struct NoopLiftRecords: Identifiable, Equatable, Sendable {
    let name: String
    let exercise: LiftRecords.Exercise
    let broken: Int
    let latest: Int
    var id: String { name }

    /// The record the row is dated by: the best weight, or the best set of a bodyweight exercise.
    var best: LiftRecords.Value? { exercise.isBodyweight ? exercise.records[.mostReps] : exercise.records[.heaviestWeight] }

    /// Every lift with a record, the one that broke one last first.
    static func all(_ sessions: [LiftSessionRow], sets: [String: [LiftSetRow]]) -> [NoopLiftRecords] {
        var history: [String: [LiftHistorySet]] = [:]
        for session in sessions.sorted(by: { $0.startTs < $1.startTs }) {
            for set in (sets[session.id] ?? []).sorted(by: { $0.ord < $1.ord }) {
                history[set.exercise, default: []].append(LiftHistorySet(set: set, sessionStartTs: session.startTs))
            }
        }
        return history.compactMap { name, rows -> NoopLiftRecords? in
            let exercise = LiftRecords.exercise(rows)
            guard !exercise.records.isEmpty else { return nil }
            let latest = exercise.records.values.map(\.sessionStartTs).max() ?? 0
            return NoopLiftRecords(name: name, exercise: exercise, broken: LiftRecords.events(in: rows, fromTs: 0, toTs: Int.max).count, latest: latest)
        }
        .sorted { ($0.latest, $1.name) > ($1.latest, $0.name) }
    }
}

/// The records of one period: best in the last month, in the last three, or ever.
struct NoopHighlights: Equatable, Sendable {
    enum Period: String, CaseIterable, Sendable {
        case month, quarter, all

        var name: String {
            switch self {
            case .month: String(localized: "1 month")
            case .quarter: String(localized: "3 months")
            case .all: String(localized: "All time")
            }
        }

        /// The first second that counts, as a session's start is kept.
        func start(_ now: Date, calendar: Calendar = .current) -> Int {
            switch self {
            case .month: Int((calendar.date(byAdding: .month, value: -1, to: now) ?? now).timeIntervalSince1970)
            case .quarter: Int((calendar.date(byAdding: .month, value: -3, to: now) ?? now).timeIntervalSince1970)
            case .all: 0
            }
        }
    }

    struct Effort: Identifiable, Equatable, Sendable {
        let family: BestEfforts.Family
        let distance: BestEfforts.Distance
        let seconds: Double
        let start: Int
        var id: Double { distance.meters }
    }

    /// A single figure and the day it is from.
    struct Mark: Equatable, Sendable {
        let value: Double
        let start: Int
    }

    var lifts: [NoopLiftRecords] = []
    var runs: [Effort] = []
    var rides: [Effort] = []
    var longestRun: Mark?
    var longestRide: Mark?
    var steps: Mark?

    var isEmpty: Bool { self == NoopHighlights() }

    /// One of the three rows on You.
    enum Row: Identifiable, Equatable {
        case time(Effort), longest(Mark, BestEfforts.Family), lift(NoopLiftRecords, LiftRecords.Value), steps(Mark)

        var id: String {
            switch self {
            case let .time(effort): effort.family == .run ? "time" : "ride"
            case .longest: "longest"
            case .lift: "lift"
            case .steps: "steps"
            }
        }

        var start: Int {
            switch self {
            case let .time(effort): effort.start
            case let .longest(mark, _): mark.start
            case let .lift(_, value): value.sessionStartTs
            case let .steps(mark): mark.start
            }
        }
    }

    /// The newest record of each kind, three at most; the best step day fills a place left over.
    var newest: [Row] {
        func latest(_ efforts: [Effort]) -> Row? { efforts.max { ($0.start, $0.distance.meters) < ($1.start, $1.distance.meters) }.map(Row.time) }
        let far = [longestRun.map { Row.longest($0, .run) }, longestRide.map { Row.longest($0, .ride) }].compactMap { $0 }.max { $0.start < $1.start }
        let lift = lifts.compactMap { l in l.best.map { Row.lift(l, $0) } }.max { $0.start < $1.start }
        var rows = Array([latest(runs), far, lift, latest(rides)].compactMap { $0 }.sorted { $0.start > $1.start }.prefix(3))
        if rows.count < 3, let steps { rows.append(.steps(steps)) }
        return rows
    }
}

/// Every period's records, worked out together off the main thread and kept for the launch.
@MainActor
@Observable
final class NoopHighlightsModel {
    static let shared = NoopHighlightsModel()

    private(set) var periods: [NoopHighlights.Period: NoopHighlights] = [:]
    private(set) var loaded = false
    /// You and All highlights show the same one.
    var period = NoopHighlights.Period.quarter
    var shown: NoopHighlights { periods[period] ?? NoopHighlights() }

    @ObservationIgnored private var builtFrom: String?

    static func key(_ repo: Repository) -> String { "\(repo.refreshSeq)-\(NoopWorkoutList.liftGeneration)-\(Repository.localDayKey(Date()))" }

    func load(repo: Repository) async {
        let key = Self.key(repo)
        guard builtFrom != key, let store = await repo.storeHandle() else { loaded = loaded || builtFrom != nil; return }
        let now = Date()
        let sessions = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: Int(now.timeIntervalSince1970))) ?? [])
            .filter { $0.endTs != nil }
        let sets = (try? await store.liftSets(sessionIds: sessions.map(\.id))) ?? [:]
        let efforts = NoopBestEffortsStore.shared
        await efforts.refresh(repo: repo)
        let ranked = efforts.ranked, distances = efforts.distances
        let walked = await repo.resolvedSteps(from: "0000-01-01", to: Repository.localDayKey(now)).points.map { ($0.day, $0.value) }
        guard !Task.isCancelled else { return }
        let built = await Task.detached(priority: .utility) {
            let steps = walked.compactMap { day, value in
                Repository.dayKeyDate(day).map { NoopHighlights.Mark(value: value, start: Int($0.timeIntervalSince1970)) }
            }
            return Dictionary(uniqueKeysWithValues: NoopHighlights.Period.allCases.map { period in
                (period, Self.build(since: period.start(now), sessions: sessions, sets: sets, ranked: ranked, distances: distances, steps: steps))
            })
        }.value
        if periods != built { periods = built }
        loaded = true
        builtFrom = key
    }

    nonisolated static func build(since start: Int, sessions: [LiftSessionRow], sets: [String: [LiftSetRow]],
                                  ranked: [String: [NoopBestEffortsStore.Entry]], distances: [BestEfforts.Family: [NoopBestEffortsStore.Longest]],
                                  steps: [NoopHighlights.Mark]) -> NoopHighlights {
        func best(_ family: BestEfforts.Family) -> [NoopHighlights.Effort] {
            family.distances.compactMap { d in
                ranked[NoopBestEffortsStore.key(family, d)]?.first { $0.sessionStart >= start }
                    .map { NoopHighlights.Effort(family: family, distance: d, seconds: $0.seconds, start: $0.sessionStart) }
            }
        }
        func far(_ family: BestEfforts.Family) -> NoopHighlights.Mark? {
            distances[family]?.first { $0.sessionStart >= start }.map { NoopHighlights.Mark(value: $0.meters, start: $0.sessionStart) }
        }
        return NoopHighlights(lifts: NoopLiftRecords.all(sessions.filter { $0.startTs >= start }, sets: sets),
                              runs: best(.run), rides: best(.ride), longestRun: far(.run), longestRide: far(.ride),
                              // Counted from the day the period starts in; the first of two equal days holds it.
                              steps: steps.filter { $0.start >= start - 86_400 && $0.value > 0 }.max { ($0.value, $1.start) < ($1.value, $0.start) })
    }
}

/// How a record reads in the wearer's units.
enum NoopHighlightText {
    static func title(_ row: NoopHighlights.Row) -> String {
        switch row {
        case let .time(effort):
            effort.family == .run ? String(localized: "Fastest \(effort.distance.name.noopLocalized)")
                : String(localized: "Fastest \(effort.distance.name.noopLocalized) ride")
        case let .longest(_, family): family == .run ? String(localized: "Longest run") : String(localized: "Longest ride")
        case let .lift(lift, _): lift.name.noopLocalized
        case .steps: String(localized: "Most steps in a day")
        }
    }

    static func value(_ row: NoopHighlights.Row, _ units: UnitSystem) -> String {
        switch row {
        case let .time(effort): NoopEffortText.clock(effort.seconds)
        case let .longest(mark, _): UnitFormatter.distanceFromMeters(mark.value, system: UnitPrefs.distanceSystem)
        case let .lift(lift, value): NoopExerciseFormat.value(lift.exercise.isBodyweight ? .mostReps : .heaviestWeight, value, units)
        case let .steps(mark): Int(mark.value.rounded()).formatted()
        }
    }

    static func symbol(_ row: NoopHighlights.Row) -> (String, Color) {
        switch row {
        case let .time(effort): effort.family == .run ? ("stopwatch", NoopHTMLColor.blueLight) : ("bicycle", NoopYouColor.good)
        case .longest: ("flag", NoopYouColor.good)
        case .lift: ("dumbbell", Color(hex: 0xC9A6F5))
        case .steps: ("shoeprints.fill", NoopYouGold.ink)
        }
    }

    /// A run's pace or a ride's speed.
    static func pace(_ effort: NoopHighlights.Effort, _ units: UnitSystem = UnitPrefs.distanceSystem) -> String {
        let km = effort.distance.meters / 1000
        return switch effort.family {
        case .run: UnitFormatter.paceFromSecPerKm(effort.seconds / km, system: units)
        case .ride: UnitFormatter.speedFromKilometersPerHour(km / effort.seconds * 3600, system: units) ?? "—"
        }
    }
}

/// A figure with its unit small beside it: "14.2 km".
private struct NoopHighlightValue: View {
    let text: String
    var size: CGFloat = NoopType.body

    var body: some View {
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        (Text(verbatim: parts.first ?? text).font(NoopHTMLFont.outfit(size, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            + Text(verbatim: parts.count > 1 ? " \(parts[1])" : "").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }
}

private struct NoopHighlightPeriods: View {
    var body: some View {
        NoopTabs(options: NoopHighlights.Period.allCases.map { ($0.name, $0) }, selection: Bindable(NoopHighlightsModel.shared).period)
            .environment(\.noopAccent, .of(NoopHTMLColor.inkSoft))
    }
}

// MARK: - The card

struct NoopYouHighlightsCard: View {
    let navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    private let model = NoopHighlightsModel.shared

    var body: some View {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric, rows = model.shown.newest
        // Without one record of all time there is no period to choose.
        let none = model.loaded && model.periods[.all]?.isEmpty != false
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopYouCardHead(title: "Highlights") { navigation.push(.youHighlights) }
            if !none { NoopHighlightPeriods() }
            VStack(spacing: 0) {
                if rows.isEmpty, model.loaded {
                    Text(none ? "Your personal bests will appear here." : "No records in this period").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .frame(maxWidth: .infinity, minHeight: none ? 44 : 64, alignment: .leading)
                }
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5) }
                    let (symbol, tint) = NoopHighlightText.symbol(row)
                    HStack(spacing: NoopSpace.s) {
                        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(tint)
                            .frame(width: 34, height: 34).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: NoopHighlightText.title(row)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                            Text(verbatim: NoopExerciseFormat.date(row.start)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: NoopSpace.xs)
                        NoopHighlightValue(text: NoopHighlightText.value(row, units))
                    }
                    .frame(minHeight: 62)
                    .accessibilityElement(children: .combine)
                }
            }
            .noopAnimation(NoopMotion.swap, value: rows.map(\.id))
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        .noopFrontTask(id: NoopHighlightsModel.key(repo)) { await model.load(repo: repo) }
    }
}

// MARK: - All highlights

struct NoopYouHighlightsPage: View {
    let navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var opened: NoopFitnessExerciseChoice?
    private let model = NoopHighlightsModel.shared

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        let shown = model.shown
        /// The best run of training days, kept from before the streak followed the band; it belongs to no period.
        let streak = model.period == .all ? NoopProgressStore.shared.trainingBest.flatMap { $0 > 0 ? $0 : nil } : nil
        NoopScreen(topInset: 56) {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "You", title: "All highlights") { navigation.back(or: .youPage) }
                NoopHighlightPeriods().padding(.bottom, NoopSpace.xxs)
                if model.loaded, shown.isEmpty, streak == nil {
                    Text(model.period == .all ? "No records yet. Log a lift or record a run or ride with GPS: the first one sets the mark, every one after can beat it."
                         : "No records in this period")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, NoopSpace.xxs)
                }
                if !shown.lifts.isEmpty { lifts(shown.lifts).noopThemeCards(theme, .energy, neon: .workout) }
                if !shown.runs.isEmpty || shown.longestRun != nil {
                    efforts("Running", "figure.run", NoopHTMLColor.blueLight, shown.runs, shown.longestRun.map { .longest($0, .run) }).noopThemeCards(theme, .move, neon: .workout)
                }
                if !shown.rides.isEmpty || shown.longestRide != nil {
                    efforts("Cycling", "figure.outdoor.cycle", NoopYouColor.good, shown.rides, shown.longestRide.map { .longest($0, .ride) }).noopThemeCards(theme, .body, neon: .workout)
                }
                if let steps = shown.steps {
                    card("Steps", "shoeprints.fill", NoopYouGold.ink, note: nil) { mark(.steps(steps)) }.noopThemeCards(theme, .move, neon: .energy)
                }
                if let streak {
                    card("Best training streak", "star", NoopYouGold.ink, note: "All time") {
                        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                            NoopHighlightValue(text: streak == 1 ? String(localized: "1 day") : String(localized: "\(streak) days"), size: NoopType.title3)
                            Text("Your best run of training days, kept from before the streak followed your band.")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.bottom, NoopSpace.s)
                    }
                    .noopThemeCards(theme, .move, neon: .energy)
                }
            }
        }
        .noopFrontTask(id: NoopHighlightsModel.key(repo)) { await model.load(repo: repo) }
        .sheet(item: $opened) { NoopFitnessExerciseDetail(choice: $0, initialTab: .records).noopSheet() }
    }

    private func card<Content: View>(_ title: LocalizedStringKey, _ symbol: String, _ tint: Color, note: LocalizedStringKey?,
                                     @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: NoopSpace.s) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(tint)
                    .frame(width: 32, height: 32).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .accessibilityHidden(true)
                Text(title).font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: NoopSpace.xs)
                if let note { Text(note).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy) }
            }
            .frame(minHeight: 56)
            content()
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private var hairline: some View { Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5) }

    private func name(_ title: String, _ start: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Text(verbatim: NoopExerciseFormat.date(start)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mark(_ row: NoopHighlights.Row) -> some View {
        HStack(spacing: NoopSpace.xs) {
            name(NoopHighlightText.title(row), row.start)
            NoopHighlightValue(text: NoopHighlightText.value(row, units))
        }
        .frame(minHeight: 58)
        .accessibilityElement(children: .combine)
    }

    private func efforts(_ title: LocalizedStringKey, _ symbol: String, _ tint: Color, _ rows: [NoopHighlights.Effort], _ longest: NoopHighlights.Row?) -> some View {
        card(title, symbol, tint, note: rows.isEmpty ? nil : "Best times") {
            ForEach(rows) { effort in
                hairline
                HStack(spacing: NoopSpace.xs) {
                    name(effort.distance.name.noopLocalized, effort.start)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(verbatim: NoopEffortText.clock(effort.seconds)).font(NoopHTMLFont.outfit(NoopType.body, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                        Text(verbatim: NoopHighlightText.pace(effort)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    .monospacedDigit()
                }
                .frame(minHeight: 58)
                .accessibilityElement(children: .combine)
            }
            if let longest {
                hairline
                mark(longest)
            }
        }
    }

    private func lifts(_ rows: [NoopLiftRecords]) -> some View {
        card("Lifts", "dumbbell", Color(hex: 0xC9A6F5), note: rows.count == 1 ? "1 exercise" : "\(rows.count) exercises") {
            HStack(spacing: NoopSpace.xs) {
                Text("Exercise").frame(maxWidth: .infinity, alignment: .leading)
                Text("Best weight").frame(width: 84, alignment: .trailing)
                Text("Est. 1RM").frame(width: 84, alignment: .trailing)
                Color.clear.frame(width: 14, height: 1)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            .lineLimit(1).minimumScaleFactor(0.75).padding(.bottom, NoopSpace.xs)
            .accessibilityHidden(true)
            LazyVStack(spacing: 0) {
                ForEach(rows) { lift in
                    hairline
                    NoopHighlightLiftRow(lift: lift, units: units) {
                        opened = NoopFitnessExerciseChoice.lookup(lift.name)
                            ?? NoopFitnessExerciseChoice(name: lift.name, primary: nil, secondaries: [], equipment: nil, isYours: true)
                    }
                    .equatable()
                }
            }
            hairline
            Text("1RM is your estimated one-rep max.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .padding(.vertical, NoopSpace.s)
        }
    }
}

private struct NoopHighlightLiftRow: View, Equatable {
    let lift: NoopLiftRecords
    let units: UnitSystem
    let open: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.lift == b.lift && a.units == b.units }

    var body: some View {
        Button(action: open) {
            HStack(spacing: NoopSpace.xs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lift.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    Text(verbatim: NoopExerciseFormat.date(lift.best?.sessionStartTs ?? lift.latest)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if lift.exercise.isBodyweight, let best = lift.exercise.records[.mostReps] {
                    NoopHighlightValue(text: NoopExerciseFormat.value(.mostReps, best, units))
                    Text("· Best set").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                } else {
                    figure(.heaviestWeight, spoken: "Best weight")
                    figure(.bestOneRepMax, spoken: "Estimated max")
                }
                NoopChevron().frame(width: 14)
            }
            .frame(minHeight: 58).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this lift's records")
    }

    private func figure(_ kind: LiftRecords.Kind, spoken: LocalizedStringKey) -> some View {
        let text = lift.exercise.records[kind].map { NoopExerciseFormat.value(kind, $0, units) } ?? "—"
        return NoopHighlightValue(text: text).frame(width: 84, alignment: .trailing)
            .accessibilityElement(children: .ignore).accessibilityLabel(Text(spoken)).accessibilityValue(Text(verbatim: text))
    }
}
#endif
