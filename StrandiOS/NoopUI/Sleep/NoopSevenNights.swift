#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

/// Sleep's last seven nights against the need, on Today too for those who put it there. An older night on Sleep moves
/// the strip back in whole weeks.
struct NoopSevenNightsCard: View {
    let rest: NoopRestRecord
    /// Days back at the strip's newest bar: 0 for the last seven days.
    var base = 0
    /// The lit bar.
    let selected: Int?
    /// A night was tapped: how many days back it is.
    let pick: (Int) -> Void
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    private var isNightWorker: Bool { NoopScheduleInference.isNightWorker(kind: scheduleKind) }

    var body: some View {
        if theme.lightsCards { glow } else { plain }
    }

    /// The same seven nights in Glow and Outline: bars against the dashed need, the night that ended today in Glow's
    /// lime or, in Outline, in the full colour.
    private var glow: some View {
        let tone = theme.recipe?.tone(.night) ?? NoopGlowTopic.night.bright
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                let title = (base > 0 ? (isNightWorker ? String(localized: "That week's sleeps") : String(localized: "That week"))
                             : isNightWorker ? "Your last seven sleeps" : "Your last seven").noopLocalized
                if let recipe = theme.recipe, recipe.titles == .page {
                    NoopKitTitle(recipe: recipe, text: title, topic: .night, symbol: nil)
                } else {
                    Text(title).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                if rest.phase == .ready {
                    Text(theme.recipe?.dotted == true ? "line: your baseline need, \(NoopRestRecord.duration(rest.needMin))"
                                                      : "dashes \u{2014} your baseline need, \(NoopRestRecord.duration(rest.needMin))")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
            }
            .noopKitHead(inset: 22)
            NoopGlowBars(bars: bars.enumerated().map { index, night in
                NoopGlowBar(id: index, value: night.value > 0 ? night.value : nil, label: night.day.noopLocalized,
                            figure: night.value > 0 ? String(format: "%.1f", locale: AppLanguage.activeLocale, night.value) : "",
                            isNow: base == 0 && index == bars.count - 1,
                            lifted: index == selected && night.value > 0,
                            spoken: night.value > 0 ? String(localized: "\(night.name), \(NoopRestRecord.duration(night.value * 60))") : night.name)
            }, height: theme.recipe?.dotted == true ? 121 : 96, line: needHours > 0 ? needHours : nil, color: tone.opacity(theme.outlines ? 0.42 : 0.6),
                         now: theme.outlines ? tone : NoopGlowColor.now) { index in
                pick(base + bars.count - 1 - index)
            }
            .dynamicTypeSize(.large)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: .night, strong: true) }
        .noopKitHeaded()
        .noopKitOpen(inset: 22)
    }

    private var plain: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                NoopSectionLabel(base > 0 ? (isNightWorker ? String(localized: "That week's sleeps") : String(localized: "That week"))
                                 : isNightWorker ? "Your last seven sleeps" : "Your last seven")
                Spacer()
                HStack(spacing: 8) {
                    // Production's need is the app's planning target, not a measured personal need: no "own", and no
                    // chip counting nights toward it.
                    if rest.phase == .ready {
                        Text("dashes \u{2014} your baseline need, \(NoopRestRecord.duration(rest.needMin))")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .multilineTextAlignment(.trailing)
            }

            GeometryReader { proxy in
                ZStack(alignment: .bottom) {
                    Canvas { context, size in
                        var need = Path()
                        let y = size.height - (23.5 + 96 * min(8.4, needHours) / 8.4)
                        need.move(to: CGPoint(x: 0, y: y))
                        need.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(need, with: .color(NoopHTMLColor.night.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    }
                    .allowsHitTesting(false)

                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { index, night in
                            let lit = index == (selected ?? -1) && night.value > 0
                            Button {
                                pick(base + bars.count - 1 - index)
                            } label: {
                                VStack(spacing: 6) {
                                    // One line, wider than its bar if it must ("6,8 ч"): wrapped, it was a tall blob. Drawn
                                    // over its row so a wide pill never widens the bar under it.
                                    Color.clear.frame(height: 18).overlay {
                                        Text(lit ? String(format: "%.1fh".noopLocalized, locale: AppLanguage.activeLocale, night.value) : "")
                                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                            .foregroundStyle(NoopHTMLColor.ink)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                            .fixedSize()
                                            .frame(minHeight: 18)
                                            .padding(.horizontal, lit ? 7 : 0)
                                            .background(lit ? Color(hex: 0x6E7DB8).opacity(0.9) : .clear, in: Capsule())
                                    }
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(
                                            lit
                                                ? LinearGradient(colors: [Color(hex: 0xA9B6E8), Color(hex: 0x6E7DB8)], startPoint: .top, endPoint: .bottom)
                                                : LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                                        )
                                        .frame(height: max(night.value > 0 ? 4 : 0, 96 * min(8.4, night.value) / 8.4))
                                        .overlay(alignment: .top) {
                                            if !lit, night.value >= 1.5 {
                                                Text(String(format: "%.1f", locale: AppLanguage.activeLocale, night.value))
                                                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit()
                                                    .foregroundStyle(NoopHTMLColor.copy)
                                                    .padding(.top, 7)
                                            }
                                        }
                                        .shadow(color: lit ? Color(hex: 0x6E7DB8).opacity(0.35) : .clear, radius: 9, y: 5)
                                    Text(night.day.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.caption, weight: lit ? .semibold : .medium))
                                        .foregroundStyle(lit ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(NoopPlainHitStyle())
                            .disabled(night.value <= 0)
                            .accessibilityLabel(night.value > 0 ? String(localized: "\(night.name), \(NoopRestRecord.duration(night.value * 60))") : night.name)
                            .accessibilityAddTraits(lit ? .isSelected : [])
                        }
                    }
                }
                .frame(width: proxy.size.width, height: 148, alignment: .bottom)
            }
            .frame(height: 148)
            // Bar labels sit on the chart's own geometry, so they keep the design size.
            .dynamicTypeSize(.large)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 16)
        .padding(.bottom, 13)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }

    /// Oldest to newest; hours asleep, 0 for a day with no night.
    private var bars: [(day: String, name: String, value: Double)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let count = rest.slots.count
        return (0..<count).map { index in
            let back = base + count - 1 - index
            let date = calendar.date(byAdding: .day, value: -back, to: today) ?? today
            let night = base == 0 ? rest.slots[index] : rest.older[Repository.localDayKey(date)]
            let letter = NoopWeekdayText.initial(of: date, calendar: calendar)
            let name = calendar.weekdaySymbols[calendar.component(.weekday, from: night?.endDate ?? date) - 1]
            return (night?.weekdayLetter ?? letter, name, (night?.asleepMin ?? 0) / 60)
        }
    }

    private var needHours: Double { rest.needMin / 60 }
}
#endif
