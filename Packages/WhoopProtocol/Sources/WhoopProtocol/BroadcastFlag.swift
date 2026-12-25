import Foundation

/// The strap's own "Broadcast heart rate" value against what Aura's switch says.
///
/// The value lives in the strap and outlasts Aura: a reinstall, a restored backup or a strap family switch clears
/// the switch and leaves the strap broadcasting. So it is read once a connection, after the first sync, and only
/// the person decides what happens to a value Aura did not ask for: another app or a gym device may use it.
public struct BroadcastFlag: Equatable, Sendable {
    /// What is kept per strap between connections.
    public struct Saved: Codable, Equatable, Sendable {
        /// "Off" was tapped and the strap has not confirmed it yet.
        public var offPending = false
        /// The person chose to leave a value on that Aura's switch does not ask for.
        public var leftOn = false
        public init() {}
    }

    public enum Step: Equatable, Sendable { case read, writeOff }

    public private(set) var saved: Saved
    /// What the strap answered on this link; nil until it did.
    public private(set) var onStrap: Bool?
    private var synced = false
    private var asked = false
    private var triedOff = false

    public init(saved: Saved = Saved()) { self.saved = saved }

    /// The person moved the switch.
    public mutating func switched(on: Bool) {
        saved.offPending = !on
        saved.leftOn = false
    }

    /// The person answered "leave it on".
    public mutating func leaveOn() { saved.leftOn = true }

    /// A sync ended on this link, so a question no longer delays one.
    public mutating func syncEnded() { synced = true }

    /// What to send now; nil when this link owes nothing. One try each a connection.
    /// `canRead` is false for a family whose value no known command reads back.
    public func nextStep(canRead: Bool) -> Step? {
        guard synced else { return nil }
        if saved.offPending, !triedOff { return .writeOff }
        return canRead && !asked ? .read : nil
    }

    public mutating func readStarted() { asked = true }

    /// A write went out. Its read-back is this link's read.
    public mutating func writeStarted(on: Bool) {
        asked = true
        if !on { triedOff = true }
        onStrap = nil
    }

    /// The strap's answer to a read or a read-back; nil when it gave no value. A strap that refuses the question
    /// will not confirm an "off" either, so that is not sent again on every connection.
    public mutating func answered(_ value: Bool?, refused: Bool = false) {
        onStrap = value
        if value == false { saved = Saved() }
        if refused { saved.offPending = false }
    }

    /// "Off" went out to a family that cannot confirm it.
    public mutating func sentUnconfirmed() { saved.offPending = false }

    /// Ask only about a value the strap itself reported.
    public func asks(switchOn: Bool) -> Bool {
        onStrap == true && !switchOn && !saved.offPending && !saved.leftOn
    }
}
