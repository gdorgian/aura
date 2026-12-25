import Foundation

/// What a sport keeps beyond time, heart rate and strain, and how it reads back. A wrist strap cannot see a
/// sent problem or a set score, so these are the wearer's own entries; what the phone measures (route, climb,
/// descent, speed) stays with the session's route and is never typed. A sport with nothing worth typing, yoga
/// for one, has no profile at all rather than an empty form. Pure, so every rule is testable.
public struct SportDetailProfile: Equatable, Sendable {
    public enum Field: String, CaseIterable, Sendable {
        case routesDone, routesTried, falls, problemsSent, problemsTried, topGrade
        case runs, lengths, poolLength, stroke
        case setsWon, setsLost, scoreFor, scoreAgainst
        case rounds, reps, holes, golfScore, games, topScore
    }

    public enum Input: Equatable, Sendable {
        case count
        /// Grades of the first scale that has a stored value, or of the first scale.
        case grade([GradeScale])
        case choice([String])
    }

    public struct Entry: Equatable, Sendable {
        public let field: Field
        public let title: String
        public let input: Input
    }

    public struct GradeScale: Equatable, Sendable {
        public let name: String
        public let grades: [String]
    }

    public struct Figure: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    public let entries: [Entry]
    /// One line for an empty card: what filling it in gives.
    public let prompt: String

    public static let boulderScales = [
        GradeScale(name: "V", grades: ["VB"] + (0...17).map { "V\($0)" }),
        GradeScale(name: "Font", grades: ["4", "4+", "5", "5+"] + fontLadder(6...8)),
    ]
    public static let routeScales = [
        GradeScale(name: "French", grades: ["4a", "4b", "4c"] + (5...9).flatMap { n in
            ["a", "a+", "b", "b+", "c", "c+"].map { "\(n)\($0)" } }),
        GradeScale(name: "YDS", grades: (6...9).map { "5.\($0)" } + (10...15).flatMap { n in
            ["a", "b", "c", "d"].map { "5.\(n)\($0)" } }),
    ]

    private static func fontLadder(_ numbers: ClosedRange<Int>) -> [String] {
        numbers.flatMap { n in ["A", "A+", "B", "B+", "C", "C+"].map { "\(n)\($0)" } }
    }

    private static func count(_ field: Field, _ title: String) -> Entry {
        Entry(field: field, title: title, input: .count)
    }

    private static let roped = SportDetailProfile(entries: [
        count(.routesDone, "Routes completed"), count(.routesTried, "Routes attempted"), count(.falls, "Falls"),
        Entry(field: .topGrade, title: "Hardest grade", input: .grade(routeScales)),
    ], prompt: "Add your routes and hardest grade")
    private static let bouldering = SportDetailProfile(entries: [
        count(.problemsSent, "Problems sent"), count(.problemsTried, "Problems attempted"),
        Entry(field: .topGrade, title: "Hardest send", input: .grade(boulderScales)),
    ], prompt: "Add your sends and hardest grade")
    private static let snow = SportDetailProfile(entries: [count(.runs, "Runs")], prompt: "Add your runs")
    private static let strokes = ["Freestyle", "Breaststroke", "Backstroke", "Butterfly", "Mixed"]
    private static let pool = SportDetailProfile(entries: [
        count(.lengths, "Lengths"),
        Entry(field: .poolLength, title: "Pool", input: .choice(["25 m", "50 m"])),
        Entry(field: .stroke, title: "Stroke", input: .choice(strokes)),
    ], prompt: "Add your lengths for distance and pace")
    private static let openWater = SportDetailProfile(entries: [
        Entry(field: .stroke, title: "Stroke", input: .choice(strokes)),
    ], prompt: "Add your stroke")
    private static let racket = SportDetailProfile(entries: [count(.setsWon, "Sets won"), count(.setsLost, "Sets lost")],
                                                   prompt: "Add the score")
    private static let team = SportDetailProfile(entries: [count(.scoreFor, "Your score"), count(.scoreAgainst, "Their score")],
                                                 prompt: "Add the score")
    private static let rounds = SportDetailProfile(entries: [count(.rounds, "Rounds")], prompt: "Add your rounds")
    private static let conditioning = SportDetailProfile(entries: [count(.rounds, "Rounds"), count(.reps, "Reps")],
                                                         prompt: "Add your rounds and reps")
    private static let golf = SportDetailProfile(entries: [count(.holes, "Holes"), count(.golfScore, "Score")],
                                                 prompt: "Add your holes and score")
    private static let bowling = SportDetailProfile(entries: [count(.games, "Games"), count(.topScore, "Best score")],
                                                    prompt: "Add your games and best score")

