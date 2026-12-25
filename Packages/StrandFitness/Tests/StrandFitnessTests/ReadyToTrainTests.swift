import XCTest
@testable import StrandFitness

/// "Ready to train" names only settled, recovered groups, and only while something else still recovers.
final class ReadyToTrainTests: XCTestCase {
    private func reading(_ g: FitnessMuscleGroup, _ pct: Double, calibrating: Bool = false) -> MuscleFreshness.Reading {
        let st = MuscleFreshness.status(percent: pct)
        return .init(group: g, percent: pct, status: calibrating ? .calibrating : st, provisionalStatus: st)
    }

    func testNothingLoggedGivesNothing() {
        let untracked = FitnessMuscleGroup.allCases.map { reading($0, 100, calibrating: true) }
        XCTAssertEqual(MuscleFreshness.readyWhileOthersRecover(untracked), [])
        XCTAssertEqual(MuscleFreshness.readyWhileOthersRecover([]), [])
    }

    func testStillCalibratingGivesNothing() {
        let readings = [reading(.chest, 30, calibrating: true), reading(.quads, 90, calibrating: true)]
        XCTAssertEqual(MuscleFreshness.readyWhileOthersRecover(readings), [])
    }

    func testEverythingReadyNeedsNoList() {
        XCTAssertEqual(MuscleFreshness.readyWhileOthersRecover([reading(.chest, 90), reading(.quads, 80)]), [])
    }

    func testReadyGroupsFreshestFirst() {
        let readings = [reading(.chest, 35), reading(.quads, 80), reading(.lats, 95), reading(.calves, 95),
                        reading(.biceps, 60), reading(.glutes, 99, calibrating: true)]
        // Lats and calves tie at 95: catalogue order breaks it. The calibrating glutes are left out.
        XCTAssertEqual(MuscleFreshness.readyWhileOthersRecover(readings), [.lats, .calves, .quads])
    }
}
