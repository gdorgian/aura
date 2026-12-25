import XCTest
@testable import StrandTraining

/// Corrections to the bundled catalogues (11-29): wrong main muscles, broken titles and a nonsense name,
/// some first reported in openGym's tracker (#1034, #1302, #1519, #1551). A rebuild that brings one back fails.
final class CatalogueCorrectionTests: XCTestCase {
    private let byId = Dictionary(TrainingExerciseLibrary.all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    func testLegPressAndHackSquatWorkTheQuads() {
        for id in ["exdb:0046", "exdb:0739", "exdb:0743", "exdb:0755", "exdb:0760", "exdb:1463"] {
            XCTAssertEqual(byId[id]?.primaryMuscleId, "quadriceps", id)
        }
        let wrong = TrainingExerciseLibrary.all.filter {
            let t = $0.title.lowercased()
            return (t.contains("leg press") || t.contains("hack squat")) && !t.contains("calf")
                && !t.contains("good morning") && !t.contains("deadlift") && !t.contains("glute dominant")
                && $0.primaryMuscleId != "quadriceps"
        }
        XCTAssertEqual(wrong.map(\.title), [])
    }

    func testTitlesAreReadable() {
        XCTAssertEqual(TrainingExerciseLibrary.all.filter { $0.title.contains("в°") }.map(\.title), [])
        XCTAssertEqual(byId["exdb:0739"]?.title, "Sled 45° Leg Press")
        XCTAssertEqual(byId["exdb:0316"]?.title, "Dumbbell Incline Fly (Front View)")
        XCTAssertEqual(byId["exdb:0576"]?.title, "Lever Chest Press (Plate Loaded)")
    }

    func testOtherCorrections() {
        XCTAssertEqual(byId["exdb:0397"]?.primaryMuscleId, "forearms")
        XCTAssertEqual(byId["og:0785"]?.primaryMuscleId, "quadriceps")
        XCTAssertEqual(byId["og:1909"]?.isUnilateral, true)
        XCTAssertEqual(byId["og:1909"]?.mode, .duration)
    }
}
