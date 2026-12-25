import Foundation

/// When NOOP's Live HR banner (the Lock Screen / Dynamic Island Live Activity) is worth a push.
///
/// WHY THIS EXISTS. The banner is driven off the live heart-rate stream, which ticks about once a second for as
/// long as a strap stays connected, and it used to be pushed on the first tick more than 2 s after the last
/// push — every ~3 s, 1,200 times an hour — whether or not anything on it had changed. Each push wakes the
/// widget extension to re-render the Lock Screen and the Dynamic Island, and ActivityKit budgets how often an
/// app may update an activity. The banner shows three numbers — the smoothed
/// heart rate, recovery and effort — and the smoothed heart rate is a 10-second median that holds still across
/// most ticks, so most of those pushes re-drew exactly what was already on screen.
///
/// So the banner is pushed when what it shows has changed (still no more often than `minimumSpacing`), and an
/// unchanged banner is re-pushed only often enough to keep its stale date ahead of it. What the banner shows,
/// and how soon a new number reaches it, is unchanged. This is the rule Android's connection notification has
/// followed since #216: re-post only when a rendered field changes.
///
/// Pure and platform-free so `StrandTests` covers it: `StrandTests` runs on macOS and cannot exercise
/// ActivityKit, so the rule has to live outside the controller to be unit tested at all. (The controller
/// itself IS compiled in CI, by `app-build.yml`'s `NOOPiOS` leg.)
enum LiveHRBannerPushPolicy {

    /// The shortest time between two pushes while Aura is on screen: well under ActivityKit's update budget.
    static let minimumSpacing: TimeInterval = 2
    /// The shortest time between two pushes while Aura is off screen. Every push makes iOS redraw and store the
    /// banner in the widget extension: at 2 s, a tester's extension hit iOS's CPU limit (16 s in 17 s) and wrote
    /// 1,074 MB in a day, and iOS stopped it, freezing the banner (6 Dec 2026). 15 s is about 5 times fewer pushes.
    static let offScreenSpacing: TimeInterval = 15

    /// `shown` is what the banner was last pushed with (nil when this controller has pushed nothing yet, so the
    /// first update always goes out), `next` what it would show now, and `reading` its heart rate. `sinceLastPush`
    /// is how long ago the last push was; `staleAfter` is the stale date each push carries. An unchanged banner is
    /// re-pushed once half of that has passed, so it never reaches its stale date while the strap is connected.
    ///
    /// The number giving way to the dash, or coming back, is pushed at once, whatever the spacing. It is often the
    /// last thing that happens: a strap taken off the wrist sends WRIST_OFF and then nothing, so no later tick
    /// retries a push skipped for spacing, and a tester's banner kept "91" for minutes after the strap came off
    /// (24 Sep 2026) until iOS's stale date drew the dash.
    static func due<Content: Equatable>(shown: Content?, next: Content, reading: KeyPath<Content, Int?>,
                                        sinceLastPush: TimeInterval, staleAfter: TimeInterval,
                                        spacing: TimeInterval = minimumSpacing) -> Bool {
        if let shown, (shown[keyPath: reading] == nil) != (next[keyPath: reading] == nil) { return true }
        guard sinceLastPush > spacing else { return false }
        return shown != next || sinceLastPush >= staleAfter / 2
    }

    /// Off screen, a banner whose only change is the recent-reading graph or the time is pushed at most this often.
    /// The graph gains a point every 15 s, so it alone made a push every 15 s.
    static let offScreenRefresh: TimeInterval = 60
    /// The stale date an off-screen push carries: later than the next planned refresh, so a worn strap never shows
    /// the dash between two of them. A strap that goes quiet shows the dash up to a minute later than on screen.
    static let offScreenStaleAfter: TimeInterval = 90
    /// Off screen, a heart rate within this of the last pushed one counts as steady: a worn
    /// strap's reading moves on nearly every tick. Measured from the last push, so a slow drift still goes out once
    /// it adds up to this.
    static let offScreenSteadyBPM = 5

    /// The rule the controller applies. `onScreen` is whether Aura is in front now, `lastPushOnScreen` whether it was
    /// at the last push, and `lastStaleAfter` the stale interval that push carried. `steady` is the banner without
    /// its recent-reading graph.
    ///
    /// On screen the rule above applies unchanged, and the first update after Aura comes to the front is pushed at
    /// once, so the banner never shows an off-screen age. `owed` is a push asked for at once (the device unlocked).
    /// Off screen a real change (anything but the graph, the time and a heart rate move under `offScreenSteadyBPM`)
    /// goes out after `offScreenSpacing`; the rest waits for `offScreenRefresh`, or for half the stale interval when the last push
    /// carried the short on-screen one. `crossesLine`: the move crosses a line the banner draws from the heart rate
    /// itself (the wearer's ceiling), so it is a real change however small.
    static func due<Content: Equatable>(shown: Content?, next: Content, reading: WritableKeyPath<Content, Int?>,
                                        sinceLastPush: TimeInterval, lastStaleAfter: TimeInterval,
                                        onScreen: Bool, lastPushOnScreen: Bool, owed: Bool = false,
                                        crossesLine: Bool = false,
                                        steady: (Content) -> Content) -> Bool {
        if owed || (onScreen && !lastPushOnScreen) { return true }
        if onScreen {
            return due(shown: shown, next: next, reading: reading, sinceLastPush: sinceLastPush,
                       staleAfter: lastStaleAfter, spacing: minimumSpacing)
        }
        if let shown, (shown[keyPath: reading] == nil) != (next[keyPath: reading] == nil) { return true }
        guard sinceLastPush > offScreenSpacing else { return false }
        guard let shown else { return true }
        // A heart rate within `offScreenSteadyBPM` of the pushed one is compared as the pushed one. Everything else
        // the banner draws (the zone it falls in included) still counts.
        var held = steady(next)
        if !crossesLine, let pushed = shown[keyPath: reading], let now = held[keyPath: reading],
           abs(now - pushed) < offScreenSteadyBPM {
            held[keyPath: reading] = pushed
        }
        return steady(shown) != held || sinceLastPush >= offScreenRefreshAfter(staleAfter: lastStaleAfter)
    }

    /// When an unchanged off-screen banner is pushed again: always before the stale date the last push carried.
    static func offScreenRefreshAfter(staleAfter: TimeInterval) -> TimeInterval {
        staleAfter >= offScreenStaleAfter ? offScreenRefresh : staleAfter / 2
    }
}
