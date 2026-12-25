import SwiftUI

// MARK: - Glow's cards, from the app's own readings

/// A score page's measures: the ones that lead a page across its width as bars, the others as tiles two by two. The
/// same measures in the same order as Aura's rows, and each opens the same sheet.
struct NoopGlowTrends: View {
    let ids: [String]
    let store: NoopMarkerStore
    let open: (String) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @Environment(\.noopNeon) private var neon

    /// Measures drawn wide: recovery by month, strain and energy by day.
    private static let wide: Set<String> = ["my-whoop:recovery", "my-whoop:strain", "my-whoop:energy_kcal"]

    /// The list cut into rows, wide ones alone and the others in pairs, never out of order. `even`: no wide ones.
    static func rows(_ ids: [String], single: Bool = false, even: Bool = false) -> [[String]] {
        ids.reduce(into: []) { rows, id in
            if !single, even || !wide.contains(id), let last = rows.last, last.count == 1, even || !wide.contains(last[0]) {
                rows[rows.count - 1].append(id)
            } else {
                rows.append([id])
            }
        }
    }

    static func letter(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.narrow).locale(AppLanguage.activeLocale))
    }

    var body: some View {
        if let kit, kit.opens { NoopKitMeasures(recipe: kit, ids: ids, store: store, open: open) } else { cards }
    }

    private var cards: some View {
        VStack(spacing: NoopSpace.cardGap) {
            ForEach(Self.rows(ids, single: type.isAccessibilitySize || kit?.trends == .rows, even: kit?.trends == .lines), id: \.self) { row in
                HStack(spacing: NoopSpace.cardGap) {
                    ForEach(row, id: \.self) { id in
                        if let d = NoopMarkers.descriptor(id) {
                            Button { open(id) } label: {
                                let trend = NoopScoreTrendRow(descriptor: d, reading: store.readings[id], loaded: store.loaded)
                                if let kit, kit.trends == .rows { kitRow(trend, kit) } else if let kit, kit.trends == .lines { lineTile(trend, kit) } else if Self.wide.contains(id) {
                                    NoopGlowWideTrend(trend: trend).noopNeonTopic(trend.neon.topic)
                                } else if neon != nil { neonTile(trend) } else if outline { outlineTile(trend) } else { NoopGlowTrendTile(trend: trend) }
                            }
                            .buttonStyle(NoopHTMLPressStyle())
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// In Neon: the measure's drawing, its figure, where it stands and its usual range.
    private func neonTile(_ trend: NoopScoreTrendRow) -> some View {
        let measure = trend.neon
        return NoopNeonTile(title: trend.descriptor.title.noopLocalized, figure: trend.figure, topic: measure.topic, word: trend.standing.word.noopLocalized,
                            detail: trend.usual ?? "", calm: measure.calm, loaded: trend.loaded)
            .accessibilityElement(children: .combine)
    }

    /// In a recipe with rows: a card across the page for each measure.
    private func kitRow(_ trend: NoopScoreTrendRow, _ kit: NoopThemeRecipe) -> some View {
        let standing = trend.standing
        return NoopKitTrendRow(recipe: kit, title: trend.descriptor.title.noopLocalized, symbol: trend.descriptor.icon, figure: trend.figure, topic: trend.topic,
                               word: standing.word.noopLocalized, wordColor: standing.color == NoopHTMLColor.muted ? kit.quiet : standing.color, usual: trend.usual,
                               reach: NoopOutlineReach(trend.reading?.latest, usual: trend.reading?.normal.map { $0.low...max($0.low, $0.high) }, format: trend.metric.format))
            .accessibilityElement(children: .combine)
    }

    /// In a recipe with lines: the figure over the measure's last weeks.
    private func lineTile(_ trend: NoopScoreTrendRow, _ kit: NoopThemeRecipe) -> some View {
        let standing = trend.standing
        return NoopKitLineTile(recipe: kit, title: trend.descriptor.title.noopLocalized, symbol: trend.descriptor.icon, figure: trend.figure, topic: trend.topic,
                               word: standing.word.noopLocalized, wordColor: standing.color == NoopHTMLColor.muted ? kit.quiet : standing.color,
                               values: (trend.reading?.recent ?? []).suffix(30).map(\.value))
            .accessibilityElement(children: .combine)
    }

    /// In Outline: the figure, where it stands, and the reading on a bar around its usual range.
    @ViewBuilder private func outlineTile(_ trend: NoopScoreTrendRow) -> some View {
        let standing = trend.standing
        if let kit, kit.tile == .lit {
            NoopKitMeasureTile(recipe: kit, title: trend.descriptor.title.noopLocalized, symbol: trend.descriptor.icon, figure: trend.figure, topic: trend.topic,
                               word: Text(standing.word.noopLocalized).foregroundStyle(standing.color == NoopHTMLColor.muted ? kit.quiet : standing.color),
                               line: trend.reading?.trend ?? []) { EmptyView() }
                .accessibilityElement(children: .combine)
        } else {
            NoopOutlineTile(label: trend.descriptor.title.noopLocalized, figure: trend.figure, topic: trend.topic, symbol: trend.descriptor.icon,
                               note: standing.word.noopLocalized, noteColor: kit.flatMap { standing.color == NoopHTMLColor.muted ? $0.quiet : nil } ?? standing.color,
                               bar: NoopOutlineReach(trend.reading?.latest, usual: trend.reading?.normal.map { $0.low...max($0.low, $0.high) }, format: trend.metric.format))
                .accessibilityElement(children: .combine)
        }
    }
}

extension NoopScoreTrendRow {
    fileprivate var key: String { descriptor.id.split(separator: ":").last.map(String.init) ?? "" }
    fileprivate var topic: NoopGlowTopic { .of(measure: key) }
    fileprivate var neon: (topic: NeonTopic, calm: Bool) { NeonTopic.of(measure: key) }
    /// "52 – 71 ms"; nil before there is a range.
    fileprivate var usual: String? {
        reading?.normal.map { "\(metric.format($0.low)) – \(metric.format($0.high)) \(metric.shownUnit.noopLocalized)".trimmingCharacters(in: .whitespaces) }
    }
    /// Recovery's and strain's figures are scores, which Outline sets in the score's colour, and Neon their bars.
    fileprivate func score(of v: Double, in look: NoopHeroFamily) -> Color? {
        switch descriptor.id {
        case "my-whoop:recovery": look.dayColor(.recovery, v)
        // The reading is on the wearer's own scale, the colours on the stored one.
        case "my-whoop:strain": look.dayColor(.strain, v / UnitFormatter.effortValue(100, scale: noopEffortScale) * 100)
        default: nil
        }
    }
    /// The latest value as the app words it.
    fileprivate var figure: String {
        guard let v = reading?.latest else { return loaded ? "—" : " " }
        return metric.shownUnit.isEmpty ? metric.format(v) : "\(metric.format(v)) \(metric.shownUnit.noopLocalized)"
    }
}

/// One measure as a tile: its latest figure, where it stands, and its last seven days.
private struct NoopGlowTrendTile: View {
    let trend: NoopScoreTrendRow

    var body: some View {
        let topic = trend.topic, standing = trend.standing
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopGlowTrendTitle(trend: trend)
            Spacer(minLength: 0)
            NoopDotFigure(text: trend.figure, pitch: 3.6)
                .foregroundStyle(trend.reading?.latest == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
            Label { Text(standing.word.noopLocalized) } icon: { Image(systemName: standing.symbol) }
                .labelStyle(NoopGlowStandingStyle())
                .foregroundStyle(standing.color)
            NoopGlowBars(bars: NoopGlowReadings.week(trend.reading?.recent ?? [], labels: false), height: 26,
                         floor: NoopGlowReadings.floor(trend.reading?.recent.suffix(7).map(\.value) ?? []),
                         color: topic.bright.opacity(0.6), maxBar: 12, spacing: NoopSpace.xxs)
                .accessibilityHidden(true)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: topic) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One measure across the page: recovery's average by month, the others day by day.
private struct NoopGlowWideTrend: View {
    let trend: NoopScoreTrendRow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @Environment(\.noopNeon) private var neon

    private var look: NoopHeroFamily { kit.map { .kit($0.id) } ?? (outline ? .outline : .neon) }

    /// In Outline and Neon a bar of a score wears that score's colour, as the figure above it does in Outline.
    private func scored(_ bars: [NoopGlowBar]) -> [NoopGlowBar] {
        guard outline || neon != nil else { return bars }
        return bars.map { bar in
            var bar = bar
            bar.tint = bar.value.flatMap { trend.score(of: $0, in: look) }.map { bar.isNow ? $0 : $0.opacity(0.5) }
            return bar
        }
    }

    var body: some View {
        let topic = trend.topic, standing = trend.standing, recent = trend.reading?.recent ?? []
        let monthly = trend.descriptor.id.hasSuffix(":recovery")
        let months = monthly ? NoopGlowReadings.months(recent) { trend.metric.format($0) } : []
        let tone = kit?.tone(topic) ?? topic.bright
        let bar = tone.opacity(outline ? 0.42 : 0.7), now = outline ? tone : NoopGlowColor.now
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopGlowTrendTitle(trend: trend)
            HStack(alignment: .lastTextBaseline, spacing: NoopSpace.s) {
                NoopDotFigure(text: trend.figure, pitch: 5, unit: NoopType.footnote)
                    .foregroundStyle(trend.reading?.latest == nil ? (neon == nil ? NoopHTMLColor.faint : NoopHTMLColor.copy) : outline ? trend.reading?.latest.flatMap { trend.score(of: $0, in: look) } ?? kit?.figure(topic) ?? topic.bright : NoopHTMLColor.ink)
                Spacer(minLength: 0)
                Label { Text(standing.word.noopLocalized) } icon: { Image(systemName: standing.symbol) }
                    .labelStyle(NoopGlowStandingStyle())
                    // No reading yet and still learning are said in the quietest grey, too dark on Neon's fill.
                    .foregroundStyle((neon != nil || kit != nil) && standing.color == NoopHTMLColor.muted ? NoopHTMLColor.copy : standing.color)
            }
            if monthly {
                let values = months.compactMap(\.value)
                NoopGlowBars(bars: scored(months), height: 84, line: values.count > 1 ? values.reduce(0, +) / Double(values.count) : nil,
                             color: bar, maxBar: 54, now: now)
            } else {
                NoopGlowBars(bars: scored(NoopGlowReadings.week(recent, labels: true)), height: 72, color: bar, now: now)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: topic, strong: true) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct NoopGlowTrendTitle: View {
    let trend: NoopScoreTrendRow
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit
    var body: some View {
        if let kit {
            NoopKitTitle(recipe: kit, text: trend.descriptor.title.noopLocalized, topic: trend.topic, symbol: trend.descriptor.icon)
        } else {
            plain
        }
    }

    private var plain: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: trend.descriptor.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(neon == nil ? trend.topic.bright : .white)
                .accessibilityHidden(true)
            Text(trend.descriptor.title.noopLocalized)
                .noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
    }
}

private struct NoopGlowStandingStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 11, weight: .semibold))
            configuration.title.noopCardFont(.sans(NoopType.caption, weight: .medium))
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// A measure's readings as bars. A day or month without a reading stays empty; only today and this month are lime.
enum NoopGlowReadings {
    static func week(_ points: [NoopMetricPoint], labels: Bool, now: Date = Date(), calendar: Calendar = .current) -> [NoopGlowBar] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).map { i in
            let day = calendar.date(byAdding: .day, value: i - 6, to: today) ?? today
            return NoopGlowBar(id: i, value: points.last { calendar.isDate($0.date, inSameDayAs: day) }?.value,
                               label: labels ? NoopGlowTrends.letter(day) : "", isNow: i == 6)
        }
    }

    /// The average of each of the last four months, this one last.
    static func months(_ points: [NoopMetricPoint], now: Date = Date(), calendar: Calendar = .current,
                       figure: (Double) -> String) -> [NoopGlowBar] {
        (0..<4).map { i in
            let month = calendar.date(byAdding: .month, value: i - 3, to: now) ?? now
            let values = points.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }.map(\.value)
            let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            return NoopGlowBar(id: i, value: mean, label: month.formatted(.dateTime.month(.abbreviated).locale(AppLanguage.activeLocale)),
                               figure: mean.map(figure) ?? "", isNow: i == 3)
        }
    }

    /// Where small bars start, so a measure that moves little still shows its days apart.
    static func floor(_ values: [Double]) -> Double {
        guard let lo = values.min(), let hi = values.max(), hi > lo else { return 0 }
        return max(0, lo - (hi - lo) * 0.6)
    }
}

/// Today's vitals as figures, each with a mark when it is outside its own zone.
struct NoopGlowVitalsCard: View {
    let vitals: [NoopVital]
    @Environment(\.dynamicTypeSize) private var type

    private var rows: [[NoopVital]] {
        let shown = NoopVital.designOrder.compactMap { key in vitals.first { $0.key == key } }
        let step = type.isAccessibilitySize ? 1 : 2
        return stride(from: 0, to: shown.count, by: step).map { Array(shown[$0..<min($0 + step, shown.count)]) }
    }

    private func figure(_ v: NoopVital) -> String {
        String(format: "%.\(v.decimals)f", locale: AppLanguage.activeLocale, v.value) + " " + v.unit.noopLocalized
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            Text("Vitals").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            if rows.isEmpty {
                Text("Your five overnight signals appear here after a recorded night.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(rows, id: \.first?.key) { row in
                HStack(alignment: .top, spacing: NoopSpace.m) {
                    ForEach(row, id: \.key) { v in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if v.outside {
                                    Circle().fill(NoopHTMLColor.warm).frame(width: 7, height: 7).accessibilityHidden(true)
                                }
                                Text(v.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                            }
                            NoopDotFigure(text: figure(v), pitch: 3.6).foregroundStyle(NoopHTMLColor.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: .body, strong: true) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
