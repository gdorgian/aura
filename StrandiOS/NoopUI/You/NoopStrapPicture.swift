import SwiftUI

/// A still picture of the band on the wrist, drawn in code from the You designs (round 3, 24 Dec 2026). It depends on
/// the model and the width alone, so it draws once and scrolls as a picture. Always shown beside the device's name.
struct NoopStrapPicture: View {
    enum Model: String, CaseIterable { case whoop4, whoop5, whoopMG, air }

    let model: Model
    let width: CGFloat
    /// A won weave in place of the band's own black; it colours the band and leaves the metal as it is.
    var weave: NoopStrapWeave?

    var body: some View {
        let model = model, weave = weave, small = width < 60
        Canvas { context, size in
            context.scaleBy(x: size.width / 246, y: size.width / 246)
            if model == .whoop5 {
                context.translateBy(x: 246, y: 0)
                context.scaleBy(x: -1, y: 1)
            }
            NoopStrapDrawing(model: model, small: small, dress: weave).draw(in: context)
        }
        .frame(width: width, height: width * 1.1)
        .accessibilityHidden(true)
    }
}

/// The weaves a band can be won in (`AuraPremium`). The raw value is the look's id.
enum NoopStrapWeave: String, CaseIterable {
    case tide = "strap-tide", ember = "strap-ember", aurora = "strap-aurora"

    /// The band from its lit edge to its shaded one.
    fileprivate var band: [UInt32] {
        switch self {
        case .tide: [0x2B5F88, 0x4C93BC, 0x2A6A9A, 0x174468, 0x0B2742, 0x245677]
        case .ember: [0x8E3A24, 0xC8623A, 0x9A3A22, 0x64201A, 0x361012, 0x83331F]
        case .aurora: [0x2C7A6C, 0x53BFA0, 0x2F8290, 0x3F4F9A, 0x4A2F7C, 0x7A4FA8]
        }
    }

    /// The inside of the band, in shade.
    fileprivate var back: [UInt32] {
        switch self {
        case .tide: [0x071524, 0x12304A, 0x1C4566, 0x0D2438, 0x1F4A6B, 0x112C44, 0x081828]
        case .ember: [0x1C0809, 0x431613, 0x5E2219, 0x2C0E0E, 0x642618, 0x3A1412, 0x1D0809]
        case .aurora: [0x0A1C22, 0x173F42, 0x23504F, 0x1A2444, 0x32285E, 0x241B46, 0x100C22]
        }
    }

    /// The bright thread of the weave, and the line woven along the band.
    fileprivate var thread: UInt32 {
        switch self {
        case .tide: 0xBFE8FF
        case .ember: 0xFFD9A0
        case .aurora: 0xD2FFE9
        }
    }
}

/// The band's shapes and colours in the designs' 246 × 270 space.
private struct NoopStrapDrawing {
    let model: NoopStrapPicture.Model
    /// On a row the threads are wider apart and everything is lighter, so the band still reads at 41 pt.
    let small: Bool
    let dress: NoopStrapWeave?

    private var old: Bool { model == .whoop4 }
    private var mg: Bool { model == .whoopMG }
    private var air: Bool { model == .air }

    func draw(in context: GraphicsContext) {
        let rear = Self.path(air
            ? "M151 38 Q115 -1 68 23 C-1 48 22 161 70 217 Q107 267 154 259 Q185 257 207 224 L183 217 Q155 230 130 201 C83 140 57 32 108 34Z"
            : "M177 30 Q93 -9 49 23 C2 56 9 185 67 237 Q98 268 155 257 L189 238 L163 209 L153 239 C83 190 44 43 125 23Z")
        let front = Self.path(air
            ? "M61 27 C100 5 124 56 156 125 C180 180 188 249 139 260 C172 263 196 249 210 225 C251 152 183 32 149 14 C129 2 85 10 61 27Z"
            : old ? "M55 20 C104 5 118 19 135 50 L149 142 C174 188 163 252 106 258 C155 269 234 248 231 175 L213 67 Q207 34 174 20 C119 -1 85 1 55 20Z"
            : "M55 20 C90 2 125 24 136 64 L159 154 C172 197 160 245 105 258 C160 270 226 240 227 177 L208 69 Q205 35 175 19 C123 -3 79 4 55 20Z")
        fill(rear, dress?.back ?? [0x0B0D0E, 0x222427, 0x33363A, 0x191B1D, 0x373A3D, 0x202225, 0x0C0E0F], .init(x: 0.1, y: 0.06), .init(x: 0.2, y: 1), context)
        stroke(rear, 0x717579, small ? 2 : 1.04, context)
        weave(rear, opacity: 0.57, context)
        if !air { seams(rear, context) }

        fill(front, bandColors, .init(x: 0.08, y: 0), .init(x: 0.55, y: 1), context)
        stroke(front, 0x8A8E90, small ? 2 : 1.08, context)
        weave(front, opacity: 1, context)
        if let dress { inlay(front, dress, context) }
        if air { loop(context) } else { clasp(context) }
    }

