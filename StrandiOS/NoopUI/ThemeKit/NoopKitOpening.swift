import SwiftUI

// MARK: - Rows that open in place
//
// What `NoopThemeRecipe.Rows.opening` draws: each measure a row with its week in small dots. A tap opens the row to the
// week's chart and closes the one that was open; from there a second tap leads to the measure's full sheet.

/// A measure's last seven days, and the seven before them to compare with.
struct NoopKitWeek: Equatable {
    struct Day: Equatable { let date: Date; let value: Double? }
    /// Oldest first, today last.
    let days: [Day]
    /// Nil without a reading in the week.
    let average: Double?
    /// This week's average less last week's; nil where one of the two weeks is empty.
    let change: Double?

    init(_ points: [NoopMetricPoint], now: Date = Date(), calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        // The last reading of each day.
        var read: [Date: Double] = [:]
        for point in points { read[calendar.startOfDay(for: point.date)] = point.value }
        func day(_ back: Int) -> Day {
            let date = calendar.date(byAdding: .day, value: -back, to: today).map(calendar.startOfDay) ?? today
            return Day(date: date, value: read[date])
        }
        func mean(_ days: [Day]) -> Double? {
            let values = days.compactMap(\.value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        days = (0..<7).reversed().map(day)
        let now = mean(days), before = mean((7..<14).map(day))
        average = now
        change = now.flatMap { now in before.map { now - $0 } }
    }

    /// The days as parts of a row's small chart, whose foot is just under the lowest so days stand apart.
    var parts: [Double?] {
        let values = days.compactMap(\.value), foot = NoopGlowReadings.floor(values), top = max(values.max() ?? 0, foot + 0.0001)
        return days.map { $0.value.map { max(0, ($0 - foot) / (top - foot)) } }
    }

    /// The open chart's foot and top. From nothing up to a round number over the highest day, or to `limit` for a score.
    /// A measure that hardly moves, such as weight, starts just under its lowest day.
    func scale(limit: Double? = nil) -> ClosedRange<Double> {
        if let limit { return 0...limit }
        let values = days.compactMap(\.value)
        guard let low = values.min(), let high = values.max(), high > 0 || low < 0 else { return 0...1 }
        let still = low < 0 || high - low < high * 0.12, step = Self.round((high - (still ? low : 0)) / 2, atLeast: abs(high) * 0.01)
        let foot = still ? (low / step).rounded(.down) * step : 0
        // From a foot below the lowest day the highest may stand over two steps.
        return foot...(foot + 2 * step >= high ? foot + 2 * step : foot + 4 * step)
    }

    private static func round(_ step: Double, atLeast least: Double) -> Double {
        let step = max(step, least, 0.05), size = pow(10, floor(log10(step)))
        return size * ([1, 1.5, 2, 2.5, 3, 4, 5, 6, 8].first { $0 * size >= step - 1e-9 } ?? 10)
    }
}

/// What a row says of its measure.
struct NoopKitReading {
    let metric: NoopMetric
    let title: String
    let value: String
    let standing: String
    let judged: Color?
    var ageYears: Double? = nil
    /// Nil until a day was read.
    let latest: Double?
    /// The last fortnight, oldest first.
    let recent: [NoopMetricPoint]
    /// The colour of a day's bar.
    let color: (Double?) -> Color
    /// The top of the chart for a score.
    var limit: Double? = nil
}

/// A list of measures of which one at most is open.
struct NoopKitMeasures: View {
    let recipe: NoopThemeRecipe
    let ids: [String]
    let reading: (String) -> NoopKitReading?
    /// Opens the measure's full sheet.
    let open: (String) -> Void
    /// False keeps every row closed, and a tap leads straight on.
    var opens = true
    @State private var opened: String?

    /// What is open after a tap on `id`.
    static func tapped(_ id: String, opened: String?) -> String? { opened == id ? nil : id }

    var body: some View {
        LazyVStack(spacing: 10) {
            ForEach(ids, id: \.self) { id in
                if let reading = reading(id) {
                    NoopKitMeasure(recipe: recipe, row: reading, isOpen: opened == id, opens: opens) {
                        guard opens else { return open(id) }
                        NoopHaptics.play(.tick)
                        noopWithAnimation(NoopMotion.swap) { opened = Self.tapped(id, opened: opened) }
                    } more: { open(id) }
                }
            }
        }
    }
}

extension NoopKitMeasures {
    /// The app's markers; `years` are what a body-age factor moves this week, by factor key.
    init(recipe: NoopThemeRecipe, ids: [String], store: NoopMarkerStore, years: [String: Double] = [:], opens: Bool = true, open: @escaping (String) -> Void) {
        self.init(recipe: recipe, ids: ids, reading: { id in
            NoopMarkers.descriptor(id).map { d in
                let row = NoopMarkerRow(descriptor: d, reading: store.readings[id], loaded: store.loaded)
                return NoopKitReading(metric: row.metric, title: d.title.noopLocalized, value: row.value, standing: row.standing, judged: row.judged,
                                      ageYears: NoopMarkers.bodyAgeFactor(id).flatMap { years[$0] }, latest: row.reading?.latest,
                                      recent: row.reading?.recent ?? [], color: { Self.color(d, $0, recipe) }, limit: Self.limit(d.id))
            }
        }, open: open, opens: opens)
    }

    /// Only recovery, strain and sleep have a colour of their own.
    private static func color(_ d: MetricDescriptor, _ value: Double?, _ recipe: NoopThemeRecipe) -> Color {
        switch d.id {
        case "my-whoop:recovery": value.map { recipe.score(.recovery, $0) } ?? .white
        case "my-whoop:strain": Color(hex: recipe.scores.strain)
        default: NoopGlowTopic.of(measure: d.key) == .night && d.key != "hrv" ? recipe.tone(.night) : .white
        }
    }
    private static func limit(_ id: String) -> Double? {
        switch id {
        case "my-whoop:recovery": 100
        case "my-whoop:strain": UnitFormatter.effortValue(100, scale: noopEffortScale)
        default: nil
        }
    }
}

private struct NoopKitMeasure: View {
    let recipe: NoopThemeRecipe
    let row: NoopKitReading
    let isOpen: Bool
    let opens: Bool
    let toggle: () -> Void
    let more: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    private var title: String { row.title }

    var body: some View {
        let week = NoopKitWeek(row.recent)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                Group { if isOpen { openHead(week) } else { closedHead(week) } }
                    .padding(.horizontal, 17)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: ([row.standing, isOpen ? week.average.map { "\("Week".noopLocalized) \(text($0))" } ?? "—" : row.value,
                                                 row.ageYears.map(NoopAgeYearsTag.spoken) ?? "",
                                                 !opens ? "" : isOpen ? String(localized: "Opened") : String(localized: "Closed")]).filter { !$0.isEmpty }.joined(separator: ", ")))
            if isOpen { inside(week).padding(.horizontal, 17).transition(.opacity) }
        }
        .background { NoopKitSurface(recipe: recipe) }
        .clipShape(RoundedRectangle(cornerRadius: recipe.card.corner, style: .continuous))
    }

    private func text(_ value: Double) -> String {
        let unit = row.metric.shownUnit
        return row.metric.format(value) + (unit.isEmpty ? "" : " \(unit)")
    }

    private var chevron: some View {
        Image(systemName: !opens ? "chevron.right" : isOpen ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(recipe.quiet).frame(width: 14)
    }

    @ViewBuilder private func closedHead(_ week: NoopKitWeek) -> some View {
        let figure = NoopOutlineFigure(text: row.value, size: 23, unitColor: recipe.quiet)
            .foregroundStyle(row.latest == nil ? recipe.quiet : NoopHTMLColor.ink)
        if type.isAccessibilitySize {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) { names; figure }
                Spacer(minLength: 0)
                chevron
            }
            .padding(.vertical, 14)
        } else {
            // The small chart is the first to go where a long name and a long figure meet.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    names.fixedSize()
                    Spacer(minLength: 4)
                    NoopKitDotWeek(parts: week.parts, color: row.color(row.latest))
                    figure.fixedSize().frame(minWidth: 70, alignment: .trailing)
                    chevron
                }
                HStack(spacing: 12) {
                    names
                    Spacer(minLength: 4)
                    figure.layoutPriority(1)
                    chevron
                }
            }
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(NoopHTMLFont.sans(16, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            HStack(spacing: 6) {
                let judged = row.judged.map(recipe.said)
                if let judged { Circle().fill(judged).frame(width: 6, height: 6) }
                Text(verbatim: row.standing).foregroundStyle(judged ?? recipe.quiet)
                if let years = row.ageYears { NoopAgeYearsTag(years: years) }
            }
            .font(NoopHTMLFont.sans(13))
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    private func openHead(_ week: NoopKitWeek) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: title).font(NoopHTMLFont.sans(16, weight: .medium)).foregroundStyle(NoopHTMLColor.ink).lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            Text(verbatim: "Week".noopLocalized.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow)).noopCapsTracking(1.7).foregroundStyle(recipe.quiet).lineLimit(1)
            NoopOutlineFigure(text: week.average.map(text) ?? "—", size: 24, unitColor: recipe.quiet).foregroundStyle(NoopHTMLColor.ink).layoutPriority(1)
            chevron
        }
    }

    @ViewBuilder private func inside(_ week: NoopKitWeek) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopKitLine(recipe: recipe)
            if let change = week.change {
                let figure = row.metric.format(abs(change)), same = figure == row.metric.format(0)
                HStack(spacing: 5) {
                    Spacer(minLength: 0)
                    if !same { Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right").font(.system(size: 11, weight: .medium)) }
                    Text(verbatim: (same ? "same as last week".noopLocalized : String(localized: "\(figure) vs last week")).noopCaps)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).noopCapsTracking(1.7).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(NoopHTMLColor.copy).padding(.top, 14)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: same ? "same as last week".noopLocalized
                                                        : (change > 0 ? "+" : "−") + String(localized: "\(figure) vs last week")))
            }
            chart(week).padding(.top, 14)
            Button(action: more) {
                HStack(spacing: 6) {
                    Text("Details")
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                }
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(Text(verbatim: "\(title), \("Details".noopLocalized)"))
            .padding(.vertical, 4)
        }
    }

    private static let rows = 35, side: CGFloat = 36
    private static var height: CGFloat { CGFloat(rows) * NoopKitDots.pitch }

    private func chart(_ week: NoopKitWeek) -> some View {
        let scale = week.scale(limit: row.limit), size = scale.upperBound - scale.lowerBound
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: row.metric.format(scale.upperBound))
                    Spacer(minLength: 0)
                    Text(verbatim: row.metric.format(scale.lowerBound + size / 2))
                    Spacer(minLength: 0)
                    Text(verbatim: row.metric.format(scale.lowerBound))
                }
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet).lineLimit(1).minimumScaleFactor(0.8)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.trailing, 8).frame(width: Self.side + 4, alignment: .trailing)
                NoopKitDotBars(bars: week.days.map { day in NoopKitDotBar(part: day.value.map { ($0 - scale.lowerBound) / size }, color: row.color(day.value)) }, height: Self.height)
            }
            HStack(spacing: 0) {
                ForEach(week.days, id: \.date) { day in
                    let now = day.date == week.days.last?.date
                    Text(verbatim: day.date.formatted(.dateTime.weekday(.abbreviated).locale(AppLanguage.activeLocale)).noopCaps)
                        .noopCapsTracking(1).foregroundStyle(now ? NoopHTMLColor.ink : recipe.quiet).frame(maxWidth: .infinity)
                }
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).lineLimit(1).minimumScaleFactor(0.92).dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.leading, Self.side + 4)
        }
        .noopChartVoice(title) {
            NoopChartVoice(title: title, points: week.days.enumerated().compactMap { i, day in day.value.map { (x: Double(i), y: $0) } }, value: text) {
                week.days[min(6, max(0, Int($0.rounded())))].date.formatted(.dateTime.weekday(.wide).locale(AppLanguage.activeLocale))
            }
        }
    }
}
