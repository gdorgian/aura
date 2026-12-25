import CoreGraphics
import Foundation

// The weather's props, the cups, and what Biscuit keeps on between moments (`BiscuitLook`).
extension BiscuitProps {
    func drawLook(_ look: BiscuitLook, _ layer: Layer, _ body: CGPath, _ tilt: CGFloat, _ cg: CGContext) {
        cg.saveGState()
        defer { cg.restoreGState() }
        var settled = self
        settled.moment = nil
        switch (look, layer) {
        case (.umbrella, .behind): openUmbrella(body, open: 1, pole: true, cg)
        case (.umbrella, .front): openUmbrella(body, open: 1, pole: false, cg)
        case (.umbrellaReady, .front): foldedUmbrella(body, cg)
        case (.shades, .front): shades(body, tilt, drop: 0, cg)
        case (.sweatband, .front): band(body, tilt, cg)
        case (.rosette, .front): settled.t = BiscuitMoment.proud.seconds; settled.rosette(body, tilt, cg)
        case (.glass, .front): settled.t = 0; settled.glass(body, shown: 1, level: 0.04, sipping: false, cg)
        case (.fresh, .front): shine(body, cg)
        default: break
        }
    }

    // MARK: Umbrella

    /// Where the open canopy hangs over a body of this size.
    static func canopy(_ b: CGRect, _ hatted: Bool) -> CGRect {
        CGRect(x: b.midX - 78, y: b.minY - 62 - (hatted ? 40 : 0), width: 184, height: 66)
    }

    func openUmbrella(_ body: CGPath, open: Double, pole: Bool, _ cg: CGContext) {
        guard open > 0.02 else { return }
        let b = body.boundingBoxOfPath, c = Self.canopy(b, hatted), k = CGFloat(open)
        let foot = CGPoint(x: b.maxX + 5, y: b.midY + b.height * 0.2)
        if pole {
            let stick = CGMutablePath()
            stick.move(to: CGPoint(x: c.midX + 2, y: c.minY + 8)); stick.addLine(to: foot)
            Self.stroke(stick, Self.rgb(0xF2E6CF), 7, in: cg)
            return
        }
        // The hook in front of it, as if held.
        let hook = CGMutablePath()
        hook.move(to: CGPoint(x: foot.x - 2, y: foot.y - 12)); hook.addLine(to: foot)
        hook.addQuadCurve(to: CGPoint(x: foot.x + 15, y: foot.y + 2), control: CGPoint(x: foot.x + 7, y: foot.y + 20))
        Self.stroke(hook, Self.rgb(0xF2E6CF), 7, in: cg)
        cg.saveGState()
        cg.translateBy(x: c.midX, y: c.maxY); cg.rotate(by: 0.1); cg.scaleBy(x: 0.25 + 0.75 * k, y: 1.25 - 0.25 * k)
        let w = c.width / 2, h = c.height
        let dome = CGMutablePath()
        dome.move(to: CGPoint(x: -w, y: 0))
        dome.addCurve(to: CGPoint(x: 0, y: -h), control1: CGPoint(x: -w * 0.96, y: -h * 0.66), control2: CGPoint(x: -w * 0.52, y: -h))
        dome.addCurve(to: CGPoint(x: w, y: 0), control1: CGPoint(x: w * 0.52, y: -h), control2: CGPoint(x: w * 0.96, y: -h * 0.66))
        let step = w * 2 / 4
        for i in 0..<4 {
            let from = w - step * CGFloat(i)
            dome.addQuadCurve(to: CGPoint(x: from - step, y: 0), control: CGPoint(x: from - step / 2, y: -15))
        }
        dome.closeSubpath()
        Self.fill(dome, Self.rgb(0xEE6A5B), in: cg)
        cg.saveGState()
        cg.addPath(dome); cg.clip()
        // Two lighter panels, and shade along the hem.
        for side in [CGFloat(-1), 1] {
            let panel = CGMutablePath()
            panel.move(to: CGPoint(x: 0, y: -h))
            panel.addQuadCurve(to: CGPoint(x: side * w * 0.5, y: 4), control: CGPoint(x: side * w * 0.36, y: -h * 0.7))
            panel.addLine(to: CGPoint(x: 0, y: 4))
            panel.closeSubpath()
            Self.fill(panel, Self.rgb(side < 0 ? 0xFFD98F : 0xF9C36C), in: cg)
        }
        cg.restoreGState()
        Self.fill(Self.circle(CGPoint(x: 0, y: -h - 3), 6), Self.rgb(0xF2E6CF), in: cg)
        cg.restoreGState()
    }

