import XCTest
@testable import StrandTraining

final class ExerciseMediaPolicyTests: XCTestCase {
    func testHighQualityClipsResolveByCatalogueNumberAndById() throws {
        let byNumber = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "noop:barbell-bench-press" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipName(for: byNumber), "benchPressBarbell")
        let byId = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "noop:plank" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipName(for: byId), "plank")
        let none = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "noop:weighted-pull-up" })
        XCTAssertNil(ExerciseMediaPolicy.hqClipName(for: none))
        let added = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "aura:typewriter-pull-up" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipName(for: added), "pullUpTypewriter")
    }

    func testOtherTakesFollowTheMainClipAndTheTricepsMachineShowsItsOwnMovement() throws {
        let row = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "exdb:0499" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipNames(for: row), ["invertedRow", "inverted_row"])
        let triceps = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "exdb:0607" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipNames(for: triceps), ["machine_triceps_extension"])
        let added = try XCTUnwrap(TrainingExerciseLibrary.all.first { $0.id == "aura:shadow-boxing" })
        XCTAssertEqual(ExerciseMediaPolicy.hqClipNames(for: added), ["boxing"])
    }

    func testEveryClipMapEntryNamesAnExerciseTheAppOffers() {
        let ids = Set(TrainingExerciseLibrary.all.map(\.id))
        XCTAssertEqual(ExerciseMediaPolicy.hqMappedExerciseIds.subtracting(ids), [])
        XCTAssertEqual(Set(AuraExerciseCatalog.exercises.map(\.id)).count, AuraExerciseCatalog.exercises.count)
    }

    func testAllDayScheduleRemainsUpcomingTodayAndOldTimedEntriesKeepTheirMeaning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let noon = Date(timeIntervalSince1970: 1_728_043_200)
        let midnight = calendar.startOfDay(for: noon)
        let allDay = RoutineScheduleEntry(routineID: "routine", routineName: "A", date: midnight, includesTime: false)
        XCTAssertTrue(allDay.isUpcoming(asOf: noon, calendar: calendar))
        XCTAssertFalse(allDay.isUpcoming(asOf: noon.addingTimeInterval(86_400), calendar: calendar))
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(allDay)) as? [String: Any])
        legacy.removeValue(forKey: "includesTime")
        let old = try JSONDecoder().decode(RoutineScheduleEntry.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.includesTime)
        XCTAssertFalse(old.isUpcoming(asOf: noon, calendar: calendar))
        XCTAssertEqual(try JSONDecoder().decode(RoutineScheduleEntry.self, from: JSONEncoder().encode(allDay)), allDay)
    }

    func testLegacyPlanDecodesWithoutSupersetOrPerSetRestAndNewValuesRoundTrip() throws {
        let old = RoutineExercise(exerciseId: "push-up", sets: [.init(repsMin: 10)])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object.removeValue(forKey: "supersetId")
        let decoded = try JSONDecoder().decode(RoutineExercise.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(decoded.supersetId)
        XCTAssertNil(decoded.sets[0].restSeconds)
        XCTAssertNil(decoded.backupExercise)
        var current = decoded
        current.supersetId = UUID()
        current.sets[0].restSeconds = 75
        current.backupExercise = "Dumbbell Bench Press"
        XCTAssertEqual(try JSONDecoder().decode(RoutineExercise.self, from: JSONEncoder().encode(current)), current)
        let copy = RoutineEditing.duplicate(.init(title: "A", exercises: [current]), title: "B", now: 1)
        XCTAssertEqual(copy.exercises[0].sets[0].restSeconds, 75)
        XCTAssertEqual(copy.exercises[0].backupExercise, "Dumbbell Bench Press")
        XCTAssertNotEqual(copy.exercises[0].sets[0].id, current.sets[0].id)
    }

    /// The release packs only the HD stills in `Tools/exercise-hqstills.txt`. An HD still is shown only for an
    /// exercise with no catalogue number (every number has a still), so the list must hold exactly those.
    func testTheReleasePacksEveryHDStillTheAppCanAskFor() throws {
        let root = URL(fileURLWithPath: #filePath).pathComponents.dropLast(5).joined(separator: "/")
        let list = "\(root)/Tools/exercise-hqstills.txt"
        // The public source has no exercise pictures and no list of them.
        try XCTSkipUnless(FileManager.default.fileExists(atPath: list), "No exercise pictures in this copy")
        let listed = try String(contentsOfFile: list, encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let all = TrainingExerciseLibrary.all
        let asked = Set(all.filter { ExerciseMediaPolicy.bundledId(for: $0) == nil }.compactMap(ExerciseMediaPolicy.hqClipName))
        XCTAssertEqual(listed, asked.sorted())
        // A number the packing script does not check for a still would break the rule above.
        let numbers = Set((BundledExerciseCatalog.exercises + OpenGymExerciseCatalog.exercises).compactMap(\.sourceId))
            .union(AuraExerciseCatalog.mediaNumbers.values)
        XCTAssertEqual(Set(all.compactMap(ExerciseMediaPolicy.bundledId)).subtracting(numbers), [])
        // The wearer's own exercise has no picture.
        XCTAssertNil(ExerciseMediaPolicy.hqClipName(for: TrainingExercise(id: "custom-1", title: "Plank", mode: .duration, source: .user)))
    }
}
