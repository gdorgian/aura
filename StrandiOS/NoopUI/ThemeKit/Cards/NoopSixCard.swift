import SwiftUI
import WhoopStore

// MARK: - Six readings on Today
//
// Three across: the night's heart rate variability, resting heart rate and breathing, and the day's steps, stress and
// weight, each with its change and the line of its last readings. Every one is a figure Aura already shows; a tap opens
// its own sheet.

struct NoopSixReading: Equatable, Identifiable {
    enum Kind: String, CaseIterable { case hrv, resting, breathing, steps, stress, weight }
    enum Verdict: Equatable { case good, watch, low, plain }

    let kind: Kind
    /// "66 ms"; nil before there is one.
    var figure: String? = nil
    /// "+5", against the wearer's normal; stress has its level here.
    var change: String? = nil
    /// Which way it moved; nil where it stayed or has no direction.
    var up: Bool? = nil
    var verdict = Verdict.plain
    /// Its last readings, the oldest first.
    var recent: [Double] = []
    var id: Kind { kind }

    var name: String {
        switch kind {
        case .hrv: String(localized: "HRV")
        case .resting: String(localized: "Resting HR")
        case .breathing: String(localized: "Breathing")
        case .steps: String(localized: "Steps")
        case .stress: String(localized: "Stress")
        case .weight: String(localized: "Weight")
        }
    }
    var symbol: String {
        switch kind {
        case .hrv: "waveform.path.ecg"
        case .resting: "heart.fill"
        case .breathing: "wind"
        case .steps: "figure.walk"
        case .stress: "waveform.path"
        case .weight: "scalemass.fill"
        }
    }
    var topic: NoopGlowTopic {
        switch kind {
        case .hrv, .breathing, .stress: .breath
        case .resting: .heart
        case .steps: .move
        case .weight: .body
        }
    }

    /// How many readings a line has.
    static let days = 24

    /// An overnight reading against the wearer's own normal.
    static func night(_ kind: Kind, _ vital: NoopVital?, recent: [Double]) -> NoopSixReading {
        guard let vital else { return NoopSixReading(kind: kind, recent: []) }
        var reading = NoopSixReading(kind: kind, figure: "\(vital.format(vital.value)) \(vital.unit.noopLocalized)", recent: recent)
        if let normal = vital.baseline {
            let far = vital.format(abs(vital.value - normal))
            reading.apply(vital.value - normal, far)
            reading.verdict = vital.outside ? .watch : reading.up != nil && vital.direction != 0 && vital.deltaIsGood ? .good : .plain
        }
        return reading
    }

    static func steps(_ steps: Int?, usual: Int?, recent: [Double]) -> NoopSixReading {
        guard let steps else { return NoopSixReading(kind: .steps) }
        var reading = NoopSixReading(kind: .steps, figure: steps.formatted(), recent: recent)
        if let usual { reading.apply(Double(steps - usual), abs(steps - usual).formatted()) }
        return reading
    }

    static func stress(_ level: Double?, recent: [Double]) -> NoopSixReading {
        guard let level else { return NoopSixReading(kind: .stress) }
        let step = NoopDayRecord.stressStep(level)
        return NoopSixReading(kind: .stress, figure: NoopDayRecord.stressNames[step], change: String(format: "%.1f", locale: AppLanguage.activeLocale, level),
                              verdict: [.good, .watch, .low][step], recent: recent)
    }

    /// `kilograms`: every weigh-in, the oldest first.
    static func weight(_ kilograms: [Double], change: Double?, units: UnitSystem) -> NoopSixReading {
        guard let latest = kilograms.last else { return NoopSixReading(kind: .weight) }
        var reading = NoopSixReading(kind: .weight, figure: UnitFormatter.massFromKilograms(latest, system: units), recent: kilograms.suffix(days))
        if let change { reading.apply(change, String(format: "%.1f", locale: AppLanguage.activeLocale, abs(change))) }
        return reading
    }

    private mutating func apply(_ moved: Double, _ far: String) {
        // Nothing on the shown scale is no change.
        if far.contains(where: { $0.isNumber && $0.wholeNumberValue != 0 }) {
            up = moved > 0
            change = (moved > 0 ? "+" : "\u{2212}") + far
        } else {
            change = "\u{00B1}0"
        }
    }
}

struct NoopSixCard: View {
    static let section = NoopPageSection(id: "six-readings", title: "Six readings", detail: "HRV, resting heart rate, breathing, steps, stress and weight, three across",
                                         topic: .heart, theme: NoopThemeRecipe.flare.id)

