import SwiftUI
import WidgetKit

// MARK: - The Sober dial and "Take a moment" (23 Dec 2026)
//
// Anyone may be looking at the phone these stand on. So the face is a number in a ring, with no word for what is being
// counted; the wearer's own word for it comes only with "Show details". Locked in Aura, or hidden by iOS, it is an empty
// ring. The day turns by itself: every change of the week ahead is already in the timeline.

struct SoberEntry: TimelineEntry {
    let date: Date
    let outside: SoberOutside?
}

struct SoberProvider: TimelineProvider {
    func placeholder(in context: Context) -> SoberEntry { SoberEntry(date: Date(), outside: nil) }

    func getSnapshot(in context: Context, completion: @escaping (SoberEntry) -> Void) {
        completion(SoberEntry(date: Date(), outside: SoberOutside.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SoberEntry>) -> Void) {
        let now = Date(), outside = SoberOutside.load(), changes = outside?.changes(after: now) ?? []
        // With nothing to count it waits for Aura, which reloads it on every change.
        completion(Timeline(entries: ([now] + changes).map { SoberEntry(date: $0, outside: outside) },
                            policy: changes.isEmpty ? .never : .atEnd))
    }
}

struct SoberWidget: Widget {
    static let kind = SoberOutside.kind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SoberProvider()) { entry in
            SoberWidgetView(entry: entry).noopStorageGate()
        }
        .configurationDisplayName("Sober")
        .description("A number in a ring, with no word for what it counts.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
        .contentMarginsDisabled()
    }
}

