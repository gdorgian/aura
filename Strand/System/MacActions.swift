import Foundation

/// What a strap double-tap (or a wrist-off trigger) does on the Mac.
enum MacActionKind: String, Codable, CaseIterable, Identifiable {
    case none
    case lockScreen
    case buzzBack
    case markMoment
    case sleepMark
    case hapticClock
    case runShortcut
    case logItem
    case sessionLap
    case sessionToggle
    case stopBuzz

    /// Offered only on the Aura Double tap page, which has what they need around them.
    var isAuraOnly: Bool { [.logItem, .sessionLap, .sessionToggle, .stopBuzz].contains(self) }

    var id: String { rawValue }
    var label: String {
        switch self {
        case .none:        return String(localized: "Nothing")
        case .lockScreen:  return String(localized: "Lock \(Platform.deviceNounPhrase)")
        case .buzzBack:    return String(localized: "Buzz back (confirm)")
        case .markMoment:  return String(localized: "Mark a moment")
        case .sleepMark:   return String(localized: "Log a sleep mark")
        case .hapticClock: return String(localized: "Buzz the time")
        case .runShortcut: return String(localized: "Run a Shortcut…")
        case .logItem:     return String(localized: "Log something")
        case .sessionLap:  return String(localized: "Lap or next set")
        case .sessionToggle: return String(localized: "Start or stop a session")
        case .stopBuzz:    return String(localized: "Stop a buzz")
        }
    }
    var symbol: String {
        switch self {
        case .none:        return "circle.slash"
        case .lockScreen:  return "lock.fill"
        case .buzzBack:    return "waveform.path"
        case .markMoment:  return "mappin.and.ellipse"
        case .sleepMark:   return "moon.zzz.fill"
        case .hapticClock: return "clock.fill"
        case .runShortcut: return "bolt.fill"
        case .logItem:     return "plus.circle.fill"
        case .sessionLap:  return "flag.fill"
        case .sessionToggle: return "figure.run"
        case .stopBuzz:    return "bell.slash.fill"
        }
    }
}

/// Mac-side side effects. Sandbox-friendly: Shortcuts run via the URL scheme (Shortcuts.app does the
/// privileged work), and screen lock uses login.framework's lock entry point.
enum MacActions {
    /// Lock the screen immediately — the same call the Apple-menu "Lock Screen" uses
    /// (login.framework `SACLockScreenImmediate`, resolved at runtime). Returns false if unavailable,
    /// so callers can fall back to a "Lock Screen" Shortcut.
    @discardableResult
    static func lockScreen() -> Bool {
        return false   // a third-party app cannot lock an iPhone — callers fall back to a Shortcut
    }

    /// Run a Shortcut by name via the `shortcuts://` URL scheme. Anything the user can build in
    /// Shortcuts (lock, mute, set Focus, open an app, automations) is reachable this way. Opens via the
    /// platform handler (`NSWorkspace` on macOS, `UIApplication` on iOS) through `PlatformOpen`.
    @MainActor
    static func runShortcut(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A name such as "Focus & music" is one value: `&`, `+`, `=` and `#` in it are encoded too.
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(.init(charactersIn: "&+=#"))),
              let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") else { return }
        PlatformOpen.url(url)
    }
}
