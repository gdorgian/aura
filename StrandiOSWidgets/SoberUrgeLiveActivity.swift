import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for an urge under way. iOS moves its ring by itself, so it costs no updates.
struct SoberUrgeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SoberUrgeActivityAttributes.self) { context in
            SoberUrgeActivityLook.lockScreen(context.state, over: context.isStale)
                .padding()
                .activityBackgroundTint(StrandPalette.surfaceBase)
                .activitySystemActionForegroundColor(StrandPalette.textPrimary)
                .widgetURL(WidgetLink.soberUrge(open: context.state.urge).url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { SoberUrgeActivityLook.expandedLeading(context.state) }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale { SoberUrgeActivityLook.buttons(context.state).padding(.horizontal, 4) }
                }
            } compactLeading: {
                SoberUrgeActivityLook.glyph
            } compactTrailing: {
                SoberUrgeActivityLook.ring(context.state, side: 20)
            } minimal: {
                SoberUrgeActivityLook.ring(context.state, side: 20)
            }
            .widgetURL(WidgetLink.soberUrge(open: context.state.urge).url)
        }
    }
}

/// The urge's faces, shared by its own banner and Aura's (`AuraBannerFocusFaces`). No digits: nothing here counts down.
enum SoberUrgeActivityLook {
    static let tint = Color(hex: "#8FD3F5")

    static var glyph: some View { Image(systemName: "wind").foregroundStyle(tint) }

    static func ring(_ s: SoberUrgeActivityAttributes.ContentState, side: CGFloat) -> some View {
        ProgressView(timerInterval: s.startedAt...max(s.until, s.startedAt.addingTimeInterval(1)), countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            if side > 30 { glyph } else { EmptyView() }
        }
        .progressViewStyle(.circular)
        .tint(tint)
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// `over`: its half hour is up while Aura was not running to take it away.
    static func lockScreen(_ s: SoberUrgeActivityAttributes.ContentState, over: Bool = false) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                ring(s, side: 44)
                Text("Take your time")
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            if !over { buttons(s) }
        }
    }

    static func expandedLeading(_ s: SoberUrgeActivityAttributes.ContentState) -> some View {
        Label { Text("Take your time") } icon: { glyph }
            .font(.subheadline).lineLimit(1).padding(.leading, 6)
    }

    static func buttons(_ s: SoberUrgeActivityAttributes.ContentState) -> some View {
        HStack(spacing: 8) {
            Button(intent: PassUrgeIntent(urge: s.urge)) {
                Text("Passed").modifier(Face(ink: tint, fill: tint.opacity(0.18)))
            }
            Button(intent: OpenUrgeIntent(urge: s.urge)) {
                Text("Open").modifier(Face(ink: .white, fill: .white.opacity(0.13)))
            }
        }
        .buttonStyle(.plain)
    }

    private struct Face: ViewModifier {
        let ink: Color
        let fill: Color

        func body(content: Content) -> some View {
            content
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(fill, in: Capsule())
        }
    }
}
