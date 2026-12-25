import Foundation

/// Three questions the user might ask next, written by the model at the end of the same reply, so they
/// cost no second call. The app cuts the line off the reply and shows the questions under it.
enum CoachFollowUps {
    static let marker = "FOLLOW-UPS:"
    /// The marker as models actually write it: "FOLLOWS-UPS:", "FOLLOW UPS:" and the like showed on
    /// screen when only the exact spelling was cut (eval 27 Nov).
    private static let pattern = "FOLLOWS?[-_ ]?UPS?:"

    private static func markerRanges(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex,
              let r = text.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: from..<text.endIndex) {
            out.append(r)
            from = r.upperBound
        }
        return out
    }

    /// The reply without the follow-up line, and the questions on it. A reply with no line is returned whole.
    static func split(_ text: String) -> (body: String, questions: [String]) {
        guard let range = markerRanges(text).last else {
            return (visible(text), [])
        }
        let before = withoutMarkerLines(String(text[..<range.lowerBound]))
        // An answer can also come after the line, when the model wrote only the line and was asked again.
        let body = before.isEmpty ? withoutMarkerLines(text) : before
        let questions = text[range.upperBound...]
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"*-•"))) }
            .filter { !$0.isEmpty && $0.count <= 80 }
        return (body, Array(questions.prefix(3)))
    }

    /// What to show while the reply is still arriving: the follow-up line goes as soon as its first
    /// letters do, so it never flashes on screen.
    static func visible(_ text: String) -> String {
        if !markerRanges(text).isEmpty { return withoutMarkerLines(text) }
        guard let lineStart = text.lastIndex(of: "\n") else { return text }
        let last = text[text.index(after: lineStart)...].trimmingCharacters(in: .whitespaces)
        guard !last.isEmpty, marker.lowercased().hasPrefix(last.lowercased()) else { return text }
        return String(text[..<lineStart]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text with every follow-up line cut out, from the marker to the end of its line. A reply can hold
    /// two: when the model writes only the line after a tool call, the closing call adds an answer and
    /// its own line after it.
    private static func withoutMarkerLines(_ text: String) -> String {
        var s = text
        while let r = markerRanges(s).first {
            s.removeSubrange(r.lowerBound..<(s[r.upperBound...].firstIndex(of: "\n") ?? s.endIndex))
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
