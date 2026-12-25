import SwiftUI
import WhoopStore

// MARK: - The waking card on Timeline
//
// Where the night ends on the day's line: how long the wearer slept, in which stages, and the two readings that moved
// the morning's recovery most. It stands under the night's own row, which stays.

/// The night as the card tells it, from the stages it was stored with.
struct NoopWaking: Equatable {
    let began: Date
    let ended: Date
    /// Seconds in deep, light, REM and awake, in that order.
    let stages: [Int]
    var asleep: Int { stages[0] + stages[1] + stages[2] }

    /// Nil for a night stored without stages: its row already says all that is known.
    init?(_ span: LogTimeline.Span) {
        let stages = ["deep", "light", "rem"].map { name in span.stages.filter { $0.stage == name }.reduce(0) { $0 + $1.end - $1.start } }
        let whole = span.stages.reduce(0) { $0 + $1.end - $1.start }, asleep = stages.reduce(0, +)
        guard span.kind == .sleep, asleep > 0 else { return nil }
        began = Date(timeIntervalSince1970: TimeInterval(span.began ?? span.start))
        ended = Date(timeIntervalSince1970: TimeInterval(span.end))
        self.stages = stages + [max(0, whole - asleep)]
    }

    /// The day's night: the longest sleep that ended on it. A nap gets no card of its own.
    static func night(_ spans: [LogTimeline.Span]) -> LogTimeline.Span? {
        spans.filter { $0.kind == .sleep }.max { $0.duration < $1.duration }
    }
}

struct NoopWakingCard: View {
    /// Not a card of an arranged page, so it is on no page's list: this only ties it to its theme.
    static let section = NoopPageSection(id: "waking", title: "Woke up", detail: "", topic: .night, theme: NoopThemeRecipe.flare.id)

    /// Nil when no night was recorded.
    let night: NoopWaking?
    var recovery: Double? = nil
    var reasons: NoopScoreReasons? = nil
    var openReasons: () -> Void = {}
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura
        VStack(alignment: .leading, spacing: 0) {
            head(look)
            if let night {
                NoopWakingStages(seconds: night.stages, colors: Self.colors(look)).frame(height: 9).padding(.top, 15)
                legend(look).padding(.top, 9)
                score(look).padding(.top, 14)
                Button(action: openReasons) {
                    HStack(spacing: 6) {
                        Text("All reasons").font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(NoopAccent.page(NoopHTMLColor.blue).words)
                    .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .padding(.bottom, -11)
            } else {
                Text("Wear the strap tonight. Your stages and the main reasons for your score open here in the morning.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 13)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopKitSurface(recipe: look))
    }

    private static func colors(_ look: NoopThemeRecipe) -> [Color] { [look.stages.deep, look.stages.light, look.stages.rem, look.stages.awake].map { Color(hex: $0) } }

    private func head(_ look: NoopThemeRecipe) -> some View {
        let tone = look.tone(.night)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 11) { sign(tone); words(look); Spacer(minLength: 0); slept(look, .trailing) }
            VStack(alignment: .leading, spacing: NoopSpace.xs) { HStack(spacing: 11) { sign(tone); words(look) }; slept(look, .leading) }
        }
        .accessibilityElement(children: .combine)
    }

    private func sign(_ tone: Color) -> some View {
        Image(systemName: "sunrise.fill").font(.system(size: 17, weight: .medium)).foregroundStyle(tone)
            .frame(width: 40, height: 40).background(tone.opacity(0.24), in: Circle()).accessibilityHidden(true)
    }

    private func words(_ look: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Woke up").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text(verbatim: night.map { String(localized: "\(Self.clock($0.began)) to \(Self.clock($0.ended))") } ?? String(localized: "No night recorded"))
                .font(NoopHTMLFont.sans(NoopType.footnote)).monospacedDigit().foregroundStyle(look.quiet)
        }
    }

    @ViewBuilder private func slept(_ look: NoopThemeRecipe, _ side: HorizontalAlignment) -> some View {
        if let night {
            VStack(alignment: side, spacing: 2) {
                NoopOutlineFigure(text: LogTimeline.hoursMinutes(night.asleep), size: 20).foregroundStyle(NoopHTMLColor.ink)
                Text("asleep").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet)
            }
            .fixedSize()
        }
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    private func legend(_ look: NoopThemeRecipe) -> some View {
        let names = [String(localized: "Deep"), String(localized: "Light"), String(localized: "REM"), String(localized: "Awake")]
        let marks = ForEach(0..<4, id: \.self) { i in
            HStack(spacing: 5) {
                Circle().fill(Self.colors(look)[i]).frame(width: 7, height: 7)
                Text(verbatim: names[i]).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(look.quiet).lineLimit(1).fixedSize()
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 11) { marks }
            VStack(alignment: .leading, spacing: NoopSpace.xxs) { marks }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: night.map { n in zip(names, n.stages).map { "\($0) \(LogTimeline.hoursMinutes($1))" }.joined(separator: ", ") } ?? ""))
    }

    private func score(_ look: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 6) {
                Text("Recovery").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet)
                Spacer(minLength: 0)
                Circle().fill(recovery.map { look.score(.recovery, $0) } ?? look.quiet).frame(width: 9, height: 9)
                Text(verbatim: recovery.map { "\(Int($0.rounded()))" } ?? "—").font(.system(.body, design: .rounded, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
            }
            .accessibilityElement(children: .combine)
            if case .reasons(let rows, let exact) = reasons {
                ForEach(rows.prefix(2)) { row in
                    if row != rows.first { NoopWhyLine() }
                    NoopWhyRow(recipe: look, row: row, exact: exact, raised: true)
                }
            } else if let line {
                Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: look.card.raised), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    /// Why there are no rows; nil while they are being read.
    private var line: String? {
        switch reasons {
        case .learning(let nights, let needed): String(localized: "\(nights) of \(needed) nights")
        case .noScore(let why): why ?? String(localized: "There was no recovery score on this day.")
        case .unexplained: String(localized: "It came without the night's readings, so Aura can't say what raised or lowered it.")
        case .reasons, nil: nil
        }
    }
}

/// How much of the night each stage took, side by side.
private struct NoopWakingStages: View {
    let seconds: [Int]
    let colors: [Color]

    var body: some View {
        Canvas { context, size in
            let shown = seconds.indices.filter { seconds[$0] > 0 }, whole = CGFloat(seconds.reduce(0, +))
            let room = size.width - 3 * CGFloat(max(0, shown.count - 1))
            var x: CGFloat = 0
            for i in shown {
                let width = room * CGFloat(seconds[i]) / whole
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: width, height: size.height), cornerRadius: min(4, width / 2)), with: .color(colors[i]))
                x += width + 3
            }
        }
        .accessibilityHidden(true)
    }
}
