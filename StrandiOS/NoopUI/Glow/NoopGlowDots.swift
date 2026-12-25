import SwiftUI

// MARK: - Glow's dot letters
//
// Figures and page titles in Glow are drawn in dots, five across and seven high; everything
// small stays in Aura's own font. Aura's own drawing, not a font: Latin with the accents of its languages, Russian,
// digits and the signs a figure needs. Georgian's letters have no shape that reads at this size, so a title with any
// letter that is not here is set whole in Aura's font.

enum NoopDotGlyphs {
    /// Rows from the top of a capital down to the line, then up to two below it.
    private static let shapes: [Character: String] = [
        "0": ".###./#...#/#...#/#...#/#...#/#...#/.###.", "1": "..#../.##../..#../..#../..#../..#../.###.",
        "2": ".###./#...#/....#/...#./..#../.#.../#####", "3": "#####/...#./..#../...#./....#/#...#/.###.",
        "4": "...#./..##./.#.#./#..#./#####/...#./...#.", "5": "#####/#..../####./....#/....#/#...#/.###.",
        "6": "..##./.#.../#..../####./#...#/#...#/.###.", "7": "#####/....#/...#./..#../.#.../.#.../.#...",
        "8": ".###./#...#/#...#/.###./#...#/#...#/.###.", "9": ".###./#...#/#...#/.####/....#/...#./.##..",
        ".": "././././././#", ",": "../../../../../.#/.#/#.", ":": "././#/././#/.",
        "—": "...../...../...../#####/...../...../.....",
        "-": ".../.../.../###/.../.../...", "+": "...../..#../..#../#####/..#../..#../.....",
        "/": "....#/....#/...#./..#../.#.../#..../#....", "'": "#/#/././././.", "!": "#/#/#/#/#/./#",
        "?": ".###./#...#/....#/...#./..#../...../..#..", "%": "##..#/##..#/...#./..#../.#.../#..##/#..##",
        "A": ".###./#...#/#...#/#####/#...#/#...#/#...#", "B": "####./#...#/#...#/####./#...#/#...#/####.",
        "C": ".###./#...#/#..../#..../#..../#...#/.###.", "D": "####./#...#/#...#/#...#/#...#/#...#/####.",
        "E": "#####/#..../#..../####./#..../#..../#####", "F": "#####/#..../#..../####./#..../#..../#....",
        "G": ".###./#...#/#..../#.###/#...#/#...#/.###.", "H": "#...#/#...#/#...#/#####/#...#/#...#/#...#",
        "I": "###/.#./.#./.#./.#./.#./###", "J": "..###/...#./...#./...#./...#./#..#./.##..",
        "K": "#...#/#..#./#.#../##.../#.#../#..#./#...#", "L": "#..../#..../#..../#..../#..../#..../#####",
        "M": "#...#/##.##/#.#.#/#.#.#/#...#/#...#/#...#", "N": "#...#/##..#/#.#.#/#..##/#...#/#...#/#...#",
        "O": ".###./#...#/#...#/#...#/#...#/#...#/.###.", "P": "####./#...#/#...#/####./#..../#..../#....",
        "Q": ".###./#...#/#...#/#...#/#.#.#/#..#./.##.#", "R": "####./#...#/#...#/####./#.#../#..#./#...#",
        "S": ".####/#..../#..../.###./....#/....#/####.", "T": "#####/..#../..#../..#../..#../..#../..#..",
        "U": "#...#/#...#/#...#/#...#/#...#/#...#/.###.", "V": "#...#/#...#/#...#/#...#/#...#/.#.#./..#..",
        "W": "#...#/#...#/#...#/#.#.#/#.#.#/##.##/#...#", "X": "#...#/#...#/.#.#./..#../.#.#./#...#/#...#",
        "Y": "#...#/#...#/.#.#./..#../..#../..#../..#..", "Z": "#####/....#/...#./..#../.#.../#..../#####",
        "a": "...../...../.###./....#/.####/#...#/.####", "b": "#..../#..../####./#...#/#...#/#...#/####.",
        "c": "..../..../.###/#.../#.../#.../.###", "d": "....#/....#/.####/#...#/#...#/#...#/.####",
        "e": "...../...../.###./#...#/#####/#..../.###.", "f": "..##/.#../####/.#../.#../.#../.#..",
        "g": "...../...../.####/#...#/#...#/#...#/.####/....#/.###.", "h": "#..../#..../####./#...#/#...#/#...#/#...#",
        "i": "#/./#/#/#/#/#", "j": "..#/.../..#/..#/..#/..#/..#/..#/##.",
        "k": "#.../#.../#..#/#.#./##../#.#./#..#", "l": "#./#./#./#./#./#./.#",
        "m": "...../...../##.#./#.#.#/#.#.#/#.#.#/#.#.#", "n": "...../...../####./#...#/#...#/#...#/#...#",
        "o": "...../...../.###./#...#/#...#/#...#/.###.", "p": "...../...../####./#...#/#...#/#...#/####./#..../#....",
        "q": "...../...../.####/#...#/#...#/#...#/.####/....#/....#", "r": "..../..../#.##/##../#.../#.../#...",
        "s": "..../..../.###/#.../.##./...#/###.", "t": ".#../.#../####/.#../.#../.#../..##",
        "u": "...../...../#...#/#...#/#...#/#...#/.####", "v": "...../...../#...#/#...#/#...#/.#.#./..#..",
        "w": "...../...../#...#/#...#/#.#.#/#.#.#/.#.#.", "x": "...../...../#...#/.#.#./..#../.#.#./#...#",
        "y": "...../...../#...#/#...#/#...#/#...#/.####/....#/.###.", "z": "..../..../####/...#/.##./#.../####",
        "ß": ".##../#..#./#..#./#.#../#..#./#..#./#.#..", "¿": "..#../...../..#../.#.../#..../#...#/.###.", "¡": "#/./#/#/#/#/#",
        "Б": "#####/#..../#..../####./#...#/#...#/####.", "Г": "#####/#..../#..../#..../#..../#..../#....",
        "Д": "..##./.#.#./.#.#./.#.#./.#.#./#####/#...#", "Ж": "#.#.#/#.#.#/#.#.#/.###./#.#.#/#.#.#/#.#.#",
        "З": ".###./#...#/....#/..##./....#/#...#/.###.", "И": "#...#/#...#/#..##/#.#.#/##..#/#...#/#...#",
        "Л": "..###/.#..#/.#..#/.#..#/.#..#/.#..#/#...#", "П": "#####/#...#/#...#/#...#/#...#/#...#/#...#",
        "У": "#...#/#...#/#...#/.####/....#/#...#/.###.", "Ф": "..#../.###./#.#.#/#.#.#/#.#.#/.###./..#..",
        "Ц": "#..#./#..#./#..#./#..#./#..#./#..#./#####/....#", "Ч": "#...#/#...#/#...#/.####/....#/....#/....#",
        "Ш": "#.#.#/#.#.#/#.#.#/#.#.#/#.#.#/#.#.#/#####", "Щ": "#.#.#./#.#.#./#.#.#./#.#.#./#.#.#./#.#.#./######/.....#",
        "Ъ": "##.../.#.../.#.../.###./.#..#/.#..#/.###.", "Ы": "#...#/#...#/#...#/##..#/#.#.#/#.#.#/##..#",
        "Ь": "#..../#..../#..../####./#...#/#...#/####.", "Э": ".###./#...#/....#/..###/....#/#...#/.###.",
        "Ю": "#..#./#.#.#/#.#.#/###.#/#.#.#/#.#.#/#..#.", "Я": ".####/#...#/#...#/.####/..#.#/.#..#/#...#",
        "б": "...##/.##../#..../####./#...#/#...#/.###.", "в": "..../..../###./#..#/###./#..#/###.",
        "г": ".../.../###/#../#../#../#..", "д": "...../...../..##./.#.#./.#.#./.#.#./#####/#...#",
        "ж": "...../...../#.#.#/#.#.#/.###./#.#.#/#.#.#", "з": "..../..../###./...#/.##./...#/###.",
        "и": "...../...../#...#/#..##/#.#.#/##..#/#...#", "к": "..../..../#..#/#.#./##../#.#./#..#",
        "л": "...../...../..###/.#..#/.#..#/.#..#/#...#", "м": "...../...../#...#/##.##/#.#.#/#...#/#...#",
        "н": "..../..../#..#/#..#/####/#..#/#..#", "п": "..../..../####/#..#/#..#/#..#/#..#",
        "т": "...../...../#####/..#../..#../..#../..#..", "ф": "..#../..#../.###./#.#.#/#.#.#/#.#.#/.###./..#../..#..",
        "ц": "...../...../#..#./#..#./#..#./#..#./#####/....#", "ч": "..../..../#..#/#..#/.###/...#/...#",
        "ш": "...../...../#.#.#/#.#.#/#.#.#/#.#.#/#####", "щ": "....../....../#.#.#./#.#.#./#.#.#./#.#.#./######/.....#",
        "ъ": "...../...../##.../.#.../.###./.#..#/.###.", "ы": "...../...../#...#/#...#/##..#/#.#.#/##..#",
        "ь": "..../..../#.../#.../###./#..#/###.", "э": "..../..../###./...#/.###/...#/###.",
        "ю": "...../...../#..#./#.#.#/###.#/#.#.#/#..#.", "я": "..../..../.###/#..#/.###/.#.#/#..#"
    ]
    /// Russian letters with a Latin twin.
    private static let twins: [Character: Character] = [
        "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H", "О": "O", "Р": "P", "С": "C", "Т": "T", "Х": "X",
        "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "−": "-", "–": "-", "’": "'"
    ]
    /// Two rows over the letter, for the accents of the languages Aura speaks.
    private static let marks: [Unicode.Scalar: [String]] = [
        "\u{0308}": [".#.#.", "....."], "\u{0301}": ["..##.", "....."], "\u{0303}": [".##.#", "....."],
        "\u{0306}": [".#.#.", "..#.."], "\u{0300}": [".##..", "....."]
    ]

