import Foundation
import StrandFitness
import SwiftUI

// MARK: - The daily target and the balance of push and pull

/// The daily targets, one per move that has one, kept as one JSON string so they ride the backup under one key.
@MainActor
enum NoopTallyTargets {
    static let key = "noop.tally.targets"

    static var all: [String: TallyTarget] { read(UserDefaults.standard.string(forKey: key) ?? "") }

    nonisolated static func read(_ raw: String) -> [String: TallyTarget] {
        (try? JSONDecoder().decode([String: TallyTarget].self, from: Data(raw.utf8))) ?? [:]
    }

    static func set(_ target: TallyTarget?, for e: Tally.Exercise) {
        var t = all
        t[e.key] = target
        write(t)
        TallyLoggingHook.republish()
    }

    /// Judge the week just gone, once, for every move (`TallyTarget.settled`). `byDay` reaches back two weeks;
    /// `today` is Aura's own day, so a Sunday evening that runs past midnight still belongs to its week.
    static func settle(_ byDay: [String: [Date: Int]], today: Date) {
        let before = all
        guard !before.isEmpty else { return }
        let after = Dictionary(uniqueKeysWithValues: before.map { key, t in
            (key, t.settled(byDay: byDay[key] ?? [:], now: today, calendar: .current))
        })
        if after != before { write(after) }
    }

    private static func write(_ targets: [String: TallyTarget]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(targets) else { return }
        UserDefaults.standard.setIfChanged(String(decoding: data, as: UTF8.self), forKey: key)
    }
}

/// Today against the target: the count inside, the ring closing around it.
struct NoopTallyRing: View {
    let count: Int
    let target: Int
    let exercise: Tally.Exercise
    let hue: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let share = target > 0 ? min(1, Double(count) / Double(target)) : 0
        ZStack {
            Circle().inset(by: 1.5).stroke(hue.opacity(0.18), lineWidth: 3)
            if share > 0 {
                Circle().inset(by: 1.5).trim(from: 0, to: share)
                    .stroke(hue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(exercise.seconds ? Tally.holdText(count) : "\(count)")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                .foregroundStyle(count > 0 ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 5)
        }
        .animation(reduceMotion ? nil : NoopMotion.settle, value: count)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Tally.amountText(count, of: exercise)) of \(Tally.amountText(target, of: exercise)) today"))
    }
}

/// The target on a move's own sheet: none yet, or the amount with its weekly step up.
struct NoopTallyTargetEditor: View {
    let exercise: Tally.Exercise
    let summary: Tally.Summary
    let today: Int
    let hue: Color
    @AppStorage(NoopTallyTargets.key) private var raw = ""

    private var step: Int { exercise.seconds ? 15 : 5 }

    var body: some View {
        if let target = NoopTallyTargets.read(raw)[exercise.key] {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(spacing: NoopSpace.m) {
                    NoopTallyRing(count: today, target: target.amount, exercise: exercise, hue: hue).frame(width: 48, height: 48)
                    Text("\(Tally.amountText(target.amount, of: exercise)) a day")
                        .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: 0)
                    stepButton("minus", "Less") { change(target, to: ((target.amount - 1) / step) * step) }
                    stepButton("plus", "More") { change(target, to: (target.amount / step + 1) * step) }
                }
                if let from = target.raisedFrom {
                    Text("Up from \(Tally.amountText(from, of: exercise)): you met it on most days last week.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(hue).fixedSize(horizontal: false, vertical: true)
                }
                NoopToggleRow(title: "5% more after a good week",
                              subtitle: "Only when you met it on at least four days of the week. A missed week changes nothing.",
                              isOn: Binding(get: { target.stepsUp }, set: { on in
                                  var t = target
                                  t.stepsUp = on
                                  NoopTallyTargets.set(t, for: exercise)
                              }))
                NoopActionButton(title: "Remove the target", variant: .plain, size: .small, fullWidth: false) {
                    NoopTallyTargets.set(nil, for: exercise)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text("A number to reach each day, with a ring on the card.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                NoopActionButton(title: "Set a daily target", size: .small, fullWidth: false) {
                    let first = TallyTarget.suggested(byDay: summary.byDay, step: step, now: Date(), calendar: .current)
                    NoopTallyTargets.set(TallyTarget(amount: first, now: NoopCycleDay.dayStart(), calendar: .current), for: exercise)
                }
            }
        }
    }

    private func change(_ target: TallyTarget, to amount: Int) {
        guard amount >= step, amount <= 5_000 else { return }
        var t = target
        t.set(amount, now: NoopCycleDay.dayStart(), calendar: .current)
        NoopTallyTargets.set(t, for: exercise)
    }

    private func stepButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        NoopIconButton(systemImage: symbol, label: label, action: action).buttonRepeatBehavior(.enabled)
    }
}

/// Push against pull over four weeks, Lift and Tally together, beside the wearer's own usual.
struct NoopPushPullLine: View {
    let balance: PushPullBalance
    private static let push = Color(hex: 0xFF8A5B), pull = Color(hex: 0x3FD3E8)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    Capsule().fill(Self.push)
                        .frame(width: max(4, (g.size.width - 2) * CGFloat(balance.push) / CGFloat(balance.push + balance.pull)))
                    Capsule().fill(Self.pull)
                }
            }
            .frame(height: 4)
            .accessibilityHidden(true)
            Text("\(balance.push) push and \(balance.pull) pull sets in 4 weeks")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
            if let lean = balance.lean {
                Group {
                    switch lean {
                    case .usual: Text("Close to your usual balance.")
                    case .morePush: Text("More pushing than your usual.")
                    case .morePull: Text("More pulling than your usual.")
                    }
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
