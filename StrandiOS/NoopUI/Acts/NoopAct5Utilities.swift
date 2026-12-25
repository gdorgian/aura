#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

/// The utilities that left Settings → Later on 21 October 2026. Each one is an Aura page over an engine
/// the app already ships; none of them invents a figure. Drawn in Act 5's grammar (back header, Outfit
/// title, hairline cards) because design had listed them there without drawing them.
struct NoopUtilityScreens: View {
    var navigation: NoopNavigation

    var body: some View {
        switch navigation.route {
        case .howItWorks: NoopHowItWorksPage(navigation: navigation)
        case .limitations: NoopStrapLimitsPage(navigation: navigation)
        case .siri: NoopShortcutsGuide(navigation: navigation)
        case .shortcutExport: NoopShortcutExportPage(navigation: navigation)
        case .storage: NoopStoragePage(navigation: navigation)
        // The digest and the report are one page now; an old link to either lands on it.
        case .digest, .report: NoopYourWeekPage(navigation: navigation)
        default: NoopHowItWorksPage(navigation: navigation)
        }
    }
}

// MARK: - Shared page grammar

struct NoopUtilityPage<Content: View>: View {
    let back: String
    let title: String
    let lead: String
    var navigation: NoopNavigation
    var fallback: NoopRoute = .settings
    @ViewBuilder var content: Content

    var body: some View {
        // A split window (the iPhone Duo open): cut once, where the two sides come out most even, the header
        // always before the fold.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 13) {
                NoopBackHeader(label: back, title: title) { navigation.back(or: fallback) }
                    .padding(.horizontal, -2)
                    .padding(.bottom, -10)
                VStack(alignment: .leading, spacing: 6) {
                    Text(lead.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).tracking(-0.15)
                        .foregroundStyle(NoopHTMLColor.copy).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 5)
                content
            }
        }
    }
}

