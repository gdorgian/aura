#if os(iOS)
import Foundation
import Observation
import UserNotifications
import StrandFitness

/// Aura's simple timer: a nap, eggs, the oven. Counts down in Aura's banner on the Lock Screen and in the Dynamic
/// Island (`AuraBannerFocus`), and at the end buzzes the strap and posts a notification.
///
/// The buzz is sent by the app at the end, which iOS allows while Aura runs in the background, as it does while the
/// strap is connected. That is not guaranteed, so the notification is scheduled with iOS at the start and arrives
/// whatever Aura is doing. The strap's own alarm slot is not used: it belongs to the wake alarm.
@MainActor
@Observable
final class AuraTimer {
    static let shared = AuraTimer()

    struct State: Codable, Equatable {
        var label: String
        /// The whole length, for the card's ring.
        var total: Int
        var endsAt: Date
        /// Whole seconds left while paused; nil while it runs.
        var pausedRemaining: Int?
        /// When time ran out; nil while it runs or is paused.
        var doneAt: Date?
        /// Work and rest rounds; nil for a plain timer. Optional, so a timer
        /// saved before intervals existed still reads back.
        var intervals: Intervals?
        /// Work rounds passed over with Skip, so they do not count as done. Optional, as `intervals`.
        var skippedRounds: Int?
        /// A plan of named steps with target times, such as a race; nil for any other timer. Optional, as `intervals`.
        var steps: [Step]?

        var isPaused: Bool { pausedRemaining != nil }
        var isDone: Bool { doneAt != nil }

        func remaining(at now: Date) -> Int {
            if doneAt != nil { return 0 }
            if let pausedRemaining { return pausedRemaining }
            return max(0, Int(endsAt.timeIntervalSince(now).rounded(.up)))
        }

        /// This timer moved to the start of its next phase; nil for a plain timer, a finished one and the last round.
        func skipped(at now: Date) -> State? {
            let elapsed = total - remaining(at: now)
            guard !isDone, let next = changes.first(where: { $0 > elapsed }) else { return nil }
            var s = self
            if intervals?.phase(elapsed: elapsed).working == true { s.skippedRounds = (skippedRounds ?? 0) + 1 }
            let left = total - next
            if isPaused { s.pausedRemaining = left } else { s.endsAt = now.addingTimeInterval(TimeInterval(left)) }
            return s
        }

        /// `seconds` more, for the step it is in when it has steps. Rounds keep their schedule.
        func extended(by seconds: Int, at now: Date) -> State? {
            guard !isDone, intervals == nil else { return nil }
            var s = self
            if let stage = stage(elapsed: total - remaining(at: now)) { s.steps?[stage.number - 1].seconds += seconds }
            s.total += seconds
            if let left = pausedRemaining { s.pausedRemaining = left + seconds } else { s.endsAt += TimeInterval(seconds) }
            return s
        }

        /// Seconds from the start at which a phase or a step begins, after the first.
        var changes: [Int] {
            guard let steps else { return intervals?.changes ?? [] }
            var t = 0
            return steps.dropLast().map { t += $0.seconds; return t }
        }

        /// Seconds from the start of the 3-2-1 ticks: before each round, and before each step.
        var countdown: [Int] {
            steps == nil ? intervals?.countdown ?? [] : changes.flatMap { [$0 - 3, $0 - 2, $0 - 1] }
        }

        /// What follows the round or step at `elapsed`, whole; nil in the last one.
        func next(elapsed: Int) -> Stage? {
            changes.first { $0 > elapsed }.flatMap { stage(elapsed: $0) }
        }

        /// Where `elapsed` seconds fall in the rounds or the steps; nil for a plain timer.
        func stage(elapsed: Int) -> Stage? {
            if let plan = intervals {
                let phase = plan.phase(elapsed: elapsed)
                return Stage(number: phase.round, count: plan.rounds, name: nil, working: phase.working, left: phase.left)
            }
            guard let steps, !steps.isEmpty else { return nil }
            let starts = [0] + changes
            let i = starts.lastIndex { $0 <= elapsed } ?? 0
            return Stage(number: i + 1, count: steps.count, name: steps[i].name, working: steps[i].working,
                         left: max(0, starts[i] + steps[i].seconds - elapsed))
        }
    }

