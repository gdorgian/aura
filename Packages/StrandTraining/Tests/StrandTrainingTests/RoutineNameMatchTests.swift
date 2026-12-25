import XCTest
@testable import StrandTraining

final class RoutineNameMatchTests: XCTestCase {
    private let names = ["Push Day", "Pull", "Lower A", "Lower B", "Full body", "Beine", "Ноги", "Shoulders & Arms"]

    private func found(_ sentence: String) -> [String] {
        RoutineNameMatch.matches(sentence, names: names).map { names[$0] }
    }

    func testTheNameInASentence() {
        XCTAssertEqual(found("did push day 50 min"), ["Push Day"])
        XCTAssertEqual(found("finished lower b at 18:00"), ["Lower B"])
        XCTAssertEqual(found("beine 45 min"), ["Beine"])
        XCTAssertEqual(found("сделал ноги"), ["Ноги"])
        XCTAssertEqual(found("shoulders & arms"), ["Shoulders & Arms"])
    }

    func testAMisspeltName() {
        XCTAssertEqual(found("did puhs day"), ["Push Day"])
        XCTAssertEqual(found("did pushday"), ["Push Day"])
        XCTAssertEqual(found("full bodyy 1h"), ["Full body"])
        XCTAssertEqual(found("lowr b"), ["Lower B"])
        XCTAssertEqual(found("sholders and arms"), [])
        XCTAssertEqual(found("sholders arms"), ["Shoulders & Arms"])
    }

    func testTheLongestNameLeads() {
        XCTAssertEqual(RoutineNameMatch.matches("did lower a", names: ["Lower", "Lower A"]), [1, 0])
        XCTAssertEqual(RoutineNameMatch.matches("今日は胸の日", names: ["胸の日"]), [0])
    }

    func testOtherWordsNameNothing() {
        XCTAssertEqual(found("full of energy today"), [])
        XCTAssertEqual(found("coffee at 8"), [])
        XCTAssertEqual(found("lower c"), [])
        XCTAssertEqual(found(""), [])
    }

    func testNumbersAreExact() {
        XCTAssertEqual(RoutineNameMatch.matches("did workout 2", names: ["Workout 1", "Workout 2"]), [1])
        XCTAssertEqual(RoutineNameMatch.matches("did workuot 3", names: ["Workout 1", "Workout 2"]), [])
    }
}
