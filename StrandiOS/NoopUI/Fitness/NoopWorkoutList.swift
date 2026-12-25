#if os(iOS)
import Foundation
import WhoopStore

/// Every stored session, read once per data refresh and shared by the Fitness pieces that only need each
/// session's time, sport and distance: best efforts, the heatmap, gear and Year in Sport. Without it each
/// read the whole history on every Fitness visit, and recomputed heart rate for up to 300 sessions it never
/// shows.
@MainActor
enum NoopWorkoutList {
    private static var cached: (seq: Int, rows: [WorkoutRow])?
    private static var inFlight: (seq: Int, task: Task<[WorkoutRow], Never>)?
    /// Lifts and manual sessions are saved outside the repository's refresh diff, so its counter does not
    /// move for them; their own notice moves this one.
    private static var generation = 0
    private static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: NoopFitnessModel.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { generation += 1 }
        }

    /// The whole history, newest first, without the heart-rate reconcile. Re-read only when the repository's
    /// data has changed since the last read; callers arriving together share one read.
    static func rows(_ repo: Repository) async -> [WorkoutRow] {
        let seq = Self.seq(repo)
        if let cached, cached.seq == seq { return cached.rows }
        // A read started before the data changed is not this caller's answer.
        if let inFlight, inFlight.seq == seq { return await inFlight.task.value }
        let task = Task { await repo.workoutRows(days: 4000, reconcileHrCap: 0) }
        inFlight = (seq, task)
        let rows = await task.value
        if inFlight?.seq == seq { inFlight = nil }
        if seq >= (cached?.seq ?? Int.min) { cached = (seq, rows) }
        return rows
    }

    /// Moves only when a lift or manual session is saved, edited or removed.
    static var liftGeneration: Int {
        _ = observer
        return generation
    }

    /// The refresh counter the cached list belongs to, so a store can skip work when nothing changed.
    static func seq(_ repo: Repository) -> Int {
        _ = observer
        return repo.refreshSeq &* 4_096 &+ generation
    }
}
#endif
