import SwiftUI

/// Fitness tab › Routes and apps: the same
/// four rows as the first group of Settings › Fitness. Each opens the sheet that Settings opens.
struct NoopRoutesAndAppsSheet: View {
    let close: () -> Void

    /// The first guess at the sheet's height; `noopFloatingSheet` keeps the measured one after the first open.
    static let height: CGFloat = 420

    private enum Link: String, Identifiable {
        case routePrivacy, hevy, strava, intervals
        var id: String { rawValue }
    }

    @State private var open: Link?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSheetHeader(title: "Routes and apps", close: close)
                .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.xs)
            Text("Who sees your routes, and the apps your sessions go to and come from.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                row(.routePrivacy, "Route privacy", symbol: NoopSettingsGlyph.hidden.rawValue, on: false)
                divider
                row(.hevy, "Hevy", symbol: NoopSettingsGlyph.workoutLog.rawValue, on: HevySync.shared.hasKey)
                divider
                row(.strava, "Strava", symbol: NoopSettingsGlyph.route.rawValue, on: StravaSync.shared.isConnected)
                divider
                row(.intervals, "Intervals.icu", symbol: NoopSettingsGlyph.bars.rawValue, on: IntervalsSync.shared.isConnected)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .background(NoopHTMLColor.card(sky: !reduceTransparency))
            .clipShape(RoundedRectangle(cornerRadius: NoopSettingsRow.cardRadius, style: .continuous))
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
        .sheet(item: $open) { link in
            switch link {
            case .routePrivacy: NoopRoutePrivacyScreen().noopSheet()
            case .hevy: NoopHevyScreen().noopSheet()
            case .strava: NoopStravaScreen().noopSheet()
            case .intervals: NoopIntervalsScreen().noopSheet()
            }
        }
    }

    private var divider: some View {
        Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset)
    }

    /// The Settings row: the Routes and apps tile, the title, "On" once the app is connected, a chevron.
    private func row(_ link: Link, _ title: String, symbol: String, on: Bool) -> some View {
        Button { open = link } label: {
            HStack(spacing: NoopSettingsRow.spacing) {
                NoopSettingsTile(symbol: symbol, tint: Color(hex: 0xEF7A5A))
                NoopSettingsTitleValue(title: title, value: on ? "On" : nil)
                NoopChevron()
            }
            .padding(.vertical, NoopSettingsRow.verticalPadding)
            .frame(minHeight: NoopSettingsRow.minHeight)
        }
        .buttonStyle(NoopSettingsRowPressStyle())
    }
}
