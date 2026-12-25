import XCTest
@testable import StrandTraining

/// OpenGym plan files, from a fixture written for Aura in OpenGym's published plan format (13 Nov 2026).
final class OpenGymPlanTests: XCTestCase {
    private let catalogue: (String) -> String? = { ["exdb:0025": "Barbell Bench Press", "exdb:0043": "Barbell Full Squat",
                                                    "exdb:0464": "Front Plank", "exdb:0294": "Dumbbell Biceps Curl"][$0] }

    private func file(unit: String = "kg", _ ex: [[String: Any]], customEx: [[String: Any]] = []) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "opengym_plan": 1, "name": "My week", "unit": unit, "week": ["1": ["r1"]],
            "routines": [["id": "r1", "name": "Push", "ex": ex]], "customEx": customEx])
    }

    func testOnlyAPlanFileIsRecognised() {
        XCTAssertTrue(OpenGymPlan.isPlan(file([])))
        XCTAssertFalse(OpenGymPlan.isPlan(Data(#"{"history": []}"#.utf8)))
        XCTAssertNil(OpenGymPlan.read(Data("date,start_time\n".utf8), catalogue: catalogue))
    }

    func testRangesSingleCountsWeightsAndRest() throws {
        let read = try XCTUnwrap(OpenGymPlan.read(file(unit: "lb", [
            ["id": "0025", "sets": 3, "repsMin": 8, "repsMax": 12, "weight": 135, "restSec": 150, "note": "Pause on chest"],
            ["id": "0043", "sets": 5, "reps": 5, "weight": 225],
        ]), catalogue: catalogue))
        XCTAssertEqual(read.name, "My week")
        let r = try XCTUnwrap(read.routines.first)
        XCTAssertEqual(r.sourceId, "r1"); XCTAssertEqual(r.title, "Push")
        let bench = r.lines[0]
        XCTAssertEqual(bench.exerciseId, "exdb:0025"); XCTAssertEqual(bench.title, "Barbell Bench Press")
        XCTAssertEqual(bench.plan.sets.count, 3)
        XCTAssertEqual(bench.plan.sets.map { [$0.repsMin, $0.repsMax] }, Array(repeating: [8, 12], count: 3))
        XCTAssertEqual(try XCTUnwrap(bench.plan.sets[0].targetWeightKg), 135 * 0.45359237, accuracy: 1e-9)
        XCTAssertEqual(bench.plan.restSeconds, 150)
        XCTAssertEqual(bench.plan.note, "Pause on chest")
        XCTAssertEqual(r.lines[1].plan.sets.map { [$0.repsMin, $0.repsMax] }, Array(repeating: [5, 5], count: 5))
        XCTAssertTrue(r.lines.allSatisfy { $0.plan.sets.allSatisfy { $0.phase == .work } })
    }

    func testPyramidsHoldsIntensifiersAndSupersets() throws {
        let read = try XCTUnwrap(OpenGymPlan.read(file([
            ["id": "0025", "sets": 4, "pyramid": [12, 8, 6, "Max"], "pyramidWeight": [60, 70, 80, 0], "weight": 60, "sg": "a"],
            ["id": "0294", "sets": 3, "reps": 10, "weight": 14, "sg": "a",
             "intensifier": ["type": "dropset", "count": 2, "pct": 25]],
            ["id": "0464", "sets": 3, "mode": "time", "sec": 45, "lastToFailure": true],
        ]), catalogue: catalogue))
        let lines = try XCTUnwrap(read.routines.first).lines
        XCTAssertEqual(lines[0].plan.sets.map(\.repsMin), [12, 8, 6, nil])
        XCTAssertEqual(lines[0].plan.sets.map(\.targetWeightKg), [60, 70, 80, 60], "a 0 weight falls back to the entry's")
        XCTAssertEqual(lines[0].plan.sets.last?.intensifier, .amrap, "Max is as many as possible")
        XCTAssertNotNil(lines[0].plan.supersetId)
        XCTAssertEqual(lines[0].plan.supersetId, lines[1].plan.supersetId)
        XCTAssertEqual(lines[1].plan.sets.last?.intensifier, .dropSet)
        XCTAssertEqual(lines[1].plan.sets.last?.intensifierConfiguration?.segmentCount, 3)
        XCTAssertEqual(lines[1].plan.sets.last?.intensifierConfiguration?.loadReductionPercent, 25)
        XCTAssertEqual(lines[1].plan.sets.first?.intensifier, TrainingSetIntensifier.none)
        XCTAssertEqual(lines[2].plan.sets.map(\.targetDurationS), [45, 45, 45])
        XCTAssertNil(lines[2].plan.sets[0].repsMin)
        XCTAssertEqual(lines[2].plan.sets.last?.intensifier, TrainingSetIntensifier.none, "a hold is not taken to failure")
    }

    func testCustomExercisesComeAlongAndCardioAndUnknownIdsAreCounted() throws {
        let read = try XCTUnwrap(OpenGymPlan.read(file([
            ["id": "c-1", "sets": 3, "reps": 12],
            ["id": "3666", "sets": 1, "mode": "cardio", "min": 20],
            ["id": "9999", "sets": 3, "reps": 10],
        ], customEx: [["id": "c-1", "n": "Landmine Press"]]), catalogue: catalogue))
        let lines = try XCTUnwrap(read.routines.first).lines
        XCTAssertEqual(lines.map(\.title), ["Landmine Press"])
        XCTAssertEqual(lines[0].exerciseId, "opengym:c-1")
        XCTAssertEqual(read.leftOut, 2)
    }
}
