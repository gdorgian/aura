#if os(iOS)
import SwiftUI

/// This week's training at a glance: one column a day, weights in green beneath cardio and sports in blue,
/// so the two read as one week rather than two competing ones. The total and how it compares with last
/// week sit above; the split in time sits below. A routine planned for a day still to come (Fitness › plan)
/// stands as a dashed column of a usual session's length, so the week reads as done and still to do.
struct NoopFitnessWeekMixCard: View {
    let week: [NoopFitnessSnapshot.WeekDay]
    /// Every session in the history, for last week's total.
    let history: [NoopFitnessSession]
    let now: Date
    @Environment(Repository.self) private var repo
    @Environment(NoopFitnessSettings.self) private var fitness

    @State private var grown = false
    @Environment(\.noopKit) private var kit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func minutes(_ sessions: [NoopFitnessSession], _ kind: NoopFitnessSession.Kind) -> Double {
        sessions.filter { $0.kind == kind }.reduce(0) { $0 + $1.durationS } / 60
    }

    private var strength: Double { week.reduce(0) { $0 + minutes($1.sessions, .strength) } }
    private var cardio: Double { week.reduce(0) { $0 + minutes($1.sessions, .cardio) } }
    private var sessionCount: Int { week.reduce(0) { $0 + $1.sessions.count } }

    /// A usual strength session's minutes: the median of the last ten, else three quarters of an hour.
    private var usualSession: Double {
        let recent = history.filter { $0.kind == .strength && $0.durationS > 0 }.sorted { $0.start > $1.start }
            .prefix(10).map { $0.durationS / 60 }.sorted()
        return recent.isEmpty ? 45 : recent[recent.count / 2]
    }

    /// Routines planned for a day not yet past, on which no weights have been done.
    private func planned(_ day: NoopFitnessSnapshot.WeekDay) -> [NoopFitnessSettings.Plan] {
        guard day.date >= Calendar.current.startOfDay(for: now) || isToday(day) else { return [] }
        guard minutes(day.sessions, .strength) == 0 else { return [] }
        return fitness.plans(on: day.date)
    }

    private func isToday(_ day: NoopFitnessSnapshot.WeekDay) -> Bool {
        Calendar.current.isDate(day.date, inSameDayAs: NoopCycleDay.Nights(repo.sleeps).dayStart(for: now))
    }

    private var plannedCount: Int { week.reduce(0) { $0 + planned($1).count } }

    /// Last week's whole total, or nil before there is any history from before this week.
    private var lastWeek: Double? {
        guard let monday = week.first?.date,
              let start = Calendar.current.date(byAdding: .day, value: -7, to: monday),
              history.contains(where: { $0.start < monday }) else { return nil }
        return history.filter { $0.start >= start && $0.start < monday }.reduce(0) { $0 + $1.durationS } / 60
    }

    var body: some View {
        let total = strength + cardio
        let peak = max(30, week.map { minutes($0.sessions, .strength) + minutes($0.sessions, .cardio) }.max() ?? 0,
                       plannedCount > 0 ? usualSession : 0)
        VStack(alignment: .leading, spacing: 16) {
            // The total and last week's pill share a line when both fit; else the pill goes under the total.
            // Squeezed beside it, a spaced translation wrapped the total ("1 Std. 31 / Min.", Duo review 17 Dec 2026).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    weekTotal(total)
                    Spacer()
                    lastWeekPill(total)
                }
                VStack(alignment: .leading, spacing: 10) {
                    weekTotal(total)
                    lastWeekPill(total)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(week.enumerated()), id: \.element.id) { i, day in
                    column(day, peak: peak, index: i)
                }
            }
            .frame(height: 112)