    /// Folded, its tip on the ground, leaning on its side.
    private func foldedUmbrella(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        cg.translateBy(x: b.maxX + 26, y: b.maxY + 1); cg.rotate(by: -0.2)
        let stick = CGMutablePath()
        stick.move(to: .zero); stick.addLine(to: CGPoint(x: 0, y: -106))
        stick.addQuadCurve(to: CGPoint(x: 18, y: -106), control: CGPoint(x: 9, y: -126))
        Self.stroke(stick, Self.rgb(0xF2E6CF), 8, in: cg)
        let cloth = CGMutablePath()
        cloth.move(to: CGPoint(x: 0, y: -4))
        cloth.addQuadCurve(to: CGPoint(x: 17, y: -78), control: CGPoint(x: 20, y: -34))
        cloth.addQuadCurve(to: CGPoint(x: -17, y: -78), control: CGPoint(x: 0, y: -92))
        cloth.addQuadCurve(to: CGPoint(x: 0, y: -4), control: CGPoint(x: -20, y: -34))
        cloth.closeSubpath()
        Self.fill(cloth, Self.rgb(0xEE6A5B), in: cg)
        cg.addPath(cloth); cg.clip()
        Self.stroke({ let p = CGMutablePath(); p.move(to: CGPoint(x: 4, y: 0)); p.addLine(to: CGPoint(x: 7, y: -92)); return p }(), Self.rgb(0xFFD08A), 8, in: cg)
        Self.stroke({ let p = CGMutablePath(); p.move(to: CGPoint(x: -24, y: -46)); p.addLine(to: CGPoint(x: 24, y: -40)); return p }(), Self.rgb(0xB8433D), 6, in: cg)
    }

    // MARK: Cold, wind, thunder, fog, sun

    /// Its breath, three times, in the cold air.
    func coldBreath(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        for start in [0.35, 1.55, 2.75] {
            let u = (t - start) / 1.35
            guard u > 0, u < 1 else { continue }
            for (dx, dy, r) in [(0.0, 0.0, 13.0), (17, -7, 11), (15, 9, 9), (31, 1, 7)] {
                let p = CGPoint(x: b.minX + 14 - 44 * u - dx * (0.5 + 0.8 * u), y: b.midY + 22 + dy * (0.6 + u) - 20 * u)
                Self.fill(Self.circle(p, r * (0.55 + 0.75 * u)), Self.rgb(0xF2F8FF, 0.85 * sin(.pi * min(1, u * 1.05 + 0.05))), in: cg)
            }
        }
        // Frost in the air.
        for (i, spot) in [CGPoint(x: 62, y: 74), CGPoint(x: 258, y: 96), CGPoint(x: 246, y: 40)].enumerated() {
            let glint = pow(max(0, sin(t * 2.1 + Double(i) * 2.1)), 2) * hold(0.1, 0.5, 3.6, 4.4)
            Self.fill(star(spot, 5 + 8 * glint), Self.rgb(0xDDF0FF, glint), in: cg)
        }
    }

