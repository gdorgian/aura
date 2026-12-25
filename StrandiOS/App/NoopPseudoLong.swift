#if DEBUG
import Foundation
import ObjectiveC

/// `--noop-pseudo-long`: every string Aura looks up in its own catalog comes back about 40 % longer and in
/// brackets ("[Reecooveery]"), so text that overflows or truncates in German, Russian or Georgian shows in
/// one pass of screenshots. Vowels are doubled; format tokens (`%lld`, `%1$@`) stay as they are. Plural strings
/// and strings from package bundles keep their length.
enum NoopPseudoLong {
    static func startIfAsked() {
        guard CommandLine.arguments.contains("--noop-pseudo-long") else { return }
        object_setClass(Bundle.main, NoopPseudoLongBundle.self)
    }

    static func lengthen(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = "["
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c == "%" {
                let end = tokenEnd(in: text, from: i)
                out += text[i..<end]
                i = end
                continue
            }
            out.append(c)
            if "aeiouAEIOU".contains(c) { out.append(c) }
            i = text.index(after: i)
        }
        return out + "]"
    }

    /// The index after the format token that starts at `start` (a `%`).
    private static func tokenEnd(in text: String, from start: String.Index) -> String.Index {
        var i = text.index(after: start)
        while i < text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if "@dDiuUxXoOfFeEgGcCsSpaA%".contains(c) { break }
        }
        return i
    }
}

private final class NoopPseudoLongBundle: Bundle, @unchecked Sendable {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        let text = super.localizedString(forKey: key, value: value, table: tableName)
        // A plural string carries its rules in the returned object; a new copy would lose them.
        return text.contains("%#@") ? text : NoopPseudoLong.lengthen(text)
    }
}
#endif
