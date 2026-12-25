#if os(iOS)
import Foundation
import Observation
import WhoopStore

/// The You hub's measured record for the production shell: the wearer's usual sleep window (for the
/// 24-hour dial and the bedtime card), the need, and the counts the hub rows print.
struct NoopYouRecord: Equatable {
    /// Local hour-of-day (0..<24) of the usual onset and wake, a circular mean over recent nights.
    var usualOnsetHour: Double?
    var usualWakeHour: Double?
    /// Nights behind the usual window.
    var windowNights = 0
    var needMin: Double = 0
    var needNights = 0
    var loaded = false

    /// Recent nights the usual window is averaged over.
    static let windowSpan = 30

    static func build(days: [DailyMetric], sessions: [CachedSleepSession],
                      calendar: Calendar = .current) -> NoopYouRecord {
        var record = NoopYouRecord()
        let recent = sessions.sorted { $0.endTs > $1.endTs }.prefix(windowSpan)
        func hour(_ ts: Int) -> Double {
            let d = Date(timeIntervalSince1970: TimeInterval(ts))
            let c = calendar.dateComponents([.hour, .minute], from: d)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        }
        func circularMean(_ hours: [Double]) -> Double? {
            guard !hours.isEmpty else { return nil }
            let angles = hours.map { $0 / 24 * 2 * .pi }
            let x = angles.map(cos).reduce(0, +), y = angles.map(sin).reduce(0, +)
            guard abs(x) + abs(y) > 1e-9 else { return nil }
            var mean = atan2(y, x) / (2 * .pi) * 24
            if mean < 0 { mean += 24 }
            return mean
        }
        record.usualOnsetHour = circularMean(recent.map { hour($0.effectiveStartTs) })
        record.usualWakeHour = circularMean(recent.map { hour($0.endTs) })
        record.windowNights = recent.count
        record.needMin = SleepModel.debtNeedMin(days: days)
        record.needNights = days.filter { ($0.totalSleepMin ?? 0) > 0 }.count
        record.loaded = true
        return record
    }

    /// "23:20" in the wearer's clock setting.
    static func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded()) % (24 * 60)
        var c = DateComponents(); c.hour = minutes / 60; c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? Date()
        return AppClock.hourMinuteFormatter().string(from: date)
    }

    /// One or two initials from a display name (first and last word), per spec 44 §5.1.
    static func initials(_ name: String?) -> String? {
        guard let words = name?.split(whereSeparator: \.isWhitespace), let first = words.first?.first else {
            return nil
        }
        guard words.count > 1, let last = words.last?.first else { return String(first).uppercased() }
        return (String(first) + String(last)).uppercased()
    }
}

@MainActor
@Observable
final class NoopYouStore {
    private(set) var record = NoopYouRecord()

    func load(from repo: Repository) async {
        guard repo.loaded else { return }
        let sessions = await repo.allSleepSessions()
        let next = NoopYouRecord.build(days: repo.days, sessions: sessions.isEmpty ? repo.sleeps : sessions)
        if next != record { record = next }
    }
}
#endif

#if os(iOS)
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Settings pages draw a row as one line; its detail stays with the item, for search.
    @Entry var noopCompactRows = false
}

struct NoopRowTitle: View {
    let text: String
    @Environment(\.noopCompactRows) private var compact
    /// The body size, scaled with Dynamic Type as `.body` is. A text style turns on iOS's automatic hyphenation,
    /// which cut German and Russian switch labels mid-word ("Sperrbild-schirm", "предупрежде-ние"); a sized font
    /// wraps them at word boundaries (17 Dec 2026).
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = NoopType.subhead
    /// Below 1 while one word is wider than the column ("Körperzusammensetzung", "ექსპონენციალური"): the title
    /// shrinks until that word fits instead of breaking it mid-word (Duo review, 17 Dec 2026).
    @State private var fit: CGFloat = 1
    @Environment(\.noopWindow) private var window

