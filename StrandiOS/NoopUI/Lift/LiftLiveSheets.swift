#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-live sheets

struct NoopLiftExerciseName: Identifiable {
    let name: String
    var id: String { name }
}

/// What the last session of an exercise held, set by set.
struct NoopLiftLastTimeSheet: View {
    let exercise: String
    let sets: [Int: LiftSetCarry]
    let units: UnitSystem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NoopSheetHeader(title: "Last time", subtitle: exercise) { dismiss() }
            if sets.isEmpty {
                Text("No earlier session of this exercise. The numbers you log today become next time's guide.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(sets.keys.sorted(), id: \.self) { i in
                    let s = sets[i]!
                    HStack {
                        Text("\(i)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .frame(width: 30, height: 30).background(Color.white.opacity(0.06), in: Circle())
                        Text(s.weightKg.map { "\(LiftFormat.shown(LiftFormat.display(fromKilograms: $0, system: units))) \(LiftFormat.weightUnit(units))" } ?? "—")
                            .frame(maxWidth: .infinity)
                        Text(s.reps.map { String(localized: "\($0) reps") } ?? "—").frame(maxWidth: .infinity)
                    }
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(NoopCanvasFill())
    }
}

/// One side of the bar as it will be loaded: plates to scale in the competition colours, largest nearest
/// the collar, and the sum in words beneath. It answers "what do I put on" at a glance across the gym.
struct NoopPlateBar: View {
    struct Load: Equatable {
        let bar: Double
        let perSide: [Double]
        let leftover: Double
        let metric: Bool
    }

    let load: Load

    /// Every standard size, for colour and height; what the lifter owns is `NoopGymKit.plates`.
    static func plates(metric: Bool) -> [Double] {
        metric ? NoopGymKit.metricPlates : NoopGymKit.imperialPlates
    }

    /// Competition colours by size: red, blue, yellow, green, then white, black and chrome for the change.
    private func color(_ p: Double) -> Color {
        let rank = Self.plates(metric: load.metric).firstIndex(of: p) ?? 6
        let metricColors = [Color(hex: 0xE5484D), Color(hex: 0x3E7BFA), Color(hex: 0xF2C94C), Color(hex: 0x3FB37F),
                            Color(hex: 0xE8ECEB), Color(hex: 0x2B2F2E), Color(hex: 0xB8C0BE)]
        let imperialColors = [Color(hex: 0x3E7BFA), Color(hex: 0xF2C94C), Color(hex: 0x3FB37F), Color(hex: 0xE8ECEB),
                              Color(hex: 0xE5484D), Color(hex: 0xB8C0BE)]
        let palette = load.metric ? metricColors : imperialColors
        return palette[min(rank, palette.count - 1)]
    }

    /// Height by weight, so a 25 reads as the big plate it is and change plates stay small.
    private func height(_ p: Double) -> CGFloat {
        let largest = Self.plates(metric: load.metric).first ?? 25
        return 22 + 30 * CGFloat(sqrt(p / largest))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                // The sleeve end of the bar, then the collar.
                Capsule().fill(Color.white.opacity(0.22)).frame(width: 26, height: 6)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.white.opacity(0.4)).frame(width: 5, height: 20)
                HStack(spacing: 2) {
                    ForEach(Array(load.perSide.enumerated()), id: \.offset) { i, p in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color(p).gradient)
                            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                            .frame(width: p >= (load.metric ? 10 : 25) ? 11 : 8, height: height(p))
                            .transition(.scale(scale: 0.4, anchor: .leading).combined(with: .opacity))
                    }
                }
                .padding(.leading, 3)
                Capsule().fill(Color.white.opacity(0.22)).frame(width: 18, height: 6)
                Spacer(minLength: 10)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Each side").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopQuietInk())
                    Text(LiftFormat.shown(load.perSide.reduce(0, +)) + " " + (load.metric ? "kg" : "lb").noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink).contentTransition(.numericText())
                }
            }
            .frame(height: 54)
            .noopAnimation(NoopMotion.snappyShort, value: load)
            Text(words.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.noopLocalized)
    }

    private var words: String {
        var groups: [(Double, Int)] = []
        for p in load.perSide {
            if let i = groups.firstIndex(where: { $0.0 == p }) { groups[i].1 += 1 } else { groups.append((p, 1)) }
        }
        let unit = load.metric ? "kg" : "lb"
        let plates = groups.map { $0.1 > 1 ? "\($0.1) × \(LiftFormat.shown($0.0))" : LiftFormat.shown($0.0) }.joined(separator: " + ")
        let extra = load.leftover > 0 ? String(localized: ", \(LiftFormat.shown(load.leftover * 2)) \(unit.noopLocalized) short of a plate pair") : ""
        return String(localized: "\(LiftFormat.shown(load.bar)) \(unit.noopLocalized) bar, then \(plates) a side\(extra)")
    }
}

