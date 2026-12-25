import SwiftUI
import StrandAnalytics

/// Lab › Shadow checks › What would change (17 Dec 2026): Aura's numbers beside the three checks' on the nights
/// in the strap log, so the owner can decide whether a check should be used. Read only: it reads the log the
/// checks write (`ShadowComparison`) and changes nothing Aura stores.
struct NoopShadowChecksSheet: View {
    let close: () -> Void
    @State private var summary = ShadowComparison.Summary()
    @State private var nights: [NightRow] = []
    @State private var loaded = false

    struct Line: Equatable {
        let label: String
        let now: String
        let shadow: String
        var changed: Bool { now != shadow }
    }

    struct NightRow: Identifiable, Equatable {
        let id: String
        let title: String
        let lines: [Line]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                Text("The current method beside each check, from the strap log, newest night first. Stages are Aura’s sleep model over the same window, oxygen is the strap estimate. Read only: nothing Aura stores changes.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                if loaded && nights.isEmpty {
                    Text("Comparison starts after the first night with both values.")
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .padding(.top, NoopSpace.xs)
                }
                if !nights.isEmpty {
                    NoopLabeledSection(title: "What would change", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
                        card {
                            summaryRow("Second sleep stage model", stagesSummary)
                            Divider().overlay(NoopHTMLColor.border)
                            summaryRow("HRV noise check", hrvSummary)
                            Divider().overlay(NoopHTMLColor.border)
                            summaryRow("Oxygen window rule", spo2Summary)
                        }
                    }
                    NoopLabeledSection(title: "Night by night", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
                        VStack(spacing: NoopSpace.cardGap) {
                            ForEach(nights) { night in
                                card {
                                    Text(night.title)
                                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                        .padding(.vertical, NoopSpace.s)
                                    ForEach(night.lines, id: \.label) { line in
                                        Divider().overlay(NoopHTMLColor.border)
                                        lineRow(line)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Shadow checks", close: close) }
        .task { await load() }
    }

    private var stagesSummary: String {
        summary.stageNights == 0 ? String(localized: "No night staged by the second model yet.")
            : String(localized: "Nights checked: \(summary.stageNights). Deep sleep moves by more than \(ShadowComparison.deepChangeMinutes) min on \(summary.deepChanged).")
    }

    private var hrvSummary: String {
        summary.hrvNights == 0 ? String(localized: "No night checked yet.")
            : String(localized: "Nights checked: \(summary.hrvNights). HRV held back on \(summary.hrvHeld).")
    }

    private var spo2Summary: String {
        guard let low = summary.spo2Low, let high = summary.spo2High else {
            return String(localized: "No night gave a value yet.")
        }
        return String(localized: "Nights with a value: \(summary.spo2Nights). Range \(Self.percent(low))–\(Self.percent(high)).")
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, NoopSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func summaryRow(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text(text)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }

    private func lineRow(_ line: Line) -> some View {
        HStack(spacing: NoopSpace.xs) {
            Text(line.label).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: NoopSpace.xs)
            Text(line.now).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
            Image(systemName: "arrow.right").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .accessibilityHidden(true)
            Text(line.shadow)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: line.changed ? .semibold : .regular))
                .foregroundStyle(line.changed ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
        }
        .monospacedDigit()
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(line.label): current method \(line.now), with the check \(line.shadow)"))
    }

    /// The log is up to 2 MB, read and parsed off the main actor; only the row text is built here.
    private func load() async {
        let found = await Task.detached(priority: .utility) {
            ShadowComparison.nights(fromLog: StrapLogLines.exportText())
        }.value
        summary = ShadowComparison.summary(found)
        nights = found.map { Self.row($0) }
        loaded = true
    }

    private static func row(_ night: ShadowComparison.Night) -> NightRow {
        var lines: [Line] = []
        if let aura = night.auraStages, let net = night.netStages {
            lines.append(Line(label: String(localized: "Deep"), now: minutes(aura.deep), shadow: minutes(net.deep)))
            lines.append(Line(label: String(localized: "Light"), now: minutes(aura.light), shadow: minutes(net.light)))
            lines.append(Line(label: String(localized: "REM"), now: minutes(aura.rem), shadow: minutes(net.rem)))
            lines.append(Line(label: String(localized: "Awake"), now: minutes(aura.wake), shadow: minutes(net.wake)))
        }
        if let held = night.hrvHeld {
            let now = night.hrv.map { String(localized: "\(Int($0.rounded())) ms") } ?? "—"
            lines.append(Line(label: String(localized: "HRV"), now: now, shadow: held ? String(localized: "Held back") : now))
        }
        if let window = night.spo2Window {
            lines.append(Line(label: String(localized: "SpO₂"), now: night.spo2Now.map { percent(Double($0)) } ?? "—",
                              shadow: percent(window)))
        }
        let title = NoopMetricSheet.dayDate(night.day)
            .map { NoopDateFormatters.template("EEEEdMMM").string(from: $0) } ?? night.day
        return NightRow(id: night.day, title: title, lines: lines)
    }

    private static func minutes(_ m: Int) -> String { NoopDurationText.short(minutes: m) }

    private static func percent(_ v: Double) -> String {
        "\(v.formatted(.number.precision(.fractionLength(v.rounded() == v ? 0 : 1)))) %"
    }
}
