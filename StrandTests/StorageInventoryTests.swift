import XCTest
@testable import NOOP_Staging

/// The storage breakdown and the safe clean: copies and leftovers only, never the record or newest backup.
final class StorageInventoryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("inv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support/FoodPhotos"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    private func file(_ path: String, _ bytes: Int, fill: UInt8 = 1, age: TimeInterval = 0) -> URL {
        let url = home.appendingPathComponent(path)
        FileManager.default.createFile(atPath: url.path, contents: Data(repeating: fill, count: bytes))
        if age > 0 { try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path) }
        return url
    }

    func testTwinBackupsGoButTheNewestStays() {
        let now = Date()
        let newest = file("Documents/noop-backup-3.noopbak", 5_000, fill: 7)
        let twin = file("Documents/noop-backup-2.noopbak", 5_000, fill: 7)
        let different = file("Documents/noop-backup-1.noopbak", 5_000, fill: 9)
        let backups = [(newest, Int64(5_000), now), (twin, Int64(5_000), now.addingTimeInterval(-86_400)),
                       (different, Int64(5_000), now.addingTimeInterval(-2 * 86_400))]
        XCTAssertEqual(StorageInventory.duplicates(backups), [twin])
    }

    func testOnlyRestoreCopiesOverAWeekOldAreCleaned() {
        let old = file("Library/Application Support/whoop-replaced-20261101.sqlite", 3_000, age: 10 * 86_400)
        _ = file("Library/Application Support/whoop-replaced-20261202.sqlite", 3_000, age: 86_400)
        _ = file("Library/Application Support/FoodPhotos/lunch.jpg", 2_000)
        let inv = StorageInventory.scan(home: home, record: 0, backups: [], working: 0)
        XCTAssertEqual(inv.oldRestoreCopies.map(\.lastPathComponent), [old.lastPathComponent])
        XCTAssertGreaterThanOrEqual(inv.bytes(.restoreCopies), 6_000)
        XCTAssertGreaterThanOrEqual(inv.bytes(.foodPhotos), 2_000)
        XCTAssertGreaterThanOrEqual(inv.cleanable, 3_000)
        XCTAssertGreaterThanOrEqual(inv.total, inv.bytes(.restoreCopies) + inv.bytes(.foodPhotos))
    }

    func testDownloadsAreTheirOwnPartAndNeverCleaned() throws {
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support/AuraDownloads/logReader"),
                                                withIntermediateDirectories: true)
        _ = file("Library/Application Support/AuraDownloads/logReader/aura-log-reader.gguf", 4_000)
        let inv = StorageInventory.scan(home: home, record: 0, backups: [], working: 0)
        XCTAssertGreaterThanOrEqual(inv.bytes(.downloads), 4_000)
        XCTAssertLessThan(inv.bytes(.other), 4_000)
        XCTAssertEqual(inv.cleanable, 0)
    }

    func testNoCopiesMeansNothingToClean() {
        let inv = StorageInventory.scan(home: home, record: 0, backups: [], working: 0)
        XCTAssertEqual(inv.cleanable, 0)
        XCTAssertTrue(inv.duplicateBackups.isEmpty)
    }
}
