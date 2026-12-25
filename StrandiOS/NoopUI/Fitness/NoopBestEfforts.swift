#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

/// Best efforts across every stored GPS route: for runs and rides, the fastest time over each distance in
/// each session, ranked against all the others. Worked out on the phone from the routes Aura already keeps
/// (recorded here, from Strava or from Apple Health); nothing is stored that the routes don't already hold.
@MainActor
@Observable
final class NoopBestEffortsStore {
    static let shared = NoopBestEffortsStore()

    struct Entry: Identifiable, Equatable, Sendable {
        let family: BestEfforts.Family
        let distance: BestEfforts.Distance
        let seconds: Double
        let sessionStart: Int
        let sport: String
        var id: String { "\(family.rawValue)|\(distance.name)|\(sessionStart)" }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(sessionStart)) }
    }

    struct Longest: Equatable, Sendable {
        let meters: Double
        let sessionStart: Int
    }

    /// Every session's effort per distance, fastest first.
    private(set) var ranked: [String: [Entry]] = [:]
    /// Every session's distance, longest first.
    private(set) var distances: [BestEfforts.Family: [Longest]] = [:]
    var longest: [BestEfforts.Family: Longest] { distances.compactMapValues(\.first) }
    private(set) var loaded = false

    /// One route's efforts, and the map line they were worked out for.
    private struct Measured: Sendable {
        let polyline: String
        let efforts: [BestEfforts.Effort]
        let meters: Double
    }

    private struct Built: Sendable {
        var cache: [String: Measured] = [:]
        var ranked: [String: [Entry]] = [:]
        var distances: [BestEfforts.Family: [Longest]] = [:]
    }

    @ObservationIgnored private var cache: [String: Measured] = [:]
    /// The sessions and the route count the ranking was built from.
    @ObservationIgnored private var builtRows: [WorkoutRow] = []
    @ObservationIgnored private var builtChanges = 0
    @ObservationIgnored private var refreshing = false
    /// The data refresh the ranking was built from; a later call with nothing new returns at once.
    @ObservationIgnored private var builtSeq: Int?

    nonisolated static func key(_ family: BestEfforts.Family, _ distance: BestEfforts.Distance) -> String {
        "\(family.rawValue)|\(distance.meters)"
    }

    /// The fastest efforts for one distance, best first.
    func top(_ family: BestEfforts.Family, _ distance: BestEfforts.Distance) -> [Entry] {
        ranked[Self.key(family, distance)] ?? []
    }

    /// One session's efforts, each with its all-time rank for that distance (1 = personal record).
    func efforts(sessionStart: Int, sport: String) -> [(entry: Entry, rank: Int)] {
        guard let family = BestEfforts.Family.of(sport: sport) else { return [] }
        return family.distances.compactMap { d in
            let list = top(family, d)
            guard let i = list.firstIndex(where: { $0.sessionStart == sessionStart }) else { return nil }
            return (list[i], i + 1)
        }
    }

    /// Read every run and ride with a route and rank their efforts, off the main thread. Routes already worked out this
    /// launch are reused, so a refresh after one new session costs that session only.
    func refresh(repo: Repository) async {
        // Whoever asks while another page's read runs waits for it, then has its result.
        while refreshing { guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return } }
        guard builtSeq != NoopWorkoutList.seq(repo) else { return }
        refreshing = true
        defer { refreshing = false }
        let seq = NoopWorkoutList.seq(repo), changes = RouteStore.changes
        let rows = await NoopWorkoutList.rows(repo).filter { BestEfforts.Family.of(sport: $0.sport) != nil }
        // Most refreshes bring no run, ride or route: the ranking stands.
        if loaded, rows == builtRows, changes == builtChanges { builtSeq = seq; return }
        let kept = cache
        let built = await Task.detached(priority: .utility) { Self.build(rows, kept: kept) }.value
        cache = built.cache
        if ranked != built.ranked { ranked = built.ranked }
        if distances != built.distances { distances = built.distances }
        builtRows = rows
        builtChanges = changes
        loaded = true
        builtSeq = seq
    }

    /// Reads the stored routes and ranks every session's efforts. A route's points are read once a launch: its map line,
    /// written with them, tells when it changed.
    private nonisolated static func build(_ rows: [WorkoutRow], kept: [String: Measured]) -> Built {
        let routes = RouteStore.loadMap()
        var out = Built()
        for row in rows {
            let key = RouteStore.key(startTs: row.startTs, sport: row.sport)
            guard let family = BestEfforts.Family.of(sport: row.sport), let route = routes[key] else { continue }
            let measured: Measured
            if let held = kept[key], held.polyline == route.polyline {
                measured = held
            } else {
                let track = (RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport, in: routes)?.points ?? [])
                    .map { BestEfforts.Fix(t: Double($0.tMs) / 1000, lat: $0.lat, lon: $0.lon) }
                guard track.count >= 2 else { continue }
                measured = Measured(polyline: route.polyline, efforts: BestEfforts.efforts(track, family: family),
                                    meters: BestEfforts.distance(track, family: family))
            }
            out.cache[key] = measured
            for e in measured.efforts {
                out.ranked[Self.key(family, e.distance), default: []].append(
                    Entry(family: family, distance: e.distance, seconds: e.seconds, sessionStart: row.startTs, sport: row.sport))
            }
            // The session's own distance (the recorder's, Strava's or Apple's) beats re-measuring the GPS line.
            let meters = row.distanceM.flatMap { $0 > 0 ? $0 : nil } ?? measured.meters
            if meters > 0 { out.distances[family, default: []].append(Longest(meters: meters, sessionStart: row.startTs)) }
        }
        out.ranked = out.ranked.mapValues { $0.sorted { $0.seconds < $1.seconds } }
        out.distances = out.distances.mapValues { $0.sorted { ($0.meters, $1.sessionStart) > ($1.meters, $0.sessionStart) } }
        return out
    }
}

