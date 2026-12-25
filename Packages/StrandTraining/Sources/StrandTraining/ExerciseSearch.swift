import Foundation

/// Finds exercises the way people name them in a gym, not only the way the catalogue spells them.
///
/// A query is read in layers: spelling is normalised (case, accents, plurals, hyphens, "pushup" vs
/// "push up"), everyday names are rewritten to the catalogue's wording ("inner thigh" -> "hip adduction"),
/// one wrong letter is forgiven in longer words, and body-part words also name the muscles they mean, so a
/// screen can list the exercises that train them. Lower scores rank first.
public enum ExerciseSearch {
    /// A normalised exercise name, prepared once and reused for every keystroke.
    public struct Name: Sendable {
        public let tokens: [String]
        public let joined: String
        let squashed: String

        public init(_ text: String) {
            tokens = ExerciseSearch.tokens(text)
            joined = tokens.joined(separator: " ")
            squashed = tokens.joined()
        }
    }

    /// What the person typed, with every rewrite it allows.
    public struct Query: Sendable {
        /// The typed words first, then each everyday-name rewrite.
        let variants: [Name]
        /// Rewrites of the whole query ("flat bench" is the bench press), trusted almost like the typed words.
        let whole: Set<Int>
        /// Muscle ids the words name ("inner thigh" -> adductors), for a "trains this muscle" list.
        public let muscleIds: Set<String>
    }

    public static func query(_ text: String) -> Query? {
        let typedTokens = tokens(text)
        let typed = typedTokens.joined(separator: " ")
        guard !typed.isEmpty else { return nil }
        var variants = [typed]
        var whole = Set<Int>()
        func add(_ variant: String, whole isWhole: Bool) {
            guard !variants.contains(variant) else { return }
            if isWhole { whole.insert(variants.count) }
            variants.append(variant)
        }
        // An everyday name typed whole, or still being typed ("inne th" on the way to "inner thigh").
        for (from, to) in synonyms {
            guard let window = phraseWindow(typedTokens, from) else { continue }
            let isWhole = window == typedTokens.indices
            for target in to {
                let rewritten = (typedTokens[..<window.lowerBound] + [target] + typedTokens[window.upperBound...]).joined(separator: " ")
                add(rewritten, whole: isWhole)
            }
        }
        for (from, to) in synonyms {
            for current in variants where contains(current, phrase: from) {
                for target in to { add(replace(current, phrase: from, with: target), whole: false) }
            }
        }
        // Longest phrase first, and each word names one muscle set: "inner thigh" is the adductors, not
        // also every thigh muscle.
        var muscles = Set<String>()
        var rest = typedTokens
        for (phrase, ids) in muscleWords.sorted(by: { $0.0.count > $1.0.count }) {
            guard let window = phraseWindow(rest, phrase) else { continue }
            muscles.formUnion(ids)
            rest.replaceSubrange(window, with: ["_"])
        }
        return Query(variants: variants.map(Name.init), whole: whole, muscleIds: muscles)
    }

    /// Where a known phrase sits in the typed words, allowing each word to be half typed or to carry one
    /// wrong letter ("inne th", "innr thigh" -> "inner thigh"), as long as most of the phrase is there.
    static func phraseWindow(_ typed: [String], _ phrase: String) -> Range<Int>? {
        let words = phrase.split(separator: " ").map(String.init)
        for start in stride(from: 0, through: typed.count - words.count, by: 1) {
            let window = start..<(start + words.count)
            let slice = Array(typed[window])
            if slice == words { return window }
            let close = zip(slice, words).enumerated().allSatisfy { index, pair in
                let (t, w) = pair
                let lastTyped = start + index == typed.count - 1
                if t == w { return true }
                if w.hasPrefix(t), t.count >= (lastTyped ? 2 : 3) { return true }
                return t.count >= 4 && oneEditApart(w, t)
            }
            let typedLetters = slice.joined().count, phraseLetters = words.joined().count
            if close, typedLetters * 2 >= phraseLetters, typedLetters >= 4 { return window }
        }
        // The phrase only begun: the last typed words are its first words, the final one half typed
        // ("inner", "inner t", "hamstr" on the way to "hamstring curl").
        for count in stride(from: min(typed.count, words.count - 1), through: 1, by: -1) {
            let window = (typed.count - count)..<typed.count
            let begun = zip(typed[window], words).enumerated().allSatisfy { index, pair in
                index == count - 1 ? pair.1.hasPrefix(pair.0) : pair.0 == pair.1
            }
            if begun, typed[window].joined().count >= 4 { return window }
        }
        return nil
    }

