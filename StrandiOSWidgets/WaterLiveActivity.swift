import WidgetKit
import SwiftUI
import ActivityKit
import AppIntents

/// The day's water on the Lock Screen and in the Dynamic Island: a small glass that fills with the day, the
/// time until the next glass is due, and a button for the usual glass. When the wearer falls a glass behind
/// the system marks the activity stale and the water turns murky, as it does on the water screen.
struct WaterLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WaterActivityAttributes.self) { context in
            let murky = WaterActivityLook.isMurky(context)
            HStack(spacing: 14) {
                WaterActivityGlass(fraction: context.state.fraction, murky: murky)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(WaterActivityLook.litres(context.state.drankMl, digits: 2))
                            .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(PanelInk.primary)
                        Text("of \(WaterActivityLook.litres(context.state.goalMl, digits: 1)) L")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(PanelInk.copy)
                    }
                    WaterActivityLine(state: context.state, murky: murky)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                WaterActivityButton(glassMl: context.state.glassMl, murky: murky)
            }
            .padding(16)
            .activityBackgroundTint(PanelInk.surface)
            .activitySystemActionForegroundColor(PanelInk.primary)
            .widgetURL(WidgetLink.water.url)
        } dynamicIsland: { context in
            let murky = WaterActivityLook.isMurky(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        WaterActivityGlass(fraction: context.state.fraction, murky: murky)
                            .frame(width: 30, height: 30)
                        Text(WaterActivityLook.litres(context.state.drankMl, digits: 2) + " L")
                            .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WaterActivityButton(glassMl: context.state.glassMl, murky: murky)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    WaterActivityLine(state: context.state, murky: murky)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 4)
                }
            } compactLeading: {
                Image(systemName: "drop.fill").foregroundStyle(WaterActivityLook.tint(murky))
            } compactTrailing: {
                // Two decimals: one would turn a 250 ml glass into "0.2".
                Text(WaterActivityLook.litres(context.state.drankMl, digits: 2))
                    .monospacedDigit()
                    .foregroundStyle(WaterActivityLook.tint(murky))
            } minimal: {
                Image(systemName: "drop.fill").foregroundStyle(WaterActivityLook.tint(murky))
            }
            .widgetURL(WidgetLink.water.url)
        }
    }
}

enum WaterActivityLook {
    static let fresh = Color(hex: "#2A86E8")
    static let freshLight = Color(hex: "#5DB3FF")
    static let murkyTop = Color(hex: "#8F9A97")
    static let murkyBottom = Color(hex: "#4E5049")

    static func isMurky(_ context: ActivityViewContext<WaterActivityAttributes>) -> Bool {
        !context.state.goalMet && (context.isStale || context.state.behindAt <= Date.now)
    }

    static func tint(_ murky: Bool) -> Color { murky ? murkyTop : freshLight }

    static func litres(_ ml: Int, digits: Int) -> String {
        (Double(ml) / 1000).formatted(.number.precision(.fractionLength(digits)))
    }
}

/// Goal met, behind, or the time left until the next glass is due, ticking on its own.
struct WaterActivityLine: View {
    let state: WaterActivityAttributes.ContentState
    let murky: Bool

    var body: some View {
        if state.goalMet {
            Text("Goal met. Anything more is a bonus.").foregroundStyle(PanelInk.copy)
        } else if murky {
            Text("A glass behind").foregroundStyle(WaterActivityLook.murkyTop)
        } else {
            HStack(spacing: 4) {
                Text("Next glass in")
                Text(timerInterval: Date.now...max(state.behindAt, Date.now), countsDown: true)
                    .monospacedDigit()
            }
            .foregroundStyle(PanelInk.copy)
        }
    }
}

/// A round glass filled to the day's share, fresh blue or murky.
struct WaterActivityGlass: View {
    let fraction: Double
    let murky: Bool

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                Circle().fill(PanelInk.track)
                Rectangle()
                    .fill(LinearGradient(colors: murky ? [WaterActivityLook.murkyTop, WaterActivityLook.murkyBottom]
                                                       : [WaterActivityLook.freshLight, WaterActivityLook.fresh],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(height: h * max(0.06, fraction))
            }
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(PanelInk.hairline, lineWidth: 1))
        }
    }
}

/// Logs the usual glass in the app's process, without opening it.
struct WaterActivityButton: View {
    let glassMl: Int
    let murky: Bool

    var body: some View {
        Button(intent: LogDrinkIntent(drink: .water)) {
            Label("\(glassMl) ml", systemImage: "plus")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(murky ? WaterActivityLook.murkyTop : WaterActivityLook.fresh, in: Capsule())
                .foregroundStyle(murky ? Color(hex: "#1A1C19") : .white)
        }
        .buttonStyle(.plain)
    }
}
