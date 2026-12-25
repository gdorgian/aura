import Foundation
import GRDB
import ZIPFoundation

// MARK: - The record inside a backup, without a second full copy
//
// The snapshot is a clone: on APFS it shares its blocks with the record, so it takes no room of its own. It
// is then packed straight into the archive piece by piece, and the archive is read back whole before it
// counts as done. The record itself is only ever read.

public enum BackupDatabase {
    /// Whether the volume that holds `path` can make a copy that shares its blocks.
    public static func canClone(at path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeSupportsFileCloningKey]))?
            .volumeSupportsFileCloning == true
    }

    /// Clones the store at `path`, with the committed pages still in its WAL, into the one file `dest`. False
    /// when that could not be done; nothing is left at `dest` then, and a full copy is the way.
    ///
    /// The clones are made inside a read transaction. A checkpoint can then copy only pages that are also still
    /// in the WAL, and the WAL cannot start over while it holds anything the main file lacks, so the two clones
    /// together are one consistent store while the strap keeps writing. `clonefile` works on paths: opening the
    /// live file here would drop this process's SQLite locks on it when the handle closed.
    public static func clone(at path: String, to dest: String) -> Bool {
        do {
            var patient = Configuration()
            patient.busyMode = .timeout(5)
            let live = try DatabaseQueue(path: path, configuration: patient)
            try live.read { db in
                _ = try Int.fetchOne(db, sql: "SELECT count(*) FROM sqlite_master")
                try cloneFile(path, dest)
                do { try cloneFile(path + "-wal", dest + "-wal") } catch POSIXError.ENOENT {}
            }
            try live.close()
            // A clone keeps the date of the original, and scratch files are cleaned up by age.
            try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dest)
            // Folds the WAL in and leaves one plain file.
            let copy = try DatabaseQueue(path: dest)
            let mode = try copy.writeWithoutTransaction { try String.fetchOne($0, sql: "PRAGMA journal_mode = DELETE") }
            try copy.close()
            guard mode == "delete" else { throw POSIXError(.EBUSY) }
            return true
        } catch {
            for s in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dest + s) }
            return false
        }
    }

    private static func cloneFile(_ from: String, _ to: String) throws {
        guard clonefile(from, to, 0) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Packs the database file at `path` into `archive` piece by piece. Free pages go in as zeros: deleted rows
    /// stay out of the backup, and the zeros pack to almost nothing. `pace` runs before each piece (`BackupPace`).
    public static func add(at path: String, to archive: Archive, as name: String, pace: () -> Void = {}) throws {
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        let size = try Int64(file.seekToEnd())
        let free = try freePages(of: file, size: size)
        try archive.addEntry(with: name, type: .file, uncompressedSize: size, compressionMethod: .deflate,
                             bufferSize: 1 << 18) { position, count in
            pace()
            try file.seek(toOffset: UInt64(position))
            guard var piece = try file.read(upToCount: count), piece.count == count else { throw POSIXError(.EIO) }
            free.blank(&piece, at: position)
            return piece
        }
    }

    /// Unpacks every entry again without keeping it. False when one does not match its checksum, or when the
    /// database entry `name` does not hold the `size` bytes that went in. Throws when the file could not be read
    /// at all.
    public static func readsBack(_ url: URL, entry name: String, size: Int64, pace: () -> Void = {}) throws -> Bool {
        let archive = try Archive(url: url, accessMode: .read)
        guard archive[name] != nil else { return false }
        for entry in archive where entry.type == .file {
            var count: Int64 = 0
            do {
                let checksum = try archive.extract(entry, bufferSize: 1 << 18) { count += Int64($0.count); pace() }
                guard checksum == entry.checksum, entry.path != name || count == size else { return false }
            } catch let error as Data.DataError {
                throw error   // the file could not be read, which says nothing about what is in it
            } catch {
                return false
            }
        }
        return true
    }

    // MARK: Free pages

    struct FreePages {
        var pageSize = 0
        var pages = Set<Int64>()

        /// Zeros the parts of `piece`, which starts at `position` in the file, that lie in free pages.
        func blank(_ piece: inout Data, at position: Int64) {
            guard !pages.isEmpty else { return }
            let size = Int64(pageSize), end = position + Int64(piece.count)
            for page in (position / size)...((end - 1) / size) where pages.contains(page + 1) {
                let from = Int(max(page * size, position) - position), to = Int(min((page + 1) * size, end) - position)
                piece.replaceSubrange(from..<to, with: repeatElement(0, count: to - from))
            }
        }
    }

    /// The pages on SQLite's free list that hold nothing it will read again. Its list pages themselves are kept.
    /// A list that does not add up gives none: then the file goes in as it is.
    static func freePages(of file: FileHandle, size: Int64) throws -> FreePages {
        func read(_ offset: Int64, _ count: Int) throws -> [UInt8] {
            try file.seek(toOffset: UInt64(offset))
            return try [UInt8](file.read(upToCount: count) ?? Data())
        }
        func number(_ bytes: [UInt8], _ at: Int) -> Int64 { bytes[at..<at + 4].reduce(0) { $0 << 8 | Int64($1) } }
        let header = try read(0, 100)
        guard header.count == 100 else { return FreePages() }
        let raw = Int(header[16]) << 8 | Int(header[17])
        let pageSize = raw == 1 ? 65_536 : raw
        guard pageSize >= 512, size % Int64(pageSize) == 0 else { return FreePages() }
        let last = size / Int64(pageSize), total = number(header, 36)
        var found = FreePages(pageSize: pageSize)
        var trunk = number(header, 32), lists = 0
        while trunk != 0 {
            guard trunk > 1, trunk <= last, Int64(lists) < total else { return FreePages() }
            let page = try read((trunk - 1) * Int64(pageSize), pageSize)
            guard page.count == pageSize else { return FreePages() }
            let count = Int(number(page, 4))
            guard count <= pageSize / 4 - 2 else { return FreePages() }
            for index in 0..<count {
                let leaf = number(page, 8 + index * 4)
                guard leaf > 1, leaf <= last, found.pages.insert(leaf).inserted else { return FreePages() }
            }
            lists += 1
            trunk = number(page, 0)
        }
        return Int64(found.pages.count + lists) == total ? found : FreePages()
    }
}

/// Rests between the pieces of a backup while Aura is in the background. iOS stops an app there that keeps a
/// processor busy for 48 of 60 seconds, and a large record takes longer than that to pack: one of 1.7 GB was cut
/// off twelve times in a week (24 Dec 2026).
public final class BackupPace {
    /// Rest this many times as long as the piece took: a third of the time at work leaves room for a strap sync.
    static let rest = 2.0
    private let inBackground: () -> Bool
    private let clock: () -> TimeInterval
    private let sleep: (TimeInterval) -> Void
    private var last: TimeInterval?

    public init(inBackground: @escaping () -> Bool,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.inBackground = inBackground
        self.clock = clock
        self.sleep = sleep
    }

    /// Between two pieces. A long gap (the app was suspended) is not work, so one rest stays short.
    public func step() {
        if let last, inBackground() { sleep(min(clock() - last, 0.5) * Self.rest) }
        last = clock()
    }
}
