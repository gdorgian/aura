#if os(iOS)
import Foundation
import StrandAnalytics

/// What stands on a chip's back.
nonisolated struct NoopChipBack: Hashable, Sendable {
    /// When it was earned first, and the newest time after a start again.
    var earned: Int
    var again: Int?
    /// The wearer's own words, only when they allow it. They stand on the back of the chip in the hand and nowhere else.
    var reason: String?
    /// Another language than the app's, for the pictures alone.
    var language: String?

    init(earned: Int, again: Int? = nil, reason: String? = nil, language: String? = nil) {
        self.earned = earned; self.again = again; self.reason = reason; self.language = language
    }

    init(_ chip: SoberChips.Earned, reason: String?) {
        earned = chip.times[0].at
        again = chip.times.count > 1 ? chip.times.last?.at : nil
        self.reason = reason
    }
}

nonisolated enum NoopChipText {
    /// The number on the front. The first day is struck in hours, so its chip is never taken for the first year's.
    static func figure(_ chip: SoberChip) -> String { chip.days == 1 ? "24" : String(chip.number) }

    /// The unit under the number, in the form its language gives that number: "DAYS", "ДНЕЙ".
    static func unit(_ chip: SoberChip, language: String? = nil) -> String {
        let n = chip.number, bundle = bundle(language), locale = locale(language)
        let text = chip.days == 1 ? String(localized: "24 hours", bundle: bundle, locale: locale)
            : chip.years > 0 ? String(localized: "\(n) YEARS", bundle: bundle, locale: locale)
            : String(localized: "\(n) DAYS", bundle: bundle, locale: locale)
        return text.filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces)
    }

    /// "30 days", "1 year": the chip's own count.
    static func name(_ chip: SoberChip) -> String {
        if chip.years == 1 { return String(localized: "1 year") }
        if chip.years > 1 { return String(localized: "\(chip.years) years") }
        return chip.days == 1 ? String(localized: "1 day") : String(localized: "\(chip.days) days")
    }

    /// "Sapphire enamel, gold rim": said by VoiceOver and written under the chip in the hand.
    static func made(_ chip: SoberChip) -> String {
        switch AuraMedalArt.item("sober-\(chip.days)")?.finish {
        case "Moonstone": String(localized: "Moonstone enamel, lilac rim")
        case "Sea glass": String(localized: "Sea-green enamel, pale green rim")
        case "Blue hour": String(localized: "Evening-blue enamel, lilac rim")
        case "Plum": String(localized: "Plum enamel, rose rim")
        case "Sapphire": String(localized: "Sapphire enamel, gold rim")
        case "Burnt sienna": String(localized: "Sienna enamel, bronze rim")
        case "Jade": String(localized: "Jade enamel, silver rim")
        case "Wisteria": String(localized: "Wisteria enamel, pink rim")
        case "Deep forest": String(localized: "Forest-green enamel, gold rim")
        case "Nocturne": String(localized: "Midnight enamel, ice-blue rim")
        case "Peacock": String(localized: "Peacock enamel, gold rim")
        case "Claret": String(localized: "Claret enamel, gold rim")
        case "Aurora": String(localized: "Aurora enamel, pale green rim")
        case "Citrine": String(localized: "Citrine enamel, gold rim")
        case "Iris": String(localized: "Iris enamel, ice-blue rim")
        case "Icefall": String(localized: "Glacier enamel, silver rim")
        case "Black cherry": String(localized: "Black cherry enamel, rose rim")
        default: String(localized: "Obsidian enamel, gold rim")
        }
    }

    /// "30 lines, 7 to go": the lines the next chip carries, and the days still to come. The first chip has one line.
    static func ahead(_ chip: SoberChip, since: Int, now: Int) -> String {
        if chip.lines == 1 { return String(localized: "Your first line") }
        let left = (SoberMath.date(of: chip.days, since: since) - now + SoberMath.day - 1) / SoberMath.day
        return String(localized: "\(chip.lines) lines") + ", " + String(localized: "\(min(chip.lines, max(1, left))) to go")
    }

    static func date(_ t: Int, language: String? = nil) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(.dateTime.day().month(.wide).year().locale(locale(language)))
    }

    static func bundle(_ language: String?) -> Bundle {
        language.flatMap { Bundle.main.path(forResource: $0, ofType: "lproj") }.flatMap { Bundle(path: $0) } ?? .main
    }

    static func locale(_ language: String?) -> Locale { language.map { Locale(identifier: $0) } ?? .current }
}
#endif
