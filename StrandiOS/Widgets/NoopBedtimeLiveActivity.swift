#if os(iOS)
import ActivityKit
import Foundation
import StrandAnalytics
import UIKit

/// The evening's countdown to lights out on the Lock Screen, only when the wearer turned it on (Settings › Alerts ›
/// "Bedtime countdown"). iOS starts a Live Activity only with Aura on screen, so it starts when Today is opened in the
/// three hours before; the system counts down by itself, and it is updated only when the bedtime moves.
@MainActor
final class NoopBedtimeLiveActivity {
    static let shared = NoopBedtimeLiveActivity()

    private var activity: Activity<BedtimeActivityAttributes>?
    /// The last bedtime Today read, so the switch acts at once.
    private var tonight: EveningPlan.LightsOut?
    private var endTask: Task<Void, Never>?

    private init() {}

    func update(_ lightsOut: EveningPlan.LightsOut?) {
        tonight = lightsOut
        refresh()
    }

    /// Bring the Lock Screen in line with the switch and the bedtime.
    func refresh(now: Date = Date()) {
        if activity == nil || (activity?.activityState != .active && activity?.activityState != .stale) {
            activity = Activity<BedtimeActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
        }
        guard AuraNotices.isOn(.bedtimeActivity), let tonight,
              let countdown = EveningPlan.countdown(to: tonight.at, now: now) else {
            end()
            return
        }
        let state = Self.state(tonight)
        let content = ActivityContent(state: state, staleDate: tonight.at)
        if let activity {
            if activity.content.state != state { Task { await activity.update(content) } }
        } else {
            // Nothing new starts once it is time for bed.
            guard countdown != .now, UIApplication.shared.applicationState == .active,
                  ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            activity = try? Activity.request(attributes: BedtimeActivityAttributes(), content: content, pushType: nil)
        }
        // While Aura runs, as it does with the strap connected, "Time for bed" leaves by itself.
        endTask?.cancel()
        let leaves = tonight.at.addingTimeInterval(EveningPlan.after)
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, leaves.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.end()
        }
    }

    static func state(_ l: EveningPlan.LightsOut) -> BedtimeActivityAttributes.ContentState {
        .init(at: l.at,
              title: l.lights ? String(localized: "Lights out by \(AppClock.hourMinute(l.at))")
                  : String(localized: "Asleep by \(AppClock.hourMinute(l.at))"),
              detail: l.alarm.map { String(localized: "Alarm at \(AppClock.hourMinute($0))") },
              after: String(localized: "Time for bed"))
    }

    private func end() {
        endTask?.cancel()
        endTask = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
