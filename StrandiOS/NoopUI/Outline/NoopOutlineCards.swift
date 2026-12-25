import StrandAnalytics
import SwiftUI

// MARK: - Outline's cards, from the app's own readings

/// The night's five signals on one green band, which is each one's own normal zone.
struct NoopOutlineHealthCard: View {
    let vitals: [NoopVital]
    /// False until the day has been read: the sentence waits, so a full morning never opens on the empty one.
    var loaded = true
    @Environment(\.noopKit) private var kit

    /// Where a signal stands. "!" is only ever Aura's own call (`NoopVital.outside`).
    enum Mark: Equatable {
        case missing, noBaseline
        /// 0 at the zone's low edge, 1 at its high edge.
        case inside(Double)
        /// Below 0 or above 1, so it always reads as past the edge.
        case outside(Double)
    }

    static func mark(_ v: NoopVital?) -> Mark {
        guard let v else { return .missing }
        // Blood oxygen is judged by a fixed range for everyone; the others need the wearer's own baseline first.
        guard v.baseline != nil || v.key == "spo2" else { return .noBaseline }
        let at = (v.value - v.low) / max(v.high - v.low, 1e-6)
        if v.outside { return .outside(at >= 0.5 ? min(1.2, max(1.02, at)) : max(-0.2, min(-0.02, at))) }
        return .inside(min(0.84, max(0.16, at)))
    }

    static let look: [String: (symbol: String, name: String)] = [
        "rhr": ("heart.fill", "Resting HR"), "hrv": ("waveform.path.ecg", "HRV"), "resp": ("lungs.fill", "Breathing"),
        "spo2": ("drop.fill", "Oxygen"), "skin": ("thermometer.medium", "Skin temp")
    ]

    private typealias Slot = (key: String, vital: NoopVital?, mark: Mark)

    private var shown: [Slot] {
        NoopVital.designOrder.map { key in
            let v = vitals.first { $0.key == key }
            return (key, v, Self.mark(v))
        }
    }

    static func figure(_ v: NoopVital) -> String { "\(v.format(v.value)) \(v.unit.noopLocalized)" }

    private func names(_ wanted: (Mark) -> Bool) -> [String] {
        shown.compactMap { wanted($0.mark) ? $0.vital?.name.noopLocalized : nil }
    }

