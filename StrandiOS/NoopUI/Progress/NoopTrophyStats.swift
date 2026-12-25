#if os(iOS)
import SwiftUI
import StrandFitness

/// The hidden Trophy stats page (plan E4, §9.6), five taps on the trophy count of All trophies: whether trophies help,
/// read from the wearer's own data on this iPhone. Nothing leaves it; a tester may send a screenshot. It is read
/// once when it opens, off the main thread for the weekly table.
struct NoopTrophyStats: View {
    @State private var stats: Stats?

    struct Stats: Equatable {
        var start: Date?
        /// Weekly averages: the 4 weeks before trophies started, weeks 1–4 and weeks 5–12.
        var before: ProgressStats.Average?
        var early: ProgressStats.Average?
        var later: ProgressStats.Average?
        /// Worn days in weeks 1, 2, 4, 8 and 12; nil for a week not over yet.
        var retention: [Int?] = []
        /// Trophy tiers earned in each week since the start, week 1 first.
        var byWeek: [Int] = []
        var chestsEarned = 0
        var chestsOpened = 0
        var opened7 = 0
        var opened30 = 0
        var openedSince = 0
        var streak = 0
        var best = 0
        var freezesHeld = 0
        var backAtIt = false
        var cardOn = true
    }

    static let retentionWeeks = [1, 2, 4, 8, 12]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.sectionGap) {
                if let stats {
                    content(stats)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, NoopSpace.xl)
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopPageSheetHeader("Trophy stats")
        .background(NoopCanvasFill())
        .task { stats = await Self.read() }
    }

    @ViewBuilder private func content(_ s: Stats) -> some View {
        Text(s.start.map { String(localized: "Trophies started \($0.formatted(date: .abbreviated, time: .omitted)). Read on this iPhone only.") }
             ?? String(localized: "Trophies have not started on this iPhone yet."))
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
        if s.start != nil {
            section("Habits, a week on average") { habits(s) }
            section("Worn days in week") {
                row(Self.retentionWeeks.map { String(localized: "W\($0)") }, s.retention.map { $0.map { String($0) } ?? "–" })
            }
            if !s.byWeek.isEmpty {
                section("Trophies by week") {
                    row(s.byWeek.indices.map { String(localized: "W\($0 + 1)") }, s.byWeek.map { String($0) })
                }
            }
        }
        section("Since trophies started") {
            line("Chests earned", "\(s.chestsEarned)")
            line("Chests opened", "\(s.chestsOpened)")
            line("Days Aura was opened", "\(s.openedSince)")
            line("Opened, last 7 days", "\(s.opened7)")
            line("Opened, last 30 days", "\(s.opened30)")
        }
        section("Streak") {
            line("Now", "\(s.streak)")
            line("Best", "\(s.best)")
            line("Days a freeze held", "\(s.freezesHeld)")
            line("Back at It", s.backAtIt ? String(localized: "Earned") : "–")
            line("Progress card on Today", s.cardOn ? String(localized: "On") : String(localized: "Removed"))
        }
    }

    private func habits(_ s: Stats) -> some View {
        let periods = [s.before, s.early, s.later]
        func means(_ value: (ProgressStats.Average) -> Double?) -> [String] {
            periods.map { a in a.flatMap(value).map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "–" }
        }
        return VStack(spacing: NoopSpace.xs) {
            row(["", String(localized: "4 wk before"), String(localized: "Wk 1–4"), String(localized: "Wk 5–12")],
                ["", "\(s.before?.weeks ?? 0)", "\(s.early?.weeks ?? 0)", "\(s.later?.weeks ?? 0)"], header: true)
            row([String(localized: "Nights of 7 h")] + means { $0.nights })
            row([String(localized: "Worn days")] + means { $0.worn })
            row([String(localized: "Sessions")] + means { $0.sessions })
            row([String(localized: "Rest days")] + means { $0.rest })
            row([String(localized: "Bedtime spread, min")] + means { $0.bedtimeSpread })
            row([String(localized: "Green days")] + means { $0.green })
            row([String(localized: "Strain 14+ days")] + means { $0.bigDays })
            row([String(localized: "Sessions on red days")] + means { $0.redSessions })
        }
    }

    // MARK: Parts

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(title)
            VStack(alignment: .leading, spacing: NoopSpace.xs) { content() }
                .padding(NoopSpace.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label.noopLocalized).foregroundStyle(NoopHTMLColor.copy)
            Spacer()
            Text(verbatim: value).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
        }
        .font(NoopHTMLFont.sans(NoopType.footnote))
    }

    /// One row of a small table: a first column of labels, then equal value columns; or a label row over the values.
    private func row(_ first: [String], _ second: [String]? = nil, header: Bool = false) -> some View {
        VStack(spacing: NoopSpace.xxs) {
            cells(first, faint: second != nil || header)
            if let second { cells(second, faint: header) }
        }
    }

    private func cells(_ values: [String], faint: Bool) -> some View {
        HStack(spacing: NoopSpace.xxs) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                Text(verbatim: v)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: faint ? .regular : .semibold))
                    .foregroundStyle(faint ? NoopHTMLColor.faint : NoopHTMLColor.ink).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: i == 0 && values.count == 4 ? .leading : .trailing)
                    .layoutPriority(i == 0 && values.count == 4 ? 1 : 0)
            }
        }
    }

    // MARK: Reading

    @MainActor static func read(now: Date = Date()) async -> Stats {
        let p = NoopProgressStore.shared, goals = NoopGoalsStore.shared, cal = NoopGoalsStore.cal
        var s = Stats()
        let start = goals.chests.first { $0.id == ProgressRules.welcomeChestId }?.earnedAt
        s.start = start
        s.streak = p.wearRun?.current ?? 0
        s.best = p.wearRun?.best ?? 0
        s.freezesHeld = p.wearRun?.frozen.count ?? 0
        s.backAtIt = p.awarded[TrophyCatalog.backAtIt.awardId(tier: 1)] != nil
        s.cardOn = UserDefaults.standard.string(forKey: NoopPageLayout.orderKey("today"))?.split(separator: ",").contains("progress") ?? true
        let since = start ?? .distantPast
        let chests = goals.chests.filter { $0.earnedAt >= since }
        s.chestsEarned = chests.count
        s.chestsOpened = chests.filter { $0.openedAt != nil }.count
        let opened = NoopProgressStore.openedDays
        func openedIn(_ days: Int) -> Int { opened.filter { now.timeIntervalSince($0) < Double(days) * 86_400 }.count }
        s.opened7 = openedIn(7)
        s.opened30 = openedIn(30)
        s.openedSince = opened.filter { $0 >= cal.startOfDay(for: since) }.count
        guard let start, let first = cal.dateInterval(of: .weekOfYear, for: start)?.start else { return s }

        let awards = Array(p.awarded.values)
        for k in 0..<12 {
            guard let from = cal.date(byAdding: .weekOfYear, value: k, to: first), from <= now,
                  let to = cal.date(byAdding: .weekOfYear, value: 1, to: from) else { break }
            s.byWeek.append(awards.filter { $0 >= from && $0 < to }.count)
        }
        guard let sources = p.sources else { return s }
        let worn = WearDays.shared.history.filter { $0.day == .worn }.map(\.date)
        let weeks = await Task.detached(priority: .utility) {
            ProgressStats.weeks(sources, worn: worn, start: start, now: now, calendar: cal)
        }.value
        s.before = ProgressStats.average(weeks, start: start, from: -4, to: 0, calendar: cal)
        s.early = ProgressStats.average(weeks, start: start, from: 0, to: 4, calendar: cal)
        s.later = ProgressStats.average(weeks, start: start, from: 4, to: 12, calendar: cal)
        s.retention = retentionWeeks.map { ProgressStats.week(weeks, start: start, number: $0, calendar: cal)?.worn }
        return s
    }
}
#endif
