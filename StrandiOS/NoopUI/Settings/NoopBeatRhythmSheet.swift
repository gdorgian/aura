#if os(iOS)
import SwiftUI
import StrandAnalytics

/// Beat rhythm: how evenly last night's heartbeats followed each other (`BeatRhythm`). It describes and never
/// judges: no verdict, no warning colour, no condition named. A page to read and agree to comes first.
struct NoopBeatRhythmSheet: View {
    nonisolated static let consentKey = "noop.beatRhythm.agreed"

    let repo: Repository
    let close: () -> Void
    @AppStorage(Self.consentKey) private var agreed = false

    var body: some View {
        Group {
            if agreed {
                NoopBeatRhythmNights(repo: repo) { agreed = false; close() }
            } else {
                NoopBeatRhythmConsent { agreed = true }
            }
        }
        .noopSheetHeader { NoopSheetHeader(title: "Beat rhythm", close: close) }
        .noopPageAccent(NoopAccent(fill: NoopHTMLColor.blueLight, ink: NoopHTMLColor.blueInk))
    }
}

struct NoopBeatRhythmConsent: View {
    let agree: () -> Void
    @State private var understood = false
    @Environment(\.noopAccent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                Text("Before you look")
                    .font(NoopHTMLFont.outfit(NoopType.title2)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                row("waveform.path", "This page shows how evenly your heartbeats followed each other while you slept.")
                row("cross.case", "It is not a medical test. It looks for no condition, and it cannot tell you that you have one or that you don’t.")
                row("figure.walk.motion", "Movement, a loose strap, breathing and fitness all change the picture.")
                row("stethoscope", "If something about your heart worries you, see a doctor, whatever this page shows.")
                NoopToggleRow(title: "I understand this is not a diagnosis", isOn: $understood)
                    .padding(NoopSpace.cardPadding)
                    .noopPageCard()
                NoopActionButton(title: "Show my beats", enabled: understood, action: agree)
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, NoopSpace.xxl)
        }
    }

    private func row(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Image(systemName: symbol).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(accent.words)
                .frame(width: 26).accessibilityHidden(true)
            Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NoopBeatRhythmNights: View {
    let repo: Repository
    let turnOff: () -> Void
    /// The last nights, newest first.
    @State private var nights: [ClosedRange<Int>] = []
    @State private var shown = 0
    @State private var night: BeatRhythm.Night?
    @State private var loaded = false

    /// A night has about 30,000 beats, so one is read at a time and older ones on request.
    private static let days = 14
    private static let shortest = 3 * 3600

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                if nights.isEmpty {
                    if loaded { note("No night with beats yet", "Wear your strap to sleep, then sync in the morning.") }
                } else {
                    picker
                    NoopBeatRhythmCard(night: night, loaded: loaded)
                }
                note("How to read it", "Close means within a fifth of the beat before. Breathing makes each beat a little longer or shorter, so no night is a perfect line. One night on its own means little.")
                note("When to see a doctor", "This page is not a diagnosis and cannot rule anything out. If your heart races, flutters or skips, or you are worried, see a doctor. For chest pain, fainting or trouble breathing, call emergency services now.")
                NoopActionButton(title: "Turn off Beat rhythm", variant: .plain, action: turnOff)
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopFrontTask(id: "\(repo.refreshSeq)|\(shown)") { await load() }
    }

    private var picker: some View {
        HStack {
            step("chevron.left", "Earlier night", to: shown + 1)
            Spacer()
            Text(Self.title(nights[min(shown, nights.count - 1)]))
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Spacer()
            step("chevron.right", "Later night", to: shown - 1)
        }
    }

    private func step(_ symbol: String, _ label: String, to index: Int) -> some View {
        let open = nights.indices.contains(index)
        return Button { NoopHaptics.play(.tick); loaded = false; night = nil; shown = index } label: {
            Image(systemName: symbol).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(open ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle()).disabled(!open)
        .accessibilityLabel(Text(label.noopLocalized))
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
            Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.cardPadding)
        .noopPageCard()
    }

    private static func title(_ night: ClosedRange<Int>) -> String {
        NoopDateFormatters.template("EEEEdMMM").string(from: Date(timeIntervalSince1970: TimeInterval(night.upperBound)))
    }

    private func load() async {
        let now = Int(Date().timeIntervalSince1970)
        let found = await repo.sleepSessions(from: now - Self.days * 86_400, to: now)
            .filter { $0.endTs - $0.effectiveStartTs >= Self.shortest }
            .sorted { $0.endTs > $1.endTs }.map { $0.effectiveStartTs...$0.endTs }
        guard !Task.isCancelled else { return }
        if found != nights { nights = found }
        guard found.indices.contains(shown) else { night = nil; loaded = true; return }
        let span = found[shown]
        let rr = await repo.rrIntervals(from: span.lowerBound, to: span.upperBound, limit: StreamReadCap.rr)
        let read = await Task.detached(priority: .userInitiated) {
            BeatRhythm.night(rr, start: span.lowerBound, end: span.upperBound)
        }.value
        guard !Task.isCancelled else { return }
        night = read
        loaded = true
    }
}

/// One night: each beat drawn against the next, and how many were close.
struct NoopBeatRhythmCard: View {
    let night: BeatRhythm.Night?
    let loaded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            if let night {
                let share = "\(Int((night.closeShare * 100).rounded(.down))) %"
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(verbatim: share).font(NoopHTMLFont.outfit(NoopType.title1, weight: .light)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("of beats were close in length to the one before")
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Read from \(NoopDurationText.short(minutes: night.minutesRead)) of sleep")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
                .accessibilityElement(children: .combine)
                NoopBeatDots(pairs: night.pairs)
                Text("Each dot is one beat set against the next. Even beats gather along the line.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else if loaded {
                Text("Not enough clean beats").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Too few beats arrived in one piece this night. That says nothing about your heart.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Color.clear.frame(height: 400)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.cardPadding)
        .noopPageCard()
    }
}

private struct NoopBeatDots: View {
    let pairs: [BeatRhythm.Pair]
    @Environment(\.noopAccent) private var accent

    var body: some View {
        // Both axes share one scale, in tenths of a second, so an even beat sits on the diagonal.
        let all = pairs.flatMap { [$0.beat, $0.next] }
        let low = Double((all.min() ?? 600) / 100) * 100, high = max(low + 400, Double((all.max() ?? 1400) / 100 + 1) * 100)
        VStack(spacing: NoopSpace.xxs) {
            Canvas { context, size in
                func at(_ v: Int) -> CGFloat { CGFloat((Double(v) - low) / (high - low)) }
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height)); line.addLine(to: CGPoint(x: size.width, y: 0))
                context.stroke(line, with: .color(.white.opacity(0.18)), lineWidth: 1)
                for p in pairs {
                    let c = CGPoint(x: at(p.beat) * size.width, y: size.height * (1 - at(p.next)))
                    context.fill(Path(ellipseIn: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3)), with: .color(accent.words.opacity(0.45)))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxHeight: 320)
            .frame(maxWidth: .infinity)
            HStack {
                Text("\(Self.seconds(low)) s"); Spacer(); Text("\(Self.seconds(high)) s")
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit().foregroundStyle(NoopQuietInk())
        }
        .accessibilityHidden(true)
    }

    private static func seconds(_ ms: Double) -> String { (ms / 1000).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.activeLocale)) }
}
#endif