struct NoopUtilityNote: View {
    let text: String
    var body: some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

// MARK: - How Aura works

/// One method on How Aura works: what goes in, in plain words, and the method's name to read up on. A score
/// with a method page opens it.
private struct NoopMethodRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let method: String
    let text: String
    var opens = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(text.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(method.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.12), in: Capsule())
                    .padding(.top, 2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(NoopQuietInk())
                    .padding(.top, 3)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct NoopHowItWorksPage: View {
    var navigation: NoopNavigation

    private typealias Method = (symbol: String, tint: Color, title: String, method: String, text: String, page: NoopMethod?)

    @State private var page: NoopMethod?

    /// The scores on Today, in the order they are built: the night first, then what it feeds.
    private let scores: [Method] = [
        ("moon.fill", NoopHTMLColor.night, "Sleep", "need · efficiency · timing",
         "How long you slept against what you need, how much of your time in bed was sleep, how regular your timing is, and your share of deep and REM.", .sleep),
        ("heart.circle.fill", NoopHTMLColor.green, "Recovery", "against your baseline",
         "Last night's heart-rate variability first, then resting heart rate, sleep, breathing and skin temperature, each against your own normal.", .recovery),
        ("flame.fill", NoopHTMLColor.warm, "Strain", "heart-rate reserve",
         "How high your heart rate climbed in your own range, for how long, and what your workouts added.", .strain),
        ("brain.head.profile", NoopHTMLColor.blush, "Stress", "your calm level",
         "Your heart rate in each hour you were not moving, against your own calm level. An hour with too little data stays blank instead of being guessed.", .stress),
        ("bolt.fill", NoopHTMLColor.volt, "Energy", "recovery, spent through the day",
         "It starts at your morning recovery. Time awake, workouts and stress take from it, calm and naps give some back.", .energy),
    ]

    /// What sits behind the scores, each read against you rather than against other people.
    private let readings: [Method] = [
        ("clock.fill", NoopHTMLColor.night, "Sleep need", "age target · your longer nights",
         "Your need starts at the target for your age, 8 hours for an adult. It rises if your longer nights show you need more, and never drops below the target, so a run of short nights still shows as debt. You can set it yourself in Settings.", nil),
        ("waveform.path.ecg", NoopHTMLColor.aqua, "HRV readiness", "Plews and Altini",
         "Your 7-night HRV average against your own normal band, built from up to 60 nights. It shows on the HRV sheet and changes no score.", .hrvReadiness),
        ("hourglass", NoopHTMLColor.green, "Body age", "risk from large studies",
         "Your week's pulse, variability, fitness, sleep and steps, and what you add, turned into years older or younger than you are.", .bodyAge),
        ("figure.run", NoopHTMLColor.red, "Fitness age", "HUNT fitness model",
         "An estimated VO₂max from resting heart rate, age and activity, read against population norms. A model, and stated as one.", nil),
    ]

    var body: some View {
        // A split window (the iPhone Duo open): cut once, where the two sides come out most even, the card that
        // answers the page always before the fold. A pinned card alone left half the page empty (Duo review, 17 Dec 2026).
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 22) {
                NoopBackHeader(label: "Settings", title: "How Aura works") { navigation.back(or: .settings) }
                    .padding(.horizontal, -2)
                    .padding(.bottom, -8)
                VStack(alignment: .leading, spacing: 4) {
                    NoopSectionLabel("Where your numbers are made", color: NoopHTMLColor.green.opacity(0.9))
                    Text("On this phone")
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .tracking(-0.6)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Every number is computed here from what your device records. Tap a score to see what goes in, how it is made and when not to trust it. None claims to reproduce another company’s score.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .modifier(NoopToneCard(tone: NoopHTMLColor.green, strength: 0.16, radius: 24))
                group("The scores", scores)
                group("Behind them", readings)
                VStack(alignment: .leading, spacing: 9) {
                    NoopSectionLabel("Where a number comes from").padding(.horizontal, 2)
                    NoopDiscCard {
                        NoopDiscRow(symbol: "checkmark.seal.fill", tint: NoopHTMLColor.green, title: "A badge on every figure",
                                    detail: "It says whether the number was scored on this phone, or imported from WHOOP or Apple Health.")
                        NoopDiscDivider()
                        NoopDiscRow(symbol: "minus", tint: NoopHTMLColor.inkSoft, title: "A dash, never a guess",
                                    detail: "When Aura cannot compute something honestly it shows a dash and says what is missing.")
                    }
                }
                dataSection
                    .padding(.bottom, 22)
            }
        }
        .sheet(item: $page) { NoopMethodSheet(method: $0).noopSheet() }
    }

    /// What Aura records and where it goes (moved from Your data › What Aura records, 12 Dec 2026). Only what the
    /// code bears out: no SpO₂ from the strap, movement is not what auto-pauses a session, and data does leave
    /// through the links the wearer turns on.
    private let dataFacts: [(symbol: String, tint: Color, title: String, detail: String)] = [
        ("waveform.path.ecg", NoopHTMLColor.aqua, "What your device records",
         "Your pulse and movement while you wear it, and the gap between beats and skin temperature where your device reads them. Sleep stages, stress and recovery come from these."),
        ("hand.tap.fill", NoopHTMLColor.warm, "What you log", "Only what you tap: drinks, meals, naps and the rest."),
        ("iphone", NoopHTMLColor.green, "Where it lives",
         "On this phone. Aura has no account and no server of its own; a restore comes from your own backup file."),
        ("arrow.up.forward.circle.fill", NoopHTMLColor.blue, "When it leaves",
         "Only for what you turn on or use, such as Google Health for a Fitbit, Strava, Intervals.icu, Hevy, your AI provider, the weather, food search and a backup folder in iCloud Drive."),
        ("hand.raised.fill", NoopHTMLColor.blush, "Never sold", "Nothing is sold, and Aura has no advertising identifier."),
        ("trash.fill", NoopHTMLColor.red, "Deleting it", "Your data › Delete my account and data clears what Aura holds on this phone at once."),
    ]

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            NoopSectionLabel("Your data and privacy").padding(.horizontal, 2)
            NoopDiscCard {
                ForEach(Array(dataFacts.enumerated()), id: \.offset) { index, fact in
                    NoopDiscRow(symbol: fact.symbol, tint: fact.tint, title: fact.title, detail: fact.detail)
                        .accessibilityElement(children: .combine)
                    if index < dataFacts.count - 1 { NoopDiscDivider() }
                }
            }
        }
    }

    private func group(_ label: String, _ rows: [Method]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            NoopSectionLabel(label).padding(.horizontal, 2)
            NoopDiscCard {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if let method = row.page {
                        Button { page = method } label: {
                            NoopMethodRow(symbol: row.symbol, tint: row.tint, title: row.title, method: row.method, text: row.text, opens: true)
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityHint(Text("Shows how this score is made"))
                    } else {
                        NoopMethodRow(symbol: row.symbol, tint: row.tint, title: row.title, method: row.method, text: row.text)
                    }
                    if index < rows.count - 1 { NoopDiscDivider() }
                }
            }
        }
    }
}

