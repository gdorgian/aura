#if os(iOS)
import ActivityKit
import Foundation
import WhoopStore

/// Starts and ends the Live Activity of an urge. It is there from the wearer's tap until the urge is answered, its counter
/// ends or rests, or half an hour has gone. iOS draws the time, so it is never updated.
@MainActor
final class SoberUrgeActivity {
    typealias State = SoberUrgeActivityAttributes.ContentState
    static let shared = SoberUrgeActivity()
    nonisolated static let lasts: TimeInterval = 30 * 60

    private var state: State?
    /// What the urge is for (`DetoxLog.Target.key`). Kept in the app: the activity itself holds nothing of it.
    private var target: String?
    /// The counter was on a break when the urge came, so its break ends nothing.
    private var rested = false
    /// iOS refused it, since a tap that launches Aura arrives before Aura is in front. Asked for again once it is.
    private var owed = false
    private var expiry: Task<Void, Never>?

    private init() {}

    nonisolated static func state(_ row: LogEntryRow) -> State {
        let start = Date(timeIntervalSince1970: TimeInterval(row.start ?? row.createdAt))
        return .init(urge: SoberUrge.number(row.id), startedAt: start, until: start.addingTimeInterval(lasts))
    }

    /// Whether the urge's banner has nothing left to stand for: it was answered, or its counter is gone or rests.
    nonisolated static func isOver(answer: Bool?, target: String?, shown: SoberStore.Shown, rested: Bool) -> Bool {
        guard answer == nil, let target else { return true }
        let running = shown.counters.contains { $0.target.key == target } || shown.goals.contains { $0.target.key == target }
        return !running && !(rested && shown.resting.contains { $0.target.key == target })
    }

    /// The urge began, went to another counter, or was opened again.
    func start(_ row: LogEntryRow) {
        let next = Self.state(row)
        guard next.until > Date() else { return }
        target = row.note
        rested = SoberStore.shared.shown.resting.contains { $0.target.key == row.note }
        guard state != next else { return }
        state = next
        show()
        expire(at: next.until)
    }

    private func expire(at until: Date) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    /// Ends whichever is up, also one from before a relaunch.
    @discardableResult
    func end() -> Task<Void, Never> {
        state = nil
        target = nil
        owed = false
        expiry?.cancel()
        expiry = nil
        AuraBannerFocus.shared.setUrge(nil)
        return remove()
    }

    /// Aura is in front: a refused start is asked for again, one whose time ran out while Aura was gone leaves, and one from
    /// before a relaunch gets its end back.
    func arrive(now: Date = Date()) {
        guard let up = state ?? own.first?.content.state else { return }
        if up.until <= now {
            end()
            return
        }
        state = up
        if owed { show() }
        if expiry == nil { expire(at: up.until) }
    }

    /// Aura's own banner has started and takes this one in.
    func join() {
        if state == nil { state = own.first?.content.state }
        if let state, state.until > Date() { show() }
    }

    /// Sober changed: the banner leaves with the counter it was for.
    func follow(_ repo: Repository) async {
        guard let up = state ?? own.first?.content.state, SoberStore.shared.readable else { return }
        let row = await repo.soberUrge(up.urge), shown = SoberStore.shared.shown
        // Another urge may have begun while the row was read.
        guard (state ?? own.first?.content.state)?.urge == up.urge else { return }
        // On screen its answer is newer than the row's, which is written a moment later.
        let screen = NoopNavigation.app.soberUrge.flatMap { SoberUrge.number($0.row.id) == up.urge ? $0 : nil }
        if Self.isOver(answer: screen.map { $0.row.answer } ?? row?.answer, target: target ?? row?.note, shown: shown, rested: rested) { end() }
    }

    /// "Passed", from the banner: the same answer on the same row as in Aura, once however often it is tapped.
    func pass(_ urge: String, repo: Repository) async {
        if let open = NoopNavigation.app.soberUrge, SoberUrge.number(open.row.id) == urge {
            if open.row.answer == nil {
                open.answer(true)
                open.step = .passed
            }
            await open.settled()
        } else if var row = await repo.soberUrge(urge), row.answer == nil {
            row.answer = true
            row.end = Int(Date().timeIntervalSince1970)
            await repo.saveSoberUrge(row)
        }
        await end().value
        // iOS suspends Aura again within moments of the tap.
        LiveActivityController.current?.pushNow()
    }

    private var own: [Activity<SoberUrgeActivityAttributes>] {
        Activity<SoberUrgeActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    private func show() {
        guard let state else { return }
        let hub = AuraBannerFocus.shared
        // A recorded workout keeps Aura's banner for itself, so the urge has its own beside it.
        if hub.carries, AppModel.shared?.activeWorkout == nil {
            owed = false
            hub.setUrge(state)
            remove()
            return
        }
        hub.setUrge(nil)
        let content = ActivityContent(state: state, staleDate: state.until)
        if let up = own.first {
            Task { await up.update(content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(attributes: SoberUrgeActivityAttributes(), content: content, pushType: nil)
            owed = false
        } catch { owed = true }
    }

    @discardableResult
    private func remove() -> Task<Void, Never> {
        let old = Activity<SoberUrgeActivityAttributes>.activities
        return Task { for activity in old { await activity.end(nil, dismissalPolicy: .immediate) } }
    }
}
#endif
