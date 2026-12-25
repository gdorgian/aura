#if os(iOS)
import Foundation

/// How the live heart-rate banner looks. Kept in the app group, so the widget extension
/// draws the style chosen in Settings at its next update.
public enum LiveActivityStyle: String, CaseIterable, Identifiable {
    /// The orb, the figure and the zone track.
    case pulse
    /// The figure inside a ring of the six zones, with the last few minutes as a line.
    case ring
    /// The figure large, on a banner tinted by the zone.
    case minimal

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pulse: String(localized: "Pulse")
        case .ring: String(localized: "Ring")
        case .minimal: String(localized: "Minimal")
        }
    }

    static let key = "noop.liveActivity.style"

    public static var current: LiveActivityStyle {
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .pulse
    }

    public static func set(_ style: LiveActivityStyle) {
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(style.rawValue, forKey: key)
    }
}
#endif
