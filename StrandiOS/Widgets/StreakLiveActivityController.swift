#if os(iOS)
import ActivityKit
import Foundation
import StrandFitness
import UIKit

/// Starts, updates and ends the streak countdown Live Activity for the wear streak (U13a): the band still off in the
/// evening, with the wear left today.
///
/// WHO MAY START IT. iOS only lets an app start a Live Activity from the foreground unless a server pushes
/// one, and Noop has no server. So it starts when the app is open in the evening while today is not worn yet, and from then on the background streak check (`StreakCheckBackgroundScheduler`) and any
/// later re-plan only update or end it. Without a session it ends itself at midnight: the content goes
/// stale then, and the next re-plan removes it.
///
/// Rides the "Streak at risk" switch, so turning the evening nudge off turns this off too.
@MainActor
final class StreakLiveActivityController {
    static let shared = StreakLiveActivityController()

    /// The hour from which an at-risk streak gets a countdown, matching the evening nudge's spirit: early
    /// enough to act on, late enough that a day without the band is a real risk.
    static let opensAtHour = 18
    /// How long "Streak kept" stays before the activity leaves.
    private static let keptShownFor: TimeInterval = 60 * 30

    private var activity: Activity<StreakActivityAttributes>?
    private let authInfo = ActivityAuthorizationInfo()
    private var isStarting = false

    private init() {}

    /// Reconcile the activity with the streak as just read. Safe to call from any re-plan, foreground or
    /// background; only the foreground can start one.
    /// - Parameters: `days` the run; `atRisk` the band still off today with a run to lose; `wornToday` today counted;
    ///   `wearLeft` the wear today still needs; `freezeHeld` a freeze would hold the day.
    func update(days: Int, atRisk: Bool, wornToday: Bool, wearLeft: TimeInterval, freezeHeld: Bool, enabled: Bool,
                now: Date = Date(), calendar: Calendar = .current) {
        #if DEBUG
        // A preview stays up; the real record would answer it straight away.
        if CommandLine.arguments.contains("--streak-countdown") { return }
        #endif
        adoptExisting()
        let today = calendar.startOfDay(for: now)
        let deadline = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86_400)

        // Left from an earlier day: its midnight has passed, so its question is answered.
        if let activity, activity.content.state.deadline <= now {
            end(activity, final: nil)
            return
        }
        let hub = AuraBannerFocus.shared
        guard enabled, days > 0 else {
            hub.setStreak(nil)
            if let activity { end(activity, final: nil) }
            return
        }
        // Aura's banner is running: it shows the countdown in its place (`AuraBannerFocus`), from the same hour.
        if hub.carries {
            if let activity { end(activity, final: nil) }
            if atRisk {
                hub.setStreak(calendar.component(.hour, from: now) >= Self.opensAtHour
                              ? Self.atRisk(days: days, deadline: deadline, wearLeft: wearLeft, freezeHeld: freezeHeld) : nil)
            } else if hub.streak?.phase == .atRisk, wornToday {
                hub.setStreak(Self.kept(days: days, deadline: deadline),
                              until: now.addingTimeInterval(Self.keptShownFor))
            } else if hub.streak?.phase != .kept {
                hub.setStreak(nil)
            }
            return
        }
        hub.setStreak(nil)

        if atRisk {
            let state = Self.atRisk(days: days, deadline: deadline, wearLeft: wearLeft, freezeHeld: freezeHeld)
            if let activity {
                if activity.content.state != state { push(activity, state, staleAt: deadline) }
                return
            }
            guard UIApplication.shared.applicationState == .active,
                  calendar.component(.hour, from: now) >= Self.opensAtHour,
                  authInfo.areActivitiesEnabled else { return }
            request(state, staleAt: deadline)
        } else if let activity, activity.content.state.phase == .atRisk, wornToday {
            end(activity, final: Self.kept(days: days, deadline: deadline), dismissAt: now.addingTimeInterval(Self.keptShownFor))
        } else if let activity, activity.content.state.phase == .atRisk {
            // Held without wear (a pause): nothing to celebrate, just stop counting.
            end(activity, final: nil)
        }
    }

    #if DEBUG
    /// `--streak-countdown <atRisk|kept>` shows the activity with today's real deadline, for checking its
    /// layout on the Lock Screen at any hour.
    func previewIfRequested(now: Date = Date()) {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--streak-countdown"), args.indices.contains(flag + 1) else { return }
        adoptExisting()
        let deadline = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        let state = args[flag + 1] == "kept" ? Self.kept(days: 13, deadline: deadline) : Self.atRisk(days: 12, deadline: deadline, wearLeft: 100 * 60, freezeHeld: false)
        if let activity { push(activity, state, staleAt: deadline) } else { request(state, staleAt: deadline) }
    }
    #endif

    // MARK: - Words

    static func atRisk(days: Int, deadline: Date, wearLeft: TimeInterval, freezeHeld: Bool) -> StreakActivityAttributes.ContentState {
        let left = AuraNotices.duration(wearLeft / 60)
        return .init(phase: .atRisk, days: days, deadline: deadline,
                     title: String(localized: "Keep your \(days)-day streak"),
                     detail: freezeHeld ? String(localized: "\(left) of wear left today, or a freeze will hold it.")
                                        : String(localized: "\(left) of wear left today. Put your band on."))
    }

    static func kept(days: Int, deadline: Date) -> StreakActivityAttributes.ContentState {
        .init(phase: .kept, days: days, deadline: deadline,
              title: String(localized: "Streak kept"),
              detail: String(localized: "Day \(days). See you tomorrow."))
    }

    // MARK: - ActivityKit

    /// After a relaunch the activity is still on the Lock Screen but this controller has forgotten it.
    private func adoptExisting() {
        guard activity == nil else { return }
        activity = Activity<StreakActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    private func request(_ state: StreakActivityAttributes.ContentState, staleAt: Date) {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        do {
            activity = try Activity.request(attributes: StreakActivityAttributes(),
                                            content: ActivityContent(state: state, staleDate: staleAt),
                                            pushType: nil)
        } catch {
            activity = nil
        }
    }

    private func push(_ activity: Activity<StreakActivityAttributes>, _ state: StreakActivityAttributes.ContentState,
                      staleAt: Date) {
        Task { await activity.update(ActivityContent(state: state, staleDate: staleAt)) }
    }

    private func end(_ activity: Activity<StreakActivityAttributes>, final state: StreakActivityAttributes.ContentState?,
                     dismissAt: Date? = nil) {
        self.activity = nil
        Task {
            let content = state.map { ActivityContent(state: $0, staleDate: nil) }
            await activity.end(content, dismissalPolicy: dismissAt.map { .after($0) } ?? .immediate)
        }
    }
}
#endif
