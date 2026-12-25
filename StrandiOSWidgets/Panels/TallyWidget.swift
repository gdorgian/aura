import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Tally
//
// The three moves you count, each with today's number and a +10 that logs without opening Aura
// (`LogTallyIntent`, run in the app's process). The small size is three rows, the medium the + sheet's three
// tiles, the large adds the week behind each number.

struct TallyWidget: Widget {
    static let kind = "TallyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TallyProvider()) { entry in
            TallyWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Tally")
        .description("Today's reps of your three moves, and +10 without opening Aura.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

/// The panels, turned over when Aura's own day ends (`WidgetPanels.Tally.turnsAt`), not at midnight: a set done
/// at 00:20 before bed still belongs to the evening.
struct TallyProvider: TimelineProvider {
    func placeholder(in context: Context) -> PanelsEntry { PanelsProvider().placeholder(in: context) }

    func getSnapshot(in context: Context, completion: @escaping (PanelsEntry) -> Void) {
        PanelsProvider().getSnapshot(in: context, completion: completion)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PanelsEntry>) -> Void) {
        let now = Date()
        let panels = WidgetPanels.load()
        var entries = [PanelsEntry(date: now, panels: panels)]
        if let turn = panels?.tally?.turnsAt, turn > now { entries.append(PanelsEntry(date: turn, panels: panels)) }
        // Every log republishes; this is only the net under a publish iOS dropped.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3 * 3600))))
    }
}

struct TallyWidgetView: View {
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.widgetRenderingMode) private var systemRenderingMode
    /// Set only by the Debug widget board, which renders every family inside the app.
    var familyOverride: WidgetFamily? = nil
    var renderingOverride: WidgetRenderingMode? = nil
    let entry: PanelsEntry

    private var family: WidgetFamily { familyOverride ?? systemFamily }
    private var fullColor: Bool { (renderingOverride ?? systemRenderingMode) == .fullColor }

    static let tint = Color(hex: "#FF8A5B")
    private static let symbol = "plusminus.circle.fill"
    private static let onHue = Color(hex: "#0A0D0C")

    private var tally: WidgetPanels.Tally? { entry.panels?.tally?.shown(at: entry.date) }

    var body: some View {
        switch family {
        case .accessoryCircular: circular.accessoryChrome(.workouts)
        case .accessoryRectangular: rectangular.accessoryChrome(.workouts)
        default:
            Group {
                if let t = tally, !t.moves.isEmpty {
                    switch family {
                    case .systemMedium: medium(t)
                    case .systemLarge: large(t)
                    default: small(t)
                    }
                } else {
                    PanelEmpty(title: String(localized: "Tally"), symbol: Self.symbol, tint: Self.tint,
                               message: tally == nil ? String(localized: "Open Aura once and your moves show here.")
                                                     : String(localized: "Choose the moves you count in Aura, on Fitness under Tally."))
                }
            }
            .panelChrome(tint: Self.tint, link: .workouts)
        }
    }

    // MARK: Home Screen

