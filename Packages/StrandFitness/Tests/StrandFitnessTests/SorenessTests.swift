import XCTest
@testable import StrandFitness

final class SorenessTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ g: FitnessMuscleGroup, _ pct: Double) -> MuscleFreshness.Reading {
        let st = MuscleFreshness.status(percent: pct)
        return .init(group: g, percent: pct, status: st, provisionalStatus: st)
    }

    func testFreshAnswerPullsHalfWayAndFades() {
        let base = [reading(.quads, 80)]
        let sore = [MuscleFreshness.Soreness(group: .quads, level: .verySore, date: now)]
        XCTAssertEqual(MuscleFreshness.applying(sore, to: base, asOf: now)[0].percent, 50, accuracy: 0.001)
        let day = MuscleFreshness.applying(sore, to: base, asOf: now.addingTimeInterval(24 * 3600))[0].percent
        XCTAssertEqual(day, 65, accuracy: 0.001)
        let gone = MuscleFreshness.applying(sore, to: base, asOf: now.addingTimeInterval(49 * 3600))[0].percent
        XCTAssertEqual(gone, 80, accuracy: 0.001)
    }

    func testNotSoreLiftsAWornReadingAndOnlyNewestCounts() {
        let base = [reading(.chest, 30), reading(.lats, 70)]
        let answers = [MuscleFreshness.Soreness(group: .chest, level: .verySore, date: now.addingTimeInterval(-3600)),
                       MuscleFreshness.Soreness(group: .chest, level: .none, date: now)]
        let out = MuscleFreshness.applying(answers, to: base, asOf: now)
        XCTAssertEqual(out[0].percent, 60, accuracy: 0.001)
        XCTAssertEqual(out[0].status, .fatigued)
        XCTAssertEqual(out[1].percent, 70, accuracy: 0.001)
    }
}
