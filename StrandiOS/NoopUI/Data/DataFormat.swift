#if os(iOS)
import StrandAnalytics
import StrandImport
import StrandDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WhoopStore

/// Formatting that only ever restates what it is given.
enum NoopDataFormat {
    static func count(_ value: Int) -> String {
        value.formatted(
            .number
                .grouping(.automatic)
                .locale(Locale(identifier: "en_US_POSIX"))
        )
    }

    static func day(_ key: String) -> String? {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return parser.date(from: key).map(date)
    }

    static func date(_ value: Date) -> String {
        let out = DateFormatter()
        out.calendar = Calendar(identifier: .gregorian)
        out.locale = AppClock.activeLocale
        out.setLocalizedDateFormatFromTemplate("d MMM yyyy")
        return out.string(from: value)
    }

    static func bytes(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    static func age(sinceMs ms: Int, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(Date(timeIntervalSince1970: Double(ms) / 1000))
        let days = Int(seconds / 86_400)
        if days >= 2 { return String(localized: "\(days) days ago") }
        if days == 1 { return "Yesterday" }
        let hours = Int(seconds / 3_600)
        if hours >= 1 { return hours == 1 ? String(localized: "An hour ago") : String(localized: "\(hours) hours ago") }
        return "Just now"
    }

    /// "Seven years, in" from the span the importer reported. No span, no claim about time.
    static func headline(_ summary: ImportSummary) -> String {
        guard let first = summary.earliest, let last = summary.latest, last >= first else {
            return String(localized: "Written, undated")
        }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: first, to: last)
        let words = ["Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten",
                     "Eleven", "Twelve"]
        if let y = parts.year, y >= 1 {
            let lead = y.noopSpelled(words)
            return y == 1 ? String(localized: "\(lead) year, in") : String(localized: "\(lead) years, in")
        }
        if let m = parts.month, m >= 1 {
            let lead = m.noopSpelled(words)
            return m == 1 ? String(localized: "\(lead) month, in") : String(localized: "\(lead) months, in")
        }
        let d = max(1, (parts.day ?? 0) + 1), lead = d.noopSpelled(words)
        return d == 1 ? String(localized: "\(lead) day, in") : String(localized: "\(lead) days, in")
    }

    /// The importers' own category keys, said in words.
    static func category(_ key: String) -> String {
        let known: [String: String] = [
            "days": String(localized: "Days"), "cycles": String(localized: "Cycles"), "sleeps": String(localized: "Sleeps"), "sleepSessions": String(localized: "Sleeps"),
            "workouts": String(localized: "Workouts"), "journal": String(localized: "Journal entries"), "journalEntries": String(localized: "Journal entries"),
            "HeartRate": "Heart rate", "SleepAnalysis": "Sleep analysis", "RestingHeartRate": "Resting heart rate",
            "HeartRateVariabilitySDNN": "HRV", "StepCount": "Steps"
        ]
        if let word = known[key] { return word }
        var spaced = ""
        for (index, char) in key.enumerated() {
            if index > 0, char.isUppercase { spaced += " " }
            spaced.append(index == 0 ? Character(char.uppercased()) : Character(char.lowercased()))
        }
        return spaced
    }
}
#endif
