import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

// MARK: - Lab Book adapter

// The Act 8 lab family, backed by what the Lab Book actually holds.
//
// The canonical screens (`labs`, `picker`, `review`, `marker`) were reading a `UserDefaults`
// display mirror written by Save. That mirror is a convenience, not a record: it holds one value
// per marker NAME, keeps no history, no source and no date beyond a caption string, and it is
// written from the same screen that renders it. This adapter replaces it for Release with reads of
// the real `labMarker` table, so the screens show what was stored rather than what was last typed.
//
// **What this type will not do.** Everything here is a recorded fact or absent. Where the Lab Book
// has nothing, the value stays `nil` and the screen renders its absent state — no zero, no demo
// band, no clinic, no invented date, no neighbouring marker standing in, no trend drawn from a
// single point, and no interpretation of what a number means. That is `00-RULES.md` §0a applied to
// the one screen in the app whose subject is somebody's blood work.
//
// **Reference ranges.** NOOP ships none, and this is settled in two places already:
// `LabMarkerRow.referenceText` is documented as "User-entered reference range, shown back verbatim.
// NOOP ships none", and `MarkerDefinition.referenceTextHint` says it is "NOT a shipped reference
// range" while `higherIsBetter` is "ALWAYS nil (NOOP makes no value judgement)". So a band exists
// only when the user recorded one, and a marker without one is shown without a band rather than
// against the design's demo range. The 130–170 in the handoff is a fixture, and using it in Release
// would be inventing a clinical reference for somebody's haemoglobin.
//
// The demo fixtures are untouched: under `#if DEBUG` **and** `--demo-seed` the screens keep reading
// `NoopLabMarker`, so the canonical 402×874 appearance still matches the prototype exactly.

/// One reading, exactly as the Lab Book stored it.
struct NoopLabReading: Equatable, Identifiable {
    let id: String
    let value: Double
    /// The stored `yyyy-MM-dd` day key — the day the reading is dated to, not the day it was typed.
    let day: String
    let takenAt: Int
    let unit: String
    let source: String
    /// Present only when the user recorded a range on this reading.
    let referenceText: String?
    /// The sign of a limit the report printed ("<" in "<0.6"): `value` is then a bound, not a measurement.
    let limit: String?
    var isBound: Bool { limit != nil }

    /// The result as stored, at the precision it was printed (5.7, 0.0884), with a limit's sign ("<0.6").
    var displayValue: String {
        (limit ?? "") + value.formatted(.number.precision(.fractionLength(0...4)))
    }

    init(row: LabMarkerRow, value: Double) {
        self.id = row.id
        self.value = value
        self.day = row.day
        self.takenAt = row.takenAt
        self.unit = row.unit
        self.source = row.source
        self.limit = row.valueText?.first.flatMap { "<>≤≥".contains($0) ? String($0) : nil }
        self.referenceText = row.referenceText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? row.referenceText
            : nil
    }

    /// Keep collection dates attached to values instead of spacing lab draws by array index.
    var chartDate: Date? { HistoryDateWindow.date(dayKey: day) }

    /// "14 August" in the app's language — from the stored day key, never from `Date()`. A reading with an unparseable
    /// day keeps its raw key rather than being given today's date.
    var dayLabel: String {
        guard let date = Self.dayParser.date(from: day) else { return day }
        return Self.dayLabeller.string(from: date)
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dayLabeller: DateFormatter = {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return f
    }()
}

/// One result printed as a word, as stored.
struct NoopLabWordReading: Identifiable, Equatable {
    let id: String
    let key: String
    let name: String
    let word: String
    let day: String
    let takenAt: Int
    let referenceText: String?

    /// True unless the lab printed an expected word and this one differs ("Positive" where "Negative"
    /// is expected).
    var isExpected: Bool {
        guard let expected = referenceText else { return true }
        let fold = { (t: String) in t.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces) }
        return fold(expected) == fold(word)
    }
}

/// A marker as the Lab Book holds it: its identity, and whatever readings exist for it.
struct NoopLabMarkerState: Equatable, Identifiable {
    /// The store's `markerKey`, which is the identity that survives a rename of the display label.
    let key: String
    let displayName: String
    /// The unit to show on an empty row. Taken from the catalogue, so it describes the marker
    /// rather than asserting a reading.
    let canonicalUnit: String
    let decimals: Int
    /// Ascending by `takenAt`, exactly as the store returns them.
    let history: [NoopLabReading]