    /// A letter's dots as (column, row), row 0 the top of a capital, and how many columns it takes.
    struct Glyph {
        let dots: [(x: Int, y: Int)]
        let width: Int
    }

    static func glyph(_ character: Character) -> Glyph? {
        if character.isWhitespace { return Glyph(dots: [], width: 2) }
        if let shape = shapes[twins[character] ?? character] { return Glyph(rows: shape.split(separator: "/").map(Array.init)) }
        // A letter and its accent: the letter's own dots, with the mark on the two rows above it.
        let parts = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
        guard parts.count == 2, let base = parts.first, let mark = parts.last.flatMap({ marks[$0] }),
              let plain = glyph(Character(base)) else { return nil }
        let low = Character(base).isLowercase
        // An accent takes the place of an i's own dot.
        let body = low && plain.width == 1 ? plain.dots.filter { $0.y > 1 } : plain.dots
        let width = max(plain.width, 3)
        let shift = (width - plain.width) / 2, nudge = (width - 5) / 2
        let over = mark.enumerated().flatMap { y, row in
            row.enumerated().compactMap { x, c in c == "#" ? (x: x + nudge, y: y - (low ? 0 : 2)) : nil }
        }
        return Glyph(dots: body.map { (x: $0.x + shift, y: $0.y) } + over, width: width)
    }

