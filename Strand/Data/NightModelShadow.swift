import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore


/// When the phone was in use, for the night model: from each unlock to the next lock. iOS tells a running app
/// both moments (`PhoneActivity`), and Aura usually is running overnight, kept awake by the strap's Bluetooth.
/// Kept for 120 days as one line per event; nothing leaves the phone unless the wearer exports it.
enum PhoneUse {
    /// The folder the 12.1.4 night comparison also used; kept so the phone use already recorded stays found.
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NightModel", isDirectory: true)
    }
    static var file: URL { directory.appendingPathComponent("phone-use.jsonl") }
    /// An unlock with no lock after it counts this long at most (the app was suspended before the lock).
    static let openCapSeconds = 10 * 60

    static func append(_ event: String, at date: Date = Date()) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let line = "{\"t\":\(Int(date.timeIntervalSince1970)),\"e\":\"\(event)\"}\n"
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }

    static func events() -> [(t: Int, unlock: Bool)] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let t = (o["t"] as? NSNumber)?.intValue, let e = o["e"] as? String else { return nil }
            return (t, e == "unlock")
        }
    }

    static func intervals(from: Int, to: Int) -> [(start: Int, end: Int)] {
        let ev = events().sorted { $0.t < $1.t }
        var out: [(start: Int, end: Int)] = []
        var open: Int? = nil
        for e in ev {
            if e.unlock {
                if let o = open { out.append((o, min(e.t, o + openCapSeconds))) }
                open = e.t
            } else if let o = open {
                out.append((o, min(e.t, o + openCapSeconds))); open = nil
            }
        }
        if let o = open { out.append((o, o + openCapSeconds)) }
        return out.filter { $0.end > from && $0.start < to }
    }

    /// Each lock in `[from, to]` with the first unlock after it (nil: none yet), for a heart-rate-only night's
    /// start (`SleepStager.phoneBedOnset`). An unlock with no lock recorded still ends the locked stretch.
    static func locks(_ events: [(t: Int, unlock: Bool)], from: Int, to: Int) -> [(lock: Int, nextUnlock: Int?)] {
        let ev = events.sorted { $0.t < $1.t }
        var out: [(lock: Int, nextUnlock: Int?)] = []
        var next: Int? = nil
        for e in ev.reversed() {
            if e.unlock { next = e.t } else if e.t >= from && e.t <= to { out.append((e.t, next)) }
        }
        return out.reversed()
    }

    /// Every unlock that ended with a lock, at its full length, for `NightTimesMix.phoneWake`. All of them, not
    /// only those over `openCapSeconds`: with that cut an unlock of 600 s added no wake and one of 601 s added
    /// ten minutes (audit 2026-12-19).
    static func lockedUse(from: Int, to: Int) -> [(start: Int, end: Int)] {
        lockedUse(events(), from: from, to: to)
    }

    static func lockedUse(_ events: [(t: Int, unlock: Bool)], from: Int, to: Int) -> [(start: Int, end: Int)] {
        var out: [(start: Int, end: Int)] = []
        var open: Int? = nil
        for e in events.sorted(by: { $0.t < $1.t }) {
            if e.unlock {
                // iOS repeats an unlock within the same second; any later unlock means the lock was missed.
                if let o = open, e.t - o <= 1 { continue }
                open = e.t
            } else if let o = open {
                if e.t > o { out.append((o, e.t)) }
                open = nil
            }
        }
        return out.filter { $0.end > from && $0.start < to }
    }

    /// Drops events older than 120 days, once a day at most.
    static func prune(now: Date = Date()) {
        let cutoff = Int(now.timeIntervalSince1970) - 120 * 86_400
        let ev = events()
        guard ev.contains(where: { $0.t < cutoff }) else { return }
        let kept = ev.filter { $0.t >= cutoff }.map { "{\"t\":\($0.t),\"e\":\"\($0.unlock ? "unlock" : "lock")\"}\n" }.joined()
        try? Data(kept.utf8).write(to: file, options: .atomic)
    }
}

/// Time the wearer marked as not sleep ("This wasn't sleep", 4 Nov 2026): lying on the couch, resting awake
/// in bed. A mark is a label, never a deletion: the stored night stays in the database untouched, the engine
/// leaves the marked window out of the day's sleep (as it does a deleted night), the pages stop showing it,
/// and lifting the mark brings it straight back. The marks also travel in the sleep report, as labels for the
/// new sleep reading.
enum NotSleepMarks {
    struct Mark: Codable, Equatable {
        var start: Int
        var end: Int
        var markedAt: Int
        /// Where it was marked: "timeline", "sleep".
        var source: String
        var build: String
    }

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("NightLabels", isDirectory: true)
    }

    static var url: URL { directory.appendingPathComponent("not-sleep.json") }

    static func all() -> [Mark] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Mark].self, from: $0) } ?? []
    }

    static var windows: [(start: Int, end: Int)] { all().map { (start: $0.start, end: $0.end) } }

    static func add(start: Int, end: Int, source: String, now: Date = Date()) {
        guard end > start else { return }
        var marks = all().filter { !($0.start == start && $0.end == end) }
        marks.append(Mark(start: start, end: end, markedAt: Int(now.timeIntervalSince1970), source: source,
                          build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
        save(marks)
    }

    static func remove(start: Int, end: Int) {
        save(all().filter { !($0.start == start && $0.end == end) })
    }

    /// Whether a night is marked: a mark covering most of it, the same rule a deleted night follows.
    static func covers(start: Int, end: Int, marks: [(start: Int, end: Int)] = windows) -> Bool {
        DismissedSleepSpans.isSuppressed(sessionStart: start, sessionEnd: end, windows: marks)
    }

    private static func save(_ marks: [Mark]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(marks) { try? data.write(to: url, options: .atomic) }
    }
}

/// The morning check-in's answers (roadmap step 6, 4 Nov 2026): how the wearer felt about a night, in their
/// own words, beside what the strap read. Labels for the sleep reading; they travel in the sleep report.
enum MorningCheckIns {
    struct Answer: Codable, Equatable {
        /// The local day the night ended on, `yyyy-MM-dd`.
        var day: String
        /// "rough", "okay" or "rested".
        var feel: String
        var answeredAt: Int
        /// What the app read for that night when asked, in minutes asleep.
        var asleepMin: Int?
        var build: String
    }

    static var url: URL { NotSleepMarks.directory.appendingPathComponent("morning-checkin.json") }

    /// Read once, then kept: Today asks on every redraw in the morning.
    nonisolated(unsafe) private static var cache: [Answer]?

    static func all() -> [Answer] {
        if let cache { return cache }
        let read = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Answer].self, from: $0) } ?? []
        cache = read
        return read
    }

    static func answer(for day: String) -> Answer? { all().first { $0.day == day } }

    /// Drops the kept copy once the file is gone (Delete my account), so a later answer does not write it back.
    static func forget() { cache = nil }

    static func set(_ feel: String, day: String, asleepMin: Int?, now: Date = Date()) {
        var answers = all().filter { $0.day != day }
        answers.append(Answer(day: day, feel: feel, answeredAt: Int(now.timeIntervalSince1970), asleepMin: asleepMin,
                              build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
        try? FileManager.default.createDirectory(at: NotSleepMarks.directory, withIntermediateDirectories: true)
        cache = answers
        if let data = try? JSONEncoder().encode(answers) { try? data.write(to: url, options: .atomic) }
    }
}