// MARK: - Strap limitations

private struct NoopStrapLimitsPage: View {
    var navigation: NoopNavigation
    @Environment(\.noopRecipe) private var recipe

    private enum Reach { case full, partial, none }
    private let rows: [(String, Reach, Reach)] = [
        ("Live heart rate", .full, .full), ("HRV (rMSSD)", .full, .full),
        ("Sleep stages", .full, .full), ("Recovery and Strain", .full, .full),
        ("Breathing rate", .partial, .partial), ("Stress", .full, .full),
        ("Workout detection", .full, .full), ("Skin temperature", .partial, .full),
        ("Steps", .partial, .full), ("Blood oxygen", .none, .none),
        ("ECG", .none, .partial), ("Blood pressure", .none, .none),
    ]

    var body: some View {
        // A split window (the iPhone Duo open): the card that answers the page before the fold, the rest after it.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 22) {
                NoopBackHeader(label: "Settings", title: "Strap limitations") { navigation.back(or: .settings) }
                    .padding(.horizontal, -2)
                    .padding(.bottom, -8)
                VStack(alignment: .leading, spacing: 4) {
                    NoopSectionLabel("What each band reads", color: recipe?.page.blue.map { Color(hex: $0) } ?? NoopHTMLColor.blue.opacity(0.9))
                    Text("4.0 and 5.0 / MG")
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .tracking(-0.6)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Aura never fills a gap with an estimate it cannot stand behind.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        legend(.full, "read live")
                        legend(.partial, "estimated")
                        legend(.none, "not read")
                    }
                    .padding(.top, 12)
                }
                .modifier(NoopToneCard(tone: NoopHTMLColor.blue, strength: 0.16, radius: 24))
            } content: {
                NoopDiscCard {
                    HStack {
                        Text("").frame(maxWidth: .infinity, alignment: .leading)
                        Text("4.0").frame(width: 58)
                        Text("5.0 / MG").frame(width: 70)
                    }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                    .padding(.top, 14)
                    .padding(.bottom, 4)
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        HStack {
                            // One line, shrunk if it must: "Herzfrequenzvariabilität" left its "t" alone on line 2.
                            Text(row.0.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            dot(row.1).frame(width: 58)
                            dot(row.2).frame(width: 70)
                        }
                        .padding(.vertical, 11)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(row.0.noopLocalized): 4.0 \(word(row.1)), 5.0 and MG \(word(row.2))"))
                        if index < rows.count - 1 { Divider().overlay(NoopHTMLColor.border) }
                    }
                    .padding(.bottom, 4)
                }

                VStack(alignment: .leading, spacing: 9) {
                    NoopSectionLabel("Good to know").padding(.horizontal, 2)
                    NoopDiscCard {
                        NoopDiscRow(symbol: "figure.walk", tint: NoopHTMLColor.warm, title: "Steps on a 4.0",
                                    detail: "The band sends no step count, so Aura estimates them from wrist motion, or uses the iPhone’s count through Apple Health.")
                        NoopDiscDivider()
                        NoopDiscRow(symbol: "drop.fill", tint: NoopHTMLColor.red, title: "Blood oxygen",
                                    detail: "Not from the strap. It can come in from a WHOOP or Apple Health import.")
                        NoopDiscDivider()
                        NoopDiscRow(symbol: "lock.fill", tint: NoopHTMLColor.gold, title: "Stored history on a 5.0 / MG",
                                    detail: "Firmware 50.43 and later can hold stored history back until a WHOOP membership renews it. The WHOOP app installs that firmware, and Aura can't undo it. Live heart rate still works.")
                    }
                }

                VStack(alignment: .leading, spacing: 9) {
                    NoopSectionLabel("Other devices").padding(.horizontal, 2)
                    NoopDiscCard {
                        NoopDiscRow(symbol: "applewatch.side.right", tint: NoopHTMLColor.aqua, title: "Fitbit Air",
                                    detail: "Through your Google account: sleep with stages, heart rate, HRV, breathing, skin temperature and steps. Aura scores them itself.")
                        NoopDiscDivider()
                        NoopDiscRow(symbol: "square.and.arrow.down.fill", tint: NoopHTMLColor.green, title: "Mi Band and other apps",
                                    detail: "Brought in from an export: Mi Fitness, Garmin, Oura, Samsung Health, Polar, Zepp and more, in Bring history in.")
                        NoopDiscDivider()
                        NoopDiscRow(symbol: "scalemass.fill", tint: NoopHTMLColor.blue, title: "Smart scales",
                                    detail: "Weight and body measures over Bluetooth, from Measure.")
                    }
                }
                .padding(.bottom, 22)
            }
        }
    }

    private func color(_ reach: Reach) -> Color {
        reach == .full ? NoopHTMLColor.green : reach == .partial ? NoopHTMLColor.warm : NoopHTMLColor.faint.opacity(0.5)
    }

    private func word(_ reach: Reach) -> String {
        reach == .full ? String(localized: "yes") : reach == .partial ? String(localized: "partly") : String(localized: "no")
    }

    private func dot(_ reach: Reach) -> some View {
        Circle()
            .fill(reach == .none ? Color.clear : color(reach))
            .overlay(Circle().strokeBorder(color(reach), lineWidth: reach == .none ? 1.5 : 0))
            .frame(width: 10, height: 10)
    }

    private func legend(_ reach: Reach, _ text: String) -> some View {
        HStack(spacing: 6) {
            dot(reach)
            Text(text.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
        }
    }
}