/// How an effort reads: "21:43" or "1:42:10", and its pace or speed in the wearer's distance unit.
enum NoopEffortText {
    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func pace(_ seconds: Double, meters: Double, family: BestEfforts.Family) -> String {
        switch family {
        case .run:
            return clock(seconds / NoopDistance.value(meters)) + " " + NoopDistance.perUnit.noopLocalized
        case .ride:
            return UnitFormatter.speedFromKilometersPerHour(meters / seconds * 3.6, system: UnitPrefs.distanceSystem) ?? "—"
        }
    }

    static func distance(_ meters: Double) -> String {
        NoopDistance.text(meters, decimals: NoopDistance.value(meters) >= 10 ? 1 : 2)
    }
}

/// Gold, silver and bronze for the three fastest times at a distance.
struct NoopEffortMedal: View {
    let rank: Int

    static func color(_ rank: Int) -> Color {
        switch rank {
        case 1: NoopHTMLColor.gold
        case 2: NoopHTMLColor.inkSoft
        default: NoopHTMLColor.amber
        }
    }

    var body: some View {
        // Medals off: the place stays, empty, so rows keep their line. Read plainly: the switch is on another page.
        if ProgressMedals.shown() { medal } else { Color.clear.frame(width: 34, height: 34) }
    }

    private var medal: some View {
        ZStack {
            Circle().fill(Self.color(rank).opacity(0.16))
            Image(systemName: rank == 1 ? "trophy.fill" : "medal.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Self.color(rank))
        }
        .frame(width: 34, height: 34)
        .accessibilityLabel(rank == 1 ? "Personal record" : rank == 2 ? "Second best" : "Third best")
    }
}

/// The session screen's "Best efforts" card: each distance this run or ride covered, its time and pace,
/// and a medal when it is among the three fastest ever.
struct NoopSessionBestEfforts: View {
    let row: WorkoutRow
    @Environment(Repository.self) private var repo
    private let store = NoopBestEffortsStore.shared

