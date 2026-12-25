import SwiftUI
import StrandImport

// MARK: - Biomarkers: panels, explainers, and the shared metric sheet
//
// A blood marker opens in `NoopMetricSheet`, the template every metric opens in. Its band is the range
// the laboratory printed with the reading (labs differ in units and machines, so Aura keeps no table of
// its own), and its periods run in years, since blood is tested every few months.

/// The groups a report prints its markers in, in a report's order.
enum NoopLabPanel: Int, CaseIterable {
    case bloodCount, whiteCells, sugar, lipids, liver, kidney, minerals, iron, vitamins, thyroid, hormones,
         inflammation, pancreasHeart, clotting, other

    var title: String {
        switch self {
        case .bloodCount: String(localized: "Blood count")
        case .whiteCells: String(localized: "White cells")
        case .sugar: String(localized: "Blood sugar")
        case .lipids: String(localized: "Cholesterol and fats")
        case .liver: String(localized: "Liver")
        case .kidney: String(localized: "Kidneys")
        case .minerals: String(localized: "Salts and minerals")
        case .iron: String(localized: "Iron")
        case .vitamins: String(localized: "Vitamins")
        case .thyroid: String(localized: "Thyroid")
        case .hormones: String(localized: "Hormones")
        case .inflammation: String(localized: "Inflammation and muscle")
        case .pancreasHeart: String(localized: "Pancreas and heart")
        case .clotting: String(localized: "Clotting")
        case .other: String(localized: "Other markers")
        }
    }

    private static let byKey: [String: NoopLabPanel] = table.reduce(into: [:]) { map, entry in
        for key in entry.1 { map[key] = entry.0 }
    }

    /// Each marker's place in a report's order.
    private static let rank: [String: Int] = {
        var ranks: [String: Int] = [:]
        for (key, index) in table.flatMap(\.1).enumerated().map({ ($1, $0) }) { ranks[key] = index }
        return ranks
    }()

    private static let table: [(NoopLabPanel, [String])] = {
        let table: [(NoopLabPanel, [String])] = [
            (.bloodCount, ["rbc", "haemoglobin", "hematocrit", "mcv", "mch", "mchc", "rdw", "rdw_sd", "platelets",
                           "mpv", "pdw", "plateletcrit", "reticulocytes", "esr"]),
            (.whiteCells, ["wbc", "neutrophils_pct", "lymphocytes_pct", "monocytes_pct", "eosinophils_pct",
                           "basophils_pct", "neutrophils_abs", "lymphocytes_abs", "monocytes_abs",
                           "eosinophils_abs", "basophils_abs"]),
            (.sugar, ["fasting_glucose", "hba1c", "insulin"]),
            (.lipids, ["total_cholesterol", "ldl", "hdl", "triglycerides", "non_hdl", "vldl", "custom_apob", "apoa1", "lpa"]),
            (.liver, ["alt", "ast", "ggt", "alp", "albumin", "total_protein", "globulin", "bilirubin_total",
                      "bilirubin_direct", "ldh"]),
            (.kidney, ["creatinine", "egfr", "urea", "bun", "uric_acid", "cystatin_c"]),
            (.minerals, ["sodium", "potassium", "chloride", "bicarbonate", "calcium", "magnesium", "phosphate", "zinc"]),
            (.iron, ["ferritin", "iron", "transferrin_saturation", "tibc", "transferrin"]),
            (.vitamins, ["vitamin_d", "vitamin_b12", "folate", "homocysteine"]),
            (.thyroid, ["tsh", "free_t4", "free_t3", "total_t4", "total_t3", "anti_tpo"]),
            (.hormones, ["testosterone", "free_testosterone", "shbg", "estradiol", "progesterone", "lh", "fsh",
                         "prolactin", "cortisol", "dhea_s", "igf1", "psa"]),
            (.inflammation, ["crp", "custom_creatine_kinase", "fibrinogen"]),
            (.pancreasHeart, ["amylase", "lipase", "nt_probnp"]),
            (.clotting, ["pt", "inr", "aptt", "d_dimer"]),
        ]
        return table
    }()

    static func of(_ key: String) -> NoopLabPanel { byKey[key] ?? .other }

    /// The marker's place in its panel, so the list runs as a report does.
    static func order(_ key: String) -> Int { rank[key] ?? Int.max }
}

/// The readings the Biomarkers page last loaded, for the sheet to draw.
@MainActor
final class NoopLabSheetData {
    static let shared = NoopLabSheetData()
    var states: [String: NoopLabMarkerState] = [:]
    var owners = NoopLabReports.Owners([])
}

extension NoopMetric {
    static func labID(_ key: String) -> String { "lab." + key }

