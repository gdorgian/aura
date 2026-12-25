#if os(iOS)
import Foundation
import Combine
import ActivityKit

/// What Aura's one Live Activity shows instead of the pulse, chosen by context.
///
/// iOS opens one banner on the Lock Screen and stacks the rest behind it, so a water reminder in a second banner
/// was easy to miss, and a banner can only be STARTED while Aura is on screen. The heart-rate banner runs whenever
/// the strap is connected, and an existing banner may be updated from the background. So while it runs, the water,
/// streak and fast controllers hand their state here instead of starting banners of their own, and the heart-rate
/// banner shows the one that matters most (`pick`). With no heart-rate banner they behave as before.
/// A strap sync is not one of them: it has its own banner beside this one and never changes it.
@MainActor
final class AuraBannerFocus {
    static let shared = AuraBannerFocus()

    /// Fires on every hand-over, so the banner is pushed at once rather than at the next heart-rate tick.
    let changed = PassthroughSubject<Void, Never>()

    private(set) var timer: NOOPActivityAttributes.Countdown?
    private(set) var timerUntil: Date?
    private(set) var water: WaterActivityAttributes.ContentState?
    private(set) var waterUntil: Date?
    private(set) var streak: StreakActivityAttributes.ContentState?
    private(set) var streakUntil: Date?
    private(set) var fast: FastActivityAttributes.ContentState?
    private(set) var urge: SoberUrgeActivityAttributes.ContentState?

    private init() {}

    /// Whether Aura's banner is running and takes the others' state. Read by each controller before it starts,
    /// updates or ends a banner of its own.
    var carries: Bool { LiveActivityController.current?.isCarrying == true }

    func setTimer(_ state: NOOPActivityAttributes.Countdown?, until: Date? = nil) {
        guard timer != state || timerUntil != until else { return }
        timer = state; timerUntil = until; changed.send()
    }

    /// `until`: a closing state ("Goal met", "Streak kept") shows until then.
    func setWater(_ state: WaterActivityAttributes.ContentState?, until: Date? = nil) {
        guard water != state || waterUntil != until else { return }
        water = state; waterUntil = until; changed.send()
    }

    func setStreak(_ state: StreakActivityAttributes.ContentState?, until: Date? = nil) {
        guard streak != state || streakUntil != until else { return }
        streak = state; streakUntil = until; changed.send()
    }

    func setFast(_ state: FastActivityAttributes.ContentState?) {
        guard fast != state else { return }
        fast = state; changed.send()
    }

    func setUrge(_ state: SoberUrgeActivityAttributes.ContentState?) {
        guard urge != state else { return }
        urge = state; changed.send()
    }

    /// Aura's banner has just started: a water, streak or fast banner already on the Lock Screen gives its state
    /// over and leaves, so the two never stack.
    func absorbStandalone() {
        SoberUrgeActivity.shared.join()
        for act in Activity<WaterActivityAttributes>.activities {
            if act.activityState == .active || act.activityState == .stale { setWater(act.content.state) }
            Task { await act.end(nil, dismissalPolicy: .immediate) }
        }
        for act in Activity<StreakActivityAttributes>.activities {
            if act.activityState == .active || act.activityState == .stale { setStreak(act.content.state) }
            Task { await act.end(nil, dismissalPolicy: .immediate) }
        }
        for act in Activity<FastActivityAttributes>.activities {
            if act.activityState == .active || act.activityState == .stale { setFast(act.content.state) }
            Task { await act.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func focus(now: Date = Date()) -> NOOPActivityAttributes.Focus? {
        Self.pick(timer: timer, timerUntil: timerUntil, water: water, waterUntil: waterUntil,
                  streak: streak, streakUntil: streakUntil, fast: fast, urge: urge, now: now)
    }

    /// The order: an urge under way, then Aura's timer running (or "Time's up" for a moment), then water once a glass behind (or "Goal met"
    /// for a while), then a streak at risk before midnight (or "Kept" for a while), then a running fast. Nil leaves the pulse.
    nonisolated static func pick(timer: NOOPActivityAttributes.Countdown? = nil, timerUntil: Date? = nil,
                                 water: WaterActivityAttributes.ContentState?, waterUntil: Date?,
                                 streak: StreakActivityAttributes.ContentState?, streakUntil: Date?,
                                 fast: FastActivityAttributes.ContentState? = nil,
                                 urge: SoberUrgeActivityAttributes.ContentState? = nil,
                                 now: Date) -> NOOPActivityAttributes.Focus? {
        func open(_ until: Date?) -> Bool { until.map { now < $0 } ?? true }
        // Nothing else on the phone is worth more in that half hour.
        if let urge, urge.until > now { return .init(urge: urge) }
        if let timer, open(timerUntil) { return .init(timer: timer) }
        if let water {
            let shows = water.goalMet ? waterUntil.map { now < $0 } ?? false : water.behindAt <= now
            if shows { return .init(water: water) }
        }
        if let streak, streak.deadline > now, open(streakUntil) { return .init(streak: streak) }
        // A fast is the quietest: it shows when nothing else needs the banner.
        if let fast { return .init(fast: fast) }
        return nil
    }
}
#endif
