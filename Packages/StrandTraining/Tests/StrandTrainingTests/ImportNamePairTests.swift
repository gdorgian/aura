import XCTest
@testable import StrandTraining

/// Pairs of different exercises other apps name alike (openGym #784 found Hevy imports merging some). Each
/// side must resolve to its own exercise, so their weights and records never mix.
final class ImportNamePairTests: XCTestCase {
    private func resolved(_ title: String) -> String {
        ExerciseAnatomyCatalog.resolve(title: title)?.title ?? title
    }

    func testDifferentExercisesStayApart() {
        let pairs = [("Seated Calf Raise", "Standing Calf Raise"), ("Lying Leg Curl (Machine)", "Seated Leg Curl (Machine)"),
                     ("Rear Delt Reverse Fly (Machine)", "Rear Delt Reverse Fly (Cable)"),
                     ("Skullcrusher (Barbell)", "Skullcrusher (Dumbbell)"), ("Hip Abduction (Machine)", "Hip Adduction (Machine)"),
                     ("Lat Pulldown (Cable)", "Lat Pulldown (Machine)"), ("Deadlift (Barbell)", "Deadlift (Trap bar)"),
                     ("Bench Press (Barbell)", "Bench Press (Dumbbell)")]
        for (a, b) in pairs { XCTAssertNotEqual(resolved(a), resolved(b), "\(a) and \(b) would merge") }
        XCTAssertEqual(ExerciseAnatomyCatalog.validationIssues(), [])
    }
}
