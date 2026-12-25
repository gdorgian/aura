import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

final class CoachAccuracyTests: XCTestCase {
    func testASourcedFigureIsNotFlagged() {
        let flagged = CoachReplyVerifier.unsourced(in: "Your HRV was 62 ms last night.", evidence: ["HRV 62 ms"])
        XCTAssertEqual(flagged, [])
    }

    func testAnInventedFigureIsFlagged() {
        let flagged = CoachReplyVerifier.unsourced(in: "Your resting heart rate is 48 bpm.", evidence: ["resting HR 55 bpm"])
        XCTAssertEqual(flagged.map(\.value), [48])
    }

    func testRoundingForSpeechIsAllowed() {
        XCTAssertEqual(CoachReplyVerifier.unsourced(in: "Charge is 71.", evidence: ["charge 70.6"]), [])
    }

    func testHoursMatchMinutesInTheRecord() {
        XCTAssertEqual(CoachReplyVerifier.unsourced(in: "You slept 7 hours.", evidence: ["totalSleepMin 420"]), [])
    }

    func testPoundsMatchKilograms() {
        XCTAssertEqual(CoachReplyVerifier.unsourced(in: "You weigh 163 lbs.", evidence: ["74 kg"]), [])
    }

    func testAdviceIsNotAClaim() {
        XCTAssertEqual(CoachReplyVerifier.claims(in: "Do 3 sets of 8, then a 30 minute walk in Zone 2."), [])
    }

    func testMetricWordsCountWithoutAUnit() {
        XCTAssertEqual(CoachReplyVerifier.unsourced(in: "Your recovery is 88 today.", evidence: []).map(\.value), [88])
    }

    func testNoteOnlyWhenSomethingIsWrong() {
        XCTAssertNil(CoachReplyVerifier.note(for: []))
        XCTAssertNotNil(CoachReplyVerifier.note(for: [.init(text: "48 bpm", value: 48)]))
    }

    func testEmptyRecordSaysSo() {
        XCTAssertTrue(CoachAccuracy.snapshot(days: []).contains("no readings"))
    }

    /// The day key stays Gregorian on a phone set to another calendar (Buddhist year 2569).
    func testSnapshotDayKeyIsGregorianOnABuddhistCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        let noonUTC = Date(timeIntervalSince1970: 1_781_956_800)   // 2026-06-20 12:00 UTC
        XCTAssertTrue(CoachAccuracy.snapshot(days: [], now: noonUTC, calendar: buddhist).contains("Today is 2026-06-20."))
    }
}

final class CoachPendingWriteTests: XCTestCase {
    func testSummariesComeFromTheArguments() {
        XCTAssertEqual(CoachPendingWrite.summary(tool: "log_caffeine", input: ["mg": 95]), "Caffeine, 95 mg")
        XCTAssertEqual(CoachPendingWrite.summary(tool: "log_journal", input: ["behavior": "Sauna", "answered_yes": true]), "Sauna: yes")
        XCTAssertEqual(CoachPendingWrite.summary(tool: "log_lab_marker", input: ["marker": "Glucose", "value": 92, "unit": "mg/dL"]), "Glucose 92 mg/dL")
    }

    func testEveryWritingToolWaits() {
        XCTAssertEqual(CoachPendingWrite.tools, ["log_fast", "log_caffeine", "log_journal", "log_lab_marker", "add_calendar_block"])
    }
}

final class CoachRecentContextTests: XCTestCase {
    private func conversation(_ text: String, ago: TimeInterval, unsaved: Bool = false) -> CoachConversation {
        var c = CoachConversation()
        c.messages = [ChatMessage(role: .user, text: text, date: Date().addingTimeInterval(-ago)),
                      ChatMessage(role: .assistant, text: "A light session today.", date: Date().addingTimeInterval(-ago + 5))]
        c.isUnsaved = unsaved ? true : nil
        return c
    }

