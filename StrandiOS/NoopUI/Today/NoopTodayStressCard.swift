#if os(iOS)
import StrandAnalytics
import SwiftUI

/// Today's stress on its own card, for a Today without Your day: the level now in its
/// band's colour, the day's half hours as bars, and the time spent high. Opens the stress sheet.
struct NoopTodayStressCard: View {
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(AppModel.self) private var app: AppModel?
    let timeline: [NoopDayRecord.StressPoint]
    let open: () -> Void

    private var current: Double? { timeline.last(where: { $0.level != nil })?.level }
    private var highMinutes: Int { timeline.filter { ($0.level ?? 0) >= DaytimeStress.highBandFloor }.count * 30 }
    private var tone: Color { current.map(NoopStressPalette.color) ?? NoopStressPalette.low }

    var body: some View {
        Button {
            NoopHaptics.play(.tick)
            open()
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "gauge.with.dots.needle.50percent").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tone)
                        .frame(width: 28, height: 28).background(tone.opacity(0.16), in: Circle())
                    Text("Stress").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer()
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                if let current {
                    reading(current)
                    bars
                } else {
                    Text(NoopStraps.fitbitOnly(app?.deviceRegistry?.devices ?? []) ? "Stress isn't scored from a Fitbit's heart rate."
                         : "Stress reads once the strap has about an hour of heart rate while you're still.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardCopy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [tone.opacity(0.16), NoopHTMLColor.card(sky: skyBehind)], startPoint: .topLeading, endPoint: .bottomTrailing)), inset: 18)
            .noopCardRim(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(tone.opacity(0.25), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(current.map { String(localized: "Stress \(NoopStressPalette.name($0)) now") } ?? String(localized: "Stress"))
    }

    private func reading(_ level: Double) -> some View {
        let shown: String = NoopStressPalette.shown(level).formatted(.number.precision(.fractionLength(1)))
        let high: String = highMinutes > 0 ? String(localized: "\(NoopStressSheet.clock(highMinutes)) high so far")
                                           : String(localized: "Nothing high yet")
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(shown)
                .noopCardFont(.outfit(NoopType.title2, weight: .light)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
            Text(NoopStressPalette.name(level).noopLocalized)
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopStressPalette.word(level))
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(NoopStressPalette.high).frame(width: 6, height: 6)
                Text(high).noopCardFont(.sans(NoopType.caption)).monospacedDigit().foregroundStyle(.noopCardCopy)
            }
        }
    }

    /// One bar per half hour: its height and colour the level; moving and unread half hours stay low and grey.
    private var bars: some View {
        let color = NoopStressPalette.scale
        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(timeline.enumerated()), id: \.offset) { _, p in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(p.level.map(color) ?? Color.white.opacity(p.masked ? 0.14 : 0.07))
                    .frame(height: p.level.map { 6 + CGFloat(min(3, $0) / 3) * 34 } ?? 4)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 40, alignment: .bottom)
    }
}
#endif
