#if os(iOS)
import StrandDesign
import SwiftUI
import WhoopStore

/// What changed: everything Aura found, newest first, by month. Opened from the overview, where a finding stands first.
struct NoopFindingsPage: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(UpdateStore.self) private var updates
    /// Nil until the first read.
    @State private var months: [Month]?

    struct Month: Identifiable {
        let id: String
        let title: String
        var rows: [FindingRow]
    }

    var body: some View {
        NoopScreen(topInset: 56) {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                NoopBackHeader(label: "Today", title: "What changed") { navigation.back(or: .today) }
                if let months {
                    if months.isEmpty { empty } else { list(months) }
                }
            }
        }
        .noopFrontTask(id: updates.items) {
            let rows = await FindingLog.shared.all(repo: repo)
            months = Self.grouped(rows)
        }
    }

    static func grouped(_ rows: [FindingRow], calendar: Calendar = .current) -> [Month] {
        var out: [Month] = []
        for row in rows {
            let date = Date(timeIntervalSince1970: TimeInterval(row.at))
            let c = calendar.dateComponents([.year, .month], from: date), id = "\(c.year ?? 0)-\(c.month ?? 0)"
            if out.last?.id == id {
                out[out.count - 1].rows.append(row)
            } else {
                out.append(Month(id: id, title: date.formatted(.dateTime.month(.wide).year()), rows: [row]))
            }
        }
        return out
    }

    private func list(_ months: [Month]) -> some View {
        LazyVStack(alignment: .leading, spacing: NoopSpace.xs) {
            ForEach(months) { month in
                NoopSectionLabel(month.title)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, NoopSpace.s)
                ForEach(month.rows) { row($0) }
            }
        }
    }

    private func row(_ finding: FindingRow) -> some View {
        let look = Self.look(finding.kind)
        return HStack(alignment: .top, spacing: NoopSpace.s) {
            Image(systemName: look.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(look.tint)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(finding.title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(finding.message.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                Text(Date(timeIntervalSince1970: TimeInterval(finding.at))
                    .formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private static func look(_ kind: String) -> (symbol: String, tint: Color) {
        switch kind {
        case AlertInbox.Kind.illness.rawValue, ProactiveSignal.Category.bodyConcern.rawValue: ("waveform.path.ecg", NoopHTMLColor.warm)
        case AlertInbox.Kind.best.rawValue: ("star.fill", NoopHTMLColor.volt)
        default: ("sparkles", NoopHTMLColor.green)
        }
    }

    private var empty: some View {
        VStack(spacing: NoopSpace.xs) {
            Text("Nothing found yet")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text("When something in your numbers changes, Aura tells you on Today and keeps it here.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(NoopSpace.l)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}
#endif
