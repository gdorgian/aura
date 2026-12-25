import XCTest
@testable import StrandAnalytics

/// The strap alarm is written once, and again whenever the strap may not hold it. A missed alarm is the worst outcome,
/// so every case that is not "the strap itself says this second" must end in a write.
final class StrapAlarmHoldTests: XCTestCase {
    private let now = 1_798_050_000
    private var seven: Int { now + 8 * 3600 }

    /// A strap that was written and read back on this link.
    private func held() -> StrapAlarmHold {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: nil, now: now), .write)
        h.wrote(reached: true, asked: true)
        XCTAssertFalse(h.answered(seven, now: now))
        return h
    }

    func testAnAlarmTheStrapConfirmedIsWrittenOnce() {
        var h = held()
        for _ in 0..<5 { XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now + 60), .leave) }
    }

    func testAReconnectAsksAndAStrapThatHoldsItIsLeftAlone() {
        var h = held()
        h.forget()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .leave, "one question at a time")
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertFalse(h.unanswered(seven), "the answer came")
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .leave)
    }

    /// A restart (or another app) while the strap was away: it answers with nothing or another time.
    func testARestartedStrapIsWrittenAgain() {
        for answer in [nil, seven - 60, seven + 1] {
            var h = held()
            h.forget()
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
            XCTAssertTrue(h.answered(answer, now: now))
            h.wrote(reached: true, asked: true)
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write, "not confirmed yet")
        }
    }

    func testAStrapThatDoesNotAnswerIsWrittenAgainOnce() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertTrue(h.unanswered(seven))
        XCTAssertFalse(h.unanswered(seven))
        XCTAssertFalse(h.answered(nil, now: now), "a late answer does not write a second time")
    }

    func testANewStrapIsWrittenWithoutAsking() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: nil, now: now), .write)
    }

    func testAFailedOrUnconfirmedWriteIsWrittenAgain() {
        var dropped = StrapAlarmHold()
        _ = dropped.step(wanted: seven, lastWritten: nil, now: now)
        dropped.wrote(reached: false, asked: true)
        XCTAssertEqual(dropped.step(wanted: seven, lastWritten: nil, now: now), .write)

        var refused = StrapAlarmHold()
        _ = refused.step(wanted: seven, lastWritten: nil, now: now)
        refused.wrote(reached: true, asked: true)
        XCTAssertFalse(refused.answered(nil, now: now), "the next call writes, not a loop of answers")
        XCTAssertEqual(refused.step(wanted: seven, lastWritten: seven, now: now), .write)

        var silent = StrapAlarmHold()
        _ = silent.step(wanted: seven, lastWritten: nil, now: now)
        silent.wrote(reached: true, asked: true)
        XCTAssertEqual(silent.step(wanted: seven, lastWritten: seven, now: now), .write)
    }

    func testAClockChangeOrDisarmWritesWithoutAsking() {
        var h = held()
        h.doubt()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write)
    }

    func testAClockChangeDuringAQuestionStillEndsInAWrite() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        h.doubt()
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertFalse(h.unanswered(seven))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write)
    }

    /// 07:00 is another instant after a flight and after the clocks change, so the strap's old one is not it.
    func testATimeZoneOrDaylightSavingChangeIsWritten() {
        func sevenLocal(_ zone: String, _ day: Int, _ month: Int) -> Int {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            return Int(cal.date(from: DateComponents(year: 2027, month: month, day: day, hour: 7))!.timeIntervalSince1970)
        }
        let athens = sevenLocal("Europe/Athens", 27, 3), berlin = sevenLocal("Europe/Berlin", 27, 3)
        // The day after, summer time has begun: 23 hours on, not 24.
        let summer = sevenLocal("Europe/Athens", 28, 3)
        XCTAssertEqual(summer - athens, 23 * 3600)
        for moved in [berlin, summer] {
            var h = StrapAlarmHold()
            _ = h.step(wanted: athens, lastWritten: nil, now: athens - 3600)
            h.wrote(reached: true, asked: true)
            _ = h.answered(athens, now: now)
            XCTAssertEqual(h.step(wanted: moved, lastWritten: athens, now: athens - 3600), .write)
            h.forget()
            XCTAssertEqual(h.step(wanted: moved, lastWritten: athens, now: athens - 3600), .write, "on a new link too")
        }
    }

    func testAnAlarmThatRangIsWrittenForTheNextDay() {
        var h = held()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: seven), .write, "due now: never trusted")
        h = held()
        h.doubt()
        XCTAssertEqual(h.step(wanted: seven + 86_400, lastWritten: seven, now: seven + 1), .write)
    }

    func testAMovedAlarmIsWrittenAndALateAnswerForTheOldOneDoesNotHoldIt() {
        var h = held()
        XCTAssertEqual(h.step(wanted: seven + 1800, lastWritten: seven, now: now), .write)
        h.wrote(reached: true, asked: true)
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven + 1800, lastWritten: seven + 1800, now: now), .write)
    }

    func testAnAnswerWithNothingWantedChangesNothing() {
        var h = StrapAlarmHold()
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: nil, now: now), .write)
    }

    /// A 5/MG write goes out without a readback: the next call asks once, and never both writes and asks.
    func testAWriteWithoutAReadbackIsAskedAboutNextTime() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: nil, now: now), .write)
        h.wrote(reached: true, asked: false)
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .leave)
    }

    /// A strap that never answers, or answers nothing readable, costs no more than before: writes, no questions.
    func testAStrapThatNeverAnswersIsNoLongerAsked() {
        var h = StrapAlarmHold()
        for _ in 0..<StrapAlarmHold.fruitlessLimit {
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
            XCTAssertTrue(h.unanswered(seven))
            h.wrote(reached: true, asked: false)
            h.forget()
        }
        for _ in 0..<5 {
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write)
            h.wrote(reached: true, asked: false)
        }
    }

    /// A day of 60 reconnects and 20 app opens on one 5.0, one alarm: 80 writes before; now one write, one question a link.
    func testADaysTraffic() {
        var h = StrapAlarmHold(), last: Int?, writes = 0, asks = 0
        func call() {
            switch h.step(wanted: seven, lastWritten: last, now: now) {
            case .write: writes += 1; last = seven; h.wrote(reached: true, asked: false)
            case .ask: asks += 1; _ = h.answered(last, now: now)
            case .leave: break
            }
        }
        for link in 0..<60 {
            if link > 0 { h.forget() }
            call()
            if link % 3 == 0 { call() }
        }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(asks, 60)
    }

    // MARK: - Nothing else may pass for "the strap holds it"

    /// Held for one strap, then another is active: nothing was written to that one.
    func testAnotherStrapIsWrittenEvenWhileTheFirstOneIsHeld() {
        var h = held()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: nil, now: now), .write)
    }

    /// Aura starts again, or is installed again: nothing is known, and only a remembered write earns a question.
    func testAfterARestartItAsksAndAfterAReinstallItWrites() {
        var restarted = StrapAlarmHold()
        XCTAssertEqual(restarted.step(wanted: seven, lastWritten: seven, now: now), .ask)
        var reinstalled = StrapAlarmHold()
        XCTAssertEqual(reinstalled.step(wanted: seven, lastWritten: nil, now: now), .write)
    }

    /// Moved away and back within one question: the late answer tells of the time before both writes.
    func testAnAnswerFromBeforeTheLastWriteIsNoProof() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertEqual(h.step(wanted: seven + 1800, lastWritten: seven, now: now), .write)
        h.wrote(reached: true, asked: true)
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven + 1800, now: now), .write)
        h.wrote(reached: true, asked: true)
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write, "two answers are still out")
        XCTAssertFalse(h.answered(seven + 1800, now: now))
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .leave, "the last write's own answer")
    }

    /// The same on a 5/MG, whose writes carry no question: if the last write was lost, the strap holds 7:30.
    func testAnAnswerFromBeforeAFiveWriteIsNoProof() {
        var h = StrapAlarmHold()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertEqual(h.step(wanted: seven + 1800, lastWritten: seven, now: now), .write)
        h.wrote(reached: true, asked: false)
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven + 1800, now: now), .write)
        h.wrote(reached: true, asked: false)
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertTrue(h.answered(seven + 1800, now: now))
    }

    /// An answer Aura did not ask for (another app's question) proves nothing after a 5/MG write.
    func testAnAnswerNobodyAskedForIsNoProof() {
        var h = StrapAlarmHold()
        _ = h.step(wanted: seven, lastWritten: nil, now: now)
        h.wrote(reached: true, asked: false)
        XCTAssertFalse(h.answered(seven, now: now))
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
    }

    /// The WHOOP app sets, runs or switches off the alarm over the link both apps share.
    func testAnotherAppsChangeIsAskedAboutAndWrittenOver() {
        for answer in [nil, seven - 3600] {
            var h = held()
            XCTAssertTrue(h.touched())
            XCTAssertFalse(h.touched(), "one event, one question")
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
            XCTAssertTrue(h.answered(answer, now: now))
        }
        var own = StrapAlarmHold()
        _ = own.step(wanted: seven, lastWritten: nil, now: now)
        own.wrote(reached: true, asked: true)
        XCTAssertFalse(own.touched(), "the event of Aura's own write asks nothing")
    }

    /// Its event can be lost, so a confirmed alarm is asked about again after ten minutes, and after a clock set back.
    func testAnOldAnswerIsAskedAgain() {
        for later in [StrapAlarmHold.trustS, 3 * 3600, -1] {
            var h = held()
            XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now + later), .ask)
        }
    }

    /// Within the last minute a question could outlast the wake.
    func testAnAlarmAboutToRingIsWrittenNotAsked() {
        var fresh = StrapAlarmHold()
        XCTAssertEqual(fresh.step(wanted: now + StrapAlarmHold.dueS, lastWritten: now + StrapAlarmHold.dueS, now: now), .write)
        var h = held()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: seven - 5), .write)
        // Confirmed moments ago: left alone, a write this late could be refused as past.
        var just = StrapAlarmHold()
        let soon = now + StrapAlarmHold.dueS + 30
        XCTAssertEqual(just.step(wanted: soon, lastWritten: soon, now: now), .ask)
        XCTAssertFalse(just.answered(soon, now: now))
        XCTAssertEqual(just.step(wanted: soon, lastWritten: soon, now: soon - 5), .leave)
    }

    /// Switched off and on again at the same time, on this link or offline before the next one.
    func testAnAlarmSwitchedOffAndOnAgainIsWritten() {
        var h = held()
        h.doubt()
        XCTAssertFalse(h.answered(seven, now: now), "a late answer finds nothing wanted")
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .write)
        h.forget()
        XCTAssertEqual(h.step(wanted: seven, lastWritten: seven, now: now), .ask)
        XCTAssertTrue(h.answered(nil, now: now), "the strap was cleared")
    }
}