    /// The metal at the front of a WHOOP: the dark gap under it, the woven face, the nose and both rails.
    private func clasp(_ context: GraphicsContext) {
        let gap = Self.path(old ? "M128 85 Q138 139 145 184 Q146 198 162 193 L198 184 L189 112Z" : "M131 84 L151 174 Q151 187 166 182 L203 170 L188 122Z")
        context.fill(gap, with: .color(tone(0x090B0C)))
        stroke(gap, 0x292C2D, 2, context)

        let face = Self.path(old
            ? "M116 22 Q174 15 195 36 C211 51 228 115 236 168 Q238 183 224 184 L167 186 Q155 187 150 175 L114 46 Q111 29 116 22Z"
            : "M123 23 Q164 16 195 34 C204 40 222 94 231 151 Q234 167 224 170 L163 173 Q155 173 151 161 L119 47 Q116 32 123 23Z")
        fill(face, bandColors, .init(x: 0.08, y: 0), .init(x: 0.55, y: 1), context)
        stroke(face, 0x5C5E61, 1.8, context)
        weave(face, opacity: 1, context)

        let nose = Self.path(old ? "M159 147 L233 146 L236 169 Q238 183 224 184 L161 186 Q152 182 154 178Z" : "M161 139 L229 136 L232 154 Q234 168 224 170 L158 173 L154 165Z")
        fill(nose, mg ? [0x868688, 0xF3F2F1, 0xE3E2E0, 0xC7C5C6, 0x797879, 0x3F4144, 0x151619] : [0x686A6B, 0x414348, 0x333436, 0x232428, 0x1E1F22, 0x08090B, 0x282A2D],
             .init(x: 0.43, y: 0), .init(x: 0.47, y: 1), context)
        stroke(nose, 0x85878B, 1.1, context)
        stroke(Self.path(old ? "M165 148 L233 147 M170 185 L225 183" : "M163 140 L228 137 M172 172 L224 169"), mg ? 0xEFEEEE : 0xA0A1A1, 1, context)

        let rail = Self.path(old
            ? "M188 31 C199 28 206 42 211 54 C225 85 239 142 242 166 Q244 184 227 184 Q222 184 225 179 Q228 173 226 162 C217 110 203 51 187 35 Q185 32 188 31Z"
            : "M184 29 C193 26 201 35 206 48 C220 80 232 129 238 154 Q240 171 222 170 Q218 170 221 166 Q225 161 223 152 C210 82 194 43 183 33 Q181 30 184 29Z")
        fill(rail, mg ? [0xACAFB0, 0x7D7E81, 0xE7E7E4, 0xB7B8B8, 0xF0EEEB, 0x989A9D, 0x3E3D40] : [0x64666A, 0x313337, 0x4F5257, 0x252629, 0x505359, 0x232629, 0x111317],
             .init(x: 0.16, y: 0), .init(x: 0.82, y: 1), context)
        stroke(rail, mg ? 0xA1A2A3 : 0x25262A, 0.9, context)
        stroke(Self.path(old ? "M193 32 C205 32 228 96 240 163 Q242 173 238 178" : "M189 30 C203 30 225 100 236 153 Q238 162 231 167"), mg ? 0xF0F0EF : 0x95989B, 1.28, context)

        let side = Self.path(old
            ? "M116 23 C106 24 104 36 109 52 C125 99 133 132 144 171 C150 195 174 188 171 168 C163 122 148 64 132 35 Q126 21 116 23Z"
            : "M123 24 C114 25 112 34 117 50 Q140 110 149 160 C154 182 175 178 172 157 Q162 97 135 36 Q130 23 123 24Z")
        fill(side, sideColors, .zero, .init(x: 0.91, y: 0.23), context)
        stroke(side, mg ? 0xCCCCCF : 0x717478, 1.23, context)
        stroke(Self.path(old ? "M116 23 Q126 21 132 35 C148 64 163 122 171 168 Q173 185 158 186" : "M123 24 Q130 23 135 36 Q162 97 172 157 Q174 173 163 174"),
               mg ? 0xF6F5F2 : 0xA6A7A9, 1.45, context)
        guard mg else { return }
        let pad = Self.path("M145.7 129.5 C142.6 116 154.9 113.5 158.7 125.5 Q163.7 142 166.7 157 C168.6 169 156.5 171.2 153.5 160 Q150.3 145 145.7 129.5Z")
        fill(pad, [0x292E34, 0x51565A, 0x858888, 0xB9B9B7, 0xE6E4DF], .init(x: 0.2, y: 0.04), .init(x: 0.16, y: 0.99), context)
        context.fill(pad, with: .linearGradient(Gradient(stops: [
            .init(color: tone(0x151A20).opacity(0.73), location: 0), .init(color: tone(0x484B50).opacity(0.05), location: 0.48),
            .init(color: tone(0xE7E4DC).opacity(0.44), location: 0.93)]), startPoint: .init(x: 147, y: 145), endPoint: .init(x: 165, y: 140)))
    }