// MARK: - Siri and Shortcuts

// MARK: - Shortcuts export

private struct NoopShortcutExportPage: View {
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @AppStorage(ShortcutHealthExport.enabledKey) private var enabled = false
    @State private var rebuilding = false
    @State private var message: String?

    private static let tone = NoopHTMLColor.blue

    var body: some View {
        NoopUtilityPage(back: "Settings", title: "Shortcuts export",
                        lead: "The way into Apple Health for a sideloaded build that cannot hold the Health permission. Aura writes plain files; a Shortcut of yours reads them into Health.",
                        navigation: navigation) {
            hero
            // How the three parts meet, so the switch above makes sense (the data pages' look).
            VStack(alignment: .leading, spacing: 9) {
                NoopSectionLabel("How it works").padding(.horizontal, 2)
                NoopDiscCard {
                    NoopDiscRow(symbol: "doc.text.fill", tint: Self.tone, title: "Aura writes the files",
                                detail: "On My iPhone \u{203A} Aura \u{203A} noop_sync.txt, rewritten each time you leave the app")
                    NoopDiscDivider()
                    NoopDiscRow(symbol: "square.2.layers.3d.fill", tint: Color(hex: 0xBF5AF2), title: "Your Shortcut reads them",
                                detail: "run it by hand, or from an automation when you open Health")
                    NoopDiscDivider()
                    NoopDiscRow(symbol: "heart.fill", tint: Color(hex: 0xFF375F), title: "Health gets them",
                                detail: "heart rate, sleep and workouts, as Aura recorded them")
                }
            }
            NoopUtilityNote(text: "Shortcuts cannot write sleep stages, only asleep, awake and in bed. A build signed with the Health permission writes stages directly and does not need this.")
        }
    }

