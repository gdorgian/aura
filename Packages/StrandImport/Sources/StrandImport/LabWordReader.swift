import Foundation

/// A result printed as a word rather than a number: urine "Negative", colour "Yellow", "Trace".
public struct LabWordResult: Sendable, Equatable {
    /// "custom_" and the printed name, so every report's "Glucose (urine)" shares one history.
    public let markerKey: String
    public let displayName: String
    /// The word as printed, e.g. "Αρνητικό" or "Negative".
    public let word: String
    public let referenceText: String?
    public let rowIndex: Int
    /// Read under a urine heading; the name itself does not say so.
    public var inUrineSection = false

    /// The same result under a urine key.
    var underUrine: LabWordResult {
        LabWordResult(markerKey: "custom_urine_" + markerKey.dropFirst("custom_".count), displayName: displayName,
                      word: word, referenceText: referenceText, rowIndex: rowIndex, inUrineSection: true)
    }
}

extension LabReportReader {
    /// Words a lab prints as a result, folded (no accents, lower case), in English and Greek.
    static let resultWords: [String] = [
        "pale yellow", "light yellow", "dark yellow", "not detected", "not seen",
        "negative", "positive", "trace", "normal", "absent", "present", "clear", "cloudy", "turbid",
        "hazy", "yellow", "amber", "straw", "rare", "few", "many", "none", "nil",
        "ανοιχτο κιτρινο", "ανοικτο κιτρινο", "βαθυ κιτρινο", "δεν ανιχνευεται", "δεν ανευρεθηκαν",
        "αρνητικο", "αρνητικη", "θετικο", "θετικη", "ιχνη", "φυσιολογικο", "φυσιολογικη", "διαυγες",
        "θολο", "ελαφρως θολο", "κιτρινο", "ηλεκτρινο", "απουσια", "παρουσια", "σπανια", "ολιγα", "αρκετα",
        "ουδεν", "+", "++", "+++",
    ]

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }

    /// Folded the same way as a printed result, so a final ς matches the σ that case folding gives it.
    private static let foldedResultWords = Set(resultWords.map(fold))

    /// A row with no column marks (a PDF's text): split before the first result word, so
    /// "Protein   Negative   Negative" gives name, word and the rest.
    static func spacedCells(_ row: String) -> [String] {
        let chars = Array(row)
        let folded = Array(fold(row))
        guard folded.count == chars.count else { return [] }
        let words = foldedResultWords.sorted { $0.count > $1.count }
        for start in 1..<max(chars.count, 1) where chars[start - 1] == " " || chars[start - 1] == "\t" {
            for word in words where start + word.count <= folded.count {
                let end = start + word.count
                guard String(folded[start..<end]) == word,
                      end == folded.count || folded[end] == " " || folded[end] == "\t" else { continue }
                let name = String(chars[..<start]).trimmingCharacters(in: .whitespaces)
                let rest = String(chars[end...]).trimmingCharacters(in: .whitespaces)
                return [name, String(chars[start..<end])] + (rest.isEmpty ? [] : [rest])
            }
        }
        return []
    }

    /// Rows whose result is a word. Pass the rows a numeric read left unused; a row needs a printed name
    /// and one of `resultWords` right after it.
    public static func readWords(rows: [String], skipping used: Set<Int> = []) -> [LabWordResult] {
        var found: [LabWordResult] = []
        for (index, row) in rows.enumerated() where !used.contains(index) {
            let cells = row.contains("|")
                ? row.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                : spacedCells(row)
            guard cells.count >= 2 else { continue }
            let name = cells[0].trimmingCharacters(in: CharacterSet(charactersIn: "*:•·- "))
            guard name.filter(\.isLetter).count >= 3, name.count <= 48 else { continue }
            let printed = cells[1]
            guard foldedResultWords.contains(fold(printed)) else { continue }
            let slug = name.lowercased()
                .map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
                .split(separator: "_").joined(separator: "_")
            let key = "custom_\(slug)"
            let reference = cells.dropFirst(2).first { !$0.isEmpty }
            found.append(LabWordResult(markerKey: key, displayName: name, word: printed,
                                       referenceText: reference, rowIndex: index))
        }
        return found
    }
}
