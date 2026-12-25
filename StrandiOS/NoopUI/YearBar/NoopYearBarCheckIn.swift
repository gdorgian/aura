#if os(iOS)
import SwiftUI

/// The month on the bar: what it added, where the year stands, and at a check-in the way to move the bar. On any other
/// day the same sheet shows this month so far.
struct NoopYearBarCheckIn: View {
    let goal: YearBarGoal
    let limit: YearBarLimit
    let bar: Double
    let month: NoopYearBarRead.CheckIn
    /// Opens the page with the heights, up or down.
    let move: (String) -> Void
    let close: () -> Void
    private let store = NoopYearBarStore.shared
    /// The lower bar is picked.
    @State private var lower = false
    /// Where the horizon ends up, for the sky behind.
    @State private var horizon: CGFloat = 300

    private var reached: Bool { month.count >= bar }

    var body: some View {
        VStack(spacing: 0) {
            NoopSheetHeader(title: NoopYearBarText.month(month.month - 1).noopCapitalizedFirst, close: close) { EmptyView() }
            VStack(spacing: 6) {
                Text(verbatim: headline).font(NoopHTMLFont.outfit(NoopType.title3)).accessibilityAddTraits(.isHeader)
                Text(verbatim: standing).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                if month.missing > 0 {
                    Text("\(month.missing) nights not recorded").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, NoopSpace.m)
            chart.padding(.top, NoopSpace.xxl + NoopSpace.s)
            Color.clear.frame(height: 1)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("year-month")).midY.rounded() } action: { horizon = $0 }
            NoopYearMonths(gone: month.month, only: month.month - 1).padding(.top, NoopSpace.s)
            VStack(spacing: NoopSpace.s) {
                if let lowerBar = month.lower {
                    if let line = laterLine { Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.footnote)).multilineTextAlignment(.center) }
                    choices(lowerBar)
                    Text("What you have stays, whichever you choose.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .multilineTextAlignment(.center)
                    NoopActionButton(title: lower ? String(localized: "Move it to \(NoopYearBarText.value(goal, lowerBar))")
                                                  : String(localized: "Keep \(NoopYearBarText.value(goal, bar))")) {
                        if let key = month.key { store.checkedIn(key, bar: lower ? lowerBar : nil) }
                        NoopHaptics.play(.save)
                        close()
                    }
                } else {
                    if let full = month.asleepFull, month.monthCount > 0 {
                        HStack(spacing: NoopSpace.s) {
                            Image(systemName: "moon.fill").font(.system(size: 17)).foregroundStyle(NoopYearBarColor.gold).accessibilityHidden(true)
                            Text("Asleep by \(NoopYearBarText.time(full)) on your full nights.").font(NoopHTMLFont.sans(NoopType.footnote))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(NoopSpace.cardPadding)
                        .modifier(NoopStackSurface())
                    }
                    if let key = month.key { NoopActionButton(title: String(localized: "Move your bar"), variant: .plain) { move(key) } }
                    NoopActionButton(title: String(localized: "Carry on")) {
                        if let key = month.key { store.checkedIn(key) }
                        close()
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, NoopSpace.l)
        }
        .foregroundStyle(NoopHTMLColor.ink)
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.top, NoopSpace.s).padding(.bottom, NoopSpace.s)
        .coordinateSpace(.named("year-month"))
        .background {
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    NoopDawnSky(size: geo.size, horizon: horizon + Self.over, lit: reached ? 1 : 0.18)
                    if reached { NoopYearSun(radius: 44).offset(y: horizon + Self.over - 44) }
                    NoopYearLine().offset(y: horizon + Self.over - 18)
                }
            }
            // Out to the sheet's own edges, past its top space and the home indicator.
            .padding(.top, -Self.over).padding(.bottom, -80)
        }
        .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk))
    }

    private static let over: CGFloat = 40

    private var headline: String {
        guard month.monthCount > 0 else { return String(localized: "A quiet month. The year is long.") }
        let amount = NoopYearBarText.amount(goal, limit, month.monthCount)
        if month.lower != nil || month.ahead < 0 { return String(localized: "\(amount). They all count.") }
        return goal == .fullNights ? String(localized: "\(amount). Well slept.") : String(localized: "\(amount). Well done.")
    }

    private var standing: String {
        let count = NoopYearBarText.value(goal, month.count), all = NoopYearBarText.value(goal, bar)
        if reached { return String(localized: "\(count) of \(all). You got there, and the count goes on.") }
        if month.lower != nil { return [String(localized: "\(count) of \(all)"), String(localized: "\(12 - month.month) months to go")].joined(separator: ", ") }
        if month.ahead > 0 { return String(localized: "\(count) of \(all), \(NoopYearBarText.value(goal, Double(month.ahead))) ahead of an even pace") }
        if month.ahead == 0 { return String(localized: "\(count) of \(all), on an even pace") }
        let so = String(localized: "\(count) of \(all)")
        return NoopYearBarText.perWeek(goal, month.weekly).map { "\(so). \($0)." } ?? so
    }

    private var laterLine: String? {
        guard let best = month.bestMonth, let then = month.asleepBest, let now = month.asleepMonth, now > then else { return nil }
        return String(localized: "You were usually asleep by \(NoopYearBarText.time(then)) in \(NoopYearBarText.month(best)), and by \(NoopYearBarText.time(now)) in \(NoopYearBarText.month(month.month - 1)).")
    }

    private var chart: some View {
        let each = bar / 12
        let top = max(month.months.max() ?? 0, each)
        let height: CGFloat = 122
        return NoopYearColumns(months: month.months, highlight: month.month - 1,
                               label: NoopYearBarText.value(goal, month.monthCount), height: height, top: top, line: each)
            .frame(height: height, alignment: .bottom)
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 4) {
                    // Over the months still to come; late in the year there is no room beside the columns.
                    Text("Your bar, \(NoopYearBarText.value(goal, each)) a month")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopYearBarColor.light)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: month.month > 7 ? .leading : .trailing)
                        .opacity(month.month > 7 && (month.months.prefix(6).max() ?? 0) > each ? 0 : 1)
                    NoopYearDash()
                }
                .offset(y: -height * (top > 0 ? each / top : 0))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spokenMonths))
    }

    private var spokenMonths: String {
        month.months.prefix(month.month).enumerated()
            .map { "\(NoopYearBarText.month($0.offset)): \(NoopYearBarText.value(goal, $0.element))" }.joined(separator: ", ")
            + ". " + String(localized: "Your bar, \(NoopYearBarText.value(goal, bar / 12)) a month")
    }

    private func choices(_ lowerBar: Double) -> some View {
        VStack(spacing: 0) {
            choice(false, String(localized: "Keep your bar"), NoopYearBarText.perWeek(goal, month.weekly), bar)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5)
            choice(true, String(localized: "Move it"),
                   month.bestMonth.map { String(localized: "About \(NoopYearBarText.value(goal, max(1, month.lowerWeekly))) a week, as you did in \(NoopYearBarText.month($0))") }
                       ?? NoopYearBarText.perWeek(goal, month.lowerWeekly), lowerBar)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .modifier(NoopStackSurface())
    }

    private func choice(_ isLower: Bool, _ title: String, _ detail: String?, _ value: Double) -> some View {
        let on = lower == isLower
        return Button {
            guard !on else { return }
            NoopHaptics.play(.tick)
            noopWithAnimation(NoopMotion.toggle) { lower = isLower }
        } label: {
            HStack(spacing: NoopSpace.s) {
                NoopYearCheck(on: on)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    if let detail { Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: NoopYearBarText.value(goal, value)).font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit()
                    .foregroundStyle(on ? NoopYearBarColor.gold : NoopHTMLColor.ink).lineLimit(1)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
#endif