    /// The switch first, then, while it is on, the rewind for when the files went empty.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    NoopSectionLabel("Export files", color: Self.tone.opacity(0.9))
                    Text(enabled ? "Writing" : "Off")
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .tracking(-0.6)
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.opacity)
                    Text(enabled ? "each time you leave Aura" : "turn it on to feed your Shortcut")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer(minLength: 8)
                Toggle("Write the export files", isOn: $enabled).labelsHidden().tint(Self.tone)
            }
            if enabled {
                Text("Files went empty? This rewinds the export so they offer the past seven days again, for when your Shortcut never read them or you changed it.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                NoopActionButton(title: rebuilding ? "Working\u{2026}" : "Re-export the last 7 days", systemImage: "arrow.counterclockwise",
                                 enabled: !rebuilding) { rebuild() }
                    .noopPageAccent(NoopAccent(fill: Self.tone, ink: NoopHTMLColor.blueInk))
                    .padding(.top, 14)
                if let message {
                    Text(message.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.green)
                        .padding(.top, 10)
                }
            }
        }
        .modifier(NoopToneCard(tone: Self.tone, strength: enabled ? 0.2 : 0.1, radius: 24))
        .noopAnimation(NoopMotion.reveal, value: enabled)
    }

    private func rebuild() {
        rebuilding = true
        message = nil
        Task {
            ShortcutHealthExport.resetWatermark()
            ShortcutSessionExport.resetWatermarks()
            let windows = await ShortcutHealthExport.writeNow(repo: model.repo)
            let sessions = await ShortcutSessionExport.writeNow(repo: model.repo)
            var parts: [String] = []
            if case let .written(lines) = windows { parts.append(String(localized: "\(lines) heart-rate windows")) }
            if case let .written(sleepLines, workoutLines) = sessions {
                if sleepLines > 0 { parts.append(String(localized: "\(sleepLines) sleep rows")) }
                if workoutLines > 0 { parts.append(String(localized: "\(workoutLines) workouts")) }
            }
            var failed: String?
            if case let .failure(detail) = windows { failed = detail }
            if case let .failure(detail) = sessions { failed = detail }
            // The files are written again in full next time, so trying again is always safe.
            if let failed { DataBackup.note(failed) }
            message = failed != nil ? String(localized: "The files for your Shortcut were not all written. Check that this phone has free space, then try again.")
                : parts.isEmpty ? String(localized: "Nothing in the last seven days to export yet.")
                : String(localized: "Wrote \(parts.joined(separator: ", ")). Run your Shortcut now.")
            rebuilding = false
        }
    }
}

// MARK: - Downloads

/// One download's line on Storage: what it is, its size or progress, and Download, Stop or Delete.
private struct AuraPackRow: View {
    let download: AuraPackDownload
    /// Runs after the pack arrived or went, so the page's sizes follow.
    let changed: () async -> Void
    @State private var confirmDelete = false

    var body: some View {
        NoopDiscRow(symbol: download.pack.symbol, tint: Color(hex: 0xA78BFA), title: download.pack.title, detail: detail,
                    detailColor: download.problem == nil ? NoopHTMLColor.copy : NoopHTMLColor.red) {
            AuraPackStatus(download: download, onDelete: { confirmDelete = true })
        }
        .confirmationDialog("Delete \(download.pack.title.lowercased())?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { download.delete() }
        } message: {
            Text("It can be downloaded again here any time.")
        }
        .onChange(of: download.phase) { _, phase in
            guard phase == .ready || phase == .absent else { return }
            Task { await changed() }
        }
    }

    private var detail: String {
        if let problem = download.problem { return problem }
        return "\(download.pack.detail) · \(download.pack.sizeText)"
    }
}

/// A download's control at a row's end: Download, then its progress with Stop, then Delete (or nothing).
struct AuraPackStatus: View {
    let download: AuraPackDownload
    /// Nil where the row offers no delete.
    var onDelete: (() -> Void)? = nil

    var body: some View {
        switch download.phase {
        case .absent:
            NoopCapsuleAction(title: download.problem == nil ? "Download" : "Try again", tint: NoopHTMLColor.ink) { download.start() }
        case .downloading:
            HStack(spacing: NoopSpace.xs) {
                Text(download.fraction, format: .percent.precision(.fractionLength(0)))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                NoopCapsuleAction(title: "Stop", tint: NoopHTMLColor.inkSoft) { download.cancel() }
            }
        case .installing:
            ProgressView()
        case .ready:
            if let onDelete {
                NoopCapsuleAction(title: "Delete", tint: NoopHTMLColor.red, action: onDelete)
            }
        }
    }
}

// MARK: - Storage

private struct NoopStoragePage: View {
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @State private var report: AppModel.StorageReport?
    @State private var cleaning = false
    @State private var cleaned: String?
    @State private var confirmBackups = false
    @State private var confirmClean = false

    /// The page's colour: Storage's own on Your data.
    private static let tone = Color(hex: 0x00C7BE)