/// "How hard was that?" — the session's effort on a 1–10 dial, saved with the lift.
struct NoopLiftEffortSheet: View {
    @Binding var rating: Double
    /// A cardio session reads in its own words and Aura blue; a lift keeps the warm save.
    var cardio = false
    private var saveAccent: NoopAccent {
        cardio ? NoopAccent(fill: NoopHTMLColor.blueLight, ink: NoopHTMLColor.blueInk) : NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk)
    }
    /// A few words on how it went, saved with the lift; nil where a session keeps none.
    var reflection: Binding<String>? = nil
    let save: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var writing: Bool

    private static let cardioWords: [(String, String)] = [
        ("Barely anything", "Could have kept going all day."),
        ("Very easy", "Breathing calm the whole way."),
        ("Easy", "Could hold a full conversation."),
        ("Comfortable", "Some work, nothing that asked much."),
        ("Moderate", "Talking in sentences, not paragraphs."),
        ("Working", "Steady effort that needed focus."),
        ("Hard", "A few words at a time."),
        ("Very hard", "Holding the pace took everything."),
        ("Near the limit", "Little or nothing left by the end."),
        ("Everything you had", "Could not have gone any harder."),
    ]

    private static let words: [(String, String)] = [
        ("Barely anything", "Could have done it all again without noticing."),
        ("Very easy", "Breathing calm the whole way through."),
        ("Easy", "Comfortable; plenty left in every set."),
        ("Comfortable", "Some work, nothing that asked much."),
        ("Moderate", "Noticeable effort, still well in control."),
        ("Working", "The last reps took some focus."),
        ("Hard", "A few sets got close to the edge."),
        ("Very hard", "Most sets ended near failure."),
        ("Near the limit", "Little or nothing left by the end."),
        ("Everything you had", "Could not have done another rep."),
    ]

    private var value: Int { min(10, max(1, Int(rating.rounded()))) }
    private var phrases: [(String, String)] { cardio ? Self.cardioWords : Self.words }

    static func word(_ v: Int) -> String { words[min(10, max(1, v)) - 1].0 }
    static func cardioWord(_ v: Int) -> String { cardioWords[min(10, max(1, v)) - 1].0 }

    private func color(_ v: Double) -> Color {
        v < 4 ? NoopHTMLColor.blueLight : v < 7 ? NoopHTMLColor.warm : v < 9 ? NoopHTMLColor.amber : NoopHTMLColor.red
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(cardio
                 ? "Your own read of the whole session. It sits beside the heart rate, which cannot feel the legs or the heat."
                 : "Your own read of the whole session. It sits beside the heart-rate figures, which cannot see a heavy set.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center).padding(.horizontal, 26)
            dial.frame(width: 280, height: 280).padding(.top, 10)
            VStack(spacing: 4) {
                Text(phrases[value - 1].0).font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(color(rating))
                Text(phrases[value - 1].1).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
            }
            .noopAnimation(NoopMotion.swap, value: value)
            Spacer()
            if let reflection {
                // How it felt, in the lifter's own words: what the numbers cannot hold.
                HStack(alignment: .center, spacing: 9) {
                    Image(systemName: "text.bubble").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.warm)
                    TextField("How did it feel? A line for later", text: reflection, axis: .vertical)
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1...4)
                        .focused($writing)
                        .submitLabel(.done)
                        .onSubmit { writing = false }
                        // Return finishes the line, so the keyboard closes and Save is in reach.
                        .onChange(of: reflection.wrappedValue) { _, t in
                            guard t.contains("\n") else { return }
                            reflection.wrappedValue = t.replacingOccurrences(of: "\n", with: "")
                            writing = false
                        }
                }
                .padding(.horizontal, 14).padding(.vertical, 13)
                .background(Color.white.opacity(writing ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(NoopHTMLColor.warm.opacity(writing ? 0.5 : 0), lineWidth: 0.8))
                .padding(.horizontal, 22)
                .noopAnimation(NoopMotion.swap, value: writing)
            }
            Button(action: save) {
                Text("Save workout").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                    .foregroundStyle(NoopActionFill(saveAccent, ink: true))
                    .frame(maxWidth: .infinity).frame(minHeight: 56)
                    .background(NoopActionFill(saveAccent),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(NoopHTMLPressStyle())
            .padding(.horizontal, 22).padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The pinned header every sheet uses, so the close button sits inside the sheet's corner.
        .noopSheetHeader { NoopSheetHeader(title: "How hard was that?") { dismiss() } }
        .background(NoopCanvasFill())
        .onChange(of: value) { _, v in NoopHaptics.tick(strength: Float(v - 1) / 9) }
    }

    /// A 270° arc from bottom-left to bottom-right; drag the knob or anywhere on the ring.
    private var dial: some View {
        GeometryReader { g in
            let size = min(g.size.width, g.size.height)
            let r = size / 2 - 18
            let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let start = 135.0, sweep = 270.0
            let frac = (rating - 1) / 9
            let angle = Angle(degrees: start + sweep * frac)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.white.opacity(0.07), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(start))
                    .frame(width: r * 2, height: r * 2)
                Circle().trim(from: 0, to: 0.75 * frac)
                    .stroke(AngularGradient(colors: [NoopHTMLColor.blueLight, NoopHTMLColor.warm, NoopHTMLColor.amber, NoopHTMLColor.red],
                                            center: .center, startAngle: .degrees(0), endAngle: .degrees(270)),
                            style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(start))
                    .frame(width: r * 2, height: r * 2)
                ForEach(1...10, id: \.self) { i in
                    let a = Angle(degrees: start + sweep * Double(i - 1) / 9)
                    Circle().fill(Color.white.opacity(i <= value ? 0.0 : 0.25)).frame(width: 4, height: 4)
                        .position(x: c.x + (r) * cos(a.radians), y: c.y + (r) * sin(a.radians))
                }
                Circle().fill(NoopHTMLColor.ink).frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                    .position(x: c.x + r * cos(angle.radians), y: c.y + r * sin(angle.radians))
                Text("\(value)").font(NoopHTMLFont.outfit200(84)).monospacedDigit().foregroundStyle(color(rating))
                    .contentTransition(.numericText())
                HStack {
                    Text("1"); Spacer(); Text("10")
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopQuietInk())
                .frame(width: r * 1.3).position(x: c.x, y: c.y + r * 0.92)
            }
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                var deg = atan2(v.location.y - c.y, v.location.x - c.x) * 180 / .pi
                if deg < 0 { deg += 360 }
                var rel = deg - start
                if rel < 0 { rel += 360 }
                if rel > sweep { rel = rel > sweep + (360 - sweep) / 2 ? 0 : sweep }
                rating = 1 + 9 * rel / sweep
            }.onEnded { _ in noopWithAnimation(NoopMotion.swap) { rating = rating.rounded() } })
            .accessibilityElement()
            .accessibilityLabel("Strain")
            .accessibilityValue("\(value) of 10, \(phrases[value - 1].0)")
            .accessibilityAdjustableAction { d in
                rating = d == .increment ? min(10, rating.rounded() + 1) : max(1, rating.rounded() - 1)
            }
        }
    }
}

