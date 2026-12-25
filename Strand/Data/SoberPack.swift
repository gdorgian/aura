import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Sober's habit packs (23 Dec 2026)
//
// A pack is the text, hours, urge help and safety for one habit; every pack runs on the same screens. Which one a
// counter has follows from its key, or from the wearer's pick (`SoberPlan.pack`). No key is ever rewritten: new habits are
// stored as `own:Gambling`, so an older Aura still counts them. The words are in `NoopSoberPackText`.

enum SoberPack: String, CaseIterable, Identifiable {
    /// The order of the start page: how many people try to quit it, as far as anyone has measured.
    case smoking, alcohol, vaping, cannabis, gambling, porn, phone, sugar, caffeine, drugs, general
    var id: String { rawValue }

    var title: String {
        switch self {
        case .smoking: "Smoking"
        case .alcohol: "Alcohol"
        case .vaping: "Vaping or pouches"
        case .cannabis: "Cannabis"
        case .gambling: "Gambling"
        case .porn: "Porn"
        case .phone: "Phone and social media"
        case .sugar: "Sugar"
        case .caffeine: "Caffeine"
        case .drugs: "Other drugs or pills"
        case .general: "Something else"
        }
    }

    var symbol: String {
        switch self {
        case .smoking: "smoke.fill"
        case .alcohol: "wineglass.fill"
        case .vaping: "cloud.fill"
        case .cannabis: "leaf.fill"
        case .gambling: "dice.fill"
        case .porn: "eye.slash.fill"
        case .phone: "iphone"
        case .sugar: "cube.fill"
        case .caffeine: "cup.and.saucer.fill"
        case .drugs: "pills.fill"
        case .general: "nosign"
        }
    }

    /// What a new counter of this pack is stored as.
    var target: DetoxLog.Target? {
        switch self {
        case .smoking: .kind(.smoking)
        case .alcohol: .kind(.alcohol)
        case .vaping: .own("Vaping")
        case .cannabis: .item("cannabis")
        case .gambling: .own("Gambling")
        case .porn: .own("Porn")
        case .phone: .own("Phone")
        case .sugar: .kind(.sugar)
        case .caffeine: .kind(.caffeine)
        case .drugs: .kind(.drugs)
        case .general: nil
        }
    }

    /// The names Aura itself stores after `own:`, in small letters.
    private static let own: [String: (pack: SoberPack, title: String)] = [
        "vaping": (.vaping, "Vaping or pouches"), "gambling": (.gambling, "Gambling"), "porn": (.porn, "Porn"),
        "phone": (.phone, "Phone and social media"), "opioids": (.drugs, "Opioids"),
        "pills": (.drugs, "Calming or sleeping pills"), "stimulants": (.drugs, "Stimulants"),
    ]

    /// The name shown for a key Aura made, so it follows the app's language; nil for the wearer's own words.
    static func ownTitle(_ name: String) -> String? { own[name.lowercased()]?.title }

    static func of(_ target: DetoxLog.Target) -> SoberPack {
        switch target {
        case .kind(.alcohol), .item("alcohol"): .alcohol
        case .kind(.smoking), .item("tobacco"): .smoking
        case .kind(.sugar), .item("addedSugar"): .sugar
        case .kind(.caffeine): .caffeine
        case .kind(.drugs): .drugs
        case .item("cannabis"): .cannabis
        case .item("vape"): .vaping
        case .item: .general
        case .own(let name): own[name.lowercased()]?.pack ?? .general
        }
    }

    /// The pack the wearer gave a counter, else the one its key has.
    static func of(_ target: DetoxLog.Target, plan: SoberPlan?) -> SoberPack {
        plan?.pack.flatMap(SoberPack.init) ?? of(target)
    }

    /// The habit a typed name means, in English or in the app's language.
    static func target(named name: String) -> DetoxLog.Target? {
        let typed = name.lowercased()
        func means(_ title: String) -> Bool { title.lowercased() == typed || title.noopLocalized.lowercased() == typed }
        if let pack = allCases.first(where: { $0 != .general && means($0.title) }) { return pack.target }
        // What the counters were called before the packs.
        if means("Smoking or vaping") { return .kind(.smoking) }
        if means("Drugs") { return .kind(.drugs) }
        if let drug = SoberDrug.allCases.first(where: { means($0.title) && $0 != .other && $0 != .unsaid }) { return drug.target }
        guard let known = own[typed] else { return nil }
        return known.pack == .drugs ? DetoxLog.Target.own(typed.capitalized) : known.pack.target
    }

    /// Whether `target` is already counted by one of `taken`. One counter for a habit; drugs of a named kind and the
    /// wearer's own words are each their own. `given` is the pack the wearer gave it, when it is not the one of its key.
    static func isTaken(_ target: DetoxLog.Target, pack given: SoberPack? = nil, by taken: [(target: DetoxLog.Target, pack: SoberPack)]) -> Bool {
        let pack = given ?? of(target)
        return taken.contains { t in
            t.target == target || (pack != .general && pack != .drugs && t.pack == pack)
        }
    }

