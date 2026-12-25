import XCTest
@testable import StrandTraining

final class BenchAngleTests: XCTestCase {
    /// A routine line saved before the angle existed opens unchanged, and saves without a new field.
    func testOldLineHasNoAngleAndGainsNone() throws {
        let line = RoutineExercise(exerciseId: "incline-dumbbell-press", sets: [.init(repsMin: 8, repsMax: 10)])
        let old = try JSONEncoder().encode(line)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("benchAngle"))
        XCTAssertEqual(try JSONDecoder().decode(RoutineExercise.self, from: old), line)
    }

    func testAngleIsSavedAndCopied() throws {
        let line = RoutineExercise(exerciseId: "incline-dumbbell-press", sets: [.init()], benchAngle: -15)
        let read = try JSONDecoder().decode(RoutineExercise.self, from: JSONEncoder().encode(line))
        XCTAssertEqual(read.benchAngle, -15)
        XCTAssertEqual(RoutineEditing.duplicate(.init(title: "", exercises: [line]), title: "", now: 0).exercises[0].benchAngle, -15)
    }

    func testOfferedOnlyForBenchLifts() throws {
        func applies(_ id: String) throws -> Bool {
            BenchAngle.applies(to: try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == id }, id))
        }
        XCTAssertTrue(try applies("noop:barbell-bench-press"))
        XCTAssertTrue(try applies("noop:incline-dumbbell-press"))
        XCTAssertFalse(try applies("noop:hip-thrust"))
        XCTAssertFalse(try applies("noop:bulgarian-split-squat"))
        XCTAssertFalse(try applies("exdb:0812"))
    }
}
