import Foundation
import WhoopStore

/// What adding a backup would change, shown in the restore question before anything runs (17 Dec 2026): the
/// backup's settings that differ from this phone's, which side each one keeps under `BackupMergeSettings`, and
/// the days, nights and workouts on each side. Built by `DataBackup.preview(of:)`; it writes nothing.
struct BackupRestorePreview: Equatable {
    struct Counts: Equatable {
        var days = 0, nights = 0, workouts = 0
    }

    struct Change: Equatable {
        /// "Weight: 78 kg (here 75 kg)".
        let line: String
        /// This phone's value stays: it was changed here, and Add keeps changes made here.
        let keptHere: Bool
    }

    var backup: Counts?
    var phone: Counts?
    /// Nil when the backup carries no settings.
    var changes: [Change]?

    /// The text under the restore question. `asking` is the add-or-replace question, where this describes Add.
    func text(asking: Bool) -> String {
        var parts: [String] = []
        if asking { parts.append(String(localized: "If you add:")) }
        if let backup {
            parts.append(String(localized: "In the backup: days \(backup.days.formatted()), nights \(backup.nights.formatted()), workouts \(backup.workouts.formatted())."))
        }
        if let phone {
            parts.append(String(localized: "On this phone: days \(phone.days.formatted()), nights \(phone.nights.formatted()), workouts \(phone.workouts.formatted())."))
        }
        if let changes {
            if changes.isEmpty {
                parts.append(String(localized: "Your settings here already match."))
            } else {
                parts.append(String(localized: "Settings in this backup:"))
                parts += changes.map { $0.keptHere ? String(localized: "\($0.line) · kept from this phone") : $0.line }
            }
        }
        return parts.joined(separator: "\n")
    }

    // MARK: Settings

    /// One line per setting the wearer would recognise; the keys after the first travel with it.
    private static let groups: [(label: String, keys: [String])] = [
        (String(localized: "Age"), ["profile.age"]),
        (String(localized: "Sex"), ["profile.sex"]),
        (String(localized: "Weight"), ["profile.weightKg"]),
        (String(localized: "Height"), ["profile.heightCm"]),
        (String(localized: "Waist"), ["profile.waistCm"]),
        (String(localized: "Max heart rate"), ["profile.hrMax", "profile.hrMaxSource", "profile.hrMaxMeasuredDay",
                                               "profile.hrMaxDeclined"]),
        (String(localized: "Heart rate zones"), ["profile.zoneMode", "profile.zonePercentEdges", "profile.zoneBpmEdges",
                                                 "profile.hrZoneThresholds"]),
        (String(localized: "Body units"), ["units.system"]),
        (String(localized: "Distance units"), ["units.distance"]),
        (String(localized: "Temperature"), ["units.temperature"]),
        (String(localized: "Effort scale"), ["effort.scale"]),
        (String(localized: "Day starts"), ["dayCycle.mode"]),
        (String(localized: "Fourth tab"), ["tabs.fourth"]),
        (String(localized: "Cards on Today"), ["today.hostedCards"]),
    ]

    /// The backup's settings that differ from this phone's. On an empty record Add is a plain restore, so the
    /// backup's value is taken everywhere; otherwise only where this phone still has its default.
    static func changes(backup: [String: Any], defaults: UserDefaults, phoneHoldsData: Bool) -> [Change] {
        let here = BackupSettings.snapshot(from: defaults)
        return groups.compactMap { group in
            let differing = group.keys.filter { key in
                guard let theirs = backup[key] as? AnyHashable else { return false }
                return theirs != here[key] as? AnyHashable
            }
            guard !differing.isEmpty else { return nil }
            let main = group.keys[0]
            let ours = here[main].map { show(main, $0) } ?? String(localized: "not set")
            let line: String
            if let theirs = backup[main].map({ show(main, $0) }), theirs != ours {
                line = String(localized: "\(group.label): \(theirs) (here \(ours))")
            } else {
                line = String(localized: "\(group.label): set differently")
            }
            let kept = phoneHoldsData && !differing.allSatisfy { BackupMergeSettings.backupWins($0, in: defaults) }
            return Change(line: line, keptHere: kept)
        }
    }

    /// A setting's value in plain words.
    private static func show(_ key: String, _ value: Any) -> String {
        switch value {
        case let n as Int:
            if key == "profile.hrMax" { return n == 0 ? String(localized: "auto") : String(localized: "\(n) bpm") }
            return "\(n)"
        case let d as Double:
            let number = d.formatted(.number.precision(.fractionLength(0...1)))
            return key == "profile.weightKg" ? String(localized: "\(number) kg") : String(localized: "\(number) cm")
        case let s as String:
            if key == "today.hostedCards" {
                let cards = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [Any]
                return String(localized: "\(cards?.count ?? 0) cards")
            }
            return words[s] ?? s
        default:
            return "\(value)"
        }
    }

    private static let words: [String: String] = [
        "": String(localized: "default"),
        "male": String(localized: "male"), "female": String(localized: "female"),
        "metric": String(localized: "metric"), "imperial": String(localized: "imperial"),
        "celsius": String(localized: "°C"), "fahrenheit": String(localized: "°F"),
        "hundred": String(localized: "0–100"), "whoop": String(localized: "0–21"),
        "sleep_onset": String(localized: "at sleep"), "midnight": String(localized: "at midnight"),
        "nutrition": String(localized: "Nutrition"), "water": String(localized: "Water"), "sleep": String(localized: "Sleep"),
        "auto": String(localized: "auto"),
    ]
}
