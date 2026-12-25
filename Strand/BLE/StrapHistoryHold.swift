import Foundation

/// Whether a WHOOP 5.0/MG is holding its stored history back.
///
/// Firmware 50.43.x hands over history only while a WHOOP-signed certificate is on the strap; it lasts
/// about 45 days and only the WHOOP app with a membership renews it. Without one the strap answers every
/// command, streams live heart rate over the standard profile, and returns nothing to
/// SEND_HISTORICAL_DATA. Aura cannot unlock it and does not try; it only says so instead of "Syncing".
///
/// Evidence, strongest first: the strap's console "Lock status updated to …" line, then firmware 50.43 or
/// later. Either one needs the empty-offload streak too (`Whoop5EmptyOffloadTracker.historyEmpty`), so a
/// strap that is handing history over is never called held.
public enum StrapHistoryHold {
    /// First firmware reported to hold history without a certificate (OpenStrap/edge#673).
    static let firstLockingFirmware = [50, 43]

    public static func isHeld(historyEmpty: Bool, firmware: String?, lockStatus: String?) -> Bool {
        guard historyEmpty else { return false }
        switch lockStatus {
        case "UNLOCKED"?: return false
        case "LOCKED"?: return true
        default: return firmwareCanLock(firmware)
        }
    }

    /// What this link has shown about the strap's stored history, for the strap page's History row.
    public enum Reading: Equatable {
        /// Stored history landed on this link, or the strap said UNLOCKED.
        case readable
        /// Held, and the strap's own console said LOCKED.
        case locked
        /// Held, inferred from empty offloads on locking firmware; the strap said nothing.
        case held
        /// Nothing seen yet on this link.
        case unknown
    }

    /// Same evidence as `isHeld`; history rows that landed beat every other sign. A chunk that ended without any
    /// (`chunkEnded`: console output, or the strap's "nothing left") proves nothing on firmware that can lock, and
    /// is enough on firmware that cannot.
    public static func reading(rowsLanded: Bool, chunkEnded: Bool, historyEmpty: Bool, firmware: String?,
                               lockStatus: String?) -> Reading {
        if rowsLanded || lockStatus == "UNLOCKED" { return .readable }
        if isHeld(historyEmpty: historyEmpty, firmware: firmware, lockStatus: lockStatus) {
            return lockStatus == "LOCKED" ? .locked : .held
        }
        return chunkEnded && !firmwareCanLock(firmware) ? .readable : .unknown
    }

    /// The strap hands history over with its certificate run out, on firmware that would hold it back: its lock is
    /// off. A strap whose certificate still runs is readable because of it, so it is never called unlocked.
    public static func isUnlocked(reading: Reading, certificateSecondsLeft: Int?, firmware: String?) -> Bool {
        guard let certificateSecondsLeft else { return false }
        return reading == .readable && certificateSecondsLeft <= 0 && firmwareCanLock(firmware)
    }

    /// "50.43.2.0" and later. Nil or unreadable is false.
    public static func firmwareCanLock(_ firmware: String?) -> Bool {
        guard let firmware else { return false }
        let parts = firmware.split(separator: ".").map { Int($0) }
        guard parts.count >= 2, let major = parts[0], let minor = parts[1] else { return false }
        return (major, minor) >= (firstLockingFirmware[0], firstLockingFirmware[1])
    }
}
