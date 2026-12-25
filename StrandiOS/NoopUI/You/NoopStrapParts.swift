import SwiftUI
import Charts
import StrandAnalytics
import StrandDesign
import StrandFitness

// The parts of Strap controls: its battery week, its tiles, the sync button and the Details sheet.

// MARK: Battery, as the hero shows it

/// The strap's battery facts the ring needs beyond the percent.
enum NoopStrapPower {
    /// When a charge reaches 100%: the climb at the end of `samples` (each reading at or above the one before),
    /// timed from its first reading to its last. Nil under 10 minutes or 2 points of rise, so a pack that is
    /// attached but not charging (#1935) never gets a time, and nil past a day.
    static func fullAt(samples: [(ts: Int, soc: Double)]) -> Date? {
        guard let last = samples.last, last.soc < 100 else { return nil }
        var start = samples.count - 1
        while start > 0, samples[start - 1].soc <= samples[start].soc { start -= 1 }
        // Timed from the last reading at the bottom, so a flat stretch before the rise does not slow it.
        while start < samples.count - 1, samples[start + 1].soc == samples[start].soc { start += 1 }
        let first = samples[start]
        let span = Double(last.ts - first.ts), rise = last.soc - first.soc
        guard span >= 600, rise >= 2 else { return nil }
        let left = (100 - last.soc) / (rise / span)
        guard left < 86_400 else { return nil }
        return Date(timeIntervalSince1970: Double(last.ts) + left)
    }
}

// MARK: Battery history

/// The strap's last week of charge for the battery card, and the readings the charge estimate times.
struct NoopStrapBatteryWeek: Equatable {
    struct Point: Equatable, Identifiable {
        let ts: Int
        let soc: Double
        var id: Int { ts }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
    }

    /// The last reading of each half hour.
    let points: [Point]
    /// The top of each charge (`BatteryEstimator.charges`).
    let charges: [Point]
    /// Every reading of the last six hours.
    let recent: [Point]
    /// How long a full charge lasts at the measured drain; nil until a discharge is measured.
    let lastsHours: Double?

    init(levels: [(ts: Int, soc: Double)], ratedHours: Double) {
        var buckets: [Point] = []
        for level in levels {
            let point = Point(ts: level.ts, soc: level.soc)
            if let last = buckets.last, last.ts / 1_800 == level.ts / 1_800 { buckets[buckets.count - 1] = point } else { buckets.append(point) }
        }
        points = buckets
        charges = BatteryEstimator.charges(samples: levels).map { Point(ts: $0.ts, soc: $0.percent) }
        let since = (levels.last?.ts ?? 0) - 6 * 3_600
        recent = levels.filter { $0.ts >= since }.map { Point(ts: $0.ts, soc: $0.soc) }
        if let estimate = BatteryEstimator.estimate(samples: levels, ratedHours: ratedHours),
           estimate.source == .measured, estimate.currentSoc >= 5 {
            lastsHours = estimate.remainingHours * 100 / estimate.currentSoc
        } else {
            lastsHours = nil
        }
    }
}

/// The battery week, read again after each sync and kept here so only the views that draw it redraw.
@MainActor @Observable
final class NoopStrapBatteryStore {
    static let shared = NoopStrapBatteryStore()
    private(set) var week: NoopStrapBatteryWeek?

    func reload(_ repo: Repository, ratedHours: Double) async {
        let week = NoopStrapBatteryWeek(levels: await repo.batteryLevels(), ratedHours: ratedHours)
        if week != self.week { self.week = week }
    }
}

// MARK: Battery card

/// The charge over the week, each charge marked with a bolt, and how long a full charge lasts.
/// Not drawn until there are readings to draw.
struct NoopStrapBatteryWeekCard: View {
    let demo: NoopStrapDemo?
    private let store = NoopStrapBatteryStore.shared

