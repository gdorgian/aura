import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

// MARK: - Act 8 data and components


struct NoopLabMarker: Identifiable {
    let id: String; let name: String; let unit: String; let low: Double; let high: Double; let defaultValue: Double; let trend: [Double]; let trendText: String; let contextCopy: String
    /// The store's `markerKey`. The display `id` is the design's slug; this is the identity the
    /// Lab Book writes and reads, and the two are deliberately not the same string.
    let storeKey: String
    /// The latest reading the Lab Book actually holds, attached by the screen. When present it is
    /// the source of truth for the value, its date, its unit and whether a range exists at all.
    var live: NoopLabReading? = nil
    /// Every dated reading the Lab Book holds for this marker, ascending. Real points only.
    var liveReadings: [NoopLabReading] = []

    /// The design's `low`/`high` are demo fixtures. `MarkerDefinition.referenceTextHint` is
    /// documented as "NOT a shipped reference range" and `higherIsBetter` as "ALWAYS nil (NOOP
    /// makes no value judgement)", so outside the false fixture there is no band to be in or out
    /// of — only the range the user typed on their own reading, shown back verbatim.
    /// The value this marker actually holds, or `nil` when nothing has been recorded for it.
    ///
    /// 00-RULES.md §0a: a prototype figure may exist only behind **both** `#if DEBUG` and
    /// `--demo-seed`. This read used to end in `?? defaultValue`, so a release build with an empty
    /// store rendered an invented blood result for a marker the user had never entered — a health
    /// value is the first thing that rule names by name. A real saved value wins in every build; the
    /// false figure is reachable only through `NoopContentPolicy`; otherwise the marker is absent
    /// and the screen renders its absent state rather than a plausible number.
    var value: Double? {
        if let live { return live.value }
        return nil
    }
    var isRecorded: Bool { value != nil }
    var color: Color {
        guard isRecorded else { return NoopHTMLColor.faint }
        return NoopHTMLColor.green
    }
    var valueText: String { value?.formatted(.number.precision(.fractionLength(0...2))) ?? "—" }
    /// The stored reading's unit, falling back to the design's only for an empty row.
    var shownUnit: String { live?.unit ?? unit }
    var recordedDateText: String? {
        if let live { return live.dayLabel }
        return nil
    }
    var listDetail: String {
        // Release: only what was recorded. A range appears solely because the user typed one on
        // their own reading; the design's band is a fixture and saying it here would be inventing
        // a clinical reference for this person's blood work.
        var parts: [String] = []
        if let reference = live?.referenceText { parts.append(String(localized: "band \(NoopLabBand.short(reference))")) }
        if let recordedDateText { parts.append(recordedDateText) }
        // The tag on the right already says "not recorded"; the line under the name says what adds one.
        return parts.isEmpty ? "add a result to start" : parts.joined(separator: " · ")
    }
    var bandTag: String {
        guard value != nil else { return "not recorded" }
        return String(localized: "recorded")
    }

    /// The nine markers `labs` keeps, in the order a printed panel runs them
    /// (`48-designer-answers-9-september.md` §2 and `47-act8-goals.md` §8.4).
    ///
    /// Nine rather than seven, because the by-hand route and the Biomarkers list are one list: a
    /// typed value has to have somewhere to live, so Haemoglobin and Creatine kinase are markers
    /// here and not just fields on a form. The bands and the false values are the HTML's.
    static let definitions: [NoopLabMarker] = [
        .init(id: "haemoglobin", name: String(localized: "Haemoglobin"), unit: "g/L", low: 130, high: 170, defaultValue: 141, trend: [140, 142, 141, 141], trendText: String(localized: "steady across these four dated draws"), contextCopy: String(localized: "This result is inside the laboratory’s band and steady across these dated draws. Aura records the dated series and draws no conclusion from it."), storeKey: "haemoglobin"),
        .init(id: "ferritin", name: String(localized: "Ferritin"), unit: "µg/L", low: 30, high: 400, defaultValue: 28, trend: [42, 38, 33, 28], trendText: String(localized: "lower across these four dated draws"), contextCopy: String(localized: "This result is below the laboratory’s band. One result is not a diagnosis; discuss the dated value and its downward trend with a clinician if you want it interpreted."), storeKey: "ferritin"),
        .init(id: "vitamin-d", name: "Vitamin D", unit: "nmol/L", low: 50, high: 125, defaultValue: 44, trend: [63, 58, 51, 44], trendText: "lower across these four dated draws", contextCopy: "This result is below the laboratory’s band. Seasonal timing can matter, but Aura does not infer a cause; a clinician can interpret the value in context.", storeKey: "vitamin_d"),
        .init(id: "apob", name: "ApoB", unit: "g/L", low: 0.5, high: 1.0, defaultValue: 0.78, trend: [0.88, 0.84, 0.8, 0.78], trendText: "slightly lower than the previous draw", contextCopy: "This result is inside the laboratory’s band and slightly lower than the prior draw. Aura records that fact and makes no treatment claim.", storeKey: "custom_apob"),
        .init(id: "hba1c", name: "HbA1c", unit: "mmol/mol", low: 20, high: 42, defaultValue: 33, trend: [34, 33, 33, 33], trendText: "stable across the four draws", contextCopy: "This result is inside the laboratory’s band and stable across these dated draws. Aura does not turn that into a clinical conclusion.", storeKey: "hba1c"),
        .init(id: "hs-crp", name: "hs-CRP", unit: "mg/L", low: 0, high: 3, defaultValue: 0.6, trend: [1.1, 0.8, 0.7, 0.6], trendText: String(localized: "lower across the four draws"), contextCopy: String(localized: "This result is inside the laboratory’s band. A single inflammatory marker is not a diagnosis, and Aura does not attach a cause to it."), storeKey: "crp"),
        .init(id: "tsh", name: "TSH", unit: "mIU/L", low: 0.4, high: 4, defaultValue: 2.1, trend: [2.4, 2.2, 2.2, 2.1], trendText: String(localized: "close to the preceding values"), contextCopy: String(localized: "This result is inside the laboratory’s band and close to the preceding values. Interpretation belongs with the clinical context Aura does not have."), storeKey: "tsh"),
        .init(id: "alt", name: "ALT", unit: "U/L", low: 10, high: 50, defaultValue: 41, trend: [35, 38, 44, 41], trendText: String(localized: "below the preceding draw"), contextCopy: String(localized: "This result is inside the laboratory’s band and below the preceding draw. Aura shows the dated series without attributing the change to training or anything else."), storeKey: "alt"),
        .init(id: "creatine-kinase", name: "Creatine kinase", unit: "U/L", low: 30, high: 200, defaultValue: 186, trend: [96, 118, 152, 186], trendText: "higher across these four dated draws", contextCopy: "This result is inside the laboratory’s band and higher across these dated draws. The value moves with recent hard efforts; Aura reports it without attributing a cause.", storeKey: "custom_creatine_kinase")
    ]
    static var all: [NoopLabMarker] { definitions }