    var body: some View {
        let shown = text.noopLocalized
        Text(shown)
            .font(.system(size: size * fit))
            .foregroundStyle(.white)
            // A word that does not fit fills the first line, so the title's width is the column's then.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                let widest = Self.widestWord(shown, size: size)
                if widest * fit > width + 0.5 { fit = max(0.6, width / widest) }
            }
            // A fold opened or closed: measured afresh at full size, as the column it shrank for is gone.
            .onChange(of: window.width) { fit = 1 }
    }

    /// The widest word of `text` at `size`, in the font the title draws with.
    private static func widestWord(_ text: String, size: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: size)
        return text.split(whereSeparator: \.isWhitespace)
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
    }
}

/// A Settings row's title and its value: side by side when they fit, the value under the title when
/// they do not (large text, a long translation), as Apple's Settings does.
struct NoopSettingsTitleValue: View {
    let title: String
    var value: String? = nil

    var body: some View {
        if let value {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    NoopRowTitle(text: title)
                    Spacer(minLength: 8)
                    valueText(value)
                }
                VStack(alignment: .leading, spacing: 2) {
                    NoopRowTitle(text: title)
                    valueText(value)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            NoopRowTitle(text: title)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func valueText(_ value: String) -> some View {
        Text(value.noopLocalized).font(.body).foregroundStyle(NoopSettingsColor.secondary)
    }
}

/// The ⓘ beside a switch on a Settings page: a tap pops up what the switch does, so the row stays one line.
struct NoopRowInfo: View {
    let title: String
    let text: String
    @Environment(\.noopSettingsSurface) private var settingsSurface
    @State private var showing = false

    var body: some View {
        if settingsSurface && !text.isEmpty {
            Button { showing = true } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(NoopSettingsColor.secondary)
                    .frame(width: 30, height: 22)
                    .contentShape(Rectangle().inset(by: -11))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("About \(title)")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title.noopLocalized).font(.body.weight(.semibold)).foregroundStyle(.white)
                    Text(text.noopLocalized).font(.subheadline).foregroundStyle(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(width: 280, alignment: .leading)
                .presentationCompactAdaptation(.popover)
            }
        }
    }
}

struct NoopRowDetail: View {
    let text: String
    @Environment(\.noopCompactRows) private var compact
    @Environment(\.noopSettingsSurface) private var settingsSurface

    var body: some View {
        if !compact && !settingsSurface {
            Text(text.noopLocalized)
                .font(.subheadline)
                .foregroundStyle(NoopSettingsColor.secondary)
                .lineSpacing(2)
        }
    }
}

/// The designed "Later" chip (`soonRow`'s), for a control that has no feature behind it yet.
struct NoopLaterChip: View {
    var body: some View {
        Text("Later")
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .noopCapsTracking(0.95)
            .textCase(String.noopHasCaps ? .uppercase : nil)
            .foregroundStyle(Color(hex: 0x7F8A85))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
    }
}
#endif

#if os(iOS)
/// "Everything you logged", measured: recorded sleeps, sessions and journal answers, grouped by day,
/// newest first, over the last sixty days. Rows carry only what the store recorded.
struct NoopHistoryRecord: Equatable {
    enum Kind: Equatable { case session, sleep, log }
    struct Entry: Equatable {
        let kind: Kind
        let date: Date
        let name: String
        let detail: String
        let value: String
        let sport: String?
    }
    struct Day: Equatable { let label: String; let entries: [Entry] }

    var days: [Day] = []
    var monthName = ""
    var monthSessions = 0
    var monthMovingMin = 0
    var monthStrain: Double?
    var loaded = false

    static let span = 60

