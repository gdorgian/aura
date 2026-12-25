import Foundation

// MARK: - Tally — the reps done between everything
//
// Ten pull-ups on the way past the bar, twenty push-ups after two hours at the desk. Each set is an ordinary
// day-log entry (`logEntry`): item `tally.<key>`, amount the reps (or seconds for a hold), unit `reps` or `s`.
// So the Timeline, editing, Undo and backups carry them with nothing new to store. Ids are stored: never
// rename a key.

extension Notification.Name {
    /// A Tally set was logged, edited, copied or removed (posted by `LogBook`); Health writes its bouts.
    static let noopTallyChanged = Notification.Name("noop.tallyChanged")
}

enum Tally {
    struct Exercise: Hashable, Sendable, Identifiable {
        /// Stored in `tally.<key>`; never renamed.
        let key: String
        let name: String
        let symbol: String
        /// The name the Lift log and the exercise catalog use, so a tally and a workout set of the same
        /// move share one history (best reps, lifetime counts).
        let liftName: String
        /// Muscle ids of the training catalog (`TrainingMuscleCatalog`), from the catalog's own entry where
        /// it has one (push-up exdb:0662, pull-up exdb:0652, chin-up exdb:1326, chest dip exdb:0251,
        /// sit-up exdb:0735, walking lunge exdb:1460). Squats, burpees and the plank are mapped here.
        let primaryMuscle: String
        let secondaryMuscles: [String]
        /// A hold, counted in seconds rather than reps.
        let seconds: Bool
        /// Its colour, by what it trains: pushing warm, pulling aqua, legs volt, core violet.
        let hue: Int
        /// The words that name it as typed, any language Aura speaks. Matched as regular expressions on
        /// lowercased text, at word starts.
        let patterns: [String]

        var id: String { key }
        var itemID: String { Tally.prefix + key }
        var unit: String { seconds ? "s" : "reps" }
        /// What one tap of an unnumbered row logs.
        var defaultAmount: Int { seconds ? 30 : 10 }
    }

    static let prefix = "tally."

