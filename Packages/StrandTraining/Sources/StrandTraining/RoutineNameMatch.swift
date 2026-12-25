import Foundation

/// Finds the routine a typed sentence names ("did puhs day 50 min"), also when a word is misspelt.
/// Words of three letters or fewer and numbers must be exact, so "Lower A" is never read as "Lower B".
public enum RoutineNameMatch {
    /// The places in `names` the sentence names: every exact one, the longest name first, else the misspelt ones.
    public static func matches(_ sentence: String, names: [String]) -> [Int] {
        let said = words(sentence)
        guard !said.isEmpty else { return [] }
        let folded = names.map(words)
        let exact = folded.indices.filter {
            holds(said, folded[$0], ==) || holds(said, [folded[$0].joined()], ==)
                // Scripts written without spaces have no words to compare.
                || names[$0].unicodeScalars.contains { $0.value >= 0x2E80 && $0.value < 0xFE00 } && sentence.localizedCaseInsensitiveContains(names[$0])
        }
        return exact.isEmpty ? folded.indices.filter { holds(said, folded[$0], isNear) }
            : exact.sorted { (folded[$1].count, $0) < (folded[$0].count, $1) }
    }

    /// The name's words stand in the sentence, side by side and in order.
    private static func holds(_ said: [String], _ name: [String], _ same: (String, String) -> Bool) -> Bool {
        guard !name.isEmpty, name != [""], said.count >= name.count else { return false }
        return (0...(said.count - name.count)).contains { start in
            name.indices.allSatisfy { same(said[start + $0], name[$0]) }
        }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The same word with one slip: two letters swapped, one missing or one extra; from five letters also one
    /// wrong, and from eight letters two slips. The first letter must be right.
    static func isNear(_ typed: String, _ name: String) -> Bool {
        if typed == name { return true }
        guard name.count >= 4, typed.first == name.first, !name.contains(where: \.isNumber) else { return false }
        let slips = distance(Array(typed), Array(name))
        if name.count >= 8 { return slips <= 2 }
        guard slips == 1 else { return false }
        if name.count >= 5 || typed.count != name.count { return true }
        return typed.sorted() == name.sorted()
    }

    /// Edits between two words, a swap of neighbours counting as one.
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var d = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        for i in 1...a.count {
            for j in 1...b.count {
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1) }
            }
        }
        return d[a.count][b.count]
    }
}
