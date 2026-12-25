import Foundation

// MARK: - Reading a laboratory report, row by row
//
// A report is a table: a marker's name, its value and unit, and the laboratory's reference range,
// on one row. `rows(from:)` rebuilds those rows from a photo's recognised lines by their position,
// and `read(rows:)` finds the marker, value, unit and range in each row.
//
// It reads, it never judges: the range is kept as the text the report printed, and nothing here
// compares a value to it. Every candidate is shown to the person for a final check before anything
// is saved.
//
// Three ways a row becomes a candidate, in order of trust:
//  1. By name: any name in `MarkerNames`, in any listed language, or a short name such as HGB.
//  2. By range: a white-cell type whose name could not be read (a script the text scan does not
//     know, such as Greek), matched by its percentage and the laboratory range it was printed with.
//  3. As printed: any other row with a name, a value and a reference range is kept as a custom
//     marker under its printed name, so nothing on a report is dropped.

/// One recognised line of text with where it sat on the page (normalised 0…1, y grows upwards, as
/// Vision reports it).
public struct LabTextLine: Sendable, Equatable {
    public let text: String
    public let minX: Double
    public let minY: Double
    public let maxY: Double

    public init(text: String, minX: Double, minY: Double, maxY: Double) {
        self.text = text
        self.minX = minX
        self.minY = minY
        self.maxY = maxY
    }
}

public struct LabReadCandidate: Sendable, Equatable {
    public enum Match: String, Sendable, Equatable {
        case name, range, printed
    }

    public let markerKey: String
    public let displayName: String
    public let category: LabMarkerCategory
    public let value: Double
    /// The value exactly as printed, e.g. "15,7".
    public let valueText: String
    public let unit: String
    /// The laboratory's range exactly as printed, e.g. "14,0 - 17,0".
    public let referenceText: String?
    public let rowIndex: Int
    public let match: Match
    /// A glucose whose label says neither fasting nor random: the person is asked whether it was fasted.
    public var asksFasting = false
    /// Read under a urine heading; the label itself does not say so.
    public var inUrineSection = false
}

public enum LabReportReader {

    // MARK: Rows from a photo

    /// Groups recognised lines into table rows: lines whose vertical centres sit within most of a
    /// line's height of each other share a row, read left to right and joined with " | ".
    public static func rows(from lines: [LabTextLine]) -> [String] {
        groupedRows(from: lines).map(\.text)
    }

    /// The same rows, each with the indices of the lines it was built from (to show where on the page
    /// a value came from).
    public static func groupedRows(from lines: [LabTextLine]) -> [(text: String, lines: [Int])] {
        struct Row { var midY: Double; var height: Double; var cells: [Int] }
        var rows: [Row] = []
        let order = lines.indices.sorted { (lines[$0].minY + lines[$0].maxY) > (lines[$1].minY + lines[$1].maxY) }
        for index in order {
            let line = lines[index]
            let mid = (line.minY + line.maxY) / 2
            let height = max(line.maxY - line.minY, 0.001)
            if let row = rows.firstIndex(where: { abs($0.midY - mid) <= 0.6 * max($0.height, height) }) {
                rows[row].cells.append(index)
                rows[row].midY += (mid - rows[row].midY) / Double(rows[row].cells.count)
                rows[row].height = max(rows[row].height, height)
            } else {
                rows.append(Row(midY: mid, height: height, cells: [index]))
            }
        }
        return rows
            .sorted { $0.midY > $1.midY }
            .map { row in
                let cells = row.cells.sorted { lines[$0].minX < lines[$1].minX }
                return (cells.map { lines[$0].text }.joined(separator: " | "), cells)
            }
    }

    // MARK: Candidates from rows

    public static func read(rows: [String]) -> [LabReadCandidate] { readPage(rows: rows).results }

