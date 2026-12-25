import SwiftUI

// MARK: - Header · Glance
//
// Today's Glance as a score page's header: the same sphere of dots, larger and in groups of neighbouring shades,
// with the thin figure inside it and its word below. Its colour says how good the score was: recovery and sleep
// by their bands, strain from calm blue to hot. Sleep and strain add one dot meter that answers the page's own
// question; recovery has none, since the tiles under it already show what it was made of.

/// The night's side of the header: time asleep against the need, and the stage picked further down the page.
struct NoopGlanceNight {
    struct Stage {
        let name: String
        let minutes: Double
        let color: Color
    }
    /// Nil on a day without a night.
    let asleepMin: Double?
    let needMin: Double
    var stage: Stage? = nil

    /// The meter runs a little past the need, so a long night shows as one.
    private var full: Double { max(needMin * 1.15, asleepMin ?? 0, 1) }
    var fill: Double { (asleepMin ?? 0) / full }
    var needAt: Double? { needMin > 0 ? needMin / full : nil }
    /// The picked stage's part of the same meter.
    var stageFill: Double? { stage.map { $0.minutes / full } }

    var text: String {
        guard let asleepMin else { return String(localized: "no sleep recorded") }
        if let stage { return "\(stage.name) · \(NoopRestRecord.duration(stage.minutes))" }
        if needMin > 0, asleepMin.rounded() > needMin.rounded() {
            return String(localized: "\(NoopRestRecord.duration(asleepMin - needMin)) over your need")
        }
        guard needMin > 0 else { return String(localized: "\(NoopRestRecord.duration(asleepMin)) asleep") }
        return String(localized: "\(NoopRestRecord.duration(asleepMin)) of the \(NoopRestRecord.duration(needMin)) you need")
    }
}

struct NoopGlanceHero: View {
    let score: NoopHeroScore
    var night: NoopGlanceNight? = nil

    private static let sphere: CGFloat = 236
    private static let meterWidth: CGFloat = 300

    private var measured: Bool { score.text != nil }
    private var color: Color {
        measured ? NoopHeroFamily.glance.dayColor(score.kind, score.fill * 100) : NoopHTMLColor.faint
    }
    /// Strain lights as much of the ball as the day was hard; recovery and sleep light all of it.
    var level: Double { !measured ? 0 : score.kind == .strain ? score.fill : 1 }

    private var word: LocalizedStringKey {
        switch score.kind {
        case .recovery: "Recovery"
        case .sleep: "Sleep score"
        case .strain: "Strain"
        }
    }

    /// The line under the meter; nil draws no line.
    private var line: String? {
        night?.text ?? score.targetText.map { String(localized: "Target \($0)") }
    }

    var body: some View {
        VStack(spacing: NoopSpace.s) {
            // The ball leaves room in its square to breathe; its word sits closer than that.
            sphere.padding(.bottom, -NoopSpace.xs)
            Text(word)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(1.2)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(NoopHTMLColor.copy)
            if night != nil || score.kind == .strain { meter.padding(.top, NoopSpace.xxs) }
            if let line {
                Text(line)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(word))
        .accessibilityValue(Text(spoken))
    }

    private var sphere: some View {
        ZStack {
            NoopInk(drawing: NoopGlanceBall(ball: Self.sphere, shades: .init(color), level: level), room: NoopGlanceSphere.room(Self.sphere))
            Group {
                if measured {
                    NoopCountUp(value: score.fill * 100,
                                format: score.kind == .strain ? { noopStrainText($0) } : { "\(Int($0.rounded()))" },
                                font: .outfit(NoopType.title1 + 24, weight: .light))
                        .foregroundStyle(NoopHTMLColor.ink)
                } else {
                    Text("—").font(NoopHTMLFont.outfit(NoopType.title1 + 24, weight: .light)).foregroundStyle(NoopQuietInk())
                }
            }
            .lineLimit(1)
            .shadow(color: .black.opacity(0.6), radius: 8)
        }
        .frame(width: Self.sphere, height: Self.sphere)
    }

    private var meter: some View {
        let meter: NoopGlanceMeter
        if let night, let stage = night.stage, let part = night.stageFill {
            // The whole night stays as a quiet run under the picked stage's own part.
            meter = NoopGlanceMeter(fill: night.fill, from: NoopHTMLColor.chevronDim, to: NoopHTMLColor.chevronDim, tick: night.needAt, part: (part, stage.color))
        } else {
            meter = NoopGlanceMeter(fill: night?.fill ?? score.fill, from: NoopGlanceSphere.Shades(color).colors[3], to: color, tick: night?.needAt, range: score.target)
        }
        return NoopInk(drawing: meter)
            .frame(height: NoopGlanceMeter.height)
            .frame(maxWidth: Self.meterWidth)
            .flipsForRightToLeftLayoutDirection(true)
    }

    private var spoken: String {
        let value = switch (score.text, score.kind) {
        case (nil, _): String(localized: "not measured")
        case (_?, .recovery): String(localized: "\(Int((score.fill * 100).rounded())) percent")
        case (let text?, _): text
        }
        return [value, line].compactMap { $0 }.joined(separator: ", ")
    }
}