    func wind(front: Bool, _ cg: CGContext) {
        let gust = hold(0.05, 0.5, 3.4, 4.2)
        for (i, row) in [(y: 38.0, long: 84.0, speed: 0.62), (y: 82, long: 66, speed: 0.8), (y: 150, long: 90, speed: 0.7), (y: 206, long: 70, speed: 0.9)].enumerated() where i.isMultiple(of: 2) != front {
            let run = (t * row.speed + Double(i) * 0.37).truncatingRemainder(dividingBy: 1)
            let head = 70 + 220 * run
            let line = CGMutablePath()
            line.move(to: CGPoint(x: head - row.long, y: row.y))
            line.addLine(to: CGPoint(x: head, y: row.y))
            // Ends in a curl.
            line.addCurve(to: CGPoint(x: head + 2, y: row.y - 20), control1: CGPoint(x: head + 22, y: row.y), control2: CGPoint(x: head + 20, y: row.y - 24))
            Self.stroke(line, Self.rgb(0xDCEBF5, gust * sin(.pi * run) * 0.95), 6, in: cg)
        }
        guard front else { return }
        for i in 0..<2 {
            let run = (t * 0.5 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
            cg.saveGState()
            cg.translateBy(x: 10 + 300 * run, y: 60 + Double(i) * 84 + 26 * sin(run * 9)); cg.rotate(by: run * 14)
            let leaf = CGMutablePath()
            leaf.move(to: CGPoint(x: -12, y: 0)); leaf.addQuadCurve(to: CGPoint(x: 12, y: 0), control: CGPoint(x: 0, y: -14))
            leaf.addQuadCurve(to: CGPoint(x: -12, y: 0), control: CGPoint(x: 0, y: 14))
            Self.fill(leaf, Self.rgb(i == 0 ? 0xE5984C : 0xA9BC5A, gust * min(1, run * 8, (1 - run) * 8)), in: cg)
            cg.restoreGState()
        }
    }

    func thunder(_ cg: CGContext) {
        let shown = hold(0, 0.25, 3.6, 4.4)
        guard shown > 0 else { return }
        // Two strikes, the second further off.
        let first = hold(0.3, 0.33, 0.62, 0.85), second = 0.8 * hold(2.6, 2.63, 2.85, 3.05)
        let flash = max(first, second)
        if flash > 0, let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [Self.rgb(0xFFF4C4, 0.75 * flash), Self.rgb(0xFFF4C4, 0)] as CFArray, locations: [0, 1]) {
            cg.drawRadialGradient(glow, startCenter: CGPoint(x: 240, y: 70), startRadius: 0, endCenter: CGPoint(x: 230, y: 80), endRadius: 120, options: [])
        }
        for (x, y, r) in [(206.0, 26.0, 24.0), (236, 14, 30), (268, 26, 23), (236, 34, 24)] {
            Self.fill(Self.circle(CGPoint(x: x, y: y), r), Self.rgb(0x8C9BB8, shown), in: cg)
        }
        if flash > 0 {
            let bolt = CGMutablePath()
            bolt.addLines(between: [CGPoint(x: 246, y: 44), CGPoint(x: 220, y: 88), CGPoint(x: 240, y: 86), CGPoint(x: 226, y: 126), CGPoint(x: 268, y: 74), CGPoint(x: 247, y: 77), CGPoint(x: 264, y: 44)])
            bolt.closeSubpath()
            Self.fill(bolt, Self.rgb(0xFFD85A, flash), in: cg)
        }
    }

    func fog(front: Bool, _ cg: CGContext) {
        let shown = hold(0.1, 1, 4.2, 5.2)
        for (i, bank) in [(y: 44.0, long: 150.0, thick: 26.0), (y: 96, long: 120, thick: 22), (y: 190, long: 190, thick: 34), (y: 226, long: 160, thick: 26)].enumerated() where (i > 1) == front {
            let drift = 24 * sin(t * 0.8 + Double(i) * 1.7) + (i.isMultiple(of: 2) ? -14 : 18)
            guard let soft = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [Self.rgb(0xEAF0F6, 0.85 * shown), Self.rgb(0xEAF0F6, 0.55 * shown), Self.rgb(0xEAF0F6, 0)] as CFArray, locations: [0, 0.45, 1]) else { return }
            // Two soft lengths, one over the other.
            for (dx, dy, k) in [(0.0, 0.0, 1.0), (bank.long * 0.34, bank.thick * 0.42, 0.7)] {
                cg.saveGState()
                cg.translateBy(x: 150 + drift + dx, y: bank.y + dy); cg.scaleBy(x: bank.long * 0.62 * k, y: bank.thick * 0.78 * k)
                cg.drawRadialGradient(soft, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
                cg.restoreGState()
            }
        }
    }

