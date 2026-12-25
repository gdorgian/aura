import SwiftUI
import StrandAnalytics
import WhoopStore

/// The cycle log for one day: the bleeding, then the symptoms by body area, each tapped up through mild, moderate
/// and severe and off again. Every tap is saved at once, as every other log is; Apple Health hears of it through
/// `CycleHealth`. Opened from the + sheet ("Period day"), a cycle row on the Timeline, and the Cycle page.
struct NoopCycleLogSheet: View {
    let day: String
    /// Called on close when anything changed.
    var changed: () -> Void = {}

    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    /// Nil: no bleeding logged. `.some(nil)`: bleeding with no flow given (the setup, or Health).
    @State private var bleeding: CycleTracking.Flow??
    @State private var severity: [String: Int] = [:]
    /// Bleeding that came from Apple Health: shown, changed there.
    @State private var fromHealth = false
    @State private var loaded = false
    @State private var dirty = false

    private static let pink = Color(hex: 0xFF7EB6)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                section("Bleeding") {
                    NoopFlowLayout(spacing: NoopSpace.xs) {
                        flowChip(nil)
                        ForEach(CycleTracking.Flow.allCases, id: \.self) { flowChip($0) }
                    }
                    if fromHealth {
                        Text("From Apple Health. Change it there.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    }
                }
                ForEach(CycleLog.Area.allCases) { area in
                    section(area.title) {
                        NoopFlowLayout(spacing: NoopSpace.xs) {
                            ForEach(CycleLog.symptoms.filter { $0.area == area }) { symptomChip($0) }
                        }
                    }
                }
                Text("Tap a symptom again to make it stronger: mild, moderate, severe, then off.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xl).padding(.top, NoopSpace.xs)
            .opacity(loaded ? 1 : 0)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "Cycle log", subtitle: Self.dayTitle(day)) { dismiss() } }
        .task { await load() }
        .onDisappear { if dirty { changed() } }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel(title).padding(.horizontal, NoopSpace.xxs)
            VStack(alignment: .leading, spacing: NoopSpace.xs) { content() }
                .padding(NoopSpace.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    // MARK: Bleeding

    /// `flow` nil is "No bleeding".
    private func flowChip(_ flow: CycleTracking.Flow?) -> some View {
        let on: Bool = if let flow { bleeding == .some(.some(flow)) } else { bleeding == nil }
        return NoopChip(title: flow.map(CycleLog.flowName) ?? String(localized: "No bleeding"), isOn: on, size: .medium) {
            guard !fromHealth, !on else { return }
            NoopHaptics.play(.tick)
            bleeding = flow.map { .some($0) }
            dirty = true
            Task {
                if let flow {
                    await repo.setCycleEntry(item: CycleLog.periodItem, day: day, amount: Double(flow.rawValue))
                } else {
                    await repo.removeCycleEntry(item: CycleLog.periodItem, day: day)
                }
            }
        }
        .opacity(fromHealth && !on ? 0.4 : 1)
        .environment(\.noopAccent, NoopAccent(fill: Self.pink))
    }

    // MARK: Symptoms

    private func symptomChip(_ symptom: CycleLog.Symptom) -> some View {
        let level = severity[symptom.id] ?? 0
        return Button {
            let next = (level + 1) % 4
            NoopHaptics.play(next == 0 ? .tick : .add)
            noopWithAnimation(NoopMotion.swap) { severity[symptom.id] = next == 0 ? nil : next }
            dirty = true
            Task {
                if next == 0 {
                    await repo.removeCycleEntry(item: symptom.id, day: day)
                } else {
                    await repo.setCycleEntry(item: symptom.id, day: day, amount: Double(next))
                }
            }
        } label: {
            HStack(spacing: NoopSpace.xs) {
                Text(symptom.name.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).lineLimit(1)
                if level > 0 {
                    HStack(spacing: 3) {
                        ForEach(1...3, id: \.self) { i in
                            Circle().fill(Self.pink.opacity(i <= level ? 1 : 0.25)).frame(width: 5, height: 5)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .foregroundStyle(level > 0 ? Self.pink : NoopHTMLColor.inkSoft)
            .padding(.horizontal, NoopControlSize.small.padding + 2)
            .frame(height: NoopControlSize.small.height)
            .background(level > 0 ? Self.pink.opacity(0.06 + 0.06 * Double(level)) : Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(level > 0 ? Self.pink.opacity(0.30) : Color.white.opacity(0.06), lineWidth: 0.5))
            .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(symptom.name.noopLocalized)
        .accessibilityValue(level > 0 ? CycleLog.severityName(level) : String(localized: "Off"))
        .accessibilityHint(String(localized: "Tap for stronger"))
        .accessibilityAddTraits(level > 0 ? .isSelected : [])
    }

    // MARK: Data

    private func load() async {
        let rows = await repo.cycleRows(from: day, to: day)
        let period = rows.filter { $0.item == CycleLog.periodItem }
        let own = period.first { $0.source != LogBook.Source.health.rawValue }
        let shown = own ?? period.first
        bleeding = shown.map { row -> CycleTracking.Flow? in CycleLog.flow(row) }
        fromHealth = own == nil && shown != nil
        severity = Dictionary(rows.filter { $0.unit == CycleLog.severityUnit }
            .compactMap { row in row.amount.map { (row.item, min(3, max(1, Int($0.rounded())))) } },
                              uniquingKeysWith: { a, _ in a })
        withAnimation(NoopMotion.fade) { loaded = true }
    }

    /// "Today", "Yesterday" or the date.
    static func dayTitle(_ day: String) -> String {
        let today = Repository.localDayKey(Date())
        if day == today { return String(localized: "Today") }
        if day == CyclePhaseEngine.shiftDay(today, by: -1) { return String(localized: "Yesterday") }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: day) else { return day }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
