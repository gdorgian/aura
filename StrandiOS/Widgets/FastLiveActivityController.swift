#if os(iOS)
import ActivityKit
import Foundation
import UIKit
import UserNotifications

/// Starts, updates and ends the fast's Live Activity, and marks the goal: a notification at the goal and, while
/// Aura runs, a strap buzz.
///
/// iOS only lets an app start a Live Activity from the foreground (Aura has no server), so it starts when the app is
/// open during a fast and is only updated or ended after that. While Aura's heart-rate banner runs, the fast rides
/// in it instead (`AuraBannerFocus`), as the water glass and the streak do.
@MainActor
final class FastLiveActivityController {
    static let shared = FastLiveActivityController()
    private static let notificationID = "noop.fast.goal"

    private var activity: Activity<FastActivityAttributes>?
    private weak var model: AppModel?
    private var buzzTask: Task<Void, Never>?
    private var buzzedFor: Int?

    private init() {}

    private var foodChanges: Task<Void, Never>?

    /// A meal that arrives with Aura off screen moves the banner and the goal notification too.
    func attach(_ model: AppModel) {
        self.model = model
        guard foodChanges == nil else { return }
        foodChanges = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: FoodLog.didChange).map({ _ in () }) {
                await self?.refresh(fromIntent: false)
            }
        }
    }

    // MARK: From the Lock Screen, Control Center and Shortcuts

    /// A start from outside the app. Never before the safety screen has been seen.
    func startFromIntent() async -> Bool {
        guard UserDefaults.standard.bool(forKey: FastLog.safetySeenKey), let repo = model?.repo else { return false }
        let rule = NutritionGoals.load().fastRule
        if await repo.currentFast(rule: rule)?.started == true { return false }
        await repo.startFast(day: NoopCycleDay.day(for: Date()), source: .control)
        await refresh(fromIntent: true)
        return true
    }

    func endFromIntent() async -> Bool {
        guard let repo = model?.repo else { return false }
        guard let row = await repo.currentFast(rule: NutritionGoals.load().fastRule)?.row else { return false }
        await repo.endFast(row)
        await refresh(fromIntent: true)
        return true
    }

    func toggleFromIntent() async -> Bool {
        guard let repo = model?.repo else { return false }
        if await repo.currentFast(rule: NutritionGoals.load().fastRule)?.started == true { return await endFromIntent() }
        return await startFromIntent()
    }

    /// Reads the fast again and brings the banner in line. An intent may start a banner with Aura off screen.
    private func refresh(fromIntent: Bool) async {
        guard let repo = model?.repo else { return }
        let goals = NutritionGoals.load()
        let fast = await repo.currentFast(rule: goals.fastRule)
        update(fast: fast, goalHours: goals.fastGoalHours, fromIntent: fromIntent)
        LiveActivityController.current?.pushNow()
    }

    /// Bring the banner, the goal notification and the buzz in line with `fast`. Nil (or a fast Today would not
    /// show) clears them.
    func update(fast: FastLog.State?, goalHours: Int, now: Date = Date(), fromIntent: Bool = false) {
        adoptExisting()
        let shown = NoopFastingStackCard.shows(fast, now: now) ? fast : nil
        let state = shown.map { Self.state($0, goalHours: goalHours, now: now) }
        planGoal(shown, goalHours: goalHours, now: now)

        let hub = AuraBannerFocus.shared
        if hub.carries {
            hub.setFast(state)
            if let activity { end(activity) }
            return
        }
        hub.setFast(nil)
        guard let state else {
            if let activity { end(activity) }
            return
        }
        if let activity {
            if activity.content.state != state { Task { await activity.update(ActivityContent(state: state, staleDate: nil)) } }
            return
        }
        guard fromIntent || UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: FastActivityAttributes(),
                                         content: ActivityContent(state: state, staleDate: nil), pushType: nil)
    }

    static func state(_ fast: FastLog.State, goalHours: Int, now: Date) -> FastActivityAttributes.ContentState {
        let start = Date(timeIntervalSince1970: TimeInterval(fast.start))
        let goalAt = start.addingTimeInterval(TimeInterval(goalHours * 3600))
        return .init(startedAt: start, goalAt: goalAt, goalHours: goalHours,
                     title: String(localized: "Fasting · \(goalHours) h goal"),
                     detail: goalAt > now ? String(localized: "Done at \(goalAt.formatted(date: .omitted, time: .shortened))")
                                          : String(localized: "Past your goal"),
                     canEnd: fast.started)
    }

    /// One notification at the goal, and a strap buzz then if Aura is still running.
    private func planGoal(_ fast: FastLog.State?, goalHours: Int, now: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        buzzTask?.cancel()
        guard let fast else { return }
        let goalAt = Date(timeIntervalSince1970: TimeInterval(fast.start + goalHours * 3600))
        let wait = goalAt.timeIntervalSince(now)
        guard wait > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(goalHours) hours fasted")
        content.body = String(localized: "You reached your goal. Eat when you are ready.")
        content.sound = .default
        content.opens("fasting")
        center.add(UNNotificationRequest(identifier: Self.notificationID, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)))
        let start = fast.start
        buzzTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, self.buzzedFor != start else { return }
            self.buzzedFor = start
            self.model?.buzzWrist(loops: 2)
        }
    }

    private func adoptExisting() {
        guard activity == nil else { return }
        activity = Activity<FastActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    private func end(_ activity: Activity<FastActivityAttributes>) {
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