    var body: some View {
        let efforts = store.efforts(sessionStart: row.startTs, sport: row.sport)
        // A VStack, not a Group: an empty Group has no view to hang the loading task on, so it would never run.
        VStack(spacing: 0) {
            if !efforts.isEmpty, let family = BestEfforts.Family.of(sport: row.sport) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "stopwatch.fill").font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.copy)
                        Text("Best efforts").font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.copy)
                        Spacer()
                        let prs = efforts.filter { $0.rank == 1 }.count
                        if prs > 0 {
                            Text(prs == 1 ? String(localized: "1 record") : String(localized: "\(prs) records")).lineLimit(1).minimumScaleFactor(0.8)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.gold)
                                .padding(.horizontal, 9).frame(minHeight: 24)
                                .background(NoopHTMLColor.gold.opacity(0.14), in: Capsule())
                        }
                    }
                    VStack(spacing: 10) {
                        ForEach(efforts, id: \.entry.id) { item in
                            HStack(spacing: 12) {
                                if item.rank <= 3 {
                                    NoopEffortMedal(rank: item.rank)
                                } else {
                                    Color.clear.frame(width: 34, height: 34)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.entry.distance.name.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                    Text(rankLine(item.rank))
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(item.rank <= 3 ? AnyShapeStyle(NoopEffortMedal.color(item.rank)) : AnyShapeStyle(NoopQuietInk()))
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(NoopEffortText.clock(item.entry.seconds))
                                        .font(NoopHTMLFont.outfit(NoopType.title3))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                        .monospacedDigit()
                                    Text(NoopEffortText.pace(item.entry.seconds, meters: item.entry.distance.meters, family: family))
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.copy)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
                .padding(18)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                .transition(.opacity)
            }
        }
        .task(id: row.startTs) {
            await store.refresh(repo: repo)
            feelRecord()
        }
    }

    private static let feltKey = "noop.haptics.recordsFelt"

    /// A personal record from the last three days, the first time its session is opened: a proud double
    /// pop as the badge shows. Older record holders stay quiet, so opening an old run never buzzes.
    private func feelRecord() {
        guard Date().timeIntervalSince1970 - Double(row.startTs) < 3 * 86_400,
              store.efforts(sessionStart: row.startTs, sport: row.sport).contains(where: { $0.rank == 1 }) else { return }
        var felt = UserDefaults.standard.array(forKey: Self.feltKey) as? [Int] ?? []
        guard !felt.contains(row.startTs) else { return }
        felt = Array((felt + [row.startTs]).suffix(30))
        UserDefaults.standard.set(felt, forKey: Self.feltKey)
        NoopHaptics.play(.newBest)
        NoopBiscuitStage.note(.best)
    }

    private func rankLine(_ rank: Int) -> String {
        switch rank {
        case 1: "Personal record"
        case 2: "Second fastest ever"
        case 3: "Third fastest ever"
        default: String(localized: "\(rank)th fastest")
        }
    }
}

/// The Fitness page's "Best efforts" section: the record at each distance for runs or rides, each opening
/// the session it came from, and the longest one.
struct NoopFitnessBestEffortsSection: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let store = NoopBestEffortsStore.shared
    @State private var family: BestEfforts.Family = .run

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(BestEfforts.Family.allCases, id: \.self) { f in
                    NoopChip(title: f == .run ? "Running" : "Cycling", isOn: family == f) {
                        noopWithAnimation(NoopMotion.swap) { family = f }
                    }
                }
            }
            let records = family.distances.compactMap { d in store.top(family, d).first }
            let predictions = family == .run ? NoopRacePredictionsData.rows(store) : []
            let predicting = predictions.contains { $0.prediction.seconds != nil }
            if records.isEmpty {
                Text(store.loaded
                     ? (family == .run ? "Record a run with GPS and your fastest 1 km, 5 km and more appear here."
                                       : "Record a ride with GPS and your fastest 10 km, 40 km and more appear here.")
                     : "Reading your routes…")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .modifier(NoopFitnessDashed())
            } else {
                VStack(spacing: 0) {
                    ForEach(records) { r in
                        recordRow(title: r.distance.name, value: NoopEffortText.clock(r.seconds),
                                  detail: NoopEffortText.pace(r.seconds, meters: r.distance.meters, family: family),
                                  date: r.date) { navigation.openSession(startTs: r.sessionStart) }
                        Divider().overlay(NoopHTMLColor.border)
                    }
                    if let far = store.longest[family] {
                        recordRow(title: family == .run ? "Longest run" : "Longest ride", value: NoopEffortText.distance(far.meters),
                                  detail: nil, date: Date(timeIntervalSince1970: TimeInterval(far.sessionStart))) {
                            navigation.openSession(startTs: far.sessionStart)
                        }
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                .transition(.opacity)
            }
            if predicting { NoopRacePredictionsCard(rows: predictions).transition(.opacity) }
        }
        .padding(.bottom, 22)
        .task { await store.refresh(repo: repo) }
    }

    private func recordRow(title: String, value: String, detail: String?, date: Date, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                NoopEffortMedal(rank: 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(date.formatted(.dateTime.day().month(.abbreviated).year()))
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(value.noopLocalized).noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit()
                    if let detail {
                        Text(detail.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                    }
                }
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}
#endif
