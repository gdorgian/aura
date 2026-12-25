#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - Fasts by calendar (24 Dec 2026)
//
// Ramadan and the church fasts, for people who keep them: which day it is today, and what comes next. Dates only.
// Off until chosen, and nothing here starts a fast or asks for one.

extension NutritionGoals {
    var calendarFasts: FastCalendar? { fastCalendar.flatMap(FastCalendar.init(rawValue:)) }
}

enum NoopFastCalendarText {
    static func name(_ c: FastCalendar) -> String {
        switch c {
        case .ramadan: String(localized: "Ramadan")
        case .orthodox: String(localized: "Orthodox")
        case .orthodoxOld: String(localized: "Orthodox, old calendar")
        case .catholic: String(localized: "Catholic")
        }
    }

    static func name(_ f: FastCalendar.Fast) -> String {
        switch f {
        case .ramadan: String(localized: "Ramadan")
        case .greatLent: String(localized: "Great Lent and Holy Week")
        case .apostles: String(localized: "Apostles' Fast")
        case .dormition: String(localized: "Dormition Fast")
        case .nativity: String(localized: "Nativity Fast")
        case .theophanyEve: String(localized: "Eve of Theophany")
        case .beheading: String(localized: "Beheading of John the Baptist")
        case .cross: String(localized: "Elevation of the Cross")
        case .wednesday: String(localized: "Wednesday fast")
        case .friday: String(localized: "Friday fast")
        case .ashWednesday: String(localized: "Ash Wednesday")
        case .lentFriday: String(localized: "Friday in Lent")
        case .goodFriday: String(localized: "Good Friday")
        }
    }

    private static func date(_ key: String) -> String {
        Repository.dayKeyDate(key)?.formatted(.dateTime.day().month(.abbreviated)) ?? key
    }

    /// Today's fast, or nil on a day without one.
    static func today(_ goals: NutritionGoals, now: Date) -> String? {
        guard let p = goals.calendarFasts?.fast(on: Repository.localDayKey(now), shift: goals.ramadanShift ?? 0) else { return nil }
        guard p.days > 1 else { return name(p.fast) }
        return String(localized: "\(name(p.fast)) · day \(p.day) of \(p.days)")
    }

    static func next(_ goals: NutritionGoals, now: Date) -> String? {
        guard let p = goals.calendarFasts?.next(after: Repository.localDayKey(now), shift: goals.ramadanShift ?? 0) else { return nil }
        return p.days > 1 ? String(localized: "Next: \(name(p.fast)), \(date(p.first)) to \(date(p.last))")
            : String(localized: "Next: \(name(p.fast)), \(date(p.first))")
    }

    /// The row on the Fasting sheet.
    static func line(_ goals: NutritionGoals, now: Date) -> String {
        guard goals.calendarFasts != nil else { return String(localized: "Ramadan and the church fasts, if you keep them") }
        return today(goals, now: now) ?? next(goals, now: now) ?? ""
    }
}

struct NoopFastCalendarSheet: View {
    let done: () -> Void
    @State private var goals = NutritionGoals.load()
    @State private var today: String?
    @State private var next: String?
    @State private var safety = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                NoopFlowLayout(spacing: NoopSpace.xs) {
                    NoopChip(title: "Off", isOn: goals.calendarFasts == nil) { choose(nil) }
                    ForEach(FastCalendar.allCases, id: \.self) { c in
                        NoopChip(title: NoopFastCalendarText.name(c), isOn: goals.calendarFasts == c) { choose(c) }
                    }
                }
                if goals.calendarFasts != nil {
                    VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                        NoopSectionLabel("Today", color: NoopIntakeTone.fasting)
                        Text(today ?? String(localized: "No fast today"))
                            .font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                        if let next {
                            Text(next).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
                if goals.calendarFasts == .ramadan {
                    NoopSectionLabel("First day")
                    NoopFlowLayout(spacing: NoopSpace.xs) {
                        NoopChip(title: "A day earlier", isOn: goals.ramadanShift == -1) { move(-1) }
                        NoopChip(title: "By the calendar", isOn: (goals.ramadanShift ?? 0) == 0) { move(nil) }
                        NoopChip(title: "A day later", isOn: goals.ramadanShift == 1) { move(1) }
                    }
                    note("Ramadan can start a day earlier or later from country to country. These dates follow the Umm al-Qura calendar; move them to match yours.")
                }
                note("These are dates only. How and whether you fast is up to you, and customs differ between churches, countries and families.")
                Button { safety = true } label: {
                    Text("Who should not fast".noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopIntakeTone.fasting)
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.l)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Fasts by calendar", closeLabel: "Done") { done() }
        }
        .background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: goals)
        .task(id: goals) {
            let now = Date()
            today = NoopFastCalendarText.today(goals, now: now)
            next = NoopFastCalendarText.next(goals, now: now)
        }
        .sheet(isPresented: $safety) {
            NoopFastingSafetySheet { safety = false }.noopFloatingSheet(height: 520)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func choose(_ c: FastCalendar?) {
        goals.fastCalendar = c?.rawValue
        save()
        if c != nil, !UserDefaults.standard.bool(forKey: FastLog.safetySeenKey) { safety = true }
    }

    private func move(_ days: Int?) {
        goals.ramadanShift = days
        save()
    }

    /// Only these two are written, so a plan changed elsewhere meanwhile stays.
    private func save() {
        var kept = NutritionGoals.load()
        kept.fastCalendar = goals.fastCalendar
        kept.ramadanShift = goals.ramadanShift
        kept.save()
        NotificationCenter.default.post(name: .noopFastChanged, object: nil)
    }
}
#endif