    /// One step of a plan: what to do, its target time, and whether it is work or a change of kit.
    struct Step: Codable, Equatable {
        var name: String
        var seconds: Int
        var working = true
    }

    /// The round or step under way. A round has no name of its own: it is work or rest.
    struct Stage: Equatable {
        let number: Int
        let count: Int
        let name: String?
        let working: Bool
        let left: Int
    }

    /// `steps` stretched or squeezed to `total` seconds, each to a whole 5 s (never under 15).
    nonisolated static func scaled(_ steps: [Step], to total: Int) -> [Step] {
        let now = steps.reduce(0) { $0 + $1.seconds }
        guard now > 0 else { return steps }
        return steps.map {
            var s = $0
            s.seconds = max(15, Int((Double($0.seconds * total) / Double(now) / 5).rounded()) * 5)
            return s
        }
    }

    /// An interval plan: `rounds` of `work` seconds, with `rest` seconds between them (none after the last).
    struct Intervals: Codable, Equatable {
        var work: Int
        var rest: Int
        var rounds: Int
        var total: Int { rounds * work + max(0, rounds - 1) * rest }

        /// Where `elapsed` seconds fall: the round (1-based), whether it is work, and seconds left in that phase.
        func phase(elapsed: Int) -> (round: Int, working: Bool, left: Int) {
            var t = max(0, min(elapsed, total))
            for round in 1...max(1, rounds) {
                if t < work { return (round, true, work - t) }
                t -= work
                if round == rounds { break }
                if t < rest { return (round, false, rest - t) }
                t -= rest
            }
            return (rounds, true, 0)
        }

        /// Seconds from the start at which a phase begins, after the first: each rest and each later round.
        var changes: [Int] {
            var out: [Int] = [], t = 0
            for round in 1...max(1, rounds) {
                t += work
                if round == rounds { break }
                if rest > 0 { out.append(t) }
                t += rest
                out.append(t)
            }
            return out
        }

        /// Seconds from the start of the 3-2-1 ticks before each round after the first: the last three seconds of
        /// each rest (fewer when the rest is shorter).
        var countdown: [Int] {
            changes.filter { phase(elapsed: $0).working }.flatMap { c in
                (1...3).map { c - $0 }.filter { $0 >= c - rest }.reversed()
            }
        }

        static let tabata = Intervals(work: 20, rest: 10, rounds: 8)
        static let minuteOnOff = Intervals(work: 60, rest: 60, rounds: 10)
    }

    private(set) var state: State?
    @ObservationIgnored private var phaseTask: Task<Void, Never>?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var endTask: Task<Void, Never>?