    /// Every row's own reading, before the page's headings say which sample it is from.
    static func candidates(rows: [String]) -> [LabReadCandidate] {
        var found: [LabReadCandidate] = []
        var unnamedPercentRows: [(index: Int, parsed: Parsed, range: (low: Double, high: Double))] = []
        for (index, row) in rows.enumerated() {
            let text = row.folding(options: .diacriticInsensitive, locale: nil)
            // A capital short name in brackets that Aura does not know ("Large platelets (LPLTs)") is its
            // own marker, even when the long name contains a known one.
            if let short = bracketedShortName(in: text), namedMatch(in: short) == nil, !longNameIsKnown(text),
               let label = label(in: text), let parsed = valueUnitRange(in: text, after: label.end) {
                found.append(printed(label: short, parsed: parsed, row: index))
                continue
            }
            if let named = namedMatch(in: text) {
                guard let parsed = valueUnitRange(in: text, after: named.end) else { continue }
                // A name that does not settle the marker, or a urine result, keeps the label it was printed with.
                // So does a ratio: "BUN/Creatinine 15" is no creatinine of 15.
                if named.printed || (named.key != nil && isUrine(beforeValue(text))) || isRatio(beforeValue(text)) {
                    if let label = label(in: text) {
                        var candidate = printed(label: label.name, parsed: parsed, row: index)
                        candidate.asksFasting = named.printed && label.name.range(of: notFasted, options: .regularExpression) == nil
                        found.append(candidate)
                    }
                    continue
                }
                let key = named.key ?? differentialKey(base: named.base ?? "", parsed: parsed)
                found.append(candidate(key: key, parsed: parsed, row: index, match: .name))
                continue
            }
            // No known name: a row still counts when it has a printed name, a value and a range.
            guard let label = label(in: text), let parsed = valueUnitRange(in: text, after: label.end),
                  let reference = parsed.reference else { continue }
            if parsed.unit.contains("%"), let range = bounds(of: reference) {
                unnamedPercentRows.append((index, parsed, range))
                continue
            }
            found.append(printed(label: label.name, parsed: parsed, row: index))
        }
        found += byRange(unnamedPercentRows, taken: Set(found.map(\.markerKey)), rows: rows)

        return found.sorted { $0.rowIndex < $1.rowIndex }
    }

    /// The reading under its printed label and a urine key, so it never joins a blood marker's history.
    /// Nil when the row has no label to keep it under.
    static func underUrine(_ found: LabReadCandidate, row: String) -> LabReadCandidate? {
        let text = row.folding(options: .diacriticInsensitive, locale: nil)
        guard let label = label(in: text), let parsed = valueUnitRange(in: text, after: label.end) else { return nil }
        return printed(label: label.name, parsed: parsed, row: found.rowIndex, urine: true)
    }

    // MARK: - Numbers

