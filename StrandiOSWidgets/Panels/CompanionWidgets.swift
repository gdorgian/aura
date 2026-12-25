import WidgetKit
import SwiftUI
import StrandDesign

// MARK: - Timeline

struct CompanionEntry: TimelineEntry {
    let date: Date
    let companion: WidgetCompanion?
}

/// An entry on each coming hour, so Biscuit falls asleep and starts to worry without the app.
struct CompanionProvider: TimelineProvider {
    func placeholder(in context: Context) -> CompanionEntry { CompanionEntry(date: Date(), companion: nil) }

    func getSnapshot(in context: Context, completion: @escaping (CompanionEntry) -> Void) {
        completion(CompanionEntry(date: Date(), companion: WidgetCompanion.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CompanionEntry>) -> Void) {
        let now = Date(), cal = Calendar.current, companion = WidgetCompanion.load()
        let top = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let hours = (1...12).compactMap { cal.date(byAdding: .hour, value: $0, to: top) }
        let entries = ([now] + hours).map { CompanionEntry(date: $0, companion: companion) }
        completion(Timeline(entries: entries, policy: .after(hours.last ?? now.addingTimeInterval(3600))))
    }
}

private func picture(_ name: String) -> Image? {
    WidgetCompanion.pictureURL(name).flatMap { UIImage(contentsOfFile: $0.path) }.map { Image(uiImage: $0) }
}

private extension Font {
    static func companionNumber(_ size: CGFloat) -> Font { .custom(NoopSpecType.Face.outfitLight, fixedSize: size) }
    static func companionText(_ size: CGFloat) -> Font { .custom(NoopSpecType.Face.sansRegular, fixedSize: size) }
}

private let warm = Color(hex: "#F4B35E")

/// What a won widget shows until a chest has given it.
private struct LockedCompanion: View {
    let name: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(PanelInk.quiet)
            Text(name).font(.companionText(13)).foregroundStyle(PanelInk.primary)
            Text("Win it from a chest").font(.companionText(11)).foregroundStyle(PanelInk.quiet)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Mood

/// Biscuit, feeling your day. Free to everyone, Goals on or off; outfits come from chests.
struct MoodWidget: Widget {
    static let kind = "MoodWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CompanionProvider()) { entry in
            MoodWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Biscuit")
        .description("Biscuit's mood follows your day.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct MoodWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CompanionEntry

    private var mood: String { entry.companion?.mood(at: entry.date) ?? "happy" }

    private var line: String {
        switch entry.companion?.worry(at: entry.date) {
        case .afternoon?: return String(localized: "Plenty of time today")
        case .late?: return String(localized: "A little time left today")
        case .midnight?: return String(localized: "Biscuit is still up")
        default: break
        }
        return switch mood {
        case "asleep": "Asleep"
        case "radiant": String(localized: "On fire")
        case "proud": String(localized: "Proud of you")
        case "calm": String(localized: "Resting")
        case "worried": String(localized: "Still time today")
        default: "Ready"
        }
    }

    /// Until Aura has drawn the newer faces, the worried one stands in for them.
    private var face: Image? { picture(mood) ?? (mood == "curious" || mood == "scared" ? picture("worried") : nil) }

    var body: some View {
        if let companion = entry.companion, companion.biscuitOn != true {
            Text("Turn on Biscuit in Settings, AI")
                .font(.companionText(12)).foregroundStyle(PanelInk.secondary)
                .multilineTextAlignment(.center)
                .panelChrome(tint: warm, link: .goal)
        } else {
            moodBody
        }
    }

    @ViewBuilder private var moodBody: some View {
        switch family {
        case .accessoryCircular:
            (face?.resizable().scaledToFit()).accessoryChrome(.goal)
        case .accessoryRectangular:
            HStack(spacing: 6) {
                face?.resizable().scaledToFit().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text(line).font(.companionText(14))
                    if let c = entry.companion, c.streaksOn, c.streakDays > 0 {
                        Text("\(c.streakDays)-day streak").font(.companionText(12)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessoryChrome(.goal)
        default:
            VStack(spacing: 2) {
                face?.resizable().scaledToFit().frame(maxHeight: .infinity)
                Text(line).font(.companionText(13)).foregroundStyle(PanelInk.secondary)
            }
            .panelChrome(tint: warm, link: .goal)
        }
    }
}

// MARK: - Keeper's Fire

/// The flame you keep and the count, big. Won from a chest.
struct KeepersFireWidget: Widget {
    static let kind = "KeepersFireWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CompanionProvider()) { entry in
            KeepersFireView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Keeper's Fire")
        .description("Your flame and your streak. Won from a chest.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private struct KeepersFireView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CompanionEntry

    var body: some View {
        Group {
            if let c = entry.companion, c.ownsFire {
                HStack(spacing: 12) {
                    picture("flame")?.resizable().scaledToFit()
                    if c.streaksOn {
                        VStack(alignment: family == .systemMedium ? .leading : .center, spacing: 0) {
                            Text("\(c.streakDays)").font(.companionNumber(family == .systemMedium ? 56 : 38))
                                .contentTransition(.numericText())
                                .foregroundStyle(PanelInk.primary).monospacedDigit()
                            Text("day streak").font(.companionText(12)).foregroundStyle(warm)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LockedCompanion(name: "Keeper's Fire")
            }
        }
        .panelChrome(tint: warm, link: .you)
    }
}

// MARK: - Chest Road

/// The stretch you are on, and the chest at its end. Won from a chest.
struct ChestRoadWidget: Widget {
    static let kind = "ChestRoadWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: CompanionProvider()) { entry in
            ChestRoadView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Chest Road")
        .description("The next chest, always in sight. Won from a chest.")
        .supportedFamilies([.systemMedium, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct ChestRoadView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CompanionEntry

    @ViewBuilder
    private func road(_ c: WidgetCompanion, start: Int, target: Int) -> some View {
        let share = min(1, max(0, Double(c.streakDays - start) / Double(max(1, target - start))))
        HStack(spacing: 8) {
            if start > 0 { Text("\(start)").font(.companionText(12)).foregroundStyle(warm).monospacedDigit() }
            GeometryReader { geo in
                let high: CGFloat = family == .systemMedium ? 12 : 6
                Capsule().fill(Color.white.opacity(0.07)).frame(height: high)
                    .overlay(alignment: .leading) {
                        Capsule().fill(warm).frame(width: share > 0 ? max(high, geo.size.width * share) : 0, height: high)
                    }
                    .frame(maxHeight: .infinity)
            }
            VStack(spacing: 0) {
                picture("chest")?.resizable().scaledToFit().frame(width: family == .systemMedium ? 44 : 22)
                Text("\(target)").font(.companionText(12)).foregroundStyle(PanelInk.secondary).monospacedDigit()
            }
        }
    }

    var body: some View {
        if family == .accessoryRectangular {
            Group {
                if let c = entry.companion, c.ownsRoad, let s = c.legStart, let t = c.legTarget {
                    road(c, start: s, target: t)
                } else {
                    Text(entry.companion?.ownsRoad == true ? "No streak to show" : "Win it from a chest").font(.companionText(13))
                }
            }
            .accessoryChrome(.you)
        } else {
            Group {
                if let c = entry.companion, c.ownsRoad, let s = c.legStart, let t = c.legTarget {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(max(0, t - c.streakDays)) days to the next chest").font(.companionText(15)).foregroundStyle(PanelInk.primary)
                        road(c, start: s, target: t)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entry.companion?.ownsRoad == true {
                    Text("No streak to show").font(.companionText(15)).foregroundStyle(PanelInk.secondary)
                } else {
                    LockedCompanion(name: "Chest Road")
                }
            }
            .panelChrome(tint: warm, link: .you)
        }
    }
}
