import SwiftUI
import WidgetKit
import AppIntents

// MARK: - Stacks
//
// Today's supplements as capsules on a shelf, the Stacks card's own look: each capsule in its colour, standing
// until taken, then lying on the shelf. A tap runs `TakeStackItemIntent` in the app's process, which logs the
// dose to the Timeline, republishes the panels and reloads this widget.

struct StacksWidget: Widget {
    static let kind = "StacksWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PanelsProvider()) { entry in
            StacksWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Stacks")
        .description("Today's supplements. Tap one to take it.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct StacksWidgetView: View {
    @Environment(\.widgetFamily) private var systemFamily
    /// Set only by the Debug widget board, which renders every family inside the app.
    var familyOverride: WidgetFamily? = nil
    let entry: PanelsEntry

    private var family: WidgetFamily { familyOverride ?? systemFamily }

    private let tint = PanelInk.warm

    /// Today's list; after midnight, the same list with nothing taken yet.
    private var stacks: WidgetPanels.Stacks? {
        guard var s = entry.panels?.stacks, let updated = entry.panels?.updated else { return nil }
        if !PanelFormat.isToday(updated, now: entry.date) {
            s.capsules = s.capsules.map { var c = $0; c.taken = false; return c }
        }
        return s
    }

    var body: some View {
        Group {
            if let s = stacks, !s.capsules.isEmpty {
                switch family {
                case .systemMedium: medium(s)
                default: small(s)
                }
            } else {
                PanelEmpty(title: "Stacks", symbol: "pills.fill", tint: tint,
                           message: stacks == nil ? String(localized: "Open Aura once and your stack shows here.")
                                                  : String(localized: "Add your supplements in Aura's Stacks card."))
            }
        }
        .panelChrome(tint: tint, link: .today)
    }

    // MARK: Small: the slot that is due

    private func small(_ s: WidgetPanels.Stacks) -> some View {
        let slot = s.due(at: entry.date) ?? s.filled.first ?? "morning"
        let group = s.capsules.filter { $0.slot == slot }
        let left = group.filter { !$0.taken }.count
        return VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: "Stacks", symbol: "pills.fill", tint: tint, trailing: Self.title(slot))
            Spacer(minLength: 6)
            StacksShelf(capsules: Array(group.prefix(4)), more: max(0, group.count - 4), height: 44)
            Text(s.allTaken ? String(localized: "All taken today")
                 : left == 0 ? String(localized: "\(Self.title(slot)) done")
                 : String(localized: "\(left) left"))
                .font(PanelType.strong(13))
                .foregroundStyle(left == 0 ? tint : PanelInk.secondary)
                .contentTransition(.numericText())
                .padding(.top, 8)
        }
    }

    // MARK: Medium: the whole day

    private func medium(_ s: WidgetPanels.Stacks) -> some View {
        let due = s.due(at: entry.date)
        let taken = s.capsules.filter(\.taken).count
        return VStack(alignment: .leading, spacing: 0) {
            PanelKicker(title: "Stacks", symbol: "pills.fill", tint: tint,
                        trailing: s.allTaken ? String(localized: "all taken") : String(localized: "\(taken) of \(s.capsules.count)"))
            Spacer(minLength: 8)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(WidgetPanels.Stacks.slots, id: \.self) { slot in
                    let group = s.capsules.filter { $0.slot == slot }
                    VStack(alignment: .leading, spacing: 8) {
                        if group.isEmpty {
                            Spacer(minLength: 0)
                        } else {
                            StacksShelf(capsules: Array(group.prefix(3)), more: max(0, group.count - 3), height: 40)
                        }
                        Text(Self.title(slot))
                            .font(PanelType.strong(11))
                            .foregroundStyle(slot == due ? tint : group.isEmpty ? PanelInk.kicker : PanelInk.quiet)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    static func title(_ slot: String) -> String {
        switch slot {
        case "midday": String(localized: "Midday")
        case "evening": String(localized: "Evening")
        default: String(localized: "Morning")
        }
    }
}

/// Capsules standing on a shelf line; a taken one lies down on it. Past the ones that fit, "+N" opens the app.
private struct StacksShelf: View {
    let capsules: [WidgetPanels.Stacks.Capsule]
    let more: Int
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(capsules) { c in
                    Button(intent: TakeStackItemIntent(entry: c.id)) {
                        StacksCapsule(color: Color(rgb: c.color), taken: c.taken, height: height)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.taken ? String(localized: "\(c.name), taken. Tap to undo.")
                                                : String(localized: "\(c.name), \(c.dose). Tap to take."))
                }
                if more > 0 {
                    Text("+\(more)")
                        .font(PanelType.strong(12))
                        .foregroundStyle(PanelInk.quiet)
                        .frame(height: height, alignment: .bottom)
                }
            }
            Capsule().fill(PanelInk.track).frame(height: 2.5).padding(.top, 2)
        }
    }
}

/// One capsule: two halves of its colour with a sheen, upright until taken, then lying on the shelf, dimmed.
private struct StacksCapsule: View {
    let color: Color
    let taken: Bool
    let height: CGFloat

    private var width: CGFloat { height * 0.4 }

    var body: some View {
        let pill = VStack(spacing: 0) {
            Rectangle().fill(color.opacity(0.55))
            Rectangle().fill(color)
        }
        .frame(width: width, height: height)
        .clipShape(Capsule())
        .overlay(alignment: .topLeading) {
            Capsule().fill(Color.white.opacity(0.35))
                .frame(width: width * 0.22, height: height * 0.3)
                .padding(.leading, width * 0.2).padding(.top, height * 0.12)
        }
        .widgetAccentable()

        // Upright in a square the capsule's height, so standing and lying take the same room.
        return pill
            .rotationEffect(.degrees(taken ? 90 : 0))
            .offset(y: taken ? (height - width) / 2 : 0)
            .opacity(taken ? 0.45 : 1)
            .frame(width: taken ? height : width + 4, height: height)
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
