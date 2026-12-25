import SwiftUI
import WidgetKit

// MARK: - Food
//
// What is left of today's calorie goal, and the protein still to go, as the Nutrition page shows them.
// Before anything is logged today it shows the whole goal, not yesterday's leftover.

struct FoodWidget: Widget {
    static let kind = "FoodWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PanelsProvider()) { entry in
            FoodWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Food")
        .description("Calories left of today's goal, and the protein to go.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct FoodWidgetView: View {
    @Environment(\.widgetFamily) private var systemFamily
    @Environment(\.widgetRenderingMode) private var systemRenderingMode
    /// Set only by the Debug widget board.
    var familyOverride: WidgetFamily? = nil
    var renderingOverride: WidgetRenderingMode? = nil
    private var family: WidgetFamily { familyOverride ?? systemFamily }
    private var renderingMode: WidgetRenderingMode { renderingOverride ?? systemRenderingMode }
    let entry: PanelsEntry

    private let tint = PanelInk.green

    /// Today's figures; after midnight, the goal with nothing eaten yet.
    private var food: WidgetPanels.Nutrition? {
        guard let n = entry.panels?.nutrition, let updated = entry.panels?.updated else { return nil }
        if PanelFormat.isToday(updated, now: entry.date) { return n }
        return .init(goal: n.goal, eaten: 0, protein: 0, proteinGoal: n.proteinGoal)
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular.accessoryChrome(.nutrition)
        case .accessoryRectangular: rectangular.accessoryChrome(.nutrition)
        case .accessoryInline: inline.accessoryChrome(.nutrition)
        case .systemMedium: content(medium: true).panelChrome(tint: tint, link: .nutrition)
        default: content(medium: false).panelChrome(tint: tint, link: .nutrition)
        }
    }

    @ViewBuilder
    private func content(medium: Bool) -> some View {
        if let food {
            if medium {
                HStack(alignment: .center, spacing: 18) {
                    VStack(alignment: .leading, spacing: 0) {
                        headline(food)
                        Spacer(minLength: 8)
                        proteinBar(food)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ring(food, width: 10)
                        .frame(width: 104, height: 104)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    headline(food)
                    Spacer(minLength: 8)
                    proteinBar(food)
                }
            }
        } else {
            PanelEmpty(title: "Food", symbol: "fork.knife", tint: tint,
                       message: String(localized: "Log a meal in Aura and what is left of today's goal shows here."))
        }
    }

    private func headline(_ food: WidgetPanels.Nutrition) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: "Food", symbol: "fork.knife", tint: tint, trailing: "today")
            PanelFigure(value: PanelFormat.grouped(abs(food.left)), unit: "kcal")
                .padding(.top, 6)
            Text(food.left >= 0 ? "left of \(PanelFormat.grouped(food.goal))" : "over \(PanelFormat.grouped(food.goal))")
                .font(PanelType.sans(12))
                .foregroundStyle(food.left >= 0 ? PanelInk.copy : PanelInk.warm)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .padding(.top, 1)
        }
    }

    private func proteinBar(_ food: WidgetPanels.Nutrition) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(food.proteinLeft > 0 ? "\(food.proteinLeft) g protein to go" : "Protein goal met")
                .font(PanelType.sans(11))
                .foregroundStyle(PanelInk.quiet)
                .lineLimit(1)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(PanelInk.track)
                    Capsule()
                        .fill(renderingMode == .fullColor ? AnyShapeStyle(PanelInk.blush) : AnyShapeStyle(Color.white))
                        .frame(width: max(5, proxy.size.width * min(1, Double(food.protein) / Double(max(1, food.proteinGoal)))))
                        .widgetAccentable()
                }
            }
            .frame(height: 5)
        }
    }

    private func ring(_ food: WidgetPanels.Nutrition, width: CGFloat) -> some View {
        ZStack {
            Circle().stroke(PanelInk.track, lineWidth: width)
            Circle()
                .trim(from: 0, to: min(1, food.fraction))
                .stroke(renderingMode == .fullColor ? (food.left >= 0 ? tint : PanelInk.warm) : Color.white,
                        style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            VStack(spacing: 0) {
                Text("\(Int((min(9.99, food.fraction) * 100).rounded()))%")
                    .contentTransition(.numericText())
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(PanelInk.primary)
                    .monospacedDigit()
                Text("eaten").font(PanelType.sans(11)).foregroundStyle(PanelInk.quiet)
            }
        }
    }

    // MARK: Lock Screen

    @ViewBuilder
    private var circular: some View {
        if let food {
            Gauge(value: min(Double(food.eaten), Double(food.goal)), in: 0...Double(max(1, food.goal))) {
                Image(systemName: "fork.knife")
            } currentValueLabel: {
                Text(compact(abs(food.left)))
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel(food.left >= 0 ? "\(abs(food.left)) kilocalories left" : "\(abs(food.left)) kilocalories over")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "fork.knife").font(.system(size: 16, weight: .semibold))
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Food", systemImage: "fork.knife")
                .font(.system(size: 12, weight: .semibold))
                .widgetAccentable()
            if let food {
                Text(food.left >= 0 ? "\(PanelFormat.grouped(abs(food.left))) kcal left" : "\(PanelFormat.grouped(abs(food.left))) kcal over")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(food.proteinLeft > 0 ? "\(food.proteinLeft) g protein to go" : "Protein goal met")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("Nothing logged yet").font(.system(size: 13, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Text("\(Image(systemName: "fork.knife")) \(food.map { $0.left >= 0 ? String(localized: "\(PanelFormat.grouped(abs($0.left))) kcal left") : String(localized: "\(PanelFormat.grouped(abs($0.left))) kcal over") } ?? String(localized: "Food"))")
    }

    private func compact(_ value: Int) -> String {
        value >= 1000 ? "\(PanelFormat.decimal(Double(value) / 1000, 1))k" : "\(value)"
    }
}
