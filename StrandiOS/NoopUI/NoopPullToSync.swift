import SwiftUI

/// What Today's pull to sync can do right now.
enum NoopPullSyncState: Equatable {
    /// The strap is ready: letting go starts a sync.
    case ready
    /// The strap is not ready yet: letting go queues a sync for when it connects.
    case waiting
    /// A sync is already running.
    case syncing
    /// The strap's firmware holds its history back (`StrapHistoryHold`).
    case held

    /// Letting go past the line does something.
    var acts: Bool { self == .ready || self == .waiting }
}

/// A page's pull to sync: its state, the line shown after a pulled sync ends, and what letting go does.
struct NoopPullSync {
    var state: NoopPullSyncState
    var result: String?
    var action: () -> Void
}

/// How far the page must be pulled before letting go syncs.
enum NoopPullSyncMetrics {
    static let threshold: CGFloat = 110
    static let ticks = 16
    static let ringSize: CGFloat = 34
    /// Where the pulled gap begins: below the status area.
    static let gapTop: CGFloat = 62
    /// The result line floats just under the page header, never over it.
    static let resultTop: CGFloat = 100
}

/// Fires the action when the finger lets go past the line. The page then springs back on its own, so
/// nothing waits on the sync; the battery pill's sync line shows it running.
@available(iOS 18.0, *)
struct NoopPullRelease: ViewModifier {
    let sync: NoopPullSync
    let overscroll: NoopOverscroll

    func body(content: Content) -> some View {
        content.onScrollPhaseChange { old, new in
            guard old == .interacting, new != .interacting,
                  overscroll.pull >= NoopPullSyncMetrics.threshold, sync.state.acts else { return }
            overscroll.released = true
            sync.action()
        }
    }
}

/// A backlog of strap history coming in: "42% read · About 5 min left" over "Read up to Tuesday 14:00". Drawn in the
/// sync caption in Strap controls and Today's pull, and reads the progress itself, so a step redraws only these lines.
struct NoopSyncProgress: View {
    var bar = true

    /// What is known now; nil during an everyday sync. `--noop-strap-demo syncing` stands in for a strap.
    @MainActor static var shown: HistoryCatchUpStore.Shown? {
        NoopStrapDemo.current == .syncing ? NoopStrapDemo.catchUp : HistoryCatchUpStore.shared.shown
    }

    var body: some View {
        if let shown = Self.shown {
            VStack(spacing: NoopSpace.xxs) {
                if bar, let percent = shown.percent {
                    NoopProgressBar(progress: Double(percent) / 100, color: NoopHTMLColor.blueLight, height: 4)
                        .padding(.bottom, NoopSpace.xxs)
                        .accessibilityHidden(true)
                }
                if let progress = shown.progress {
                    Text(progress).foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
                }
                if let reached = shown.reached {
                    Text(reached).foregroundStyle(NoopQuietInk())
                }
            }
            .font(NoopHTMLFont.sans(NoopType.caption))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The ring in the gap the pull opens, and the line that drops in when a pulled sync ends.
struct NoopPullRing: View {
    let sync: NoopPullSync
    var overscroll: NoopOverscroll
    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = 0
    @State private var armed = false

    private var progress: CGFloat { min(1, overscroll.pull / NoopPullSyncMetrics.threshold) }

    var body: some View {
        ZStack(alignment: .top) {
            if overscroll.pull > 4 {
                VStack(spacing: 8) {
                    ring
                    if sync.state == .syncing, NoopSyncProgress.shown != nil {
                        NoopSyncProgress(bar: false)
                    } else {
                        Text(label)
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                            .foregroundStyle(overscroll.released || (armed && sync.state.acts) ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                            .contentTransition(.opacity)
                    }
                }
                .opacity(Double(min(1, overscroll.pull / 50)))
                .frame(maxWidth: .infinity)
                .frame(height: overscroll.pull, alignment: .center)
                .padding(.top, NoopPullSyncMetrics.gapTop)
                .clipped()
            }
            if let result = sync.result {
                Text(result)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .noopPopupGlass(Capsule())
                    .padding(.top, NoopPullSyncMetrics.resultTop)
                    .transition(reduceMotion ? .opacity
                                : .scale(scale: 0.9, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(NoopMotion.pop, value: sync.result)
        .allowsHitTesting(false)
        .onChange(of: Int(progress * CGFloat(NoopPullSyncMetrics.ticks))) { _, now in step(to: now) }
        .onChange(of: overscroll.pull == 0) { _, rest in if rest { overscroll.released = false } }
        .accessibilityHidden(true)
    }

    private var ring: some View {
        let count = NoopPullSyncMetrics.ticks
        return ZStack {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i < lit || overscroll.released ? tickColor : NoopHTMLColor.chevronDim)
                    .frame(width: 2, height: 7)
                    .offset(y: -NoopPullSyncMetrics.ringSize / 2)
                    .rotationEffect(.degrees(Double(i) / Double(count) * 360))
            }
        }
        .frame(width: NoopPullSyncMetrics.ringSize, height: NoopPullSyncMetrics.ringSize)
        .scaleEffect(armed && sync.state.acts && !reduceMotion ? 1.14 : 1)
        .animation(NoopMotion.overshoot, value: armed)
    }

    private var tickColor: Color {
        if overscroll.released { return sync.state == .waiting ? NoopHTMLColor.faint : accent.fill }
        return switch sync.state {
        case .ready: armed ? accent.fill : NoopHTMLColor.inkSoft
        case .waiting, .syncing, .held: NoopHTMLColor.faint
        }
    }

    private var label: LocalizedStringKey {
        if overscroll.released { return sync.state == .waiting ? "Syncs when your strap connects" : "Syncing" }
        return switch sync.state {
        case .ready: armed ? "Let go to sync" : "Pull to sync"
        case .waiting: armed ? "Syncs when your strap connects" : "Pull to sync"
        case .syncing: "Already syncing"
        case .held: "Strap is holding its history"
        }
    }

    /// One tick lights per step of the pull; a light click every quarter, and a firm one closes the ring.
    private func step(to now: Int) {
        guard !overscroll.released else { lit = now; return }
        let count = NoopPullSyncMetrics.ticks
        let rising = now > lit
        lit = now
        let full = now >= count
        if full != armed {
            armed = full
            if full && sync.state.acts { NoopHaptics.detent(strength: 1, latched: true) }
            return
        }
        // A light click at each quarter on the way, like a dial's detents; never on the way back.
        let quarter = count / 4
        guard rising, sync.state.acts, now > 0, now % quarter == 0 else { return }
        NoopHaptics.detent(strength: Float(now / quarter) / 3)
    }
}