    static func draws(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy { glyph($0) != nil } }
}

private extension NoopDotGlyphs.Glyph {
    init(rows: [[Character]]) {
        dots = rows.enumerated().flatMap { y, row in row.enumerated().compactMap { x, c in c == "#" ? (x: x, y: y) : nil } }
        width = rows.map(\.count).max() ?? 0
    }
}

/// A line of text in dots. Its frame is the letters' own: capitals sit on the first text baseline like any text.
struct NoopDotText: View {
    let text: String
    /// From one dot to the next, in points; a capital is seven of them high.
    var pitch: CGFloat = 3

    private struct Line {
        var dots: [(x: Int, y: Int)] = []
        var width = 0
        var top = 0
        var bottom = 6

        init(_ text: String) {
            for character in text {
                guard let glyph = NoopDotGlyphs.glyph(character) else { continue }
                dots += glyph.dots.map { (x: $0.x + width, y: $0.y) }
                width += glyph.width + 1
            }
            width = max(0, width - 1)
            top = min(0, dots.map(\.y).min() ?? 0)
            bottom = max(6, dots.map(\.y).max() ?? 6)
        }
    }

    var body: some View {
        let line = Line(text), size = pitch * 0.84
        Path { path in
            for dot in line.dots {
                path.addEllipse(in: CGRect(x: CGFloat(dot.x) * pitch + (pitch - size) / 2,
                                           y: CGFloat(dot.y - line.top) * pitch + (pitch - size) / 2, width: size, height: size))
            }
        }
        .frame(width: CGFloat(line.width) * pitch, height: CGFloat(line.bottom - line.top + 1) * pitch)
        .alignmentGuide(.firstTextBaseline) { _ in CGFloat(7 - line.top) * pitch }
        .alignmentGuide(.lastTextBaseline) { _ in CGFloat(7 - line.top) * pitch }
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// A page's title in dots, smaller when it is long; in Aura's font when a letter has no dots or it fits at no size.
struct NoopDotTitle: View {
    let text: String
    var pitch: CGFloat = 3
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1

    var body: some View {
        if NoopDotGlyphs.draws(text) {
            ViewThatFits(in: .horizontal) {
                NoopDotText(text: text, pitch: pitch * scale)
                NoopDotText(text: text, pitch: pitch * scale * 0.86)
                NoopDotText(text: text, pitch: pitch * 0.72)
                plain
            }
        } else {
            plain
        }
    }

    private var plain: some View {
        Text(verbatim: text).font(NoopHTMLFont.outfit(NoopType.title3)).lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// A figure as the app words it ("7 h 12 min", "62 bpm", "+0,3°"): its digits in dots, its units in Aura's small
/// font. Words alone, and a figure in signs the dots do not have, are set in Aura's font.
struct NoopDotFigure: View {
    let text: String
    var pitch: CGFloat = 4
    var unit: CGFloat = NoopType.caption
    var unitColor: Color = NoopHTMLColor.inkSoft
    /// The digits grow with the text size, as their units do.
    @ScaledMetric(relativeTo: .title2) private var scale: CGFloat = 1
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var neon

    enum Part: Equatable { case dots(String), words(String) }

    /// Digits with the signs that belong to them, and what stands between.
    static func parts(_ text: String) -> [Part] {
        var parts: [Part] = []
        let characters = Array(text)
        func digit(_ i: Int) -> Bool { characters.indices.contains(i) && characters[i].isNumber && NoopDotGlyphs.glyph(characters[i]) != nil }
        for (i, c) in characters.enumerated() {
            let sign = ".,:".contains(c) ? digit(i - 1) && digit(i + 1)
                : "+-−–—".contains(c) ? digit(i + 1) || (characters.dropFirst(i + 1).first?.isWhitespace == true && digit(i + 2)) : false
            // A thin or fixed space inside a number groups its thousands.
            let group = "\u{202F}\u{00A0}".contains(c) && digit(i - 1) && digit(i + 1) && digit(i + 2) && digit(i + 3) && !digit(i + 4)
            if digit(i) || sign || group {
                if case .dots(let run) = parts.last { parts[parts.count - 1] = .dots(run + String(c)) } else { parts.append(.dots(String(c))) }
            } else if c.isWhitespace, parts.isEmpty || i == characters.count - 1 {
                continue
            } else {
                if case .words(let run) = parts.last { parts[parts.count - 1] = .words(run + String(c)) } else { parts.append(.words(String(c))) }
            }
        }
        return parts.compactMap { part in
            guard case .words(let run) = part else { return part }
            let trimmed = run.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? .words(" ") : .words(trimmed)
        }
    }

    var body: some View {
        // Outline sets the same figure in bold type, as high as the dots would stand, and Neon in thin serif digits.
        if neon != nil { NoopNeonFigure(text: text, size: (pitch * 8).rounded()) } else if outline { NoopOutlineFigure(text: text, size: (pitch * 7.6).rounded(), unitColor: unitColor) } else { dots }
    }

    private var dots: some View {
        let parts = Self.parts(text)
        return Group {
            if parts.contains(where: { if case .dots = $0 { true } else { false } }) {
                ViewThatFits(in: .horizontal) {
                    row(parts, pitch * scale)
                    row(parts, pitch * scale * 0.84)
                    row(parts, pitch * scale * 0.68)
                    row(parts, pitch * scale * 0.54)
                }
            } else {
                Text(verbatim: text).font(NoopHTMLFont.outfit(NoopType.title3)).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    private func row(_ parts: [Part], _ pitch: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: max(3, pitch)) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                switch part {
                case .dots(let run): NoopDotText(text: run, pitch: pitch)
                case .words(let run):
                    Text(verbatim: run).font(NoopHTMLFont.sans(unit, weight: .medium)).foregroundStyle(unitColor).lineLimit(1).fixedSize()
                }
            }
        }
    }
}
