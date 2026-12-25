import Foundation
import GRDB

/// How much free space bringing a backup in needs, so a phone that is short refuses before anything moves
/// instead of ending with an empty or half-written record.
public enum BackupSpace {
    /// Head room left over for the app and the system while the work runs.
    public static let margin: Int64 = 200 * 1_048_576

    /// Bytes needed at once. A restore unpacks the backup (`backupBytes`) and snapshots the current record
    /// (`recordBytes`); the copy into place is an APFS clone of the unpacked file. A merge unpacks the backup,
    /// snapshots the record, and the merged copy can grow by up to the whole backup.
    public static func required(backupBytes: Int64, recordBytes: Int64, merging: Bool) -> Int64 {
        backupBytes * (merging ? 2 : 1) + recordBytes + margin
    }

    /// Bytes needed at once to write a backup: a whole copy of the record, and the zip made from it beside it.
    /// The zip is counted as a quarter of the record; records shrink to 10 to 20 % (vex, 30 Nov 2026: SQLite 13
    /// with 2.3 GB free and a 15 GB record).
    public static func requiredForBackup(recordBytes: Int64) -> Int64 {
        recordBytes + recordBytes / 4 + margin
    }

    /// The same when the copy shares its blocks with the record (`BackupDatabase.clone`): only the zip takes room.
    public static func requiredForClonedBackup(recordBytes: Int64) -> Int64 {
        recordBytes / 4 + margin
    }

    /// Whether `error`, or an error it wraps, says the disk is full.
    public static func isDiskFull(_ error: Error) -> Bool {
        if (error as? DatabaseError)?.resultCode == .SQLITE_FULL { return true }
        var next: NSError? = error as NSError
        while let e = next {
            if e.domain == NSPOSIXErrorDomain, e.code == Int(ENOSPC) { return true }
            if e.domain == NSCocoaErrorDomain, e.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
            next = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// How many more bytes are needed, or nil when `available` is enough.
    public static func shortfall(required: Int64, available: Int64) -> Int64? {
        required > available ? required - available : nil
    }
}