    /// "A full charge lasts about 12.5 days.", the number in the app's locale: hours under two days, else days.
    static func fullChargeLasts(_ hours: Double) -> String {
        if hours < 48 { return String(localized: "A full charge lasts about \(Int(hours.rounded())) h.") }
        let days = (hours / 24).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale))
        return String(localized: "A full charge lasts about \(days) days.")
    }

    var body: some View {
        if let week = demo?.week ?? store.week, week.points.count >= 2 {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Battery").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: NoopSpace.xs)
                    Text("Last 7 days").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Chart {
                    ForEach(week.points) { point in
                        AreaMark(x: .value("Time", point.date), y: .value("Battery", point.soc))
                            .foregroundStyle(LinearGradient(colors: [NoopHTMLColor.aqua.opacity(0.28), NoopHTMLColor.aqua.opacity(0)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value("Battery", point.soc))
                            .foregroundStyle(NoopHTMLColor.aqua)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                            .interpolationMethod(.monotone)
                    }
                    ForEach(week.charges) { charge in
                        PointMark(x: .value("Time", charge.date), y: .value("Battery", charge.soc))
                            .symbol {
                                Image(systemName: "bolt.circle.fill")
                                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold))
                                    .foregroundStyle(NoopHTMLColor.green, NoopHTMLColor.canvas)
                            }
                    }
                }
                .chartYScale(domain: 0...108)
                .chartYAxis {
                    AxisMarks(values: [0, 50, 100]) { mark in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                        AxisValueLabel {
                            Text(((mark.as(Double.self) ?? 0) / 100).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale)))
                                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow))
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(height: 92)
                .noopChartVoice(String(localized: "Battery")) {
                    NoopChartVoice(title: String(localized: "Battery"), dated: week.points.map { ($0.date, Double($0.soc)) }) {
                        ($0 / 100).formatted(.percent.precision(.fractionLength(0)).locale(AppLanguage.activeLocale))
                    }
                }
                if let hours = week.lastsHours {
                    Text(Self.fullChargeLasts(hours))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity)
            .modifier(NoopStackSurface(radius: NoopRadius.panel))
        }
    }
}

// MARK: Tiles

/// A small glass tile: a label over a value.
struct NoopStrapTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            Text(value.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.m)
        .modifier(NoopStackSurface(radius: NoopRadius.card))
        .accessibilityElement(children: .combine)
    }
}

/// The Last sync tile, on its own so a sync redraws only it; the words step every half minute.
struct NoopStrapLastSyncTile: View {
    let demo: NoopStrapDemo?
    @Environment(LiveState.self) private var live

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            NoopStrapTile(title: "Last sync", value: value(at: context.date))
        }
    }

    private func value(at now: Date) -> String {
        let ts = demo != nil ? now.timeIntervalSince1970 - NoopStrapDemo.lastSyncedAgo : live.lastSyncedAt
        guard let ts else { return "\u{2014}" }
        let when = Date(timeIntervalSince1970: ts)
        if now.timeIntervalSince(when) < 60 { return String(localized: "Just now") }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: when, relativeTo: now)
    }
}

// MARK: Details

/// "Details": the strap's firmware, link, history and battery facts, on a small sheet. Testers quote them in bug
/// reports.
struct NoopStrapDetailsRow: View {
    let demo: NoopStrapDemo?
    let connected: Bool
    let lastCharged: String?
    @Environment(LiveState.self) private var live
    @State private var open = false

    var body: some View {
        NoopStrapLinkRow(title: "Details") { open = true }
        .sheet(isPresented: $open) {
            NoopStrapDetailsSheet(demo: demo, connected: connected, lastCharged: lastCharged) { open = false }
                .environment(live)
                .noopFloatingSheet(height: 380)
        }
    }
}

struct NoopStrapDetailsSheet: View {
    let demo: NoopStrapDemo?
    let connected: Bool
    let lastCharged: String?
    let close: () -> Void
    @Environment(LiveState.self) private var live

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.rowGap) {
            NoopSheetHeader(title: "Details", close: close) { EmptyView() }
                .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.xs)
            // The strap reports it a moment after linking.
            NoopStrapFact.row("Firmware", connected ? (live.strapFirmware ?? "Checking") : "\u{2014}")
            NoopStrapFact.row("Secure link", connected && (demo != nil || live.encryptedBond) ? "Encrypted" : "\u{2014}")
            NoopStrapHistoryFact(demo: demo)
            if demo == nil { NoopStrapCertificateAndBatteryFacts(connected: connected) }
            NoopStrapFact.row("Last charged", (demo != nil ? NoopStrapDemo.lastCharged : lastCharged) ?? "\u{2014}")
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
    }
}

enum NoopStrapFact {
    /// "08:14, to 100%" today, "Tue 9 Dec, to 84%" before; nil when no charge is stored.
    static func lastCharged(_ charge: BatteryEstimator.Charge?) -> String? {
        guard let charge else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(charge.ts))
        let when = Calendar.current.isDateInToday(date)
            ? AppClock.hourMinute(date)
            : date.formatted(Date.FormatStyle(locale: AppClock.activeLocale).weekday(.abbreviated).day().month(.abbreviated))
        return String(localized: "\(when), to \(Int(charge.percent.rounded()))%")
    }

    /// One fact on the Details sheet: its name and its value.
    static func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            Spacer()
            Text(value.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft).multilineTextAlignment(.trailing)
                .lineLimit(1).minimumScaleFactor(0.8).contentTransition(.opacity)
        }
    }
}

