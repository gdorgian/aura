import XCTest
import GRDB
import ZIPFoundation
@testable import StrandImport

/// The record going into a backup and coming back out of it: people's only copy of their history.
final class BackupDatabaseTests: XCTestCase {
    private var dir: URL!
    private let entry = "noop-backup.sqlite"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("backup-db-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Two tables written together in every transaction, so half a transaction shows as unequal counts.
    private func makeStore(in folder: URL, rows: Int) throws -> DatabasePool {
        let pool = try DatabasePool(path: folder.appendingPathComponent("store.sqlite").path)
        try pool.write { db in
            try db.execute(sql: "CREATE TABLE a (id INTEGER PRIMARY KEY, v BLOB); CREATE TABLE b (id INTEGER PRIMARY KEY, v BLOB)")
        }
        try Self.add(rows, to: pool)
        return pool
    }

    private static func add(_ rows: Int, to pool: DatabasePool) throws {
        try pool.write { db in
            for table in ["a", "b"] {
                try db.execute(sql: """
                    WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < ?)
                    INSERT INTO \(table)(v) SELECT randomblob(500) FROM n
                    """, arguments: [rows])
            }
        }
    }

    private func content(_ db: Database) throws -> [Row] {
        try Row.fetchAll(db, sql: "SELECT 'a' AS t, id, v FROM a UNION ALL SELECT 'b', id, v FROM b ORDER BY t, id")
    }

    private func free(_ folder: URL) -> Int64 {
        var info = statfs()
        statfs(folder.path, &info)
        return Int64(info.f_bavail) * Int64(info.f_bsize)
    }

    private func makeBackup(of copy: URL, at url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create)
        try BackupDatabase.add(at: copy.path, to: archive, as: entry)
    }