    /// One blood marker as a sheet metric: its readings, the latest report's range as its band.
    @MainActor
    init?(lab key: String) {
        guard let state = NoopLabSheetData.shared.states[key], let latest = state.latest else { return nil }
        // Every result in the latest result's unit: a g/dL converts to g/L, an ng/mL vitamin D to nmol/L.
        // A result that cannot be converted stays out rather than plotting as a jump.
        let comparable = state.history.compactMap { reading -> (NoopLabReading, Double)? in
            LabUnits.convert(reading.value, from: reading.unit, to: latest.unit, key: key).map { (reading, $0) }
        }
        let otherUnits = state.history.count - comparable.count
        let points = comparable.compactMap { reading, value -> NoopMetricPoint? in
            guard let date = reading.chartDate else { return nil }
            // Where it came from, the unit it was printed in when that differs, and the lab's range.
            let printed = reading.unit == latest.unit && !reading.isBound ? nil
                : String(localized: "printed \(reading.displayValue) \(reading.unit)")
            let source = [Self.labSourceLabel(reading.source), printed, reading.referenceText.map(NoopLabBand.short)].compactMap { $0 }.joined(separator: " · ")
            return NoopMetricPoint(date: date, value: value, source: source)
        }
        let band = latest.referenceText.flatMap(NoopLabBand.init)
        // The bar and chart hold the range and every result, so a result far outside it still shows.
        let values = points.map(\.value)
        let scale = band.map { b in
            min(b.scale.lowerBound, (values.min() ?? b.scale.lowerBound) * 0.9)...max(b.scale.upperBound, (values.max() ?? b.scale.upperBound) * 1.1)
        }
        // As many decimals as the lab printed (15.7 g/dL, 4.89, 0.0884), at most four.
        let decimals = values.map { v in (0...4).first { d in abs(v * pow(10, Double(d)) - (v * pow(10, Double(d))).rounded()) < 1e-6 } ?? 4 }.max() ?? state.decimals
        self.init(id: Self.labID(key), title: state.displayName, short: NoopLabAbout.short(key) ?? state.displayName,
                  unit: NoopLabUnit.pretty(latest.unit), decimals: decimals, higherIsBetter: nil,
                  zones: band?.zones ?? [], scale: scale,
                  about: Self.labAbout(key: key, name: state.displayName, otherUnits: otherUnits),
                  value: { _ in nil },
                  zoneCaption: band == nil ? nil : String(localized: "The range your lab printed with this result"),
                  points: { points })
        ranges = NoopMetricRange.lab
        guidance = Self.labGuidance(key: key, name: state.displayName, latest: latest, band: band)
        report = NoopLabSheetData.shared.owners.report(id: latest.id, day: latest.day)
    }

    /// The guidance card, only when the latest result is outside the range its lab printed.
    static func labGuidance(key: String, name: String, latest: NoopLabReading,
                            band: NoopLabBand?) -> NoopMetricGuidance? {
        guard let band, let zone = band.zones.first(where: { $0.range.contains(latest.value) }),
              !NoopLabBand.isNormal(zone) else { return nil }
        let low = zone.color == NoopHTMLColor.warm
        let guide = NoopLabGuidance.guide(key)
        let tips = (low ? guide?.low : guide?.high) ?? []
        let urgent = low ? guide?.urgentLow == true : guide?.urgentHigh == true
        let value = latest.value.formatted(.number.precision(.fractionLength(0...2)))
        let range = latest.referenceText ?? ""
        let question = String(localized: "My \(name) is \(value) \(latest.unit), \(low ? String(localized: "below") : String(localized: "above")) my lab's range of \(range), from my test of \(latest.dayLabel). What usually moves it, and what should I ask my doctor?")
        // A marker with no written tips still gets the card, pointing to Svea and a doctor.
        return NoopMetricGuidance(low: low, tips: tips.isEmpty && !urgent
                                  ? [String(localized: "Aura has no general tips for this marker. A doctor can tell you what it means for you.")]
                                  : tips,
                                  urgent: urgent, retest: guide?.retest, question: question)
    }
}

extension NoopMetric {
    /// The explainer, then what a result is and is not, then any results kept out of the chart.
    static func labAbout(key: String, name: String, otherUnits: Int) -> String {
        var parts = [NoopLabAbout.text(key) ?? String(localized: "\(name), as printed on your lab report."),
                     String(localized: "A result is not a diagnosis. A clinician can tell you what it means for you.")]
        if otherUnits > 0 {
            parts.append(String(localized: "\(otherUnits) earlier results in another unit are kept, but not charted with these."))
        }
        return parts.joined(separator: "\n\n")
    }

    /// A short name for where a result came from.
    static func labSourceLabel(_ source: String) -> String {
        switch source {
        case "manual": String(localized: "Typed")
        case LabReportTextImport.sourceId: String(localized: "Report")
        case LabMarkerCsvImport.sourceId: String(localized: "CSV")
        case WhoopBiomarkerExportParser.sourceId: String(localized: "WHOOP")
        case "coach-chat": String(localized: "Svea")
        default: String(localized: "Saved")
        }
    }
}

/// The laboratory's printed range as three zones: below, in range, above.
struct NoopLabBand {
    let zones: [NoopMetric.Zone]
    /// The stretch of the range bar: the range with room either side.
    let scale: ClosedRange<Double>

