import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Nap debt-credit wiring: the Sleep tab must credit only actual asleep minutes from blocks outside
/// the canonical main-night group. The scalar debt arithmetic is pinned in StrandAnalytics tests;
/// these app-target tests pin the session classification/decoding seam. Android mirrors both cases.
final class SleepNapDebtTests: XCTestCase {

    private let midnight = 1_749_513_600

    private func session(start: Int, durationMin: Int, stages: String) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: start + durationMin * 60,
                           efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: stages)
    }

    func testAfternoonNapContributesItsAsleepMinutes() {
        let nightStart = midnight - 60 * 60
        let napStart = midnight + 14 * 60 * 60
        let night = session(
            start: nightStart, durationMin: 416,
            stages: #"{"awake":24,"light":214,"deep":82,"rem":96}"#) // 392 asleep
        let nap = session(
            start: napStart, durationMin: 50,
            stages: #"{"awake":2,"light":30,"deep":10,"rem":8}"#) // 48 asleep

        XCTAssertEqual(SleepNightDecode.napSleepMinutes([night, nap]), 48, accuracy: 1e-9)
    }

    func testBridgedMainNightFragmentsAreNotDoubleCreditedAsNaps() {
        let firstStart = midnight - 60 * 60                 // 23:00
        let secondStart = midnight + 90 * 60                // 01:30, 30-minute gap
        let napStart = midnight + 14 * 60 * 60
        let first = session(
            start: firstStart, durationMin: 120,
            stages: #"{"awake":10,"light":70,"deep":25,"rem":15}"#)
        let second = session(
            start: secondStart, durationMin: 210,
            stages: #"{"awake":15,"light":120,"deep":40,"rem":35}"#)
        let nap = session(
            start: napStart, durationMin: 50,
            stages: #"{"awake":2,"light":30,"deep":10,"rem":8}"#)

        XCTAssertEqual(SleepNightDecode.napSleepMinutes([first, second, nap]), 48, accuracy: 1e-9)
    }

    /// A block off the main night with under ten minutes asleep is a doze, not a nap (2026-11-13).
    func testADozeUnderTenMinutesIsNotANap() {
        let night = session(start: midnight - 60 * 60, durationMin: 416,
                            stages: #"{"awake":24,"light":214,"deep":82,"rem":96}"#)
        let doze = session(start: midnight + 15 * 60 * 60, durationMin: 12,
                           stages: #"{"awake":4,"light":8}"#)   // 8 asleep
        let nap = session(start: midnight + 14 * 60 * 60, durationMin: 50,
                          stages: #"{"awake":2,"light":30,"deep":10,"rem":8}"#)   // 48 asleep
        XCTAssertEqual(SleepNightDecode.napSleepMinutes([night, doze]), 0, accuracy: 1e-9)
        XCTAssertEqual(SleepNightDecode.napSleepMinutes([night, doze, nap]), 48, accuracy: 1e-9)
    }

    /// A14.1 (audit 2026-12-19): Energy's nap refill gets only the asleep stretches of a nap. A 60-minute
    /// block with 30 minutes asleep gives 30 minutes, never its whole in-bed hour; the main night gives none.
    func testNapAsleepSpansAreOnlyTheAsleepStretches() {
        let night = session(start: midnight - 60 * 60, durationMin: 416,
                            stages: #"{"awake":24,"light":214,"deep":82,"rem":96}"#)
        let napStart = midnight + 14 * 60 * 60
        let segs = #"[{"start":\#(napStart),"end":\#(napStart + 900),"stage":"wake"},"#
            + #"{"start":\#(napStart + 900),"end":\#(napStart + 2_700),"stage":"light"},"#
            + #"{"start":\#(napStart + 2_700),"end":\#(napStart + 3_600),"stage":"wake"}]"#
        let nap = session(start: napStart, durationMin: 60, stages: segs)
        let spans = SleepNightDecode.napAsleepSpans([night, nap])
        XCTAssertEqual(spans.map(\.start), [napStart + 900])
        XCTAssertEqual(spans.map(\.end), [napStart + 2_700])
        // A doze under the 10-minute floor gives none.
        let doze = session(start: napStart, durationMin: 60,
                           stages: #"[{"start":\#(napStart),"end":\#(napStart + 300),"stage":"light"}]"#)
        XCTAssertTrue(SleepNightDecode.napAsleepSpans([night, doze]).isEmpty)
    }

    /// A night split across midnight: its evening block counts on the day the night ends, so the day before
    /// gives it no nap credit (review 20 Dec 2026).
    func testASplitNightsEveningBlockIsNotTheDayBeforesNap() {
        let ownNight = session(start: midnight - 25 * 3_600, durationMin: 420,
                               stages: #"{"awake":20,"light":250,"deep":80,"rem":70}"#)
        let evening = session(start: midnight - 130 * 60, durationMin: 120,
                              stages: #"{"awake":10,"light":80,"deep":20,"rem":10}"#)   // 110 asleep
        let morning = session(start: midnight + 20 * 60, durationMin: 360,
                              stages: #"{"awake":20,"light":200,"deep":70,"rem":70}"#)
        let naps = IntelligenceEngine.napMinutesByDay([(day: "2025-06-09", sessions: [ownNight, evening]),
                                                       (day: "2025-06-10", sessions: [evening, morning])],
                                                      habitualMidsleepSec: nil)
        XCTAssertEqual(naps["2025-06-09"] ?? -1, 0, accuracy: 1e-9, "the evening block is the next night's")
        XCTAssertEqual(naps["2025-06-10"] ?? -1, 0, accuracy: 1e-9, "the next night holds it as sleep, not a nap")
        // A real evening nap the next night does not hold still counts.
        let naps2 = IntelligenceEngine.napMinutesByDay([(day: "2025-06-09", sessions: [ownNight, evening]),
                                                        (day: "2025-06-10", sessions: [morning])],
                                                       habitualMidsleepSec: nil)
        XCTAssertEqual(naps2["2025-06-09"] ?? -1, 110, accuracy: 1e-9)
    }

    /// The Sleep tab's per-day nap credit leaves out the evening block of a night split across midnight: the
    /// night it bridges into owns it (review 20 Dec 2026).
    func testTheSleepTabGivesNoNapCreditForASplitNightsEveningBlock() {
        let m = Int(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(midnight + 12 * 3_600)))
            .timeIntervalSince1970)
        let ownNight = session(start: m - 25 * 3_600, durationMin: 420,
                               stages: #"{"awake":20,"light":250,"deep":80,"rem":70}"#)
        let evening = session(start: m - 130 * 60, durationMin: 120,
                              stages: #"{"awake":10,"light":80,"deep":20,"rem":10}"#)   // 110 asleep
        let morning = session(start: m + 20 * 60, durationMin: 360,
                              stages: #"{"awake":20,"light":200,"deep":70,"rem":70}"#)
        let before = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(evening.endTs)))
        let naps = SleepModel.napSleepMinutesByDay(navDays: SleepModel.navDays(navSessions: [ownNight, evening, morning]),
                                                   habitualMidsleepSec: nil)
        XCTAssertEqual(naps[before] ?? -1, 0, accuracy: 1e-9)
        // Without the morning block the evening block is a nap again.
        let alone = SleepModel.napSleepMinutesByDay(navDays: SleepModel.navDays(navSessions: [ownNight, evening]),
                                                    habitualMidsleepSec: nil)
        XCTAssertEqual(alone[before] ?? -1, 110, accuracy: 1e-9)
    }

    // MARK: A nap on a night shift (S42)

    /// Local midnight of 15 November 2026.
    private let fifteenth = Int(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 15))!.timeIntervalSince1970)

    /// `from` and `to` in hours after `fifteenth`, with `asleep` minutes of light sleep.
    private func sleep(_ from: Double, _ to: Double, asleep: Int) -> CachedSleepSession {
        CachedSleepSession(startTs: fifteenth + Int(from * 3_600), endTs: fifteenth + Int(to * 3_600), efficiency: nil,
                           restingHr: nil, avgHrv: nil, stagesJSON: #"{"awake":5,"light":\#(asleep)}"#)
    }

    /// Both per-day credits, the scoring pass's and the Sleep page's, read the same minutes.
    private func assertNaps(_ sleeps: [CachedSleepSession], _ expected: [String: Double], line: UInt = #line) {
        let navDays = SleepModel.navDays(navSessions: sleeps)
        let days = navDays.map { (day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0[0].endTs))), sessions: $0) }
        for (name, naps) in [("page", SleepModel.napSleepMinutesByDay(navDays: navDays, habitualMidsleepSec: nil)),
                             ("page, oldest first", SleepModel.napSleepMinutesByDay(navDays: navDays.reversed(), habitualMidsleepSec: nil)),
                             ("engine", IntelligenceEngine.napMinutesByDay(days, habitualMidsleepSec: nil)),
                             ("engine, oldest first", IntelligenceEngine.napMinutesByDay(days.reversed(), habitualMidsleepSec: nil))] {
            for (day, minutes) in expected { XCTAssertEqual(naps[day] ?? 0, minutes, accuracy: 1e-9, "\(name) \(day)", line: line) }
        }
    }

    func testANapOnAShiftCountsForTheSleepAfterIt() {
        let nap = sleep(2.5, 3.75, asleep: 70), main = sleep(8.5, 15, asleep: 360)
        assertNaps([nap, main], ["2026-11-14": 70, "2026-11-15": 0])
    }

    func testAnAfternoonNapStaysOnItsOwnDay() {
        assertNaps([sleep(-1, 7, asleep: 440), sleep(14, 15, asleep: 50)], ["2026-11-14": 0, "2026-11-15": 50])
    }

    func testNapsOnBothSidesOfTheMainSleepSplit() {
        assertNaps([sleep(2.5, 3.75, asleep: 70), sleep(8.5, 15, asleep: 360), sleep(19, 20, asleep: 50)],
                   ["2026-11-14": 70, "2026-11-15": 50])
    }

    /// A main sleep under three hours moves nothing: the longer sleep before it was itself the night.
    func testAShortMainSleepMovesNoNap() {
        SleepSchedule.current = SleepSchedule(awakeStartHour: 20, awakeEndHour: 0)   // usual sleep around 10:00
        defer { SleepSchedule.current = .dayWorker }
        let first = sleep(1 + 22.0 / 60, 3 + 57.0 / 60, asleep: 140), second = sleep(7 + 14.0 / 60, 8 + 52.0 / 60, asleep: 90)
        XCTAssertEqual(SleepNightDecode.mainNightGroup([first, second]).map(\.startTs), [second.startTs])
        let split = SleepNightDecode.napSleepMinutesSplit([first, second])
        XCTAssertEqual(split.before, 0, accuracy: 1e-9)
        XCTAssertEqual(split.after, 140, accuracy: 1e-9)
    }

    /// The day before keeps its own naps, whichever day is read first.
    func testTheShiftNapAddsToTheDayBeforesOwnNap() {
        assertNaps([sleep(-15.5, -9, asleep: 360), sleep(-6, -5, asleep: 30),
                    sleep(2.5, 3.75, asleep: 70), sleep(8.5, 15, asleep: 360)],
                   ["2026-11-14": 100, "2026-11-15": 0])
    }
}