    /// One kind of data on the phone: its row, its share of the bar, its colour.
    private struct Part: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let color: Color
        let bytes: Int64?
    }

    /// Everything kept, biggest share of the page's attention first: the record, then what can go. Parts that
    /// hold nothing are left out, except the record and backups, which always say where they stand.
    private var parts: [Part] {
        guard let report else { return [] }
        let inv = report.inventory
        var out: [Part] = [
            .init(id: "record", title: "Your record", detail: "every night, session and reading, in one database",
                  symbol: "cylinder.fill", color: Self.tone, bytes: report.db),
            .init(id: "backups", title: "Backups", detail: backupDetail, symbol: "externaldrive.fill",
                  color: NoopHTMLColor.blush, bytes: report.backups),
        ]
        if let inv {
            if inv.bytes(.restoreCopies) > 0 {
                out.append(.init(id: "restores", title: "Copies from restores", detail: "your record as it was before a restore",
                                 symbol: "clock.arrow.circlepath", color: NoopHTMLColor.warm, bytes: inv.bytes(.restoreCopies)))
            }
            if inv.bytes(.labPages) > 0 {
                out.append(.init(id: "lab", title: "Lab report pages", detail: "the pages you scanned or picked",
                                 symbol: "drop.fill", color: NoopHTMLColor.red, bytes: inv.bytes(.labPages)))
            }
            if inv.bytes(.foodPhotos) > 0 {
                out.append(.init(id: "food", title: "Food photos", detail: "photos kept with your meals",
                                 symbol: "fork.knife", color: NoopHTMLColor.green, bytes: inv.bytes(.foodPhotos)))
            }
            out.append(.init(id: "caches", title: "Caches", detail: "results Aura works out again when needed",
                             symbol: "bolt.horizontal.fill", color: Color(hex: 0x4FB8E8), bytes: inv.bytes(.caches)))
            if inv.bytes(.downloads) > 0 {
                out.append(.init(id: "downloads", title: "Downloads", detail: "exercise videos and the log reader, below",
                                 symbol: "arrow.down.circle.fill", color: Color(hex: 0xA78BFA), bytes: inv.bytes(.downloads)))
            }
        }
        if report.inbox + report.importTemp > 0 {
            out.append(.init(id: "working", title: "Working files", detail: "left over from sharing, picking and unpacking files",
                             symbol: "doc.on.doc.fill", color: NoopHTMLColor.copy, bytes: report.inbox + report.importTemp))
        }
        if let other = inv?.bytes(.other), other > 0 {
            out.append(.init(id: "other", title: "Everything else", detail: "settings, Svea's memory, widgets and the rest",
                             symbol: "ellipsis", color: NoopHTMLColor.night, bytes: other))
        }
        return out
    }

    var body: some View {
        NoopUtilityPage(back: "Settings", title: "Storage",
                        lead: "What Aura is keeping on this phone. Your record is the database; the rest is working space and backups that can go.",
                        navigation: navigation) {
            hero
            VStack(alignment: .leading, spacing: 9) {
                NoopSectionLabel("What takes the space").padding(.horizontal, 2)
                NoopDiscCard {
                    ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                        if index > 0 { NoopDiscDivider() }
                        partRow(part)
                    }
                }
            }
            // The big files Aura fetches only when asked, each with its size and a way to get or remove it.
            VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
                NoopSectionLabel("Downloads").padding(.horizontal, 2)
                NoopDiscCard {
                    ForEach(Array(AuraPack.allCases.enumerated()), id: \.element) { index, pack in
                        if index > 0 { NoopDiscDivider() }
                        AuraPackRow(download: AuraDownloads.shared.download(pack)) {
                            report = await model.storageReport()
                        }
                    }
                }
            }
            if let report, report.backupCount > 1 {
                NoopActionButton(title: String(localized: "Delete \(report.backupCount - 1) older backups"), systemImage: "trash",
                                 variant: .secondary, enabled: !cleaning) {
                    confirmBackups = true
                }
                .confirmationDialog("Keep only the newest backup?", isPresented: $confirmBackups, titleVisibility: .visible) {
                    Button("Delete \(report.backupCount - 1) older backups", role: .destructive) { deleteOlderBackups() }
                } message: {
                    Text("Your record stays as it is. You can't restore to an older day after this.")
                }
            }
            NoopUtilityNote(text: "Clearing never touches your record. Deleting the record itself lives under Your data \u{203A} Privacy, behind its own confirmation.")
        }
        .task { report = await model.storageReport() }
    }

    /// The answer first, as the Backups page: how much Aura keeps, a bar of what it is in
    /// each part's colour, and the safe clean when there is something to free.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopSectionLabel("Aura on this phone", color: Self.tone.opacity(0.85))
            Text(format(report?.inventory?.total))
                .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                .tracking(-0.6)
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
                .contentTransition(.numericText())
                .padding(.top, 4)
            Text("as iPhone Settings counts it")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
            shareBar.padding(.top, 16)
            if let cleaned {
                Text(cleaned.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.green)
                    .padding(.top, 12)
            }
            if let inv = report?.inventory, inv.cleanable > 0 {
                NoopActionButton(title: cleaning ? String(localized: "Freeing\u{2026}") : String(localized: "Free \(format(inv.cleanable))"),
                                 systemImage: "sparkles", enabled: !cleaning) {
                    confirmClean = true
                }
                .noopPageAccent(NoopAccent(fill: Self.tone, ink: NoopHTMLColor.aquaInk))
                .padding(.top, 18)
                .confirmationDialog("Free \(format(inv.cleanable))?", isPresented: $confirmClean, titleVisibility: .visible) {
                    Button("Free \(format(inv.cleanable))", role: .destructive) { safeClean(inv) }
                } message: {
                    Text(cleanMessage(inv))
                }
            }
        }
        .modifier(NoopToneCard(tone: Self.tone, strength: 0.18, radius: 24))
        .accessibilityElement(children: .contain)
    }

    /// Each part's share of the whole, in its colour; a part too small to see still shows as a sliver.
    private var shareBar: some View {
        let shown = parts.filter { ($0.bytes ?? 0) > 0 }
        let sum = max(1, shown.reduce(Int64(0)) { $0 + ($1.bytes ?? 0) })
        return GeometryReader { proxy in
            let gaps = CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(shown) { part in
                    Capsule().fill(part.color)
                        .frame(width: max(4, (proxy.size.width - gaps) * CGFloat(Double(part.bytes ?? 0) / Double(sum))))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func partRow(_ part: Part) -> some View {
        NoopDiscRow(symbol: part.symbol, tint: part.color, title: part.title, detail: part.detail) {
            Text(format(part.bytes))
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .accessibilityElement(children: .combine)
    }

    private var backupDetail: String {
        guard let report else { return String(localized: "copies of your record kept on this phone") }
        return report.backupCount == 1 ? String(localized: "1 copy of your record kept on this phone")
            : String(localized: "\(report.backupCount) copies of your record kept on this phone")
    }

    private func deleteOlderBackups() {
        cleaning = true
        Task {
            let freed = await Task.detached { FolderBackup.deleteOlderPhoneBackups() }.value
            report = await model.storageReport()
            cleaned = String(localized: "Cleared \(format(freed)).")
            cleaning = false
        }
    }

    private func format(_ bytes: Int64?) -> String {
        guard let bytes else { return "—" }
        // "None" reads better than the formatter's "Zero KB".
        guard bytes > 0 else { return String(localized: "None") }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func safeClean(_ inv: StorageInventory) {
        cleaning = true
        Task {
            let before = inv.total
            let after = await model.safeClean(inv)
            report = after
            let freed = max(0, before - (after.inventory?.total ?? before))
            cleaned = String(localized: "Freed \(format(freed)).")
            cleaning = false
        }
    }

    /// What the clean removes, said before it runs.
    private func cleanMessage(_ inv: StorageInventory) -> String {
        var lines: [String] = []
        if let r = report, r.inbox + r.importTemp > 0 { lines.append(String(localized: "Working files")) }
        if !inv.oldRestoreCopies.isEmpty {
            lines.append(inv.oldRestoreCopies.count == 1 ? String(localized: "1 copy from a restore over a week ago")
                         : String(localized: "\(inv.oldRestoreCopies.count) copies from restores over a week ago"))
        }
        if !inv.duplicateBackups.isEmpty {
            lines.append(inv.duplicateBackups.count == 1 ? String(localized: "1 backup saved twice")
                         : String(localized: "\(inv.duplicateBackups.count) backups saved twice"))
        }
        return lines.joined(separator: ", ") + ". " + String(localized: "Your record and your newest backup stay.")
    }
}

#endif