    /// A yes to a starter question, said as what happened: "Alcohol", not "Did you drink any alcohol?".
    /// The wearer's own questions are shown as they wrote them.
    static func logged(_ question: String) -> String {
        let said: [String: String] = [
            "Did you drink any alcohol?": "Alcohol",
            "Did you have caffeine late in the day?": "Caffeine late in the day",
            "Did you view a screen in bed?": "A screen in bed",
            "Did you eat close to bedtime?": "Ate close to bedtime",
            "Did you feel stressed?": "Felt stressed",
            "Did you use a sauna?": "Sauna",
            "Did you share your bed?": "Shared the bed",
            "Did you feel sick or ill?": "Felt sick or ill",
            "Did you take magnesium?": "Magnesium",
            "Did you read before bed?": "Read before bed",
            "Coffee after 2pm": String(localized: "Coffee after \("14:00".noopClock)"),
        ]
        return said[question.trimmingCharacters(in: .whitespacesAndNewlines)] ?? question
    }

    static func build(sleeps: [CachedSleepSession], workouts: [WorkoutRow], journal: [JournalEntry],
                      needMin: Double, now: Date = Date(), calendar: Calendar = .current) -> NoopHistoryRecord {
        let clock = AppClock.hourMinuteFormatter()
        let cutoff = calendar.date(byAdding: .day, value: -span, to: calendar.startOfDay(for: now)) ?? now
        var entries: [Entry] = []

        for s in sleeps {
            let end = Date(timeIntervalSince1970: TimeInterval(s.endTs))
            guard end >= cutoff else { continue }
            let start = Date(timeIntervalSince1970: TimeInterval(s.effectiveStartTs))
            let asleep = SleepNightDecode.decodedAsleepMinutes(s.stagesJSON, effectiveStartTs: s.effectiveStartTs)
            guard asleep > 0 else { continue }
            // First sleep to final waking, the same window Today's Last night card shows; the in-bed
            // edges only when the night has no stage timeline.
            let segments = SleepNightDecode.decodeSegments(s.stagesJSON, sessionStart: s.effectiveStartTs)?.intervals
            let bed = segments.flatMap { $0.count >= 2 ? NoopRestRecord.Bed(segments: $0, start: start, end: end) : nil }
            let diff = asleep - needMin
            let delta = needMin > 0
                ? (diff >= 0 ? String(localized: " · \(NoopRestRecord.duration(abs(diff))) over your need") : String(localized: " · \(NoopRestRecord.duration(abs(diff))) short of your need")) : ""
            entries.append(.init(kind: .sleep, date: end,
                                 name: String(localized: "Slept \(NoopRestRecord.duration(asleep))"),
                                 detail: "\(clock.string(from: bed?.fellAsleep ?? start)) \u{2192} \(clock.string(from: bed?.finalWake ?? end))\(delta)",
                                 value: "", sport: nil))
        }
        for w in workouts {
            let start = Date(timeIntervalSince1970: TimeInterval(w.startTs))
            guard start >= cutoff else { continue }
            let minutes = Int(((w.durationS ?? Double(w.endTs - w.startTs)) / 60).rounded())
            var detail = String(localized: "\(clock.string(from: start)) \u{00B7} \(minutes) min")
            if let avg = w.avgHr { detail += String(localized: " \u{00B7} avg \(avg) bpm") }
            entries.append(.init(kind: .session, date: start, name: WorkoutSource.displaySport(w.sport),
                                 detail: detail, value: w.strain.map { String(localized: "strain \(noopStrainShort($0))") } ?? "",
                                 sport: w.sport))
        }
        let dayParser = DateFormatter()
        dayParser.locale = Locale(identifier: "en_US_POSIX"); dayParser.dateFormat = "yyyy-MM-dd"
        // Grouped by what the row will say, so the day log's "Alcohol" and the journal's "Did you drink
        // any alcohol?" are one line on a day, not two.
        for (key, group) in Dictionary(grouping: journal.filter { $0.answeredYes }, by: { "\($0.day)|\(Self.logged($0.question))" }) {
            guard let first = group.first, let date = dayParser.date(from: first.day), date >= cutoff else { continue }
            _ = key
            entries.append(.init(kind: .log, date: date.addingTimeInterval(12 * 3600), name: Self.logged(first.question),
                                 detail: first.notes ?? "", value: Set(group.map(\.question)).count == 1 && group.count > 1 ? "\u{00D7}\(group.count)" : "",
                                 sport: nil))
        }

        let long = DateFormatter(); long.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        let grouped = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
        var record = NoopHistoryRecord()
        record.days = grouped.keys.sorted(by: >).map { day in
            let label = calendar.isDateInToday(day) ? "Today" : calendar.isDateInYesterday(day) ? "Yesterday" : long.string(from: day)
            return Day(label: label, entries: grouped[day]!.sorted { $0.date > $1.date })
        }
        let month = DateFormatter(); month.setLocalizedDateFormatFromTemplate("MMMM")
        record.monthName = month.string(from: now)
        let thisMonth = workouts.filter {
            calendar.isDate(Date(timeIntervalSince1970: TimeInterval($0.startTs)), equalTo: now, toGranularity: .month)
        }
        record.monthSessions = thisMonth.count
        record.monthMovingMin = Int(thisMonth.reduce(0.0) { $0 + ($1.durationS ?? Double($1.endTs - $1.startTs)) } / 60)
        // An average, not a sum: Strain does not add up linearly, so a monthly total is not a real quantity.
        let strains = thisMonth.compactMap(\.strain)
        record.monthStrain = strains.isEmpty ? nil : strains.reduce(0, +) / Double(strains.count)
        record.loaded = true
        return record
    }
}

@MainActor
@Observable
final class NoopHistoryStore {
    private(set) var record = NoopHistoryRecord()