    // Dips and chin-ups come before push-ups and pull-ups: "отжимания на брусьях" is dips, not push-ups.
    static let exercises: [Exercise] = [
        Exercise(key: "dips", name: "Dips", symbol: "figure.strengthtraining.functional", liftName: "Chest Dip",
                 primaryMuscle: "chest", secondaryMuscles: ["triceps", "side_delts"], seconds: false, hue: 0xFF6F61,
                 patterns: [#"отжиман\w*\s+на\s+брусь\w*"#, #"dips?\b"#, #"брусь\w*"#]),
        Exercise(key: "chinups", name: "Chin-ups", symbol: "figure.play", liftName: "Chin-Up",
                 primaryMuscle: "lats", secondaryMuscles: ["biceps", "forearms"], seconds: false, hue: 0x5BC8FF,
                 patterns: [#"chin[\s-]?ups?\b"#]),
        Exercise(key: "pushups", name: "Push-ups", symbol: "figure.core.training", liftName: "Push-Up",
                 primaryMuscle: "chest", secondaryMuscles: ["triceps", "side_delts", "abdominals"], seconds: false, hue: 0xFF8A5B,
                 patterns: [#"push[\s-]?ups?\b"#, #"press[\s-]?ups?\b"#, #"liegestütz\w*"#, #"отжим\w*"#]),
        Exercise(key: "pullups", name: "Pull-ups", symbol: "figure.play", liftName: "Pull-Up",
                 primaryMuscle: "lats", secondaryMuscles: ["biceps", "forearms"], seconds: false, hue: 0x3FD3E8,
                 patterns: [#"pull[\s-]?ups?\b"#, #"klimmz[uü]g\w*"#, #"подтяг\w*"#]),
        Exercise(key: "squats", name: "Squats", symbol: "figure.cross.training", liftName: "Bodyweight Squat",
                 primaryMuscle: "quadriceps", secondaryMuscles: ["glutes", "hamstrings", "calves"], seconds: false, hue: 0xD7F25C,
                 patterns: [#"squats?\b"#, #"kniebeuge\w*"#, #"присед\w*"#]),
        Exercise(key: "lunges", name: "Lunges", symbol: "figure.step.training", liftName: "Walking Lunge",
                 primaryMuscle: "glutes", secondaryMuscles: ["quadriceps", "hamstrings", "calves"], seconds: false, hue: 0xB8E35A,
                 patterns: [#"lunges?\b"#, #"ausfallschritt\w*"#, #"выпад\w*"#]),
        Exercise(key: "situps", name: "Sit-ups", symbol: "figure.core.training", liftName: "Sit-Up",
                 primaryMuscle: "abdominals", secondaryMuscles: ["hip_flexors"], seconds: false, hue: 0xB78CFF,
                 patterns: [#"sit[\s-]?ups?\b"#, #"crunch(es)?\b"#, #"скручиван\w*"#]),
        Exercise(key: "burpees", name: "Burpees", symbol: "figure.highintensity.intervaltraining", liftName: "Burpee",
                 primaryMuscle: "quadriceps", secondaryMuscles: ["chest", "hamstrings", "calves"], seconds: false, hue: 0xFFB454,
                 patterns: [#"burpees?\b"#, #"б[её]рпи\b"#]),
        Exercise(key: "plank", name: "Planks", symbol: "figure.pilates", liftName: "Plank",
                 primaryMuscle: "abdominals", secondaryMuscles: ["obliques", "lower_back"], seconds: true, hue: 0x9A86FF,
                 patterns: [#"planks?\b"#, #"unterarmstütz\w*"#, #"планк\w*"#]),
    ]

    /// The three a fresh install shows.
    static let defaultKeys = ["pushups", "pullups", "squats"]

    private static let byItemID: [String: Exercise] = Dictionary(uniqueKeysWithValues: exercises.map { ($0.itemID, $0) })

    static func exercise(itemID: String) -> Exercise? { byItemID[itemID] }
    static func isTally(_ itemID: String) -> Bool { itemID.hasPrefix(prefix) }
    static var itemIDs: Set<String> { Set(byItemID.keys) }

    /// The day-log items, so the + sheet finds them by name and the Timeline names them.
    static var items: [LogItem] {
        exercises.map { e in
            LogItem(id: e.itemID, name: e.name, symbol: e.symbol, group: .tally, when: .day,
                    kind: .amount(unit: e.unit), aliases: [], questions: [])
        }
    }

    /// A hold as read: "45 s", "1:30".
    static func holdText(_ seconds: Int) -> String {
        seconds < 60 ? String(localized: "\(seconds) s") : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// A set as read: "30 reps", "1:30".
    static func amountText(_ amount: Int, of e: Exercise) -> String {
        e.seconds ? holdText(amount) : String(localized: "\(amount) reps")
    }

    /// The move a Lift workout's exercise is, so its sets join the lifetime count; nil for anything else.
    /// Pull-ups, chin-ups, push-ups and dips count with added weight too; squats, lunges, sit-ups, burpees and
    /// the plank only as bodyweight, because a barbell squat is another lift.
    static func exercise(forLiftName name: String, weightKg: Double?) -> Exercise? {
        let lower = name.lowercased()
        let ns = lower as NSString
        guard let e = exercises.first(where: { e in e.patterns.contains { pattern in
            (try? NSRegularExpression(pattern: #"(?<![\p{L}])"# + pattern))?
                .firstMatch(in: lower, range: NSRange(location: 0, length: ns.length)) != nil
        } }) else { return nil }
        let loadedAlways: Set<String> = ["pullups", "chinups", "pushups", "dips"]
        if !loadedAlways.contains(e.key) {
            if (weightKg ?? 0) > 0 { return nil }
            if ["barbell", "dumbbell", "machine", "cable", "smith", "kettlebell", "hack", "goblet", "weighted", "band"]
                .contains(where: lower.contains) { return nil }
        }
        return e
    }

    // MARK: Reading what was typed

    struct Entry: Equatable {
        let exercise: Exercise
        /// Reps, or seconds for a hold.
        let amount: Int
    }

    /// Every exercise named in `text`, with its count: "30 push-ups 20 squats", "pull-ups 12",
    /// "3x10 push-ups", "3 sets of 8 pull-ups", "plank 90s", "1:30 plank", "2 min plank". The same move named
    /// twice adds up. A move named without a number comes back with no entry; the + sheet's own search finds it.
    static func parse(_ text: String) -> [Entry] {
        let lower = text.lowercased()
        let ns = lower as NSString
        // Every match, earliest first; where two overlap the earlier exercise in `exercises` wins.
        var hits: [(range: NSRange, exercise: Exercise)] = []
        for e in exercises {
            for pattern in e.patterns {
                guard let re = try? NSRegularExpression(pattern: #"(?<![\p{L}])"# + pattern) else { continue }
                for m in re.matches(in: lower, range: NSRange(location: 0, length: ns.length))
                where !hits.contains(where: { NSIntersectionRange($0.range, m.range).length > 0 }) {
                    hits.append((m.range, e))
                }
            }
        }
        hits.sort { $0.range.location < $1.range.location }
        guard !hits.isEmpty else { return [] }

        // Numbers lead ("30 push-ups") when the first move has one before it; otherwise they follow.
        let firstBefore = number(in: ns.substring(to: hits[0].range.location), trailing: true, seconds: hits[0].exercise.seconds)
        var totals: [(Exercise, Int)] = []
        for (i, hit) in hits.enumerated() {
            let amount: Int?
            if firstBefore != nil {
                let from = i == 0 ? 0 : NSMaxRange(hits[i - 1].range)
                let before = number(in: ns.substring(with: NSRange(location: from, length: hit.range.location - from)),
                                    trailing: true, seconds: hit.exercise.seconds)
                // The last move may carry its count after it ("20 push-ups, plank 60s"): nothing follows to claim it.
                let after = i == hits.count - 1
                    ? number(in: ns.substring(from: NSMaxRange(hit.range)), trailing: false, seconds: hit.exercise.seconds) : nil
                amount = before ?? after
            } else {
                let from = NSMaxRange(hit.range)
                let to = i + 1 < hits.count ? hits[i + 1].range.location : ns.length
                amount = number(in: ns.substring(with: NSRange(location: from, length: to - from)),
                                trailing: false, seconds: hit.exercise.seconds)
            }
            guard let amount, amount > 0, amount <= 10_000 else { continue }
            if let at = totals.firstIndex(where: { $0.0 == hit.exercise }) { totals[at].1 += amount }
            else { totals.append((hit.exercise, amount)) }
        }
        return totals.map { Entry(exercise: $0.0, amount: $0.1) }
    }

    /// The count in a stretch of text: the last one before a move (`trailing`) or the first after it.
    /// "3x10" and "3 sets of 10" multiply; for a hold, "90s", "2 min" and "1:30" are seconds.
    private static func number(in text: String, trailing: Bool, seconds: Bool) -> Int? {
        let patterns: [(String, (NSTextCheckingResult, NSString) -> Int?)] = [
            (#"(\d{1,2}):(\d{2})"#, { m, s in
                guard seconds, let a = Int(s.substring(with: m.range(at: 1))), let b = Int(s.substring(with: m.range(at: 2))) else { return nil }
                return a * 60 + b }),
            (#"(\d+)\s*(?:x|×|\*|sets?\s+of)\s*(\d+)"#, { m, s in
                guard let a = Int(s.substring(with: m.range(at: 1))), let b = Int(s.substring(with: m.range(at: 2))) else { return nil }
                return a * b }),
            (#"(\d+)\s*(min|minutes?|mins?|minuten|мин\w*)\b"#, { m, s in
                guard seconds, let a = Int(s.substring(with: m.range(at: 1))) else { return nil }
                return a * 60 }),
            (#"(\d+)"#, { m, s in Int(s.substring(with: m.range(at: 1))) }),
        ]
        let ns = text as NSString
        var found: [(location: Int, value: Int)] = []
        var taken: [NSRange] = []
        for (pattern, read) in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length))
            where !taken.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
                guard let v = read(m, ns) else { continue }
                taken.append(m.range)
                found.append((m.range.location, v))
            }
        }
        found.sort { $0.location < $1.location }
        return trailing ? found.last?.value : found.first?.value
    }
}