/// A best set in this session that no earlier session of the exercise matched.
struct NoopLiftRecord: Identifiable {
    let id: String
    let exercise: String
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    let setID: String?

    static func find(now: [LiftSetRow], past: [LiftSetRow], units: UnitSystem) -> [NoopLiftRecord] {
        func e1rm(_ s: LiftSetRow) -> Double? {
            guard let w = s.weightKg, w > 0, let r = s.reps, r > 0, r <= 12 else { return nil }
            return w * (1 + Double(r) / 30)
        }
        func kg(_ v: Double) -> String { "\(LiftFormat.shown(LiftFormat.display(fromKilograms: v, system: units))) \(LiftFormat.weightUnit(units))" }
        var out: [NoopLiftRecord] = []
        for exercise in NSOrderedSet(array: now.map(\.exercise)).array.compactMap({ $0 as? String }) {
            let mine = now.filter { $0.exercise == exercise }
            let before = past.filter { $0.exercise == exercise }
            guard !before.isEmpty else { continue }
            if let top = mine.filter({ ($0.weightKg ?? 0) > 0 }).max(by: { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) }),
               let w = top.weightKg, let old = before.compactMap(\.weightKg).max(), w > old {
                out.append(.init(id: "\(exercise)-heaviest", exercise: exercise, title: "Heaviest lift",
                                 detail: "\(kg(w)) · +\(kg(w - old))", symbol: "arrow.up", tint: NoopHTMLColor.warm, setID: top.id))
            }
            if let top = mine.max(by: { (e1rm($0) ?? 0) < (e1rm($1) ?? 0) }), let v = e1rm(top),
               let old = before.compactMap(e1rm).max(), v > old + 0.01 {
                out.append(.init(id: "\(exercise)-e1rm", exercise: exercise, title: "Best estimated max",
                                 detail: "\(kg(v.rounded())) · +\(kg((v - old).rounded()))", symbol: "bolt.fill",
                                 tint: NoopHTMLColor.blueLight, setID: top.id))
            }
            if let top = mine.max(by: { ($0.reps ?? 0) < ($1.reps ?? 0) }), let r = top.reps,
               (top.weightKg ?? 0) == 0, let old = before.filter({ ($0.weightKg ?? 0) == 0 }).compactMap(\.reps).max(), r > old {
                out.append(.init(id: "\(exercise)-reps", exercise: exercise, title: "Most reps",
                                 detail: String(localized: "\(r) reps · +\(r - old)"), symbol: "repeat", tint: NoopHTMLColor.green, setID: top.id))
            }
            let volume = mine.compactMap(\.volumeKg).reduce(0, +)
            let sessions = Dictionary(grouping: before, by: \.sessionId).values.map { $0.compactMap(\.volumeKg).reduce(0, +) }
            if volume > 0, let old = sessions.max(), volume > old {
                out.append(.init(id: "\(exercise)-volume", exercise: exercise, title: "Most volume",
                                 detail: "\(kg(volume)) · +\(kg(volume - old))", symbol: "square.stack.3d.up.fill",
                                 tint: NoopHTMLColor.blush, setID: nil))
            }
        }
        return out
    }
}
#endif
