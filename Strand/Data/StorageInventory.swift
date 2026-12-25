import CryptoKit
import Foundation

/// Everything Aura keeps on this phone, as iPhone Settings counts it ("Documents & Data"): the whole app
/// container, split into what it is, plus what a safe clean may remove. Modelled on the storage tools in
/// Telegram, WhatsApp and Spotify: a total first, then the parts, and a clean that says what it frees
/// before it runs. A safe clean removes only copies and leftovers: never the record, never the newest
/// backup, never a kept scan, photo or lab page (week plan 12-02, item 4; vex's 13 to 22 GB report).
struct StorageInventory: Equatable, Sendable {
    enum Part: String, CaseIterable, Sendable {
        case record, backups, restoreCopies, labPages, foodPhotos, caches, downloads, working, other
    }

    /// The whole container, every part included.
    var total: Int64
    var parts: [Part: Int64]
    /// Restore copies older than a week, and backups saved twice: what a safe clean deletes, besides
    /// the working files.
    var oldRestoreCopies: [URL]
    var duplicateBackups: [URL]
    var cleanable: Int64

    func bytes(_ part: Part) -> Int64 { parts[part] ?? 0 }

    /// A copy of the record left by a restore (`whoop-replaced-*`) or set aside as unreadable.
    static func isRestoreCopy(_ name: String) -> Bool {
        name.hasPrefix("whoop-replaced-") || name.contains(".unopenable-")
    }

    /// Scan `home` (the app container). `record` is the database's size with its side files; `backups` the
    /// phone's backups, newest first; `working` the inbox and import scratch already measured elsewhere.
    static func scan(home: URL, record: Int64, backups: [(url: URL, bytes: Int64, date: Date)], working: Int64,
                     now: Date = Date()) -> StorageInventory {
        let fm = FileManager.default
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let total = size(of: home)
        var parts: [Part: Int64] = [.record: record, .working: working]
        parts[.backups] = backups.reduce(0) { $0 + $1.bytes }
        parts[.labPages] = size(of: support.appendingPathComponent("LabReports")) + size(of: support.appendingPathComponent("LabPending"))
        parts[.foodPhotos] = size(of: support.appendingPathComponent("FoodPhotos"))
        parts[.caches] = size(of: home.appendingPathComponent("Library/Caches"))
        // The exercise videos and the log reader, downloaded on request (`AuraDownloads`).
        parts[.downloads] = size(of: support.appendingPathComponent("AuraDownloads"))

        var copies: [(url: URL, bytes: Int64, date: Date)] = []
        for root in [support, home.appendingPathComponent("Documents")] {
            guard let walk = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            for case let url as URL in walk where isRestoreCopy(url.lastPathComponent) {
                let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                copies.append((url, Int64(v?.fileSize ?? 0), v?.contentModificationDate ?? now))
            }
        }
        parts[.restoreCopies] = copies.reduce(0) { $0 + $1.bytes }
        let known = parts.values.reduce(0, +)
        parts[.other] = max(0, total - known)

        let old = copies.filter { now.timeIntervalSince($0.date) > 7 * 86_400 }
        let twins = duplicates(backups)
        let twinBytes = backups.filter { twins.contains($0.url) }.reduce(0) { $0 + $1.bytes }
        return StorageInventory(total: total, parts: parts, oldRestoreCopies: old.map(\.url), duplicateBackups: twins,
                                cleanable: working + old.reduce(0) { $0 + $1.bytes } + twinBytes)
    }

    /// Backups with the same content as a newer one: every copy but the newest of each set. Only files of
    /// equal size are read, and the newest backup is never on the list.
    static func duplicates(_ backups: [(url: URL, bytes: Int64, date: Date)]) -> [URL] {
        let newestFirst = backups.sorted { $0.date > $1.date }
        var seen: Set<String> = []
        var out: [URL] = []
        let bySize = Dictionary(grouping: newestFirst, by: \.bytes)
        for b in newestFirst where (bySize[b.bytes]?.count ?? 0) > 1 {
            guard let digest = digest(b.url) else { continue }
            if seen.insert(digest).inserted == false { out.append(b.url) }
        }
        return out
    }

    /// SHA-256 of a file, read in 4 MB pieces so a 600 MB backup never sits in memory.
    static func digest(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Every regular file under `url`, recursively. Missing → 0.
    static func size(of url: URL) -> Int64 {
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in walk {
            let v = try? item.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey])
            guard v?.isRegularFile == true else { continue }
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
        }
        return total
    }
}
