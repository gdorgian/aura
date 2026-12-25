import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Water
//
// Today's water against the need, in the water screen's words, and one tap for the usual glass. The tap runs
// `LogDrinkIntent` in the app's process, which logs, republishes the panels and reloads this widget.

struct WaterWidget: Widget {
    static let kind = "WaterWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PanelsProvider()) { entry in
            WaterWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Water")
        .description("Today's water against your pace, and one tap for your usual glass.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

struct WaterWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: PanelsEntry

    private let tint = PanelInk.blue

    /// Today's figures; after midnight, the goal with nothing drunk yet.
    private var water: WidgetPanels.Water? {
        guard NoopHydration.onShared, let w = entry.panels?.water, let updated = entry.panels?.updated else { return nil }
        if PanelFormat.isToday(updated, now: entry.date) { return w }
        return .init(drank: 0, goal: w.goal, glass: w.glass, behind: 0, stale: 0)
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular.accessoryChrome(.water)
        default: small.panelChrome(tint: tint, link: .water)
        }
    }

    /// Two decimals, as the water screen shows it: one would turn a 250 ml glass into "0.2".
    private func litres(_ ml: Int) -> String {
        (Double(ml) / 1000).formatted(.number.precision(.fractionLength(2)))
    }

    private func goalLitres(_ ml: Int) -> String {
        (Double(ml) / 1000).formatted(.number.precision(.fractionLength(1)))
    }

    @ViewBuilder
    private var small: some View {
        if let w = water {
            VStack(alignment: .leading, spacing: 0) {
                PanelKicker(title: "Water", symbol: "drop.fill", tint: tint, trailing: "today")
                PanelFigure(value: litres(w.drank), unit: "L")
                    .padding(.top, 6)
                Text(line(w))
                    .font(PanelType.sans(12))
                    .foregroundStyle(w.behind > 60 ? PanelInk.warm : PanelInk.copy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.top, 1)
                Spacer(minLength: 8)
                Button(intent: LogDrinkIntent(drink: .water)) {
                    Label("\(w.glass) ml", systemImage: "plus")
                        .font(PanelType.strong(13))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                }
                .buttonStyle(.plain)
                .foregroundStyle(renderingMode == .fullColor ? Color(hex: "#04121A") : PanelInk.primary)
                .background(renderingMode == .fullColor ? tint : PanelInk.track, in: Capsule())
                .widgetAccentable()
            }
        } else {
            PanelEmpty(title: "Water", symbol: "drop.fill", tint: tint,
                       message: NoopHydration.onShared ? String(localized: "Open Aura once and today's water shows here.")
                                                       : String(localized: "Water tracking is off in Aura's Settings."))
        }
    }

    private func line(_ w: WidgetPanels.Water) -> String {
        if w.drank >= w.goal { return String(localized: "goal met") }
        if w.behind > 60 { return String(localized: "\(w.behind) ml behind") }
        return String(localized: "of \(goalLitres(w.goal)) L · on pace")
    }

    @ViewBuilder
    private var circular: some View {
        if let w = water {
            Gauge(value: min(Double(w.drank), Double(w.goal)), in: 0...Double(max(1, w.goal))) {
                Image(systemName: "drop.fill")
            } currentValueLabel: {
                Text(litres(w.drank))
                    .contentTransition(.numericText())
            }
            .gaugeStyle(.accessoryCircular)
        } else {
            Image(systemName: "drop.fill")
        }
    }
}
