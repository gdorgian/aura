import StrandAnalytics
import SwiftUI

// MARK: - Neon's cards, from the app's own readings

/// The night's stages in four lanes: awake, REM, light and deep from the top.
struct NoopNeonStageBars: View {
    let runs: [NoopRestRecord.StageRun]
    /// The one stage to show; the others stand back.
    var selected: Int? = nil
    /// Awake, light, REM, deep, as the app counts them. Each keeps 3:1 on every Neon fill a stage chart stands on.
    static let colors = [Color(hex: 0xF6F3FF), Color(hex: 0xCFCBFF), Color(hex: 0x7BD8FF), Color(hex: 0xD799FF)]

    var body: some View {
        Canvas { context, size in
            let lane = size.height / 4, bar = lane * 0.80
            for run in runs where run.to > run.from {
                let x = CGFloat(run.from) * size.width, width = CGFloat(run.to - run.from) * size.width
                let row = CGFloat([0, 2, 1, 3][min(max(run.stage, 0), 3)])
                let rect = CGRect(x: x + 0.6, y: row * lane + (lane - bar) / 2, width: max(2.4, width - 1.2), height: bar)
                context.fill(Path(roundedRect: rect, cornerRadius: min(4.5, rect.width / 2), style: .continuous), with: .color(Self.colors[min(max(run.stage, 0), 3)].opacity(selected == nil || selected == run.stage ? 1 : 0.18)))
            }
        }
        .accessibilityHidden(true)
    }

    /// A night kept as equal slices, as runs.
    static func runs(_ slices: [Int]) -> [NoopRestRecord.StageRun] {
        slices.enumerated().reduce(into: []) { runs, slice in
            let from = Double(slice.offset) / Double(slices.count), to = Double(slice.offset + 1) / Double(slices.count)
            if let last = runs.last, last.stage == slice.element {
                runs[runs.count - 1] = NoopRestRecord.StageRun(stage: last.stage, from: last.from, to: to)
            } else {
                runs.append(NoopRestRecord.StageRun(stage: slice.element, from: from, to: to))
            }
        }
    }
}

/// Last night across the page, under the moon: time asleep, the stages, and when it started and ended.
struct NoopNeonNightCard: View {
    let title: String
    let figure: String
    let fellAsleep: String?
    let woke: String?
    let need: String?
    let runs: [NoopRestRecord.StageRun]
    var selected: Int? = nil
    var end = NoopNeonTitle.End.opens
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopNeonTitle(text: title, end: end)
            NoopNeonFigure(text: figure).padding(.top, 1)
            Spacer(minLength: NoopSpace.s)
            if !runs.isEmpty { NoopNeonStageBars(runs: runs, selected: selected).frame(height: 54) }
            HStack(spacing: NoopSpace.xs) {
                if let fellAsleep { Text(verbatim: fellAsleep) }
                Spacer(minLength: 0)
                if let need { Text(verbatim: need).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(-1) }
                Spacer(minLength: 0)
                if let woke { Text(verbatim: woke) }
            }
            .noopCardFont(.sans(14)).tracking(0.2).monospacedDigit().lineLimit(1).padding(.top, 9)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 15)
        .frame(maxWidth: .infinity, minHeight: (type > .large ? 224 : 214) - (runs.isEmpty ? 54 : 0), alignment: .leading)
        .background {
            NoopNeonGround(topic: .sleep) { size in
                // As wide as the title: a past night's is its whole date.
                let wide = min(size.width, max(180, 18 + NoopNeonType.width(title, 15.5 * (type > .large ? 1.12 : 1)) + 22))
                return NeonWords(areas: [CGRect(x: 0, y: 16, width: wide, height: 24), CGRect(x: 0, y: size.height - 37, width: size.width, height: 24)],
                          figures: [CGRect(x: 0, y: 50, width: 180, height: 40)],
                          marks: runs.isEmpty ? [] : [CGRect(x: 18, y: size.height - 96, width: size.width - 36, height: 56)])
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: NoopNeonGround.radius, style: .continuous))
    }
}

/// The night's five signals as one figure, how many stand in their own zone, and which do not.
struct NoopNeonVitalsCard: View {
    let vitals: [NoopVital]
    /// False until the day has been read: the sentence waits, so a full morning never opens on the empty one.
    var loaded = true

    private var facts: NoopOutlineHealthCard { NoopOutlineHealthCard(vitals: vitals, loaded: loaded) }

    /// "4/5": the judged signals inside their zone out of the judged ones; nil before any can be judged.
    static func figure(_ vitals: [NoopVital]) -> String? {
        let marks = vitals.map { NoopOutlineHealthCard.mark($0) }
        let inside = marks.filter { if case .inside = $0 { true } else { false } }.count
        let outside = marks.filter { if case .outside = $0 { true } else { false } }.count
        return inside + outside == 0 ? nil : "\(inside)/\(inside + outside)"
    }

    var body: some View {
        let figure = Self.figure(vitals)
        NoopNeonRow(title: String(localized: "Vitals"), figure: figure ?? (vitals.isEmpty ? "" : "—"), topic: .vitals, word: facts.sentence,
                    lit: figure != nil, lines: 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Vitals"))
            .accessibilityValue(Text(verbatim: facts.spoken))
    }
}
