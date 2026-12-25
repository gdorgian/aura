import Foundation

/// When a strap that streams realtime heart rate for nobody is told "off" again.
///
/// The normal "off" is an unacknowledged write sent as Aura leaves the screen, and it can be lost. A fresh process
/// or a fresh link does not know what the strap is doing at all. Each is one need and gets one "off".
public struct RealtimeOffRule: Equatable, Sendable {
    /// Frames already on their way when "off" went out are not a stream still running.
    static let settleSeconds: TimeInterval = 5

    private var unknown = true
    private var repeated = false
    private var lastOffAt: Date?
    private var lastFrameAt: Date?

    public init() {}

    public mutating func linkEnded() { self = RealtimeOffRule() }

    public mutating func onSent() {
        self = RealtimeOffRule()
        unknown = false
    }

    public mutating func offSent(at now: Date) {
        unknown = false
        lastOffAt = now
    }

    public mutating func frameArrived(at now: Date) { lastFrameAt = now }

    /// True when "off" is due now, and counts it as sent. Ask only while Aura is in the background.
    public mutating func takeOff(wanted: Bool) -> Bool {
        guard !wanted else { return false }
        if unknown {
            unknown = false
            return true
        }
        guard !repeated, let off = lastOffAt, let frame = lastFrameAt,
              frame.timeIntervalSince(off) > Self.settleSeconds else { return false }
        repeated = true
        return true
    }
}
