import XCTest
@testable import NOOP_Staging
import StrandFitness
import StrandTraining

/// Year in Sport's lift pages count the body for bodyweight moves, so pull-ups never read "0.0 t".
final class YearInSportVolumeTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_797_000_000)

    /// Shaped like the sets the Lift log and Tally store: weight nil for a bodyweight set, reps nil for a hold.
    private func set(_ name: String, kg: Double? = nil, reps: Int? = nil, seconds: Double? = nil) -> FitnessStrengthSet {
        FitnessStrengthSet(date: day, exerciseId: name, primaryMuscleId: "lats", weightKg: kg, reps: reps,
                           durationS: seconds, includesBodyweight: false)
    }

    private func volume(_ s: FitnessStrengthSet, body: Double? = 80) -> Double {
        NoopYearRecap.volumeKg(s, semantics: NoopYearRecap.loadSemantics(s.exerciseId), bodyMassKg: body)
    }

    func testCatalogueNamesResolveTheirLoadMeaning() {
        XCTAssertEqual(NoopYearRecap.loadSemantics("Pull-up"), .bodyweightOnly)
        XCTAssertEqual(NoopYearRecap.loadSemantics("Push-Up"), .bodyweightOnly)
        XCTAssertEqual(NoopYearRecap.loadSemantics("Weighted Pull-up"), .addedBodyweight)
        XCTAssertEqual(NoopYearRecap.loadSemantics("Hollow Hold"), .notApplicable)
    }

    func testBodyweightSetsCountTheBody() {
        XCTAssertEqual(volume(set("Pull-up", reps: 10)), 800)
        XCTAssertEqual(volume(set("Chin-Up", reps: 8)), 640)
        XCTAssertEqual(volume(set("Push-Up", reps: 20)), 1600)
        // A belt or vest on a bodyweight move adds to the body.
        XCTAssertEqual(volume(set("Weighted Pull-up", kg: 10, reps: 5)), 450)
        // An assisted pull-up moves the body less the help. (The catalogue's first "Assisted Pull-up" is a
        // machine whose stack value is logged as is, so the rule is checked on its meaning directly.)
        XCTAssertEqual(NoopYearRecap.volumeKg(set("Assisted Pull-up", kg: 30, reps: 10), semantics: .assistance,
                                              bodyMassKg: 80), 500)
    }

    func testLoadedLiftsAndHoldsAreUnchanged() {
        XCTAssertEqual(volume(set("Deadlift", kg: 100, reps: 5)), 500)
        // A Deadlift with no weight logged.
        XCTAssertEqual(volume(set("Deadlift", reps: 10)), 0)
        XCTAssertEqual(volume(set("Hollow Hold", seconds: 30)), 0)
        XCTAssertEqual(volume(set("Pull-up", reps: 10), body: nil), 0)
    }

    func testExercisesWithNoWeightRankBySetsThenReps() {
        let ranked = NoopYearRecap.rank([
            .init(name: "Hollow Hold", kg: 0, sets: 3),
            .init(name: "Push-Up", kg: 0, sets: 4, reps: 60),
            .init(name: "Chin-Up", kg: 0, sets: 4, reps: 30),
            .init(name: "Deadlift", kg: 1_500, sets: 3, reps: 15),
        ])
        XCTAssertEqual(ranked.map(\.name), ["Deadlift", "Push-Up", "Chin-Up", "Hollow Hold"])
    }
}
