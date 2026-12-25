import Foundation
import WhoopProtocol

/// How long the strap has been on the wrist since it was last taken off, read from the strap's own
/// WRIST_OFF / WRIST_ON events. An OFF the strap never closed with an ON ends at the first sustained
/// heart rate after it (`WristWearRecovery.firstSustainedHR`), the rule the sleep backstop uses.
public enum WearStreak {

    /// Off-wrist spans shorter than this do not end the streak: a loose strap, a quick adjust, a shower, a
    /// change of clothes. One hour is six times the off-wrist reminder's wait (`WearNotifier`, 10 minutes) and
    /// twelve times the five minutes of steady heart rate that mark the strap as back on.
    public static let minOffSeconds = 3_600

    public enum Reading: Equatable, Sendable {
        /// On the wrist since this timestamp.
        case wornSince(Int)
        /// Off the wrist now.
        case offNow
        /// No take-off in the events read; worn at least since this timestamp (the read's start).
        case noTakeOffSince(Int)
    }

    /// - Parameters:
    ///   - events: strap events as `(ts, kind)`; only WRIST_OFF / WRIST_ON are read.
    ///   - hr: heart rate after the last open WRIST_OFF, to find when the strap went back on.
    ///   - readFrom: start of the event read, reported when no take-off is found.
    public static func reading(events: [(ts: Int, kind: String)], hr: [HRSample], readFrom: Int,
                               now: Int, minOffSeconds: Int = WearStreak.minOffSeconds) -> Reading {
        let wear = events.filter { $0.kind.hasPrefix("WRIST_OFF") || $0.kind.hasPrefix("WRIST_ON") }
            .sorted { $0.ts < $1.ts }
        var spans: [(start: Int, end: Int)] = []
        var offStart: Int?
        var lastOff: Int?
        for e in wear where e.ts <= now {
            if e.kind.hasPrefix("WRIST_OFF") {
                if offStart == nil { offStart = e.ts }
                lastOff = e.ts
            } else if let s = offStart {
                if e.ts > s { spans.append((s, e.ts)) }
                offStart = nil
            }
        }
        // A take-off still open that began less than the gap ago cannot end the streak, whenever it ends. Without
        // this, a strap back on before its heart rate has synced read as "off now" for the whole wait.
        if let s = offStart, now - s >= minOffSeconds {
            guard let back = WristWearRecovery.firstSustainedHR(hr, after: lastOff ?? s, before: now + 1) else {
                return .offNow
            }
            spans.append((s, back))
        }
        guard let last = spans.last(where: { $0.end - $0.start >= minOffSeconds }) else {
            return .noTakeOffSince(readFrom)
        }
        return .wornSince(last.end)
    }

    /// "1d 5h", "23h 2m", "42m": the two largest units, never under a minute.
    public static func label(seconds: Int) -> String {
        let minutes = max(1, seconds / 60)
        let days = minutes / 1_440, hours = (minutes % 1_440) / 60, mins = minutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }
}
