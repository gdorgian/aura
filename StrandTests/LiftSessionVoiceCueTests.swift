import XCTest
@testable import NOOP_Staging

/// The spoken cue when a rest runs out: the next set with its weight and reps, and only with the switch on.
@MainActor
final class LiftSessionVoiceCueTests: XCTestCase {

    override func tearDown() {
        LiftSessionPersistence.clear()
        UserDefaults.standard.removeObject(forKey: LiftSessionController.voiceCuesKey)
        super.tearDown()
    }

    private func plan(restSec: Int) -> [LiftPlanItem] {
        [LiftPlanItem(exercise: "Bench press", primaryMuscle: .chest, targetSets: 3, restSec: restSec,
                      targetRepsLow: 8, targetWeightKg: 80)]
    }

    func testTheLineNamesTheNextSetItsWeightAndReps() {
        let c = LiftSessionController(buzz: { _ in }, setStrapHandler: { _ in })
        c.start(plan: plan(restSec: 90), programId: nil, programName: nil)
        c.advance()                                              // set 1 working
        c.advance()                                              // set 1 done: resting
        XCTAssertEqual(c.restOverLine(system: .metric)?.english, "Rest is over. Bench press, set 2 of 3. 80 kilograms, 8 reps.")
    }

    func testASpokenCueOnlyWithTheSwitchOn() {
        var said: [String] = []
        func run(on: Bool) {
            UserDefaults.standard.set(on, forKey: LiftSessionController.voiceCuesKey)
            let c = LiftSessionController(buzz: { _ in }, setStrapHandler: { _ in }, speak: { _, english in said.append(english) })
            c.start(plan: plan(restSec: 1), programId: nil, programName: nil)
            c.advance()
            c.advance()
            RunLoop.main.run(until: Date().addingTimeInterval(1.6))
            c.discard()
        }
        run(on: false)
        XCTAssertTrue(said.isEmpty, "off by default: nothing is said")
        run(on: true)
        XCTAssertEqual(said.count, 1, "the rest's end, once")
    }
}
