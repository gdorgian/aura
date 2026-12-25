import Foundation

/// Whether the strap already holds the alarm Aura wants on it, so the same time is not written again at every
/// reconnect and app open (35 to 134 writes a night on one 5.0).
///
/// A missed alarm is far worse than one more write, so only the strap's own answer counts: "sent", the SET reply
/// and event 56 prove nothing (docs/PROTOCOL_ALARMS.md). What it answered is trusted on that link only, since a
/// strap can restart or meet another app while it is away. On a new link the strap is asked first, and anything
/// but the same second written back (another time, none, no answer) writes the alarm.
///
/// Even a confirmed alarm is asked about again after `trustS`, and when another app may have changed it (`touched`).
/// Within `dueS` of the wake there is no time for a question, so it is written instead.
///
/// The question takes the place of a write, never comes on top of one: a strap whose questions keep ending in a
/// write is written to without being asked, as before.
public struct StrapAlarmHold: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Write the alarm.
        case write
        /// Read the strap's alarm first; write it if the answer differs or does not come.
        case ask
        /// Nothing: the strap holds it, or a question about it is open.
        case leave
    }

    private enum Phase: Equatable, Sendable { case unknown, asking, wrote, held }

    /// How long a question may stay open before the alarm is written.
    public static let answerWaitS = 5.0
    /// How long the strap's own answer counts: the WHOOP app on the same phone shares the link and can write too.
    static let trustS = 600
    /// So close to the wake there is no time to ask and wait: write.
    static let dueS = 60

    private var epoch: Int?
    private var phase: Phase = .unknown
    private var heldAt = 0
    /// Readbacks sent on this link and not answered yet. Only the answer to the last one is proof: an earlier one
    /// says what the strap held before the write that followed it.
    private var open = 0
    /// False once a write went out after the last question without one of its own (a 5/MG's).
    private var askedLast = false
    /// Questions in a row that ended in a write; kept from link to link.
    private var fruitless = 0
    static let fruitlessLimit = 2

    public init() {}

    /// What to do so the strap rings at `wanted`. `lastWritten` is the time last written to THIS strap, nil for
    /// another strap or none. The caller sends, then reports with `wrote()`.
    public mutating func step(wanted: Int, lastWritten: Int?, now: Int) -> Step {
        let same = epoch == wanted
        epoch = wanted
        // A time that is due or gone by has rung, or is about to: never left to an old answer.
        guard wanted > now else { phase = .unknown; return .write }
        if same, lastWritten == wanted {
            if phase == .asking { return .leave }
            if phase == .held {
                if (0..<Self.trustS).contains(now - heldAt) { return .leave }
                phase = .unknown
            }
        }
        // Written on this link and not confirmed when asked: write again rather than hope.
        if phase == .unknown, lastWritten == wanted, fruitless < Self.fruitlessLimit, wanted > now + Self.dueS {
            phase = .asking
            open += 1
            askedLast = true
            return .ask
        }
        return .write
    }

    /// The alarm write went out (`reached`), or was dropped because the link was not up. `asked`: a readback went out
    /// with it (the 4.0's); without one, the next call asks in place of writing.
    public mutating func wrote(reached: Bool, asked: Bool) {
        phase = reached && asked ? .wrote : .unknown
        guard reached else { return }
        askedLast = asked
        if asked { open += 1 }
    }

    /// The strap's answer to a readback: the second it holds, nil for none or an answer that cannot be read.
    /// True when the alarm must be written now.
    public mutating func answered(_ reported: Int?, now: Int) -> Bool {
        let asked = open > 0
        open = max(0, open - 1)
        guard let epoch, open == 0 else { return false }
        if reported == epoch {
            if asked, askedLast { phase = .held; heldAt = now; fruitless = 0 }
            return false
        }
        let write = phase == .asking
        if write { fruitless += 1 }
        phase = .wrote
        return write
    }

    /// `answerWaitS` passed after `.ask` for `wanted`. True when it is still open, so the alarm must be written.
    public mutating func unanswered(_ wanted: Int) -> Bool {
        guard phase == .asking, epoch == wanted else { return false }
        phase = .wrote
        fruitless += 1
        return true
    }

    /// The link ended, and with it what was known. A strap restart ends the link too.
    public mutating func forget() { epoch = nil; phase = .unknown; open = 0; askedLast = false }

    /// The alarm rang or was taken off, or a clock changed: the next call writes without asking, because the strap
    /// may still read the right second back while its clock no longer agrees.
    public mutating func doubt() {
        epoch = nil
        phase = .wrote
    }

    /// The strap says its alarm was set, run or switched off (events 56, 58, 59). True when it had confirmed the
    /// alarm before that, so the caller must step again.
    public mutating func touched() -> Bool {
        guard phase == .held else { return false }
        phase = .unknown
        return true
    }
}
