import SwiftUI
import Charts
import StrandAnalytics
import WhoopStore

// MARK: - One logged thing over time
//
// How often it happens first, then the weeks as bars, then its usual time and length. It never averages from a
// few logs, and says when the logs behind a figure are missing.

struct NoopHabitSheet: View {
    let item: LogItem

    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var stats: HabitStats.Summary?

    /// Things with their own page or a value of their own keep that; this one is for how often something happens.
    static func covers(_ id: String) -> Bool {
        !["water", FoodLog.item, FastLog.item, "weight", "mood", FeltEnergy.item].contains(id)
            && !LogCatalog.automatic.contains(id) && !Tally.isTally(id) && !CycleLog.isCycleItem(id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if let stats {
                    if stats.total == 0 {
                        Text("Nothing logged in the last 12 weeks. Log it with + and it shows here.")
                            .font(NoopHTMLFont.sans(NoopType.subhead))
                            .foregroundStyle(NoopHTMLColor.copy)
                    } else {
                        headline(stats)
                        chart(stats)
                        if stats.total >= HabitStats.needed { figures(stats) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xl)
        }
        .noopSheetHeader { NoopSheetHeader(title: item.name) { dismiss() } }
        .background(NoopCanvasFill())
        .environment(\.noopAccent, NoopAccent.of(item.tint))
        .noopFrontTask(id: repo.refreshSeq) { await load() }
    }

    // MARK: Parts

    private func headline(_ s: HabitStats.Summary) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            if let perWeek = s.perWeek {
                // Under once a week, a month reads better than "0.4 times a week".
                let monthly = perWeek < 1
                let value = monthly ? perWeek * 365.25 / 12 / 7 : perWeek
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(value.formatted(.number.precision(.fractionLength(0...1))))
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    Text(monthly ? "times a month" : "times a week")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                }
                Text("\(s.total) logged in the last 12 weeks")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit()
            } else {
                Text("\(s.total) logged so far")
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                Text("Too few to say how often. From \(HabitStats.needed) logs this shows your times a week and usual time.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func chart(_ s: HabitStats.Summary) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(String(localized: "Each week"))
            Chart(s.weeks, id: \.start) { week in
                BarMark(x: .value("Week", week.start), y: .value("Times", week.count), width: .fixed(14))
                    .foregroundStyle(item.tint.opacity(week.start == s.weeks.last?.start ? 1 : 0.65))
                    .cornerRadius(4)
            }
            .chartYScale(domain: 0...max(3, s.weeks.map(\.count).max() ?? 0))
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel().font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                }
            }
            .noopChart(x: Date.self, snap: s.weeks.map(\.start), zoom: false) { start in
                s.weeks.first { $0.start == start }.map {
                    NoopChartReadout(value: "\($0.count)×",
                                     detail: String(localized: "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"))
                }
            }
            .frame(height: 160)
            .padding(NoopSpace.cardPadding)
            .modifier(NoopStackSurface(tint: item.tint, radius: NoopRadius.card))
            .noopChartVoice(String(localized: "Times each week")) {
                NoopChartVoice(title: String(localized: "Times each week"), dated: s.weeks.map { ($0.start, Double($0.count)) }) {
                    Int($0.rounded()).formatted()
                }
            }
        }
    }

    private func figures(_ s: HabitStats.Summary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            figure("Usual time", s.usualMinute.map(NoopLogDisplay.minuteClock),
                   why: s.withTime == 0 ? String(localized: "These logs have no time.")
                       : s.withTime < HabitStats.needed ? String(localized: "\(s.withTime) of these logs have a time. It shows from \(HabitStats.needed).")
                       : String(localized: "No usual time: it happens at many times of day."))
            Divider().overlay(NoopHTMLColor.border)
            figure("Average length", s.averageSeconds.map(LogTimeline.hoursMinutes),
                   why: s.withEnd == 0 ? String(localized: "These logs have no end, so only how often is counted. Add an end on the Timeline to see a length.")
                       : String(localized: "\(s.withEnd) of these logs have an end. It shows from \(HabitStats.needed)."))
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .modifier(NoopStackSurface(tint: item.tint, radius: NoopRadius.card))
    }

    private func figure(_ title: String, _ value: String?, why: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            HStack {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.s)
                Text(value ?? "—")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                    .foregroundStyle(value == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                    .monospacedDigit()
            }
            if value == nil {
                Text(why)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }

    // MARK: Data

    private func load() async {
        // Twice the weeks shown: an older log tells the habit did not start in them.
        let today = NoopCycleDay.date(NoopCycleDay.today(repo)) ?? Calendar.current.startOfDay(for: Date())
        let from = Calendar.current.date(byAdding: .weekOfYear, value: -2 * HabitStats.weeksShown, to: today) ?? today
        let rows = await repo.logEntries(from: Repository.localDayKey(from), to: Repository.localDayKey(today))
        stats = HabitStats.summary(rows.compactMap { entry($0) }, today: today)
    }

    /// Nil for a "no", another item, and an answer Aura filled in by itself.
    private func entry(_ row: LogEntryRow) -> HabitStats.Entry? {
        guard row.item == item.id, row.answer != false, !LogBook.isFilled(row), let day = NoopCycleDay.date(row.day) else { return nil }
        let minute = row.start.map {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval($0)))
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        // "×3" is three times; milligrams and other measures are one.
        let counts = row.unit == "cups" || (row.unit == nil && LogBook.countedItems.contains(row.item))
        return HabitStats.Entry(day: day, minute: minute,
                                seconds: row.start.flatMap { from in row.end.map { $0 - from } }.flatMap { $0 > 0 ? $0 : nil },
                                count: counts ? Int((row.amount ?? 1).rounded()) : 1)
    }
}
