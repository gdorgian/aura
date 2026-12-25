import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for a fast: the time fasted counting up on its own, and when the goal is reached.
struct FastLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FastActivityAttributes.self) { context in
            FastActivityLook.lockScreen(context.state)
                .padding()
                .activityBackgroundTint(StrandPalette.surfaceBase)
                .activitySystemActionForegroundColor(StrandPalette.textPrimary)
                .widgetURL(WidgetLink.fasting.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { FastActivityLook.expandedLeading(context.state) }
                DynamicIslandExpandedRegion(.trailing) { FastActivityLook.expandedTrailing(context.state) }
            } compactLeading: {
                FastActivityLook.glyph
            } compactTrailing: {
                FastActivityLook.compactTrailing(context.state)
            } minimal: {
                FastActivityLook.glyph
            }
            .widgetURL(WidgetLink.fasting.url)
        }
    }
}

/// The fast's faces, shared by its own banner and Aura's banner (`AuraBannerFocusFaces`).
enum FastActivityLook {
    static let tint = Color(hex: "#B58CFF")

    static var glyph: some View { Image(systemName: "timer").foregroundStyle(tint) }

    /// Counts up from the start with no pushes.
    static func elapsed(_ s: FastActivityAttributes.ContentState) -> some View {
        Text(timerInterval: s.startedAt...s.startedAt.addingTimeInterval(72 * 3600), countsDown: false)
    }

    static func lockScreen(_ s: FastActivityAttributes.ContentState) -> some View {
        HStack(spacing: 14) {
            ProgressView(timerInterval: s.startedAt...max(s.goalAt, s.startedAt.addingTimeInterval(1)), countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                glyph
            }
            .progressViewStyle(.circular)
            .tint(tint)
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.caption).foregroundStyle(StrandPalette.textSecondary)
                elapsed(s)
                    .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(StrandPalette.textPrimary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 8) {
                Text(s.detail)
                    .font(.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.trailing)
                if s.canEnd {
                    Button(intent: EndFastIntent()) {
                        Text("End")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundStyle(.black.opacity(0.8))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 32)
                            .background(tint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    static func expandedLeading(_ s: FastActivityAttributes.ContentState) -> some View {
        Label { Text(s.title) } icon: { glyph }
            .font(.subheadline).lineLimit(1).padding(.leading, 6)
    }

    static func expandedTrailing(_ s: FastActivityAttributes.ContentState) -> some View {
        elapsed(s)
            .font(.system(.title3, design: .rounded).monospacedDigit())
            .foregroundStyle(tint)
            .frame(maxWidth: 110, alignment: .trailing)
            .padding(.trailing, 6)
    }

    static func compactTrailing(_ s: FastActivityAttributes.ContentState) -> some View {
        elapsed(s).monospacedDigit().foregroundStyle(tint).frame(maxWidth: 64)
    }
}