    /// How well a name matches, or nil when it does not. 0 is the name itself; each step down the list
    /// (prefix, phrase inside, every word, a rewrite, a typo, an alias) costs more.
    public static func score(_ names: [Name], _ query: Query) -> Int? {
        var best: Int?
        for (nameIndex, name) in names.enumerated() {
            for (variantIndex, variant) in query.variants.enumerated() {
                guard var s = match(name, variant) else { continue }
                if variantIndex > 0 { s += query.whole.contains(variantIndex) ? 100 : 400 }
                if nameIndex > 0 { s += 500 }
                best = min(best ?? s, s)
            }
        }
        return best
    }

    /// The full order for a library exercise: the name match, then everyday versions first, and when the
    /// words name a body part, the exercises that train it ahead of ones that only share a word
    /// ("inner thigh" ranks hip adduction above an arm-adduction stretch).
    public static func rank(_ exercise: TrainingExercise, _ names: [Name], _ query: Query) -> Int? {
        guard let s = score(names, query) else { return nil }
        let offTarget = !query.muscleIds.isEmpty && !query.muscleIds.contains(exercise.primaryMuscleId ?? "")
        return s + commonness(exercise) + (offTarget ? 300 : 0)
    }

    /// Everyday versions first: the app's own movements, then those with a full-HD clip, and numbered
    /// copies ("V. 2") or long variant names last. Added to a match score to order equal matches.
    public static func commonness(_ exercise: TrainingExercise) -> Int {
        var cost = 0
        switch exercise.source {
        case .noop: cost += exercise.id.hasPrefix("aura:") ? 40 : 0
        default: cost += ExerciseMediaPolicy.hqClipName(for: exercise) == nil ? 260 : 120
        }
        if exercise.title.range(of: #"\bV\. ?\d"#, options: .regularExpression) != nil { cost += 300 }
        if exercise.title.contains("(") { cost += 60 }
        return cost + exercise.title.count * 2
    }

    // MARK: Matching

    private static func match(_ name: Name, _ q: Name) -> Int? {
        if name.joined == q.joined { return 0 }
        if name.joined.hasPrefix(q.joined) { return 100 }
        if contains(name.joined, phrase: q.joined) { return 200 }
        if q.squashed.count >= 5, startsAtWord(name, q.squashed) { return 250 }
        // Every typed word, in any order; the last one may still be half typed.
        var typos = 0, partial = 0, missing = 0
        // A long name from another app may carry a word the catalogue leaves out ("Straight Arm Lat
        // Pulldown" vs "Cable Straight Arm Pulldown"): one such word is forgiven from three words, two from five.
        let mayMiss = (q.tokens.count >= 3 ? 1 : 0) + (q.tokens.count >= 5 ? 1 : 0)
        for (index, word) in q.tokens.enumerated() {
            let last = index == q.tokens.count - 1
            if name.tokens.contains(word) { continue }
            // A half-typed word (any word while typing fast, the last one from its first letter): the
            // less is missing, the better.
            if last || word.count >= 3,
               let rest = name.tokens.filter({ $0.hasPrefix(word) }).map({ $0.count - word.count }).min() {
                partial += rest; continue
            }
            if word.count >= 4, startsAtWord(name, word) { continue }
            if word.count >= 4, name.tokens.contains(where: { oneEditApart($0, word) }) { typos += 1; continue }
            // Only a describing word may be missing, never the movement itself.
            guard softWords.contains(word) else { return nil }
            missing += 1
            if missing > mayMiss { return nil }
        }
        return 300 + typos * 150 + partial * 20 + missing * 350
    }

    /// True when the text is whole neighbouring words of the name run together ("pushup" for "push up"),
    /// so it never matches the middle of an unrelated word.
    private static func startsAtWord(_ name: Name, _ text: String) -> Bool {
        name.tokens.indices.contains { start in
            var run = ""
            for token in name.tokens[start...] {
                run += token
                if run == text { return true }
                if run.count >= text.count { return false }
            }
            return false
        }
    }

    /// True when two words differ by one inserted, removed or changed letter, or two swapped neighbours.
    static func oneEditApart(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 1, x.first == y.first, x != y else { return false }
        if x.count == y.count {
            let diff = x.indices.filter { x[$0] != y[$0] }
            if diff.count == 2, diff[1] == diff[0] + 1, x[diff[0]] == y[diff[1]], x[diff[1]] == y[diff[0]] { return true }
        }
        var i = 0, j = 0, edits = 0
        while i < x.count, j < y.count {
            if x[i] == y[j] { i += 1; j += 1; continue }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count { i += 1 } else if y.count > x.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }

    // MARK: Normalising

    static func tokens(_ text: String) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return words.compactMap { word in
            let w = stem(word)
            return stopWords.contains(w) ? nil : w
        }
    }

    private static func stem(_ w: String) -> String {
        if let fixed = irregular[w] { return fixed }
        guard w.count > 3 else { return w }
        for ending in ["ches", "shes", "sses", "xes"] where w.hasSuffix(ending) { return String(w.dropLast(2)) }
        if w.hasSuffix("ss") || w.hasSuffix("us") || w.hasSuffix("is") { return w }
        if w.hasSuffix("s") { return String(w.dropLast()) }
        return w
    }

    private static func contains(_ text: String, phrase: String) -> Bool {
        (" " + text + " ").contains(" " + phrase + " ")
    }

    private static func replace(_ text: String, phrase: String, with target: String) -> String {
        String((" " + text + " ").replacingOccurrences(of: " " + phrase + " ", with: " " + target + " ").dropFirst().dropLast())
    }

    /// Words that describe set-up rather than the movement, so a name can still match without them.
    private static let softWords: Set<String> = [
        "machine", "cable", "lever", "seated", "standing", "lying", "straight", "arm", "grip", "close", "wide",
        "narrow", "v", "bar", "single", "one", "alternating", "iso", "lateral", "plate", "loaded", "lat",
        "weighted", "assisted", "bodyweight", "band", "rope", "handle", "attachment", "plates",
    ]

    private static let stopWords: Set<String> = ["the", "a", "an", "on", "with", "of", "to", "for", "s"]

    private static let irregular: [String: String] = [
        "calves": "calf", "flyes": "fly", "flye": "fly", "flies": "fly", "abs": "ab", "glute": "glute",
        "biceps": "bicep", "triceps": "tricep", "quads": "quad", "lats": "lat", "delts": "delt", "pecs": "pec",
        "traps": "trap", "hammies": "hamstring", "dips": "dip", "presses": "press", "ups": "up",
    ]

    // MARK: Everyday names

    /// Everyday phrase (already normalised) -> the catalogue's wording. Each target is tried as its own
    /// rewrite, so a phrase can point at several catalogue spellings.
    static let synonyms: [(String, [String])] = [
        // Body-part names for machine and isolation work.
        ("inner thigh", ["hip adduction", "adduction", "adductor"]),
        ("outer thigh", ["hip abduction", "abduction", "abductor"]),
        ("thigh machine", ["hip adduction", "hip abduction"]),
        ("adductor machine", ["hip adduction"]), ("abductor machine", ["hip abduction"]),
        ("butt", ["glute"]), ("bum", ["glute"]), ("booty", ["glute"]),
        ("hamstring curl", ["leg curl"]), ("ham curl", ["leg curl"]), ("leg curl", ["hamstring curl"]),
        ("quad extension", ["leg extension"]), ("knee extension", ["leg extension"]),
        ("calf raise", ["calf raise", "calf press"]),
        // Presses.
        ("ohp", ["overhead press"]), ("military press", ["overhead press", "military press"]),
        ("shoulder press", ["overhead press", "shoulder press"]), ("overhead press", ["shoulder press", "military press"]),
        ("bench", ["bench press"]), ("flat bench", ["bench press"]), ("chest press", ["bench press", "chest press"]),
        ("close grip bench", ["close grip bench press"]), ("jm press", ["jm press"]),
        ("press up", ["push up"]), ("pressup", ["push up"]),
        // Pulls and rows.
        ("pull down", ["pulldown"]), ("lat pull", ["lat pulldown"]), ("lat machine", ["lat pulldown"]),
        ("chinup", ["chin up"]), ("pullup", ["pull up"]), ("pushup", ["push up"]), ("situp", ["sit up"]),
        ("seated row", ["seated cable row", "seated row"]), ("cable row", ["seated cable row", "cable row"]),
        ("bent row", ["bent over row"]), ("barbell row", ["bent over row"]), ("pendlay", ["pendlay row"]),
        ("face pull", ["face pull"]), ("rear delt fly", ["reverse fly", "rear delt fly"]),
        ("reverse fly", ["rear delt fly", "reverse fly"]), ("rear fly", ["reverse fly"]),
        ("row machine", ["rowing", "rower"]), ("rower", ["rowing"]), ("erg", ["rowing"]),
        // Hinges and squats.
        ("rdl", ["romanian deadlift"]), ("sldl", ["stiff leg deadlift", "stiff legged deadlift"]),
        ("stiff leg", ["stiff legged", "stiff leg"]), ("good morning", ["good morning"]),
        ("hex bar", ["trap bar"]), ("hexbar", ["trap bar"]), ("trap bar", ["hex bar"]),
        
        ("split squat", ["split squat", "bulgarian split squat"]), ("bss", ["bulgarian split squat"]),
        ("rfess", ["bulgarian split squat"]), ("goblet", ["goblet squat"]),
        ("back squat", ["barbell squat", "back squat"]), ("air squat", ["air squat", "bodyweight squat"]),
        ("bodyweight squat", ["air squat"]), ("hack", ["hack squat"]), ("leg press", ["leg press", "sled leg press"]),
        ("step up", ["step up"]), ("stepup", ["step up"]),
        // Arms.
        ("skull crusher", ["skullcrusher", "lying tricep extension"]), ("skullcrusher", ["skull crusher", "lying tricep extension"]),
        ("french press", ["lying tricep extension", "overhead tricep extension"]),
        ("tricep pushdown", ["tricep pushdown", "pushdown"]), ("pushdown", ["pushdown", "push down"]),
        ("rope pushdown", ["pushdown rope", "tricep pushdown"]), ("kickback", ["kickback", "kick back"]),
        ("curl", ["curl"]), ("preacher", ["preacher curl"]), ("hammer", ["hammer curl"]),
        ("bicep curl", ["curl", "bicep curl"]), ("arm curl", ["curl"]),
        // Chest and shoulders.
        ("pec deck", ["fly", "pec deck", "butterfly"]), ("butterfly", ["fly", "pec deck"]),
        ("chest fly", ["fly", "chest fly"]), ("cable fly", ["cable crossover", "cable fly"]),
        ("crossover", ["crossover", "cable fly"]), ("side raise", ["lateral raise"]), ("lat raise", ["lateral raise"]), ("lateral", ["lateral raise"]),
        ("front raise", ["front raise"]), ("upright row", ["upright row"]), ("shrug", ["shrug"]),
        ("arnold", ["arnold press"]), ("dip", ["dip"]),
        // Core.
        ("ab wheel", ["ab roller", "rollout"]), ("ab roller", ["ab wheel", "rollout"]), ("rollout", ["ab roller", "rollout"]),
        ("plank", ["plank"]), ("crunch", ["crunch"]), ("sit up", ["sit up"]), ("leg raise", ["leg raise"]),
        ("knee raise", ["knee raise", "knee tuck"]), ("captain chair", ["captain chair"]),
        ("russian twist", ["russian twist"]), ("woodchop", ["wood chop", "woodchop"]), ("wood chop", ["woodchop", "wood chop"]),
        ("toe touch", ["toe touch", "toe touching"]), ("back extension", ["back extension", "hyperextension"]),
        ("hyperextension", ["back extension", "hyperextension"]), ("hyper", ["hyperextension", "back extension"]),
        // Equipment words.
        ("machine", ["machine", "lever", "sled"]), ("lever", ["machine"]), ("pulley", ["cable"]),
        ("trx", ["suspension"]), ("suspension", ["suspension", "trx"]), ("ring", ["ring", "suspension"]),
        ("db", ["dumbbell"]), ("bb", ["barbell"]), ("kb", ["kettlebell"]), ("ez bar", ["ez", "ez barbell"]),
        ("ez", ["ez barbell", "ez bar"]), ("band", ["band", "resistance band"]), ("smith", ["smith machine", "smith"]),
        ("bw", ["bodyweight"]), ("iso lateral", ["lever"]), ("v grip", ["v bar"]),
        ("stair machine", ["stair climber", "stair"]), ("stair master", ["stair climber", "stairmaster"]), ("stairmaster", ["stair climber", "stair"]),
        ("treadmill", ["treadmill", "run on treadmill"]), ("bike", ["bike", "bicycle", "cycling"]),
        ("spin", ["stationary bike", "spinning"]), ("cycling", ["bicycle", "bike", "cycling"]),
        ("elliptical", ["elliptical", "cross trainer"]), ("jump rope", ["jump rope", "skipping"]),
        ("skipping", ["jump rope"]), ("rope climb", ["rope climb"]), ("battle rope", ["battling rope", "battle rope"]),
        ("battling rope", ["battle rope"]), ("boxing", ["boxing", "shadow boxing"]), ("swim", ["swimming"]),
        ("run", ["run", "running"]), ("jog", ["jog", "run"]), ("walk", ["walk", "walking"]),
    ]

    /// Body-part word -> the muscle ids it names.
    static let muscleWords: [(String, [String])] = [
        ("inner thigh", ["adductors"]), ("adductor", ["adductors"]), ("groin", ["adductors"]),
        ("outer thigh", ["abductors"]), ("abductor", ["abductors"]), ("hip", ["glutes", "abductors", "adductors"]),
        ("glute", ["glutes"]), ("butt", ["glutes"]), ("bum", ["glutes"]), ("booty", ["glutes"]),
        ("ab", ["abdominals"]), ("core", ["abdominals", "obliques"]), ("stomach", ["abdominals"]),
        ("six pack", ["abdominals"]), ("oblique", ["obliques"]), ("love handle", ["obliques"]), ("side ab", ["obliques"]),
        ("quad", ["quadriceps"]), ("quadricep", ["quadriceps"]), ("thigh", ["quadriceps", "hamstrings"]),
        ("hamstring", ["hamstrings"]), ("calf", ["calves"]), ("shin", ["tibialis"]), ("tibialis", ["tibialis"]),
        ("chest", ["chest"]), ("pec", ["chest"]), ("shoulder", ["front_delts", "side_delts", "rear_delts"]),
        ("delt", ["front_delts", "side_delts", "rear_delts"]), ("front delt", ["front_delts"]),
        ("side delt", ["side_delts"]), ("rear delt", ["rear_delts"]), ("lat", ["lats"]),
        ("back", ["lats", "upper_back", "lower_back"]), ("upper back", ["upper_back"]), ("lower back", ["lower_back"]),
        ("trap", ["traps"]), ("bicep", ["biceps"]), ("tricep", ["triceps"]), ("arm", ["biceps", "triceps", "forearms"]),
        ("forearm", ["forearms"]), ("grip", ["forearms"]), ("wrist", ["forearms"]), ("neck", ["neck"]),
        ("hip flexor", ["hip_flexors"]), ("serratus", ["serratus"]), ("leg", ["quadriceps", "hamstrings", "glutes", "calves"]),
    ]
}
