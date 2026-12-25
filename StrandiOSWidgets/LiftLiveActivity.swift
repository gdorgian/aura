import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Aura's one Lift presentation on the Lock Screen and in every Dynamic Island size.
///
/// It carries the session's one step (log the set, or start the next once a rest is over), pause, and the
/// rest's +30 s; finishing opens the app, where the effort is rated. A tap anywhere else opens `lift-live`. Every word, clock anchor and progress value comes from the same
/// `LiftSessionController.Presentation` that feeds the in-app bar.
struct LiftLiveActivity: Widget {
    private let banner = LiftBanner()

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiftActivityAttributes.self) { context in
            banner.lockScreen(context.state)
                .activityBackgroundTint(NoopPalette.canvas)
                .activitySystemActionForegroundColor(NoopPalette.textPrimary)
                .widgetURL(URL(string: "noop://lift-live"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    banner.expandedLeading(context.state)
                        // Inset from the island's curved top corners, which clip anything flush to them.
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 5) {
                        banner.totalClock(context.state)
                        Image(systemName: "clock.fill").font(.system(size: 12)).foregroundStyle(NoopPalette.textSecondary)
                    }
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    banner.expandedBottom(context.state)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
            } compactLeading: {
                banner.stateMark(context.state, size: 7)
                    .frame(width: 18, height: 18)
            } compactTrailing: {
                banner.clock(context.state, compact: true)
                    .frame(minWidth: 36, alignment: .trailing)
            } minimal: {
                banner.stateMark(context.state, size: 8)
                    .frame(width: 22, height: 22)
            }
            .widgetURL(URL(string: "noop://lift-live"))
        }
    }
}