    /// A number that stands on its own. A digit glued to a letter is part of a word or a misread
    /// letter (the text scan reads Greek θ as "0"), never a value.
    private static let standaloneNumber = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}.,^])[+-]?[0-9]+(?:[.,][0-9]+)*")

    static func firstNumber(in text: String, from start: String.Index? = nil) -> Range<String.Index>? {
        let range = NSRange((start ?? text.startIndex)..., in: text)
        return standaloneNumber.firstMatch(in: text, range: range).flatMap { Range($0.range, in: text) }
    }

    // MARK: - Names

    private struct NamedMatch { let key: String?; let base: String?; let end: String.Index; var printed = false }

    private struct Name {
        let name: String
        let key: String?
        let base: String?
        let weak: Bool
        /// Kept under the label the report printed (`MarkerNames.keptAsPrinted`).
        var printed = false
        let regex: NSRegularExpression
        let bracketed: NSRegularExpression
    }

    /// Every name, folded once and compiled once, longest first.
    private static let names: [Name] = {
        var list: [(String, String?, String?, Bool, Bool, Bool)] = []
        for (key, names) in MarkerNames.byKey {
            for name in names { list.append((name, key, nil, false, MarkerNames.weak.contains(name), false)) }
        }
        for (base, names) in MarkerNames.differential {
            for name in names {
                list.append((name, nil, base, MarkerNames.differentialNeedsSign.contains(name), false, false))
            }
        }
        for name in MarkerNames.keptAsPrinted { list.append((name, nil, nil, false, MarkerNames.weak.contains(name), true)) }
        return list.compactMap { name, key, base, needsSign, weak, printed in
            let folded = name.folding(options: .diacriticInsensitive, locale: nil)
            let escaped = NSRegularExpression.escapedPattern(for: folded)
            // A short cell-counter name only counts with its sign: "LY%", "NE#".
            let tail = needsSign ? "[%#]" : "(?![\\p{L}\\p{N}])"
            guard let regex = try? NSRegularExpression(
                    pattern: "(?<![\\p{L}\\p{N}])\(escaped)\(tail)", options: .caseInsensitive),
                  let bracketed = try? NSRegularExpression(
                    pattern: "\\(\\s*\(escaped)\\s*\\)", options: .caseInsensitive) else { return nil }
            return Name(name: folded, key: key, base: base, weak: weak, printed: printed, regex: regex, bracketed: bracketed)
        }
        .sorted { $0.name.count > $1.name.count }
    }()

    /// The longest name in the row that comes before its value.
    private static func namedMatch(in text: String) -> NamedMatch? {
        let whole = NSRange(text.startIndex..., in: text)
        for entry in names {
            guard let found = entry.regex.firstMatch(in: text, range: whole),
                  let range = Range(found.range, in: text) else { continue }
            // The text up to the value: a name after the value (a unit, a footnote) does not count.
            let valueStart = firstNumber(in: text, from: range.upperBound)?.lowerBound ?? text.endIndex
            if let before = firstNumber(in: text), before.lowerBound < range.lowerBound { continue }
            if entry.weak {
                // A bare element symbol counts only as the whole label, or in brackets: "K", "(K)".
                let label = text[text.startIndex..<valueStart]
                    .trimmingCharacters(in: .whitespaces.union(.punctuationCharacters).union(CharacterSet(charactersIn: "|")))
                let inBrackets = entry.bracketed.firstMatch(in: text, range: whole) != nil
                guard label.caseInsensitiveCompare(entry.name) == .orderedSame || inBrackets else { continue }
            }
            // Leave a cell counter's sign ("LY%") in the text, where it tells the percentage from the count.
            let signed = text[range].last.map { "%#".contains($0) } ?? false
            return NamedMatch(key: entry.key, base: entry.base,
                              end: signed ? text.index(before: range.upperBound) : range.upperBound, printed: entry.printed)
        }
        return nil
    }

    /// A label that says the sample was not fasted: no question is asked about it.
    private static let notFasted = "(?i)random|non[- ]?fasting|not fasting|post[- ]?prandial|casual|after (?:a )?meal|τυχαι|μεταγευματ|nicht n(?:u|ü)chtern|zuf(?:a|ä)llig|al azar|aleatori|casuale|случайн|после еды|постпранд"

    /// A urine word: "Urine albumin" is not the blood albumin. Urea and uric acid (Harnstoff, Harnsäure,
    /// ουρία) are blood tests and do not match. The last part is ΟΥΡΩΝ as the text scan misreads it.
    static let urineWord = "(?i)(?<![\\p{L}])(?:urin\\p{L}*|uroanal\\p{L}*|uranalys\\p{L}*|harn(?!stoff|saure)\\p{L}*|orinas?|ecbu|ουρων|ουρα|моч[иае]|мочой|оам|[oοо0][yuυу][pρр][ωwqoо0][nνvн])(?![\\p{L}])"

    private static func beforeValue(_ text: String) -> String {
        firstNumber(in: text).map { String(text[..<$0.lowerBound]) } ?? text
    }

    private static let ratioWord = "(?i)(?<![\\p{L}(])(?:ratio|rapport|rapporto|cociente|relacion|λογος|πηλικο|(?:со)?отношение)(?![\\p{L}])|quotient"

    /// Whether a label sets two markers against each other: by its own word, or as "BUN/Creatinine". Two names of
    /// one marker ("SGOT/AST", "Urea/BUN") are no ratio.
    static func isRatio(_ label: String) -> Bool {
        if label.range(of: ratioWord, options: .regularExpression) != nil { return true }
        let sides = label.split(separator: "/").map(String.init)
        guard sides.count > 1 else { return false }
        let markers = sides.map { side -> String? in
            let whole = NSRange(side.startIndex..., in: side)
            let bare = side.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters).union(CharacterSet(charactersIn: "|")))
            let name = names.first {
                $0.weak ? bare.caseInsensitiveCompare($0.name) == .orderedSame : $0.regex.firstMatch(in: side, range: whole) != nil
            }
            let marker = name.map { $0.key ?? $0.base ?? $0.name }
            return marker == "bun" ? "urea" : marker
        }
        return zip(markers, markers.dropFirst()).contains { $0 != nil && $1 != nil && $0 != $1 }
    }

    static func isUrine(_ text: String) -> Bool { text.range(of: urineWord, options: .regularExpression) != nil }

    /// A white-cell row is the percentage when a "%" sits by its name or its value, else the count.
    private static func differentialKey(base: String, parsed: Parsed) -> String {
        if parsed.lead.contains("#") { return "\(base)_abs" }
        return parsed.lead.contains("%") || parsed.unit.contains("%") ? "\(base)_pct" : "\(base)_abs"
    }

    // MARK: - Value, unit and range

    private struct Parsed { let value: Double; let valueText: String; let unit: String; let reference: String?; let lead: String }

    private static let number = "[<>≤≥]?\\s*[+-]?[0-9]+(?:[.,][0-9]+)*"

    private static func valueUnitRange(in text: String, after start: String.Index) -> Parsed? {
        let rest = String(text[start...])
        // A note printed after the name is not the value: "(1st hour)", "1η ώρα", "(ESR)".
        var searchFrom = rest.startIndex
        while let skip = rest[searchFrom...].range(of: nameNote, options: .regularExpression) {
            searchFrom = skip.upperBound
        }
        guard let valueRange = firstNumber(in: rest, from: searchFrom) else { return nil }
        // The text between the name and the value, e.g. " %" in "Lymphocytes % 42,5".
        let lead = String(rest[rest.startIndex..<valueRange.lowerBound])
        // A result printed as a limit ("<0.6") keeps its sign: it is a bound, not the value.
        let sign = lead.trimmingCharacters(in: .whitespaces).last.map(String.init).flatMap { "<>≤≥".contains($0) ? $0 : nil } ?? ""
        let token = String(rest[valueRange])
        guard let value = LabMarkerCsvImport.parseValue(token) else { return nil }
        var after = String(rest[valueRange.upperBound...])
        // A date ("23/11/2026") or a time is not a value.
        if after.hasPrefix("/"), after.dropFirst().first?.isNumber == true { return nil }
        if after.hasPrefix(":"), after.dropFirst().first?.isNumber == true { return nil }

        // The unit runs to the next cell, bracket or number of its own.
        let nextNumber = firstNumber(in: after)?.lowerBound ?? after.endIndex
        let unitEnd = min(after.firstIndex { $0 == "|" || $0 == "(" } ?? after.endIndex, nextNumber)
        var unit = String(after[..<unitEnd]).trimmingCharacters(in: .whitespaces)
        unit = unit.trimmingCharacters(in: CharacterSet(charactersIn: "-–—:;,"))
        if unit.count > 16 { unit = "" }
        // Else the unit is a cell count's ("10^9/L" starts with a number) or stands in a column of its own.
        var rangeFrom = unitEnd
        if unit.isEmpty, let own = ownUnit(in: after) { (unit, rangeFrom) = own }
        // The text scan reads µ as "u" or "U": "/uL", "/UL" are per microlitre.
        unit = unit.replacingOccurrences(of: "(?<=/|^)[uU]L$", with: "µL", options: .regularExpression)
        // Greek "χιλ./μL" (thousands per µL, the same number as ×10⁹/L) comes back as "x2./ML" or
        // "хіл. ML": three letters at most, a dot, then per µL.
        if unit.range(of: "^[xXχΧхХ×][^\\s/.]{0,2}\\.\\s*/?\\s*[mMµμuU][lL]$", options: .regularExpression) != nil {
            unit = "10^9/L"
        }
        after = String(after[rangeFrom...])

        return Parsed(value: value, valueText: sign + token, unit: unit, reference: reference(in: after), lead: lead)
    }

    private static let countUnit = "^[x×X]?\\s*10(?:\\s*[\\^*]\\s*[0-9]{1,2}|[⁰¹²³⁴⁵⁶⁷⁸⁹]{1,2}|3|6|9|12)\\s*/\\s*[\\p{L}]{1,3}(?![\\p{L}\\p{N}])"
    private static let plainUnit = "(?i)^(?:%|fl|pg|g|mg|mmhg|sec|iu|(?:[mnpkdfuµμ]?(?:g|mol|iu|u|eq|kat|osm|l)|cells|mm)\\s*/\\s*\\p{L}[^|]{0,12})$"

    /// The unit after a value when it is not glued to it: a cell count's, or one in the next columns. A flag
    /// between the two ("H") is passed over; the laboratory's range ends the search.
    private static func ownUnit(in after: String) -> (String, String.Index)? {
        var start = after.startIndex
        while start < after.endIndex {
            let end = after[start...].firstIndex(of: "|") ?? after.endIndex
            let cell = after[start..<end].trimmingCharacters(in: .whitespaces)
            if let count = cell.range(of: countUnit, options: .regularExpression) {
                // "10⁹/L" is scanned as "109/L", and some labs print "10*9/L".
                let unit = cell[count].replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "*", with: "^")
                    .replacingOccurrences(of: "^([x×X]?10)(?=[0-9])", with: "$1^", options: .regularExpression)
                let printed = after.range(of: String(cell[count]), range: start..<end)
                return (unit, printed?.upperBound ?? end)
            }
            if cell.range(of: plainUnit, options: .regularExpression) != nil { return (cell, end) }
            if firstNumber(in: cell) != nil { return nil }
            guard end < after.endIndex else { return nil }
            start = after.index(after: end)
        }
        return nil
    }

    /// A bracketed note, or the first hour of a sedimentation rate, sitting between a name and its value.
    private static let nameNote = "^\\s*(?:\\([^)|]*\\)|1\\s*(?:st|η)?\\s*(?:hours?|hr|ωρα)(?![\\p{L}]))"

    private static let rangeCore = "(?:\(number))\\s*[-–—]\\s*(?:\(number))|[<>≤≥]\\s*[0-9]+(?:[.,][0-9]+)*"
    private static let bandRegex = try! NSRegularExpression(pattern: ":\\s*(\(rangeCore))")
    private static let normalBand = "(?i)(?<![\\p{L}])(?:normal|sufficien|optimal|desirable|healthy|ideal|φυσιολογικ|επαρκει|ιδανικ)"
    private static let ageBand = "(?i)(?:year|yr|month|age|adult|ετ|μην|ενηλ)"

    /// The laboratory's range. When it prints several labelled bands ("Insufficiency: 0.35 - 3.37;
    /// Normal: > 5.38"), the normal band; for an age table ("< 1 month: 14 - 85 … > 15 years: 10 - 80"),
    /// the last band, which is the adult one. Otherwise the first range printed.
    private static func reference(in after: String) -> String? {
        var bands: [(label: String, range: String)] = []
        var previous = after.startIndex
        for match in bandRegex.matches(in: after, range: NSRange(after.startIndex..., in: after)) {
            guard let whole = Range(match.range, in: after), let range = Range(match.range(at: 1), in: after) else { continue }
            bands.append((String(after[previous..<whole.lowerBound]), String(after[range])))
            previous = range.upperBound
        }
        if bands.count >= 2 {
            // Labelled bands (Deficient / Insufficient / Sufficient) are kept whole, so the result can be
            // placed in the lab's own band: "Deficient: < 10 · Insufficient: 10 - 30 · Sufficient: 30 - 100".
            if bands.contains(where: { $0.label.range(of: normalBand, options: .regularExpression) != nil }) {
                let junk = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "|·,;:()"))
                return bands.map { band in
                    let label = band.label.replacingOccurrences(of: "\\n", with: " ").trimmingCharacters(in: junk)
                    return "\(label): \(band.range.trimmingCharacters(in: .whitespaces))"
                }.joined(separator: " · ")
            }
            if bands.filter({ $0.label.range(of: ageBand, options: .regularExpression) != nil }).count >= 2 {
                return bands.last?.range.trimmingCharacters(in: .whitespaces)
            }
        }
        return after.range(of: rangeCore, options: .regularExpression).map {
            String(after[$0]).trimmingCharacters(in: .whitespaces)
        }
    }

    private static func bounds(of reference: String) -> (low: Double, high: Double)? {
        let parts = reference.components(separatedBy: CharacterSet(charactersIn: "-–—"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let low = LabMarkerCsvImport.parseValue(parts[0]),
              let high = LabMarkerCsvImport.parseValue(parts[1]), high > low else { return nil }
        return (low, high)
    }

    // MARK: - Rows with no known name

    /// The name outside the brackets is exactly a known marker ("HbA1c (IFCC)"), so the bracket is a
    /// method or a note, not a marker of its own.
    private static func longNameIsKnown(_ text: String) -> Bool {
        let head = firstNumber(in: text).map { String(text[..<$0.lowerBound]) } ?? text
        let outside = head.replacingOccurrences(of: "\\([^)]*\\)", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces.union(.punctuationCharacters).union(CharacterSet(charactersIn: "|*")))
        return names.contains { $0.name.caseInsensitiveCompare(outside) == .orderedSame }
    }

    /// A short name in brackets before the value with at least two capitals, as labs print them: "(HGB)".
    private static func bracketedShortName(in text: String) -> String? {
        let head = firstNumber(in: text).map { String(text[..<$0.lowerBound]) } ?? text
        guard let range = head.range(of: "\\(([A-Za-z][A-Za-z0-9-]{1,11})\\)", options: .regularExpression) else { return nil }
        let short = String(head[range]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
        return short.filter(\.isUppercase).count >= 2 ? short : nil
    }

    private static func label(in text: String) -> (name: String, end: String.Index)? {
        guard let firstNumber = firstNumber(in: text)?.lowerBound else { return nil }
        let raw = String(text[..<firstNumber])
        // Prefer a short name printed in brackets, e.g. "(LPLTs)".
        if let bracket = raw.range(of: "\\(([A-Za-z][A-Za-z0-9-]{1,11})\\)", options: .regularExpression) {
            let name = String(raw[bracket]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            return (name, firstNumber)
        }
        let name = raw.components(separatedBy: "|").first?
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*:•·-"))) ?? ""
        guard name.filter(\.isLetter).count >= 3, name.count <= 48 else { return nil }
        return (name, firstNumber)
    }

    private static func printed(label: String, parsed: Parsed, row: Int, urine: Bool = false) -> LabReadCandidate {
        let slug = label.lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
            .split(separator: "_").joined(separator: "_")
        return LabReadCandidate(markerKey: "custom_\(urine ? "urine_" : "")\(slug)", displayName: label, category: .bloodPanel,
                                value: parsed.value, valueText: parsed.valueText, unit: parsed.unit,
                                referenceText: parsed.reference, rowIndex: row, match: .printed, inUrineSection: urine)
    }

    /// The usual middle of each white-cell type's percentage range on adult reports.
    private static let differentialMiddles: [(key: String, middle: Double)] = [
        ("neutrophils_pct", 58), ("lymphocytes_pct", 32), ("monocytes_pct", 6),
        ("eosinophils_pct", 3), ("basophils_pct", 0.6),
    ]

    /// A block of three or more unnamed percentage rows is a white-cell count whose names could not be
    /// read. Each row goes to the type whose usual range its printed range sits on, each type once.
    private static func byRange(_ rows: [(index: Int, parsed: Parsed, range: (low: Double, high: Double))],
                                taken: Set<String>, rows all: [String]) -> [LabReadCandidate] {
        guard rows.count >= 3 else {
            return rows.map { row in
                let name = label(in: all[row.index].folding(options: .diacriticInsensitive, locale: nil))?.name ?? "Marker"
                return printed(label: name, parsed: row.parsed, row: row.index)
            }
        }
        var pairs: [(row: Int, key: String, distance: Double)] = []
        for (position, row) in rows.enumerated() {
            let middle = (row.range.low + row.range.high) / 2
            for type in differentialMiddles where !taken.contains(type.key) {
                let distance = abs(middle - type.middle) / max(type.middle, 1)
                if distance <= 0.6 { pairs.append((position, type.key, distance)) }
            }
        }
        var usedRows = Set<Int>(), usedKeys = Set<String>()
        var result: [LabReadCandidate] = []
        for pair in pairs.sorted(by: { $0.distance < $1.distance })
        where !usedRows.contains(pair.row) && !usedKeys.contains(pair.key) {
            usedRows.insert(pair.row); usedKeys.insert(pair.key)
            let row = rows[pair.row]
            result.append(candidate(key: pair.key, parsed: row.parsed, row: row.index, match: .range))
        }
        return result
    }

    private static func candidate(key: String, parsed: Parsed, row: Int, match: LabReadCandidate.Match) -> LabReadCandidate {
        let definition = MarkerCatalog.definition(for: key)
        // A unit with letters the text scan cannot read (Greek "εκατ./µL" comes back as "єкат./µL") is a
        // misreading; a known marker shows its standard unit instead, for the person to check. A unit that
        // was not printed stays empty: guessing one can be off by a factor of 18 (glucose).
        let misread = parsed.unit.unicodeScalars.contains { $0.properties.isAlphabetic && !$0.isASCII && $0 != "µ" && $0 != "μ" }
        let unit = misread ? (definition?.canonicalUnit ?? parsed.unit) : parsed.unit
        return LabReadCandidate(markerKey: key, displayName: definition?.displayName ?? key,
                                category: definition?.category ?? .bloodPanel, value: parsed.value,
                                valueText: parsed.valueText,
                                unit: unit,
                                referenceText: parsed.reference, rowIndex: row, match: match)
    }
}

// MARK: - Rows from an AI read

extension LabReportReader {
    /// What an AI read of a report photo returned: its rows in the reader's own form, and the report's date.
    public struct AIRead: Sendable, Equatable {
        public let rows: [String]
        /// The sample of each row. One the model did not name is unclear.
        public let specimens: [LabSpecimen]
        /// "yyyy-MM-dd", when the model found one.
        public let day: String?
    }

    /// Turns the model's JSON (`{"date":"…","rows":[{"name","short","value","unit","range","specimen"}]}`) into rows
    /// `read(rows:)` understands: "Name (SHORT) | value unit | range". Prose or a code fence around the
    /// JSON is tolerated. Nil when no rows could be read.
    public static func aiRead(_ reply: String) -> AIRead? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["rows"] as? [[String: Any]] else { return nil }
        func text(_ item: [String: Any], _ key: String) -> String {
            if let s = item[key] as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let n = item[key] as? NSNumber { return n.stringValue }
            return ""
        }
        let rows = items.compactMap { item -> (String, LabSpecimen)? in
            let name = text(item, "name"), short = text(item, "short"), value = text(item, "value")
            guard !name.isEmpty || !short.isEmpty, firstNumber(in: value) != nil else { return nil }
            let label = short.isEmpty || name.localizedCaseInsensitiveContains(short) ? name
                : name.isEmpty ? short : "\(name) (\(short))"
            let range = text(item, "range")
            let specimen: LabSpecimen = switch text(item, "specimen").lowercased() {
            case "blood": .blood
            case "urine": .urine
            default: .unclear
            }
            return ([label, "\(value) \(text(item, "unit"))".trimmingCharacters(in: .whitespaces), range]
                .filter { !$0.isEmpty }.joined(separator: " | "), specimen)
        }
        guard !rows.isEmpty else { return nil }
        let date = (root["date"] as? String).flatMap { d in
            d.range(of: "^(19|20)[0-9]{2}-[01][0-9]-[0-3][0-9]$", options: .regularExpression) != nil ? d : nil
        }
        return AIRead(rows: rows.map(\.0), specimens: rows.map(\.1), day: date)
    }
}
