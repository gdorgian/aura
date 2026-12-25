import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for the evening: the time left until lights out. The system's timer text counts down on its own;
/// once the time has come (the stale date) the row says it is time for bed and counts nothing.
struct BedtimeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BedtimeActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "moon.fill")
                    .foregroundStyle(BedtimeActivityLook.tint)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 32, height: 32)
                    .background(BedtimeActivityLook.tint.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(context.isStale ? context.state.after : context.state.title)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let detail = context.state.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                BedtimeActivityLook.left(context)
                    .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(BedtimeActivityLook.tint)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 96, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .activityBackgroundTint(StrandPalette.surfaceBase)
            .activitySystemActionForegroundColor(StrandPalette.textPrimary)
            .widgetURL(BedtimeActivityLook.link)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(context.isStale ? context.state.after : context.state.title) } icon: { BedtimeActivityLook.glyph }
                        .font(.subheadline).lineLimit(1).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BedtimeActivityLook.left(context)
                        .font(.system(.subheadline, design: .rounded).monospacedDigit())
                        .foregroundStyle(BedtimeActivityLook.tint)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 72, alignment: .trailing)
                        .padding(.trailing, 6)
                }
            } compactLeading: {
                BedtimeActivityLook.glyph
            } compactTrailing: {
                BedtimeActivityLook.left(context)
                    .monospacedDigit().foregroundStyle(BedtimeActivityLook.tint)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 60)
            } minimal: {
                BedtimeActivityLook.glyph
            }
            .widgetURL(BedtimeActivityLook.link)
        }
    }
}

private enum BedtimeActivityLook {
    static let tint = Color(hex: "#9AA7E0")
    static let link = WidgetLink(route: "alarm", parent: "tonight").url

    static var glyph: some View { Image(systemName: "moon.fill").foregroundStyle(tint) }

    @ViewBuilder
    static func left(_ context: ActivityViewContext<BedtimeActivityAttributes>) -> some View {
        if !context.isStale { Text(timerInterval: Date.now...max(context.state.at, Date.now), countsDown: true) }
    }
}
