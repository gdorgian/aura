import SwiftUI

// MARK: - The day over the week
//
// The week stays on top. Under it, the week as seven threads; over them, the day as a sheet. Pull the sheet
// down and it rests as one line above the tab bar (what is on now, or next), the whole week behind it. Pull it
// up, or tap that line, and the day comes back. The drag follows the finger and keeps its speed into the spring.

struct NoopDayBoard: View {
    @Binding var day: String
    /// The day still open (`NoopCycleDay`).
    let today: String
    var navigation: NoopNavigation
    let changed: () -> Void
    let showToast: (String, @escaping () async -> Void) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0: the day covers the week. 1: it rests as a line above the tab bar.
    @State private var settled: CGFloat = 0
    /// The live position while a finger holds the sheet.
    @State private var live: CGFloat?
    @State private var dragFrom: CGFloat = 0
    @State private var axis: Axis?
    /// Which way the last day change went, for the slide.
    @State private var forward = true

    /// The tab bar and the space it keeps.
    private static let tabBar: CGFloat = 104
    /// What shows of the day when it rests: the grabber and one line.
    private static let peek: CGFloat = 86
    private static let stripHeight: CGFloat = 72

    var body: some View {
        GeometryReader { geo in
            let top = Self.stripHeight + 12
            let travel = max(1, geo.size.height - top - Self.tabBar - Self.peek)
            // A split window (the iPhone Duo open): the week before the fold, all of it in view, and the day after it,
            // open, so neither side sits empty and nothing is pulled across the crease (Duo review, 18 Dec 2026:
            // the day covered both sides over a blank week, its grabber on the fold and its last ring under the rail).
            NoopSplitSwitch {
                ZStack(alignment: .top) {
                    NoopWeekPager(selected: day, today: today, boardHeight: geo.size.height - top - Self.tabBar, reveal: 1,
                                  pick: { select($0, open: false) }, open: { select($0, open: true) })
                        .modifier(NoopSecondPaneColumn(on: true, first: true))
                    face(peek: 0) {}
                        .clipped()
                        .frame(height: geo.size.height)
                        .modifier(NoopSecondPaneColumn(on: true))
                }
            } single: {
                let progress = live ?? settled
                ZStack(alignment: .top) {
                    // The week comes forward as the day goes down.
                    NoopWeekPager(selected: day, today: today, boardHeight: travel - 12, reveal: min(1, max(0, progress)),
                                  pick: { select($0, open: false) }, open: { select($0, open: true) })
                    sheet(progress: progress, travel: travel)
                        .frame(height: geo.size.height - top)
                        .offset(y: top + max(-24, progress * travel))
                }
            }
        }
        .onChange(of: day) { old, new in forward = new > old }
    }

    /// The day's timeline, sliding in from the side the day moved to.
    private func face(peek: CGFloat, open: @escaping () -> Void) -> some View {
        NoopTimelineFace(day: day, isToday: day == today, changed: changed, showToast: showToast,
                         navigation: navigation, peek: peek, openDay: open)
            .id(day)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
    }

    // MARK: The sheet

    private func sheet(progress: CGFloat, travel: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(live == nil ? 0.22 : 0.4))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
                .gesture(drag(travel: travel))
                .accessibilityElement()
                .accessibilityLabel(settled > 0.5 ? "Show the day" : "Show the week")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { snap(to: settled > 0.5 ? 0 : 1, velocity: 0, travel: travel) }
            face(peek: progress) { snap(to: 0, velocity: 0, travel: travel) }
            // Resting, the whole line is a handle: a drag lifts the day, a tap opens it.
            .overlay(alignment: .top) {
                if progress > 0.5 {
                    Color.clear
                        .frame(height: Self.peek - 22)
                        .contentShape(Rectangle())
                        .gesture(drag(travel: travel))
                        .onTapGesture { snap(to: 0, velocity: 0, travel: travel) }
                        .padding(.trailing, 64)
                }
            }
        }
        .clipped()
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                .fill(NoopThemeFill(part: .page))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.14), .clear], startPoint: .top, endPoint: .center),
                                      lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.55 * Double(min(1, progress * 3))), radius: 28, y: -6)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: Moving the sheet

    /// Up and down moves the sheet; across moves the day.
    private func drag(travel: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                if axis == nil {
                    axis = abs(value.translation.height) >= abs(value.translation.width) ? .vertical : .horizontal
                    if axis == .vertical {
                        dragFrom = settled
                        NoopHaptics.play(.lift)
                    }
                }
                guard axis == .vertical else { return }
                let raw = dragFrom + value.translation.height / travel
                // Past either end it gives, a little, like a rubber band.
                let banded = raw < 0 ? raw * 0.25 : raw > 1 ? 1 + (raw - 1) * 0.25 : raw
                if let before = live, (before < 0.5) != (banded < 0.5) { NoopHaptics.play(.tick) }
                live = banded
            }
            .onEnded { value in
                defer { axis = nil }
                if axis == .horizontal {
                    guard abs(value.translation.width) > 50 || abs(value.predictedEndTranslation.width) > 160 else { return }
                    step(value.translation.width < 0 ? 1 : -1)
                    return
                }
                let current = live ?? settled
                let thrown = dragFrom + value.predictedEndTranslation.height / travel
                let target: CGFloat = thrown > 0.5 ? 1 : 0
                let velocity = (value.predictedEndTranslation.height - value.translation.height) / travel
                snap(to: target, velocity: velocity / max(0.05, abs(target - current)), travel: travel)
            }
    }

    private func snap(to target: CGFloat, velocity: CGFloat, travel: CGFloat) {
        let animation: Animation = reduceMotion
            ? .easeOut(duration: 0.2)
            : .interpolatingSpring(duration: 0.42, bounce: 0.16, initialVelocity: Double(min(8, max(-8, velocity))))
        withAnimation(animation) {
            settled = target
            live = nil
        }
        NoopHaptics.play(target == 1 ? .settle : .land)
    }

    /// The next or previous day. The future is open now: it is where plans go.
    private func step(_ by: Int) {
        guard let date = Repository.dayKeyDate(day),
              let moved = Calendar.current.date(byAdding: .day, value: by, to: date) else { return }
        select(Repository.localDayKey(moved), open: false)
    }

    private func select(_ key: String, open: Bool) {
        guard key != day else { return }
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.swap) { day = key }
        if open, settled > 0 { withAnimation(NoopMotion.settle) { settled = 0 } }
    }
}
