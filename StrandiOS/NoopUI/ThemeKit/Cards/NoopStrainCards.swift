import SwiftUI

/// The words and the axis both cards share.
@MainActor private enum Look {
    static let small = NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)
    static func strain(_ stored: Double) -> String { UnitFormatter.effortValue(stored, scale: noopEffortScale).formatted(.number.precision(.fractionLength(0))) }
    static func date(_ key: String) -> Date { Repository.dayKeyDate(key) ?? Date() }
    static func draw(_ context: GraphicsContext, _ text: String, _ at: CGPoint, _ anchor: UnitPoint, _ color: Color, _ font: Font = small) {
        context.draw(Text(verbatim: text).font(font).monospacedDigit().foregroundStyle(color), at: at, anchor: anchor)
    }
    static func dot(_ context: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color, edge: Color) {
        context.fill(Path(ellipseIn: CGRect(x: at.x - r - 2, y: at.y - r - 2, width: 2 * r + 4, height: 2 * r + 4)), with: .color(edge))
        context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }
}

/// Reads the days a card needs once per change of data, from the rows Today already holds.
struct NoopStrainDaysReader<Card: View>: View {
    let keys: [String]
    /// The day's own rings, once they were read; nil before.
    let rings: NoopRingValues?
    let isToday: Bool
    @ViewBuilder let card: ([NoopStrainDay]?) -> Card
    @Environment(Repository.self) private var repo
    @State private var days: [NoopStrainDay]?

    var body: some View {
        card(days)
            .noopFrontTask(id: "\(repo.refreshSeq)|\(keys.last ?? "")|\(rings == nil)|\(rings?.recovery ?? -1)|\(rings?.strain ?? -1)") {
                guard let rings else { return }
                let first = keys.first ?? "", last = keys.last ?? ""
                days = NoopStrainDay.days(keys, rows: repo.days.filter { $0.day >= first && $0.day <= last }.map { ($0.day, $0.recovery, $0.strain) },
                                          now: (rings.recovery, rings.strain), isToday: isToday)
            }
    }
}

