import Foundation

/// What Svea writes is the "simple Markdown" her system prompt asks for: short paragraphs, bold figures,
/// lists, the odd heading and a small table. This turns one reply into blocks a chat card can lay out.
/// Pure, so it is testable without a screen.
enum CoachReplyMarkdown {
    enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case bullet(String)
        case numbered(String, String)
        case table([[String]])
    }

    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var tableRows: [[String]] = []
        func flushTable() {
            if !tableRows.isEmpty { blocks.append(.table(tableRows)) }
            tableRows = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|"), line.dropFirst().contains("|") {
                let cells = tableCells(line)
                // The |---|---| line under a table's header is layout, not content.
                if !cells.allSatisfy(isTableRule) { tableRows.append(cells) }
                continue
            }
            flushTable()
            guard !line.isEmpty, !line.hasPrefix("```"), !isRule(line) else { continue }
            if let heading = headingText(line) {
                blocks.append(.heading(heading))
            } else if let bullet = bulletText(line) {
                blocks.append(.bullet(bullet))
            } else if let (number, item) = numberedItem(line) {
                blocks.append(.numbered(number, item))
            } else {
                blocks.append(.paragraph(line))
            }
        }
        flushTable()
        return blocks
    }

    /// One line's bold, italics, code and links. A line that does not parse shows as written, never blank.
    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// The reply with its markers gone, on one line: for a preview row, where formatting has no room.
    static func plain(_ text: String) -> String {
        blocks(text).map { block -> String in
            switch block {
            case .paragraph(let line), .heading(let line), .bullet(let line): return plainInline(line)
            case .numbered(let number, let line): return "\(number). \(plainInline(line))"
            case .table(let rows): return rows.map { $0.map(plainInline).joined(separator: " ") }.joined(separator: " · ")
            }
        }.joined(separator: " ")
    }

    private static func plainInline(_ text: String) -> String { String(inline(text).characters) }

    private static func headingText(_ line: String) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces)
    }

    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func numberedItem(_ line: String) -> (String, String)? {
        let digits = line.prefix { $0.isNumber }
        let rest = line.dropFirst(digits.count)
        guard !digits.isEmpty, rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (String(digits), rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        line.count >= 3 && Set(line).count == 1 && ["-", "*", "_"].contains(line.first!)
    }

    private static func tableCells(_ line: String) -> [String] {
        var body = Substring(line).dropFirst()
        if body.hasSuffix("|") { body = body.dropLast() }
        return body.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableRule(_ cell: String) -> Bool {
        !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" }
    }
}
