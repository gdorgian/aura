import Foundation

/// Short hours-and-minutes text: "6h 49m", "45m". The unit letters come from the string catalog, so
/// each language writes its own (Georgian "6სთ 49წთ") instead of the English letters built in code.
/// Its spaces never break: a translation that spaces its units ("1 ч 11 мин", "8 h 00 min") wrapped in the
/// middle of the duration, leaving a unit or "11 мин" alone on the next line (17 Dec 2026).
enum NoopDurationText {
    /// `showZeroHours` keeps "0h 45m" under an hour, for columns that always show both parts.
    static func short(minutes: Int, padMinutes: Bool = false, showZeroHours: Bool = false) -> String {
        let h = minutes / 60, m = minutes % 60
        guard h > 0 || showZeroHours else { return unbroken(String(localized: "\(m)m", comment: "Duration under an hour, e.g. 45m")) }
        let mm = padMinutes ? String(format: "%02d", m) : String(m)
        return unbroken(String(localized: "\(h)h \(mm)m", comment: "Duration of an hour or more, e.g. 6h 49m"))
    }

    private static func unbroken(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }
}

extension String {
    /// Capitals for small labels, in the app's language. Georgian has no capitals in running text;
    /// iOS would switch it to Mtavruli, a display script, so Georgian labels stay as written (browsers
    /// skip uppercasing Georgian for the same reason). Other languages use their own casing rules.
    var noopCaps: String {
        guard String.noopHasCaps else { return self }
        return uppercased(with: String.noopCapsLocale)
    }

    /// Built once: iOS fixes a process's bundle language at launch (see `AppLanguage`), so it cannot change
    /// while these are in use.
    private static let noopCapsLocale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")

    /// False where small labels stay as written, so their wide capital-letter tracking is dropped too.
    static let noopHasCaps: Bool = !(Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("ka")

    /// The first letter capitalised, to start a sentence. A Georgian letter stays as written: its capital
    /// is a Mtavruli display letter, which looks wrong at the start of running text.
    var noopCapitalizedFirst: String {
        guard let first = unicodeScalars.first, !(0x10A0...0x10FF).contains(first.value) else { return self }
        return prefix(1).uppercased() + dropFirst()
    }
}

/// The short weekday mark for week strips and day pickers. One letter in most languages; Georgian takes
/// two, because its one-letter forms repeat (ო is both Monday and Wednesday, 17 Dec 2026).
enum NoopWeekdayText {
    /// By `Calendar` weekday number: 1 is Sunday.
    private static let georgian = ["კვ", "ორ", "სა", "ოთ", "ხუ", "პა", "შა"]
    private static let isGeorgian = (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("ka")

    /// `weekday` is the `Calendar` weekday number, 1 (Sunday) to 7.
    static func initial(_ weekday: Int, calendar: Calendar = .current, standalone: Bool = false) -> String {
        if isGeorgian { return georgian[weekday - 1] }
        return (standalone ? calendar.veryShortStandaloneWeekdaySymbols : calendar.veryShortWeekdaySymbols)[weekday - 1]
    }

    static func initial(of date: Date, calendar: Calendar = .current, standalone: Bool = false) -> String {
        initial(calendar.component(.weekday, from: date), calendar: calendar, standalone: standalone)
    }
}

/// Date formatters built once per format, locale and time zone. Building one costs far more than using it,
/// and rows and chart axes ask for theirs on every draw. A formatter keeps the locale and time zone it was
/// built with, so a change of either starts over.
@MainActor
enum NoopDateFormatters {
    private static var built: (key: String, byFormat: [String: DateFormatter]) = ("", [:])

    /// For a template the locale arranges ("d MMM" reads "5 Dec" or "Dec 5").
    static func template(_ template: String) -> DateFormatter {
        cached("t" + template) { $0.setLocalizedDateFormatFromTemplate(template) }
    }

    /// For a pattern used as written ("EEEEE").
    static func pattern(_ pattern: String) -> DateFormatter {
        cached("p" + pattern) { $0.dateFormat = pattern }
    }

    private static func cached(_ id: String, _ set: (DateFormatter) -> Void) -> DateFormatter {
        let key = "\(Locale.current.identifier)|\(TimeZone.current.identifier)"
        if built.key != key { built = (key, [:]) }
        if let formatter = built.byFormat[id] { return formatter }
        let formatter = DateFormatter()
        set(formatter)
        built.byFormat[id] = formatter
        return formatter
    }
}

extension Int {
    /// English spells a small count out ("two"); other languages show the digit, which needs no agreement.
    func noopSpelled(_ words: [String]) -> String {
        (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("en") && self >= 0 && self < words.count
            ? words[self] : "\(self)"
    }
}

extension String {
    /// This English text in the app's language, looked up in the string catalog at run time; unchanged
    /// when the catalog has no entry. For components that take a plain `String` from many callers, where
    /// the compiler cannot extract the literals (`Tools` scans those call sites into the catalog).
    var noopLocalized: String {
        Bundle.main.localizedString(forKey: self, value: self, table: nil)
    }
}

/// The language Aura's picker chose, shared with the widget process through the app group. iOS picks a
/// process's language at launch, so the widget copies the choice into its own preferences and uses it
/// from its next launch.
enum NoopSharedLanguage {
    static let key = "noop.appLanguage"

    /// App side: the chosen language code, or nil to follow the iPhone.
    static func publish(_ code: String?) {
        guard let group = UserDefaults(suiteName: WidgetSnapshot.suiteName) else { return }
        if let code { group.set(code, forKey: key) } else { group.removeObject(forKey: key) }
    }

    /// Widget side: adopt the app's choice for this process's next launch.
    static func adopt() {
        let code = UserDefaults(suiteName: WidgetSnapshot.suiteName)?.string(forKey: key)
        if let code { UserDefaults.standard.set([code], forKey: "AppleLanguages") }
        else { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
    }
}