    private static let key = "timer.state"
    private static let notificationID = "aura.timer.end"
    private static let stepNotificationIDs = (1...24).map { "aura.timer.step.\($0)" }
    /// "Time's up" stays in the banner this long.
    static let doneShownFor: TimeInterval = 60
    /// After this the card forgets a finished timer.
    static let doneKeptFor: TimeInterval = 10 * 60
    /// An end Aura missed while suspended is still buzzed if it is at most this late.
    private static let lateBuzzWithin: TimeInterval = 30

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            state = try? JSONDecoder().decode(State.self, from: data)
        }
    }

    /// From the app's start, so a timer set before a relaunch still ends with a buzz.
    func attach(_ model: AppModel) {
        self.model = model
        reconcile()
    }

    /// Catch up after Aura was suspended: an end that passed is marked, and buzzed only if it just passed.
    func reconcile(now: Date = Date()) {
        guard var s = state else { return }
        if let doneAt = s.doneAt, now.timeIntervalSince(doneAt) > Self.doneKeptFor {
            clear()
            return
        }
        if !s.isDone, !s.isPaused, s.endsAt <= now {
            if now.timeIntervalSince(s.endsAt) <= Self.lateBuzzWithin {
                finish(at: now)
            } else {
                s.doneAt = s.endsAt
                set(s)
                recordRounds(s)
            }
            return
        }
        set(s)
    }

    // MARK: - Actions

    func start(seconds: Int, label: String, now: Date = Date()) {
        guard seconds > 0 else { return }
        set(State(label: label, total: seconds, endsAt: now.addingTimeInterval(TimeInterval(seconds))))
    }

    /// Start work and rest rounds: the strap buzzes once as each rest starts and three times as each round starts.
    func start(intervals: Intervals, label: String, now: Date = Date()) {
        guard intervals.total > 0 else { return }
        set(State(label: label, total: intervals.total, endsAt: now.addingTimeInterval(TimeInterval(intervals.total)),
                  intervals: intervals))
    }

    /// Start a plan of steps: three strap buzzes as each piece of work starts, one as a change starts. iOS holds a
    /// notice for each step, so the plan goes on with the phone locked and Aura asleep.
    func start(steps: [Step], label: String, now: Date = Date()) {
        let total = steps.reduce(0) { $0 + $1.seconds }
        guard total > 0 else { return }
        set(State(label: label, total: total, endsAt: now.addingTimeInterval(TimeInterval(total)), steps: steps))
    }

    func pause(now: Date = Date()) {
        guard var s = state, !s.isPaused, !s.isDone else { return }
        s.pausedRemaining = s.remaining(at: now)
        set(s)
    }

    func resume(now: Date = Date()) {
        guard var s = state, let left = s.pausedRemaining else { return }
        s.pausedRemaining = nil
        s.endsAt = now.addingTimeInterval(TimeInterval(left))
        set(s)
    }

    func add(seconds: Int, now: Date = Date()) {
        if let s = state?.extended(by: seconds, at: now) { set(s) }
    }

    /// Go straight to the next phase or step, paused or running. The last one has none to go to.
    func skip(now: Date = Date()) {
        guard let s = state, let next = s.skipped(at: now) else { return }
        set(next)
        guard !next.isPaused, let stage = next.stage(elapsed: next.total - next.remaining(at: now)) else { return }
        // `apply` buzzes the changes still ahead; the one jumped to is now.
        model?.buzz(loops: stage.working ? 3 : 1, gate: HapticPrefs.intervals)
    }

    /// Cancel a running timer, or put a finished one away.
    func clear() {
        state = nil
        UserDefaults.standard.removeObject(forKey: Self.key)
        apply()
    }

    // MARK: - Ending

    private func finish(at now: Date) {
        guard var s = state, !s.isDone else { return }
        s.doneAt = now
        set(s)
        recordRounds(s)
        // Three firm buzzes, two seconds apart: one short buzz is easy to miss over a stove or in sleep.
        guard let model else { return }
        for i in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2 * i)) { [weak model] in
                model?.buzz(loops: 3, gate: HapticPrefs.intervals, fitbit: false)
            }
        }
    }

    /// A finished interval plan's rounds count to Interval Hours (`TrophyHistory`), once, when it ends.
    private func recordRounds(_ s: State) {
        guard let plan = s.intervals, let at = s.doneAt else { return }
        let rounds = plan.rounds - (s.skippedRounds ?? 0)
        guard rounds > 0 else { return }
        TrophyHistoryLog.record { $0.timerRounds.append(TrophyEvent(date: at, amount: Double(rounds))) }
    }

    private func set(_ s: State) {
        state = s
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: Self.key) }
        apply()
    }

    /// Seconds from the start of `s` at which a Fitbit pulses: each change of round or step, and three at the end.
    static func pulses(of s: State) -> [Int] {
        s.changes + [s.total, s.total + 2, s.total + 4]
    }

    /// The Fitbit's pulses, planned ahead: each takes seconds to reach it (`FitbitAirLink.plan`). A finished timer keeps
    /// the ones of its end. While it runs, the Fitbit's heart rate keeps Aura awake behind the lock.
    private func planFitbit() {
        let on = HapticPrefs.enabled(HapticPrefs.intervals) && FitbitAlarm.buzzes(strapBuzzes: false)
        guard on, let s = state, !s.isPaused else {
            FitbitAirLink.shared.plan(.timer, at: [])
            FitbitLiveLink.shared.need(.timer, false)
            return
        }
        let start = s.endsAt.addingTimeInterval(-TimeInterval(s.total))
        FitbitAirLink.shared.plan(.timer, at: Self.pulses(of: s).map { start.addingTimeInterval(TimeInterval($0)) })
        FitbitLiveLink.shared.need(.timer, !s.isDone)
    }

    /// Bring the banner, the end task and the notification in line with `state`.
    private func apply(now: Date = Date()) {
        endTask?.cancel()
        endTask = nil
        phaseTask?.cancel()
        phaseTask = nil
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID] + Self.stepNotificationIDs)
        planFitbit()
        let hub = AuraBannerFocus.shared
        guard let s = state else {
            hub.setTimer(nil)
            return
        }
        if let doneAt = s.doneAt {
            hub.setTimer(.init(label: s.label, endsAt: doneAt, done: true), until: doneAt.addingTimeInterval(Self.doneShownFor))
            return
        }
        if let left = s.pausedRemaining {
            hub.setTimer(.init(label: s.label, endsAt: now.addingTimeInterval(TimeInterval(left)), pausedRemaining: left))
            return
        }
        hub.setTimer(.init(label: s.label, endsAt: s.endsAt))

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Time's up")
        content.body = s.label
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.opens("today")
        let wait = max(1, s.endsAt.timeIntervalSince(now))
        center.add(UNNotificationRequest(identifier: Self.notificationID, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        let endsAt = s.endsAt
        let start = endsAt.addingTimeInterval(-TimeInterval(s.total))
        if s.steps != nil {
            for (at, id) in zip(s.changes, Self.stepNotificationIDs) {
                let wait = start.addingTimeInterval(TimeInterval(at)).timeIntervalSince(now)
                guard wait >= 1, let stage = s.stage(elapsed: at) else { continue }
                let step = UNMutableNotificationContent()
                step.title = stage.name ?? s.label
                step.body = String(localized: "Step \(stage.number) of \(stage.count) · \(NoopTimerCard.clock(stage.left))")
                step.sound = .default
                step.interruptionLevel = .timeSensitive
                step.threadIdentifier = Self.notificationID
                step.opens("today")
                center.add(UNNotificationRequest(identifier: id, content: step,
                                                 trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
            }
        }
        if !s.changes.isEmpty {
            // Each change while Aura runs (as it does in the background with the strap connected): one buzz for
            // rest, three for work, with a phone tick at 3, 2 and 1 before each round or step. A change missed while
            // suspended is not buzzed late.
            let events = (s.changes.map { ($0, false) } + s.countdown.map { ($0, true) })
                .map { (at: start.addingTimeInterval(TimeInterval($0.0)), tick: $0.1) }
                .filter { $0.at > now }.sorted { $0.at < $1.at }
            phaseTask = Task { [weak self] in
                for e in events {
                    try? await Task.sleep(for: .seconds(max(0, e.at.timeIntervalSinceNow)))
                    guard !Task.isCancelled, let self, self.state?.endsAt == endsAt else { return }
                    if e.tick { NoopHaptics.play(.tick); continue }
                    let working = s.stage(elapsed: Int(e.at.timeIntervalSince(start).rounded()))?.working == true
                    self.model?.buzz(loops: working ? 3 : 1, gate: HapticPrefs.intervals, fitbit: false)
                }
            }
        }
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.state?.endsAt == endsAt else { return }
            self.finish(at: Date())
        }
    }
}
#endif
