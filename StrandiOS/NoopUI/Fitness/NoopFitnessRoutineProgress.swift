#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

/// Every time this routine was run: volume, reps and time, as a trend over 3M / 1Y / All.
///
/// A run is a lift session started from the routine (`liftSession.programId`). Warm-ups and sets never
/// performed stay out, as everywhere else (`LiftMetrics`).
struct NoopFitnessRoutineProgress: View {
    let routineID: String
    /// Runs of the last year the Fitness page already read: they say which shape to hold while the full history loads.
    var knownRuns = 0

    enum Metric: String, CaseIterable { case volume = "Volume", reps = "Reps", time = "Time" }

    struct Run: Equatable {
        let id: String
        let startTs: Int
        let volumeKg: Double?
        let reps: Int
        let minutes: Double?
    }

    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var runs: [Run] = []
    @State private var loaded = false
    @State private var metric: Metric = .volume
    @State private var window: NoopExerciseSummary.Window = .year

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel("Progress")
                Spacer()
                if let last = runs.last {
                    Text("\(runs.count) runs · last \(Date(timeIntervalSince1970: Double(last.startTs)).formatted(.relative(presentation: .named)))")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            if runs.isEmpty, loaded || knownRuns == 0 {
                NoopExerciseEmpty(text: "Start this routine to begin its progress line: volume, reps and time for every run.")
            } else {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(Metric.allCases, id: \.self) { m in NoopChip(title: m.rawValue, isOn: metric == m) { metric = m } }
                }
                if loaded {
                    NoopTrendChartCard(points: NoopTrendPoint.within(window, points), label: label, tint: NoopHTMLColor.volt)
                        .noopAnimation(NoopMotion.swap, value: metric)
                        .noopAnimation(NoopMotion.swap, value: window)
                } else {
                    placeholder
                }
                NoopTabs(options: NoopExerciseSummary.Window.allCases.map { ($0.rawValue, $0) }, selection: $window)
            }
        }
        .task(id: "\(routineID)-\(repo.refreshSeq)") { await load() }
    }

    /// `NoopTrendChartCard`'s shape at its own height: its two lines of type, then the chart, or the shorter line that
    /// stands there with a single run.
    private var placeholder: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "0").font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                    Text(verbatim: "0").font(NoopHTMLFont.sans(NoopType.caption))
                }
                .hidden()
                .overlay(alignment: .leading) { NoopSkeletonBlock(width: 110, height: 24) }
                NoopSkeletonBlock(height: knownRuns > 1 ? 170 : 150, radius: NoopRadius.control)
            }
            .noopSkeleton()
        }
    }

    private var points: [NoopTrendPoint] {
        runs.compactMap { r in
            let v: Double? = switch metric {
            case .volume: r.volumeKg.map { LiftFormat.display(fromKilograms: $0, system: units) }
            case .reps: r.reps > 0 ? Double(r.reps) : nil
            case .time: r.minutes
            }
            return v.map { NoopTrendPoint(id: r.id, ts: r.startTs, value: $0) }
        }
    }

    private func label(_ v: Double) -> String {
        switch metric {
        case .volume: "\(LiftFormat.shown(v.rounded())) \(LiftFormat.weightUnit(units))"
        case .reps: String(localized: "\(Int(v.rounded())) reps")
        case .time: String(localized: "\(Int(v.rounded())) min")
        }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { loaded = true; return }
        let sessions = ((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0,
                                                      toTs: Int(Date().timeIntervalSince1970))) ?? [])
            .filter { $0.programId == routineID }
            .sorted { $0.startTs < $1.startTs }
        let setsBySession = (try? await store.liftSets(sessionIds: sessions.map(\.id))) ?? [:]
        var out: [Run] = []
        for s in sessions {
            let sets = (setsBySession[s.id] ?? [])
                .filter { !$0.isWarmup && LiftMetrics.isPerformed(reps: $0.reps) }
            guard !sets.isEmpty else { continue }
            out.append(Run(id: s.id, startTs: s.startTs, volumeKg: LiftMetrics.volumeLoadKg(sets),
                           reps: sets.compactMap(\.reps).reduce(0, +),
                           minutes: s.endTs.map { Double(max(0, $0 - s.startTs)) / 60 }))
        }
        runs = out
        loaded = true
    }
}
#endif
