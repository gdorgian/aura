#if os(iOS)
import SwiftUI
import Charts
import WhoopStore
import StrandAnalytics

/// Every run of the same route (``RouteMatch``), for the session page: how this one ranks among them and how
/// the times moved. Shown in place of the general comparison when the route was run at least twice before.
struct NoopRouteHistory {
    struct Effort: Identifiable {
        let startTs: Int
        let seconds: Double
        let isThis: Bool
        var id: Int { startTs }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(startTs)) }
    }

    let efforts: [Effort]

    var this: Effort? { efforts.first { $0.isThis } }
    var best: Effort? { efforts.min { $0.seconds < $1.seconds } }
    /// 1 = fastest.
    var rank: Int? { this.map { t in efforts.filter { $0.seconds < t.seconds }.count + 1 } }
    var average: Double { efforts.map(\.seconds).reduce(0, +) / Double(max(1, efforts.count)) }

    var rankLine: String {
        guard let rank else { return "" }
        if efforts.count == 1 { return "First time on this route" }
        switch rank {
        case 1: return "Your fastest on this route"
        case 2: return "Second fastest on this route"
        case 3: return "Third fastest on this route"
        default: return String(localized: "\(rank)th of \(efforts.count) on this route")
        }
    }

    /// Earlier runs needed before the route gets its own card; with fewer, the general comparison says more.
    static let minimumEarlier = 2

    /// The session's route history, or nil when it has no route or too few matches. Reads the stored routes of
    /// the same sport from the last year and matches them off the main thread.
    @MainActor
    static func load(for row: WorkoutRow, repo: Repository) async -> NoopRouteHistory? {
        let routes = RouteStore.loadMap()
        guard let own = routes[RouteStore.key(startTs: row.startTs, sport: row.sport)] else { return nil }
        let rows = (await repo.workoutRows(days: 365, reconcileHrCap: 0))
            .filter { $0.sport.caseInsensitiveCompare(row.sport) == .orderedSame && $0.startTs != row.startTs }
        let candidates: [(row: WorkoutRow, polyline: String)] = rows.compactMap { r in
            routes[RouteStore.key(startTs: r.startTs, sport: r.sport)].map { (r, $0.polyline) }
        }
        guard candidates.count >= minimumEarlier else { return nil }
        let mine = own.polyline
        let matched: [WorkoutRow] = await Task.detached(priority: .utility) {
            let a = RouteMath.decode(mine).map { RouteMatch.Point(lat: $0.lat, lon: $0.lon) }
            return candidates.filter { c in
                RouteMatch.same(a, RouteMath.decode(c.polyline).map { RouteMatch.Point(lat: $0.lat, lon: $0.lon) })
            }.map(\.row)
        }.value
        guard matched.count >= minimumEarlier else { return nil }
        func seconds(_ r: WorkoutRow) -> Double { r.durationS ?? Double(r.endTs - r.startTs) }
        return NoopRouteHistory(efforts: (matched.map { Effort(startTs: $0.startTs, seconds: seconds($0), isThis: false) }
                                          + [Effort(startTs: row.startTs, seconds: seconds(row), isThis: true)])
                                    .sorted { $0.startTs < $1.startTs })
    }

    private static let feltKey = "noop.haptics.routeBestFelt"

    /// A new best on the route, the first time its session is opened within three days: the record pop.
    @MainActor func feelNewBest(row: WorkoutRow) {
        guard rank == 1, efforts.count > 1, Date().timeIntervalSince1970 - Double(row.startTs) < 3 * 86_400 else { return }
        let felt = UserDefaults.standard.array(forKey: Self.feltKey) as? [Int] ?? []
        guard !felt.contains(row.startTs) else { return }
        UserDefaults.standard.set(Array((felt + [row.startTs]).suffix(30)), forKey: Self.feltKey)
        NoopHaptics.play(.newBest)
        NoopBiscuitStage.note(.best)
    }
}

// MARK: - Card

struct NoopRouteHistoryCard: View {
    let history: NoopRouteHistory
    private let tint = NoopHTMLColor.blueLight

    var body: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    NoopSessionCardTitle(symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", title: "On this route")
                    Spacer()
                    Text("\(history.efforts.count) runs").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                }
                Text(history.rankLine.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                    .foregroundStyle(history.rank == 1 ? NoopHTMLColor.gold : NoopHTMLColor.ink)
                Chart {
                    ForEach(history.efforts) { e in
                        LineMark(x: .value("Date", e.date), y: .value("Time", e.seconds / 60))
                            .foregroundStyle(tint.opacity(0.35)).interpolationMethod(.monotone)
                        PointMark(x: .value("Date", e.date), y: .value("Time", e.seconds / 60))
                            .symbolSize(e.isThis ? 110 : 40)
                            .foregroundStyle(e.isThis ? tint : NoopHTMLColor.copy)
                    }
                    if let best = history.best {
                        RuleMark(y: .value("Best", best.seconds / 60))
                            .foregroundStyle(NoopHTMLColor.gold.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine().foregroundStyle(NoopHTMLColor.border)
                        AxisValueLabel { if let m = v.as(Double.self) { Text(NoopEffortText.clock(m * 60)) } }
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(height: 130)
                .noopChartVoice(String(localized: "Times on this route")) {
                    NoopChartVoice(title: String(localized: "Times on this route"), dated: history.efforts.map { ($0.date, $0.seconds) },
                                   value: NoopEffortText.clock)
                }
                HStack(spacing: 0) {
                    figure("This run", history.this?.seconds)
                    figure("Best", history.best?.seconds)
                    figure("Average", history.average)
                }
            }
        }
    }

    private func figure(_ label: String, _ s: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            Text(s.map(NoopEffortText.clock) ?? "—").font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#endif
