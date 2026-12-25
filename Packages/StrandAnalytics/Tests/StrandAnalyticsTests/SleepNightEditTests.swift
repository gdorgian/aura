import XCTest
@testable import StrandAnalytics

/// A hand-corrected night: the four times and the stage minutes must come back out of the timeline
/// exactly, through the same readers the app scores and draws with.
final class SleepNightEditTests: XCTestCase {
    private let t0 = 1_700_000_000
    private func seg(_ a: Int, _ b: Int, _ s: String) -> StageSegment {
        StageSegment(start: t0 + a * 60, end: t0 + b * 60, stage: s)
    }
    /// A measured night 0–480 min: awake 0–20, then sleep with one wake at 200–215, awake 460–480.
    private var measured: [StageSegment] {
        [seg(0, 20, "wake"), seg(20, 90, "light"), seg(90, 150, "deep"), seg(150, 200, "light"),
         seg(200, 215, "wake"), seg(215, 300, "rem"), seg(300, 400, "light"), seg(400, 460, "rem"),
         seg(460, 480, "wake")]
    }

    private func check(_ out: [StageSegment], inBed: Int, fell: Int, woke: Int, outOfBed: Int,
                       _ target: SleepStageTotals.Minutes, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.first?.start, inBed, "in bed", file: file, line: line)
        XCTAssertEqual(out.last?.end, outOfBed, "out of bed", file: file, line: line)
        XCTAssertEqual(SleepNightEdit.sleepBounds(out)?.fellAsleep, fell, "fell asleep", file: file, line: line)
        XCTAssertEqual(SleepNightEdit.sleepBounds(out)?.wokeUp, woke, "woke up", file: file, line: line)
        for (a, b) in zip(out, out.dropFirst()) { XCTAssertEqual(a.end, b.start, "no gap", file: file, line: line) }
        let m = SleepStageTotals.minutes(fromStagesJSON: AnalyticsEngine.encodeStages(out))!
        XCTAssertEqual(m.light, target.light, accuracy: 0.1, "light", file: file, line: line)
        XCTAssertEqual(m.deep, target.deep, accuracy: 0.1, "deep", file: file, line: line)
        XCTAssertEqual(m.rem, target.rem, accuracy: 0.1, "rem", file: file, line: line)
        let edges = Double((fell - inBed) + (outOfBed - woke)) / 60
        XCTAssertEqual(m.awake, target.awake + edges, accuracy: 0.1, "awake", file: file, line: line)
    }

    func testMinutesSumToTheWindow() {
        let m = SleepNightEdit.minutes(in: measured, from: t0 + 20 * 60, to: t0 + 460 * 60)
        XCTAssertEqual(m.light, 220, accuracy: 0.01)
        XCTAssertEqual(m.deep, 60, accuracy: 0.01)
        XCTAssertEqual(m.rem, 145, accuracy: 0.01)
        XCTAssertEqual(m.awake, 15, accuracy: 0.01)
        XCTAssertEqual(m.light + m.deep + m.rem + m.awake, 440, accuracy: 0.01)
    }

    /// The user's report: the strap said asleep 00:20, they know they lay awake until 01:00.
    func testLaterFellAsleepAndNewStageMinutes() {
        let inBed = t0, fell = t0 + 60 * 60, woke = t0 + 450 * 60, outOfBed = t0 + 480 * 60
        let target = SleepStageTotals.Minutes(awake: 30, light: 200, deep: 70, rem: 90)
        let out = SleepNightEdit.timeline(template: measured, inBed: inBed, fellAsleep: fell, wokeUp: woke,
                                          outOfBed: outOfBed, target: target)!
        check(out, inBed: inBed, fell: fell, woke: woke, outOfBed: outOfBed, target)
    }

    /// Unchanged minutes keep the measured order of the stages.
    func testSameMinutesKeepTheOrder() {
        let fell = t0 + 20 * 60, woke = t0 + 460 * 60
        let target = SleepNightEdit.minutes(in: measured, from: fell, to: woke)
        let out = SleepNightEdit.timeline(template: measured, inBed: t0, fellAsleep: fell, wokeUp: woke,
                                          outOfBed: t0 + 480 * 60, target: target)!
        XCTAssertEqual(out.map(\.stage), measured.map(\.stage))
        XCTAssertEqual(out, measured)
    }

    /// No awake time inside the window and a stage the strap never staged.
    func testMissingStageIsAddedAndNoInteriorWake() {
        let template = [seg(0, 300, "light")]
        let target = SleepStageTotals.Minutes(awake: 0, light: 200, deep: 60, rem: 40)
        let out = SleepNightEdit.timeline(template: template, inBed: t0, fellAsleep: t0, wokeUp: t0 + 300 * 60,
                                          outOfBed: t0 + 300 * 60, target: target)!
        check(out, inBed: t0, fell: t0, woke: t0 + 300 * 60, outOfBed: t0 + 300 * 60, target)
        XCTAssertFalse(out.contains { $0.stage == "wake" })
    }

    /// An imported night has no timeline: plain blocks, the awake time between two pieces of sleep.
    func testEmptyTemplate() {
        let target = SleepStageTotals.Minutes(awake: 20, light: 100, deep: 0, rem: 0)
        let out = SleepNightEdit.timeline(template: [], inBed: t0, fellAsleep: t0 + 600, wokeUp: t0 + 600 + 120 * 60,
                                          outOfBed: t0 + 600 + 120 * 60, target: target)!
        check(out, inBed: t0, fell: t0 + 600, woke: t0 + 600 + 120 * 60, outOfBed: t0 + 600 + 120 * 60, target)
        XCTAssertEqual(out.map(\.stage), ["wake", "light", "wake", "light"])
    }

    /// Awake that sat only at the window's edges moves inside, so the bounds stay exact.
    func testEdgeWakeMovesInside() {
        let template = [seg(0, 30, "wake"), seg(30, 200, "deep"), seg(200, 240, "wake")]
        let target = SleepStageTotals.Minutes(awake: 70, light: 0, deep: 170, rem: 0)
        let out = SleepNightEdit.timeline(template: template, inBed: t0, fellAsleep: t0, wokeUp: t0 + 240 * 60,
                                          outOfBed: t0 + 240 * 60, target: target)!
        check(out, inBed: t0, fell: t0, woke: t0 + 240 * 60, outOfBed: t0 + 240 * 60, target)
    }

    func testRejectsOutOfOrderTimesAndNoSleep() {
        XCTAssertNil(SleepNightEdit.timeline(template: measured, inBed: t0 + 100, fellAsleep: t0, wokeUp: t0 + 3600,
                                             outOfBed: t0 + 3600, target: .init(light: 10)))
        XCTAssertNil(SleepNightEdit.timeline(template: measured, inBed: t0, fellAsleep: t0, wokeUp: t0 + 3600,
                                             outOfBed: t0 + 3600, target: .init(awake: 60)))
    }
}
