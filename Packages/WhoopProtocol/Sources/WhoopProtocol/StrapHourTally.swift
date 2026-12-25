import Foundation

/// What the strap was made to do in about an hour, as one strap-log line, so a battery question can be answered
/// from a shared log. It only counts what passes anyway and asks the strap nothing.
public struct StrapHourTally: Equatable, Sendable {
    static let windowSeconds: TimeInterval = 3600
    /// Realtime frames come once a second; a longer gap is a pause, not streaming.
    static let maxFrameGap: TimeInterval = 10

    private var startedAt: Date
    private var linkedSince: Date?
    private var linkedSeconds: TimeInterval = 0
    private var realtimeSeconds: TimeInterval = 0
    private var lastFrameAt: Date?
    private var syncs = 0
    private var alarmWrites = 0
    private var currentMilliamps: Double?
    private var averageMilliamps: Double?

    public init(now: Date) { startedAt = now }

    public mutating func linkStarted(at now: Date) { if linkedSince == nil { linkedSince = now } }

    public mutating func linkEnded(at now: Date) {
        if let since = linkedSince { linkedSeconds += max(0, now.timeIntervalSince(since)) }
        linkedSince = nil
        lastFrameAt = nil
    }

    public mutating func syncStarted() { syncs += 1 }
    public mutating func alarmWritten() { alarmWrites += 1 }
    public mutating func gauge(milliamps now: Double, average: Double) {
        currentMilliamps = now
        averageMilliamps = average
    }

    public mutating func realtimeFrame(at now: Date) {
        if let last = lastFrameAt {
            let gap = now.timeIntervalSince(last)
            if gap > 0, gap <= Self.maxFrameGap { realtimeSeconds += gap }
        }
        lastFrameAt = now
    }

    /// The line once an hour has passed, then a new window starts. A phone that slept makes the window longer, so
    /// the line says how long it was. A value the strap did not send is left out.
    public mutating func line(at now: Date, percent: Double?, millivolts: Int?) -> String? {
        let length = now.timeIntervalSince(startedAt)
        guard length >= Self.windowSeconds else { return nil }
        let linked = linkedSeconds + (linkedSince.map { max(0, now.timeIntervalSince($0)) } ?? 0)
        func minutes(_ s: TimeInterval) -> Int { Int((s / 60).rounded()) }
        var parts = ["connected \(minutes(linked)) of \(minutes(length)) min", "history syncs \(syncs)",
                     "realtime HR \(minutes(realtimeSeconds)) min", "alarm writes \(alarmWrites)"]
        if let percent { parts.append("battery \(String(format: "%.1f", percent))%") }
        if let millivolts { parts.append("\(millivolts) mV") }
        if let currentMilliamps, let averageMilliamps {
            parts.append(String(format: "current %.2f mA (average %.2f)", currentMilliamps, averageMilliamps))
        }
        let stillLinked = linkedSince != nil, frame = lastFrameAt
        self = StrapHourTally(now: now)
        if stillLinked { linkedSince = now }
        lastFrameAt = frame
        return "Strap hour: " + parts.joined(separator: ", ")
    }
}