    init?(_ text: String) {
        if let labelled = Self.labelled(text) {
            self = labelled
            return
        }
        let numbers = text.replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted)
            .compactMap(Double.init)
        let low = NoopHTMLColor.warm, inRange = NoopHTMLColor.green, high = NoopHTMLColor.red
        let far = 1e9
        if text.contains("<") || text.contains("≤"), let top = numbers.first {
            zones = [.init(label: String(localized: "In range"), range: -far..<top, color: inRange),
                     .init(label: String(localized: "High"), range: top..<far, color: high)]
            scale = 0...(top * 2)
        } else if text.contains(">") || text.contains("≥"), let bottom = numbers.first {
            zones = [.init(label: String(localized: "Low"), range: -far..<bottom, color: low),
                     .init(label: String(localized: "In range"), range: bottom..<far, color: inRange)]
            scale = 0...(bottom * 2)
        } else if numbers.count >= 2, numbers[1] > numbers[0] {
            // The upper edge is inside the range: a result equal to it is in range.
            let top = numbers[1].nextUp
            zones = [.init(label: String(localized: "Low"), range: -far..<numbers[0], color: low),
                     .init(label: String(localized: "In range"), range: numbers[0]..<top, color: inRange),
                     .init(label: String(localized: "High"), range: top..<far, color: high)]
            let room = (numbers[1] - numbers[0]) * 0.5
            scale = max(0, numbers[0] - room)...(numbers[1] + room)
        } else {
            return nil
        }
    }
}

extension NoopLabBand {
    private init(zones: [NoopMetric.Zone], scale: ClosedRange<Double>) {
        self.zones = zones
        self.scale = scale
    }

    /// A band name that means normal. The word must start there, so "Insufficiency" is not "Sufficiency".
    private static let normalWords = "(?i)(?<![\\p{L}])(normal|sufficien|optimal|desirable|healthy|ideal|φυσιολογ|επαρκει|ιδανικ)"

    /// A labelled band table as its normal band alone, "Sufficiency 30 - 100", for a one-line caption.
    /// Any other range comes back as printed.
    static func short(_ text: String) -> String {
        guard text.contains(" · "), text.contains(":") else { return text }
        for part in text.components(separatedBy: " · ") {
            guard let colon = part.lastIndex(of: ":") else { continue }
            let label = part[..<colon].trimmingCharacters(in: .whitespaces)
            if label.folding(options: .diacriticInsensitive, locale: nil).range(of: normalWords, options: .regularExpression) != nil {
                return "\(label) \(part[part.index(after: colon)...].trimmingCharacters(in: .whitespaces))"
            }
        }
        return text
    }

    /// A lab's labelled bands, "Deficiency: < 10 · Insufficiency: 10 - 29 · Sufficiency: 30 - 100", as zones
    /// under the lab's own names: the normal band green, bands below it warm, above it red.
    static func labelled(_ text: String) -> NoopLabBand? {
        guard text.contains(" · "), text.contains(":") else { return nil }
        let far = 1e9
        var bands: [(label: String, low: Double, high: Double)] = []
        for part in text.components(separatedBy: " · ") {
            guard let colon = part.lastIndex(of: ":") else { continue }
            let label = part[..<colon].trimmingCharacters(in: .whitespaces)
            let range = part[part.index(after: colon)...].replacingOccurrences(of: ",", with: ".")
            let numbers = range.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard !label.isEmpty, let first = numbers.first else { continue }
            if range.contains("<") || range.contains("≤") { bands.append((label, -far, first)) }
            else if range.contains(">") || range.contains("≥") { bands.append((label, first, far)) }
            else if numbers.count >= 2, numbers[1] > first { bands.append((label, first, numbers[1].nextUp)) }
        }
        guard bands.count >= 2,
              let normal = bands.first(where: {
                  $0.label.folding(options: .diacriticInsensitive, locale: nil).range(of: normalWords, options: .regularExpression) != nil
              })
        else { return nil }
        let zones = bands.sorted { $0.low < $1.low }.map { band in
            NoopMetric.Zone(label: band.label, range: band.low..<band.high,
                            color: band.label == normal.label ? NoopHTMLColor.green
                                : band.high <= normal.low ? NoopHTMLColor.warm : NoopHTMLColor.red)
        }
        let edges = bands.flatMap { [$0.low, $0.high] }.filter { abs($0) < far }
        guard let low = edges.min(), let high = edges.max(), high > low else { return nil }
        let room = (high - low) * 0.15
        return NoopLabBand(zones: zones, scale: max(0, low - room)...(high + room))
    }

    /// True when a value sits in the lab's normal band.
    static func isNormal(_ zone: NoopMetric.Zone) -> Bool { zone.color == NoopHTMLColor.green }
}

/// Count units as a report prints them: "10^12/L" reads ×10¹²/L.
enum NoopLabUnit {
    static func pretty(_ unit: String) -> String {
        unit.replacingOccurrences(of: "10^12", with: "×10¹²").replacingOccurrences(of: "10^9", with: "×10⁹")
    }
}

/// The colour every blood marker sheet wears: the Biomarkers helix's green. The meaning colours (In
/// range, Low, High) stay on the band and the range bar.
enum NoopLabTint {
    static let current = NoopHTMLColor.green
}