    func load(from repo: Repository) async {
        guard repo.loaded else { return }
        let workouts = await repo.workoutRows(days: NoopHistoryRecord.span + 1)
        let journal = await repo.journalEntries(days: NoopHistoryRecord.span + 1)
        let next = NoopHistoryRecord.build(sleeps: repo.sleeps, workouts: workouts, journal: journal,
                                           needMin: SleepModel.debtNeedMin(days: repo.days))
        if next != record { record = next }
    }
}
#endif

#if os(iOS)
import StrandAnalytics

/// Where the wearer's heart-rate zones come from, so every surface that prints a bpm edge can say
/// whether it is estimated or set. The app has no observed maximum, so
/// nothing here is ever called "measured".
enum NoopZoneSource: Equatable {
    /// Bands the wearer edited; the maximum can still be age-estimated unless separately set.
    case custom(maximumIsManual: Bool)
    /// A maximum the wearer entered.
    case manualMax
    /// The age formula, over an age the wearer confirmed.
    case estimated
    /// The age formula over the profile's example age: not the wearer's zones, so no bpm is shown.
    case unconfirmed

    @MainActor static func current(_ profile: ProfileStore) -> NoopZoneSource {
        if profile.hrMaxOverride > 0 {
            return profile.hasCustomHRZones ? .custom(maximumIsManual: true) : .manualMax
        }
        // Custom bpm thresholds do not confirm the example age used for the automatic maximum.
        // Until that age is confirmed, the derived max and its dependent zone edges stay hidden.
        guard UserDefaults.standard.bool(forKey: "noop.energy.profileConfirmed") else { return .unconfirmed }
        return profile.hasCustomHRZones ? .custom(maximumIsManual: false) : .estimated
    }

    var trusted: Bool { self != .unconfirmed }

    /// The short tag printed beside a maximum or a zone list.
    var tag: String? {
        switch self {
        case .custom(let maximumIsManual): maximumIsManual ? "set by you" : "custom zones; estimated max"
        case .manualMax: "set by you"
        case .estimated: String(localized: "estimated")
        case .unconfirmed: nil
        }
    }

    /// "Zone 3" — the app's own zone vocabulary (the design uses it on Automations). The design's
    /// Resting/Easy/Steady/Hard/All out bands do not line up with the app's zones.
    static func name(_ number: Int) -> String { String(localized: "Zone \(number)") }
}
#endif
