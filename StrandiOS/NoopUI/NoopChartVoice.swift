#if os(iOS)
import SwiftUI
import StrandDesign

/// What VoiceOver says for a chart, and the audio graph it plays: one sentence for the whole chart, so nobody
/// steps through hundreds of marks. `noopChartVoice` attaches it to any chart.
struct NoopChartVoice {
    /// What the chart shows, translated.
    var title: String
    var points: [(x: Double, y: Double)]
    /// A reading in words, with its unit.
    var value: (Double) -> String
    /// Where a point sits on the x axis: a day, a clock time, "3 nights ago".
    var place: (Double) -> String
    /// The usual range or the target, as a sentence without its full stop.
    var usual: String?
    /// Anything else the drawing says in words of its own.
    var notes: [String] = []
    /// False where the page moves through the readings itself and says each one.
    var saysLatest = true
    /// False for a running total, which can only rise.
    var saysTrend = true
    /// The x axis when it is not time.
    var axis = String(localized: "Time")

    init(title: String, points: [(x: Double, y: Double)], usual: String? = nil,
         value: @escaping (Double) -> String, place: @escaping (Double) -> String) {
        self.title = title
        self.points = points.filter { $0.x.isFinite && $0.y.isFinite }.sorted { $0.x < $1.x }
        self.usual = usual
        self.value = value
        self.place = place
    }

    /// Dated readings: clock times within a day and a half, days beyond.
    init(title: String, dated: [(date: Date, value: Double)], usual: String? = nil, value: @escaping (Double) -> String) {
        let points = dated.map { (x: $0.date.timeIntervalSinceReferenceDate, y: $0.value) }
        let span = (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0)
        self.init(title: title, points: points, usual: usual, value: value) { x in
            let date = Date(timeIntervalSinceReferenceDate: x)
            return span < 36 * 3600 && span > 0 ? AppClock.hourMinuteFormatter().string(from: date)
                : date.formatted(date: .long, time: .omitted)
        }
    }

    /// "Usual range 52 ms to 71 ms".
    static func usualRange(_ low: String, _ high: String) -> String { String(localized: "Usual range \(low) to \(high)") }

    /// All but the title: the period, the latest reading, the usual range and the trend.
    var details: String {
        guard let first = points.first, let last = points.last else { return String(localized: "No readings in this period") }
        var parts: [String] = []
        if points.count > 1 { parts.append(String(localized: "From \(place(first.x)) to \(place(last.x))")) }
        if saysLatest { parts.append(String(localized: "Latest \(value(last.y))")) }
        if let usual { parts.append(usual) }
        if saysTrend {
            switch ChartTrend.of(points.map(\.y)) {
            case .rising: parts.append(String(localized: "Rising over this period"))
            case .falling: parts.append(String(localized: "Falling over this period"))
            case .steady: parts.append(String(localized: "Steady over this period"))
            case nil: break
            }
        }
        return (parts + notes).joined(separator: ". ")
    }

    var plan: AudioGraphPlan {
        AudioGraphPlan.series(title: title, xLabel: axis, yLabel: title,
                              points: points.map { AudioGraphPoint(x: $0.x, y: $0.y, label: place($0.x)) })
    }
}

extension View {
    /// Makes a chart one VoiceOver element with a spoken summary and an audio graph. `voice` runs only while
    /// VoiceOver is on, or when the audio graph is opened; everyone else pays for the title alone.
    func noopChartVoice(_ title: String, _ voice: @escaping () -> NoopChartVoice) -> some View {
        modifier(NoopChartVoiceModifier(title: title, voice: voice))
    }
}

private struct NoopChartVoiceModifier: ViewModifier {
    let title: String
    let voice: () -> NoopChartVoice
    @Environment(\.accessibilityVoiceOverEnabled) private var speaking

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: speaking ? voice().details : ""))
            .noopAudioGraph(voice)
    }
}

extension View {
    /// The audio graph alone, for a chart that already speaks for itself.
    func noopAudioGraph(_ voice: @escaping () -> NoopChartVoice) -> some View {
        audioGraph { let v = voice(); return AudioGraphSpeech(plan: v.plan, summary: v.details, value: v.value) }
    }
}
#endif
