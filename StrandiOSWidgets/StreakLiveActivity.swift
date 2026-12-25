import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for a streak about to end: the time left until midnight, ticking on its own, and what
/// keeps it. Turns to a tick when a session counts.
struct StreakLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StreakActivityAttributes.self) { context in
            HStack(spacing: 14) {
                streakGlyph(context.state.phase)
                    .font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(context.state.detail)
                        .font(.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if context.state.phase == .atRisk {
                    VStack(alignment: .trailing, spacing: 0) {
                        streakTimeLeft(until: context.state.deadline)
                            .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(StrandPalette.statusWarning)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 92, alignment: .trailing)
                        Text("left")
                            .font(.caption2)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .padding()
            .activityBackgroundTint(StrandPalette.surfaceBase)
            .activitySystemActionForegroundColor(StrandPalette.textPrimary)
            .widgetURL(WidgetLink.you.url)
        } dynamicIsland: { context in
            // One line when expanded, as the sync island keeps it: the flash on start stays a short pill.
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(context.state.title) } icon: { streakGlyph(context.state.phase) }
                        .font(.subheadline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.phase == .atRisk {
                        streakTimeLeft(until: context.state.deadline)
                            .font(.system(.subheadline, design: .rounded).monospacedDigit())
                            .foregroundStyle(StrandPalette.statusWarning)
                            .frame(maxWidth: 80, alignment: .trailing)
                    }
                }
            } compactLeading: {
                streakGlyph(context.state.phase)
            } compactTrailing: {
                if context.state.phase == .atRisk {
                    streakTimeLeft(until: context.state.deadline)
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.statusWarning)
                        .frame(maxWidth: 56)
                } else {
                    Text("\(context.state.days)").monospacedDigit()
                }
            } minimal: {
                streakGlyph(context.state.phase)
            }
            .widgetURL(WidgetLink.you.url)
        }
    }
}

/// Counts down on its own to the deadline; no pushes needed to keep it moving.
func streakTimeLeft(until deadline: Date) -> some View {
    Text(timerInterval: Date.now...max(deadline, Date.now), countsDown: true)
}

@ViewBuilder
func streakGlyph(_ phase: StreakActivityAttributes.Phase) -> some View {
    switch phase {
    case .atRisk:
        Image(systemName: "flame.fill").foregroundStyle(StrandPalette.statusWarning)
    case .kept:
        Image(systemName: "checkmark.circle.fill").foregroundStyle(StrandPalette.statusPositive)
    }
}
