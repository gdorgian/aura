#if os(iOS)
import EventKit
import Foundation

/// Svea's view of the calendar: event times and titles for a few days, and one block added
/// after the user's tap. Only with the Calendar grant on, which asks iOS for full access first.
enum SveaCalendar {
    private static let store = EKEventStore()

    static var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Asks iOS once; true when Aura may read and add events.
    static func requestAccess() async -> Bool {
        if hasAccess { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    static func parse(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "EEE yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    /// Events from the start of today for `days` days, one line each: start, end, title. All-day events say so.
    static func events(days: Int, now: Date = Date()) async -> String {
        guard hasAccess else { return "Aura has no calendar access. The user can turn on Calendar in Svea's data settings." }
        let start = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: max(1, min(days, 7)), to: start) ?? now
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        guard !found.isEmpty else { return "No events from \(stamp(start)) to \(stamp(end)). The time is free." }
        let lines = found.prefix(60).map { e -> String in
            let title = (e.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if e.isAllDay { return "\(stamp(e.startDate).prefix(14)) all day: \(title.isEmpty ? "Busy" : title)" }
            return "\(stamp(e.startDate)) – \(stamp(e.endDate).suffix(5)): \(title.isEmpty ? "Busy" : title)"
        }
        return "Now is \(stamp(now)). Events:\n" + lines.joined(separator: "\n")
    }

    /// Adds one block to the default calendar. Runs only after the user tapped the confirm card.
    static func add(title: String, start: String, minutes: Int) async -> String {
        guard hasAccess else { return "Aura has no calendar access. Nothing was added." }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let begin = parse(start) else { return "The title or start time was missing. Nothing was added." }
        guard let calendar = store.defaultCalendarForNewEvents else { return "There is no calendar to add to. Nothing was added." }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = String(name.prefix(80))
        event.startDate = begin
        event.endDate = begin.addingTimeInterval(Double(max(5, min(minutes, 240))) * 60)
        event.notes = String(localized: "Added by Svea in Aura.")
        do {
            try store.save(event, span: .thisEvent)
            return "Added \(event.title ?? name) on \(stamp(begin)) for \(max(5, min(minutes, 240))) minutes to \(calendar.title)."
        } catch {
            return "The calendar did not take it: \(error.localizedDescription)"
        }
    }
}
#endif
