import XCTest
@testable import StrandTraining

final class OpenGymExerciseCatalogTests: XCTestCase {
    func testEntriesPassTheCatalogueValidation() {
        XCTAssertEqual(BundledExerciseCatalog.validationIssues(OpenGymExerciseCatalog.exercises), [])
        XCTAssertGreaterThanOrEqual(OpenGymExerciseCatalog.exercises.count, 4_000)
    }

    func testIdsAreNamespacedAndTitlesUniqueAcrossTheLibrary() {
        for exercise in OpenGymExerciseCatalog.exercises {
            XCTAssertTrue(exercise.id.hasPrefix("og:"), exercise.id)
            XCTAssertEqual(exercise.source, .openGym)
            XCTAssertEqual(exercise.attribution, "Exercise data from openGym")
        }
        let ids = TrainingExerciseLibrary.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        func fold(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "-", with: " ") }
        let titles = TrainingExerciseLibrary.all.map { fold($0.title) }
        let repeated = Dictionary(grouping: titles, by: { $0 }).filter { $0.value.count > 1 }.keys
        // Only repeats the library already had before openGym's entries.
        let before = (TrainingStarterCatalog.exercises + AuraExerciseCatalog.exercises + BundledExerciseCatalog.exercises)
            .map { fold($0.title) }
        let beforeRepeated = Set(Dictionary(grouping: before, by: { $0 }).filter { $0.value.count > 1 }.keys)
        XCTAssertEqual(Set(repeated), beforeRepeated)
    }

    func testCommonBodyweightAndStretchMovesArePresent() {
        let titles = Set(TrainingExerciseLibrary.all.map(\.title))
        for title in ["Squat", "Air Squat", "Lunge", "Cat Cow Stretch", "Child Pose", "Couch Stretch",
                      "Pigeon Hip Stretch", "World's Greatest Stretch", "Cossack Squats"] {
            XCTAssertTrue(titles.contains(title), title)
        }
        let squat = OpenGymExerciseCatalog.exercises.first { $0.title == "Squat" }
        XCTAssertEqual(squat?.aliases, ["Bodyweight Squat"])
        XCTAssertEqual(squat?.mode, .bodyweightReps)
        XCTAssertEqual(squat?.primaryMuscleId, "quadriceps")
    }

    func testCategoriesAreCarried() {
        let stretches = OpenGymExerciseCatalog.exercises.filter { $0.category == .stretching }
        XCTAssertGreaterThan(stretches.count, 300)
        XCTAssertTrue(stretches.allSatisfy { $0.mode == .duration })
        XCTAssertGreaterThan(BundledExerciseCatalog.exercises.filter { $0.category != nil }.count, 1_200)
    }

    func testAnUnknownCategoryDecodesAsNone() throws {
        let json = #"{"id":"x","title":"X","mode":"duration","category":"dance"}"#
        let exercise = try JSONDecoder().decode(TrainingExercise.self, from: Data(json.utf8))
        XCTAssertNil(exercise.category)
    }

    func testOpenGymPlanResolvesOpenGymOwnIds() throws {
        let plan = #"{"opengym_plan":1,"routines":[{"id":"r","name":"Mobility","ex":[{"id":"\#(try XCTUnwrap(OpenGymExerciseCatalog.exercises.first?.sourceId))","sets":2,"reps":10}]}]}"#
        let read = OpenGymPlan.read(Data(plan.utf8)) { id in TrainingExerciseLibrary.all.first { $0.id == id }?.title }
        XCTAssertEqual(read?.routines.first?.lines.first?.exerciseId.hasPrefix("og:"), true)
        XCTAssertEqual(read?.leftOut, 0)
    }
}

final class ExerciseBundledMediaTests: XCTestCase {
    func testEveryCatalogueSourceResolvesToItsNumber() throws {
        let og = try XCTUnwrap(OpenGymExerciseCatalog.exercises.first)
        XCTAssertEqual(ExerciseMediaPolicy.bundledId(for: og), og.sourceId)
        let db = try XCTUnwrap(BundledExerciseCatalog.exercises.first)
        XCTAssertEqual(ExerciseMediaPolicy.bundledId(for: db), db.sourceId)
        let push = try XCTUnwrap(TrainingStarterCatalog.exercises.first { $0.title == "Push-up" })
        XCTAssertEqual(ExerciseMediaPolicy.bundledId(for: push), "0662")
        let aura = try XCTUnwrap(AuraExerciseCatalog.exercises.first)
        XCTAssertNil(ExerciseMediaPolicy.bundledId(for: aura))
    }
}

final class AuraMediaNumbersTests: XCTestCase {
    func testEveryLinkNamesAnAuraEntryAndResolves() throws {
        let slugs = Set(AuraExerciseCatalog.exercises.compactMap(\.sourceId))
        for slug in AuraExerciseCatalog.mediaNumbers.keys { XCTAssertTrue(slugs.contains(slug), slug) }
        let birdDog = try XCTUnwrap(AuraExerciseCatalog.exercises.first { $0.title == "Bird Dog" })
        XCTAssertEqual(ExerciseMediaPolicy.bundledId(for: birdDog), AuraExerciseCatalog.mediaNumbers["bird-dog"])
        XCTAssertNotNil(ExerciseMediaPolicy.bundledId(for: birdDog))
    }
}
