import Foundation

/// The rescore's scored days, kept across launches.
///
/// `IntelligenceEngine` reuses a day's scan while that day's raw rows and the scoring settings are
/// unchanged, but it held the scans in memory only: after iOS closed the app, the first pass read and
/// scored all 21 days again (57 s of CPU on a 16 Pro Max, 2 Dec 2026). The file holds the same scans
/// under the same keys, so the first pass of a launch scores only the days that got new rows.
///
/// A scan is reused only when three things match: this build (`buildStamp`), the pass's settings
/// signature, and the day's own key. Values are written as a binary property list, which keeps every
/// Double bit for bit, NaN and infinity included.
enum KeptScans {
    struct File<Scan: Codable>: Codable {
        struct Day: Codable {
            let key: String
            let scan: Scan
        }
        var stamp: String
        var config: String
        var days: [String: Day]
    }

    /// Changes with every build that is installed. Two builds can carry one version and one build number
    /// and still score differently, so the binary's own size and date are part of it.
    static let buildStamp: String = {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        let attributes = Bundle.main.executableURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(version)|\(build)|\(size)|\(Int(date))"
    }()

    /// Under `DayResults.root`, so a reset that clears the stored days clears this too.
    static func url(_ name: String, in folder: URL? = nil) -> URL {
        (folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DayResults", isDirectory: true)
            .appendingPathComponent("rescore-v1", isDirectory: true))
            .appendingPathComponent("\(name).plist")
    }

    /// The shortest wait between two writes from inside one pass.
    static let writeInterval: TimeInterval = 5
    /// The wait after a write is at least this many times as long as the write took, so writing costs at most
    /// about a tenth of the pass however large the file grows (a full-history repair).
    static let writeSpacing = 10.0

    /// Whether a pass may write the kept scans now. `lastWriteAt` is the end of the last write, or the loop's start
    /// before the first; `lastWriteTook` is that write's wall time (0 before the first).
    static func dueForWrite(now: Date, lastWriteAt: Date, lastWriteTook: TimeInterval) -> Bool {
        now.timeIntervalSince(lastWriteAt) >= max(writeInterval, writeSpacing * lastWriteTook)
    }

    /// The kept scans, or nil when there are none, they are from another build, or the file does not read.
    static func load<Scan: Codable>(_ name: String, as: Scan.Type, stamp: String = buildStamp,
                                    in folder: URL? = nil) -> File<Scan>? {
        guard let data = try? Data(contentsOf: url(name, in: folder)),
              let file = try? PropertyListDecoder().decode(File<Scan>.self, from: data),
              file.stamp == stamp else { return nil }
        return file
    }

    /// Writes a pass's reuse cache as the kept scans and returns the day keys written. The rescore calls it
    /// as each day finishes, so a pass the app is closed in keeps the days it already scored.
    @discardableResult
    static func keep<Scan: Codable>(_ cache: [String: (key: String, scan: Scan)], config: String, name: String,
                                    stamp: String = buildStamp, in folder: URL? = nil) -> [String: String] {
        save(File(stamp: stamp, config: config, days: cache.mapValues { File<Scan>.Day(key: $0.key, scan: $0.scan) }),
             name: name, in: folder)
        return cache.mapValues(\.key)
    }

    static func save<Scan: Codable>(_ file: File<Scan>, name: String, in folder: URL? = nil) {
        let target = url(name, in: folder)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(file) else { return }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target, options: .atomic)
    }
}
