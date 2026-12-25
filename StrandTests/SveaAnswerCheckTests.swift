import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// The Last night answers are checked against the data before Svea reads them: a mistaken tap is a
/// question for the wearer, never a fact.
final class SveaAnswerCheckTests: XCTestCase {
    func testRestedOnAPoorNightConflicts() {
        let line = SveaAnswerCheck.feel("rested", .init(sleepScore: 42, recovery: 25))
        XCTAssertEqual(line.verdict, .conflicts)
        XCTAssertTrue(line.why.contains("sleep score 42"))
    }

    func testRoughOnAPoorNightFits() {
        XCTAssertEqual(SveaAnswerCheck.feel("rough", .init(sleepScore: 55, recovery: 30)).verdict, .fits)
    }

    func testFeelWithoutScoresIsUnchecked() {
        XCTAssertEqual(SveaAnswerCheck.feel("okay", .init()).verdict, .unchecked)
    }

    func testNoLateMealAgainstALateLoggedMealConflicts() {
        let m = SveaAnswerCheck.Measured(lastFoodBeforeBedMin: 70)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "lateMeal", name: "Late meal", yes: false, m).verdict, .conflicts)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "lateMeal", name: "Late meal", yes: true, m).verdict, .fits)
    }

    func testLateMealYesWithAnEarlyLoggedMealIsOnlyWhatTheySaid() {
        // The food log may miss the late snack, so an early last log never contradicts a yes.
        let m = SveaAnswerCheck.Measured(lastFoodBeforeBedMin: 300)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "lateMeal", name: "Late meal", yes: true, m).verdict, .unchecked)
    }

    func testNotWokenAgainstALongWakeConflicts() {
        let m = SveaAnswerCheck.Measured(interruptionsMin: 34)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "sleepInterruption", name: "Woken in the night", yes: false, m).verdict,
                       .conflicts)
    }

    func testNotSickWhileTheSignalIsRaisedConflicts() {
        let m = SveaAnswerCheck.Measured(illness: .raised)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "sick", name: "Sick", yes: false, m).verdict, .conflicts)
    }

    func testNoAlcoholWhileHealthLoggedSomeConflicts() {
        let m = SveaAnswerCheck.Measured(loggedElsewhere: ["alcohol"])
        XCTAssertEqual(SveaAnswerCheck.answer(item: "alcohol", name: "Alcohol", yes: false, m).verdict, .conflicts)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "stress", name: "Stressful day", yes: true, m).verdict, .unchecked)
    }

    /// A13.2: how they felt is their own report. A rough morning after a sleep score of 90 and Charge 80 is
    /// kept beside the scores, never disputed.
    func testRoughAfterHighScoresIsKeptAsTheirReport() {
        let line = SveaAnswerCheck.feel("rough", .init(sleepScore: 90, recovery: 80))
        XCTAssertNotEqual(line.verdict, .conflicts)
        XCTAssertTrue(line.why.contains("sleep score 90"))
    }

    /// A13.1: a baseline still being learned never becomes "vitals are at their usual".
    func testALearningBaselineMakesNoNormalVitalsClaim() {
        let signal = IllnessSignalEngine.evaluate(.init(), context: .init(baselineTrusted: false))
        XCTAssertEqual(signal.message, .learningBaseline)
        let m = SveaAnswerCheck.Measured(illness: signal.level, illnessMessage: signal.message)
        for yes in [false, true] {
            let line = SveaAnswerCheck.answer(item: "sick", name: "Sick", yes: yes, m)
            XCTAssertEqual(line.verdict, .unchecked)
            XCTAssertFalse(line.why.contains("usual"), line.why)
            XCTAssertTrue(line.why.contains("still being learned"), line.why)
        }
    }

    /// A normal result still says so, and a raised one names what fired.
    func testIllnessKeepsItsReason() {
        let normal = SveaAnswerCheck.Measured(illness: .quiet, illnessMessage: .normal)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "sick", name: "Sick", yes: false, normal).verdict, .fits)
        XCTAssertEqual(SveaAnswerCheck.answer(item: "sick", name: "Sick", yes: false, normal).why, "vitals are at their usual")
        let raised = SveaAnswerCheck.Measured(illness: .raised, illnessMessage: .raised, illnessSignals: ["RHR +6"])
        XCTAssertTrue(SveaAnswerCheck.answer(item: "sick", name: "Sick", yes: true, raised).why.contains("RHR +6"))
    }

    func testBlockTellsSveaHowToTreatEachLine() {
        let block = SveaAnswerCheck.block([SveaAnswerCheck.Line(answer: "Late meal: no", verdict: .conflicts, why: "x")])
        XCTAssertTrue(block.contains("- Late meal: no [conflicts]: x"))
        XCTAssertTrue(block.contains("take neither side"))
        XCTAssertEqual(SveaAnswerCheck.block([]), "")
    }
}
