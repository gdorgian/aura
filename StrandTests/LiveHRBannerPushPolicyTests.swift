import XCTest
@testable import NOOP_Staging

/// When the Live HR banner is pushed. It shows three numbers and used to be pushed on the first heart-rate tick more
/// than 2 s after the last push — every ~3 s while a strap was connected — whether or not any of them had moved.
final class LiveHRBannerPushPolicyTests: XCTestCase {

    private struct Shown: Equatable { var bpm: Int?; var recovery: Int?; var effort: Int? }
    private let staleAfter: TimeInterval = 120

    func testTheFirstPushAlwaysGoesOut() {
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: nil as Shown?, next: Shown(bpm: 62),
                                                 reading: \.bpm, sinceLastPush: .infinity, staleAfter: staleAfter))
    }

    func testAnUnchangedBannerIsNotPushedAgain() {
        let same = Shown(bpm: 62, recovery: 71, effort: 4)
        for since: TimeInterval in [3, 10, 30, 59] {
            XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: same, next: same, reading: \.bpm, sinceLastPush: since,
                                                      staleAfter: staleAfter), "\(since) s")
        }
    }

    /// Each push carries a stale date `staleAfter` ahead; an unchanged banner is re-pushed at half of that, so a
    /// connected strap never lets it go stale.
    func testAnUnchangedBannerIsRepushedBeforeItGoesStale() {
        let same = Shown(bpm: 62, recovery: 71, effort: 4)
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: same, next: same, reading: \.bpm, sinceLastPush: 60,
                                                 staleAfter: staleAfter))
    }

    /// A change reaches the banner as soon as before: any field, after the same 2 s spacing.
    func testAChangeIsPushedAfterTheSameSpacingAsBefore() {
        let shown = Shown(bpm: 62, recovery: 71, effort: 4)
        for next in [Shown(bpm: 63, recovery: 71, effort: 4), Shown(bpm: 62, recovery: 72, effort: 4),
                     Shown(bpm: 62, recovery: 71, effort: 5)] {
            XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: 2,
                                                      staleAfter: staleAfter))
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: 2.5,
                                                     staleAfter: staleAfter))
        }
    }

    /// The strap taken off the wrist sends WRIST_OFF and then nothing: a dash held back for the spacing would never be
    /// retried, and the last number would stand until iOS's stale date. It goes out at once, and so does the number
    /// coming back; everything else still waits for the spacing.
    func testTheNumberGivingWayToTheDashOrComingBackIsPushedAtOnce() {
        let number = Shown(bpm: 91, recovery: 71, effort: 4)
        let dash = Shown(bpm: nil, recovery: 71, effort: 4)
        for since: TimeInterval in [0, 0.5, 2] {
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: number, next: dash, reading: \.bpm, sinceLastPush: since,
                                                     staleAfter: staleAfter), "number -> dash after \(since) s")
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: dash, next: number, reading: \.bpm, sinceLastPush: since,
                                                     staleAfter: staleAfter), "dash -> number after \(since) s")
            XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: dash, next: Shown(bpm: nil, recovery: 72, effort: 4),
                                                      reading: \.bpm, sinceLastPush: since, staleAfter: staleAfter))
        }
    }

    /// The cost this exists for: an hour of ticks once a second with a heart rate that holds still. The old rule
    /// (any tick more than 2 s after the last push) made that 1,200 pushes of the same banner; now it is 60.
    func testAnHourOfASteadyReadingIsOnePushAMinute() {
        let steady = Shown(bpm: 58, recovery: 80, effort: 2)
        var shown: Shown?
        var lastPush = -TimeInterval.infinity
        var pushes = 0
        for second in 0..<3600 {
            let now = TimeInterval(second)
            if LiveHRBannerPushPolicy.due(shown: shown, next: steady, reading: \.bpm, sinceLastPush: now - lastPush,
                                          staleAfter: staleAfter) {
                pushes += 1; shown = steady; lastPush = now
            }
        }
        XCTAssertEqual(pushes, 60)
    }

    /// Off screen, a heart rate that moves every second reaches the banner at most every 15 s: an hour is 225
    /// pushes, not 1,200, so iOS no longer stops the widget extension for its CPU and disk use (6 Dec 2026).
    func testOffScreenAMovingReadingIsPushedAtMostEvery15Seconds() {
        var shown: Shown?
        var lastPush = -TimeInterval.infinity
        var pushes = 0
        for second in 0..<3600 {
            let now = TimeInterval(second)
            let next = Shown(bpm: 60 + second % 7, recovery: 80, effort: 2)
            if LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: now - lastPush,
                                          staleAfter: 30, spacing: LiveHRBannerPushPolicy.offScreenSpacing) {
                pushes += 1; shown = next; lastPush = now
            }
        }
        XCTAssertEqual(pushes, 225)
    }

    /// Off screen too, the dash (strap off, link down) and the number coming back go out at once.
    func testOffScreenTheDashStillGoesOutAtOnce() {
        let shown = Shown(bpm: 62, recovery: 71, effort: 4)
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: shown, next: Shown(bpm: nil, recovery: 71, effort: 4), reading: \.bpm,
                                                 sinceLastPush: 1, staleAfter: 30, spacing: LiveHRBannerPushPolicy.offScreenSpacing))
        XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: shown, next: Shown(bpm: 63, recovery: 71, effort: 4), reading: \.bpm,
                                                  sinceLastPush: 10, staleAfter: 30, spacing: LiveHRBannerPushPolicy.offScreenSpacing))
    }

    /// Each tick stamps the banner with its own time; that alone is no reason to wake the widget (10 Nov 2026: a push
    /// every 2 s, ~80 % of Aura's background CPU). A real change still goes out at the usual spacing.
    @MainActor func testATickThatOnlyMovesTheTimeIsNotAPush() {
        let t0 = Date()
        let a = NOOPActivityAttributes.ContentState(bpm: 62, recovery: 71, bonded: true, effort: 4, sampledAt: t0,
                                                    lastBPM: 62, lastSampledAt: t0)
        var b = a
        b.sampledAt = t0.addingTimeInterval(3)
        b.lastSampledAt = t0.addingTimeInterval(3)
        XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: LiveActivityController.untimed(a), next: LiveActivityController.untimed(b),
                                                  reading: \.bpm, sinceLastPush: 3, staleAfter: 30))
        b.bpm = 64
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: LiveActivityController.untimed(a), next: LiveActivityController.untimed(b),
                                                 reading: \.bpm, sinceLastPush: 3, staleAfter: 30))
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: LiveActivityController.untimed(a), next: LiveActivityController.untimed(a),
                                                 reading: \.bpm, sinceLastPush: 16, staleAfter: 30), "refreshed every 15 s")
    }

    // MARK: Off screen: the graph and the time once a minute

    private struct Banner: Equatable { var bpm: Int?; var zone: Int?; var graph: [Int]? }
    private static func steady(_ b: Banner) -> Banner { var c = b; c.graph = nil; return c }

    /// Drives the rule one tick a second and returns the push times. Each push carries the stale interval the
    /// controller gives it (30 s on screen, 90 s off), and the test checks that no tick finds the banner stale.
    private func run(seconds: Int, onScreen: (Int) -> Bool, banner: (Int) -> Banner, owed: (Int) -> Bool = { _ in false },
                     file: StaticString = #filePath, line: UInt = #line) -> [Int] {
        var shown: Banner?
        var lastPush = -1_000_000
        var lastOn = false
        var lastStale: TimeInterval = 30
        var pushes: [Int] = []
        for t in 0..<seconds {
            let on = onScreen(t)
            if shown != nil {
                XCTAssertLessThan(TimeInterval(t - lastPush), lastStale, "stale at \(t) s", file: file, line: line)
            }
            if LiveHRBannerPushPolicy.due(shown: shown, next: banner(t), reading: \.bpm,
                                          sinceLastPush: TimeInterval(t - lastPush), lastStaleAfter: lastStale,
                                          onScreen: on, lastPushOnScreen: lastOn, owed: owed(t),
                                          steady: Self.steady) {
                shown = banner(t); lastPush = t; lastOn = on
                lastStale = on ? 30 : LiveHRBannerPushPolicy.offScreenStaleAfter
                pushes.append(t)
            }
        }
        return pushes
    }

    /// The 15 s pattern: a steady reading whose graph gains a point every 15 s. Off screen it was 240 pushes an
    /// hour; now it is one a minute, and the banner never reaches its stale date between them.
    func testOffScreenAGraphThatOnlyGainsPointsIsPushedOnceAMinute() {
        let pushes = run(seconds: 3600, onScreen: { _ in false },
                         banner: { t in Banner(bpm: 58, zone: 1, graph: Array(repeating: 58, count: 2 + t / 15)) })
        XCTAssertEqual(pushes.count, 60)
        XCTAssertEqual(Set(zip(pushes, pushes.dropFirst()).map { $1 - $0 }), [60])
    }

    /// On screen nothing changes: the graph point goes out with the usual spacing, as before.
    func testOnScreenTheGraphPointStillGoesOutAtOnce() {
        let pushes = run(seconds: 3600, onScreen: { _ in true },
                         banner: { t in Banner(bpm: 58, zone: 1, graph: Array(repeating: 58, count: 2 + t / 15)) })
        XCTAssertEqual(pushes.count, 240)
    }

    /// A real change (the number, the zone, anything but the graph) goes out off screen as it did: after 15 s.
    func testOffScreenARealChangeGoesOutAfterTheSameSpacingAsBefore() {
        let shown = Banner(bpm: 62, zone: 1, graph: [60, 62])
        for next in [Banner(bpm: 67, zone: 1, graph: [60, 62]), Banner(bpm: 62, zone: 2, graph: [60, 62])] {
            XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: 15,
                                                      lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                      steady: Self.steady))
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: 15.5,
                                                     lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                     steady: Self.steady))
        }
        // The graph alone waits for the minute.
        let graphOnly = Banner(bpm: 62, zone: 1, graph: [60, 62, 62])
        XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: shown, next: graphOnly, reading: \.bpm, sinceLastPush: 59,
                                                  lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                  steady: Self.steady))
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: shown, next: graphOnly, reading: \.bpm, sinceLastPush: 60,
                                                 lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                 steady: Self.steady))
    }

    /// The strap lost or back goes out at once off screen, as before.
    func testOffScreenTheDashAndTheNumberComingBackGoOutAtOnce() {
        let number = Banner(bpm: 91, zone: 2, graph: [90, 91])
        let dash = Banner(bpm: nil, zone: nil, graph: nil)
        for since: TimeInterval in [0, 1, 14] {
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: number, next: dash, reading: \.bpm, sinceLastPush: since,
                                                     lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                     steady: Self.steady))
            XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: dash, next: number, reading: \.bpm, sinceLastPush: since,
                                                     lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                     steady: Self.steady))
        }
    }

    /// Aura coming to the front, or the device unlocking, pushes at once, so nobody looks at a minute-old graph.
    func testComingOnScreenOrUnlockingPushesAtOnce() {
        let same = Banner(bpm: 62, zone: 1, graph: [60, 62])
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: same, next: same, reading: \.bpm, sinceLastPush: 0.5,
                                                 lastStaleAfter: 90, onScreen: true, lastPushOnScreen: false,
                                                 steady: Self.steady))
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: same, next: same, reading: \.bpm, sinceLastPush: 0.5,
                                                 lastStaleAfter: 90, onScreen: false, lastPushOnScreen: false,
                                                 owed: true, steady: Self.steady))
        // Once on screen, the on-screen rule applies unchanged.
        XCTAssertFalse(LiveHRBannerPushPolicy.due(shown: same, next: same, reading: \.bpm, sinceLastPush: 3,
                                                  lastStaleAfter: 30, onScreen: true, lastPushOnScreen: true,
                                                  steady: Self.steady))
        let pushes = run(seconds: 200, onScreen: { $0 >= 100 }, banner: { _ in same })
        XCTAssertTrue(pushes.contains(100), "pushed the moment Aura came on screen: \(pushes)")
    }

    /// The stale date always lies after the next planned push, also when the last push carried the short
    /// on-screen stale date and Aura has just gone to the background.
    func testTheStaleDateIsAlwaysLaterThanTheNextPlannedPush() {
        // At least 10 s between the planned push and the stale date, for the next heart-rate tick to bring it.
        for stale: TimeInterval in [30, LiveHRBannerPushPolicy.offScreenStaleAfter] {
            let planned = max(LiveHRBannerPushPolicy.offScreenRefreshAfter(staleAfter: stale),
                              LiveHRBannerPushPolicy.offScreenSpacing)
            XCTAssertGreaterThanOrEqual(stale - planned, 10, "stale after \(stale) s")
        }
        // Switching between on and off screen at random, with the graph moving: never stale (checked in `run`).
        var rng = SystemRandomNumberGenerator()
        let switches = (0..<40).map { _ in Int.random(in: 0..<7200, using: &rng) }.sorted()
        _ = run(seconds: 7200, onScreen: { t in switches.filter { $0 <= t }.count % 2 == 0 },
                banner: { t in Banner(bpm: 58 + (t / 600) % 2, zone: 1, graph: Array(repeating: 58, count: 2 + (t / 15) % 20)) })
    }

    // MARK: Off screen: a small heart-rate move is steady

    private func offDue(_ shown: Banner, _ next: Banner, since: TimeInterval, crossesLine: Bool = false) -> Bool {
        LiveHRBannerPushPolicy.due(shown: shown, next: next, reading: \.bpm, sinceLastPush: since, lastStaleAfter: 90,
                                   onScreen: false, lastPushOnScreen: false, crossesLine: crossesLine,
                                   steady: Self.steady)
    }

    /// A reading that wanders 2 either side of 60 for an hour (never 5 from any pushed value), graph growing: one
    /// push a minute.
    func testOffScreenAReadingThatWandersUnder5IsPushedOnceAMinute() {
        let pushes = run(seconds: 3600, onScreen: { _ in false },
                         banner: { t in Banner(bpm: 60 + [0, 2, -2, 1, -1, 2, -2][t % 7], zone: 1,
                                               graph: Array(repeating: 60, count: 2 + t / 15)) })
        XCTAssertEqual(pushes.count, 60)
    }

    /// 3 either side is up to 6 from a pushed extreme, so some moves count as real: still far under the 240 of the
    /// graph alone, and never more often than the 15 s spacing.
    func testOffScreenAReadingThatWanders3EitherSideStaysUnderTheOldCount() {
        let pushes = run(seconds: 3600, onScreen: { _ in false },
                         banner: { t in Banner(bpm: 60 + [0, 3, -3, 2, -1, 1, -2][t % 7], zone: 1,
                                               graph: Array(repeating: 60, count: 2 + t / 15)) })
        XCTAssertLessThanOrEqual(pushes.count, 240)
        XCTAssertTrue(zip(pushes, pushes.dropFirst()).allSatisfy { $1 - $0 > 15 })
        print("wander 3 either side: \(pushes.count) pushes an hour")
    }

    /// A step of 5 is a real change: out after the 15 s spacing.
    func testOffScreenAJumpOf5IsPushedAfter15Seconds() {
        let shown = Banner(bpm: 60, zone: 1, graph: [60])
        XCTAssertFalse(offDue(shown, Banner(bpm: 65, zone: 1, graph: [60]), since: 15))
        XCTAssertTrue(offDue(shown, Banner(bpm: 65, zone: 1, graph: [60]), since: 16))
        XCTAssertTrue(offDue(shown, Banner(bpm: 55, zone: 1, graph: [60]), since: 16))
        XCTAssertFalse(offDue(shown, Banner(bpm: 64, zone: 1, graph: [60]), since: 16))
    }

    /// Measured from the last push: 1 bpm every 15 s goes out when the drift reaches 5, before the minute's refresh.
    func testOffScreenADriftIsPushedWhenItAddsUpTo5() {
        let pushes = run(seconds: 75, onScreen: { _ in false },
                         banner: { t in Banner(bpm: 60 + (t + 1) / 15, zone: 1, graph: [60]) })
        // 0: first push at 60. The drift reaches 65 at 74 s; the refresh at 60 s (bpm 64) resets the base.
        XCTAssertEqual(pushes, [0, 60])
        let shown = Banner(bpm: 60, zone: 1, graph: [60])
        var pushed: [Int] = []
        for step in 1...6 where offDue(shown, Banner(bpm: 60 + step, zone: 1, graph: [60]), since: TimeInterval(15 * step) - 0.5) {
            pushed.append(step)
        }
        XCTAssertEqual(pushed.first, 5, "pushed once the drift from the last push adds up to 5")
    }

    /// A zone crossing, or the ceiling line, is a real change however small the move.
    func testOffScreenAZoneOrCeilingCrossingOf2Pushes() {
        let shown = Banner(bpm: 119, zone: 2, graph: [119])
        XCTAssertTrue(offDue(shown, Banner(bpm: 121, zone: 3, graph: [119]), since: 16))
        XCTAssertFalse(offDue(shown, Banner(bpm: 121, zone: 2, graph: [119]), since: 16))
        XCTAssertTrue(offDue(shown, Banner(bpm: 121, zone: 2, graph: [119]), since: 16, crossesLine: true))
    }

    /// Coming on screen pushes at once with the fresh reading, even inside 5 bpm.
    func testComingOnScreenPushesASmallMoveAtOnce() {
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: Banner(bpm: 60, zone: 1, graph: [60]),
                                                 next: Banner(bpm: 62, zone: 1, graph: [60]), reading: \.bpm,
                                                 sinceLastPush: 1, lastStaleAfter: 90, onScreen: true,
                                                 lastPushOnScreen: false, steady: Self.steady))
        XCTAssertTrue(LiveHRBannerPushPolicy.due(shown: Banner(bpm: 60, zone: 1, graph: [60]),
                                                 next: Banner(bpm: 62, zone: 1, graph: [60]), reading: \.bpm,
                                                 sinceLastPush: 1, lastStaleAfter: 90, onScreen: false,
                                                 lastPushOnScreen: false, owed: true, steady: Self.steady))
    }
}