    /// The nine definitions with the Lab Book's latest reading attached to each.
    ///
    /// The list is always all nine, recorded or not: a marker with nothing stored is still a row
    /// showing its absent state, which is RULES §12 rather than a screen that shrinks as the store
    /// empties.
    @MainActor
    static func all(attaching book: NoopLabBook) -> [NoopLabMarker] {
        let fixed = definitions.map { definition in
            var marker = definition
            let state = book.markers.first { $0.key == definition.storeKey }
            marker.live = state?.latest
            marker.liveReadings = state?.history ?? []
            return marker
        }
        // Every other marker the Lab Book holds, after the nine, with no design fixture behind it.
        let fixedKeys = Set(definitions.map(\.storeKey))
        let others = book.markers.filter { !fixedKeys.contains($0.key) && $0.isRecorded }.map { state in
            var marker = NoopLabMarker(id: state.key, name: state.displayName, unit: state.unit, low: 0, high: 0,
                                       defaultValue: 0, trend: [], trendText: "", contextCopy: "", storeKey: state.key)
            marker.live = state.latest
            marker.liveReadings = state.history
            return marker
        }
        return fixed + others
    }
}

enum NoopOCRStatus {
    case pending, confirmed, corrected, discarded

    func message(reportDate: String?, isManual: Bool, value: String, unit: String) -> String {
        switch self {
        case .confirmed:
            reportDate.map { String(localized: "Will be stored, dated \($0)") } ?? String(localized: "Will be stored once the report date is known")
        case .corrected:
            isManual
                ? String(localized: "Will be stored as \(value) \(unit.noopLocalized), as you typed it")
                : String(localized: "Will be stored as \(value) \(unit.noopLocalized), corrected by you")
        case .discarded:
            isManual
                ? String(localized: "Left out. Not stored, and not remembered as declined")
                : String(localized: "Discarded. Not stored, and the file is not kept either")
        case .pending:
            ""
        }
    }
}
struct NoopOCRCandidate: Identifiable {
    let id: String
    let markerKey: String
    let category: LabMarkerCategory
    let name: String
    let value: String
    let unit: String
    let raw: String
    let confidence: String
    let lowConfidence: Bool
    /// The exact value-shaped token printed on the page when it can be preserved separately.
    /// Real OCR may only provide the complete source line, which remains the honest fallback.
    let readToken: String?
    /// Normalized, top-left image coordinates for the complete source line.
    let sourceRect: CGRect?
    let example: String?
    /// The laboratory's range as the report printed it, saved with the value.
    var referenceText: String?
    /// Which page of the report the row was read from.
    var page = 0
    /// A result printed as a word (urine "Negative"): saved as text, never as a number.
    var isWord = false
    /// A glucose whose label says neither fasting nor random. `fasting` is the answer: yes saves it as
    /// fasting glucose, no or no answer keeps it under its printed name.
    var asksFasting = false
    var fasting: Bool?
    var status: NoopOCRStatus = .pending
    var editing = false
    var draftValue = ""

