import XCTest
import CryptoKit
import GRDB
@testable import WhoopStore

final class ResearchExportTests: XCTestCase {
    private let now = Int(Date().timeIntervalSince1970)
    private let marker = "PRIVATE-MARKER-7f3a"
    private var folder: URL!
    private var source: URL { folder.appendingPathComponent("store/whoop.sqlite") }
    /// The report's own folder: the copy and anything written beside it.
    private var out: URL { folder.appendingPathComponent("out") }
    private var copy: URL { out.appendingPathComponent("aura-data.sqlite") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("research-\(UUID().uuidString)")
        for sub in ["store", "out"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Same file as before

    func testTheCopyHoldsTheSameSchemaAndRowsAsTheOldMethod() async throws {
        let store = try await WhoopStore(path: source.path)
        let old = folder.appendingPathComponent("old.sqlite")
        func compare(_ label: String, since: Int) async throws {
            try await store.exportResearchCopy(to: copy, since: since)
            try oldMethod(to: old, since: since)
            try assertSame(copy, old, label)
        }
        try await compare("empty store", since: now - 14 * 86_400)
        try await compare("empty store, all", since: 0)

        try fillStreams(days: 40, everySeconds: 600)
        try fillEveryTable()
        try rawWrite { db in
            // Extra shapes a later schema may use, and a header value to carry over.
            try db.execute(sql: """
                CREATE VIEW nightView AS SELECT * FROM sleepSession;
                CREATE TRIGGER battery_log AFTER INSERT ON battery BEGIN INSERT INTO event (deviceId, ts, kind, payloadJSON) VALUES (NEW.deviceId, NEW.ts, 'TRIGGERED', '{}'); END;
                CREATE TABLE futurePrivate (id TEXT PRIMARY KEY, words TEXT) WITHOUT ROWID;
                INSERT INTO futurePrivate VALUES ('a', '\(self.marker)');
                PRAGMA user_version = 7;
                """)
        }
        for days in [1, 14, 30] { try await compare("\(days) days", since: now - days * 86_400) }
        try await compare("all", since: 0)
        try await compare("nothing in the span", since: now + 10 * 86_400)
    }

    // MARK: - Privacy

    func testATableThatIsNotListedIsEmptyAndItsTextIsNotInTheFile() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 30, everySeconds: 3_600)
        try fillEveryTable()
        let oldWords = "OLD-EVENT-51c2", keptWords = "KEPT-EVENT-9d0e"
        try rawWrite { db in
            for (ts, words) in [(self.now - 20 * 86_400, oldWords), (self.now - 86_400, keptWords)] {
                try db.execute(sql: "INSERT INTO event (deviceId, ts, kind, payloadJSON) VALUES ('strap', ?, 'NOTE', ?)", arguments: [ts, words])
            }
        }
        let listed = Set(WhoopStore.researchStreamTables + WhoopStore.researchWholeTables)
        for since in [now - 14 * 86_400, 0] {
            try await store.exportResearchCopy(to: copy, since: since)
            let written = try DatabaseQueue(path: source.path), made = try DatabaseQueue(path: copy.path)
            let names = try await made.read { try Self.tables($0) }
            XCTAssertTrue(names.contains("logEntry") && names.contains("coachMessage") && names.contains("journal"), "\(names)")
            for table in names where !listed.contains(table) {
                let before = try await written.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \"\(table)\"") }
                let after = try await made.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \"\(table)\"") }
                XCTAssertGreaterThan(before ?? 0, 0, "\(table) had nothing to leak, so this proves nothing about it")
                XCTAssertEqual(after, 0, table)
            }
            try made.close()
            let bytes = try Data(contentsOf: copy)
            XCTAssertNil(bytes.range(of: Data(marker.utf8)))
            XCTAssertNotNil(bytes.range(of: Data(keptWords.utf8)), "the search itself must be able to find text")
            XCTAssertEqual(bytes.range(of: Data(oldWords.utf8)) == nil, since > 0)
        }
    }

    // MARK: - Space

    func testTheLargestSizeWhileItIsMadeIsTheFinalSize() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 200, everySeconds: 120)
        let since = now - 14 * 86_400

        let new = try await peak { try await store.exportResearchCopy(to: self.copy, since: since) }
        let final = try Self.size(of: out)
        let sourceBytes = try Self.size(of: source.deletingLastPathComponent())
        try FileManager.default.removeItem(at: copy)
        let old = try await peak { try self.oldMethod(to: self.copy, since: since) }
        let oldFinal = try Self.size(of: out)
        print("research copy: store \(sourceBytes), new largest \(new), new final \(final), old largest \(old), old final \(oldFinal)")

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["aura-data.sqlite"])
        XCTAssertLessThanOrEqual(new, final)
        XCTAssertLessThan(final, sourceBytes / 5)
        XCTAssertLessThan(final, oldFinal * 5 / 4)
        XCTAssertGreaterThan(old, final * 5, "the old method shows that the measuring sees a peak")
    }

    func testTheEstimateIsCloseToTheCopy() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 60, everySeconds: 30)
        // A strap clock that ran wild must not stretch the span.
        try rawWrite { try $0.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('strap', 4000000000, 60)") }
        for since in [now - 7 * 86_400, now - 30 * 86_400, 0] {
            let estimate = try await store.researchCopyBytes(since: since)
            try await store.exportResearchCopy(to: copy, since: since)
            let real = try Self.size(of: out)
            print("research estimate: \(estimate), real \(real)")
            XCTAssertGreaterThan(estimate, real * 85 / 100)
            XCTAssertLessThan(estimate, real * 115 / 100)
        }
    }

    func testAPhoneWithRoomForTheChosenDaysIsNotRefused() {
        let gb: Int64 = 1 << 30
        // The tester: 10 GB free, 6 GB of data, 14 days of it.
        XCTAssertNil(BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: gb), available: 10 * gb))
        XCTAssertNil(BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: 6 * gb), available: 10 * gb))
        XCTAssertNotNil(BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: gb), available: gb))
    }

    /// Every stream is read through its key, for the chosen days only, and nothing is sorted on the side.
    func testNoStreamIsScannedWholeOrSorted() async throws {
        let store = try await WhoopStore(path: source.path)
        try await store.exportResearchCopy(to: copy, since: 0)
        let made = ResearchCopy()
        defer { made.close() }
        try made.open(copy.path, source: source.path)
        let planner = try DatabaseQueue(path: copy.path)
        try await planner.writeWithoutTransaction { [source] in try $0.execute(sql: "ATTACH DATABASE ? AS src", arguments: [source.path]) }
        for table in WhoopStore.researchStreamTables {
            let sql = ResearchCopy.insert(table, columns: try made.columns(table), key: try made.key(table), since: 5)
            let plan = try await planner.writeWithoutTransaction { db in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: ["strap"]).map { $0["detail"] as String }.joined(separator: "; ")
            }
            XCTAssertTrue(plan.contains("SEARCH") && plan.contains("(deviceId=? AND ts>?)"), "\(table): \(plan)")
            XCTAssertFalse(plan.contains("TEMP B-TREE"), "\(table): \(plan)")
        }
    }

    // MARK: - The store itself

    func testTheStoreIsUnchangedAndCannotBeWrittenTo() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 20, everySeconds: 600)
        func state() throws -> [String] {
            try ["", "-wal"].map { suffix in
                let data = (try? Data(contentsOf: URL(fileURLWithPath: source.path + suffix))) ?? Data()
                return SHA256.hash(data: data).description
            }
        }
        let before = try state()
        _ = try await store.researchCopyBytes(since: 0)
        try await store.exportResearchCopy(to: copy, since: now - 5 * 86_400)
        XCTAssertEqual(try state(), before)

        let direct = ResearchCopy()
        defer { direct.close() }
        try direct.open(folder.appendingPathComponent("direct.sqlite").path, source: source.path)
        XCTAssertThrowsError(try direct.rows("DELETE FROM src.hrSample")) {
            XCTAssertEqual(($0 as? DatabaseError)?.resultCode, .SQLITE_READONLY)
        }
    }

    func testTheAppKeepsWritingAndTheCopyIsOneMoment() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 200, everySeconds: 60)
        let done = Flag(), copy = self.copy
        let export = Task {
            defer { done.set() }
            try await store.exportResearchCopy(to: copy, since: 0)
        }
        // One transaction writes the same second to the first and the last table the copy reads.
        var written = 0
        while !done.isSet {
            let ts = now + written
            try await store.pairForTest(ts: ts)
            written += 1
        }
        try await export.value
        XCTAssertGreaterThan(written, 5, "writes waited for the copy")
        let made = try DatabaseQueue(path: copy.path)
        let counts = try await made.read { db in
            try ["hrSample", "battery"].map { try Int.fetchOne(db, sql: "SELECT count(*) FROM \($0) WHERE deviceId = 'pair'") ?? -1 }
        }
        XCTAssertEqual(counts[0], counts[1])
    }

    // MARK: - Failure

    func testNothingIsLeftWhenTheStoreCannotBeRead() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 2, everySeconds: 600)
        try rawWrite { try $0.execute(sql: "ALTER TABLE battery RENAME COLUMN ts TO tsOld") }
        try Data("left by a crash".utf8).write(to: URL(fileURLWithPath: copy.path + "-journal"))
        do {
            try await store.exportResearchCopy(to: copy, since: 0)
            XCTFail("the copy should have failed")
        } catch { XCTAssertFalse(BackupSpace.isDiskFull(error)) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }

    #if os(macOS)
    /// A volume of 8 MB that really fills up.
    func testAFullDiskIsReportedAsOneAndNothingIsLeft() async throws {
        let store = try await WhoopStore(path: source.path)
        try fillStreams(days: 100, everySeconds: 120)
        let image = folder.appendingPathComponent("small.dmg").path, mount = folder.appendingPathComponent("small").path
        guard hdiutil(["create", "-size", "8m", "-fs", "HFS+", "-volname", "small", image]),
              hdiutil(["attach", image, "-nobrowse", "-mountpoint", mount]) else { throw XCTSkip("no small volume here") }
        defer { _ = hdiutil(["detach", mount, "-force"]) }
        let target = URL(fileURLWithPath: mount).appendingPathComponent("aura-data.sqlite")
        do {
            try await store.exportResearchCopy(to: target, since: 0)
            XCTFail("the copy should not fit")
        } catch { XCTAssertTrue(BackupSpace.isDiskFull(error), "\(error)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: mount).filter { $0.hasPrefix("aura-data") }, [])
    }

    private func hdiutil(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
    #endif

    // MARK: - Helpers

    /// How the copy was made before: the whole store, then the deletes, then a second vacuum.
    private func oldMethod(to url: URL, since: Int) throws {
        try? FileManager.default.removeItem(at: url)
        try DatabaseQueue(path: source.path).vacuum(into: url.path)
        let copy = try DatabaseQueue(path: url.path)
        try copy.write { db in
            for table in try Self.tables(db) where !WhoopStore.researchWholeTables.contains(table) {
                if WhoopStore.researchStreamTables.contains(table) {
                    try db.execute(sql: "DELETE FROM \"\(table)\" WHERE ts < ?", arguments: [since])
                } else {
                    try db.execute(sql: "DELETE FROM \"\(table)\"")
                }
            }
        }
        try copy.vacuum()
        try copy.close()
    }

    private static func tables(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
    }

    private func assertSame(_ a: URL, _ b: URL, _ label: String) throws {
        let queue = try DatabaseQueue(path: a.path)
        defer { try? queue.close() }
        try queue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS old", arguments: [b.path])
            XCTAssertEqual(try String.fetchAll(db, sql: "PRAGMA main.integrity_check"), ["ok"], label)
            for schema in ["main", "old"] {
                let other = schema == "main" ? "old" : "main"
                let extra = try String.fetchAll(db, sql: """
                    SELECT type || ' ' || name FROM (SELECT type, name, tbl_name, sql FROM \(schema).sqlite_master
                      EXCEPT SELECT type, name, tbl_name, sql FROM \(other).sqlite_master)
                    """)
                XCTAssertEqual(extra, [], "\(label): only in \(schema)")
            }
            for setting in ["user_version", "application_id", "page_size", "auto_vacuum", "encoding", "journal_mode"] {
                XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA main.\(setting)"), try String.fetchOne(db, sql: "PRAGMA old.\(setting)"), "\(label): \(setting)")
            }
            for table in try Self.tables(db) {
                let count = { (schema: String) in try Int.fetchOne(db, sql: "SELECT count(*) FROM \(schema).\"\(table)\"") ?? -1 }
                XCTAssertEqual(try count("main"), try count("old"), "\(label): \(table)")
                let different = try Int.fetchOne(db, sql: "SELECT count(*) FROM (SELECT * FROM main.\"\(table)\" EXCEPT SELECT * FROM old.\"\(table)\")")
                XCTAssertEqual(different, 0, "\(label): \(table)")
            }
        }
    }

    private func rawWrite(_ block: @escaping (Database) throws -> Void) throws {
        var config = Configuration()
        config.foreignKeysEnabled = false
        config.busyMode = .timeout(5)
        let queue = try DatabaseQueue(path: source.path, configuration: config)
        try queue.write(block)
        try queue.close()
    }

    /// Two devices' samples in every stream table, evenly over `days`, by way of each table's own columns.
    private func fillStreams(days: Int, everySeconds step: Int) throws {
        try rawWrite { db in
            for table in WhoopStore.researchStreamTables {
                for (device, first) in [("strap", self.now - days * 86_400), ("ring", self.now - days * 43_200)] {
                    let columns = try db.columns(in: table)
                    let values = columns.map { column -> String in
                        switch column.name {
                        case "deviceId": "'\(device)'"
                        case "ts": "t"
                        default: Self.value(column.type, text: "'{\"v\":' || (t % 97) || '}'", number: "(t / \(step)) % 97")
                        }
                    }
                    try db.execute(sql: """
                        WITH RECURSIVE s(t) AS (SELECT \(first) UNION ALL SELECT t + \(step) FROM s WHERE t + \(step) <= \(self.now))
                        INSERT INTO "\(table)" (\(columns.map { "\"\($0.name)\"" }.joined(separator: ","))) SELECT \(values.joined(separator: ",")) FROM s
                        """)
                }
            }
        }
    }

    /// One row in every table that is still empty; its text and blobs are the marker in tables that are not listed.
    private func fillEveryTable() throws {
        let listed = Set(WhoopStore.researchStreamTables + WhoopStore.researchWholeTables)
        try rawWrite { db in
            for table in try Self.tables(db) {
                guard try Int.fetchOne(db, sql: "SELECT count(*) FROM \"\(table)\"") == 0 else { continue }
                let columns = try db.columns(in: table), words = listed.contains(table) ? "plain" : self.marker
                let values = columns.map { Self.value($0.type, text: "'\(words)'", number: "1") }
                try db.execute(sql: "INSERT INTO \"\(table)\" (\(columns.map { "\"\($0.name)\"" }.joined(separator: ","))) VALUES (\(values.joined(separator: ",")))")
            }
        }
    }

    private static func value(_ type: String, text: String, number: String) -> String {
        switch type.uppercased() {
        case "TEXT": text
        case "BLOB": "CAST(\(text) AS BLOB)"
        default: number
        }
    }

    private static func size(of folder: URL) throws -> Int64 {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return names.reduce(0) { total, name in
            let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
            return total + ((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// The largest total size of the files in `out` while `work` runs.
    private func peak(_ work: () async throws -> Void) async throws -> Int64 {
        let done = Flag(), folder = out
        let watch = Task.detached { () -> Int64 in
            var largest: Int64 = 0
            while !done.isSet {
                largest = max(largest, (try? Self.size(of: folder)) ?? 0)
                usleep(500)
            }
            return largest
        }
        do { try await work() } catch { done.set(); throw error }
        done.set()
        return max(await watch.value, try Self.size(of: folder))
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

private extension WhoopStore {
    func pairForTest(ts: Int) throws {
        try syncWrite { db in
            try db.execute(sql: "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('pair', ?, 60)", arguments: [ts])
            try db.execute(sql: "INSERT INTO battery (deviceId, ts, soc) VALUES ('pair', ?, 50)", arguments: [ts])
        }
    }
}
