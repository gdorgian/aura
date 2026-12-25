#if os(iOS)
import SwiftUI

/// The bar on Today: how much of the year's number is lit, drawn on the calendar, so a light past today means ahead.
struct NoopYearBarCard: View {
    let open: (NoopYearBarOpen) -> Void
    private let store = NoopYearBarStore.shared
    @Environment(Repository.self) private var repo
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit

    var body: some View {
        let card = store.card
        // One view owns the read whatever the card shows.
        VStack(spacing: 0) {
            if card != .none, let year = store.shownRecord?.year {
                content(card, year: year)
            }
        }
        .noopFrontTask(id: store.token(repo)) {
            // The way back in says nothing of the days; its tap reads them.
            if store.card != .invite { await store.load(repo) }
        }
    }

    private func content(_ card: NoopYearBarStore.Card, year: Int) -> some View {
        let record = store.shownRecord, standing = store.shownRead?.standing
        let words = Words(card, year: year, record: record, standing: standing, over: store.shownRead.map { $0.today.month == 12 && $0.today.day == 31 } ?? false)
        // Just locked, the line waits whole under the sheet and draws back to what is lit once it is seen.
        let whole = store.justLocked, share = whole ? 1 : words.share
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                HStack(spacing: NoopSpace.xs) {
                    NoopSectionLabel(String(localized: "Your \(NoopYearBarText.year(year))"), color: NoopHTMLColor.ink)
                    Spacer(minLength: NoopSpace.xs)
                    if let note = words.note {
                        Text(verbatim: note).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(words.good ? Color(hex: 0x86E3BC) : NoopHTMLColor.inkSoft)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }
                    if words.opens != nil { NoopChevron(color: NoopHTMLColor.inkSoft) }
                }
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    if let figure = words.figure {
                        Text(verbatim: figure).font(NoopHTMLFont.outfit200(NoopType.title1)).monospacedDigit()
                            .contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(verbatim: words.line)
                        .font(words.figure == nil ? NoopHTMLFont.outfit(NoopType.title3) : NoopHTMLFont.sans(NoopType.footnote))
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minHeight: 44)
            }
            .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.cardPadding)
            .padding(.bottom, NoopSpace.xs)
            .frame(maxWidth: .infinity, minHeight: 87, alignment: .topLeading)
            .background { wash(top: true, lit: card == .reached) }
            .overlay(alignment: .bottom) {
                if card == .reached { NoopYearSun(radius: 30, water: false).padding(.trailing, NoopSpace.xxl).frame(maxWidth: .infinity, alignment: .trailing) }
            }
            .overlay(alignment: .bottom) {
                NoopYearLine(share: share, tip: !whole && words.hasTip, track: 0.35)
                    // A new night moves the light on by one.
                    .noopAnimation(NoopMotion.driftLonger, value: share)
                    .offset(y: 18)
            }
            // The light lies over the dark below it.
            .zIndex(1)
            Group {
                if let under = words.under {
                    Text(verbatim: under).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    NoopYearMonths(gone: store.shownRead?.today.month ?? 1)
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, NoopSpace.m)
            .frame(maxWidth: .infinity, minHeight: 53, alignment: .top)
            .background { wash(top: false, lit: false) }
        }
        .foregroundStyle(NoopHTMLColor.ink)
        // The dawn inside the card, cut to the theme's own corners; the surface under it is the theme's.
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .modifier(NoopStackSurface(tint: NoopHTMLColor.warm))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: words.spoken))
        .noopPressableCard(if: words.opens != nil) { if let opens = words.opens { open(opens) } }
    }

    private var radius: CGFloat { outline ? kit.map { CGFloat($0.card.corner) } ?? 26 : glow != nil ? NoopGlowSurface.radius : 24 }

    /// A warm light from the left above the bar, dusk below it. On Glow and Outline it is a breath of it, so their own
    /// light and rim stay what is seen.
    private func wash(top: Bool, lit: Bool) -> some View {
        let strength = glow == nil ? 1.0 : kit?.dotted == true ? 0 : 0.35
        return ZStack {
            if top {
                LinearGradient(colors: [Color(hex: 0x3A4568).opacity(0.35 * strength), Color(hex: 0x7A5C68).opacity(0.55 * strength)], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color(hex: 0xE9A565).opacity((lit ? 0.55 : 0.38) * strength), .clear],
                               center: UnitPoint(x: lit ? 0.85 : 0.12, y: 1), startRadius: 0, endRadius: lit ? 220 : 150)
            } else {
                Color(hex: 0x141833).opacity(0.62 * strength)
            }
        }
    }

    /// What each state of the card says.
    private struct Words {
        var figure: String?
        var line = ""
        /// At the top right: the pace.
        var note: String?
        var good = false
        /// In place of the months.
        var under: String?
        var share = 0.0
        var hasTip = true
        var opens: NoopYearBarOpen?

        init(_ card: NoopYearBarStore.Card, year: Int, record: YearBarRecord?, standing: NoopYearBarRead.Standing?, over: Bool) {
            let goal = record?.goal ?? .fullNights, limit = record?.limit ?? YearBarLimit()
            let day = standing?.numberDay.map { NoopYearBarText.date($0) }
            switch card {
            case .none: break
            case .invite:
                line = String(localized: "Your bar is still open.")
                under = String(localized: "Pick one thing to hold on to. It takes a minute.")
                hasTip = false
                opens = .main(.january)
            case .waiting:
                figure = "—"
                line = record?.bar.map { NoopYearBarText.of(goal, limit, $0) } ?? NoopYearBarText.name(goal, limit)
                hasTip = false
            case .week:
                let week = standing?.weekCount ?? 0, bar = record?.weekly ?? 1
                figure = NoopYearBarText.plain(Double(week))
                line = String(localized: "of \(bar) this week. \(NoopYearBarText.name(goal, limit))")
                under = day.map { String(localized: "Your number arrives on \($0)") }
                share = min(1, Double(week) / Double(max(1, bar)))
            case .direction:
                line = NoopYearBarText.direction(goal)
                under = day.map { String(localized: "Your number arrives on \($0)") }
                hasTip = false
            case .number:
                line = String(localized: "Your number is here.")
                under = String(localized: "Set your bar for the rest of the year.")
                hasTip = false
                opens = .main(.number)
            case .checkIn:
                let month = standing?.checkIn
                line = String(localized: "\(NoopYearBarText.month((month?.month ?? 1) - 1).noopCapitalizedFirst) is complete.")
                under = month.map { String(localized: "\(NoopYearBarText.amount(goal, limit, $0.monthCount)). See how your year is going.") }
                share = Self.share(standing, record)
                opens = .month
            case .year, .reached:
                let bar = record?.bar ?? 0
                figure = NoopYearBarText.value(goal, standing?.count ?? 0)
                line = NoopYearBarText.of(goal, limit, bar)
                share = Self.share(standing, record)
                opens = .month
                if card == .reached {
                    note = String(localized: "You got there")
                    good = true
                    hasTip = false
                } else if over {
                    // The last day shows the number the year came to, and no pace.
                } else if let ahead = standing?.ahead, ahead > 0 {
                    note = String(localized: "\(NoopYearBarText.value(goal, Double(ahead))) ahead")
                    good = true
                } else if let standing, standing.ahead == 0 {
                    note = String(localized: "On an even pace")
                } else if let standing {
                    // Behind says only what the rest asks.
                    note = NoopYearBarText.perWeek(goal, standing.weekly)
                }
            }
        }

        private static func share(_ standing: NoopYearBarRead.Standing?, _ record: YearBarRecord?) -> Double {
            guard let bar = record?.bar, bar > 0 else { return 0 }
            return min(1, (standing?.count ?? 0) / bar)
        }

        var spoken: String { [figure, line, note, under].compactMap { $0 }.joined(separator: ", ") }
    }
}

/// What the card, or January, opens.
enum NoopYearBarOpen: Hashable, Identifiable {
    case main(NoopYearBarSheet.Purpose)
    /// The check-in, or this month so far.
    case month
    var id: Self { self }
}

/// The sheet behind either, from what the store holds now.
struct NoopYearBarHost: View {
    let open: NoopYearBarOpen
    /// Another of them in its place.
    let next: (NoopYearBarOpen) -> Void
    let close: () -> Void
    @State private var read = NoopYearBarStore.shared.shownRead
    @State private var record = NoopYearBarStore.shared.shownRecord

    var body: some View {
        switch open {
        case .main(let purpose):
            Group {
                if let read { NoopYearBarSheet(purpose: purpose, read: read, start: NoopYearBarDemo.step, close: close) }
            }
            .noopSheet()
        case .month:
            Group {
                if let record, let goal = record.goal, let bar = record.bar, let month = read?.standing?.checkIn ?? read?.standing?.soFar {
                    NoopYearBarCheckIn(goal: goal, limit: record.limit, bar: bar, month: month, move: { next(.main(.move($0))) }, close: close)
                }
            }
            .noopFloatingSheet(height: 600, key: "year-month")
        }
    }
}
#endif
