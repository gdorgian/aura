import SwiftUI
import StrandAnalytics
import WhoopStore

/// The sources one session was read from and what each gave it, on a session's page. A copy that is not this
/// session leaves it with "These are separate", and joins again with "Combine again". Nothing is shown for a
/// session with one source.
struct NoopSessionSources: View {
    let row: WorkoutRow
    var tint: Color = NoopHTMLColor.blueLight
    /// Called after the wearer took a copy out or let it back in; the page closes, as its figures change.
    let onChange: () -> Void

    @State private var asking = false
    @State private var separated = false

    var body: some View {
        Group {
            if let merged = row.merged {
                NoopSessionHeading(title: "Sources")
                NoopSessionCard {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(merged.members.indices, id: \.self) { i in
                            source(merged.members[i], gave: Self.gave(merged, i))
                        }
                        Text("One session, with each figure from the source that knows it best.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                            .fixedSize(horizontal: false, vertical: true)
                        action("These are separate") { asking = true }
                    }
                }
                .confirmationDialog("Which one is a separate session?", isPresented: $asking, titleVisibility: .visible) {
                    ForEach(Array(merged.members.dropFirst().enumerated()), id: \.offset) { _, part in
                        Button(Self.line(part)) {
                            WorkoutSource.separate(part, from: merged.members)
                            onChange()
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("It gets its own entry and counts on its own. You can combine them again.") }
            } else if separated {
                NoopSessionCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("You marked this as a separate session.")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        action("Combine again") {
                            WorkoutSource.combineAgain(row)
                            onChange()
                        }
                    }
                }
            }
        }
        .onAppear { separated = row.merged == nil && WorkoutSource.isSeparated(row) }
    }

    private func source(_ member: WorkoutRow, gave: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.line(member)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text(gave).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func action(_ title: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(tint)
                .frame(minHeight: 44, alignment: .leading)
        }
        .buttonStyle(NoopPlainHitStyle())
    }

    /// "Strava · Run · 07:02".
    private static func line(_ row: WorkoutRow) -> String {
        [name(row), WorkoutSource.displaySport(row.sport).noopLocalized,
         AppClock.hourMinuteFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(row.startTs)))].joined(separator: " · ")
    }

    static func name(_ row: WorkoutRow) -> String {
        if row.source == WorkoutSource.stravaSource { return "Strava" }
        if row.source == Repository.fitbitHealthSource { return Repository.fitbitHealthName }
        return switch WorkoutSource.classify(row.source) {
        case .apple: String(localized: "Apple Health")
        case .activityFile: String(localized: "Activity file")
        case .lifting: String(localized: "Imported lifting")
        case .whoop: String(localized: "WHOOP import")
        case .manual, .detected: "Aura"
        }
    }

    private static func gave(_ merged: WorkoutMerged, _ i: Int) -> String {
        let member = merged.members[i]
        var parts: [String] = i == 0 ? [String(localized: "Time"), String(localized: "Activity")] : []
        // The strap's own trace, when it covers the session, stands in for any copy's heart rate.
        if merged.strapHeart ? i == 0 : merged.heart == i {
            parts.append(merged.strapHeart ? String(localized: "Heart rate from your strap") : String(localized: "Heart rate"))
        }
        if WorkoutSource.classify(member.source) == .lifting { parts.append(String(localized: "Sets")) }
        if RouteStore.hasRoute(startTs: member.startTs, sport: member.sport), i == 0 { parts.append(String(localized: "Route")) }
        if merged.distance == i { parts.append(String(localized: "Distance")) }
        if merged.energy == i { parts.append(String(localized: "Calories")) }
        if merged.steps == i { parts.append(String(localized: "Steps")) }
        return parts.isEmpty ? String(localized: "The same session, nothing to add") : parts.joined(separator: ", ")
    }
}
