import Foundation

/// Whether a WHOOP 4.0 keeps sending heart rate while Aura is off screen. A 4.0 sends it only while the realtime
/// toggle is on, and Aura turned that off with the screen, so the Lock Screen banner went grey about a minute after
/// locking and a recorded session lost its heart rate. A 5.0 or MG goes on by itself and is left alone.
///
/// Only the light toggle is held, never the R10/R11 burst that a page on screen asks for.
enum BannerHeartRate {
    /// Who shows the number: the all-day banner, or a session being recorded.
    enum Want { case none, allDay, session }

    /// At or under this the all-day banner lets go when Power saving has no level of its own.
    static let lowBatteryPct = 20

    /// A session keeps its heart rate whatever the hour or the charge: it was started on purpose and it ends. The
    /// all-day banner rests at night, under Power saving's hourly sync and on a low strap.
    static func streams(_ want: Want, isWhoop4: Bool, night: Bool, saving: Bool) -> Bool {
        guard isWhoop4 else { return false }
        switch want {
        case .none: return false
        case .allDay: return !night && !saving
        case .session: return true
        }
    }
}