    func testYesterdaysStateCarriesOver() {
        let block = CoachRecentContext.block([conversation("I feel sick but want to train", ago: 86_400)], activeID: nil)
        XCTAssertTrue(block.contains("I feel sick but want to train"))
        XCTAssertTrue(block.contains("A light session today."))
    }

    func testOldChatsAndUnsavedChatsLeaveNothing() {
        XCTAssertEqual(CoachRecentContext.block([conversation("old", ago: 10 * 86_400)], activeID: nil), "")
        XCTAssertEqual(CoachRecentContext.block([conversation("secret", ago: 3_600, unsaved: true)], activeID: nil), "")
    }
}

/// Svea's Effort scale and the reply check (audit 19 Dec 2026, finding 01): she sees Effort on Aura's 0–100
/// scale, and a figure in her reply must match the fact for that metric and that day.
final class CoachEffortAndEvidenceTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let now = Date(timeIntervalSince1970: 1_797_768_000)   // 2026-12-20 12:00 UTC

    private func day(_ day: String, charge: Double?, hrv: Double?, effort: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil,
                    lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: hrv, recovery: charge,
                    strain: effort, exerciseCount: nil)
    }

    /// A01.1: an imported WHOOP strain of 12.6 is Effort 60, and Svea reads 60/100, never 60.0/21.
    func testEffortReachesSveaOnTheHundredScale() {
        let effort = StrainScorer.effortValue(fromWhoopStrain: 12.6)
        let snapshot = CoachAccuracy.snapshot(days: [day("2026-12-20", charge: 80, hrv: 42, effort: effort)],
                                              now: now, calendar: utc)
        XCTAssertTrue(snapshot.contains("effort 60/100"), snapshot)
        XCTAssertFalse(snapshot.contains("/21"))
        XCTAssertTrue(CoachAccuracy.contract.contains("Effort are 0-100"))
        XCTAssertFalse(CoachAccuracy.contract.contains("0-21"))
        let top = CoachAccuracy.snapshot(days: [day("2026-12-20", charge: nil, hrv: nil, effort: StrainScorer.maxStrain)],
                                         now: now, calendar: utc)
        XCTAssertTrue(top.contains("effort 100/100"), top)
    }

    /// A01.2: with Charge 80 and HRV 42 ms, only 42 passes as today's HRV.
    func testAFigureMustMatchItsOwnMetric() {
        let evidence = [CoachAccuracy.snapshot(days: [day("2026-12-20", charge: 80, hrv: 42, effort: 60)],
                                               now: now, calendar: utc)]
        func flagged(_ reply: String) -> [Double] {
            CoachReplyVerifier.unsourced(in: reply, evidence: evidence, now: now, calendar: utc).map(\.value)
        }
        XCTAssertFalse(flagged("Your HRV today is 80 ms.").isEmpty)
        XCTAssertFalse(flagged("Your HRV today is 77 ms.").isEmpty)
        XCTAssertEqual(flagged("Your HRV today is 42 ms."), [])
        XCTAssertEqual(flagged("Your Charge is 80 today."), [])
    }

    /// A01.2: the right value from another day fails.
    func testAFigureMustMatchItsOwnDay() {
        let evidence = [CoachAccuracy.snapshot(days: [day("2026-12-19", charge: 70, hrv: 50, effort: 40),
                                                      day("2026-12-20", charge: 80, hrv: 42, effort: 60)],
                                               now: now, calendar: utc)]
        func flagged(_ reply: String) -> [Double] {
            CoachReplyVerifier.unsourced(in: reply, evidence: evidence, now: now, calendar: utc).map(\.value)
        }
        XCTAssertFalse(flagged("Your HRV today is 50 ms.").isEmpty)
        XCTAssertFalse(flagged("Your HRV is 50 ms.").isEmpty)
        XCTAssertEqual(flagged("Yesterday your HRV was 50 ms."), [])
        XCTAssertEqual(flagged("Saturday's HRV was 50 ms, and today it is 42 ms."), [])
        XCTAssertEqual(flagged("Gestern lag deine HRV bei 50 ms."), [])
    }
}
