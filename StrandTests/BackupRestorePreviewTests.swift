import XCTest
import SQLite3
import WhoopStore
@testable import NOOP_Staging

/// The restore preview says what Add will do: the same keep-or-take rule as `BackupMergeSettings`, and the
/// counts read from the database without changing it.
final class BackupRestorePreviewTests: XCTestCase {

    private var suites: [String] = []

    override func tearDownWithError() throws {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "backuppreview-test-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    /// This phone changed its weight; the backup brings another weight, imperial units and a max heart rate.
    private func phoneAndBackup() throws -> (UserDefaults, [String: Any]) {
        let phone = try freshDefaults()
        phone.set(80.0, forKey: "profile.weightKg")
        phone.set(30, forKey: "profile.age")
        let backup: [String: Any] = ["profile.age": 30, "profile.weightKg": 78.0, "units.distance": "imperial",
                                     "profile.hrMax": 185]
        return (phone, backup)
    }

    func testListsWhatAddBringsAndWhatThisPhoneKeepsAndAddDoesThat() throws {
        let (phone, backup) = try phoneAndBackup()
        let changes = BackupRestorePreview.changes(backup: backup, defaults: phone, phoneHoldsData: true)
        XCTAssertEqual(changes, [
            .init(line: "Weight: 78 kg (here 80 kg)", keptHere: true),
            .init(line: "Max heart rate: 185 bpm (here not set)", keptHere: false),
            .init(line: "Distance units: imperial (here not set)", keptHere: false),
        ])
        // The result matches the preview.
        BackupMergeSettings.apply(try XCTUnwrap(BackupSettings.encode(backup)), to: phone)
        XCTAssertEqual(phone.double(forKey: "profile.weightKg"), 80.0)
        XCTAssertEqual(phone.integer(forKey: "profile.hrMaxOverride"), 185)
        XCTAssertEqual(phone.string(forKey: "units.distance"), "imperial")
    }

    func testOnAnEmptyRecordTheBackupIsTakenEverywhere() throws {
        let (phone, backup) = try phoneAndBackup()
        let changes = BackupRestorePreview.changes(backup: backup, defaults: phone, phoneHoldsData: false)
        XCTAssertEqual(changes.count, 3)
        XCTAssertFalse(changes.contains(where: \.keptHere))
    }

    func testMatchingSettingsSayTheyMatch() throws {
        let phone = try freshDefaults()
        phone.set("imperial", forKey: "units.distance")
        let preview = BackupRestorePreview(
            backup: .init(days: 412, nights: 380, workouts: 95), phone: .init(days: 30, nights: 28, workouts: 4),
            changes: BackupRestorePreview.changes(backup: ["units.distance": "imperial"], defaults: phone, phoneHoldsData: true))
        XCTAssertEqual(preview.changes, [])
        XCTAssertEqual(preview.text(asking: true), """
            If you add:
            In the backup: days 412, nights 380, workouts 95.
            On this phone: days 30, nights 28, workouts 4.
            Your settings here already match.
            """)
    }

    func testKeptLinesAreMarked() {
        let preview = BackupRestorePreview(changes: [.init(line: "Weight: 78 kg (here 80 kg)", keptHere: true)])
        XCTAssertEqual(preview.text(asking: false), "Settings in this backup:\nWeight: 78 kg (here 80 kg) · kept from this phone")
    }

    func testCountsReadTheDatabaseWithoutChangingIt() throws {
        let path = NSTemporaryDirectory() + "preview-\(UUID().uuidString).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        for sql in ["CREATE TABLE dailyMetric (deviceId TEXT, day TEXT)",
                    "INSERT INTO dailyMetric VALUES ('a', '2026-12-01'), ('b', '2026-12-01'), ('a', '2026-12-02')",
                    "CREATE TABLE sleepSession (deviceId TEXT, startTs INTEGER)",
                    "INSERT INTO sleepSession VALUES ('a', 1), ('a', 2), ('a', 3)"] {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        sqlite3_close(db)
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertEqual(DataBackup.counts(atPath: path, immutable: true), .init(days: 2, nights: 3, workouts: 0),
                       "a missing workout table counts 0")
        XCTAssertEqual(DataBackup.counts(atPath: path, immutable: false), .init(days: 2, nights: 3, workouts: 0))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before)
        XCTAssertNil(DataBackup.counts(atPath: path + "-missing", immutable: true))
    }
}
