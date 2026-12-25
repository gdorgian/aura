import SwiftUI

/// Last night's readings against one band, which is each one's own usual range: what was outside is large and white,
/// and a sentence says it. The ranges and the call are the Vitals page's (`NoopVital`). A reading opens its own sheet.
struct NoopStoodOutCard: View {
    static let section = NoopPageSection(id: "stood-out", title: "What stood out", detail: "Last night's readings against your usual range",
                                         topic: .body, theme: NoopThemeRecipe.halo.id)

    let vitals: [NoopVital]
    /// False until the day has been read.
    let loaded: Bool
    /// Opens a reading's sheet, by its measure.
    let open: (String) -> Void
    @Environment(\.noopKit) private var kit

    private typealias Mark = NoopOutlineHealthCard.Mark
    private static let sheets = ["rhr": "rhr", "hrv": "hrv", "resp": "resp", "spo2": "spo2", "skin": "temp"]

    private var shown: [(key: String, vital: NoopVital?, mark: Mark)] {
        NoopVital.designOrder.map { key in
            let v = vitals.first { $0.key == key }
            return (key, v, NoopOutlineHealthCard.mark(v))
        }
    }

    /// What the readings say together.
    static func sentence(_ vitals: [NoopVital]) -> String {
        guard !vitals.isEmpty else { return String(localized: "Your five overnight signals appear here after a recorded night.") }
        let out = vitals.compactMap { v in side(NoopOutlineHealthCard.mark(v)).map { (v.name.noopLocalized, $0) } }
        if out.count > 1 {
            return String(localized: "Outside your usual range: \(out.map(\.0).formatted(.list(type: .and).locale(AppLanguage.activeLocale)))")
        }
        if let (name, above) = out.first {
            return above ? String(localized: "\(name): above your usual range") : String(localized: "\(name): below your usual range")
        }
        // Blood oxygen has one range for everyone; the others need nights first.
        let own = vitals.filter { $0.key != "spo2" }
        if own.allSatisfy({ NoopOutlineHealthCard.mark($0) == .noBaseline }) { return String(localized: "Too few nights for your usual range yet") }
        return String(localized: "Nothing stood out")
    }

    /// Above or below the range; nil inside it or without one.
    private static func side(_ mark: Mark) -> Bool? {
        if case .outside(let part) = mark { return part >= 0.5 }
        return nil
    }

    var body: some View {
        let look = kit ?? .aura, shown = shown
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopKitTitle(recipe: look, text: String(localized: "What stood out"), topic: .body)
            Text(verbatim: loaded ? Self.sentence(vitals) : " ")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: NoopSpace.xs) {
                NoopKitBand(recipe: look, marks: shown.map(\.mark))
                HStack(alignment: .top, spacing: 2) {
                    ForEach(shown, id: \.key) { item in words(item.key, item.vital, look).frame(maxWidth: .infinity) }
                }
            }
            .overlay {
                HStack(spacing: 2) {
                    ForEach(shown, id: \.key) { item in door(item.key, item.vital, item.mark) }
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
    }

    private func words(_ key: String, _ vital: NoopVital?, _ look: NoopThemeRecipe) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: vital.map(NoopOutlineHealthCard.figure) ?? "—")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                .foregroundStyle(vital == nil ? look.quiet : NoopHTMLColor.ink).lineLimit(1)
            Text(verbatim: (NoopOutlineHealthCard.look[key]?.name ?? "").noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(2)
        }
        .minimumScaleFactor(0.65).multilineTextAlignment(.center)
        .accessibilityHidden(true)
    }

    /// The whole column is the way into its reading.
    private func door(_ key: String, _ vital: NoopVital?, _ mark: Mark) -> some View {
        Button { if let id = Self.sheets[key] { open(id) } } label: {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vital == nil)
        .accessibilityHidden(vital == nil)
        .accessibilityLabel(Text(verbatim: vital?.name.noopLocalized ?? ""))
        .accessibilityValue(Text(verbatim: [vital.map(NoopOutlineHealthCard.figure), Self.spoken(mark)].compactMap { $0 }.joined(separator: ", ")))
    }

    private static func spoken(_ mark: Mark) -> String? {
        switch mark {
        case .outside(let part): part >= 0.5 ? String(localized: "Above normal") : String(localized: "Below normal")
        case .inside: String(localized: "Normal range")
        case .noBaseline: String(localized: "Learning your range")
        case .missing: nil
        }
    }
}