// MARK: History

/// The strap card's History row, on its own so a landing history chunk redraws only this row. The words claim no
/// more than this link showed (`StrapHistoryHold.reading`): "Locked" only when the strap said so. The card's status
/// note, right under this row, already says what a held history means, so nothing more is written here.
struct NoopStrapHistoryFact: View {
    var demo: NoopStrapDemo?
    @Environment(LiveState.self) private var live

    var body: some View {
        // Literals at the call, so the catalog seed finds them.
        switch reading {
        case .readable where unlocked: NoopStrapFact.row("History", "Readable, strap unlocked")
        case .readable: NoopStrapFact.row("History", "Readable")
        case .locked: NoopStrapFact.row("History", "Locked")
        case .held: NoopStrapFact.row("History", "Not handed over")
        case .unknown: NoopStrapFact.row("History", "\u{2014}")
        }
    }

    private var reading: StrapHistoryHold.Reading {
        if let demo { return demo == .off ? .unknown : demo == .locked ? .locked : .readable }
        return live.historyReading
    }

    /// Said here, in one row, in place of a Certificate row that would read "Expired" beside "Readable".
    private var unlocked: Bool {
        if let demo { return demo == .unlocked }
        return StrapHistoryHold.isUnlocked(reading: reading, certificateSecondsLeft: live.strapCertificateSecondsLeft,
                                           firmware: live.strapFirmware)
    }
}

// MARK: Certificate and battery wear

/// A 5.0/MG's certificate countdown (from the strap's own hello) and its battery wear (from its fuel gauge), on their
/// own so a new reading redraws only these rows. Each row shows only once the strap has said it.
struct NoopStrapCertificateAndBatteryFacts: View {
    let connected: Bool
    @Environment(LiveState.self) private var live

    var body: some View {
        if connected, let seconds = live.strapCertificateSecondsLeft,
           Self.certificateShown(secondsLeft: seconds, firmware: live.strapFirmware, reading: live.historyReading) {
            NoopStrapFact.row("Certificate", Self.certificateValue(secondsLeft: seconds))
        }
        if let battery = live.strapBatteryHealth {
            NoopStrapFact.row("Battery health", battery.estimated
                                      ? String(localized: "About \(battery.percent)%") : String(localized: "\(battery.percent)%"))
            NoopStrapFact.row("Charge cycles", battery.cycles.formatted())
        }
    }

    /// The countdown matters only where the certificate gates history: firmware that locks, or a strap holding its
    /// history now. A 5.0 on 50.42 reports a run-out certificate and still hands history over; "Expired" there
    /// would read as a fault. A run-out certificate shows only while the strap holds its history: when history is
    /// readable the History row says the strap is unlocked, and before this link has shown either, neither is claimed.
    static func certificateShown(secondsLeft: Int, firmware: String?, reading: StrapHistoryHold.Reading) -> Bool {
        if reading == .locked || reading == .held { return true }
        return secondsLeft > 0 && StrapHistoryHold.firmwareCanLock(firmware)
    }

    /// "Expired", "Expires today", "Expires in 1 day", "Expires in 12 days".
    static func certificateValue(secondsLeft: Int) -> String {
        guard secondsLeft > 0 else { return String(localized: "Expired") }
        let days = secondsLeft / 86_400
        switch days {
        case 0: return String(localized: "Expires today")
        case 1: return String(localized: "Expires in 1 day")
        default: return String(localized: "Expires in \(days) days")
        }
    }
}

// MARK: Sync

/// Strap controls' sync button, beside `trailing` (Buzz) as two equal quiet glass buttons. It follows the offload it
/// started: starting, syncing, then synced or failed. A tap the strap ignores because it is already caught up reads
/// "Already up to date". The line under the pair speaks only when there is something to say (a failure, a sync running);
/// the Last sync tile says when it last synced.
struct NoopStrapSyncButton<Trailing: View>: View {
    let connected: Bool
    /// After a tap on Reconnect, while the strap is looked for.
    var looking = false
    let sync: () -> Void
    let reconnect: () -> Void
    @ViewBuilder var trailing: Trailing

    @Environment(LiveState.self) private var live
    @State private var requestedAt: Date?
    @State private var sawSyncing = false
    @State private var outcome: Outcome?

    enum Outcome: Equatable { case synced, upToDate, failed(String) }
    private enum Phase { case idle, starting, syncing, done(Outcome) }

    private static var green: Color { Color(hex: 0x8FE3B4) }