private struct StrainCardFrame<Content: View>: View {
    let look: NoopThemeRecipe
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) { content }
            .padding(NoopSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// Seven days: each one's recovery as a bar, its strain as a dot and that day's own target as the upright line.
struct NoopStrainWeekCard: View {
    static let section = NoopPageSection(id: "recovery-strain-week", title: "Recovery and strain", detail: "Seven days of strain against each day's own target",
                                         topic: .load, theme: NoopThemeRecipe.volt.id)

    /// Nil until the days were read.
    let week: NoopStrainWeek?
    let open: () -> Void
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura
        Button(action: open) {
            StrainCardFrame(look: look) {
                HStack(alignment: .firstTextBaseline) {
                    NoopKitTitle(recipe: look, text: String(localized: "Recovery and strain"), topic: .energy, symbol: "chart.bar.fill")
                    Spacer(minLength: NoopSpace.xs)
                    NoopFixedChevron(direction: .right, color: look.quiet)
                }
                head
                Canvas { context, size in draw(context, size, look) }.frame(height: 262).accessibilityHidden(true)
                if week?.isEmpty == false { keys(look) }
                Rectangle().fill(.white.opacity(0.12)).frame(height: 1).accessibilityHidden(true)
                Text(verbatim: week.map(Self.sentence) ?? " ").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineSpacing(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Recovery and strain"))
        .accessibilityValue(Text(verbatim: week.map(Self.spoken) ?? ""))
        .accessibilityHint(Text("Opens Strain"))
    }

    @ViewBuilder private var head: some View {
        if let week, week.judged > 0 {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                NoopOutlineFigure(text: "\(week.inside) / \(week.judged)", size: 32).foregroundStyle(NoopHTMLColor.ink)
                Text("days inside your strain target").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(verbatim: week.map { $0.isEmpty ? String(localized: "Your week starts with one night.") : String(localized: "Your first day is still running.") } ?? " ")
                .font(NoopHTMLFont.sans(NoopType.body, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    static func sentence(_ week: NoopStrainWeek) -> String {
        guard week.judged > 0 else { return String(localized: "Each morning adds a recovery bar, and each day a strain dot on that day's target.") }
        guard let far = week.furthest, let strain = far.strain, let recovery = far.recovery else {
            return week.inside == week.judged ? String(localized: "Every finished day landed inside its target.") : String(localized: "No day went past its target.")
        }
        let day = Look.date(far.key).formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
        let shown = noopStrainShort(strain), percent = Int(recovery.rounded())
        return week.furthestWasLowest
            ? String(localized: "\(day) went furthest past its target: strain \(shown) on a recovery of \(percent)%, the lowest of these days.")
            : String(localized: "\(day) went furthest past its target: strain \(shown) on a recovery of \(percent)%.")
    }

    private static func word(_ verdict: NoopStrainDay.Verdict) -> String {
        switch verdict {
        case .over: String(localized: "target.over", defaultValue: "over", comment: "Under a day in a chart: its strain went past its target. Very short")
        case .under: String(localized: "target.under", defaultValue: "under", comment: "Under a day in a chart: its strain stayed below its target. Very short")
        case .inside: String(localized: "On target")
        }
    }

    private static func spoken(_ week: NoopStrainWeek) -> String {
        var parts = week.judged > 0 ? [String(localized: "\(week.inside) of \(week.judged)") + " " + String(localized: "days inside your strain target")] : []
        for day in week.days where day.recovery != nil || day.strain != nil {
            let readings = [day.recovery.map { String(localized: "Recovery \(Int($0.rounded())) percent") }, day.strain.map { String(localized: "strain \(noopStrainText($0))") },
                            day.verdict.map(word)].compactMap { $0 }
            parts.append(Look.date(day.key).formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale)) + ": " + readings.joined(separator: ", "))
        }
        return (parts + [sentence(week)]).joined(separator: ". ")
    }

    private func keys(_ look: NoopThemeRecipe) -> some View {
        func key<Mark: View>(_ text: String, @ViewBuilder _ mark: () -> Mark) -> some View {
            HStack(spacing: 6) { mark(); Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft) }
        }
        return NoopFlowLayout(spacing: NoopSpace.s) {
            key(String(localized: "Recovery")) { RoundedRectangle(cornerRadius: 3).fill(Color(hex: look.scores.high)).frame(width: 10, height: 14) }
            key(String(localized: "Strain")) { Circle().fill(Color(hex: look.scores.strain)).frame(width: 10, height: 10) }
            key(String(localized: "That day's target")) { Capsule().fill(NoopHTMLColor.ink).frame(width: 3, height: 16) }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ look: NoopThemeRecipe) {
        let orange = Color(hex: look.scores.strain), page = Color(hex: look.page.foot), soft = NoopHTMLColor.inkSoft
        let plot = CGRect(x: 34, y: 24, width: size.width - 66, height: size.height - 76), step = plot.width / 7
        func y(_ part: Double) -> CGFloat { plot.maxY - plot.height * min(1, max(0, part / 100)) }
        func x(_ i: Int) -> CGFloat { plot.minX + step * (CGFloat(i) + 0.5) }
        Look.draw(context, String(localized: "Recovery %"), .zero, .topLeading, soft)
        Look.draw(context, String(localized: "Strain"), CGPoint(x: size.width, y: 0), .topTrailing, orange)
        for part in [0.0, 100.0 / 3, 200.0 / 3, 100] {
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y(part)))
            line.addLine(to: CGPoint(x: plot.maxX, y: y(part)))
            context.stroke(line, with: .color(.white.opacity(0.13)), lineWidth: 1)
            Look.draw(context, "\(Int(part.rounded()))", CGPoint(x: 26, y: y(part)), .trailing, soft)
            Look.draw(context, Look.strain(part), CGPoint(x: size.width, y: y(part)), .trailing, orange)
        }
        guard let week else { return }
        let wide = min(34, step * 0.76)
        for (i, day) in week.days.enumerated() {
            let last = i == week.days.count - 1
            let top = y(day.recovery ?? 100), box = CGRect(x: x(i) - wide / 2, y: top, width: wide, height: plot.maxY - top)
            let bar = Path(roundedRect: box, cornerRadii: .init(topLeading: 6, topTrailing: 6))
            if let recovery = day.recovery {
                context.fill(bar, with: .color(look.score(.recovery, recovery).opacity(last ? 1 : 0.84)))
                Look.draw(context, "\(Int(recovery.rounded()))", CGPoint(x: x(i), y: box.maxY - 6), .bottom, page, NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold))
            } else {
                context.fill(bar, with: .color(.white.opacity(0.045)))
            }
            Look.draw(context, Look.date(day.key).formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale)), CGPoint(x: x(i), y: plot.maxY + 9), .top,
                      last ? NoopHTMLColor.ink : soft, NoopHTMLFont.sans(NoopType.eyebrow, weight: last ? .bold : .medium))
            if day.verdict == .inside {
                context.draw(Text(Image(systemName: "checkmark")).font(.system(size: 13, weight: .heavy)).foregroundStyle(Color(hex: look.scores.high)),
                             at: CGPoint(x: x(i), y: plot.maxY + 40))
            } else if let verdict = day.verdict {
                // Longer in some languages than its day is wide.
                let words = context.resolve(Text(verbatim: Self.word(verdict)).font(Look.small).foregroundStyle(soft)), fit = words.measure(in: size)
                let k = min(1, (step - 2) / max(1, fit.width))
                context.draw(words, in: CGRect(x: x(i) - fit.width * k / 2, y: plot.maxY + 40 - fit.height * k / 2, width: fit.width * k, height: fit.height * k))
            }
        }
        for (i, day) in week.days.enumerated() {
            if let target = day.target {
                var up = Path()
                up.move(to: CGPoint(x: x(i), y: y(target.upperBound)))
                up.addLine(to: CGPoint(x: x(i), y: y(target.lowerBound)))
                context.stroke(up, with: .color(page), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                context.stroke(up, with: .color(NoopHTMLColor.ink), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            if let strain = day.strain { Look.dot(context, CGPoint(x: x(i), y: y(strain)), 5.5, orange, edge: page) }
        }
    }
}

/// The month as a map: how ready the wearer was, to the right, against how hard the day was, up.
struct NoopStrainMonthCard: View {
    static let section = NoopPageSection(id: "strain-month", title: "Your month", detail: "Hard and easy days on a map of recovery and strain",
                                         topic: .load, theme: NoopThemeRecipe.volt.id)

    let month: NoopStrainMonth?
    /// The day the page shows; its month is the one drawn.
    let last: Date
    let isToday: Bool
    @Environment(\.noopKit) private var kit
    private static let axis: CGFloat = 32

    var body: some View {
        let look = kit ?? .aura, name = last.formatted(.dateTime.month(.wide).locale(AppLanguage.activeLocale)), days = month?.days.count ?? 0
        StrainCardFrame(look: look) {
            HStack(alignment: .firstTextBaseline) {
                NoopKitTitle(recipe: look, text: String(localized: "Your month"), topic: .neutral, symbol: "square.grid.2x2.fill")
                Spacer(minLength: NoopSpace.xs)
                Text(verbatim: days > 1 ? name + " \u{00B7} " + String(localized: "\(days) days") : name)
                    .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(verbatim: month.map { Self.headline($0, isToday: isToday) } ?? " ").font(NoopHTMLFont.sans(NoopType.body, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                names(hard: true)
                Canvas { context, size in draw(context, size, look) }.frame(height: 262).accessibilityHidden(true)
                names(hard: false)
            }
            Rectangle().fill(.white.opacity(0.12)).frame(height: 1).accessibilityHidden(true)
            Text(verbatim: month.map(Self.sentence) ?? " ").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    static func headline(_ month: NoopStrainMonth, isToday: Bool) -> String {
        if month.days.isEmpty { return isToday ? String(localized: "Your first day lands here once it has a recovery.") : String(localized: "No scored days this month.") }
        if month.past > 0 { return String(localized: "Tired days past their target: \(month.past)") }
        if month.hardTired > 0 { return String(localized: "No tired day went past its target.") }
        return month.hardReady > 0 ? String(localized: "Every hard day came when you were ready.") : String(localized: "No hard days so far this month.")
    }

    static func sentence(_ month: NoopStrainMonth) -> String {
        guard month.hardTired > 0 else {
            return String(localized: "Each day is one dot: further right is a better recovery, higher is a harder day. The corners show whether you push when you are ready for it.")
        }
        let hard = month.hardTired + month.hardReady
        return month.past > 0
            ? String(localized: "Hard days on a recovery under 67%: \(month.hardTired) of \(hard). Past that day's own target: \(month.past). Go easier on days like these.")
            : String(localized: "Hard days on a recovery under 67%: \(month.hardTired) of \(hard). None went past that day's own target.")
    }

    private func names(hard: Bool) -> some View {
        let full = month?.days.isEmpty == false
        func name(_ text: String, _ count: Int, strong: Bool = false) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if full { Text(verbatim: "\(count)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink) }
                Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: strong ? .bold : .medium)).foregroundStyle(strong ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
                    .minimumScaleFactor(0.8)
            }
            .lineLimit(1)
        }
        return HStack(spacing: NoopSpace.xs) {
            name(hard ? String(localized: "Hard while tired") : String(localized: "Easy while tired"), (hard ? month?.hardTired : month?.easyTired) ?? 0,
                 strong: hard && (month?.hardTired ?? 0) > 0)
            Spacer(minLength: 0)
            name(hard ? String(localized: "Hard while ready") : String(localized: "Easy while ready"), (hard ? month?.hardReady : month?.easyReady) ?? 0)
        }
        .padding(.leading, Self.axis)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ look: NoopThemeRecipe) {
        let orange = Color(hex: look.scores.strain), soft = NoopHTMLColor.inkSoft
        let plot = CGRect(x: Self.axis, y: 0, width: size.width - Self.axis, height: size.height - 22)
        func at(_ recovery: Double, _ strain: Double) -> CGPoint {
            CGPoint(x: plot.minX + plot.width * min(1, max(0, recovery / 100)), y: plot.maxY - plot.height * min(1, max(0, strain / 100)))
        }
        let c = at(NoopStrainDay.ready, NoopStrainDay.hard), strong = (month?.hardTired ?? 0) > 0
        for (i, box) in [CGRect(x: plot.minX, y: 0, width: c.x - plot.minX - 1.5, height: c.y - 1.5), CGRect(x: c.x + 1.5, y: 0, width: plot.maxX - c.x - 1.5, height: c.y - 1.5),
                         CGRect(x: plot.minX, y: c.y + 1.5, width: c.x - plot.minX - 1.5, height: plot.maxY - c.y - 1.5),
                         CGRect(x: c.x + 1.5, y: c.y + 1.5, width: plot.maxX - c.x - 1.5, height: plot.maxY - c.y - 1.5)].enumerated() {
            let lifted = strong && i == 0
            context.fill(Path(roundedRect: box, cornerRadius: 7), with: .color(.white.opacity(lifted ? 0.08 : 0.03)))
            if lifted { context.stroke(Path(roundedRect: box.insetBy(dx: 0.6, dy: 0.6), cornerRadius: 7), with: .color(.white.opacity(0.3)), lineWidth: 1.2) }
        }
        for value in [0, NoopStrainDay.hard, 100] {
            Look.draw(context, Look.strain(value), CGPoint(x: Self.axis - 7, y: min(max(at(0, value).y, 8), plot.maxY - 8)), .trailing, orange)
        }
        for (value, anchor) in [(0.0, UnitPoint.bottomLeading), (34, .bottom), (67, .bottom), (100, .bottomTrailing)] {
            Look.draw(context, "\(Int(value))" + (value == 100 ? "%" : ""), CGPoint(x: at(value, 0).x, y: size.height), anchor, soft)
        }
        Look.draw(context, String(localized: "Strain"), CGPoint(x: plot.minX + 9, y: 9), .topLeading, orange)
        Look.draw(context, String(localized: "Recovery"), CGPoint(x: plot.maxX - 9, y: plot.maxY - 8), .bottomTrailing, soft)
        // Today last, over the others.
        for day in month?.days ?? [] {
            guard let recovery = day.recovery, let strain = day.strain else { continue }
            let point = at(recovery, strain), color = look.score(.recovery, recovery)
            guard day.isToday else { Look.dot(context, point, 5.5, color, edge: Color(hex: look.page.foot)); continue }
            let far: CGFloat = 19
            context.fill(Path(ellipseIn: CGRect(x: point.x - far, y: point.y - far, width: 2 * far, height: 2 * far)),
                         with: .radialGradient(Gradient(stops: NoopKitLight.out(color, edge: 8.0 / far, strength: 1)), center: point, startRadius: 0, endRadius: far))
            Look.dot(context, point, 7, color, edge: NoopHTMLColor.ink)
            let left = point.x > plot.maxX - 60
            Look.draw(context, String(localized: "Today"), CGPoint(x: point.x + (left ? -13 : 13), y: point.y), left ? .trailing : .leading, NoopHTMLColor.ink)
        }
    }
}
