#if os(iOS)
import ActivityKit
import Foundation
import StrandAnalytics
import UIKit

/// Starts, updates and ends the jet lag Live Activity (step D): the step to take now and its end, then the next
/// one. iOS lets an app start a Live Activity only in the foreground (Aura has no server), and ends one after some
/// hours; the plan's reload on each return starts it again while the trip is in its window
/// (`JetLagTrips.showsLive`). It is updated only when its words or times change.
@MainActor
final class NoopJetLagLiveActivity {
    static let shared = NoopJetLagLiveActivity()
    /// `--noop-jetlag-live`: with no trip stored, the walk's demo trip drives the activity, in any build.
    static let demoFlag = CommandLine.arguments.contains("--noop-jetlag-live")

    private var activity: Activity<JetLagActivityAttributes>?

    private init() {}

    func update(_ schedule: JetLagCoach.Schedule?, record: JetLagTripRecord?, now: Date = Date()) {
        var s = schedule, r = record
        if Self.demoFlag, s == nil || r == nil, let demo = NoopJetLagModel.demoRecord(now: now) {
            r = demo
            s = JetLagCoach.schedule(trip: demo.trip, baseline: demo.baseline)
        }
        if let a = activity, a.activityState != .active, a.activityState != .stale { activity = nil }
        if activity == nil {
            activity = Activity<JetLagActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
        }
        guard let s, let r, JetLagTrips.showsLive(s, trip: r.trip, at: now), let state = Self.state(s, at: now) else {
            if let activity { end(activity) }
            return
        }
        let content = ActivityContent(state: state, staleDate: state.now.ends)
        if let activity {
            if activity.content.state != state { Task { await activity.update(content) } }
            return
        }
        guard UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        activity = try? Activity.request(attributes: JetLagActivityAttributes(), content: content, pushType: nil)
    }

    /// The step at `t` and the one after it, in the phone's clock (the lock screen's), and the meter.
    static func state(_ s: JetLagCoach.Schedule, at t: Date) -> JetLagActivityAttributes.ContentState? {
        guard let now = step(s, at: t) else { return nil }
        let meter = s.mode == .shift ? JetLagCoach.meter(s, at: t).flatMap { m in
            m.reached ? nil : String(localized: "\(NoopJetLagText.hours(m.toGo)) h to go")
        } : nil
        return .init(now: now, next: step(s, at: now.ends.addingTimeInterval(1)), meter: meter)
    }

    private static func step(_ s: JetLagCoach.Schedule, at t: Date) -> JetLagActivityAttributes.Step? {
        guard let c = JetLagCoach.current(s, at: t) else { return nil }
        let zone = TimeZone.current.identifier
        let start = NoopJetLagText.clock(c.item.start, zone: zone), end = NoopJetLagText.clock(c.item.end, zone: zone)
        return .init(title: NoopJetLagAdvice.now(s, at: t).title,
                     detail: c.running ? String(localized: "Until \(end)") : "\(start) – \(end)",
                     symbol: NoopJetLagText.symbol(c.item.kind),
                     ends: c.running ? c.item.end : c.item.start)
    }

    private func end(_ a: Activity<JetLagActivityAttributes>) {
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }
}
#endif
