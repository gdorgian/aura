#if os(iOS)
import Biscuit
import Foundation
import StrandFitness

/// Biscuit at the table (trophies plan U-B): the app's side of `BiscuitProgressLines`. It reads the progression as
/// Progress shows it, words the line with the wearer's own numbers on the phone (nothing goes to an AI service), and
/// keeps the caps. The tab-bar Biscuit says it while Today is in front.
///
/// Debug: `--noop-biscuit-line prize|chest|tempt|streakAtRisk|comeback` says that line once on launch, with no cap,
/// from the Progress state (pair with `--noop-progress-demo full` for fixed numbers).
@MainActor
enum NoopBiscuitProgress {
    private static let stateKey = "noop.biscuit.progress.lines"

    private static var defaults: UserDefaults { .bookkeeping(moving: []) }

    static var state: BiscuitProgressLines.State {
        get { defaults.data(forKey: stateKey).flatMap { try? JSONDecoder().decode(BiscuitProgressLines.State.self, from: $0) } ?? .init() }
        set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: stateKey) } }
    }

    /// The line due now, if any.
    static func due(recovery: Double?, now: Date = Date()) -> BiscuitProgressLines.Line? {
        #if DEBUG
        if let forced = forced(now: now) { return forced }
        #endif
        let snap = NoopProgressSnapshot.current
        guard snap.loaded, NoopProgressStore.shared.wearRun != nil || snap.streak > 0 else { return nil }
        let inputs = BiscuitProgressLines.Inputs(
            now: now, trophies: snap.chaseable.filter { SoberPrivacy.shows($0.trophy) }, pinned: snap.pinned, waiting: snap.waiting.map(\.tier),
            streak: snap.streak, best: snap.best, atRisk: NoopProgressStore.shared.atRiskShare(now: now) != nil,
            restDay: ProgressTalk.restToday(recovery: recovery))
        return BiscuitProgressLines.pick(inputs, state: state, calendar: .current)
    }

    static func shown(_ line: BiscuitProgressLines.Line, now: Date = Date()) {
        BiscuitProgressLines.shown(line, state: &state, now: now, calendar: .current)
    }

    static func dismissed(now: Date = Date()) {
        BiscuitProgressLines.dismissed(state: &state, now: now, calendar: .current)
    }

    static func lapsed() {
        BiscuitProgressLines.lapsed(state: &state)
    }

    /// The line in Biscuit's voice, with the wearer's numbers.
    static func text(_ line: BiscuitProgressLines.Line, now: Date = Date()) -> String {
        switch line.kind {
        case .prize:
            guard let p = line.trophy, let next = p.next else { return "" }
            let prize = String(localized: "\(NoopTrophyLook.amount(next - p.value, p.trophy)) and \(NoopTrophyLook.name(p.trophy, tier: p.tier + 1)) is yours.")
            guard let chest = line.chest else { return prize }
            return prize + " " + String(localized: "It pays a \(chest.label.noopLocalized.lowercased()) chest.")
        case .chest:
            return String(localized: "That \((line.chest ?? .common).label.noopLocalized.lowercased()) chest isn't going to open itself.")
        case .tempt:
            guard let p = line.trophy, let next = p.next else { return "" }
            return String(localized: "\(NoopTrophyLook.name(p.trophy, tier: p.tier + 1)) is \(NoopTrophyLook.amount(next - p.value, p.trophy)) away.")
        case .streakAtRisk:
            if (NoopProgressStore.shared.wear?.freezesLeft ?? 0) > 0 {
                return String(localized: "\(line.streak) days. Band on tonight, or a freeze will hold it.")
            }
            return String(localized: "\(line.streak) days. Don't let it end on a \(now.formatted(.dateTime.weekday(.wide))). Band on.")
        case .comeback:
            return line.streak == 1 ? String(localized: "Day 1. Your best is \(line.best). Let's beat it.")
                : String(localized: "Wear your band today to start again. Your best is \(line.best).")
        }
    }

    /// What Biscuit does as it says the line.
    static func act(_ line: BiscuitProgressLines.Line) -> BiscuitAnimation {
        switch line.kind {
        case .prize, .comeback: .nod
        case .chest, .tempt: .wink
        case .streakAtRisk: .startle
        }
    }

    #if DEBUG
    private static var forcedSaid = false

    private static func forced(now: Date) -> BiscuitProgressLines.Line? {
        let args = CommandLine.arguments
        guard !forcedSaid, let i = args.firstIndex(of: "--noop-biscuit-line"), i + 1 < args.count,
              let kind = BiscuitProgressLines.Kind(rawValue: args[i + 1]) else { return nil }
        forcedSaid = true
        let snap = NoopProgressSnapshot.current
        let chase = ProgressTalk.chase(snap.trophies, pinned: snap.pinned, restDay: false)
        return BiscuitProgressLines.Line(kind: kind, trophy: chase, chest: kind == .chest ? .rare : chase.flatMap(NoopTrophyLook.nextChest),
                                         streak: kind == .comeback ? 1 : max(1, snap.streak), best: max(41, snap.best))
    }
    #endif
}
#endif