            HStack(spacing: 16) {
                legend(kit?.sand == nil ? NoopHTMLColor.volt : Color(hex: Self.weights.from), "Weights", strength)
                legend(kit?.sand == nil ? NoopHTMLColor.blueLight : Color(hex: Self.sports.from), "Cardio and sports", cardio)
                Spacer(minLength: 0)
            }
            if let next = week.lazy.compactMap({ d in self.planned(d).first.map { (d, $0) } }).first {
                HStack(spacing: 6) {
                    Capsule().strokeBorder(NoopHTMLColor.volt.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
                        .frame(width: 7, height: 12)
                    Text((isToday(next.0) ? String(localized: "Planned today: \(next.1.routineName)")
                          : String(localized: "Next: \(next.1.routineName), \(next.0.date.formatted(.dateTime.weekday(.wide)))"))
                         + (plannedCount > 1 ? String(localized: " · \(plannedCount) planned") : ""))
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
        }
        .padding(16)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .onAppear {
            guard !grown else { return }
            if reduceMotion { grown = true } else { withAnimation(.spring(response: 0.7, dampingFraction: 0.82).delay(0.1)) { grown = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week, \(Self.duration(total)): weights \(Self.duration(strength)), cardio and sports \(Self.duration(cardio))."
                            + (plannedCount > 0 ? String(localized: " \(plannedCount) planned still to do.") : ""))
        .padding(.bottom, 22)
    }

    private func weekTotal(_ total: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(total > 0 ? Self.duration(total) : "Nothing yet")
                .noopCardFont(total > 0 ? .outfit(NoopType.title2, weight: .light) : .title(NoopType.title2, weight: .light)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink))
                .monospacedDigit().contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
                .noopInGlow { weekFigure(total) }
            Text(subtitle(total))
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    @ViewBuilder private func weekFigure(_ total: Double) -> some View {
        if total > 0 { NoopDotFigure(text: Self.duration(total), pitch: 5).foregroundStyle(NoopHTMLColor.ink) } else {
            Text("Nothing yet").noopCardFont(.title(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
        }
    }

    @ViewBuilder
    private func lastWeekPill(_ total: Double) -> some View {
        if let last = lastWeek, last > 0 {
            // Last week's total stays quiet until this week passes it; then it is a small win.
            let ahead = total > last
            HStack(spacing: 4) {
                if ahead { Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold)) }
                Text(ahead ? "Past last week's \(Self.duration(last))" : "Last week \(Self.duration(last))")
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(ahead ? NoopHTMLColor.green : NoopHTMLColor.copy)
            .padding(.horizontal, 10).frame(height: 28)
            .background((ahead ? NoopHTMLColor.green : Color.white).opacity(0.08), in: Capsule())
        }
    }

    /// Two blues in sand: both are strain.
    private static let weights = NoopSandRamp(0x74B6E0, 0x4C80D0), sports = NoopSandRamp(0xC4DEF2, 0xA9CDEB)

    private func column(_ day: NoopFitnessSnapshot.WeekDay, peak: Double, index: Int) -> some View {
        let s = minutes(day.sessions, .strength), c = minutes(day.sessions, .cardio)
        // The day still open, which after midnight is yesterday's date until you sleep (`NoopCycleDay`).
        let today = Calendar.current.isDate(day.date, inSameDayAs: NoopCycleDay.Nights(repo.sleeps).dayStart(for: now))
        let future = day.date > now && !today
        let height: CGFloat = 86
        let plans = planned(day)
        return VStack(spacing: 7) {
            ZStack(alignment: .bottom) {
                if kit?.sand == nil { NoopBarFill(Color.white.opacity(future ? 0.025 : 0.05)).frame(width: 14, height: height) }
                if !plans.isEmpty {
                    // A planned routine: an outline of a usual session's length, to be filled by doing it.
                    RoundedRectangle(cornerRadius: kit?.sand == nil ? 7 : 3).strokeBorder(kit?.sand == nil ? NoopHTMLColor.volt.opacity(0.7) : .white.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
                        .frame(width: kit?.sand == nil ? 14 : 32, height: max(10, height * CGFloat(min(1, usualSession * Double(plans.count) / peak))))
                        .opacity(grown ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.4).delay(0.3 + Double(index) * 0.04), value: grown)
                }
                if kit?.sand != nil {
                    VStack(spacing: 2) {
                        NoopKitColumn(ramp: Self.sports, width: 32, height: height * CGFloat(c / peak), seed: 80 + index)
                        NoopKitColumn(ramp: Self.weights, width: 32, height: height * CGFloat(s / peak), seed: 90 + index)
                        Rectangle().fill(.white.opacity(0.35)).frame(width: 32, height: 1)
                    }
                } else if s + c > 0 {
                    VStack(spacing: 2) {
                        if c > 0 {
                            NoopBarFill(NoopHTMLColor.blueLight.gradient, flat: NoopHTMLColor.blueLight)
                                .frame(width: 14, height: max(6, height * CGFloat(c / peak)))
                        }
                        if s > 0 {
                            NoopBarFill(NoopHTMLColor.volt.gradient, flat: NoopHTMLColor.volt)
                                .frame(width: 14, height: max(6, height * CGFloat(s / peak)))
                        }
                    }
                    .scaleEffect(x: 1, y: grown ? 1 : 0.02, anchor: .bottom)
                    .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8).delay(Double(index) * 0.04), value: grown)
                }
            }
            .frame(height: height, alignment: .bottom)
            Text(NoopWeekdayText.initial(of: day.date))
                .noopCardFont(.sans(NoopType.eyebrow, weight: today ? .bold : .medium))
                .foregroundStyle(NoopOutlineInk(today ? NoopHTMLColor.ink : NoopHTMLColor.muted, today ? NoopHTMLColor.ink : NoopHTMLColor.copy))
        }
        .frame(maxWidth: .infinity)
    }

    private func subtitle(_ total: Double) -> String {
        let done = total > 0 ? String(localized: "\(sessionCount) sessions this week") : nil
        let left = plannedCount > 0 ? String(localized: "\(plannedCount) planned") : nil
        switch (done, left) {
        case let (d?, _?): return d
        case let (d?, nil): return d
        case let (nil, l?): return String(localized: "Nothing yet · \(l)")
        default: return String(localized: "The week fills in as you train")
        }
    }

    private func legend(_ color: Color, _ title: String, _ minutes: Double) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            Text(minutes > 0 ? Self.duration(minutes) : "—").noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
        }
    }

    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes)   // whole minutes, as every other duration in Fitness
        return NoopDurationText.short(minutes: m, padMinutes: true)
    }
}
#endif