    /// The strap keeps writing, and the WAL keeps being folded in and restarted, while clones are taken.
    func testEveryCloneIsOneWholeMomentWhileTheStoreIsWritten() throws {
        let pool = try makeStore(in: dir, rows: 200)
        let stop = DispatchSemaphore(value: 0), stopped = DispatchSemaphore(value: 0)
        // Written before `stopped` is signalled, read after it was waited for.
        nonisolated(unsafe) var failure: Error?
        Thread.detachNewThread {
            do {
                var round = 0
                while stop.wait(timeout: .now()) == .timedOut {
                    try Self.add(7, to: pool)
                    round += 1
                    // A full checkpoint may find a clone's read in its way and say busy, as beside any reader.
                    if round % 3 == 0 {
                        do { try pool.writeWithoutTransaction { _ = try $0.checkpoint(round % 2 == 0 ? .passive : .full) } }
                        catch let error as DatabaseError where error.resultCode == .SQLITE_BUSY {}
                    }
                }
            } catch { failure = error }
            stopped.signal()
        }
        for round in 0..<60 {
            let before = try pool.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM a")! }
            let copy = dir.appendingPathComponent("copy-\(round).sqlite").path
            XCTAssertTrue(BackupDatabase.clone(at: dir.appendingPathComponent("store.sqlite").path, to: copy))
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy + "-wal"))
            let queue = try DatabaseQueue(path: copy)
            try queue.read { db in
                let a = try Int.fetchOne(db, sql: "SELECT count(*) FROM a")!, b = try Int.fetchOne(db, sql: "SELECT count(*) FROM b")!
                XCTAssertEqual(a, b, "half a transaction in the copy")
                XCTAssertGreaterThanOrEqual(a, before, "a committed row is missing from the copy")
                XCTAssertEqual(try String.fetchOne(db, sql: "PRAGMA integrity_check"), "ok")
            }
            try queue.close()
            try FileManager.default.removeItem(atPath: copy)
        }
        stop.signal(); stopped.wait()
        XCTAssertNil(failure, "the backup got in the way of a write")
        XCTAssertEqual(try pool.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") }, "ok")
    }

    func testWhatComesOutIsTheRecordWithoutItsDeletedRows() throws {
        let pool = try makeStore(in: dir, rows: 4_000)
        let secret = "a deleted row that must not travel"
        try pool.write { db in
            try db.execute(sql: "INSERT INTO a(id, v) SELECT 100000 + id, CAST(? || id AS BLOB) FROM b", arguments: [secret])
        }
        try pool.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        try pool.write { db in try db.execute(sql: "DELETE FROM a WHERE id > 100000 OR id % 3 = 0; DELETE FROM b WHERE id > 1000") }
        let copy = dir.appendingPathComponent("copy.sqlite"), url = dir.appendingPathComponent("x.noopbak")
        XCTAssertTrue(BackupDatabase.clone(at: pool.path, to: copy.path))
        XCTAssertGreaterThan(try BackupDatabase.freePages(of: FileHandle(forReadingFrom: copy),
                                                          size: Int64(Data(contentsOf: copy).count)).pages.count, 100)
        try makeBackup(of: copy, at: url)
        let size = Int64(try Data(contentsOf: copy).count)
        XCTAssertTrue(try BackupDatabase.readsBack(url, entry: entry, size: size))

        let out = dir.appendingPathComponent("restored.sqlite")
        let archive = try Archive(url: url, accessMode: .read)
        _ = try archive.extract(XCTUnwrap(archive[entry]), to: out)
        let restored = try DatabaseQueue(path: out.path)
        XCTAssertEqual(try restored.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") }, "ok")
        XCTAssertEqual(try restored.read(content), try pool.read(content))
        XCTAssertGreaterThan(try Data(contentsOf: copy).ranges(of: Data(secret.utf8)).count, 1_000, "precondition")
        XCTAssertLessThan(try Data(contentsOf: out).ranges(of: Data(secret.utf8)).count, 60, "only a list page may keep some")
        // The restored record is a normal store again: it takes writes and reuses its free pages.
        try restored.write { try $0.execute(sql: "INSERT INTO a(v) SELECT v FROM b") }
        XCTAssertEqual(try restored.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") }, "ok")
    }

    func testADamagedOrCutBackupDoesNotReadBack() throws {
        let pool = try makeStore(in: dir, rows: 500)
        let copy = dir.appendingPathComponent("copy.sqlite"), url = dir.appendingPathComponent("x.noopbak")
        XCTAssertTrue(BackupDatabase.clone(at: pool.path, to: copy.path))
        try makeBackup(of: copy, at: url)
        let whole = try Data(contentsOf: url), size = Int64(try Data(contentsOf: copy).count)
        XCTAssertTrue(try BackupDatabase.readsBack(url, entry: entry, size: size))
        XCTAssertFalse(try BackupDatabase.readsBack(url, entry: entry, size: size + 1))
        var bad = whole
        bad[whole.count / 2] ^= 0xFF
        try bad.write(to: url)
        XCTAssertFalse((try? BackupDatabase.readsBack(url, entry: entry, size: size)) ?? false)
        try whole.prefix(whole.count / 2).write(to: url)
        XCTAssertThrowsError(try BackupDatabase.readsBack(url, entry: entry, size: size))
    }

    /// The pages and settings beside the record are checked too.
    func testADamagedFileBesideTheRecordDoesNotReadBack() throws {
        let pool = try makeStore(in: dir, rows: 50)
        let copy = dir.appendingPathComponent("copy.sqlite"), url = dir.appendingPathComponent("x.noopbak")
        XCTAssertTrue(BackupDatabase.clone(at: pool.path, to: copy.path))
        let page = dir.appendingPathComponent("page.jpg"), text = Data("a stored page, byte for byte".utf8)
        try text.write(to: page)
        do {
            let archive = try Archive(url: url, accessMode: .create)
            try BackupDatabase.add(at: copy.path, to: archive, as: entry)
            try archive.addEntry(with: "lab/page.jpg", fileURL: page, compressionMethod: .none)
        }
        let size = Int64(try Data(contentsOf: copy).count)
        XCTAssertTrue(try BackupDatabase.readsBack(url, entry: entry, size: size))
        var bytes = try Data(contentsOf: url)
        bytes[try XCTUnwrap(bytes.range(of: text)).lowerBound] ^= 0xFF
        try bytes.write(to: url)
        XCTAssertFalse(try BackupDatabase.readsBack(url, entry: entry, size: size))
    }

    func testNoCloneLeavesNothingBehind() throws {
        let copy = dir.appendingPathComponent("copy.sqlite")
        try Data("someone else's file".utf8).write(to: dir.appendingPathComponent("junk"))
        XCTAssertFalse(BackupDatabase.clone(at: dir.appendingPathComponent("junk").path, to: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }

    #if os(macOS)
    /// A real disk that fills up in the middle: the record and the last good backup stay as they were.
    func testAFullDiskHalfwayLeavesTheRecordAndTheLastBackup() throws {
        let disk = try DiskImage(megabytes: 60, in: dir)
        defer { disk.eject() }
        let pool = try makeStore(in: disk.mount, rows: 8_000)   // about 9 MB that does not pack
        try pool.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        let before = try pool.read(content)
        let good = disk.mount.appendingPathComponent("good.noopbak"), copy = disk.mount.appendingPathComponent("copy.sqlite")
        XCTAssertTrue(BackupDatabase.clone(at: pool.path, to: copy.path))
        let size = Int64(try Data(contentsOf: copy).count)
        try makeBackup(of: copy, at: good)
        try FileManager.default.removeItem(at: copy)

        // Leaves about 4 MB: room for a clone, not for a second backup and never for a full copy.
        let filler = disk.mount.appendingPathComponent("filler")
        try Data(count: 0).write(to: filler)
        let handle = try FileHandle(forWritingTo: filler)
        while free(disk.mount) > 5_000_000 { try handle.write(contentsOf: Data(repeating: 7, count: 500_000)); fsync(handle.fileDescriptor) }
        try handle.close()

        XCTAssertTrue(BackupDatabase.clone(at: pool.path, to: copy.path), "a clone needs no room")
        let next = disk.mount.appendingPathComponent("next.partial")
        XCTAssertThrowsError(try makeBackup(of: copy, at: next)) { error in
            XCTAssertEqual(error as? Data.DataError, .unwritableFile, "read as a full disk by the app")
        }
        XCTAssertFalse((try? BackupDatabase.readsBack(next, entry: entry, size: size)) ?? false, "the cut file never counts")
        try FileManager.default.removeItem(at: next)
        try FileManager.default.removeItem(at: copy)

        XCTAssertTrue(try BackupDatabase.readsBack(good, entry: entry, size: size))
        XCTAssertEqual(try pool.read { try String.fetchOne($0, sql: "PRAGMA integrity_check") }, "ok")
        XCTAssertEqual(try pool.read(content), before)
        try pool.close()
    }
    #endif

    /// In the background the work stays far under iOS's limit of 48 s in 60, a suspended app does not rest for the
    /// time it was away, and in front nothing rests.
    func testBackupRestsOnlyInTheBackground() {
        var now = 0.0, worked = 0.0, away = true, rests: [Double] = []
        let pace = BackupPace(inBackground: { away }, clock: { now }, sleep: { rests.append($0); now += $0 })
        pace.step()
        while now < 60 { now += 0.02; worked += 0.02; pace.step() }
        XCTAssertLessThan(worked, 24)
        now += 3_600
        pace.step()
        XCTAssertLessThanOrEqual(rests.last ?? 0, 1)
        away = false
        let before = rests.count
        for _ in 0..<10 { now += 0.02; pace.step() }
        XCTAssertEqual(rests.count, before)
    }
}

#if os(macOS)
/// A small APFS disk of its own.
struct DiskImage {
    let mount: URL
    init(megabytes: Int, in dir: URL) throws {
        let image = dir.appendingPathComponent("disk.sparseimage")
        mount = dir.appendingPathComponent("disk")
        guard Self.hdiutil(["create", "-size", "\(megabytes)m", "-fs", "APFS", "-type", "SPARSE", "-volname", "t", image.path]),
              Self.hdiutil(["attach", "-nobrowse", "-mountpoint", mount.path, image.path]) else {
            throw XCTSkip("no disk image on this machine")
        }
    }
    func eject() { _ = Self.hdiutil(["detach", "-force", mount.path]) }
    private static func hdiutil(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
#endif
