import XCTest
@testable import StrandImport

final class StrongFitNotesExportTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!

    func testStrongExportBecomesWorkoutsWithWarmupsAndDuration() throws {
        let csv = """
        Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
        2026-11-10 18:30:00,Push A,1h 5m,Bench Press (Barbell),W,40,10,0,0,,,
        2026-11-10 18:30:00,Push A,1h 5m,Bench Press (Barbell),1,80,8,0,0,felt good,,8
        2026-11-10 18:30:00,Push A,1h 5m,Bench Press (Barbell),2,82.5,6,0,0,,,
        2026-11-10 18:30:00,Push A,1h 5m,Running,1,0,0,3.2,1200,,,
        2026-11-12 07:00:00,Pull,45m,Pull Up,1,0,10,0,0,,,
        """
        let data = Data(csv.utf8)
        XCTAssertEqual(StrongFitNotesExport.detect(data), .strong)
        let read = StrongFitNotesExport.workouts(data: data, zone: utc)
        XCTAssertEqual(read.workouts.count, 2)
        XCTAssertEqual(read.skipped, 1, "the run has distance and no reps")
        let push = read.workouts[0]
        XCTAssertEqual(push.title, "Push A")
        XCTAssertEqual(push.end.timeIntervalSince(push.start), 65 * 60)
        XCTAssertEqual(push.sets.map(\.isWarmup), [true, false, false])
        XCTAssertEqual(push.sets[2].weightKg, 82.5)
        XCTAssertEqual(push.sets[1].rpe, 8)
        XCTAssertEqual(read.workouts[1].sets.first?.reps, 10)
        XCTAssertEqual(StrongFitNotesExport.parse(data: data, zone: utc).sessions.count, 2)
    }

    func testStrongInPoundsAndWithCommaDecimals() throws {
        let csv = """
        Date;Workout Name;Duration;Exercise Name;Set Order;Weight;Reps;Distance;Seconds;Notes;Workout Notes;RPE
        2026-11-10 18:30:00;Legs;50m;Squat (Barbell);1;100;5;0;0;;;
        """
        let read = StrongFitNotesExport.workouts(data: Data(csv.utf8), strongWeightsInPounds: true, zone: utc)
        XCTAssertEqual(try XCTUnwrap(read.workouts.first?.sets.first?.weightKg), 45.359237, accuracy: 0.0001)
        XCTAssertEqual(StrongFitNotesExport.number("62,5"), 62.5)
        XCTAssertEqual(StrongFitNotesExport.number("1,234.5"), 1234.5)
    }

    func testFitNotesGroupsADayIntoOneWorkout() throws {
        let csv = """
        Date,Exercise,Category,Weight (kgs),Reps,Distance,Distance Unit,Time,Comment
        2026-11-10,Flat Barbell Bench Press,Chest,80.0,8,,,,
        2026-11-10,Flat Barbell Bench Press,Chest,80.0,7,,,,last one hard
        2026-11-10,Lat Pulldown,Back,60.0,10,,,,
        2026-11-11,Barbell Squat,Legs,100.0,5,,,,
        """
        let data = Data(csv.utf8)
        XCTAssertEqual(StrongFitNotesExport.detect(data), .fitNotes)
        let read = StrongFitNotesExport.workouts(data: data, zone: utc)
        XCTAssertEqual(read.workouts.count, 2)
        XCTAssertEqual(read.workouts[0].sets.count, 3)
        XCTAssertEqual(read.workouts[0].sets[1].note, "last one hard")
        XCTAssertEqual(read.workouts[0].end.timeIntervalSince(read.workouts[0].start), 270)
        XCTAssertEqual(StrongFitNotesExport.durationMinutes("1h 5m"), 65)
    }

    func testHevyAndOpenGymFilesAreNotTakenForStrong() {
        let hevy = Data("title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps\n".utf8)
        XCTAssertNil(StrongFitNotesExport.detect(hevy))
    }
}
