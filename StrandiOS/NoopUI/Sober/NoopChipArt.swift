#if os(iOS)
import CoreGraphics
import CoreText
import Foundation
import StrandAnalytics
import StrandDesign

// MARK: - What is struck into a chip (25 Dec 2026)

extension NoopChipBand {
    nonisolated init(_ chip: SoberChip) { self.init(lines: chip.lines, years: chip.years) }
}

/// The two data pictures of a chip that the medal shader reads (`MedalStudio.metal`): red is metal, green brightness,
/// blue relief. Everything is drawn here, so a chip has its own lines, its own words in the app's language, and the
/// wearer's own on the back.
nonisolated enum NoopChipArt {
    /// What a chip shows at a size: at 56 pt and under only the number and its days, and under 140 pt a larger unit.
    enum Detail { case small, middle, whole
        init(_ size: CGFloat) { self = size <= 60 ? .small : size < 140 ? .middle : .whole }
    }

    private static let half: CGFloat = 512
    /// Struck metal, brightest, quiet, and the bare enamel under it.
    private enum Tone { case metal, bright, quiet, field
        var rgb: (CGFloat, CGFloat, CGFloat) {
            switch self { case .metal: (255, 157, 228); case .bright: (255, 214, 247); case .quiet: (174, 123, 147); case .field: (0, 128, 0) }
        }
    }

    private static func ink(_ tone: Tone, _ g: CGContext) {
        let c = tone.rgb
        g.setFillColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        g.setStrokeColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
    }

    private static func circle(_ r: CGFloat, at c: CGPoint = .zero) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

    /// `turn` from the top, clockwise, at `r`.
    private static func on(_ turn: Double, _ r: CGFloat) -> CGPoint {
        CGPoint(x: r * sin(turn * 2 * .pi), y: r * cos(turn * 2 * .pi))
    }

    /// The front. Not `closed`, a year's ring still lacks its last days, for the moment that closes it.
    static func front(_ chip: SoberChip, detail: Detail = .whole, closed: Bool = true, language: String? = nil) -> CGImage? {
        AuraMedalArt.compose(nil) { g in
            band(NoopChipBand(chip), upTo: closed ? 1 : NoopChipBand.open, g)
            let number = NoopChipText.figure(chip), digits = CGFloat(number.count)
            guard detail != .small else {
                ink(.metal, g)
                AuraMedalArt.text(number, at: 0, size: [600, 500, 390][min(3, number.count) - 1], serif: true, width: 560, in: g)
                return
            }
            emblem(at: 245, r: 26, g)
            ink(.metal, g)
            AuraMedalArt.text(number, at: -18, size: min(377, 975 / digits), serif: true, in: g)
            let unit = NoopChipText.unit(chip, language: language), whole = detail == .whole
            AuraMedalArt.caps(unit, at: whole ? 185 : 196, size: small(whole ? 42 : 62), spacing: whole ? 13 : 8, in: g)
            if whole { flourish(at: -258, g) }
        }
    }

    /// A small label's size. Letters without capitals stand lower, so they are set larger.
    static func small(_ size: CGFloat) -> CGFloat { String.noopHasCaps ? size : size * 1.3 }

    /// Aura's open ring with its light in the gap.
    private static func emblem(at y: CGFloat, r: CGFloat, _ g: CGContext) {
        ink(.metal, g)
        g.setLineWidth(r * 0.24)
        g.setLineCap(.round)
        g.addArc(center: CGPoint(x: 0, y: y), radius: r, startAngle: .pi / 2 - 0.5, endAngle: .pi / 2 + 0.5, clockwise: true)
        g.strokePath()
        ink(.bright, g)
        g.fillEllipse(in: circle(r * 0.165, at: CGPoint(x: 0, y: y + r * 1.06)))
    }

    /// A star between two short lines.
    private static func flourish(at y: CGFloat, wide: CGFloat = 76, _ g: CGContext) {
        ink(.quiet, g)
        g.setLineWidth(1.9)
        for x: CGFloat in [-1, 1] {
            g.move(to: CGPoint(x: x * wide * 0.43, y: y))
            g.addLine(to: CGPoint(x: x * wide, y: y))
        }
        g.strokePath()
        ink(.metal, g)
        g.move(to: CGPoint(x: 0, y: y + 16))
        for (dx, dy): (CGFloat, CGFloat) in [(12, 0), (0, -16), (-12, 0), (0, 16)] {
            g.addQuadCurve(to: CGPoint(x: dx, y: y + dy), control: CGPoint(x: 0, y: y))
        }
        g.fillPath()
    }

    /// The ring of days: its two edges, the braid it is cut in while the lines are few, the lines, and the years' stones.
    private static func band(_ band: NoopChipBand, upTo: Double, _ g: CGContext) {
        let inner = CGFloat(NoopChipBand.chip.lowerBound) * half, outer = CGFloat(NoopChipBand.chip.upperBound) * half
        ink(.quiet, g)
        g.setLineWidth(2)
        g.strokeEllipse(in: circle(403))
        g.setLineWidth(1.4)
        g.strokeEllipse(in: circle(333))
        ink(.metal, g)
        g.setLineWidth(4)
        g.addArc(center: .zero, radius: inner * NoopChipBand.circle, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * upTo, clockwise: true)
        g.strokePath()

        let width: CGFloat = switch band.lines { case ...7: 17; case ...14: 13; case ...30: 10; case ...60: 7.5; case ...90: 6; case ...200: 4.4; default: 3 }
        if band.lines <= 60 { braid(band, width, (inner + outer) / 2, g) }
        for i in 0..<band.lines where band.turn(i) <= upTo {
            let from = band.isTall(i) ? inner : inner + (outer - inner) * NoopChipBand.short
            line(at: band.turn(i), from: from, to: outer, width: width, g)
        }
        for (i, ten) in band.stones.enumerated() {
            stone(at: on(band.stoneTurn(i), inner * NoopChipBand.circle - (ten ? 6 : 1)), r: ten ? 26 : 16, g)
        }
    }

    /// Two fine threads crossing, cut clear around each line so that nothing else there can be counted.
    private static func braid(_ band: NoopChipBand, _ width: CGFloat, _ middle: CGFloat, _ g: CGContext) {
        // A multiple of the lines, so the threads cross at each of them.
        let waves = band.lines > 14 ? 60.0 : 84.0
        ink(.quiet, g)
        g.setLineWidth(1.7)
        for side: CGFloat in [-1, 1] {
            let steps = 1_440
            for s in 0...steps {
                let turn = Double(s) / Double(steps)
                let p = on(turn, middle + side * 9.5 * sin(turn * waves * .pi))
                if s == 0 { g.move(to: p) } else { g.addLine(to: p) }
            }
            g.strokePath()
        }
        ink(.field, g)
        g.setLineWidth(width + 16)
        g.setLineCap(.butt)
        for i in 0..<band.lines {
            g.move(to: on(band.turn(i), middle - 16))
            g.addLine(to: on(band.turn(i), middle + 16))
        }
        g.strokePath()
    }

    /// One day: a bar with two faces, the left one toward the light.
    private static func line(at turn: Double, from: CGFloat, to: CGFloat, width: CGFloat, _ g: CGContext) {
        g.saveGState()
        g.rotate(by: -turn * 2 * .pi)
        ink(.metal, g)
        if width > 5 {
            // Drawn to a point at both ends, like the marker on a watch.
            let tip = width * 0.55
            g.move(to: CGPoint(x: 0, y: from - 2))
            for p in [CGPoint(x: width / 2, y: from + tip), .init(x: width / 2, y: to - tip), .init(x: 0, y: to + 2),
                      .init(x: -width / 2, y: to - tip), .init(x: -width / 2, y: from + tip)] { g.addLine(to: p) }
            g.fillPath()
            ink(.bright, g)
            g.fill(CGRect(x: -width * 0.36, y: from + tip, width: width * 0.36, height: to - from - 2 * tip))
        } else {
            g.fill(CGRect(x: -width / 2, y: from, width: width, height: to - from))
        }
        g.restoreGState()
    }

    /// A year's stone: a round one of light enamel in a setting of the chip's metal.
    private static func stone(at c: CGPoint, r: CGFloat, _ g: CGContext) {
        ink(.field, g)
        g.fillEllipse(in: circle(r + 3.5, at: c))
        ink(.bright, g)
        g.fillEllipse(in: circle(r, at: c))
        // Set low, domed toward the light.
        g.setFillColor(red: 0, green: 1, blue: 0.35, alpha: 1)
        g.fillEllipse(in: circle(r * 0.74, at: c))
        g.setFillColor(red: 0.4, green: 1, blue: 0.7, alpha: 1)
        g.fillEllipse(in: circle(r * 0.52, at: CGPoint(x: c.x - r * 0.08, y: c.y + r * 0.08)))
        g.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        g.fillEllipse(in: circle(r * 0.24, at: CGPoint(x: c.x - r * 0.2, y: c.y + r * 0.22)))
    }

    // MARK: The back

    /// The back, engraved in the chip's own metal: the wearer's reason with the date under it, or the milestone when no
    /// reason is given, and the second date after a start again.
    static func back(_ chip: SoberChip, _ back: NoopChipBack) -> CGImage? {
        AuraMedalArt.compose(nil) { g in
            ink(.quiet, g)
            g.setLineWidth(2)
            g.strokeEllipse(in: circle(409))
            g.strokeEllipse(in: circle(365))
            braid(NoopChipBand(lines: 0, years: 0), 0, 387, g)
            emblem(at: 290, r: 21, g)
            ink(.metal, g)
            AuraMedalArt.text("AURA", at: -243, size: 21, spacing: 7, in: g)

            func label(_ words: String, at y: CGFloat, size: CGFloat) {
                if back.language == nil {
                    AuraMedalArt.caps(words, at: y, size: small(size), spacing: 6, in: g)
                } else { line(words, at: y, size: size) }
            }
            func line(_ words: String, at y: CGFloat, size: CGFloat, serif: Bool = false) {
                AuraMedalArt.text(words, at: y, size: size, serif: serif, width: chord(y, size), in: g)
            }
            let bundle = NoopChipText.bundle(back.language), locale = NoopChipText.locale(back.language)
            let earned = String(localized: "Earned", bundle: bundle, locale: locale), date = NoopChipText.date(back.earned, language: back.language)
            let again = back.again.map { String(localized: "and \(NoopChipText.date($0, language: back.language))", bundle: bundle, locale: locale) }
            if let reason = back.reason.map(Reason.init), !reason.isEmpty {
                let up: CGFloat = again == nil ? 0 : 26
                engrave(reason.set(from: -205, to: 128 - up), g)
                flourish(at: up - 158, wide: 92, g)
                label(earned, at: 205 - up, size: 23)
                line(date, at: 252 - up, size: 42)
                if let again { line(again, at: 276, size: 33) }
            } else {
                line(NoopChipText.name(chip), at: -78, size: 118, serif: true)
                flourish(at: -12, wide: 110, g)
                label(earned, at: 88, size: 27)
                line(date, at: 146, size: 54)
                if let again { line(again, at: 214, size: 42) }
            }
        }
    }

    /// How wide a line of this size may be `y` from the middle of the round field.
    private static func chord(_ y: CGFloat, _ size: CGFloat) -> CGFloat {
        let reach = abs(y) + size * 0.4
        return 2 * sqrt(max(400, 342 * 342 - reach * reach))
    }

    /// The wearer's words, cut into the metal. An emoji has colours of its own, so its dark parts are cut deep and its
    /// light ones barely.
    private static func engrave(_ lines: [Reason.Line], _ g: CGContext) {
        let side = Int(half) * 2, info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let words = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info),
              let bytes = words.data?.assumingMemoryBound(to: UInt8.self) else { return }
        words.translateBy(x: half, y: half)
        words.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for line in lines {
            words.textMatrix = .identity
            words.textPosition = CGPoint(x: -line.ink.midX, y: -line.y - line.size * 0.35)
            CTLineDraw(line.words, words)
        }
        let metal = Tone.metal.rgb
        for i in stride(from: 0, to: side * side * 4, by: 4) where bytes[i + 3] > 0 {
            let light = 0.30 * CGFloat(bytes[i]) + 0.59 * CGFloat(bytes[i + 1]) + 0.11 * CGFloat(bytes[i + 2])
            let deep = max(0, CGFloat(bytes[i + 3]) - 0.8 * light) / 255
            bytes[i] = UInt8(metal.0 * deep)
            bytes[i + 1] = UInt8(metal.1 * deep)
            bytes[i + 2] = UInt8(metal.2 * deep)
            bytes[i + 3] = UInt8(255 * deep)
        }
        if let image = words.makeImage() { g.draw(image, in: circle(half)) }
    }

    /// The reason, set in lines on the round field as large as it fits.
    struct Reason {
        struct Line {
            let words: CTLine
            let text: String
            let ink: CGRect
            /// The middle of the line, down from the middle of the field.
            let y: CGFloat
            let size: CGFloat
        }

        private let text: String
        /// From the largest to the smallest that can be read in the hand.
        static let sizes: [CGFloat] = [92, 82, 73, 65, 58, 52, 47, 42, 38]
        private static let leading: CGFloat = 1.26

        /// Line breaks are the wearer's; empty lines and spaces at the ends are not kept.
        init(_ reason: String) {
            text = reason.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }

        var isEmpty: Bool { text.isEmpty }

        /// Lines between `from` and `to`, down from the middle. With the wearer's own breaks unless they make it small, else
        /// running on; what is too long even at the smallest size ends at a word with "…".
        func set(from: CGFloat, to: CGFloat) -> [Line] {
            let flat = text.replacingOccurrences(of: "\n", with: " ")
            let own = text == flat ? [] : Self.sizes.filter { $0 >= 47 }.map { (text, $0) }
            for (words, size) in own + Self.sizes.map({ (flat, $0) }) {
                if let lines = fill(words, size, from, to, cut: false) { return lines }
            }
            return fill(flat, Self.sizes[Self.sizes.count - 1], from, to, cut: true) ?? []
        }

        private func typeset(_ words: String, _ size: CGFloat) -> NSAttributedString {
            NSAttributedString(string: words, attributes: [
                .font: CTFontCreateWithName(NoopSpecType.Face.outfitMedium as CFString, size, nil),
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
        }

        /// The fewest lines that hold all of `words`, about the middle of the room. Nil when they do not fit, unless `cut`.
        private func fill(_ words: String, _ size: CGFloat, _ from: CGFloat, _ to: CGFloat, cut: Bool) -> [Line]? {
            let step = size * Self.leading, most = max(1, Int((to - from) / step)), all = typeset(words, size)
            let setter = CTTypesetterCreateWithAttributedString(all), whole = all.string as NSString
            for count in 1...most {
                let top = (from + to) / 2 - CGFloat(count - 1) * step / 2
                var lines: [Line] = [], at = 0
                for i in 0..<count where at < whole.length {
                    let y = top + CGFloat(i) * step, width = NoopChipArt.chord(y, size)
                    var length = CTTypesetterSuggestLineBreak(setter, at, Double(width))
                    let own = whole.range(of: "\n", range: NSRange(location: at, length: min(length, whole.length - at)))
                    if own.location != NSNotFound { length = own.location + 1 - at }
                    // A long word is not broken while a smaller size may still hold it.
                    if !cut, Self.splits(whole, at + length) { at = 0; break }
                    var piece = whole.substring(with: NSRange(location: at, length: length)).trimmingCharacters(in: .whitespacesAndNewlines)
                    at += length
                    if cut, i == most - 1, at < whole.length {
                        while !piece.isEmpty, CTLineGetTypographicBounds(CTLineCreateWithAttributedString(typeset(piece + "…", size)), nil, nil, nil) > Double(width) {
                            // Back to the word before, or by one sign where there are no words.
                            piece = piece.lastIndex(of: " ").map { String(piece[..<$0]) } ?? String(piece.dropLast())
                        }
                        piece = piece.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",;:.–—-"))) + "…"
                    }
                    let line = CTLineCreateWithAttributedString(typeset(piece, size))
                    lines.append(Line(words: line, text: piece, ink: CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), y: y, size: size))
                }
                if at >= whole.length || (cut && count == most) { return lines }
            }
            return nil
        }

        /// A break inside a word of a script that writes words apart.
        private static func splits(_ s: NSString, _ i: Int) -> Bool {
            guard i > 0, i < s.length, let a = Unicode.Scalar(s.character(at: i - 1)), let b = Unicode.Scalar(s.character(at: i)) else { return false }
            func apart(_ u: Unicode.Scalar) -> Bool {
                CharacterSet.whitespacesAndNewlines.contains(u) || "-–—/".unicodeScalars.contains(u) || 0x0E00...0x0EFF ~= u.value || u.value >= 0x2E80
            }
            return !apart(a) && !apart(b)
        }
    }
}
#endif
