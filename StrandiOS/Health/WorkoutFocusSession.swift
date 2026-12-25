#if os(iOS)
import Foundation
import Combine
import HealthKit
import StrandImport

/// Runs a HealthKit workout session beside every live Noop Aura session (cardio or lifting), so iOS knows a
/// workout is under way: a Fitness Focus set to turn on when a workout starts does so, and the app keeps
/// workout-grade background time while the screen is off. iPhone workout sessions exist from iOS 26.
///
/// The session never saves anything. Its live builder is not used, so ending it writes no workout; the
/// finished session reaches Apple Health through Noop Aura's own export, exactly as before, and a second
/// copy from here would duplicate it.
///
/// If iOS or a crash kills Aura mid-session, HealthKit keeps the session running (Health is billed for it,
/// and Fitness Focus stays on after End). It is recovered at launch: kept for the restored Aura session,
/// or ended when there is none.
@MainActor
final class WorkoutFocusSession: NSObject {
    static let shared = WorkoutFocusSession()

    /// Settings → Fitness: "Fitness Focus during sessions". On unless turned off.
    static let enabledKey = "noop.fitnessFocusDuringSessions"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private var session: HKWorkoutSession?
    private var current: String?
    private var watchers: Set<AnyCancellable> = []
    private var store: HKHealthStore?
    /// A recovered session waiting for the Aura sessions to be followed.
    private var leftover: HKWorkoutSession?
    /// Strap-log sink, set at attach; lines before that wait in `pending`.
    private var log: ((String) -> Void)?
    private var pending: [String] = []
    private var recoveryAsked = false
    /// The live Aura session's key, even when starting its HealthKit session failed.
    private var wanted: String?

    /// Follow the cardio session on `model` and the lift session on `lift`. Called once at launch.
    func attach(model: AppModel, lift: LiftSessionController, store: HKHealthStore) {
        guard watchers.isEmpty else { return }
        self.store = store
        log = { [weak model] line in model?.live.append(log: AppModel.stamped(line)) }
        pending.forEach { log?($0) }
        pending.removeAll()
        // One recovery per launch: a second could hand back the same session and end it as a duplicate.
        if !recoveryAsked { recover(reason: "launch") }
        // A live cardio session publishes on every sample; only its identity matters here.
        let cardio = model.activeWorkoutPublisher
            .map { w in w.map { (key: "cardio|\($0.start.timeIntervalSince1970)", sport: $0.sport) } }
        let lifting = lift.engineChanges
            .map { e in e.map { (key: "lift|\($0.startTs)", sport: LiftingImporter.sport) } }
        cardio.combineLatest(lifting)
            .map { cardio, lifting in cardio ?? lifting }
            .removeDuplicates { $0?.key == $1?.key }
            .sink { [weak self] active in
                self?.wanted = active?.key
                if let active { self?.begin(key: active.key, sport: active.sport) } else { self?.finish(); self?.endLeftover() }
            }
            .store(in: &watchers)
        lift.isPausedChanges
            .removeDuplicates()
            .sink { [weak self] paused in
                // Only a real change: `resume` on a running session fails, and the first value arrives at launch.
                guard let session = self?.session else { return }
                if paused, session.state == .running { session.pause() }
                if !paused, session.state == .paused { session.resume() }
            }
            .store(in: &watchers)
    }

    /// Ask HealthKit for a session a killed Aura left running. Called at attach, and from the app delegate
    /// when iOS relaunches Aura to recover a workout (`shouldHandleActiveWorkoutRecovery`).
    func recover(reason: String) {
        guard #available(iOS 26.0, *), HKHealthStore.isHealthDataAvailable() else { return }
        recoveryAsked = true
        let store = self.store ?? HKHealthStore()
        store.recoverActiveWorkoutSession { found, error in
            let detail = error.map { " error=\($0.localizedDescription)" } ?? ""
            Task { @MainActor in self.take(found, reason: reason, detail: detail) }
        }
    }

    private func take(_ found: HKWorkoutSession?, reason: String, detail: String) {
        guard let found else {
            note("none\(detail)", reason: reason)
            return
        }
        guard found !== session, found !== leftover else { return }
        found.delegate = self
        note("found state=\(found.state.rawValue) type=\(found.workoutConfiguration.activityType.rawValue)",
             reason: reason)
        if let wanted {
            // An Aura session is live: the recovered one is its session. A duplicate started beside it (or one
            // iOS refused, since a background relaunch cannot start a session) is dropped.
            let duplicate = session
            session = found
            current = wanted
            duplicate?.end()
            note("kept for the live session", reason: reason)
        } else if watchers.isEmpty {
            leftover = found
        } else {
            found.end()
            note("ended, no live session", reason: reason)
        }
    }

    private func begin(key: String, sport: String) {
        guard key != current else { return }
        finish()
        guard Self.isEnabled, #available(iOS 26.0, *), let store, HKHealthStore.isHealthDataAvailable() else {
            endLeftover()
            return
        }
        let config = HKWorkoutConfiguration()
        config.activityType = HealthKitBridge.activityType(forSport: sport)
        config.locationType = (WorkoutCatalog.sport(named: sport)?.isDistanceSport ?? false) ? .outdoor : .indoor
        if let leftover {
            self.leftover = nil
            if leftover.workoutConfiguration.activityType == config.activityType {
                session = leftover
                current = key
                note("recovered session kept for the restored session", reason: "begin")
                return
            }
            leftover.end()
        }
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            session.delegate = self
            session.startActivity(with: Date())
            self.session = session
            current = key
        } catch {
            // No permission or no support: the Aura session carries on exactly as before.
            current = nil
        }
    }

    private func finish() {
        current = nil
        guard let session else { return }
        self.session = nil
        session.end()
    }

    private func endLeftover() {
        guard let leftover else { return }
        self.leftover = nil
        leftover.end()
        note("recovered session ended, no live session", reason: "follow")
    }

    private func note(_ text: String, reason: String) {
        let line = "Workout session (\(reason)): \(text)"
        if let log { log(line) } else { pending.append(line) }
    }
}

extension WorkoutFocusSession: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.note("failed: \(message)", reason: "delegate")
            // A failed call (such as a pause) leaves a running session running; forget only one that is over
            // or never started, or End could no longer end it.
            guard workoutSession.state == .ended || workoutSession.state == .notStarted else { return }
            if self.session === workoutSession { self.session = nil; self.current = nil }
            if self.leftover === workoutSession { self.leftover = nil }
        }
    }
}
#endif