    /// What the five say together, in Neon too.
    var sentence: String {
        guard loaded else { return " " }
        guard !vitals.isEmpty else { return String(localized: "Your five overnight signals appear here after a recorded night.") }
        func list(_ names: [String]) -> String { names.formatted(.list(type: .and).locale(AppLanguage.activeLocale)) }
        let out = names { if case .outside = $0 { true } else { false } }
        if !out.isEmpty { return String(localized: "Outside your normal zone: \(list(out))") }
        let learning = names { $0 == .noBaseline }
        return learning.isEmpty ? String(localized: "In your normal zone") : String(localized: "Still learning your range: \(list(learning))")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack {
                if let kit {
                    NoopKitTitle(recipe: kit, text: String(localized: "Vitals"), topic: .body, symbol: "waveform.path.ecg")
                } else {
                    Text("Vitals").font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                }
                Spacer(minLength: 0)
                NoopChevron()
            }
            .noopKitHead(inset: NoopSpace.l)
            if let kit { NoopKitBand(recipe: kit, marks: shown.map(\.mark)) } else { band }
            // Row by row, so a figure that had to shrink still stands on the line of the others.
            VStack(spacing: NoopSpace.xxs) {
                row { item in
                    Image(systemName: Self.look[item.key]?.symbol ?? "circle").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.inkSoft).frame(height: 20)
                }
                row { item in
                    Text(verbatim: item.vital.map(Self.figure) ?? "—")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).monospacedDigit()
                        .foregroundStyle(item.vital == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.65)
                }
                row { item in
                    Text(verbatim: (Self.look[item.key]?.name ?? "").noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineLimit(2).minimumScaleFactor(0.65).multilineTextAlignment(.center)
                }
            }
            Text(verbatim: sentence)
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopOutlineSurface(topic: .body) }
        .noopKitOpen()
        .noopKitHeaded()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Vitals"))
        .accessibilityValue(Text(verbatim: spoken))
    }

    var spoken: String {
        (vitals.isEmpty ? [] : shown.compactMap { item in item.vital.map { "\($0.name.noopLocalized) \(Self.figure($0))" } }
            + [sentence]).joined(separator: ", ")
    }

    private func row<Cell: View>(@ViewBuilder _ cell: @escaping (Slot) -> Cell) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            ForEach(shown, id: \.key) { item in cell(item).frame(maxWidth: .infinity) }
        }
    }

    private var band: some View {
        let shown = shown
        return Canvas { context, size in
            let green = Color(hex: 0x6FD08A), yellow = Color(hex: 0xF7D65A)
            let zone = CGRect(x: 0, y: 22, width: size.width, height: size.height - 44)
            for y in [zone.minY - 5, zone.maxY + 5] {
                context.fill(Path(roundedRect: CGRect(x: 0, y: y - 1.25, width: size.width, height: 2.5), cornerRadius: 1.25), with: .color(.white.opacity(0.2)))
            }
            context.fill(Path(roundedRect: zone, cornerRadius: 14, style: .continuous), with: .color(green.opacity(vitals.isEmpty ? 0.1 : 0.25)))
            for (i, item) in shown.enumerated() {
                let x = (CGFloat(i) + 0.5) * size.width / CGFloat(shown.count)
                func at(_ part: Double) -> CGPoint { CGPoint(x: x, y: zone.maxY - CGFloat(part) * zone.height) }
                switch item.mark {
                case .missing:
                    dot(context, at(0.5), 3, .white.opacity(0.3))
                case .noBaseline:
                    dot(context, at(0.5), 7, Color(hex: 0x8A9290))
                case .inside(let part):
                    badge(context, at(part), green, "checkmark")
                case .outside(let part):
                    badge(context, at(part), yellow, "exclamationmark")
                }
            }
        }
        .frame(height: 124)
    }

    private func dot(_ context: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }

    private func badge(_ context: GraphicsContext, _ at: CGPoint, _ color: Color, _ symbol: String) {
        context.fill(Path(ellipseIn: CGRect(x: at.x - 26, y: at.y - 26, width: 52, height: 52)),
                     with: .radialGradient(Gradient(colors: [color.opacity(0.42), color.opacity(0)]), center: at, startRadius: 6, endRadius: 26))
        dot(context, at, 11, color)
        context.draw(Text(Image(systemName: symbol)).font(.system(size: 11, weight: .black)).foregroundStyle(Color(hex: 0x10130F)), at: at)
    }
}

