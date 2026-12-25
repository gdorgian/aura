import XCTest
@testable import StrandFitness

final class StrengthBalanceTests: XCTestCase {
    private func set(_ name: String, _ kg: Double, _ reps: Int) -> FitnessStrengthSet {
        FitnessStrengthSet(date: Date(), exerciseId: name, primaryMuscleId: nil, secondaryMuscleIds: [],
                           weightKg: kg, reps: reps, durationS: nil, includesBodyweight: false, reportedRepsInReserve: nil)
    }

    func testBestLiftsRatiosAndBodyweight() throws {
        let r = StrengthBalance.reading([
            set("Barbell Bench Press", 100, 1), set("Barbell Bench Press", 90, 5),
            set("Barbell Bent Over Row", 70, 5), set("Back Squat", 140, 1), set("Barbell Deadlift", 180, 1),
            set("Dumbbell Bench Press", 50, 10),
        ], bodyMassKg: 80)
        XCTAssertEqual(try XCTUnwrap(r.best[.bench]), 105, accuracy: 0.01, "90 × 5 estimates above the single at 100")
        XCTAssertEqual(try XCTUnwrap(r.perBodyweight[.squat]), 1.75, accuracy: 0.001)
        let row = try XCTUnwrap(r.ratios.first { $0.numerator == .row })
        XCTAssertEqual(row.value, 81.67 / 105, accuracy: 0.01)
        XCTAssertEqual(row.lagging, .row, "the row is behind the bench")
        let squat = try XCTUnwrap(r.ratios.first { $0.numerator == .squat })
        XCTAssertTrue(squat.isUsual)
        XCTAssertNil(r.ratios.first { $0.numerator == .overheadPress }, "no press logged, no ratio")
    }

    func testOnlyBarbellVersionsCount() {
        for name in ["Dumbbell Bench Press", "Leg Press", "Romanian Deadlift", "Incline Bench Press", "Cable Row", "Goblet Squat"] {
            XCTAssertNil(StrengthBalance.Lift.of(name), name)
        }
        XCTAssertEqual(StrengthBalance.Lift.of("Bench Press (Barbell)"), .bench)
        XCTAssertEqual(StrengthBalance.Lift.of("Overhead Press"), .overheadPress)
        XCTAssertEqual(StrengthBalance.Lift.of("Pendlay Row"), .row)
    }
}
