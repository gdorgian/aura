import SwiftUI
import WidgetKit
import StrandDesign

// MARK: - Lock Screen scores
//
// One score per widget, the same three faces for each: a ring with the glyph and figure inside, a line
// with the time it was read, or one inline phrase. Scores with a fixed scale fill the ring; HRV and resting
// heart rate have no honest full mark, so they show the figure without a ring.

enum LockScore: CaseIterable {
    case strain, recovery, sleepScore, hrv, restingHr, stress, strapBattery

    var title: String {
        switch self {
        case .strain: String(localized: "Strain")
        case .recovery: String(localized: "Recovery")
        case .sleepScore: String(localized: "Sleep score")
        case .hrv: String(localized: "HRV")
        case .restingHr: String(localized: "Resting HR")
        case .stress: String(localized: "Stress")
        case .strapBattery: String(localized: "Wearable")
        }
    }

    var symbol: String {
        switch self {
        case .strain: "figure.strengthtraining.traditional"
        case .recovery: "bolt.heart.fill"
        case .sleepScore: "moon.fill"
        case .hrv: "waveform.path.ecg"
        case .restingHr: "heart.fill"
        case .stress: "brain.head.profile"
        case .strapBattery: "battery.75percent"
        }
    }

    var link: WidgetLink {
        switch self {
        case .strain: .strain
        case .recovery: .recovery
        case .sleepScore: .sleep
        case .hrv: .vitals
        case .restingHr: .heart
        case .stress: .stress
        case .strapBattery: .strap
        }
    }

    var color: Color {
        switch self {
        case .strain: StrandPalette.effortColor
        case .recovery: StrandPalette.chargeColor
        case .sleepScore: StrandPalette.restColor
        case .hrv, .restingHr: PanelInk.blue
        case .stress: StrandPalette.statusWarning
        case .strapBattery: StrandPalette.statusPositive
        }
    }

    /// The figure as the app shows it, or nil when there is nothing to show.
    func figure(_ snap: WidgetSnapshot, now: Date) -> String? {
        switch self {
        case .strain: snap.effortDisplay ?? snap.effort.map(String.init)
        case .recovery: snap.recovery.map { "\($0)%" }
        case .sleepScore: snap.rest.map(String.init)
        case .hrv: snap.hrv.map(String.init)
        case .restingHr: snap.restingHr.map(String.init)
        case .stress: stressLevel(snap, now: now).map(StressTrace.formatLevel)
        case .strapBattery: snap.batteryPct.map { "\($0)%" }
        }
    }

    /// How full the ring is, 0…1; nil for a score drawn without a ring.
    func fill(_ snap: WidgetSnapshot, now: Date) -> Double? {
        let value: Double? = switch self {
        case .strain: snap.effort.map { Double($0) / 100 }
        case .recovery: snap.recovery.map { Double($0) / 100 }
        case .sleepScore: snap.rest.map { Double($0) / 100 }
        case .stress: stressLevel(snap, now: now).map { $0 / StressTrace.domainMax }
        case .strapBattery: snap.batteryPct.map { Double($0) / 100 }
        case .hrv, .restingHr: nil
        }
        return value.map { min(1, max(0, $0)) } ?? (hasRing ? 0 : nil)
    }

    var hasRing: Bool { self != .hrv && self != .restingHr }

    /// The words after the figure on the line and inline faces.
    var unit: String? {
        switch self {
        case .hrv: "ms"
        case .restingHr: "bpm"
        case .stress: String(localized: "of 3")
        default: nil
        }
    }

    /// Today's latest stress level; a curve from a day that is over is dropped.
    private func stressLevel(_ snap: WidgetSnapshot, now: Date) -> Double? {
        snap.stressCurve(now: now).last(where: { $0.level != nil })?.level
    }
}

struct LockScoreView: View {
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.widgetRenderingMode) private var systemRenderingMode
    /// Set only by the Debug widget board, which renders every family inside the app.
    var familyOverride: WidgetFamily? = nil
    var renderingOverride: WidgetRenderingMode? = nil
    let score: LockScore
    let snap: WidgetSnapshot
    let date: Date

    private var family: WidgetFamily { familyOverride ?? systemFamily }
    private var renderingMode: WidgetRenderingMode { renderingOverride ?? systemRenderingMode }
    private var figure: String? { score.figure(snap, now: date) }
    private var tint: Color { renderingMode == .fullColor ? score.color : .primary }

    var body: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default: circular
        }
    }

    @ViewBuilder
    private var circular: some View {
        let inside = VStack(spacing: 0) {
            Image(systemName: score.symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(figure?.replacingOccurrences(of: "%", with: "") ?? "–")
                .contentTransition(.numericText())
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
        }
        Group {
            if let fill = score.fill(snap, now: date) {
                Gauge(value: fill) { Image(systemName: score.symbol) } currentValueLabel: { inside }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(tint)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    inside
                }
            }
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(score.title))
        .accessibilityValue(Text(spoken))
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            ZStack {
                if let fill = score.fill(snap, now: date) {
                    Gauge(value: fill) { Image(systemName: score.symbol) } currentValueLabel: {
                        Image(systemName: score.symbol).font(.system(size: 14, weight: .semibold))
                    }
                        .gaugeStyle(.accessoryCircularCapacity)
                        .tint(tint)
                } else {
                    AccessoryWidgetBackground().clipShape(Circle())
                    Image(systemName: score.symbol).font(.system(size: 16, weight: .semibold))
                }
            }
            .widgetAccentable()
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(score.title)
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(figure ?? "–")
                        .contentTransition(.numericText())
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if figure != nil, let unit = score.unit {
                        Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                Text(updatedLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var inline: some View {
        Label("\(score.title) \(figure ?? "–")\(figure != nil && score.unit != nil ? " " + score.unit! : "")",
              systemImage: score.symbol)
    }

    private var spoken: String {
        guard let figure else { return String(localized: "Not available yet") }
        return [figure, score.unit].compactMap { $0 }.joined(separator: " ")
    }

    /// Every figure is only as fresh as the app's last publish, so the line says when that was.
    private var updatedLine: String {
        guard figure != nil, snap.updated > .distantPast else { return String(localized: "Open Aura to read it") }
        if score == .restingHr, let week = snap.restingHrWeek?.compactMap({ $0 }), week.count >= 3 {
            return String(localized: "week average \(week.reduce(0, +) / week.count)")
        }
        return String(localized: "as of \(snap.updated.formatted(date: .omitted, time: .shortened))")
    }
}
