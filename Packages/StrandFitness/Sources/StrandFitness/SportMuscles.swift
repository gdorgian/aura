import Foundation

/// The muscles a sport mostly works, for sports with no kind of their own in `FitnessCardioKind`. Each share is
/// the part of a session's load that lands on that muscle, on the same scale as `MuscularLoad.cardioMuscleShare`.
/// These are estimates from how each sport moves the body, never measured, and every screen says so. A sport
/// where muscle work is not the point (darts, gaming) or too varied to name has no entry, so it shows nothing
/// rather than a guess. Lifting sessions are scored from their sets and never come here.
public enum SportMuscles {
    private static let racket = ["forearms": 0.08, "front_delts": 0.07, "obliques": 0.07, "quadriceps": 0.08, "calves": 0.08]
    private static let field = ["quadriceps": 0.12, "hamstrings": 0.1, "glutes": 0.09, "calves": 0.09]
    private static let court = ["quadriceps": 0.11, "calves": 0.11, "glutes": 0.08, "hamstrings": 0.05, "front_delts": 0.04]
    private static let throwing = ["front_delts": 0.08, "obliques": 0.08, "quadriceps": 0.07, "glutes": 0.06, "forearms": 0.05]
    private static let striking = ["front_delts": 0.09, "triceps": 0.07, "obliques": 0.08, "calves": 0.06, "quadriceps": 0.05]
    private static let grappling = ["forearms": 0.08, "lats": 0.08, "upper_back": 0.06, "abdominals": 0.07, "glutes": 0.06]
    private static let climbing = ["forearms": 0.12, "lats": 0.12, "biceps": 0.08, "upper_back": 0.08]
    private static let snow = ["quadriceps": 0.16, "glutes": 0.09, "adductors": 0.05, "calves": 0.05]
    private static let paddling = ["lats": 0.1, "upper_back": 0.07, "obliques": 0.07, "biceps": 0.05, "front_delts": 0.05]
    private static let mindBody = ["abdominals": 0.06, "hamstrings": 0.05, "glutes": 0.05, "lower_back": 0.04, "front_delts": 0.03]
    private static let wholeBody = ["quadriceps": 0.09, "glutes": 0.08, "abdominals": 0.07, "front_delts": 0.06, "lats": 0.05]
    private static let dance = ["calves": 0.1, "quadriceps": 0.09, "glutes": 0.08, "abdominals": 0.05]

    private static let table: [String: [String: Double]] = {
        var map: [String: [String: Double]] = [:]
        func add(_ share: [String: Double], _ sports: String...) { sports.forEach { map[$0.lowercased()] = share } }
        add(racket, "Tennis", "Padel", "Pickleball", "Squash", "Badminton", "Racquetball", "Table tennis")
        add(field, "Soccer", "American football", "Australian football", "Gaelic football", "Rugby", "Field hockey",
            "Lacrosse", "Hurling/Camogie", "Frisbee", "Ice Hockey")
        add(court, "Basketball", "Volleyball", "Sand volleyball", "Handball", "Netball", "Spikeball")
        add(throwing, "Baseball", "Softball", "Cricket", "Golf", "Disc golf", "Bowling")
        add(striking, "Boxing", "Kickboxing", "Martial arts", "Fencing")
        add(grappling, "Jiu jitsu", "Judo", "Wrestling")
        add(climbing, "Climbing", "Bouldering", "Outdoor climbing")
        add(snow, "Skiing", "Snowboarding", "Ice skating", "Inline skating", "Skateboarding")
        add(paddling, "Kayaking", "Stand-up paddleboard", "Surfing", "Sailing", "Kiteboarding")
        add(mindBody, "Yoga", "Pilates", "Stretching")
        add(wholeBody, "HIIT", "CrossFit", "Boot camp", "Calisthenics", "Gymnastics", "Water polo")
        add(dance, "Dancing", "Ballet", "Breakdancing", "Cheerleading", "Jump rope")
        return map
    }()

    /// Share per catalogue muscle id, or nil when the sport has no honest answer.
    public static func share(forSport sport: String) -> [String: Double]? {
        table[sport.trimmingCharacters(in: .whitespaces).lowercased()]
    }
}

extension MuscularLoad {
    /// A session's load per muscle: its sport's own split when it has one, else its kind's. A sport with
    /// neither adds nothing, because a share of legs for a game of darts would be made up.
    public static func cardioMuscleLoad(trimp: Double, sport: String, kind: FitnessCardioKind) -> [String: Double] {
        (SportMuscles.share(forSport: sport) ?? cardioMuscleShare(kind)).mapValues { $0 * trimp }
    }
}