    /// The Air's sensor and the band's loop over it.
    private func loop(_ context: GraphicsContext) {
        context.fill(Self.path("M104 46 Q104 33 120 37 L134 70 L112 72Z"), with: .color(tone(0x0A0C0E)))
        let sensor = Self.path("M108 60 Q137 115 156 169 C160 182 176 179 172 165 Q158 120 125 55Z")
        context.fill(sensor, with: .linearGradient(Gradient(stops: [
            .init(color: tone(0x010305), location: 0), .init(color: tone(0x15191B), location: 0.43),
            .init(color: tone(0x25282B), location: 0.7), .init(color: tone(0x050607), location: 1)]),
            startPoint: .init(x: 140, y: 144), endPoint: .init(x: 156, y: 138)))
        stroke(sensor, 0x07090B, 1.7, context)
        stroke(Self.path("M112 66 Q140 121 157 167 C159 173 162 176 167 174"), 0x45474A, 1.1, context)
        let band = Self.path("M108 64 Q97 40 111 37 L161 24 Q178 21 183 45")
        context.stroke(band, with: .color(tone(0x050607)), style: StrokeStyle(lineWidth: 11, lineCap: .round))
        context.stroke(band, with: gradient(band, sideColors, .zero, .init(x: 0.91, y: 0.23)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        stroke(Self.path("M104 60 Q98 37 111 34 L160 21 Q172 19 178 28"), 0x969A99, 1.44, context)
    }

    /// Two fine lines woven along a won band, close to its lit edge.
    private func inlay(_ shape: Path, _ dress: NoopStrapWeave, _ context: GraphicsContext) {
        let line = Self.path(air ? "M80 18 C116 14 138 66 166 124 C190 180 196 238 160 262" : "M80 12 C112 14 126 26 140 62 M190 172 C196 212 178 246 128 262")
        var inside = context
        inside.clip(to: shape)
        inside.stroke(line, with: .color(tone(dress.thread).opacity(0.75)), style: StrokeStyle(lineWidth: small ? 3.4 : 2.2, dash: small ? [] : [3.2, 1.5]))
        inside.stroke(line.offsetBy(dx: -7, dy: 2), with: .color(tone(dress.thread).opacity(0.35)), style: StrokeStyle(lineWidth: small ? 2 : 1.2, dash: small ? [] : [3.2, 1.5]))
    }

    /// The shaded folds across the back of the band.
    private func seams(_ shape: Path, _ context: GraphicsContext) {
        var folds = Path()
        for step in 0..<10 {
            let y = CGFloat(21 + step * 21)
            folds.move(to: CGPoint(x: 0, y: y))
            folds.addQuadCurve(to: CGPoint(x: 189, y: y + 62), control: CGPoint(x: 60, y: y + 40))
        }
        var inside = context
        inside.clip(to: shape)
        inside.stroke(folds, with: .color(tone(0x030409).opacity(0.45)), lineWidth: old ? 11 : 13)
    }

    /// The threads: three slanted strokes in every 6 × 7 cell, laid across the band at its own angle.
    private func weave(_ shape: Path, opacity: Double, _ context: GraphicsContext) {
        let scale = (old ? 1.13 : air ? 0.88 : 1) * (small ? 1.88 : 1)
        let lay = CGAffineTransform(rotationAngle: (air ? -26 : -16) * .pi / 180).scaledBy(x: scale, y: scale)
        let box = shape.boundingRect.applying(lay.inverted())
        var dark = Path(), light = Path(), edge = Path()
        for row in Int((box.minY / 7).rounded(.down))...Int((box.maxY / 7).rounded(.up)) {
            for column in Int((box.minX / 6).rounded(.down))...Int((box.maxX / 6).rounded(.up)) {
                let x = CGFloat(column * 6), y = CGFloat(row * 7)
                func thread(_ path: inout Path, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
                    path.move(to: CGPoint(x: x + a, y: y + b).applying(lay))
                    path.addLine(to: CGPoint(x: x + c, y: y + d).applying(lay))
                }
                thread(&dark, 0.6, 2, 2.1, 0)
                thread(&dark, 3.55, 5.5, 5.05, 3.5)
                thread(&light, 0.5, 1.5, 2, 0.3)
                thread(&light, 3.6, 5, 5, 3.8)
                thread(&edge, 0.65, 3.4, 2, 2)
                thread(&edge, 3.65, 6.9, 5, 5.5)
            }
        }
        var inside = context
        inside.clip(to: shape)
        inside.stroke(dark, with: .color(tone(0x010204).opacity(0.8 * opacity)), style: StrokeStyle(lineWidth: 2.85 * scale, lineCap: .round))
        inside.stroke(light, with: .color(tone(dress?.thread ?? 0xEFF4FF).opacity((air ? 0.36 : 0.23) * opacity)), style: StrokeStyle(lineWidth: 1.55 * scale, lineCap: .round))
        inside.stroke(edge, with: .color(.white.opacity(0.1 * opacity)), lineWidth: scale)
    }

    // MARK: Colour

    private var bandColors: [UInt32] {
        if let dress { return dress.band }
        return air ? [0x37393A, 0x686866, 0x383A3F, 0x464849, 0x14171A, 0x323537]
            : old ? [0x2A2A2B, 0x36383A, 0x262728, 0x191B1D, 0x0E1012, 0x242526]
            : [0x24272A, 0x444649, 0x26292C, 0x1A1D21, 0x101317, 0x2C3033]
    }

    private var sideColors: [UInt32] {
        old ? [0x101116, 0x1F2021, 0x3D3F41, 0x242426, 0x101112]
            : mg ? [0x404349, 0x969699, 0xFEFDF9, 0xD1D1CF, 0x8F9094, 0x56585B]
            : [0x0E1114, 0x2D2E31, 0x44474B, 0x24262A, 0x101215]
    }

    /// The designs show the band 1.37 times lighter on a row and 1.18 times on its own page.
    private func tone(_ hex: UInt32) -> Color {
        let lift = small ? 1.37 : 1.18
        func part(_ shift: UInt32) -> Double { min(1, Double((hex >> shift) & 0xFF) / 255 * lift) }
        return Color(red: part(16), green: part(8), blue: part(0))
    }

    private func gradient(_ path: Path, _ colors: [UInt32], _ from: UnitPoint, _ to: UnitPoint) -> GraphicsContext.Shading {
        let box = path.boundingRect
        func point(_ unit: UnitPoint) -> CGPoint { CGPoint(x: box.minX + unit.x * box.width, y: box.minY + unit.y * box.height) }
        return .linearGradient(Gradient(colors: colors.map(tone)), startPoint: point(from), endPoint: point(to))
    }

    private func fill(_ path: Path, _ colors: [UInt32], _ from: UnitPoint, _ to: UnitPoint, _ context: GraphicsContext) {
        context.fill(path, with: gradient(path, colors, from, to))
    }

    private func stroke(_ path: Path, _ hex: UInt32, _ width: CGFloat, _ context: GraphicsContext) {
        context.stroke(path, with: .color(tone(hex)), lineWidth: width)
    }

    /// The designs' own path text: absolute M, L, Q, C and Z.
    private static func path(_ text: String) -> Path {
        var path = Path(), numbers: [CGFloat] = [], command: Character = "M", digits = ""
        func number() {
            if let value = Double(digits) { numbers.append(CGFloat(value)) }
            digits = ""
        }
        func finish() {
            number()
            let points = stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
            numbers = []
            switch (command, points.count) {
            case ("M", 1): path.move(to: points[0])
            case ("L", 1): path.addLine(to: points[0])
            case ("Q", 2): path.addQuadCurve(to: points[1], control: points[0])
            case ("C", 3): path.addCurve(to: points[2], control1: points[0], control2: points[1])
            default: break
            }
        }
        for character in text {
            if character.isLetter {
                finish()
                command = character
                if character == "Z" { path.closeSubpath() }
            } else if character == " " { number() } else { digits.append(character) }
        }
        finish()
        return path
    }
}
