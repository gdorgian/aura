import XCTest
@testable import StrandTraining

final class RoutineRotationTests: XCTestCase {
    private let all: Set<String> = ["a", "b", "c"]

    func testANewRotationStartsAtA() {
        XCTAssertEqual(RoutineRotation.next(order: ["a", "b", "c"], existing: all, lastDone: [:]), "a")
    }

    func testTheNextIsTheOneAfterTheLastDoneAndWrapsAround() {
        XCTAssertEqual(RoutineRotation.next(order: ["a", "b", "c"], existing: all, lastDone: ["a": 10]), "b")
        XCTAssertEqual(RoutineRotation.next(order: ["a", "b", "c"], existing: all, lastDone: ["a": 10, "b": 20]), "c")
        XCTAssertEqual(RoutineRotation.next(order: ["a", "b", "c"], existing: all, lastDone: ["a": 10, "b": 20, "c": 30]), "a")
        // Done out of order: the most recent one decides, so a skipped day just moves the rotation on.
        XCTAssertEqual(RoutineRotation.next(order: ["a", "b", "c"], existing: all, lastDone: ["a": 40, "c": 30]), "b")
    }

    func testDeletedRoutinesAreSkippedAndOneLeftIsNoRotation() {
        XCTAssertEqual(RoutineRotation.next(order: ["a", "x", "b"], existing: all, lastDone: ["a": 1]), "b")
        XCTAssertNil(RoutineRotation.next(order: ["a", "x"], existing: all, lastDone: [:]))
        XCTAssertEqual(RoutineRotation.letter(0), "A")
        XCTAssertEqual(RoutineRotation.letter(2), "C")
    }
}
