import XCTest
import GRDB
@testable import WhoopStore

final class BackupSpaceTests: XCTestCase {
    private let mb: Int64 = 1_048_576

    func testRestoreNeedsTheBackupAndASnapshotOfTheRecord() {
        XCTAssertEqual(BackupSpace.required(backupBytes: 968 * mb, recordBytes: 100 * mb, merging: false),
                       968 * mb + 100 * mb + BackupSpace.margin)
    }

    func testMergeAlsoLeavesRoomForTheRecordToGrowByTheBackup() {
        XCTAssertEqual(BackupSpace.required(backupBytes: 968 * mb, recordBytes: 100 * mb, merging: true),
                       2 * 968 * mb + 100 * mb + BackupSpace.margin)
    }

    func testShortfallIsTheMissingAmountOrNil() {
        XCTAssertEqual(BackupSpace.shortfall(required: 2_000, available: 1_500), 500)
        XCTAssertNil(BackupSpace.shortfall(required: 2_000, available: 2_000))
        XCTAssertNil(BackupSpace.shortfall(required: 2_000, available: 5_000))
    }

    func testABackupNeedsACopyOfTheRecordAndTheZipBesideIt() {
        let gb: Int64 = 1 << 30
        XCTAssertEqual(BackupSpace.requiredForBackup(recordBytes: 16 * gb), 20 * gb + BackupSpace.margin)
        // The copy alone fits here, the zip after it does not.
        XCTAssertNotNil(BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: 4 * gb),
                                              available: 4 * gb + BackupSpace.margin))
        // vex: 2.3 GB free against a 15 GB record is refused up front.
        XCTAssertNotNil(BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: 15 * gb), available: 2 * gb))
    }

    func testAFullDiskIsRecognisedAlsoWhenWrapped() {
        let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        XCTAssertTrue(BackupSpace.isDiskFull(full))
        XCTAssertTrue(BackupSpace.isDiskFull(POSIXError(.ENOSPC)))
        XCTAssertTrue(BackupSpace.isDiskFull(CocoaError(.fileWriteOutOfSpace)))
        XCTAssertTrue(BackupSpace.isDiskFull(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: full])))
        XCTAssertTrue(BackupSpace.isDiskFull(DatabaseError(resultCode: .SQLITE_FULL)))
        XCTAssertFalse(BackupSpace.isDiskFull(DatabaseError(resultCode: .SQLITE_BUSY)))
        XCTAssertFalse(BackupSpace.isDiskFull(CocoaError(.fileWriteNoPermission)))
        XCTAssertFalse(BackupSpace.isDiskFull(NSError(domain: "SQLite", code: Int(ENOSPC))))
    }

    /// Sharing the record's blocks: a 16 GB record needs about 4 GB free, a quarter of its size.
    func testAClonedBackupNeedsRoomForTheZipOnly() {
        let gb: Int64 = 1_073_741_824
        XCTAssertEqual(BackupSpace.requiredForClonedBackup(recordBytes: 16 * gb), 4 * gb + BackupSpace.margin)
    }
}
