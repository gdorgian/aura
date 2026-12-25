import Foundation

/// Whether a word typed with a slip is another word (24 Dec 2026). The first letter must be right, and the slip small:
/// one edit, or two from nine letters. Two letters swapped is one edit ("protien"). A word of five letters or fewer
/// allows no wrong letter, only a missing, extra or swapped one: "cake" is not "coke", "steak" is not "steam".
/// Meant as the last resort, when nothing holds what was typed.
public enum NearWord {

    /// Words of their own that sit one slip from something the log knows. Found by running the English dictionary
    /// against the log's names; the common ones are kept here.
    static let realWords: Set<String> = [
        "acting", "arching", "batch", "bathe", "battle", "bleaching", "bleating", "blotting", "boating", "bolting", "boost", "bottled",
        "brook", "capping", "chain", "chair", "chia", "clod", "coffer", "college", "couching", "creative", "desert", "diary",
        "drown", "feast", "feeding", "felling", "fight", "flood", "footpath", "fright", "irony", "latter", "launch", "magnesia", "magnetism", "medal",
        "mediate", "mediation", "message", "metal", "minster", "mobster", "motility", "nosy", "outride", "outsider", "outsize",
        "paint", "plain", "plunger", "polled", "ready", "reflex", "relight", "sake", "sale", "scaled", "schooling", "score", "seam", "shore", "sinus",
        "sketching", "slick", "snore", "spore", "stem", "stick", "stitching", "store", "stream", "swore", "threat", "tied", "tiered", "tried", "tripe",
        "waiter", "waster", "whine", "wince", "wright",
    ]

    /// The edits between the two when they are near, else nil. Both lower case.
    public static func edits(_ typed: String, _ word: String) -> Int? {
        let a = Array(typed), b = Array(word)
        let allowed = min(a.count, b.count) >= 9 ? 2 : 1
        guard typed != word else { return 0 }
        guard !realWords.contains(typed), a.count >= 4, b.count >= 4, a.first == b.first, abs(a.count - b.count) <= allowed else { return nil }
        let d = distance(a, b)
        guard d <= allowed else { return nil }
        if d > 0, a.count == b.count, min(a.count, b.count) <= 5, a.sorted() != b.sorted() { return nil }
        return d
    }

    /// How far `query` is from `name`: each word typed must start, or be near, a word of the name. Nil when one is
    /// not. A space too many or too few counts as one edit ("icebath"). `whole`: the name must have no word that was
    /// not typed, so one slip never reaches into a long name ("cooking" is not "Cooling mattress").
    /// `right`: typed words known to be spelled right, which must be in the name as they are.
    public static func edits(query: String, name: String, whole: Bool = false, right: Set<String> = []) -> Int? {
        let typed = words(query), known = words(name)
        guard !typed.isEmpty, !known.isEmpty else { return nil }
        if whole, typed.count < known.count { return joined(typed, known) }
        var total = 0
        var every = true
        for word in typed {
            if known.contains(where: { $0.hasPrefix(word) }) { continue }
            guard !right.contains(word), let best = known.compactMap({ edits(word, $0) }).min() else { every = false; break }
            total += best
        }
        if every { return total }
        return right.isDisjoint(with: typed) ? joined(typed, known) : nil
    }

    private static func joined(_ typed: [String], _ known: [String]) -> Int? {
        typed.count == known.count ? nil : edits(typed.joined(), known.joined()).flatMap { $0 <= 1 ? $0 + 1 : nil }
    }

    /// The words of a text as they are compared: lower case, no accents.
    public static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Letters inserted, dropped, changed, or swapped with their neighbour.
    public static func distance(_ a: String, _ b: String) -> Int { distance(Array(a), Array(b)) }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var before = [Int](), last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i]
            row.reserveCapacity(b.count + 1)
            for j in 1...b.count {
                var best = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, before[j - 2] + 1) }
                row.append(best)
            }
            before = last
            last = row
        }
        return last[b.count]
    }
}