    var id: String { key }
    var latest: NoopLabReading? { history.last }
    var isRecorded: Bool { latest != nil }

    /// The unit to display: the reading's own, falling back to the catalogue's for an empty row.
    var unit: String { latest?.unit ?? canonicalUnit }

    /// A range only exists when the user recorded one on the latest reading.
    var referenceText: String? { latest?.referenceText }

    var valueText: String {
        guard let latest else { return "—" }
        return latest.displayValue
    }

}

/// Loads the Act 8 lab family from the real Lab Book.
///
/// One read per marker key, in the fixed catalogue order the design uses, so the list is stable
/// whether or not anything has been recorded — a marker with no readings is still a row, showing
/// its absent state. That is `00-RULES.md` §12: the card renders and says what is missing rather
/// than disappearing.
@MainActor
@Observable
final class NoopLabBook {
    /// The nine markers `labs` keeps, in the order a printed panel runs them
    /// (`48-designer-answers-9-september.md` §2). Keys match what Save writes.
    static let markerKeys: [(key: String, name: String, unit: String, decimals: Int)] = [
        ("haemoglobin", String(localized: "Haemoglobin"), "g/L", 0),
        ("ferritin", String(localized: "Ferritin"), "µg/L", 0),
        ("vitamin_d", "Vitamin D", "nmol/L", 0),
        ("custom_apob", "ApoB", "g/L", 2),
        ("hba1c", "HbA1c", "mmol/mol", 0),
        ("crp", "hs-CRP", "mg/L", 1),
        ("tsh", "TSH", "mIU/L", 1),
        ("alt", "ALT", "U/L", 0),
        ("custom_creatine_kinase", "Creatine kinase", "U/L", 0),
    ]

    private(set) var markers: [NoopLabMarkerState] = []
    /// Results printed as words (urine "Negative"), oldest first. They have no chart, so they are kept apart.
    private(set) var wordResults: [NoopLabWordReading] = []
    /// Distinguishes "nothing recorded" from "not read yet", so the screen can hold its shape
    /// during the load instead of flashing an empty state it will immediately contradict.
    private(set) var hasLoaded = false
    /// Set when the store could not be opened or a read threw. The screen says so rather than
    /// rendering an empty Lab Book, which would be a different and untrue statement.
    private(set) var unavailable = false

    var recordedCount: Int { markers.filter(\.isRecorded).count }

    /// The most recently dated reading across all markers. Absent when nothing is recorded — the
    /// header then says nothing rather than naming a date.
    var latestReading: NoopLabReading? {
        markers.compactMap(\.latest).max { $0.takenAt < $1.takenAt }
    }
    var latestDayLabel: String? { latestReading?.dayLabel }

    /// "drawn" is a claim about when blood was taken. A manual row is dated to the day it was
    /// typed, which is a truthful source for *entry* and not for the draw — someone entering a
    /// result off a March report today would otherwise read "drawn 10 September". The header says
    /// which it is rather than assuming the two are the same.
    var latestDateLabel: String? {
        guard let latest = latestReading else { return nil }
        return String(localized: "latest \(latest.dayLabel)")
    }

    /// The sources actually present, so the header can name where readings came from without
    /// asserting a clinic the app was never told about.
    var sources: [String] {
        Array(Set(markers.flatMap(\.history).map(\.source))).sorted()
    }

