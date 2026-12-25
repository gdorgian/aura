#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober: looking back (23 Dec 2026)
//
// The wearer's question: "What makes it hard?" One sentence on top says the most useful thing found, or how much is still
// missing. Then the quarter as a field of days, the hours as 24 bars, what set it off, what helped, and the nights and
// stress beside it. It says "followed" and "on days with", never "because".

enum NoopSoberLookBackText {
    static func headline(_ moments: [SoberMoment], _ learned: SoberHours.Learned?) -> String {
        if let w = learned?.all { return NoopSoberText.hours(.init(start: w.start, source: .learned(w))) }
        if learned?.wentBack == true { return String(localized: "Your urges no longer gather in one part of the day.") }
        if moments.count < SoberHours.needed { return String(localized: "Not enough yet: \(moments.count) of \(SoberHours.needed) urges.") }
        return String(localized: "No part of the day stands out.")
    }
}

struct NoopSoberLookBackSheet: View {
    let title: String
    let tint: Color
    let started: Int
    let moments: [SoberMoment]
    let learned: SoberHours.Learned?
    let counter: DetoxLog.State?
    let comparison: DetoxLog.Comparison?
    @Environment(Repository.self) private var repo
    /// Worked out once as the sheet opens.
    @State private var found: Found?

    private struct Found {
        var cells: [NoopSoberQuarter.Cell]
        var hours: [Int]
        var triggers: [(title: String, count: Int)]
        var helped: [(title: String, count: Int)]
        var short: SoberLookBack.ShortNights?
        var stress: (with: Double, without: Double)?
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(verbatim: title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(tint)
                    Text(verbatim: NoopSoberLookBackText.headline(moments, learned))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, NoopSpace.xs)
                if let found {
                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        NoopSectionLabel("The last 13 weeks", color: NoopHTMLColor.copy)
                        NoopSoberQuarter(cells: found.cells, tint: tint)
                    }
                    .noopSoberCard()
                    if !moments.isEmpty {
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopSectionLabel("Hour by hour", color: NoopHTMLColor.copy)
                            NoopSoberHourBars(counts: found.hours, window: learned?.all, tint: tint)
                            if let day = learned?.weekday, let end = learned?.weekend {
                                note(String(localized: "Weekdays from \(NoopSoberText.hour(day.start)), weekends from \(NoopSoberText.hour(end.start))."))
                            }
                        }
                        .noopSoberCard()
                    }
                    counts("What set it off", found.triggers)
                    counts("What you did when it passed", found.helped)
                    beside(found)
                }
                if let counter, let comparison { NoopSoberBodyCard(counter: counter, comparison: comparison) }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopPageSheetHeader("Looking back")
        .background(NoopCanvasFill())
        .task { await read() }
    }

    private func read() async {
        let back = SoberLookBack(moments: moments)
        let day: (Int) -> String = { NoopCycleDay.day(for: Date(timeIntervalSince1970: TimeInterval($0))) }
        var next = Found(cells: NoopSoberQuarter.cells(marks: back.marks(day: day), started: started), hours: back.hours(),
                         triggers: back.triggers.map { ($0.trigger.title, $0.count) }, helped: back.helped.map { ($0.help.title, $0.count) })
        if moments.count >= SoberLookBack.nightsNeeded {
            if NoopSoberDemo.state != nil {
                next.short = .init(with: 8, days: 12, without: 9, others: 60)
                next.stress = (with: 1.7, without: 1.2)
            } else {
                let asleep = Dictionary(repo.days.suffix(SoberLookBack.days + 2).compactMap { d in d.totalSleepMin.map { (d.day, $0) } }, uniquingKeysWith: { a, _ in a })
                next.short = back.shortNights(asleep: asleep, since: day(started), day: day)
                let stress = await repo.series(key: "stress", source: "my-whoop", days: SoberLookBack.days)
                next.stress = back.daily(Dictionary(stress.map { ($0.day, $0.value) }, uniquingKeysWith: { a, _ in a }), since: day(started), day: day)
            }
        }
        found = next
    }

    @ViewBuilder private func counts(_ label: String, _ rows: [(title: String, count: Int)]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel(label, color: NoopHTMLColor.copy)
                ForEach(rows, id: \.title) { row in
                    HStack(spacing: NoopSpace.s) {
                        Text(row.title.noopLocalized).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: NoopSpace.xs)
                        Text(verbatim: String(row.count)).monospacedDigit()
                    }
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .frame(minHeight: 32)
                    .accessibilityElement(children: .combine)
                }
            }
            .noopSoberCard()
        }
    }

    @ViewBuilder private func beside(_ found: Found) -> some View {
        if found.short != nil || found.stress != nil {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSectionLabel("Beside your nights and stress", color: NoopHTMLColor.copy)
                if let s = found.short {
                    line(String(localized: "Nights under 6 hours came before \(s.with) of \(s.days) days with an urge, and \(s.without) of \(s.others) without."))
                }
                if let s = found.stress {
                    line(String(localized: "Average stress, from 0 to 3: \(stress(s.with)) on days with an urge, \(stress(s.without)) on the others."))
                }
                note(String(localized: "Seen together. It does not say which came from which."))
            }
            .noopSoberCard()
        }
    }

    /// "1.7 (Medium)", cut and named as on the Stress page.
    private func stress(_ level: Double) -> String {
        NoopStressPalette.shown(level).formatted(.number.precision(.fractionLength(1))) + " (" + NoopStressPalette.name(level).noopLocalized + ")"
    }

    private func line(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Thirteen weeks of days, a column a week. Each kind of day has its own shape as well as its own light, so it reads
/// without colour: a dot, a ring, a ring with a dot, a full disc.
struct NoopSoberQuarter: View {
    enum Cell: Equatable { case none, free, urge, noted, slip }
    /// Column by column, the oldest week first.
    let cells: [Cell]
    let tint: Color

    static func cells(marks: [String: SoberLookBack.Mark], started: Int, now: Date = Date(), calendar: Calendar = .current) -> [Cell] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let first = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(started))), today = Repository.localDayKey(now)
        return (0..<SoberLookBack.days).map { i in
            guard let date = calendar.date(byAdding: .day, value: i - (SoberLookBack.days - 7), to: week) else { return .none }
            let key = Repository.localDayKey(date)
            switch marks[key] {
            case .slip?: return .slip
            case .noted?: return .noted
            case .urge?: return .urge
            case nil: return key >= first && key <= today ? .free : .none
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Canvas { ctx, size in
                let side = min(size.width / 13, size.height / 7)
                for (i, cell) in cells.enumerated() {
                    Self.draw(cell, in: CGRect(x: CGFloat(i / 7) * size.width / 13, y: CGFloat(i % 7) * side, width: size.width / 13, height: side), tint: tint, ctx)
                }
            }
            .aspectRatio(13.0 / 7, contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: spoken))
            NoopFlowLayout(spacing: NoopSpace.s) {
                legend("Free", .free)
                legend("Urge", .urge)
                legend("Noted", .noted)
                legend("Slip", .slip)
            }
            .accessibilityHidden(true)
        }
    }

    private var spoken: String {
        func days(_ kind: Cell) -> Int { cells.filter { $0 == kind }.count }
        return String(localized: "Days in the last 13 weeks. With an urge: \(days(.urge)). Noted: \(days(.noted)). Slips: \(days(.slip)).")
    }

    private func legend(_ title: String, _ cell: Cell) -> some View {
        HStack(spacing: NoopSpace.xxs) {
            Canvas { ctx, size in Self.draw(cell, in: CGRect(origin: .zero, size: size), tint: tint, ctx) }.frame(width: 20, height: 20)
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private static func draw(_ cell: Cell, in rect: CGRect, tint: Color, _ ctx: GraphicsContext) {
        let side = min(rect.width, rect.height)
        func disc(_ part: CGFloat) -> Path {
            let d = side * part
            return Path(ellipseIn: CGRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d))
        }
        switch cell {
        case .none: ctx.fill(disc(0.12), with: .color(.white.opacity(0.12)))
        case .free: ctx.fill(disc(0.3), with: .color(tint.opacity(0.55)))
        case .urge: ctx.stroke(disc(0.52), with: .color(tint), lineWidth: max(1.5, side * 0.09))
        case .noted:
            ctx.stroke(disc(0.6), with: .color(.white.opacity(0.9)), lineWidth: max(1.5, side * 0.09))
            ctx.fill(disc(0.24), with: .color(.white.opacity(0.9)))
        case .slip: ctx.fill(disc(0.68), with: .color(.white.opacity(0.9)))
        }
    }
}

/// Twenty-four bars, the hard hours lit.
struct NoopSoberHourBars: View {
    let counts: [Int]
    let window: SoberHours.Window?
    let tint: Color

    var body: some View {
        let most = max(1, counts.max() ?? 1)
        VStack(spacing: NoopSpace.xxs) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<24, id: \.self) { h in
                    let lit = window.map { (h - $0.start + 24) % 24 < SoberHours.length } ?? true
                    Capsule().fill(counts[h] == 0 ? Color.white.opacity(0.1) : tint.opacity(lit ? 1 : 0.4))
                        .frame(height: 4 + 68 * CGFloat(counts[h]) / CGFloat(most))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 72, alignment: .bottom)
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text(verbatim: NoopSoberText.hour(h)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    private var spoken: String {
        let busiest = counts.indices.max { counts[$0] < counts[$1] } ?? 0
        return String(localized: "Most urges begin around \(NoopSoberText.hour(busiest)).")
    }
}
#endif