    /// Nil until they were read.
    let readings: [NoopSixReading]?
    var open: (NoopSixReading.Kind) -> Void = { _ in }
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .title3) private var scale: CGFloat = 1
    @Environment(\.noopKit) private var kit

    /// Three across while the names fit; larger letters get wider tiles.
    static func across(_ type: DynamicTypeSize) -> Int { type.isAccessibilitySize ? 1 : type > .xLarge ? 2 : 3 }

    var body: some View {
        let look = kit ?? .aura, all = readings ?? NoopSixReading.Kind.allCases.map { NoopSixReading(kind: $0) }, across = Self.across(type)
        VStack(spacing: NoopSpace.cardGap) {
            ForEach(Array(stride(from: 0, to: all.count, by: across)), id: \.self) { first in
                HStack(spacing: NoopSpace.cardGap) {
                    ForEach(all[first..<min(first + across, all.count)]) { reading in
                        Button { open(reading.kind) } label: { tile(reading, look) }.buttonStyle(NoopHTMLPressStyle())
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func color(_ reading: NoopSixReading, _ look: NoopThemeRecipe) -> Color {
        guard reading.kind == .stress else { return look.tone(reading.topic) }
        return switch reading.verdict {
        case .good: Color(hex: look.stress?.low ?? look.scores.high)
        case .watch: Color(hex: look.stress?.medium ?? look.scores.medium)
        case .low: Color(hex: look.stress?.high ?? look.scores.low)
        case .plain: look.quiet
        }
    }

    private func word(_ reading: NoopSixReading, _ look: NoopThemeRecipe) -> Color {
        let words = look.words ?? look.scores
        return switch reading.verdict {
        case .good: Color(hex: words.high)
        case .watch: Color(hex: words.medium)
        case .low: Color(hex: words.low)
        case .plain: look.quiet
        }
    }

    /// The stress word stands as large as the figures beside it.
    @ViewBuilder private func figure(_ reading: NoopSixReading, _ look: NoopThemeRecipe) -> some View {
        if reading.kind == .stress, let word = reading.figure {
            Text(verbatim: word).font(look.font(23, unit: false, scale: scale))
        } else {
            NoopOutlineFigure(text: reading.figure ?? "—", size: 23, unitColor: look.quiet)
        }
    }

    private func tile(_ reading: NoopSixReading, _ look: NoopThemeRecipe) -> some View {
        let tone = color(reading, look)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: reading.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tone)
                    .frame(width: 26, height: 26).background(tone.opacity(0.24), in: Circle())
                Text(verbatim: reading.name).font(NoopHTMLFont.sans(13.5)).foregroundStyle(Color(hex: 0xE6E6EA)).lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            }
            figure(reading, look)
                .foregroundStyle(reading.figure == nil ? look.quiet : NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7).padding(.top, NoopSpace.xs)
            if reading.figure == nil {
                Text(verbatim: readings == nil ? " " : String(localized: "No readings yet")).font(NoopHTMLFont.sans(12.5)).foregroundStyle(look.quiet)
                    .multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.8).padding(.top, 6)
                Spacer(minLength: 0)
            } else {
                if let change = reading.change {
                    NoopKitPill(text: change, color: word(reading, look), symbol: reading.up.map { $0 ? "arrow.up.right" : "arrow.down.right" }).padding(.top, 6)
                }
                Spacer(minLength: 9)
                NoopKitEndLine(values: reading.recent, color: tone).frame(height: 30)
            }
        }
        .padding(NoopSpace.s)
        .frame(maxWidth: .infinity, minHeight: 144, maxHeight: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: min(20, look.card.corner), style: .continuous).fill(Color(hex: look.card.fill))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: reading.name))
        .accessibilityValue(Text(verbatim: [reading.figure ?? String(localized: "No readings yet"), reading.change].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// Reads the six from what Today already holds, once per change of data.
struct NoopSixCardReader: View {
    let navigation: NoopNavigation
    let day: NoopDayRecord
    /// The key of the day the page shows.
    let key: String
    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var units = UnitSystem.metric.rawValue
    @State private var readings: [NoopSixReading]?

    var body: some View {
        NoopSixCard(readings: readings, open: open)
            .noopFrontTask(id: "\(repo.refreshSeq)|\(repo.bodySeq)|\(key)|\(day.loaded)|\(day.stressLevel ?? -1)|\(day.vitals.count)|\(units)") { await read() }
    }

    private func read() async {
        guard day.loaded else { return }
        let rows = repo.days.filter { $0.day <= key }.suffix(NoopSixReading.days)
        let steps = NoopTodayTileView.steps(on: key, days: repo.days)
        var next: [NoopSixReading] = [
            .night(.hrv, day.vitals.first { $0.key == "hrv" }, recent: rows.compactMap(\.avgHrv)),
            .night(.resting, day.vitals.first { $0.key == "rhr" }, recent: rows.compactMap { $0.restingHr.map(Double.init) }),
            .night(.breathing, day.vitals.first { $0.key == "resp" }, recent: rows.compactMap(\.respRateBpm)),
            .steps(steps.count, usual: steps.usual, recent: rows.compactMap { $0.steps.map(Double.init) }),
            .stress(day.stressLevel, recent: day.stressTimeline.compactMap(\.level))
        ]
        let system = UnitSystem(rawValue: units) ?? .metric
        let end = (Repository.dayKeyDate(key).map { Int($0.timeIntervalSince1970) } ?? 0) + 86_400
        let weights = await NoopTodayTileView.weights(repo: repo).filter { navigation.todayDayOffset == 0 || $0.ts < end }
        guard !Task.isCancelled else { return }
        next.append(.weight(weights.map(\.value), change: NoopTodayTileView.weightChange(weights, units: system), units: system))
        readings = next
    }

    private func open(_ kind: NoopSixReading.Kind) {
        NoopHaptics.play(.tick)
        switch kind {
        case .hrv: navigation.metricSheet = NoopMetricSheetRequest(metricID: "my-whoop:hrv", group: "marker", peers: noopRecoveryIDs)
        case .resting: navigation.metricSheet = NoopMetricSheetRequest(metricID: "my-whoop:rhr", group: "marker", peers: noopRecoveryIDs)
        case .breathing: navigation.metricSheet = NoopMetricSheetRequest(metricID: "my-whoop:resp_rate", group: "marker", peers: noopRecoveryIDs)
        case .steps: navigation.metricSheet = NoopTodayTileView.markerSheet(.steps)
        case .weight: navigation.metricSheet = NoopTodayTileView.markerSheet(.weight)
        case .stress: navigation.stressSheetPresented = true
        }
    }
}
