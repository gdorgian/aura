import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for a jet lag plan: the step to take now and when it ends. Kept to one short row, so it also
/// reads as the small pill under the camera on the lock screen of a folding phone. Nothing moves on its own: once
/// the step's end passes (the stale date) it shows the step after it until Aura updates it.
struct JetLagLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JetLagActivityAttributes.self) { context in
            JetLagActivityLook.lockScreen(JetLagActivityLook.step(context), meter: context.state.meter)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .activityBackgroundTint(StrandPalette.surfaceBase)
                .activitySystemActionForegroundColor(StrandPalette.textPrimary)
                .widgetURL(JetLagActivityLook.link)
        } dynamicIsland: { context in
            let step = JetLagActivityLook.step(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(step.title) } icon: { JetLagActivityLook.glyph(step) }
                        .font(.subheadline).lineLimit(1).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(step.ends, style: .time)
                        .font(.system(.subheadline, design: .rounded).monospacedDigit())
                        .foregroundStyle(JetLagActivityLook.tint)
                        .padding(.trailing, 6)
                }
            } compactLeading: {
                JetLagActivityLook.glyph(step)
            } compactTrailing: {
                Text(step.ends, style: .time).monospacedDigit().foregroundStyle(JetLagActivityLook.tint).frame(maxWidth: 64)
            } minimal: {
                JetLagActivityLook.glyph(step)
            }
            .widgetURL(JetLagActivityLook.link)
        }
    }
}

enum JetLagActivityLook {
    static let tint = Color(hex: "#7FA8E8")
    static let link = WidgetLink(route: "jetlag").url

    /// The step to show: the next one once the current one has ended.
    static func step(_ context: ActivityViewContext<JetLagActivityAttributes>) -> JetLagActivityAttributes.Step {
        context.isStale ? (context.state.next ?? context.state.now) : context.state.now
    }

    static func glyph(_ step: JetLagActivityAttributes.Step) -> some View {
        Image(systemName: step.symbol).foregroundStyle(tint)
    }

    static func lockScreen(_ step: JetLagActivityAttributes.Step, meter: String?) -> some View {
        HStack(spacing: 12) {
            glyph(step)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(step.detail)
                    .font(.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let meter {
                Text(meter)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