    func rainbow(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        let sweep = ramp(0.7, 1.8), shown = 1 - ramp(3.6, 4.4)
        if sweep > 0 {
            for (i, color) in [UInt32(0xF2736B), 0xF9B25F, 0xFBE07A, 0x7CCB8B, 0x6FB3EE].enumerated() {
                let arc = CGMutablePath()
                arc.addArc(center: CGPoint(x: b.midX, y: b.maxY - 34), radius: 138 - CGFloat(i) * 9.5, startAngle: .pi, endAngle: .pi * (1 + sweep), clockwise: false)
                cg.saveGState()
                // Taller than it is wide, so it clears its head.
                cg.translateBy(x: 0, y: b.maxY - 34); cg.scaleBy(x: 1, y: 1.4); cg.translateBy(x: 0, y: -(b.maxY - 34))
                cg.addPath(arc); cg.setLineCap(.butt); cg.setLineWidth(10); cg.setStrokeColor(Self.rgb(color, 0.95 * shown)); cg.strokePath()
                cg.restoreGState()
            }
        }
        // Two last drops as the sky clears.
        for (i, x) in [54.0, 262].enumerated() {
            let run = (t - Double(i) * 0.3) / 0.8
            guard run > 0, run < 1 else { continue }
            Self.fill(Self.drop(at: CGPoint(x: x, y: 40 + 170 * run * run), size: 7), Self.rgb(0xA9DBF7, 1 - run * run), in: cg)
        }
    }

    // MARK: Heat