    /// The hour many people find hard, when a study says so: drinks gather on evenings (Lau-Barraco 2016 gives the days,
    /// not the hour, so Aura calls 18:00 a guess).
    var guessedHour: Int? { self == .alcohol ? 18 : nil }

    /// A cut-down goal is for habits where some is a choice. Not for drugs: how to take less of one is a doctor's to say.
    var canCutDown: Bool { self != .drugs }

    /// Find A Helpline's topics for this habit, most fitting first; none means the country's whole page.
    /// Gambling is linked with suicide (WHO), so its page also offers the crisis topic.
    var helpTopics: [String] {
        switch self {
        case .smoking, .alcohol, .vaping, .cannabis, .drugs: ["substance-use"]
        case .gambling: ["gambling", "suicidal-thoughts"]
        case .porn, .phone, .sugar, .caffeine, .general: []
        }
    }
}

/// Which drug a "Drugs" counter is about: it decides the safety notes.
enum SoberDrug: String, CaseIterable, Identifiable {
    case opioids, pills, stimulants, other, unsaid
    var id: String { rawValue }

    var title: String {
        switch self {
        case .opioids: "Opioids"
        case .pills: "Calming or sleeping pills"
        case .stimulants: "Stimulants"
        case .other: "Another drug"
        case .unsaid: "I'd rather not say"
        }
    }

    var target: DetoxLog.Target {
        switch self {
        case .opioids: .own("Opioids")
        case .pills: .own("Pills")
        case .stimulants: .own("Stimulants")
        case .other, .unsaid: .kind(.drugs)
        }
    }

    /// The kind a counter is about: in its key, or in the wearer's answer.
    static func of(_ target: DetoxLog.Target, plan: SoberPlan?) -> SoberDrug? {
        allCases.first { $0 != .other && $0 != .unsaid && $0.target.key.lowercased() == target.key.lowercased() }
            ?? plan?.drug.flatMap(SoberDrug.init)
    }
}

// MARK: - The hard hours

/// The three hours Aura warns about and where they come from: learned from the wearer's urges, else the ones they chose,
/// else a pack's guess.
struct SoberHard: Equatable {
    enum Source: Equatable { case learned(SoberHours.Window), chosen, guess }
    var start: Int
    var source: Source

    static let length = SoberHours.length
    var end: Int { (start + Self.length) % 24 }

    /// `guesses`: whether the pack's guess may stand in. Not after the first year: then only hours the wearer has or chose.
    static func of(learned: SoberHours.Window?, plan: SoberPlan?, pack: SoberPack, guesses: Bool) -> SoberHard? {
        if let learned { return .init(start: learned.start, source: .learned(learned)) }
        if let hour = plan?.hour { return .init(start: hour, source: .chosen) }
        return guesses ? pack.guessedHour.map { .init(start: $0, source: .guess) } : nil
    }

    /// From an hour before the hours begin until they end. `minute` of the day.
    func isNear(_ minute: Int) -> Bool {
        let into = ((minute - start * 60 + 60) % 1440 + 1440) % 1440
        return into < (Self.length + 1) * 60
    }
}

// MARK: - The day

/// The morning's promise and the evening's answer: one row each a day, for all counters together. A promise is never
/// counted as a run of days.
struct SoberDay: Equatable {
    static let item = "soberDay"

    enum Felt: Int, CaseIterable, Identifiable {
        case easy = 1, okay, hard
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .easy: "An easy day"
            case .okay: "An okay day"
            case .hard: "A hard day"
            }
        }
    }

    /// True: "I'm in for today". False: "Not today". Nil: not answered.
    var promise: Bool?
    var felt: Felt?
    /// The wearer's own line in the evening.
    var line: String?

    static func id(_ day: String, morning: Bool) -> String { item + "-" + (morning ? "am-" : "pm-") + day }

    /// The answers in `rows`, by day.
    static func days(_ rows: [LogEntryRow]) -> [String: SoberDay] {
        var out: [String: SoberDay] = [:]
        for row in rows where row.item == item {
            if row.unit == "am" { out[row.day, default: .init()].promise = row.answer }
            if row.unit == "pm" {
                out[row.day, default: .init()].felt = row.amount.flatMap { Felt(rawValue: Int($0)) }
                out[row.day, default: .init()].line = row.note
            }
        }
        return out
    }
}

/// The one card on the home that follows the clock.
enum SoberNow: Equatable {
    case morning, hard, evening, next

    /// `asks`: whether the morning and evening questions are on.
    static func card(minute: Int, today: SoberDay?, hard: SoberHard?, asks: Bool) -> SoberNow {
        if asks, (4 * 60..<12 * 60).contains(minute), today?.promise == nil { return .morning }
        if hard?.isNear(minute) == true { return .hard }
        if asks, minute >= 20 * 60, today?.felt == nil { return .evening }
        return .next
    }
}
