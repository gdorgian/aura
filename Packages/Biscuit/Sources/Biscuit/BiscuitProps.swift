import CoreGraphics
import Foundation

/// What is around Biscuit in a moment, in the outfits' flat style and on the same 320-point artboard. Things
/// that touch it (snow, a blanket, a sweatband) are cut from its outline as drawn this frame, so they fit every
/// mood's shape and move with every breath.
struct BiscuitProps {
    /// The moment under way, how many seconds into it, and 0 to 1 as it leaves.
    var moment: BiscuitMoment?
    var t = 0.0
    var mix = 1.0
    /// What it keeps on between moments.
    var look: BiscuitLook?
    let coat: Double
    /// How much larger the eyes are drawn (`BiscuitFraming.eyeScale`), for what sits on them.
    var eyeScale = 1.0
    /// It has a hat on: snow does not bury it, and the ball bounces on top of it.
    var hatted = false

    enum Layer { case behind, front }

    // MARK: Drawing helpers

    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
        CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: CGFloat(min(1, max(0, alpha))))
    }
    /// A deeper shade of the coat, for a mouth.
    var coatDeep: CGColor {
        let bits = UInt32(coat)
        func c(_ shift: UInt32) -> CGFloat { CGFloat((bits >> shift) & 255) / 255 * 0.4 }
        return CGColor(red: c(16), green: c(8), blue: c(0), alpha: 1)
    }
    static func hash(_ i: Int, _ salt: Int = 0) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return x - floor(x)
    }
    func smooth(_ x: Double) -> Double { BiscuitMotion.smooth(x) }
    func ramp(_ a: Double, _ b: Double) -> Double { BiscuitMotion.ramp(t, a, b) }
    func hold(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { BiscuitMotion.hold(t, a, b, c, d) }

    /// A drop: round below, pointed above.
    static func drop(at p: CGPoint, size s: CGFloat, turn: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -s * 1.25))
        path.addCurve(to: CGPoint(x: 0, y: s * 0.85), control1: CGPoint(x: s * 0.35, y: -s * 0.45), control2: CGPoint(x: s * 1.25, y: s * 0.85))
        path.addCurve(to: CGPoint(x: 0, y: -s * 1.25), control1: CGPoint(x: -s * 1.25, y: s * 0.85), control2: CGPoint(x: -s * 0.35, y: -s * 0.45))
        path.closeSubpath()
        var m = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: turn)
        return path.copy(using: &m) ?? path
    }

    static func circle(_ p: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2), transform: nil)
    }

    static func fill(_ path: CGPath, _ color: CGColor, in cg: CGContext) {
        cg.addPath(path); cg.setFillColor(color); cg.fillPath()
    }
    static func stroke(_ path: CGPath, _ color: CGColor, _ width: CGFloat, in cg: CGContext) {
        cg.addPath(path); cg.setStrokeColor(color); cg.setLineWidth(width); cg.setLineCap(.round); cg.setLineJoin(.round); cg.strokePath()
    }
    static func gradient(_ colors: [CGColor], from a: CGPoint, to b: CGPoint, in cg: CGContext) {
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
        cg.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// The outline grown about its middle, for something that lies on top of it.
    static func grown(_ body: CGPath, _ by: CGFloat, lift: CGFloat = 0) -> CGPath {
        let b = body.boundingBoxOfPath
        guard b.width > 0, b.height > 0 else { return body }
        var m = CGAffineTransform(translationX: b.midX, y: b.midY - lift)
            .scaledBy(x: 1 + 2 * by / b.width, y: 1 + 2 * by / b.height).translatedBy(x: -b.midX, y: -b.midY)
        return body.copy(using: &m) ?? body
    }

    /// The part of `path` above a line that waves, `level` at its middle.
    static func above(_ path: CGPath, level: CGFloat, wave: CGFloat, waves: Int, in b: CGRect) -> CGPath {
        path.intersection(band(from: b.minY - 40, to: level, wave: wave, waves: waves, in: b))
    }

    static func band(from top: CGFloat, to level: CGFloat, wave: CGFloat, waves: Int, in b: CGRect) -> CGPath {
        let region = CGMutablePath()
        let x0 = b.minX - 20, x1 = b.maxX + 20, step = (x1 - x0) / CGFloat(waves)
        region.move(to: CGPoint(x: x0, y: top)); region.addLine(to: CGPoint(x: x1, y: top)); region.addLine(to: CGPoint(x: x1, y: level))
        for i in 0..<waves {
            let from = x1 - step * CGFloat(i)
            region.addQuadCurve(to: CGPoint(x: from - step, y: level),
                                control: CGPoint(x: from - step / 2, y: level + (i.isMultiple(of: 2) ? wave : -wave * 0.35)))
        }
        region.closeSubpath()
        return region
    }

    // MARK: The moments

    /// `body` is the outline as drawn, `tilt` the body's turn, both in artboard space.
    func draw(_ layer: Layer, body: CGPath, tilt: CGFloat, in cg: CGContext) {
        guard !body.isEmpty else { return }
        if let look, moment.map({ !look.yields(to: $0) }) ?? true { drawLook(look, layer, body, tilt, cg) }
        guard let moment, mix > 0 else { return }
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(CGFloat(mix))
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { cg.endTransparencyLayer() }
        switch (moment, layer) {
        case (.sip, .front): glass(body, shown: hold(0, 0.3, 1.6, 1.95), level: 0.72 - 0.34 * smooth((t - 0.7) / 0.8), sipping: true, cg)
        case (.drink, .front): glass(body, shown: hold(0, 0.4, 2.65, 3.05), level: 1 - 0.94 * smooth((t - 1.05) / 1.4), sipping: true, cg)
        case (.coffee, .front): coffee(body, cg)
        case (.splash, .front): splash(body, cg)
        case (.umbrella, .behind): rain(body, front: false, cg); openUmbrella(body, open: ramp(0.95, 1.2) + 0.12 * BiscuitMotion.ring(t, at: 1.12), pole: true, cg)
        case (.umbrella, .front): openUmbrella(body, open: ramp(0.95, 1.2) + 0.12 * BiscuitMotion.ring(t, at: 1.12), pole: false, cg); rain(body, front: true, cg)
        case (.cold, .front): coldBreath(body, cg)
        case (.wind, .behind): wind(front: false, cg)
        case (.wind, .front): wind(front: true, cg)
        case (.thunder, .behind): thunder(cg)
        case (.fog, .behind): fog(front: false, cg)
        case (.fog, .front): fog(front: true, cg)
        case (.clear, .behind): rainbow(body, cg)
        case (.party, .behind): confetti(front: false, cg)
        case (.party, .front): partyHat(body, tilt, cg); confetti(front: true, cg)
        case (.breathe, .front): air(body, cg)
        case (.comfort, .front): flush(body, hold(0.2, 0.8, 3.4, 4.2), cg); bigHeart(body, cg)
        case (.rain, .behind): rain(body, front: false, cg)
        case (.rain, .front): soaked(body, cg); rain(body, front: true, cg)
        case (.snow, .behind): snowfall(front: false, cg)
        case (.snow, .front): snowCap(body, cg); snowfall(front: true, cg)
        case (.heat, .behind): sun(cg, x: 78)
        case (.heat, .front): puddle(body, cg); shades(body, tilt, drop: 1 - ramp(0.5, 0.8), cg); fan(body, cg); sweat(body, strength: hold(0.9, 1.4, 4.2, 4.7), cg)
        case (.tucked, .front): blanket(body, cg)
        case (.ball, .behind) where t > 2.75, (.ball, .front) where t <= 2.75: drawBall(body, cg)
        case (.pant, .front): flush(body, 1 - 0.6 * ramp(5, 9), cg); band(body, tilt, cg); sweat(body, strength: hold(0, 0.2, 5, 7), cg)
        case (.proud, .front): rosette(body, tilt, cg)
        case (.purr, .front): hearts(body, cg)
        default: break
        }
    }

    // A tumbler set down beside it, with a straw while it drinks.
    func glass(_ body: CGPath, shown: Double, level: Double, sipping: Bool, _ cg: CGContext) {
        guard shown > 0 else { return }
        let b = body.boundingBoxOfPath
        let top = CGPoint(x: b.maxX + 12, y: b.maxY - 72)
        let h: CGFloat = 70, half: CGFloat = 27, foot: CGFloat = 20
        cg.saveGState()
        cg.setAlpha(CGFloat(shown))
        cg.translateBy(x: 26 * (1 - CGFloat(shown)), y: 0)
        if sipping {
        // The mouth on the straw, then the straw over it.
        let sip = CGPoint(x: b.midX + b.width * 0.11, y: b.midY + b.height * 0.21)
        Self.fill(CGPath(ellipseIn: CGRect(x: sip.x - 8, y: sip.y - 7, width: 15, height: 14), transform: nil), coatDeep, in: cg)
        let straw = CGMutablePath()
        straw.move(to: CGPoint(x: top.x - 6, y: top.y + h - 12))
        straw.addLine(to: CGPoint(x: top.x + 4, y: top.y - 30))
        straw.addQuadCurve(to: CGPoint(x: sip.x, y: sip.y), control: CGPoint(x: top.x - 14, y: top.y - 34))
        Self.stroke(straw, Self.rgb(0xF0957E), 9, in: cg)
        Self.stroke(straw, Self.rgb(0xFFD9C8, 0.9), 3, in: cg)
        }
        let glass = CGMutablePath()
        glass.move(to: CGPoint(x: top.x - half, y: top.y)); glass.addLine(to: CGPoint(x: top.x + half, y: top.y))
        glass.addLine(to: CGPoint(x: top.x + foot + 1, y: top.y + h - 8))
        glass.addQuadCurve(to: CGPoint(x: top.x + foot - 7, y: top.y + h), control: CGPoint(x: top.x + foot, y: top.y + h))
        glass.addLine(to: CGPoint(x: top.x - foot + 7, y: top.y + h))
        glass.addQuadCurve(to: CGPoint(x: top.x - foot - 1, y: top.y + h - 8), control: CGPoint(x: top.x - foot, y: top.y + h))
        glass.closeSubpath()
        Self.fill(glass, Self.rgb(0xDDF1FA, 0.3), in: cg)
        cg.saveGState()
        cg.addPath(glass); cg.clip()
        let surface = top.y + 10 + (h - 10) * CGFloat(1 - level)
        let slosh = sipping ? CGFloat(sin(t * 9) * 2) : 0
        let water = CGMutablePath()
        water.move(to: CGPoint(x: top.x - half, y: surface - slosh)); water.addLine(to: CGPoint(x: top.x + half, y: surface + slosh))
        water.addLine(to: CGPoint(x: top.x + half, y: top.y + h)); water.addLine(to: CGPoint(x: top.x - half, y: top.y + h))
        water.closeSubpath()
        cg.addPath(water); cg.clip()
        Self.gradient([Self.rgb(0x7CCBF2, 0.95), Self.rgb(0x3F93DC, 0.95)], from: CGPoint(x: 0, y: top.y + 8), to: CGPoint(x: 0, y: top.y + h), in: cg)
        cg.restoreGState()
        Self.stroke(glass, Self.rgb(0xF2FAFF, 0.85), 4, in: cg)
        let glint = CGMutablePath()
        glint.move(to: CGPoint(x: top.x + half - 11, y: top.y + 14)); glint.addLine(to: CGPoint(x: top.x + foot - 6, y: top.y + h - 22))
        Self.stroke(glint, Self.rgb(0xFFFFFF, 0.6), 4, in: cg)
        cg.restoreGState()
    }

    func rain(_ body: CGPath, front: Bool, _ cg: CGContext) {
        let roofed = moment == .umbrella
        let shown = roofed ? hold(0.05, 0.4, 2.6, 3.4) : hold(0.05, 0.6, 3.2, 3.9)
        let b = body.boundingBoxOfPath
        let roof = roofed && t > 1.1 ? Self.canopy(b, hatted) : nil
        for i in 0..<16 where i.isMultiple(of: 2) == front {
            let x = 34 + 252 * (Double(i) + 0.5 * Self.hash(i)) / 16
            let u = (x - Double(b.midX)) / (Double(b.width) / 2)
            // In front, drops stop where they meet it; behind, they fall past.
            let head = Double(b.midY) - Double(b.height) / 2 * (abs(u) < 1 ? sqrt(1 - u * u) : 0)
            var land = front && abs(u) < 0.95 ? head : Double(b.maxY) + 8
            if let roof, abs(x - Double(roof.midX)) < Double(roof.width) / 2 {
                let across = (x - Double(roof.midX)) / (Double(roof.width) / 2)
                land = Double(roof.maxY) - Double(roof.height) * sqrt(1 - across * across)
            }
            let run = (t * (1.5 + 0.4 * Self.hash(i, 2)) + Self.hash(i, 1)).truncatingRemainder(dividingBy: 1)
            let fall = min(1, run / 0.82)
            let top = roof == nil ? 6.0 : -56
            let y = top + (land - top) * fall * (0.35 + 0.65 * fall)
            if run < 0.82 {
                let streak = CGMutablePath()
                streak.move(to: CGPoint(x: x, y: y - 17)); streak.addLine(to: CGPoint(x: x - 1.5, y: y))
                Self.stroke(streak, Self.rgb(0xA9DBF7, shown * min(1, fall * 5) * (front ? 0.95 : 0.6)), front ? 5 : 4, in: cg)
            } else {
                // The splash: two beads thrown up from where it hit.
                let s = (run - 0.82) / 0.18
                for side in [-1.0, 1.0] {
                    let p = CGPoint(x: x + side * 11 * s, y: land - 13 * sin(.pi * s * 0.8))
                    Self.fill(Self.circle(p, 3.2 * (1 - 0.5 * s)), Self.rgb(0xCFEBFB, shown * (1 - s)), in: cg)
                }
            }
        }
        // Shaken off, all round.
        let shake = (t - 3.55) / 0.95
        guard front, moment == .rain, shake > 0, shake < 1.25 else { return }
        for i in 0..<14 {
            let start = Self.hash(i, 5) * 0.5
            let u = (shake - start) / 0.6
            guard u > 0, u < 1 else { continue }
            let angle = -.pi * (0.04 + 0.92 * (Double(i) + 0.5) / 14)
            let reach = 78 + 72 * u * (1.6 - 0.6 * u)
            let p = CGPoint(x: Double(b.midX) + cos(angle) * reach * 1.1, y: Double(b.midY) + sin(angle) * reach + 46 * u * u)
            Self.fill(Self.drop(at: p, size: 5.5 * (1 - 0.35 * u), turn: angle - .pi / 2), Self.rgb(0xBFE5FA, 1 - u * u), in: cg)
        }
    }

    // Two streaks of shine and beads running down: a wet coat.
    func soaked(_ body: CGPath, _ cg: CGContext) {
        let wet = BiscuitMotion(.rain, at: t).wet
        guard wet > 0 else { return }
        let b = body.boundingBoxOfPath
        cg.saveGState()
        cg.addPath(body); cg.clip()
        for (x, w, a) in [(-0.33, 7.0, 0.5), (-0.2, 4.0, 0.35)] {
            let shine = CGMutablePath()
            shine.move(to: CGPoint(x: b.midX + b.width * (x - 0.05), y: b.midY - b.height * 0.12))
            shine.addQuadCurve(to: CGPoint(x: b.midX + b.width * (x + 0.13), y: b.midY - b.height * 0.36),
                               control: CGPoint(x: b.midX + b.width * (x - 0.03), y: b.midY - b.height * 0.29))
            Self.stroke(shine, Self.rgb(0xFFFFFF, a * wet), w, in: cg)
        }
        for i in 0..<4 {
            let run = (t * 0.5 + Double(i) * 0.31).truncatingRemainder(dividingBy: 1)
            let x = [-0.42, 0.39, 0.0, 0.44][i]
            let p = CGPoint(x: b.midX + b.width * x, y: b.midY + b.height * (-0.12 + 0.5 * run * run))
            Self.fill(Self.drop(at: p, size: 6.5), Self.rgb(0xD5EEFB, 0.85 * wet * sin(.pi * run)), in: cg)
        }
        cg.restoreGState()
    }

    func snowfall(front: Bool, _ cg: CGContext) {
        let shown = hold(0.05, 0.6, 3.6, 4.4)
        for i in 0..<14 where i.isMultiple(of: 2) == front {
            let speed = 0.24 + 0.12 * Self.hash(i, 3)
            let run = (t * speed + Self.hash(i, 1)).truncatingRemainder(dividingBy: 1)
            let x = 26 + 268 * (Double(i) + 0.5) / 14 + 9 * sin(t * 1.7 + Double(i) * 2)
            let y = 4 + 248 * run
            // In front of the face they would hide the eyes; there they pass at the sides.
            if front, abs(x - 160) < 84, y > 74 { continue }
            Self.fill(Self.circle(CGPoint(x: x, y: y), front ? 6 : 4.4), Self.rgb(0xF4FAFF, shown * min(1, run * 8, (1 - run) * 6) * (front ? 0.95 : 0.6)), in: cg)
        }
    }

    func snowCap(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        let gone = (t - 4.33) / 0.7
        let depth = smooth((t - 0.8) / 2.6)
        if !hatted, gone <= 0, depth > 0.02 {
            let outer = Self.grown(body, 3 + 3 * depth, lift: 5 * depth)
            let line = b.minY + b.height * (0.05 + 0.17 * depth)
            let cap = Self.above(outer, level: line, wave: 11 * depth, waves: 7, in: b)
            cg.saveGState()
            cg.addPath(cap); cg.clip()
            Self.gradient([Self.rgb(0xFFFFFF), Self.rgb(0xF3F9FE), Self.rgb(0xB9D3E8)],
                          from: CGPoint(x: 0, y: b.minY - 8), to: CGPoint(x: 0, y: line + 9 * depth), in: cg)
            cg.restoreGState()
        }
        // The flake on its nose, that it goes cross-eyed over.
        let flake = hold(2.0, 2.35, 4.33, 4.4)
        if flake > 0 {
            let eye = CGPoint(x: b.midX, y: b.midY + b.height * 0.1)
            let from = 78 * (1 - ramp(1.7, 2.35))
            Self.fill(Self.circle(CGPoint(x: eye.x + 6 * sin(t * 3) * from / 78, y: eye.y - from), 9), Self.rgb(0xFFFFFF, flake), in: cg)
        }
        guard gone > 0, gone < 1 else { return }
        for i in 0..<11 {
            let angle = -.pi * (0.06 + 0.88 * (Double(i) + 0.5) / 11), out = 1.6 * gone - 0.6 * gone * gone
            guard !hatted else { break }
            let p = CGPoint(x: Double(b.midX) + cos(angle) * (56 + 74 * out), y: Double(b.minY) + 34 + sin(angle) * (30 + 46 * out) + 70 * gone * gone)
            Self.fill(Self.circle(p, (6 + 6 * Self.hash(i, 4)) * (1 - 0.5 * gone)), Self.rgb(0xF7FBFF, 1 - gone * gone), in: cg)
        }
    }

    func sun(_ cg: CGContext, x: CGFloat) {
        let up = hold(0, 0.8, (moment?.seconds ?? 0) - 1.2, (moment?.seconds ?? 0) - 0.4)
        guard up > 0 else { return }
        let c = CGPoint(x: x, y: 66 + 26 * (1 - up))
        cg.saveGState()
        cg.setAlpha(CGFloat(up))
        for i in 0..<8 {
            let a = Double(i) * .pi / 4 + t * 0.35
            let long = 38 + 3 * sin(t * 5 + Double(i))
            let ray = CGMutablePath()
            ray.move(to: CGPoint(x: c.x + cos(a) * 29, y: c.y + sin(a) * 29)); ray.addLine(to: CGPoint(x: c.x + cos(a) * long, y: c.y + sin(a) * long))
            Self.stroke(ray, Self.rgb(0xFFC95C), 6, in: cg)
        }
        Self.fill(Self.circle(c, 20), Self.rgb(0xFFC95C), in: cg)
        Self.fill(Self.circle(CGPoint(x: c.x - 4, y: c.y - 4), 11), Self.rgb(0xFFE19A), in: cg)
        cg.restoreGState()
    }

    /// Beads that swell on the brow, let go and run down.
    func sweat(_ body: CGPath, strength: Double, _ cg: CGContext) {
        guard strength > 0 else { return }
        let b = body.boundingBoxOfPath
        for (i, x) in [-0.4, 0.42].enumerated() {
            let run = (t * 0.55 + Double(i) * 0.45).truncatingRemainder(dividingBy: 1)
            let slide = max(0, (run - 0.35) / 0.65)
            let p = CGPoint(x: b.midX + b.width * (x + (x < 0 ? -0.05 : 0.05) * slide), y: b.midY + b.height * (-0.08 + 0.34 * slide * slide))
            Self.fill(Self.drop(at: p, size: 8.5 * min(1, run / 0.3)), Self.rgb(0xDDF3FD, 0.95 * strength * min(1, (1 - run) * 5)), in: cg)
        }
    }

    // A quilt pulled up over the lower half, with a turned-down hem.
    func blanket(_ body: CGPath, _ cg: CGContext) {
        let up = smooth((t - 0.15) / 0.85)
        guard up > 0 else { return }
        let b = body.boundingBoxOfPath
        let top = b.maxY - b.height * 0.40 * up
        let outer = Self.grown(body, 6)
        let o = outer.boundingBoxOfPath
        // Draped: it hangs straight from its widest point to the ground instead of tucking under.
        let drape = CGMutablePath()
        drape.addRoundedRect(in: CGRect(x: o.minX, y: o.midY, width: o.width, height: o.maxY - o.midY), cornerWidth: 26, cornerHeight: 26)
        let shape = outer.union(drape)
        let edge = CGMutablePath()
        edge.move(to: CGPoint(x: o.minX - 6, y: top - 2))
        edge.addQuadCurve(to: CGPoint(x: o.maxX + 6, y: top - 2), control: CGPoint(x: o.midX, y: top + 20))
        edge.addLine(to: CGPoint(x: o.maxX + 6, y: o.maxY + 6)); edge.addLine(to: CGPoint(x: o.minX - 6, y: o.maxY + 6))
        edge.closeSubpath()
        let quilt = shape.intersection(edge)
        cg.saveGState()
        cg.addPath(quilt); cg.clip()
        Self.gradient([Self.rgb(0x7C86C6), Self.rgb(0x59619E)], from: CGPoint(x: 0, y: top), to: CGPoint(x: 0, y: o.maxY), in: cg)
        // Small stars, sewn on.
        for (x, y, r) in [(-0.32, 0.66, 6.0), (-0.02, 0.8, 7.0), (0.3, 0.64, 6.0), (-0.2, 0.98, 4.5), (0.2, 0.96, 4.5)] {
            Self.fill(star(CGPoint(x: o.midX + o.width * x, y: top + (o.maxY - top) * y), r), Self.rgb(0xF6E3B0, 0.95), in: cg)
        }
        let hem = CGMutablePath()
        hem.move(to: CGPoint(x: o.minX - 6, y: top + 3))
        hem.addQuadCurve(to: CGPoint(x: o.maxX + 6, y: top + 3), control: CGPoint(x: o.midX, y: top + 25))
        Self.stroke(hem, Self.rgb(0xFBF6EA), 17, in: cg)
        let fold = CGMutablePath()
        fold.move(to: CGPoint(x: o.minX - 6, y: top + 13))
        fold.addQuadCurve(to: CGPoint(x: o.maxX + 6, y: top + 13), control: CGPoint(x: o.midX, y: top + 35))
        Self.stroke(fold, Self.rgb(0xD9CFBE), 2.5, in: cg)
        cg.restoreGState()
    }

    func star(_ c: CGPoint, _ r: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<8 {
            let a = Double(i) * .pi / 4 - .pi / 2, d = i.isMultiple(of: 2) ? r : r * 0.38
            let p = CGPoint(x: c.x + cos(a) * d, y: c.y + sin(a) * d)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    /// The ball's place: across from the middle, up from the head it bounces on, and how far it has turned.
    /// It drops in, is headed three times, then rolls off to the side.
    static func ball(at t: Double) -> (x: Double, up: Double, turn: Double, away: Double) {
        let beats = BiscuitMoment.ballBeats, sides = [-12.0, 14, -10, 16]
        let turn = t * 4.2
        if t < beats[0] {
            let u = t / beats[0]
            return (-34 + (sides[0] + 34) * u, 62 * (1 - u * u), turn, 0)
        }
        for i in 1..<beats.count where t < beats[i] {
            let u = (t - beats[i - 1]) / (beats[i] - beats[i - 1])
            return (sides[i - 1] + (sides[i] - sides[i - 1]) * u, 4 * 50 * u * (1 - u), turn, 0)
        }
        let u = (t - beats[3]) / 0.8
        return (sides[3] + 118 * u, 4 * 34 * u * (0.55 - u), turn, u)
    }

    func drawBall(_ body: CGPath, _ cg: CGContext) {
        let ball = Self.ball(at: t)
        let r: CGFloat = 23
        let alpha = min(1, t / 0.12) * (1 - smooth((ball.away - 0.8) / 0.4))
        guard alpha > 0 else { return }
        let b = body.boundingBoxOfPath
        let c = CGPoint(x: 160 + ball.x, y: Double(b.minY) - Double(r) + 5 - ball.up - (hatted ? 34 : 0))
        cg.saveGState()
        cg.setAlpha(CGFloat(alpha))
        cg.translateBy(x: c.x, y: c.y); cg.rotate(by: CGFloat(ball.turn))
        let disc = Self.circle(.zero, r)
        Self.fill(disc, Self.rgb(0xF4735E), in: cg)
        cg.addPath(disc); cg.clip()
        // A cream band round the middle with a star on it.
        Self.fill(CGPath(ellipseIn: CGRect(x: -r * 1.3, y: -r * 0.4, width: r * 2.6, height: r * 0.8), transform: nil), Self.rgb(0xFBF1DD), in: cg)
        Self.fill(star(.zero, 8), Self.rgb(0xF4735E), in: cg)
        cg.rotate(by: CGFloat(-ball.turn))
        // Lit from the same side as Biscuit.
        Self.stroke(Self.circle(CGPoint(x: -4, y: -4), r + 1), Self.rgb(0x7A2430, 0.28), 8, in: cg)
        Self.fill(Self.circle(CGPoint(x: -8, y: -10), 5), Self.rgb(0xFFFFFF, 0.6), in: cg)
        cg.restoreGState()
    }

    func flush(_ body: CGPath, _ strength: Double, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        for x in [-0.27, 0.27] {
            let c = CGPoint(x: b.midX + b.width * x, y: b.midY + b.height * 0.08)
            Self.fill(CGPath(ellipseIn: CGRect(x: c.x - 13, y: c.y - 7, width: 26, height: 14), transform: nil), Self.rgb(0xF07C78, 0.8 * strength), in: cg)
        }
    }

    // A towelling sweatband, following the head.
    func band(_ body: CGPath, _ tilt: CGFloat, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        let outer = Self.grown(body, 3)
        func arc(_ y: CGFloat) -> (CGPoint, CGPoint, CGPoint) {
            (CGPoint(x: b.minX - 8, y: b.minY + b.height * y + 12), CGPoint(x: b.maxX + 8, y: b.minY + b.height * y + 12), CGPoint(x: b.midX, y: b.minY + b.height * y - 14))
        }
        cg.saveGState()
        cg.addPath(outer); cg.clip()
        cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: tilt); cg.translateBy(x: -b.midX, y: -b.midY)
        for (y, width, color) in [(CGFloat(0.245), CGFloat(25), UInt32(0xFBF6EA)), (0.245, 8, 0xE0584F)] {
            let (from, to, control) = arc(y)
            let line = CGMutablePath()
            line.move(to: from); line.addQuadCurve(to: to, control: control)
            Self.stroke(line, Self.rgb(color), width, in: cg)
        }
        let (from, to, control) = arc(0.325)
        let under = CGMutablePath()
        under.move(to: from); under.addQuadCurve(to: to, control: control)
        Self.stroke(under, Self.rgb(0xC9BFAE, 0.8), 2.5, in: cg)
        cg.restoreGState()
    }

    func rosette(_ body: CGPath, _ tilt: CGFloat, _ cg: CGContext) {
        let pop = t < 1.35 ? 0 : 1 + 0.35 * BiscuitMotion.ring(t, at: 1.35, rate: 2.2, decay: 6) - max(0, 1 - (t - 1.35) / 0.1)
        guard pop > 0.02 else { return }
        let b = body.boundingBoxOfPath
        cg.saveGState()
        cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: tilt)
        cg.translateBy(x: -b.width * 0.25, y: b.height * 0.23); cg.scaleBy(x: pop, y: pop)
        for (x, turn) in [(-7.0, 0.22), (7.0, -0.22)] {
            cg.saveGState()
            cg.translateBy(x: x, y: 10); cg.rotate(by: turn)
            let tail = CGMutablePath()
            tail.addLines(between: [CGPoint(x: -7, y: 0), CGPoint(x: 7, y: 0), CGPoint(x: 7, y: 27), CGPoint(x: 0, y: 21), CGPoint(x: -7, y: 27)])
            tail.closeSubpath()
            Self.fill(tail, Self.rgb(0xC94F5B), in: cg)
            cg.restoreGState()
        }
        for i in 0..<10 {
            let a = Double(i) * .pi / 5
            Self.fill(Self.circle(CGPoint(x: cos(a) * 14, y: sin(a) * 14), 6.5), Self.rgb(0xE5656F), in: cg)
        }
        Self.fill(Self.circle(.zero, 14), Self.rgb(0xF3C65A), in: cg)
        Self.fill(Self.circle(CGPoint(x: -1.5, y: -1.5), 10.5), Self.rgb(0xFFDF8E), in: cg)
        Self.fill(star(.zero, 8.5), Self.rgb(0xC98A22), in: cg)
        cg.restoreGState()
        // One glint as it lands.
        let g = hold(1.45, 1.6, 1.65, 2.0)
        if g > 0 {
            Self.fill(star(CGPoint(x: b.midX - b.width * 0.25 + 19, y: b.midY + b.height * 0.23 - 12), 11 * g), Self.rgb(0xFFF7DE, g), in: cg)
        }
    }

    func hearts(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        for i in 0..<3 {
            let run = (t * 0.62 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
            // None of them pops up half way through its rise as the stroking starts.
            guard t * 0.62 >= run - 0.05 else { continue }
            let side = [-1.0, 1, 0.25][i]
            let p = CGPoint(x: Double(b.midX) + side * 56 + 7 * sin(run * 7 + Double(i)), y: Double(b.minY) + 8 - 58 * run)
            let s = 8.5 * min(1, run / 0.18) * (i == 2 ? 0.8 : 1)
            var m = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: 0.2 * side)
            if let placed = Self.heart(s).copy(using: &m) { Self.fill(placed, Self.rgb(0xF58A92, min(1, (1 - run) * 2.6)), in: cg) }
        }
    }
}
