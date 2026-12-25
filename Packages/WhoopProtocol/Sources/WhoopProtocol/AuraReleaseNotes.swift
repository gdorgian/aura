import Foundation

/// A release's notes as the app shows them, read from its GitHub body.
///
/// An official release shows lit rows. They come from an optional block the release author writes,
/// hidden from GitHub's page by being a comment:
///
///     <!-- aura-highlights
///     [{"symbol":"scalemass.fill","tint":"5A8DEE","title":"Smart scales","detail":"Weigh in and it lands here.","star":true}]
///     -->
///
/// Without the block, each `##` section becomes a row. A beta shows only what is new and what is fixed,
/// as plain lines.
public struct AuraReleaseNotes: Equatable, Sendable {

    public struct Highlight: Equatable, Sendable, Decodable {
        public let symbol: String
        /// RGB hex, no leading #.
        public let tint: String
        public let title: String
        public let detail: String
        public let star: Bool

        public init(symbol: String, tint: String, title: String, detail: String, star: Bool = false) {
            self.symbol = symbol
            self.tint = tint
            self.title = title
            self.detail = detail
            self.star = star
        }

        private enum CodingKeys: String, CodingKey { case symbol, tint, title, detail, star }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? "sparkles"
            tint = try c.decodeIfPresent(String.self, forKey: .tint) ?? "4FB3F6"
            title = try c.decode(String.self, forKey: .title)
            detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
            star = try c.decodeIfPresent(Bool.self, forKey: .star) ?? false
        }
    }

    /// A group of plain lines under a heading, for a fix release's notes.
    public struct Group: Equatable, Sendable {
        public let title: String
        public let lines: [String]
    }

    public var highlights: [Highlight]
    /// A fix release's full list, from a second hidden block of `##` headings and bullets:
    ///
    ///     <!-- aura-notes
    ///     ## Today and sleep
    ///     - Morning check-in card.
    ///     -->
    ///
    /// Apps from 12.1.6 show it without icons; older apps still read the highlights.
    public var groups: [Group]
    public var new: [String]
    public var fixed: [String]

    /// Sections about the release rather than in it.
    private static let housekeeping = ["thanks", "installing", "install", "important limits", "limits", "downloads", "credits"]

    /// A release's translations, from its `aura-notes.json` asset (from 12.3.0): language code → that
    /// language's highlights and notes. The release body then holds only the English blocks, so GitHub's
    /// release list stays short.
    public struct Translations: Equatable, Sendable {
        public struct Language: Equatable, Sendable, Decodable {
            public let highlights: [Highlight]?
            /// The `aura-notes` block text: `##` headings and bullets.
            public let notes: String?

            public init(highlights: [Highlight]?, notes: String?) {
                self.highlights = highlights
                self.notes = notes
            }

            private enum CodingKeys: String, CodingKey { case highlights, notes }

            public init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                highlights = try? c.decodeIfPresent([Highlight].self, forKey: .highlights)
                notes = try? c.decodeIfPresent(String.self, forKey: .notes)
            }
        }

        public let languages: [String: Language]

        public init(languages: [String: Language]) { self.languages = languages }

        /// The asset's JSON. A broken language entry is dropped; the others stay.
        public init?(json: Data) {
            guard let raw = try? JSONDecoder().decode([String: Lossy].self, from: json) else { return nil }
            languages = raw.compactMapValues(\.value)
        }

        private struct Lossy: Decodable {
            let value: Language?
            init(from decoder: Decoder) throws { value = try? Language(from: decoder) }
        }

        /// The entry for "pt-PT", else for "pt".
        func language(_ code: String) -> Language? {
            languages[code] ?? code.split(separator: "-").first.flatMap { languages[String($0)] }
        }
    }

    /// `language` is the app's language code ("ru", "pt-PT"). Its text comes from the release's
    /// `translations` asset first, then from a block in the body in that language (`<!-- aura-highlights ru`,
    /// `<!-- aura-notes ru`, releases 12.2.4 and 12.2.5), then English. Apps older than 12.2.4 read only the
    /// English blocks.
    public init(body: String, translations: Translations? = nil,
                language: String? = Bundle.main.preferredLocalizations.first) {
        let parsed = Self.sections(Self.withoutComments(body))
        let english = language.map { $0.hasPrefix("en") } ?? true
        let asset = english ? nil : language.flatMap { translations?.language($0) }
        func localized(_ name: String) -> String? {
            guard let language, !english else { return Self.block(name, in: body) }
            return Self.block("\(name) \(language)", in: body)
                ?? language.split(separator: "-").first.flatMap { Self.block("\(name) \($0)", in: body) }
                ?? Self.block(name, in: body)
        }
        highlights = asset?.highlights.flatMap { $0.isEmpty ? nil : $0 }
            ?? Self.authoredHighlights(localized("aura-highlights")) ?? parsed.compactMap(Self.highlight)
        groups = (asset?.notes ?? localized("aura-notes")).map { Self.sections($0).map { Group(title: $0.heading, lines: $0.lines) } } ?? []
        new = []
        fixed = []
        for section in parsed {
            let heading = section.heading.lowercased()
            if Self.housekeeping.contains(heading) { continue }
            if heading.contains("fix") { fixed += section.lines } else { new += section.lines }
        }
    }

    private struct Section {
        let heading: String
        let lines: [String]
    }

    private static func authoredHighlights(_ block: String?) -> [Highlight]? {
        guard let data = block?.data(using: .utf8),
              let list = try? JSONDecoder().decode([Highlight].self, from: data),
              !list.isEmpty else { return nil }
        return list
    }

    /// The text inside a hidden `<!-- name … -->` block. The name must end its line, so "aura-notes" never
    /// matches "aura-notes ru".
    private static func block(_ name: String, in body: String) -> String? {
        var from = body.startIndex
        while let open = body.range(of: "<!-- \(name)", range: from..<body.endIndex) {
            from = open.upperBound
            guard open.upperBound < body.endIndex, body[open.upperBound].isNewline else { continue }
            guard let close = body.range(of: "-->", range: open.upperBound..<body.endIndex) else { return nil }
            return String(body[open.upperBound..<close.lowerBound])
        }
        return nil
    }

    /// The body without HTML comments, such as the hidden highlights block.
    public static func withoutComments(_ body: String) -> String {
        var text = body
        while let open = text.range(of: "<!--"),
              let close = text.range(of: "-->", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return text
    }

    /// Bullets under each `##`, a wrapped bullet joined back into one line.
    private static func sections(_ body: String) -> [Section] {
        var out: [Section] = []
        var heading: String?
        var lines: [String] = []
        var bullet: String?
        func flushBullet() {
            if let b = bullet { lines.append(plain(b)) }
            bullet = nil
        }
        func flushSection() {
            flushBullet()
            if let h = heading, !lines.isEmpty { out.append(Section(heading: h, lines: lines)) }
            lines = []
        }
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flushSection()
                heading = plain(String(line.dropFirst(3)))
            } else if line.hasPrefix("# ") {
                flushSection()
                heading = nil
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flushBullet()
                bullet = String(line.dropFirst(2))
            } else if line.isEmpty || line.hasPrefix("**") && bullet == nil {
                flushBullet()
            } else if bullet != nil {
                bullet! += " " + line
            }
        }
        flushSection()
        return out
    }

    private static func highlight(_ section: Section) -> Highlight? {
        let heading = section.heading.lowercased()
        if housekeeping.contains(heading) { return nil }
        guard let first = section.lines.first else { return nil }
        var title = section.heading
        if title.lowercased().hasPrefix("new: ") { title = String(title.dropFirst(5)) }
        let look = look(heading)
        return Highlight(symbol: look.symbol, tint: look.tint, title: title, detail: sentence(first))
    }

    /// The bullet's own words, shortened to what a row can hold.
    private static func sentence(_ line: String) -> String {
        guard line.count > 110 else { return line }
        if let stop = line.range(of: ". "), line.distance(from: line.startIndex, to: stop.lowerBound) >= 20,
           line.distance(from: line.startIndex, to: stop.lowerBound) <= 110 {
            return String(line[..<stop.upperBound]).trimmingCharacters(in: .whitespaces)
        }
        return String(line.prefix(107)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func look(_ heading: String) -> (symbol: String, tint: String) {
        let table: [(String, String, String)] = [
            ("fit", "figure.run", "8BC34A"), ("lift", "dumbbell.fill", "5BBF6A"), ("sleep", "moon.fill", "8C7BF0"),
            ("log", "list.bullet", "F08A3C"), ("goal", "flame.fill", "F08A3C"), ("biscuit", "face.smiling.inverse", "2FB8A6"),
            ("svea", "bubble.left.fill", "2FB8A6"), ("share", "square.and.arrow.up.fill", "5A8DEE"),
            ("shortcut", "bolt.fill", "E7B73C"), ("widget", "square.grid.2x2.fill", "5A8DEE"),
            ("today", "sun.max.fill", "4FB3F6"), ("trend", "chart.xyaxis.line", "4FB3F6"), ("chart", "chart.xyaxis.line", "4FB3F6"),
            ("score", "heart.fill", "F0627A"), ("heart", "heart.fill", "F0627A"), ("backup", "externaldrive.fill", "7A8FA6"),
            ("data", "externaldrive.fill", "7A8FA6"), ("app", "link", "FC6A3D"), ("connect", "link", "FC6A3D"),
            ("faster", "hare.fill", "E7B73C"), ("fix", "wrench.and.screwdriver.fill", "7A8FA6"),
            ("page", "rectangle.3.group.fill", "5A8DEE"), ("look", "paintpalette.fill", "D77BD0"),
            ("setting", "gearshape.fill", "7A8FA6")
        ]
        for (key, symbol, tint) in table where heading.contains(key) { return (symbol, tint) }
        return ("sparkles", "4FB3F6")
    }

    /// Markdown marks off, for text drawn as plain text.
    private static func plain(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        // [label](link) keeps the label.
        while let open = s.range(of: "["), let mid = s.range(of: "](", range: open.upperBound..<s.endIndex),
              let close = s.range(of: ")", range: mid.upperBound..<s.endIndex) {
            let label = String(s[open.upperBound..<mid.lowerBound])
            s.replaceSubrange(open.lowerBound..<close.upperBound, with: label)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