    private static let bySport: [String: SportDetailProfile] = {
        var map: [String: SportDetailProfile] = [:]
        func add(_ profile: SportDetailProfile, _ sports: String...) { sports.forEach { map[$0.lowercased()] = profile } }
        add(roped, "Climbing", "Outdoor climbing")
        add(bouldering, "Bouldering")
        add(snow, "Skiing", "Snowboarding")
        add(pool, "Pool swim", "Swimming")
        add(openWater, "Open-water swim")
        add(racket, "Tennis", "Padel", "Pickleball", "Squash", "Badminton", "Racquetball", "Table tennis",
            "Volleyball", "Sand volleyball")
        add(team, "Soccer", "Basketball", "Baseball", "Softball", "American football", "Australian football",
            "Gaelic football", "Rugby", "Cricket", "Handball", "Ice Hockey", "Field hockey", "Lacrosse", "Netball",
            "Hurling/Camogie", "Water polo", "Frisbee", "Spikeball")
        add(rounds, "Boxing", "Kickboxing", "Martial arts", "Jiu jitsu", "Judo", "Fencing", "Wrestling")
        add(conditioning, "HIIT", "CrossFit", "Boot camp", "Calisthenics")
        add(golf, "Golf", "Disc golf")
        add(bowling, "Bowling")
        return map
    }()

    /// The profile for a stored sport name, or nil when the sport keeps nothing of its own.
    public static func forSport(_ sport: String) -> SportDetailProfile? {
        bySport[sport.trimmingCharacters(in: .whitespaces).lowercased()]
    }

    /// The figures a filled-in session shows, in reading order. Empty when nothing was entered.
    public func figures(_ values: [String: String], durationS: Double?) -> [Figure] {
        func number(_ field: Field) -> Int? { values[field.rawValue].flatMap(Int.init) }
        var out: [Figure] = []
        var used = Set<Field>()

        func ratio(_ done: Field, _ tried: Field, _ label: String) {
            guard let d = number(done), let t = number(tried), t >= d, t > 0 else { return }
            out.append(Figure(label: label, value: "\(d) of \(t)"))
            used.formUnion([done, tried])
        }
        ratio(.routesDone, .routesTried, "Routes")
        ratio(.problemsSent, .problemsTried, "Sends")

        if let won = number(.setsWon), let lost = number(.setsLost) {
            out.append(Figure(label: won > lost ? "Won" : won < lost ? "Lost" : "Drew", value: "\(won)–\(lost) sets"))
            used.formUnion([.setsWon, .setsLost])
        }
        if let mine = number(.scoreFor), let theirs = number(.scoreAgainst) {
            out.append(Figure(label: mine > theirs ? "Won" : mine < theirs ? "Lost" : "Drew", value: "\(mine)–\(theirs)"))
            used.formUnion([.scoreFor, .scoreAgainst])
        }
        if let lengths = number(.lengths), lengths > 0,
           let pool = values[Field.poolLength.rawValue].flatMap({ Int($0.prefix { $0.isNumber }) }) {
            let meters = lengths * pool
            out.append(Figure(label: "Distance", value: "\(meters) m"))
            if let durationS, durationS > 0 {
                let per100 = Int((durationS / Double(meters) * 100).rounded())
                out.append(Figure(label: "Pace", value: String(format: "%d:%02d /100 m", per100 / 60, per100 % 60)))
            }
        }
        for entry in entries where !used.contains(entry.field) {
            guard let value = values[entry.field.rawValue], !value.isEmpty else { continue }
            out.append(Figure(label: entry.title, value: value))
        }
        return out
    }
}
