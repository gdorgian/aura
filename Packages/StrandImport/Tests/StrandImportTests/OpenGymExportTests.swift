import XCTest
@testable import StrandImport

/// OpenGym's history CSV, from a fixture written for Aura in OpenGym's published column format (13 Nov 2026).
final class OpenGymExportTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private let header = "date,start_time,end_time,workout,workout_note,exercise,exercise_id,body_part,superset_id,set,set_type,side,weight,unit,reps,rpe,rir,distance_km,seconds,incline,note,set_note"

    private func row(_ exercise: String, workout: String = "Push", start: String = "2026-11-10 18:00",
                     end: String = "2026-11-10 19:05", id: String, set: Int, type: String = "normal", side: String = "",
                     weight: String, unit: String = "kg", reps: String, distance: String = "", seconds: String = "",
                     note: String = "") -> String {
        "2026-11-10,\(start),\(end),\(workout),,\(exercise),\(id),chest,,\(set),\(type),\(side),\(weight),\(unit),\(reps),,,\(distance),\(seconds),,\(note),"
    }

    private func data(_ rows: [String]) -> Data { Data(([header] + rows).joined(separator: "\r\n").utf8) }

    func testItIsRecognisedAndHevysFileIsNot() {
        XCTAssertTrue(OpenGymExport.isHistoryCSV(Data(("\u{FEFF}" + header + "\r\n").utf8)), "with Excel's BOM")
        XCTAssertFalse(OpenGymExport.isHistoryCSV(Data("title,start_time,end_time,exercise_title,set_type,weight_kg,reps\n".utf8)))
    }

    func testAWorkoutKeepsItsTitleTimesUnitsAndSetTypes() throws {
        let file = data([
            row("Barbell Bench Press", id: "0025", set: 1, type: "warmup", weight: "40", reps: "10", note: "Elbows in"),
            row("Barbell Bench Press", id: "0025", set: 2, weight: "80", reps: "6"),
            row("Barbell Bench Press", id: "0025", set: 3, type: "failure", weight: "80", reps: "4"),
            row("Barbell Bench Press", id: "0025", set: 3, type: "drop", weight: "60", reps: "6"),
            row("Dumbbell Fly", id: "0308", set: 1, weight: "30", unit: "lb", reps: "12"),
        ])
        let w = try XCTUnwrap(OpenGymExport.workouts(data: file, zone: utc).workouts.first)
        XCTAssertEqual(w.title, "Push")
        XCTAssertEqual(w.end.timeIntervalSince(w.start), 65 * 60)
        XCTAssertEqual(w.sets.map { $0.setType }, ["warmup", "normal", "failure", "dropset", "normal"])
        XCTAssertTrue(w.sets[0].isWarmup)
        XCTAssertEqual(w.sets[0].note, "Elbows in")
        XCTAssertEqual(w.sets[0].exerciseId, "0025")
        XCTAssertEqual(try XCTUnwrap(w.sets[4].weightKg), 30 * 0.45359237, accuracy: 1e-9, "pounds become kilograms")

        let session = try XCTUnwrap(OpenGymExport.parse(data: file, zone: utc).sessions.first)
        XCTAssertEqual(session.setCount, 4, "the warm-up stays out")
        let expected: Double = 80 * 6 + 80 * 4 + 60 * 6 + 30 * 0.45359237 * 12
        XCTAssertEqual(session.volumeLoadKg, expected, accuracy: 1e-6)
    }

    func testBothSidesOfASetAreOneSetAtTheHeavierSide() throws {
        let file = data([
            row("Dumbbell Lunge", id: "0336", set: 1, side: "L", weight: "20", reps: "10", note: "Left first"),
            row("Dumbbell Lunge", id: "0336", set: 1, side: "R", weight: "20", reps: "11"),
            row("Dumbbell Lunge", id: "0336", set: 2, side: "L", weight: "22", reps: "8"),
            row("Dumbbell Lunge", id: "0336", set: 2, side: "R", weight: "20", reps: "10"),
        ])
        let sets = try XCTUnwrap(OpenGymExport.workouts(data: file, zone: utc).workouts.first).sets
        XCTAssertEqual(sets.map { $0.reps }, [11, 8])
        XCTAssertEqual(sets.map { $0.weightKg }, [20, 22])
        XCTAssertEqual(sets[0].note, "Left first", "the note rides on the first side")
    }

    func testAHoldIsKeptAndACardioRowIsSkipped() throws {
        let file = data([
            row("Plank", id: "0464", set: 1, weight: "0", reps: "", seconds: "60"),
            row("Treadmill", id: "3666", set: 1, weight: "", reps: "", distance: "2.5", seconds: "900"),
        ])
        let read = OpenGymExport.workouts(data: file, zone: utc)
        XCTAssertEqual(read.workouts.first?.sets.map { $0.exercise }, ["Plank"])
        XCTAssertNil(read.workouts.first?.sets.first?.reps)
        XCTAssertEqual(read.skipped, 1)
    }

    func testTwoWorkoutsAndAFormulaGuard() {
        let file = data([
            row("Barbell Squat", workout: "'=Legs", start: "2026-11-09 07:00", end: "2026-11-09 08:00", id: "0043", set: 1, weight: "100", reps: "5"),
            row("Barbell Bench Press", id: "0025", set: 1, weight: "80", reps: "6"),
        ])
        let ws = OpenGymExport.workouts(data: file, zone: utc).workouts
        XCTAssertEqual(ws.map { $0.title }, ["=Legs", "Push"], "oldest first, the spreadsheet apostrophe dropped")
    }
}
