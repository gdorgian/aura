import SwiftUI
import StrandAnalytics
import WhoopStore

/// Settings › Sleep › Your sleep need: Aura's estimate, printed, then 6 h to 9 h. The current choice has a check;
/// a tap saves and closes.
struct NoopSleepNeedSheet: View {
    /// Aura's estimate and the nights it learned from, read once when the sheet opens (`readEstimate(days:)`).
    struct Estimate: Equatable {
        let minutes: Double
        let nights: Int
    }

    let estimate: Estimate
    /// The wearer's own need in minutes; nil while Aura's estimate is used.
    let chosen: Int?
    /// Minutes, or 0 for Aura's estimate (`SleepNeedPrefs`).
    let pick: (Int) -> Void
    let close: () -> Void

    /// The first guess at the sheet's height; `noopFloatingSheet` keeps the measured one after the first open.
    static let height: CGFloat = 600

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @MainActor static func readEstimate(days: [DailyMetric]) -> Estimate {
        // Settings builds the sheet in its body, which runs again while the sheet is open: the same days (the
        // same array, compared by identity first) return the estimate already worked out.
        if let read = lastRead, read.days == days { return read.estimate }
        let estimate = Estimate(minutes: SleepModel.estimatedNeedMin(days: days),
                                nights: days.filter { ($0.totalSleepMin ?? 0) > 0 }.count)
        lastRead = (days, estimate)
        return estimate
    }
    @MainActor private static var lastRead: (days: [DailyMetric], estimate: Estimate)?

    /// The Settings row's value: "8h 15m · estimate" or "7h 30m · yours".
    static func rowValue(needMin: Double, setByYou: Bool) -> String {
        let need = NoopRestRecord.duration(needMin)
        return setByYou ? String(localized: "\(need) · yours") : String(localized: "\(need) · estimate")
    }

    var body: some View {
        let estimated = NoopRestRecord.duration(estimate.minutes)
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "Your sleep need", close: close)
                .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.xs)
            Text(estimate.nights >= AnalyticsEngine.Rest.minNeedNights
                 ? String(localized: "Aura’s estimate for you: \(estimated), from your last \(estimate.nights) nights.")
                 : String(localized: "Aura’s estimate for you: \(estimated), the usual adult need until Aura has seen \(AnalyticsEngine.Rest.minNeedNights) nights."))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                row(String(localized: "Use Aura’s estimate (\(estimated))"), minutes: 0, on: chosen == nil)
                ForEach(SleepNeedPrefs.choices, id: \.self) { minutes in
                    Divider().overlay(NoopHTMLColor.border)
                    row(NoopRestRecord.duration(Double(minutes)), minutes: minutes, on: chosen == minutes)
                }
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .background(NoopHTMLColor.card(sky: !reduceTransparency))
            .clipShape(RoundedRectangle(cornerRadius: NoopSettingsRow.cardRadius, style: .continuous))
            Text("Sleep debt and Rest measure against this.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopSettingsColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, NoopSpace.xxs)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
    }

    private func row(_ title: String, minutes: Int, on: Bool) -> some View {
        Button {
            NoopHaptics.play(.tick)
            pick(minutes)
            close()
        } label: {
            HStack(spacing: NoopSpace.s) {
                NoopRowTitle(text: title)
                Spacer(minLength: NoopSpace.xs)
                if on {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(NoopSettingsColor.tileBlue)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, NoopSettingsRow.verticalPadding)
            .frame(minHeight: NoopSettingsRow.minHeight)
        }
        .buttonStyle(NoopSettingsRowPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
