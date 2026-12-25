import XCTest
@testable import StrandFitness

final class TrainingVolumeTests: XCTestCase {
    private func set(_ exercise: String, _ muscle: String?, kg: Double? = nil, reps: Int? = nil, hold: Double? = nil,
                     helpers: [String] = []) -> FitnessStrengthSet {
        FitnessStrengthSet(date: Date(timeIntervalSince1970: 1_797_000_000), exerciseId: exercise, primaryMuscleId: muscle,
                           secondaryMuscleIds: helpers, weightKg: kg, reps: reps, durationS: hold)
    }

    private lazy var sets = [
        set("Bench press", "chest", kg: 80, reps: 5, helpers: ["triceps", "frontDelts"]),
        set("Bench press", "chest", kg: 80, reps: 5, helpers: ["triceps"]),
        set("Row", "upperBack", kg: 60, reps: 10, helpers: ["biceps"]),
        set("Push-up", "chest", reps: 20),          // Tally: reps, no weight
        set("Plank", "abs", hold: 60),              // a hold: no reps
        set("Sled", nil, kg: 100, reps: 2),
    ]

    private func rows(_ g: TrainingVolume.Grouping, _ m: TrainingVolume.Measure) -> [TrainingVolume.Row] {
        TrainingVolume.rows(sets, by: g, measure: m, bodyMassKg: 80)
    }

    func testEveryGroupingAddsUpToTheSameTotal() {
        for (measure, total) in [(TrainingVolume.Measure.sets, 6.0), (.volume, 1600), (.reps, 42)] {
            for g in TrainingVolume.Grouping.allCases {
                XCTAssertEqual(rows(g, measure).reduce(0) { $0 + $1.value }, total, "\(g) \(measure)")
            }
        }
    }

    func testHelpersAreNotCountedAndUnsortedComesLast() {
        XCTAssertEqual(rows(.muscle, .sets), [.init(key: .muscle(.chest), value: 3), .init(key: .muscle(.abs), value: 1),
                                              .init(key: .muscle(.upperBack), value: 1), .init(key: .unsorted, value: 1)])
        XCTAssertEqual(rows(.category, .volume), [.init(key: .category(.push), value: 800), .init(key: .category(.pull), value: 600),
                                                  .init(key: .unsorted, value: 200)])
    }

    func testAHoldAddsNoRepsAndABodyweightSetNoVolume() {
        XCTAssertFalse(rows(.exercise, .reps).contains { $0.key == .exercise("Plank") })
        XCTAssertFalse(rows(.exercise, .volume).contains { $0.key == .exercise("Push-up") })
        XCTAssertEqual(rows(.exercise, .reps).first, .init(key: .exercise("Push-up"), value: 20))
    }

    func testNothingLoggedGivesNoRows() {
        XCTAssertTrue(TrainingVolume.rows([], by: .muscle, measure: .sets, bodyMassKg: nil).isEmpty)
    }

    func testChangeNeedsAFullPeriodBefore() {
        XCTAssertEqual(TrainingVolume.change(120, before: 100, beforeCovered: true)!, 0.2, accuracy: 1e-9)
        XCTAssertEqual(TrainingVolume.change(0, before: 100, beforeCovered: true), -1)
        XCTAssertNil(TrainingVolume.change(120, before: 100, beforeCovered: false))
        XCTAssertNil(TrainingVolume.change(120, before: 0, beforeCovered: true))
        XCTAssertNil(TrainingVolume.change(nil, before: 100, beforeCovered: true))
    }
}