    /// The nine fixed rows first, then every other marker the Lab Book holds — any marker a report
    /// printed — in the catalogue's order, custom markers last by name.
    func load(store: WhoopStore?, deviceId: String) async {
        Self.purgeLegacyDisplayMirror()
        guard let store else {
            markers = Self.emptyStates()
            unavailable = true
            hasLoaded = true
            return
        }
        var byKey: [String: [LabMarkerRow]] = [:]
        do {
            for category in [LabMarkerCategory.bloodPanel, .other] {
                // Every device's results: the person's lab book, whichever band is active now.
                for row in WhoopStore.eachReadingOnce(try await store.labMarkerRows(category: category.rawValue), usable: BloodAgePanel.usable) {
                    byKey[Self.canonicalKey(row.markerKey), default: []].append(row)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            // A partial read is indistinguishable from missing health data. Keep the last complete
            // snapshot if one exists; on first load, expose only the fixed empty rows.
            if markers.isEmpty { markers = Self.emptyStates() }
            unavailable = true
            hasLoaded = true
            return
        }
        let fixed = Self.markerKeys.map(\.key)
        let catalogOrder = Dictionary(MarkerCatalog.builtIn.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        let others = byKey.keys.filter { !fixed.contains($0) }.sorted { a, b in
            switch (catalogOrder[a], catalogOrder[b]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return Self.name(for: a) < Self.name(for: b)
            }
        }
        wordResults = byKey.flatMap { key, rows in
            rows.compactMap { row -> NoopLabWordReading? in
                guard row.value == nil, let word = row.valueText, !word.isEmpty else { return nil }
                return NoopLabWordReading(id: row.id, key: key, name: Self.name(for: key), word: word,
                                          day: row.day, takenAt: row.takenAt, referenceText: row.referenceText)
            }
        }.sorted { $0.takenAt < $1.takenAt }
        markers = (fixed + others).map { key in
            // A qualitative row (`value == nil`) is not plottable, so it is skipped, never coerced to zero.
            let readings = (byKey[key] ?? [])
                .sorted { $0.takenAt < $1.takenAt }
                .compactMap { row in row.value.map { NoopLabReading(row: row, value: $0) } }
            let fixedEntry = Self.markerKeys.first { $0.key == key }
            let definition = MarkerCatalog.definition(for: key)
            return NoopLabMarkerState(
                key: key,
                displayName: fixedEntry?.name ?? Self.name(for: key),
                canonicalUnit: definition?.canonicalUnit ?? fixedEntry?.unit ?? readings.last?.unit ?? "",
                decimals: definition?.decimals ?? fixedEntry?.decimals ?? 2,
                history: readings
            )
        }
        unavailable = false
        hasLoaded = true
    }

    /// A marker kept as custom before the catalogue knew it ("custom_magnesium") joins the catalogue's
    /// marker, so its history stays one line.
    static func canonicalKey(_ key: String) -> String {
        guard key.hasPrefix("custom_") else { return key }
        let bare = String(key.dropFirst("custom_".count))
        return MarkerCatalog.definition(for: bare) != nil ? bare : key
    }

    /// Printed names of custom markers, kept when a report is saved, so "LPLTs" stays "LPLTs".
    static let customNamesKey = "labs.customMarkerNames"

    static func rememberName(_ name: String, for key: String) {
        guard key.hasPrefix("custom_") else { return }
        var names = UserDefaults.standard.dictionary(forKey: customNamesKey) as? [String: String] ?? [:]
        names[key] = name
        UserDefaults.standard.set(names, forKey: customNamesKey)
    }

    static func name(for key: String) -> String {
        if let definition = MarkerCatalog.definition(for: key) { return definition.displayName }
        if let saved = (UserDefaults.standard.dictionary(forKey: customNamesKey) as? [String: String])?[key] {
            return saved
        }
        let words = key.replacingOccurrences(of: "custom_", with: "").replacingOccurrences(of: "_", with: " ")
        return words.noopCapitalizedFirst
    }

    private static func emptyStates() -> [NoopLabMarkerState] {
        markerKeys.map {
            NoopLabMarkerState(
                key: $0.key,
                displayName: $0.name,
                canonicalUnit: MarkerCatalog.definition(for: $0.key)?.canonicalUnit ?? $0.unit,
                decimals: MarkerCatalog.definition(for: $0.key)?.decimals ?? $0.decimals,
                history: []
            )
        }
    }

    /// Older UI code duplicated lab values and dates into UserDefaults after the canonical database
    /// write. Nothing reads that mirror now; remove it so health values have one source of truth.
    /// Removes only what is there: a removal posts a defaults change even for a missing key, and every view
    /// holding @AppStorage redraws on it (38 times per launch, 7 Dec 2026).
    private static func purgeLegacyDisplayMirror() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "noop.html.last-lab-draw") != nil { defaults.removeObject(forKey: "noop.html.last-lab-draw") }
        for marker in markerKeys {
            if defaults.object(forKey: "noop.html.marker.\(marker.name).value") != nil { defaults.removeObject(forKey: "noop.html.marker.\(marker.name).value") }
            if defaults.object(forKey: "noop.html.marker.\(marker.name).date") != nil { defaults.removeObject(forKey: "noop.html.marker.\(marker.name).date") }
        }
    }
}
