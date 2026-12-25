import XCTest
@testable import StrandTraining

/// Real searches and the exercise each must put in its top three. A name someone cannot find is fixed by
/// adding its line here first.
final class ExerciseSearchTests: XCTestCase {
    private static let library = TrainingExerciseLibrary.all
    private static let names = Dictionary(uniqueKeysWithValues: library.map {
        ($0.id, [ExerciseSearch.Name($0.title)] + $0.aliases.map(ExerciseSearch.Name.init))
    })

    private func top(_ text: String, _ count: Int = 3) -> [String] {
        guard let q = ExerciseSearch.query(text) else { return [] }
        return Self.library.compactMap { e in
            ExerciseSearch.rank(e, Self.names[e.id] ?? [], q).map { (e, $0) }
        }
        .sorted { $0.1 < $1.1 }.prefix(count).map(\.0.title)
    }

    private func assertFinds(_ text: String, _ title: String, within count: Int = 3, line: UInt = #line) {
        let found = top(text, count)
        XCTAssertTrue(found.contains(title), "\"\(text)\" -> \(found), expected \(title)", line: line)
    }

    func testEverydayNamesFindTheCatalogueMovement() {
        assertFinds("inner thigh", "Lever Seated Hip Adduction")
        XCTAssertFalse(top("inner thigh", 5).contains { $0.contains("Arm") }, "\(top("inner thigh", 5))")
        assertFinds("inner thigh machine", "Lever Seated Hip Adduction")
        assertFinds("Hip Adduction (Machine)", "Lever Seated Hip Adduction")
        assertFinds("outer thigh", "Hip Abduction")
        assertFinds("rdl", "Romanian Deadlift")
        assertFinds("ohp", "Overhead Press")
        assertFinds("military press", "Overhead Press", within: 5)
        assertFinds("hamstring curl", "Leg Curl")
        assertFinds("skull crusher", "EZ-Bar Skull Crusher", within: 6)
        assertFinds("pec deck", "Pec Deck Fly")
        assertFinds("hex bar deadlift", "Trap Bar Deadlift", within: 5)
        assertFinds("bss", "Bulgarian Split Squat")
        assertFinds("trx row", "Suspension Row", within: 5)
        assertFinds("ab wheel", "Ab Wheel Rollout", within: 5)
    }

    func testSpellingAndPluralsDoNotMatter() {
        assertFinds("pushups", "Push-up")
        assertFinds("push up", "Push-up")
        assertFinds("pullup", "Pull-up")
        assertFinds("lat pull down", "Lat Pulldown")
        assertFinds("chest flyes", "Band Chest Fly")
        assertFinds("dumbbell flyes", "Dumbbell Fly")
        assertFinds("calves raises", "Calf Raise", within: 5)
        assertFinds("tricep pushdown", "Triceps Pushdown")
    }

    func testHalfTypedSearchesAlreadyFindTheMovement() {
        assertFinds("inne th", "Lever Seated Hip Adduction")
        assertFinds("innr thigh", "Lever Seated Hip Adduction")
        assertFinds("outer thi", "Hip Abduction")
        assertFinds("hamstr cur", "Leg Curl")
        assertFinds("lat pul", "Lat Pulldown")
        assertFinds("bench pr", "Barbell Bench Press")
        assertFinds("bulg spl", "Bulgarian Split Squat")
        assertFinds("rom dead", "Romanian Deadlift")
        assertFinds("skull cr", "EZ-Bar Skull Crusher", within: 6)
        assertFinds("pec de", "Pec Deck Fly")
        // A begun phrase already names its muscle, so the "also trains" list shows the right machines.
        XCTAssertEqual(ExerciseSearch.query("inner")?.muscleIds, ["adductors"])
        assertFinds("hamstr", "Leg Curl")
        XCTAssertEqual(ExerciseSearch.query("inne th")?.muscleIds, ["adductors"])
    }

    func testOneTypoIsForgiven() {
        assertFinds("tricep extention", "Dumbbell Standing Triceps Extension", within: 10)
        assertFinds("bench pres", "Barbell Bench Press")
        assertFinds("deadlfit", "Deadlift")
        assertFinds("squatt", "Back Squat", within: 5)
    }

    func testEverydayVersionsComeBeforeNumberedCopies() {
        let squat = top("squat", 5)
        XCTAssertFalse(squat.prefix(3).contains { $0.contains("V. ") }, "\(squat)")
        let row = top("inverted row", 2)
        XCTAssertEqual(row.first, "Inverted Row")
    }

    func testBodyPartWordsNameTheirMuscles() throws {
        XCTAssertEqual(try XCTUnwrap(ExerciseSearch.query("inner thigh")).muscleIds, ["adductors"])
        XCTAssertTrue(try XCTUnwrap(ExerciseSearch.query("glutes")).muscleIds.contains("glutes"))
        XCTAssertTrue(try XCTUnwrap(ExerciseSearch.query("rear delts")).muscleIds.contains("rear_delts"))
        XCTAssertEqual(try XCTUnwrap(ExerciseSearch.query("bench press")).muscleIds, [])
    }

    func testOneEditApart() {
        XCTAssertTrue(ExerciseSearch.oneEditApart("extension", "extention"))
        XCTAssertTrue(ExerciseSearch.oneEditApart("press", "pres"))
        XCTAssertFalse(ExerciseSearch.oneEditApart("press", "dress"))
        XCTAssertFalse(ExerciseSearch.oneEditApart("squat", "squat"))
    }
}