    /// Sunglasses; `drop` is how far above the eyes they still are, 1 to 0.
    func shades(_ body: CGPath, _ tilt: CGFloat, drop: Double, _ cg: CGContext) {
        guard drop < 1 else { return }
        let b = body.boundingBoxOfPath
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(CGFloat(1 - drop * drop))
        cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: tilt)
        cg.translateBy(x: 0, y: -b.height * 0.06 - 60 * drop)
        let half = 29.0 * eyeScale, r = 21.0 * eyeScale
        let bar = CGMutablePath()
        bar.move(to: CGPoint(x: -b.width / 2 + 4, y: -r * 0.42)); bar.addLine(to: CGPoint(x: b.width / 2 - 4, y: -r * 0.42))
        Self.stroke(bar, Self.rgb(0x1B2230), 7, in: cg)
        for side in [-1.0, 1.0] {
            let lens = CGMutablePath()
            lens.addRoundedRect(in: CGRect(x: side * half - r, y: -r * 0.95, width: r * 2, height: r * 1.95), cornerWidth: r * 0.8, cornerHeight: r * 0.8)
            Self.fill(lens, Self.rgb(0x1B2230), in: cg)
            let glint = CGMutablePath()
            glint.move(to: CGPoint(x: side * half - r * 0.5, y: r * 0.05)); glint.addLine(to: CGPoint(x: side * half - r * 0.05, y: -r * 0.42))
            Self.stroke(glint, Self.rgb(0xFFFFFF, 0.8), 6, in: cg)
        }
    }

    /// A little fan on a stand, spinning.
    func fan(_ body: CGPath, _ cg: CGContext) {
        let shown = hold(0.7, 1.1, 4.6, 5.3)
        guard shown > 0 else { return }
        let b = body.boundingBoxOfPath
        let c = CGPoint(x: 278 + 20 * (1 - shown), y: b.maxY - 62)
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(CGFloat(shown))
        let stand = CGMutablePath()
        stand.move(to: c); stand.addLine(to: CGPoint(x: c.x, y: b.maxY - 4))
        stand.move(to: CGPoint(x: c.x - 15, y: b.maxY - 4)); stand.addLine(to: CGPoint(x: c.x + 15, y: b.maxY - 4))
        Self.stroke(stand, Self.rgb(0xEAF1F7), 8, in: cg)
        Self.fill(Self.circle(c, 32), Self.rgb(0x2C6E8F), in: cg)
        for i in 0..<3 {
            cg.saveGState()
            cg.translateBy(x: c.x, y: c.y); cg.rotate(by: t * 15 + Double(i) * 2 * .pi / 3)
            Self.fill(CGPath(ellipseIn: CGRect(x: -9, y: -27, width: 18, height: 26), transform: nil), Self.rgb(0xBFE6F5), in: cg)
            cg.restoreGState()
        }
        Self.stroke(Self.circle(c, 32), Self.rgb(0xEAF1F7), 6, in: cg)
        Self.fill(Self.circle(c, 6), Self.rgb(0xF6C35E), in: cg)
        // Its breeze.
        for (i, y) in [-20.0, 2, 24].enumerated() {
            let run = (t * 1.3 + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
            let line = CGMutablePath(), x = c.x - 40 - 26 * run
            line.move(to: CGPoint(x: x, y: c.y + y)); line.addLine(to: CGPoint(x: x - 14, y: c.y + y))
            Self.stroke(line, Self.rgb(0xEAF6FB, 0.9 * sin(.pi * run)), 5, in: cg)
        }
    }

    /// It has started to melt.
    func puddle(_ body: CGPath, _ cg: CGContext) {
        let k = hold(1, 2.2, 4.4, 4.9)
        guard k > 0 else { return }
        let b = body.boundingBoxOfPath
        let bits = UInt32(coat)
        let color = Self.rgb(bits & 0xFFFFFF, 0.9)
        Self.fill(CGPath(ellipseIn: CGRect(x: b.midX - b.width * 0.6 * k, y: b.maxY - 11, width: b.width * 1.2 * k, height: 16), transform: nil), color, in: cg)
        for (x, long) in [(-0.4, 20.0), (0.32, 26)] {
            let run = CGMutablePath()
            run.move(to: CGPoint(x: b.midX + b.width * x, y: b.maxY - 26)); run.addLine(to: CGPoint(x: b.midX + b.width * x, y: b.maxY - 26 + long * k))
            Self.stroke(run, color, 13, in: cg)
        }
    }

    // MARK: Cups and water

    func coffee(_ body: CGPath, _ cg: CGContext) {
        let shown = hold(0, 0.4, 2.4, 2.8)
        guard shown > 0 else { return }
        let b = body.boundingBoxOfPath
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(CGFloat(shown))
        cg.translateBy(x: 26 * (1 - shown), y: 0)
        // Tipped to its mouth with every sip.
        let tip = max(hold(1.0, 1.2, 1.4, 1.55), hold(1.6, 1.75, 1.95, 2.15))
        let c = CGPoint(x: b.maxX + 16 - 12 * tip, y: b.maxY - 34 - 16 * tip)
        cg.translateBy(x: c.x, y: c.y); cg.rotate(by: -0.5 * tip)
        let handle = CGMutablePath()
        handle.addEllipse(in: CGRect(x: 18, y: -16, width: 24, height: 26))
        Self.stroke(handle, Self.rgb(0xF7EEDC), 8, in: cg)
        let cup = CGMutablePath()
        cup.addRoundedRect(in: CGRect(x: -27, y: -25, width: 54, height: 56), cornerWidth: 13, cornerHeight: 13)
        Self.fill(cup, Self.rgb(0xF7EEDC), in: cg)
        Self.fill(CGPath(ellipseIn: CGRect(x: -22, y: -26, width: 44, height: 15), transform: nil), Self.rgb(0x6A4027), in: cg)
        Self.fill(Self.circle(CGPoint(x: 0, y: 9), 8), Self.rgb(0xE8785F), in: cg)
        cg.rotate(by: 0.5 * tip)
        for i in 0..<2 {
            let run = (t * 0.7 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
            let steam = CGMutablePath(), x = -9 + Double(i) * 18, y = -34 - 24 * run
            steam.move(to: CGPoint(x: x, y: y)); steam.addCurve(to: CGPoint(x: x, y: y - 26), control1: CGPoint(x: x + 11, y: y - 9), control2: CGPoint(x: x - 11, y: y - 17))
            Self.stroke(steam, Self.rgb(0xFFFFFF, 0.8 * sin(.pi * run)), 6, in: cg)
        }
    }

    func splash(_ body: CGPath, _ cg: CGContext) {
        shine(body, cg)
        let b = body.boundingBoxOfPath
        for i in 0..<12 {
            let u = (t - 0.5 - 0.35 * Self.hash(i, 5)) / 1.25
            guard u > 0, u < 1 else { continue }
            let angle = -.pi * (0.06 + 0.88 * (Double(i) + 0.5) / 12)
            let p = CGPoint(x: Double(b.midX) + cos(angle) * (84 + 84 * u), y: 150 + sin(angle) * (92 + 92 * u) + 120 * u * u)
            Self.fill(Self.drop(at: p, size: (12 + 5 * Self.hash(i, 6)) * (1 - 0.4 * u), turn: angle + .pi / 2), Self.rgb(i.isMultiple(of: 3) ? 0xE4F6FF : 0x74C6F1, 1 - u * u * u), in: cg)
        }
        let g = hold(1.1, 1.3, 1.5, 2.1)
        if g > 0 { Self.fill(star(CGPoint(x: b.maxX - 8, y: b.minY + 12), 17 * g), Self.rgb(0xFFFFFF, g), in: cg) }
    }

    /// A glossy coat.
    private func shine(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        cg.saveGState()
        cg.addPath(body); cg.clip()
        let line = CGMutablePath()
        line.move(to: CGPoint(x: b.midX - b.width * 0.37, y: b.midY - b.height * 0.12))
        line.addQuadCurve(to: CGPoint(x: b.midX - b.width * 0.17, y: b.midY - b.height * 0.37), control: CGPoint(x: b.midX - b.width * 0.34, y: b.midY - b.height * 0.3))
        Self.stroke(line, Self.rgb(0xFFFFFF, 0.6), 9, in: cg)
        Self.fill(Self.circle(CGPoint(x: b.midX - b.width * 0.05, y: b.midY - b.height * 0.41), 4.5), Self.rgb(0xFFFFFF, 0.6), in: cg)
        cg.restoreGState()
    }

    // MARK: Company

    func confetti(front: Bool, _ cg: CGContext) {
        let colors: [UInt32] = [0xF4735E, 0xF9C45C, 0x63C08A, 0x5AA7E8, 0xB58AE6]
        for i in 0..<22 where i.isMultiple(of: 2) == front {
            let u = (t - 0.9 * Self.hash(i, 7)) / 2.3
            guard u > 0, u < 1 else { continue }
            let x = 22 + 276 * (Double(i) + 0.5) / 22 + 14 * sin(u * 8 + Double(i))
            // Past the face, never over it.
            if front, abs(x - 160) < 66 { continue }
            cg.saveGState()
            cg.translateBy(x: x, y: -40 + 270 * u); cg.rotate(by: u * 9 + Double(i))
            cg.scaleBy(x: 1, y: 0.35 + 0.65 * abs(cos(u * 11 + Double(i))))
            Self.fill(CGPath(roundedRect: CGRect(x: -7, y: -5, width: 14, height: 10), cornerWidth: 2, cornerHeight: 2, transform: nil), Self.rgb(colors[i % 5], min(1, (1 - u) * 5)), in: cg)
            cg.restoreGState()
        }
    }

    func partyHat(_ body: CGPath, _ tilt: CGFloat, _ cg: CGContext) {
        guard !hatted else { return }
        let b = body.boundingBoxOfPath, on = ramp(0.05, 0.3)
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setAlpha(CGFloat(on))
        cg.translateBy(x: b.midX, y: b.midY); cg.rotate(by: tilt + 0.12); cg.translateBy(x: 4, y: -b.height / 2 + 13 - 24 * (1 - on))
        let cone = CGMutablePath()
        cone.move(to: CGPoint(x: -31, y: 0)); cone.addLine(to: CGPoint(x: 0, y: -66)); cone.addLine(to: CGPoint(x: 31, y: 0))
        cone.addQuadCurve(to: CGPoint(x: -31, y: 0), control: CGPoint(x: 0, y: 13)); cone.closeSubpath()
        Self.fill(cone, Self.rgb(0xB58AE6), in: cg)
        cg.saveGState()
        cg.addPath(cone); cg.clip()
        for y in [-12.0, -38] {
            let stripe = CGMutablePath()
            stripe.move(to: CGPoint(x: -40, y: y + 8)); stripe.addLine(to: CGPoint(x: 40, y: y - 8))
            Self.stroke(stripe, Self.rgb(0xFFD98F), 10, in: cg)
        }
        cg.restoreGState()
        Self.fill(Self.circle(CGPoint(x: 0, y: -67), 10), Self.rgb(0xF4735E), in: cg)
    }

    /// Air leaving it, slowly, on each breath out.
    func air(_ body: CGPath, _ cg: CGContext) {
        let b = body.boundingBoxOfPath
        for start in [2.4, 7.2] {
            let u = (t - start) / 2.3
            guard u > 0, u < 1 else { continue }
            for side in [-1.0, 1.0] {
                let x = Double(b.midX) + side * (Double(b.width) / 2 + 12 + 26 * u), y = Double(b.midY) + 20 - 14 * u
                let curl = CGMutablePath()
                curl.move(to: CGPoint(x: x, y: y))
                curl.addCurve(to: CGPoint(x: x + side * 38, y: y - 8), control1: CGPoint(x: x + side * 12, y: y - 20), control2: CGPoint(x: x + side * 26, y: y + 13))
                Self.stroke(curl, Self.rgb(0xE6F5F3, 0.9 * sin(.pi * u)), 8, in: cg)
            }
        }
    }

    func bigHeart(_ body: CGPath, _ cg: CGContext) {
        let u = (t - 0.9) / 2.9
        guard u > 0, u < 1 else { return }
        let b = body.boundingBoxOfPath
        let s = 17 * min(1, u / 0.14) * (1 + 0.07 * sin(t * 7))
        cg.saveGState()
        cg.translateBy(x: b.maxX - 6 + 8 * sin(u * 4), y: b.minY + 10 - 52 * u)
        Self.fill(Self.heart(s), Self.rgb(0xF58A92, min(1, (1 - u) * 3)), in: cg)
        Self.fill(Self.circle(CGPoint(x: -s * 0.5, y: -s * 0.35), s * 0.2), Self.rgb(0xFFFFFF, 0.7 * min(1, (1 - u) * 3)), in: cg)
        cg.restoreGState()
    }

    static func heart(_ s: CGFloat) -> CGPath {
        let heart = CGMutablePath()
        heart.move(to: CGPoint(x: 0, y: s * 1.05))
        heart.addCurve(to: CGPoint(x: 0, y: -s * 0.45), control1: CGPoint(x: -s * 2.1, y: -s * 0.25), control2: CGPoint(x: -s * 0.85, y: -s * 1.55))
        heart.addCurve(to: CGPoint(x: 0, y: s * 1.05), control1: CGPoint(x: s * 0.85, y: -s * 1.55), control2: CGPoint(x: s * 2.1, y: -s * 0.25))
        return heart
    }
}