    private func small(_ t: WidgetPanels.Tally) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: String(localized: "Tally"), symbol: Self.symbol, tint: Self.tint, trailing: String(localized: "today"))
            Spacer(minLength: 6)
            VStack(spacing: 7) {
                ForEach(t.moves) { m in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: -1) {
                            PanelFigure(value: WidgetPanels.Tally.text(m.count, seconds: m.seconds), size: 19, dim: m.count == 0)
                            Text(m.name).font(PanelType.sans(11)).foregroundStyle(PanelInk.quiet)
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        Spacer(minLength: 2)
                        add(m, t, height: 30).frame(width: 54)
                    }
                }
            }
        }
    }

    private func medium(_ t: WidgetPanels.Tally) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: String(localized: "Tally"), symbol: Self.symbol, tint: Self.tint, trailing: String(localized: "today"))
            Spacer(minLength: 6)
            HStack(spacing: 12) {
                ForEach(t.moves) { m in
                    VStack(alignment: .leading, spacing: 0) {
                        name(m)
                        PanelFigure(value: WidgetPanels.Tally.text(m.count, seconds: m.seconds), size: 30, dim: m.count == 0)
                        Spacer(minLength: 6)
                        add(m, t, height: 34)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func large(_ t: WidgetPanels.Tally) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: String(localized: "Tally"), symbol: Self.symbol, tint: Self.tint, trailing: String(localized: "today"))
            ForEach(t.moves) { m in
                Spacer(minLength: 10)
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        name(m)
                        PanelFigure(value: WidgetPanels.Tally.text(m.count, seconds: m.seconds), size: 38, dim: m.count == 0)
                        Group {
                            if let target = m.target {
                                Text("of \(WidgetPanels.Tally.text(target, seconds: m.seconds)) today")
                            } else {
                                Text("\(WidgetPanels.Tally.text(m.week.reduce(0, +), seconds: m.seconds)) in 7 days")
                            }
                        }
                            .font(PanelType.sans(12)).foregroundStyle(PanelInk.quiet).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    bars(m).frame(width: 84, height: 44)
                    add(m, t, height: 44).frame(width: 78)
                }
                if m.id != t.moves.last?.id {
                    Spacer(minLength: 10)
                    Rectangle().fill(PanelInk.track).frame(height: 0.5)
                }
            }
        }
    }

    private func name(_ m: WidgetPanels.Tally.Move) -> some View {
        HStack(spacing: 4) {
            Image(systemName: m.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(hue(m)).widgetAccentable()
            Text(m.name).font(PanelType.strong(12)).foregroundStyle(PanelInk.copy).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    /// Seven days, today at the right.
    private func bars(_ m: WidgetPanels.Tally.Move) -> some View {
        let top = CGFloat(max(1, m.week.max() ?? 1))
        return GeometryReader { g in
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(m.week.enumerated()), id: \.offset) { i, v in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(v > 0 ? hue(m).opacity(i == m.week.count - 1 ? 1 : 0.6) : PanelInk.track)
                        .frame(height: v > 0 ? max(4, g.size.height * CGFloat(v) / top) : 3)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }

    private func add(_ m: WidgetPanels.Tally.Move, _ t: WidgetPanels.Tally, height: CGFloat) -> some View {
        Button(intent: LogTallyIntent(exercise: m.id, amount: m.step, revision: t.revision)) {
            Text("+\(WidgetPanels.Tally.text(m.step, seconds: m.seconds))")
                .font(PanelType.strong(13)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: height)
        }
        .buttonStyle(.plain)
        .foregroundStyle(fullColor ? Self.onHue : PanelInk.primary)
        .background(fullColor ? hue(m) : PanelInk.track, in: Capsule())
        .widgetAccentable()
        .accessibilityLabel(Text("\(m.name), add \(WidgetPanels.Tally.text(m.step, seconds: m.seconds))"))
    }

    private func hue(_ m: WidgetPanels.Tally.Move) -> Color {
        Color(red: Double((m.hue >> 16) & 0xFF) / 255, green: Double((m.hue >> 8) & 0xFF) / 255, blue: Double(m.hue & 0xFF) / 255)
    }

    // MARK: Lock Screen

    /// The first of your three, filling towards its daily target when it has one.
    @ViewBuilder
    private var circular: some View {
        if let m = tally?.moves.first {
            ZStack {
                if let target = m.target {
                    Gauge(value: Double(min(m.count, target)), in: 0...Double(max(1, target))) { EmptyView() }
                        .gaugeStyle(.accessoryCircularCapacity)
                } else {
                    AccessoryWidgetBackground()
                }
                VStack(spacing: 0) {
                    Image(systemName: m.symbol).font(.system(size: 13, weight: .semibold))
                    Text(WidgetPanels.Tally.text(m.count, seconds: m.seconds)).font(.system(size: 19, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(4)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(m.name), \(WidgetPanels.Tally.text(m.count, seconds: m.seconds))"))
        } else {
            Image(systemName: Self.symbol)
        }
    }

    @ViewBuilder
    private var rectangular: some View {
        if let t = tally, !t.moves.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(t.moves) { m in
                    HStack(spacing: 4) {
                        Text(m.name).font(PanelType.sans(14)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        Text(WidgetPanels.Tally.text(m.count, seconds: m.seconds)).font(PanelType.strong(15)).monospacedDigit().contentTransition(.numericText())
                            .widgetAccentable()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Open Aura once and your moves show here.").font(PanelType.sans(12)).lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
