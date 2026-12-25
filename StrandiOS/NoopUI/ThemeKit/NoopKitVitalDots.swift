import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - A vital sign as sixty nights over your normal zone

enum NoopKitNights {
    static let count = 60

    /// The nights before the one shown and that one last, oldest first, in the unit the card shows. A night without a
    /// reading leaves its place empty.
    static func of(_ vital: NoopVital, in days: [DailyMetric], to last: String, fahrenheit: Bool, calendar: Calendar = .current) -> [Double?] {
        let absolute = vital.window == "overnight average"
        func value(_ day: DailyMetric) -> Double? {
            switch vital.key {
            case "rhr": return day.restingHr.map(Double.init)
            case "hrv": return day.avgHrv
            case "resp": return day.respRateBpm
            case "spo2": return day.spo2Pct
            case "skin":
                // An import can write the temperature itself where others write how far it is from normal.
                guard let c = day.skinTempDevC, VitalBands.isAbsoluteSkinTemp(c) == absolute else { return nil }
                return !fahrenheit ? c : absolute ? UnitFormatter.celsiusToFahrenheit(c) : UnitFormatter.celsiusDeltaToFahrenheit(c)
            default: return nil
            }
        }
        guard let end = noon(of: last, calendar) else { return [vital.value] }
        let recent = days.suffix(count + 40).reduce(into: [String: Double]()) { $0[$1.day] = value($1) }
        return (1..<count).reversed().map { back in
            calendar.date(byAdding: .day, value: -back, to: end).flatMap { recent[Repository.localDayKey($0)] }
        } + [vital.value]
    }

    /// Noon of "yyyy-MM-dd", so a change of the clocks never moves it to another day.
    private static func noon(of key: String, _ calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

struct NoopKitNightsCard: View {
    let recipe: NoopThemeRecipe
    let vital: Act2Vital
    let topic: NoopGlowTopic
    @Environment(Repository.self) private var repo
    @State private var nights: [Double?] = []

    /// Oxygen is air, and the skin's temperature is warmth.
    private var color: Color { recipe.tone(["spo2": .breath, "skin": .energy][vital.key] ?? topic) }
    private var verdict: Color { Color(hex: vital.outside ? recipe.scores.medium : recipe.scores.high) }
    private var symbol: String {
        ["rhr": "heart.fill", "hrv": "waveform.path.ecg", "resp": "wind", "spo2": "lungs.fill", "skin": "thermometer.medium"][vital.key] ?? "circle.fill"
    }
    private var word: String {
        guard vital.outside, let reading = vital.reading else { return String(localized: vital.outside ? "Outside your normal" : "Normal") }
        return reading.value > reading.high ? String(localized: "Above normal") : String(localized: "Below normal")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(color).accessibilityHidden(true)
                Text(vital.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(verdict).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 4).background(verdict.opacity(0.16), in: Capsule())
            }
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                NoopOutlineFigure(text: "\(vital.value.noopLocalized) \(vital.unit.noopLocalized)", size: 34, unitColor: recipe.quiet).foregroundStyle(recipe.letters)
                Spacer(minLength: NoopSpace.xs)
                Text(vital.baselineLabel.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(recipe.quiet)
                    .multilineTextAlignment(.trailing)
            }
            if let reading = vital.reading {
                HStack(alignment: .center, spacing: NoopSpace.xs) {
                    Canvas { g, size in
                        NoopKitNightDots.draw(g, size, nights: nights.isEmpty ? [reading.value] : nights, low: reading.low, high: reading.high, color: color, now: verdict, middle: recipe.letters)
                    }
                    .frame(height: 74).accessibilityHidden(true)
                    VStack(alignment: .trailing, spacing: NoopSpace.s) {
                        Text(verbatim: vital.highLabel)
                        Text(verbatim: vital.lowLabel)
                    }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit().foregroundStyle(recipe.quiet)
                }
            }
            HStack {
                Text("60 nights")
                Spacer()
                Text(vital.window.noopLocalized).multilineTextAlignment(.trailing)
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet)
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .noopFrontTask(id: "\(vital.day)|\(vital.value)|\(repo.refreshSeq)") {
            guard let reading = vital.reading else { return }
            let days = Array(repo.days.suffix(NoopKitNights.count + 40)), last = vital.day, fahrenheit = vital.unit.hasSuffix("F")
            nights = await Task.detached { NoopKitNights.of(reading, in: days, to: last, fahrenheit: fahrenheit) }.value
        }
    }
}

enum NoopKitNightDots {
    /// The band is the wearer's own normal zone; each night is a dot, brighter outside it; the line is the average of ten.
    static func draw(_ g: GraphicsContext, _ size: CGSize, nights: [Double?], low: Double, high: Double, color: Color, now: Color, middle: Color) {
        guard let last = nights.last ?? nil, high > low else { return }
        let span = high - low, all = nights.compactMap { $0 }
        // A far reading stretches the scale up to twice the zone's own height each way; past that it stands at the edge.
        let floor = max(min(low - span * 0.5, (all.min() ?? low) - span * 0.1), low - span * 2)
        let roof = min(max(high + span * 0.5, (all.max() ?? high) + span * 0.1), high + span * 2)
        func y(_ v: Double) -> CGFloat { min(size.height - 7, max(7, size.height * CGFloat(1 - (v - floor) / (roof - floor)))) }
        func x(_ i: Int) -> CGFloat { nights.count < 2 ? size.width - 9 : 3 + (size.width - 12) * CGFloat(i) / CGFloat(nights.count - 1) }
        g.fill(Path(roundedRect: CGRect(x: 0, y: y(high), width: size.width, height: y(low) - y(high)), cornerRadius: 3), with: .color(color.opacity(0.16)))
        for (i, night) in nights.enumerated().dropLast() {
            guard let night else { continue }
            g.fill(Path(ellipseIn: CGRect(x: x(i) - 1.9, y: y(night) - 1.9, width: 3.8, height: 3.8)), with: .color(color.opacity(night > high || night < low ? 0.95 : 0.5)))
        }
        // The line breaks where ten nights hold fewer than four readings.
        var run: [CGPoint] = []
        func close() {
            if run.count > 1 { g.stroke(NoopKitFootLine.curve(run), with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)) }
            run = []
        }
        for i in nights.indices {
            let window = nights[max(0, i - 9)...i].compactMap { $0 }
            if window.count >= 4 { run.append(CGPoint(x: x(i), y: y(window.reduce(0, +) / Double(window.count)))) } else { close() }
        }
        close()
        g.kitNow(CGPoint(x: x(nights.count - 1), y: y(last)), now, 5.5, middle)
    }
}