    /// One sync for the whole chain: a backlog comes in passes, and the moment between two of them is not its end.
    private var syncing: Bool { live.backfilling || live.syncChainContinues || NoopStrapDemo.current == .syncing }

    private var phase: Phase {
        if syncing { return .syncing }
        if requestedAt != nil { return .starting }
        if let outcome { return .done(outcome) }
        return .idle
    }

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            NoopYouRow {
                Button {
                    guard connected else { if !looking { reconnect() }; return }
                    guard !syncing, requestedAt == nil else { return }
                    outcome = nil
                    sawSyncing = false
                    requestedAt = Date()
                    sync()
                } label: {
                    NoopStrapQuietLabel(title: title, ink: ink, filled: !connected && !looking) { icon }
                }
                .buttonStyle(NoopHTMLPressStyle())
                .noopAnimation(NoopMotion.swap, value: title)

                trailing
            }

            if syncing { NoopSyncProgress() }
            if let caption {
                Text(caption.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(captionColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
            }
        }
        .noopAnimation(NoopMotion.swap, value: caption)
        .onChange(of: syncing) { _, now in
            if now {
                sawSyncing = true
                requestedAt = nil
            } else if sawSyncing {
                sawSyncing = false
                finish(live.lastSyncError.map(Outcome.failed) ?? .synced)
            }
        }
        .task(id: requestedAt) {
            // The strap ignores a tap when it is already caught up or another sync just ran: no offload
            // starts. Give it a few seconds to begin before saying so.
            guard requestedAt != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            guard requestedAt != nil, !syncing else { return }
            requestedAt = nil
            finish(.upToDate)
        }
        .task(id: outcome) {
            guard outcome != nil else { return }
            try? await Task.sleep(for: .seconds(8))
            outcome = nil
        }
    }

    private func finish(_ o: Outcome) {
        outcome = o
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred({
            if case .failed = o { return .error } else { return .success }
        }())
        #endif
    }

    private var title: String {
        guard connected else { return looking ? "Looking…" : "Reconnect" }
        switch phase {
        case .idle: return "Sync now"
        case .starting: return "Starting sync…"
        case .syncing: return "Syncing…"
        case .done(.synced): return "Synced"
        case .done(.upToDate): return "Already up to date"
        case .done(.failed): return "Sync didn't finish"
        }
    }

    @ViewBuilder private var icon: some View {
        switch connected ? phase : looking ? .starting : .idle {
        case .starting, .syncing:
            ProgressView().controlSize(.small).tint(NoopHTMLColor.blueLight)
        case .done(.failed):
            Image(systemName: "exclamationmark.triangle.fill")
        case .done:
            Image(systemName: "checkmark")
        case .idle:
            Image(systemName: "arrow.triangle.2.circlepath")
        }
    }

    private var tone: Int {   // 0 primary, 1 working or away, 2 good, 3 bad
        guard connected else { return 1 }
        switch phase {
        case .idle: return 0
        case .starting, .syncing: return 1
        case .done(.failed): return 3
        case .done: return 2
        }
    }

    private var ink: Color {
        [NoopHTMLColor.ink, NoopHTMLColor.blueLight, Self.green, Color(hex: 0xFF9A8A)][tone]
    }

    private var caption: String? {
        if case .done(.failed(let why)) = phase, connected { return why }
        if syncing {
            if StrapStatus(live) == .needsYou(.historyHeld) { return "Asking the strap for its history" }
            return "Pulling stored history from the strap. Keep it close."
        }
        return nil
    }

    private var captionColor: Color {
        if case .done(.failed) = phase, connected { return Color(hex: 0xFF9A8A) }
        return NoopHTMLColor.faint
    }
}

/// A device page's quiet glass button face: an icon and a title on clear glass, filling its half of the row. `filled` is
/// blue instead, for the one thing to do now.
struct NoopStrapQuietLabel<Icon: View>: View {
    let title: String
    let ink: Color
    var filled = false
    @ViewBuilder var icon: Icon

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            icon
            Text(title.noopLocalized).contentTransition(.opacity).lineLimit(1).minimumScaleFactor(0.75)
        }
        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, NoopSpace.s)
        .frame(maxWidth: .infinity)
        .frame(minHeight: NoopControlSize.large.height)
        .modifier(NoopStackSurface(on: !filled, radius: NoopControlSize.large.height / 2, inset: 0))
        .background { if filled { Capsule().fill(NoopHTMLColor.blue.opacity(0.24)).strokeBorder(NoopHTMLColor.blueLight.opacity(0.3), lineWidth: 0.5) } }
    }
}