struct SoberWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redaction
    var familyOverride: WidgetFamily? = nil
    let entry: SoberEntry

    static let tint = PanelInk.blueLight

    /// Nothing at all while iOS hides the widget, for whatever reason it gives.
    private var face: SoberOutside.Face? { entry.outside?.face(at: entry.date, redacted: !redaction.isEmpty) }

    var body: some View {
        // The empty ring says nothing, so it needs no bars drawn over it. A number keeps iOS's own redaction.
        if let face { panel(face) } else { panel(nil).unredacted() }
    }

    @ViewBuilder private func panel(_ face: SoberOutside.Face?) -> some View {
        switch familyOverride ?? family {
        case .accessoryCircular: lock(face).accessoryChrome(.sober)
        case .systemMedium: medium(face).panelChrome(tint: Self.tint, link: .sober)
        default: dial(face).frame(maxWidth: .infinity, maxHeight: .infinity).panelChrome(tint: Self.tint, link: .sober)
        }
    }

    private func number(_ face: SoberOutside.Face) -> String {
        face.inHours ? String(localized: "\(face.number)h") : face.number.formatted()
    }

    /// "12 days", for VoiceOver.
    private func spoken(_ face: SoberOutside.Face?) -> String {
        guard let face else { return "Aura" }
        if face.inHours { return number(face) }
        return face.number == 1 ? String(localized: "1 day") : String(localized: "\(face.number) days")
    }

    private func dial(_ face: SoberOutside.Face?) -> some View {
        SoberWidgetDial(face: face, tint: Self.tint)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let face {
                    Text(verbatim: number(face))
                        .contentTransition(.numericText())
                        .font(PanelType.hero(34)).tracking(-1).monospacedDigit()
                        .foregroundStyle(PanelInk.primary)
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.horizontal, 30)
                        .privacySensitive()
                }
            }
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spoken(face)))
    }

    private func medium(_ face: SoberOutside.Face?) -> some View {
        HStack(spacing: 20) {
            dial(face)
            if let face, let next = face.next {
                VStack(alignment: .leading, spacing: 2) {
                    if let title = entry.outside?.counter?.title {
                        Text(verbatim: title).font(PanelType.strong(13)).foregroundStyle(PanelInk.secondary)
                            .padding(.bottom, 6)
                    }
                    Text("Next").font(PanelType.sans(12)).foregroundStyle(PanelInk.quiet)
                    Text(verbatim: next.name).font(PanelType.hero(24)).foregroundStyle(PanelInk.primary)
                    Text(verbatim: Date(timeIntervalSince1970: TimeInterval(next.at)).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(PanelType.sans(12)).foregroundStyle(PanelInk.copy)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .privacySensitive()
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lock(_ face: SoberOutside.Face?) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            Circle().stroke(.primary.opacity(0.25), lineWidth: 5).padding(3)
            if let face {
                Circle().trim(from: 0, to: face.years > 0 ? 1 : Double(face.done) / Double(max(1, face.lines)))
                    .stroke(.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                Text(verbatim: number(face))
                    .contentTransition(.numericText())
                    .font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 11)
                    .privacySensitive()
            }
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken(face)))
    }
}

/// The page's dial, still: a line for each day to the next chip, the days done lit. With no face it is the ring alone.
struct SoberWidgetDial: View {
    let face: SoberOutside.Face?
    let tint: Color

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2, scale = radius / 118
            let closed = (face?.years ?? 0) > 0 || face == nil, gap = closed ? 0.0 : 24
            // As on the page: the ring ends over the line of the day, and closes only at a year.
            func arc(_ part: Double) -> Path {
                let to = min(360 - gap / 2, max(gap / 2 + 0.1, 360 * part))
                return Path { $0.addArc(center: c, radius: radius * 0.93, startAngle: .degrees(gap / 2 - 90), endAngle: .degrees(to - 90), clockwise: false) }
            }
            let ring = StrokeStyle(lineWidth: max(2, 5 * scale), lineCap: .round)
            ctx.stroke(arc(1), with: .color(tint.opacity(0.2)), style: ring)
            guard let face else { return }
            let part = closed ? 1 : Double(face.done) / Double(max(1, face.lines))
            if part > 0 { ctx.stroke(arc(part), with: .color(tint), style: ring) }

            // Close to a year the lines would run into a band, so every fifth stands for its five.
            let band = NoopChipBand(lines: face.lines, years: face.years), step = band.dense ? 5 : 1
            func at(_ turn: Double, _ r: CGFloat) -> CGPoint {
                CGPoint(x: c.x + r * sin(turn * 2 * .pi), y: c.y - r * cos(turn * 2 * .pi))
            }
            let inner = radius * NoopChipBand.dial.lowerBound, outer = radius * NoopChipBand.dial.upperBound
            var lit = Path(), ahead = Path()
            for i in Swift.stride(from: step, through: face.lines, by: step) {
                var line = Path()
                line.move(to: at(band.turn(i - 1), inner))
                line.addLine(to: at(band.turn(i - 1), outer))
                if i <= face.done { lit.addPath(line) } else { ahead.addPath(line) }
            }
            let line = StrokeStyle(lineWidth: max(0.8, (face.lines <= 30 ? 3 : 1.5) * scale), lineCap: .round)
            // After a year the lines ahead are the years behind the wearer, so they stay lit.
            ctx.stroke(ahead, with: closed ? .color(tint.opacity(0.42)) : .color(.white.opacity(0.13)), style: line)
            ctx.stroke(lit, with: .color(tint), style: line)
            // The years, as stones on the circle inside the lines.
            var stones = Path()
            for (i, ten) in band.stones.enumerated() {
                let p = at(band.stoneTurn(i), inner * NoopChipBand.circle), r = max(ten ? 1.8 : 1.1, (ten ? 4.6 : 2.8) * scale)
                stones.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
            ctx.fill(stones, with: .color(tint))
        }
        .accessibilityHidden(true)
    }
}

/// "Take a moment" on the Lock Screen: the urge screen in one tap, for a person in the middle of one.
struct SoberMomentWidget: Widget {
    static let kind = SoberOutside.momentKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: SoberMomentProvider()) { _ in
            SoberMomentView().accessoryChrome(.soberUrge)
        }
        .configurationDisplayName("Take a moment")
        .description("A slow breath, one tap from your Lock Screen.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct SoberMomentView: View {
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "wind").font(.system(size: 24, weight: .medium))
        }
        .widgetAccentable()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Take a moment")
    }
}

/// It never changes.
struct SoberMomentProvider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}