    init(
        id: String,
        markerKey: String,
        category: LabMarkerCategory,
        name: String,
        value: String,
        unit: String,
        raw: String,
        confidence: String,
        lowConfidence: Bool,
        sourceRect: CGRect?,
        readToken: String? = nil,
        example: String? = nil
    ) {
        self.id = id
        self.markerKey = markerKey
        self.category = category
        self.name = name
        self.value = value
        self.unit = unit
        self.raw = raw
        self.confidence = confidence
        self.lowConfidence = lowConfidence
        self.sourceRect = sourceRect
        self.readToken = readToken
        self.example = example
    }

    var shownName: String { name }
    var shownValue: String {
        let text = status == .corrected ? draftValue : value
        return text.isEmpty ? "—" : text
    }
    var shownUnit: String { NoopLabUnit.pretty(unit) }

    static let manualFields: [NoopOCRCandidate] = [
        .init(id: "manual-haemoglobin", markerKey: "haemoglobin", category: .bloodPanel, name: String(localized: "Haemoglobin"), value: "", unit: "g/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "141"),
        .init(id: "manual-ferritin", markerKey: "ferritin", category: .bloodPanel, name: String(localized: "Ferritin"), value: "", unit: "µg/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "28"),
        .init(id: "manual-vitamin-d", markerKey: "vitamin_d", category: .bloodPanel, name: "Vitamin D", value: "", unit: "nmol/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "52"),
        .init(id: "manual-apob", markerKey: "custom_apob", category: .other, name: "ApoB", value: "", unit: "g/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "0.78"),
        .init(id: "manual-hba1c", markerKey: "hba1c", category: .bloodPanel, name: "HbA1c", value: "", unit: "mmol/mol", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "33"),
        .init(id: "manual-hs-crp", markerKey: "crp", category: .bloodPanel, name: "hs-CRP", value: "", unit: "mg/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "0.6"),
        .init(id: "manual-tsh", markerKey: "tsh", category: .bloodPanel, name: "TSH", value: "", unit: "mIU/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "2.1"),
        .init(id: "manual-alt", markerKey: "alt", category: .bloodPanel, name: "ALT", value: "", unit: "U/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "41"),
        .init(id: "manual-creatine-kinase", markerKey: "custom_creatine_kinase", category: .other, name: "Creatine kinase", value: "", unit: "U/L", raw: "", confidence: "", lowConfidence: false, sourceRect: nil, example: "186")
    ]
    static let samples = [
        NoopOCRCandidate(id: "ferritin", markerKey: "ferritin", category: .bloodPanel, name: "Ferritin", value: "28", unit: "µg/L", raw: "Ferritin  28 µg/L", confidence: "clear read", lowConfidence: false, sourceRect: nil, readToken: "28"),
        NoopOCRCandidate(id: "vitamin-d", markerKey: "vitamin_d", category: .bloodPanel, name: "Vitamin D", value: "52", unit: "nmol/L", raw: "Vitamin D, 25-OH  52 nmol/L", confidence: "clear read", lowConfidence: false, sourceRect: nil, readToken: "52"),
        NoopOCRCandidate(id: "apob", markerKey: "custom_apob", category: .other, name: "ApoB", value: "0.78", unit: "g/L", raw: "ApoB  O.78 g/L", confidence: "check this", lowConfidence: true, sourceRect: nil, readToken: "O.78"),
        NoopOCRCandidate(id: "hs-crp", markerKey: "crp", category: .bloodPanel, name: "hs-CRP", value: "0.6", unit: "mg/L", raw: "hsCRP  <0,6", confidence: "check this", lowConfidence: true, sourceRect: nil, readToken: "<0,6")
    ]

}


struct NoopOCRTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(NoopHTMLFont.outfit(19, weight: .light))
            .tracking(-0.38)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Color(hex: 0x0A0C0B).opacity(0.55), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 0.5))
    }
}
struct NoopOCRActionStyle: ButtonStyle {
    var primary = false
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .font(NoopHTMLFont.sans(12.5, weight: .semibold))
            .foregroundStyle(primary ? enabled ? AnyShapeStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk), ink: true)) : AnyShapeStyle(NoopQuietInk()) : AnyShapeStyle(NoopHTMLColor.inkSoft))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                primary && enabled ? AnyShapeStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk))) : AnyShapeStyle(Color.white.opacity(primary ? 0.07 : 0.06)),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(primary ? Color.clear : Color.white.opacity(0.10), lineWidth: 0.5)
            }
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}
struct NoopGoalWarmButtonStyle: ButtonStyle {
    @Environment(\.noopTheme) private var theme
    /// The theme's selected colour, else the labs' amber.
    private var tone: Color { NoopAccent.page(.of(NoopHTMLColor.warm), theme).words }
    func makeBody(configuration: Configuration) -> some View { configuration.label.font(NoopHTMLFont.sans(11.5, weight: .semibold)).foregroundStyle(theme.main == nil ? Color(hex: 0xF6DCB4) : tone).padding(.horizontal, 12).frame(height: 30).background(tone.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tone.opacity(0.32), lineWidth: 0.5)).opacity(configuration.isPressed ? 0.82 : 1) }
}