/// The Energy card's inside: the level in its own colour, and the day as a line that changes colour with it.
struct NoopOutlineEnergy: View {
    let day: EnergyLevel.Day?
    @Environment(\.noopKit) private var kit

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Image(systemName: "bolt.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(kit?.tone(.energy) ?? NoopGlowTopic.energy.bright)
                Text("Energy").font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: NoopSpace.xs)
                if let day {
                    Text(verbatim: NoopEnergyLevel.shown(day.now)).font(NoopHTMLFont.sans(NoopType.title2, weight: .bold)).monospacedDigit()
                        .foregroundStyle(NoopEnergyLevel.color(day.now))
                }
                NoopChevron()
            }
            if let day {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Group {
                        // A held level says when it was last measured, never "now".
                        if let at = day.asOf { Text("as of \(NoopEnergyLevel.clock(at))") } else { Text("now") }
                    }
                    Spacer(minLength: NoopSpace.xs)
                    if let bed = day.atBedtime, let at = day.bedtime {
                        Text("About \(NoopEnergyLevel.shown(bed)) at \(NoopEnergyLevel.clock(at))").monospacedDigit().minimumScaleFactor(0.75)
                    }
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                NoopOutlineEnergyLine(day: day).frame(height: 132)
            } else {
                Text("Energy starts each morning from your Charge, once Aura has read your night.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The day from waking to bedtime, with the night on either side of it shaded. The strap-off gaps stay open.
struct NoopOutlineEnergyLine: View {
    let day: EnergyLevel.Day

    /// The hours drawn: a little of the night before and, with a bedtime, of the one after.
    static func hours(_ day: EnergyLevel.Day) -> ClosedRange<Date> {
        let last = [day.runs.last?.last?.time, day.projection.last?.time, day.bedtime].compactMap { $0 }.max() ?? day.wake
        let end = max(last, day.wake.addingTimeInterval(3600))
        let night = end.timeIntervalSince(day.wake) * 0.1
        return day.wake.addingTimeInterval(-night)...(day.bedtime == nil ? end : end.addingTimeInterval(night))
    }

    var body: some View {
        let hours = Self.hours(day)
        Canvas { context, size in draw(context, size, hours) }
            .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ hours: ClosedRange<Date>) {
        // The scale's figures stand left of the plot and the two clock times under it; the dot at now needs room at
        // the top and bottom.
        let plot = CGRect(x: 30, y: 7, width: size.width - 36, height: size.height - 32)
        let span = hours.upperBound.timeIntervalSince(hours.lowerBound)
        func x(_ d: Date) -> CGFloat { plot.minX + plot.width * CGFloat(min(1, max(0, d.timeIntervalSince(hours.lowerBound) / span))) }
        func y(_ level: Double) -> CGFloat { plot.maxY - plot.height * CGFloat(min(100, max(0, level)) / 100) }
        func night(_ from: Date, _ to: Date) {
            let rect = CGRect(x: x(from), y: plot.minY, width: x(to) - x(from), height: plot.height)
            guard rect.width > 1 else { return }
            context.fill(Path(rect), with: .color(Color(hex: 0x3A4A86).opacity(0.38)))
            if rect.width > 14 {
                context.draw(Text(Image(systemName: "moon.fill")).font(.system(size: 10)).foregroundStyle(Color(hex: 0xA9B6E8)),
                             at: CGPoint(x: rect.midX, y: rect.minY + 11))
            }
        }
        /// Under its own moment, also once bedtime has passed and the day goes on.
        func clock(_ at: Date) {
            let text = context.resolve(Text(verbatim: NoopEnergyLevel.clock(at)).font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.copy))
            let half = text.measure(in: size).width / 2
            context.draw(text, at: CGPoint(x: min(size.width - half, max(half, x(at))), y: size.height), anchor: .bottom)
        }
        night(hours.lowerBound, day.wake)
        clock(day.wake)
        if let bed = day.bedtime {
            night(bed, hours.upperBound)
            clock(bed)
        }
        for level in [0.0, 50, 100] {
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y(level))); line.addLine(to: CGPoint(x: plot.maxX, y: y(level)))
            context.stroke(line, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            context.draw(Text(verbatim: "\(Int(level))").font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.copy),
                         at: CGPoint(x: plot.minX - 7, y: y(level)), anchor: .trailing)
        }
        // One colour per level, up the whole plot, so the line changes where the level does.
        func levels(_ opacity: Double) -> GraphicsContext.Shading {
            let low = NoopEnergyLevel.color(0).opacity(opacity), mid = NoopEnergyLevel.color(50).opacity(opacity), high = NoopEnergyLevel.color(100).opacity(opacity)
            return .linearGradient(Gradient(stops: [.init(color: low, location: 0.28), .init(color: mid, location: 0.38),
                                                    .init(color: mid, location: 0.62), .init(color: high, location: 0.72)]),
                                   startPoint: CGPoint(x: 0, y: plot.maxY), endPoint: CGPoint(x: 0, y: plot.minY))
        }
        func path(_ points: [EnergyLevel.Point]) -> Path {
            var p = Path()
            p.addLines(points.map { CGPoint(x: x($0.time), y: y($0.level)) })
            return p
        }
        for run in day.runs {
            guard let first = run.first, let last = run.last, run.count > 1 else { continue }
            var area = path(run)
            area.addLine(to: CGPoint(x: x(last.time), y: plot.maxY)); area.addLine(to: CGPoint(x: x(first.time), y: plot.maxY)); area.closeSubpath()
            context.fill(area, with: .color(NoopEnergyLevel.color(day.now).opacity(0.17)))
            context.stroke(path(run), with: levels(1), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        context.stroke(path(day.projection), with: levels(0.65), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
        if let now = day.runs.last?.last {
            let at = CGPoint(x: x(now.time), y: y(now.level))
            context.fill(Path(ellipseIn: CGRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16)), with: .color(Color(hex: 0x111314)))
            context.fill(Path(ellipseIn: CGRect(x: at.x - 6, y: at.y - 6, width: 12, height: 12)), with: .color(NoopEnergyLevel.color(now.level)))
        }
    }
}
