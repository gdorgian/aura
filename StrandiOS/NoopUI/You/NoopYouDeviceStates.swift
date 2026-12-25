#if os(iOS)
import CoreBluetooth
import StrandAnalytics
import WhoopProtocol
import WhoopStore
import SwiftUI

/// Whether this iPhone's Bluetooth can reach a strap at all.
enum NoopYouRadio: Equatable {
    case on, off, denied

    init(authorization: CBManagerAuthorization, stateError: Bool) {
        switch authorization {
        case .denied, .restricted: self = .denied
        default: self = stateError ? .off : .on
        }
    }
}

/// What You and Strap controls say about the strap, from the link's facts. Pure, so the order of the states is tested.
struct NoopYouStrapState: Equatable {
    enum Link: Equatable {
        case radioOff, radioDenied
        /// After a tap on Reconnect.
        case looking
        case disconnected, connecting
        /// Percent of the backlog read, nil while its size is not known.
        case syncing(Int?)
        case heartRateOnly
        case charging
        /// On the pack at 100%.
        case full
        case ready
    }

    var link: Link
    /// What only the wearer can fix. It stands beside the link's own state, also while the strap is away.
    var problem: StrapProblem?
    /// Under 20%, connected and off the pack.
    var low = false

    static func resolve(status: StrapStatus, connected: Bool, syncing: Bool, syncPercent: Int?, charging: Bool,
                        percent: Int?, radio: NoopYouRadio, looking: Bool) -> NoopYouStrapState {
        // With no radio nothing else can be told, and nothing else can be fixed first.
        switch radio {
        case .denied: return .init(link: .radioDenied)
        case .off: return .init(link: .radioOff)
        case .on: break
        }
        var problem: StrapProblem?
        if case .needsYou(let needs) = status { problem = needs }
        guard connected else {
            return .init(link: looking ? .looking : .disconnected, problem: looking ? nil : problem)
        }
        let low = !charging && percent.map { $0 < 20 } == true
        let link: Link
        if status == .connecting { link = .connecting }
        else if status == .liveHeartRateOnly || problem == .historyHeld { link = .heartRateOnly }
        else if syncing { link = .syncing(syncPercent) }
        else if charging { link = percent.map { $0 >= 100 } == true ? .full : .charging }
        else { link = .ready }
        return .init(link: link, problem: problem, low: low)
    }

    /// Reconnect helps only a strap that is away; a tap already looking has nothing to add.
    var reconnects: Bool { link == .disconnected }
    /// The link is up.
    var linked: Bool {
        switch link {
        case .radioOff, .radioDenied, .looking, .disconnected, .connecting: false
        default: true
        }
    }

    var title: String {
        switch link {
        case .radioOff: String(localized: "Bluetooth is off")
        case .radioDenied: String(localized: "Allow Bluetooth for Aura")
        case .looking: String(localized: "Looking for your strap…")
        case .disconnected: String(localized: "Disconnected")
        case .connecting: String(localized: "Connecting…")
        case .syncing(let percent): percent.map { String(localized: "Syncing · \($0)%") } ?? String(localized: "Syncing…")
        case .heartRateOnly: String(localized: "Live heart rate only")
        case .charging: String(localized: "Charging")
        case .full: String(localized: "On the pack, full")
        case .ready: low ? String(localized: "Low battery") : String(localized: "Connected")
        }
    }

    var color: Color {
        switch link {
        case .radioOff, .radioDenied: NoopYouColor.warm
        case .looking, .disconnected, .connecting: NoopYouColor.quiet
        case .syncing: NoopHTMLColor.blueLight
        case .heartRateOnly, .charging, .full: NoopYouColor.good
        case .ready: low ? NoopYouColor.low : NoopYouColor.good
        }
    }
}

/// The last battery reading a strap left, for a strap that is away.
struct NoopYouLastBattery: Equatable {
    let percent: Int
    let at: Date
}

/// What You says about the Fitbit. Pure, as the strap's.
enum NoopYouFitbitState: Equatable {
    /// Over Bluetooth, sending or not.
    case connected
    case looking
    /// Its days come through Google and nothing is linked over Bluetooth.
    case google
    case needsSignIn
    case notConnected

    static func resolve(link: FitbitLiveLink.Link, streaming: Bool, google: GoogleHealthLink.State) -> NoopYouFitbitState {
        // A lapsed sign-in stops new days, so it wins over a link that still works.
        if google == .needsSignIn { return .needsSignIn }
        if streaming || link == .connected { return .connected }
        if link == .looking { return .looking }
        return google == .connected ? .google : .notConnected
    }

    var title: String {
        switch self {
        case .connected: String(localized: "Connected")
        case .looking: String(localized: "Looking…")
        case .google, .needsSignIn: String(localized: "Through Google Health")
        case .notConnected: String(localized: "Not connected")
        }
    }

    /// Green says a live link; Google's own state gets no dot.
    var dot: Color? {
        switch self {
        case .connected: NoopYouColor.dot
        case .looking, .notConnected: NoopYouColor.quiet
        case .google, .needsSignIn: nil
        }
    }

    var color: Color { self == .connected ? NoopYouColor.good : NoopYouColor.quiet }
}

/// The page's own inks, from the designs.
enum NoopYouColor {
    static let good = Color(hex: 0x95E4C4)
    static let dot = Color(hex: 0x4AE598)
    static let low = Color(hex: 0xFF9A90)
    static let quiet = Color(hex: 0xCBCFCE)
    static let warm = Color(hex: 0xFFC779)
}

extension NoopStrapPicture.Model {
    /// The drawing for a paired strap; a 5-series not yet known to be a 5.0 or an MG is drawn as a 5.0.
    init(_ device: PairedDevice) {
        if DeviceFamily.forRegistryModel(device.model) == .whoop4 { self = .whoop4 }
        else { self = StrapVariant.modelName(of: device).hasSuffix(" MG") && device.model != StrapVariant.modelName(of: device) ? .whoopMG : .whoop5 }
    }

    /// Drawn only for a Fitbit whose stored model says it is an Air.
    static func fitbit(named name: String) -> NoopStrapPicture.Model? {
        name.localizedCaseInsensitiveContains("Fitbit Air") ? .air : nil
    }
}

/// "4m ago", "yesterday": short, in the app's language.
enum NoopYouAgo {
    @MainActor private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .numeric
        return formatter
    }()

    @MainActor static func text(_ date: Date, now: Date) -> String {
        formatter.locale = AppClock.activeLocale
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }

    /// "Synced 4m ago", "Synced just now", "Not synced yet".
    @MainActor static func synced(_ date: Date?, now: Date) -> String {
        guard let date else { return String(localized: "Not synced yet") }
        guard now.timeIntervalSince(date) >= 60 else { return String(localized: "Synced just now") }
        return String(localized: "Synced \(text(date, now: now))")
    }

    /// The day a sync that is still running started from: the time today, else the weekday, else the date.
    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return AppClock.hourMinute(date) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        let style = Date.FormatStyle(locale: AppClock.activeLocale)
        return days < 7 ? date.formatted(style.weekday(.wide)) : date.formatted(style.day().month(.abbreviated))
    }
}
#endif
