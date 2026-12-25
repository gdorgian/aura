#if os(iOS)
import SwiftUI
import UIKit

/// One tick per detent a scroll passes, spaced so a fast fling stays a run of ticks and never a buzz.
@MainActor
enum NoopScrollDetent {
    private static var last = Date.distantPast

    static func pass() {
        let now = Date()
        guard now.timeIntervalSince(last) > 0.045 else { return }
        last = now
        NoopHaptics.play(.tick)
    }
}

/// The Fitness home's days. They slide under a fixed marker and the day beneath it is the one shown,
/// so moving through time is one continuous gesture, a day and a tick at a time.
struct NoopFitnessDayStrip: View {
    let sessions: [NoopFitnessSession]
    let plans: [NoopFitnessSettings.Plan]
    @Binding var selected: Date
    /// The day still open (`NoopCycleDay`): after midnight, before the next sleep, it is yesterday's date.
    var today: Date = Calendar.current.startOfDay(for: Date())

    var body: some View {
        VStack(spacing: NoopSpace.xxs) {
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 7))
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .accessibilityHidden(true)
            // Sized by a real pill, so the strip's height follows the type.
            NoopFitnessDayPill(date: today, sessions: [], planned: false, isToday: true)
                .hidden()
                .overlay {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                                .strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.6))
                            .frame(width: geo.size.width / NoopDayStrip.visibleDays - NoopDayStrip.pillGap)
                            .frame(maxWidth: .infinity)
                    }
                    .allowsHitTesting(false)
                    NoopDayStrip(sessions: sessions, plans: plans, selected: $selected, today: today)
                        .mask {
                            LinearGradient(stops: [.init(color: .black.opacity(0.2), location: 0),
                                                   .init(color: .black, location: 0.16),
                                                   .init(color: .black, location: 0.84),
                                                   .init(color: .black.opacity(0.2), location: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                }
                .overlay(alignment: selected < today ? .trailing : .leading) {
                    if selected != today {
                        NoopIconButton(systemImage: selected < today ? "arrow.right" : "arrow.left", size: .small,
                                       label: "Back to today") { selected = today }
                            // Solid, so the day sliding beneath it never shows through.
                            .background(Circle().fill(NoopHTMLColor.canvas).frame(width: NoopControlSize.small.height, height: NoopControlSize.small.height))
                            .padding(.horizontal, NoopSpace.xs)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .noopAnimation(NoopMotion.quick, value: selected == today)
        }
    }
}

struct NoopFitnessDayPill: View {
    let date: Date
    let sessions: [NoopFitnessSession]
    let planned: Bool
    var isToday = false
    var isSelected = false
    /// The strip's cells stand outside the page's environment.
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    var body: some View {
        VStack(spacing: 6) {
            Text(Self.letter(date))
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .foregroundStyle(NoopQuietInk())
            Text("\(Calendar.current.component(.day, from: date))")
                .font(NoopHTMLFont.outfit(NoopType.body, weight: isToday ? .medium : .regular))
                .foregroundStyle(isToday ? theme.main?.words ?? NoopHTMLColor.blueLight : NoopHTMLColor.ink)
            mark
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(sessions.isEmpty ? "" : String(localized: "\(sessions.count) sessions"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var mark: some View {
        ZStack {
            Circle()
                .fill(sessions.first.map { NoopFitnessSessionRow.tint($0).opacity(0.2) } ?? Color.white.opacity(0.04))
            if sessions.isEmpty && planned {
                Circle().strokeBorder(NoopHTMLColor.volt.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                NoopSportIcon(sport: NoopSportIcon.strength, size: 11, color: NoopHTMLColor.volt.opacity(0.8))
            } else if sessions.isEmpty {
                Circle().strokeBorder(Color.white.opacity(date > Date() ? 0.12 : 0.0),
                                      style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            } else if let first = sessions.first {
                NoopSportIcon(sport: NoopFitnessSessionRow.sport(first), size: 13, color: NoopFitnessSessionRow.tint(first))
            }
        }
        .frame(width: 26, height: 26)
        .overlay(alignment: .topTrailing) {
            if sessions.count > 1 {
                Text("\(sessions.count)")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .bold)).foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 14, height: 14).background(NoopHTMLColor.ink, in: Circle())
                    .offset(x: 5, y: -4)
            }
        }
    }

    private static func letter(_ d: Date) -> String {
        NoopWeekdayText.initial(of: d)
    }
}

// MARK: - Scrolling (UIKit)

/// A collection view that reports a new size, and again once the layout for it has run.
final class NoopSizedCollectionView: UICollectionView {
    var onSize: ((CGSize) -> Void)?
    var onPlaced: (() -> Void)?
    private var sized = CGSize.zero

    override func layoutSubviews() {
        let resized = bounds.size != sized
        if resized {
            sized = bounds.size
            onSize?(sized)
        }
        super.layoutSubviews()
        if resized { onPlaced?() }
    }
}

/// UIKit, for what SwiftUI's snapping cannot give: a tick on the exact frame a day reaches the marker,
/// a landing chosen from the finger's own velocity, and a fling that a new touch catches at once.
private struct NoopDayStrip: UIViewRepresentable {
    let sessions: [NoopFitnessSession]
    let plans: [NoopFitnessSettings.Plan]
    @Binding var selected: Date
    let today: Date

    static let visibleDays: CGFloat = 7
    static let pillGap: CGFloat = 6
    private static let daysBack = 392
    private static let daysAhead = 28

    func makeUIView(context: Context) -> NoopSizedCollectionView {
        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .horizontal
        flow.minimumLineSpacing = 0
        flow.minimumInteritemSpacing = 0
        let strip = NoopSizedCollectionView(frame: .zero, collectionViewLayout: flow)
        strip.backgroundColor = .clear
        strip.showsHorizontalScrollIndicator = false
        strip.contentInsetAdjustmentBehavior = .never
        strip.scrollsToTop = false
        strip.clipsToBounds = false
        strip.decelerationRate = UIScrollView.DecelerationRate(rawValue: 0.994)
        strip.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "day")
        strip.dataSource = context.coordinator
        strip.delegate = context.coordinator
        strip.onSize = { [weak strip, coordinator = context.coordinator] size in
            guard let strip else { return }
            coordinator.lay(strip, flow: flow, size: size)
        }
        strip.onPlaced = { [weak strip, coordinator = context.coordinator] in
            guard let strip else { return }
            coordinator.place(strip)
        }
        context.coordinator.committed = selected
        context.coordinator.marked = selected
        context.coordinator.current = context.coordinator.index(of: selected)
        return strip
    }

    func updateUIView(_ strip: NoopSizedCollectionView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.refreshData(in: strip)
        if c.marked != selected { c.mark(selected, in: strip) }
        // A change from outside, such as the way back to today.
        if c.committed != selected {
            c.committed = selected
            c.glide(strip, to: c.index(of: selected))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var parent: NoopDayStrip
        var committed: Date?
        /// The day whose pill VoiceOver reads as selected.
        var marked: Date?
        var current = 0
        private let first: Date
        private let count = NoopDayStrip.daysBack + NoopDayStrip.daysAhead + 1
        private var byDay: [Date: [NoopFitnessSession]] = [:]
        private var plannedDays = Set<Date>()
        private var dataKey: Int?
        private var step: CGFloat = 1
        private var gliding = false
        private var laying = false
        private var pending: DispatchWorkItem?

        init(_ parent: NoopDayStrip) {
            self.parent = parent
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            first = cal.date(byAdding: .day, value: -NoopDayStrip.daysBack, to: today) ?? today
        }

        func index(of day: Date) -> Int {
            let n = Calendar.current.dateComponents([.day], from: first, to: day).day ?? 0
            return min(max(0, n), count - 1)
        }

        private func day(at index: Int) -> Date {
            Calendar.current.date(byAdding: .day, value: index, to: first) ?? first
        }

        private func offset(of index: Int, in strip: UIScrollView) -> CGFloat {
            CGFloat(index) * step - strip.contentInset.left
        }

        private func nearest(to x: CGFloat, in strip: UIScrollView) -> Int {
            min(max(0, Int(((x + strip.contentInset.left) / step).rounded())), count - 1)
        }

        func refreshData(in strip: UICollectionView) {
            var hasher = Hasher()
            parent.sessions.forEach { hasher.combine($0.id) }
            parent.plans.forEach { hasher.combine($0.id); hasher.combine($0.date) }
            hasher.combine(parent.today)
            let key = hasher.finalize()
            guard key != dataKey else { return }
            dataKey = key
            let cal = Calendar.current
            byDay = Dictionary(grouping: parent.sessions.sorted { $0.start < $1.start }) { $0.day }
            plannedDays = Set(parent.plans.map { cal.startOfDay(for: $0.date) })
            strip.reloadData()
        }

        /// Moves the selected trait to `day`'s pill. Only with VoiceOver on are the old and the new pill drawn
        /// again: the day changes several times in one fling, and without VoiceOver nobody hears the trait.
        /// Pills built later take it from `marked`.
        func mark(_ day: Date, in strip: UICollectionView) {
            let changed = [marked, day].compactMap { $0 }.map { IndexPath(item: index(of: $0), section: 0) }
            marked = day
            guard UIAccessibility.isVoiceOverRunning else { return }
            strip.reconfigureItems(at: changed)
        }

        func lay(_ strip: UICollectionView, flow: UICollectionViewFlowLayout, size: CGSize) {
            guard size.width > 0 else { return }
            // A new size moves the offset without meaning a new day.
            laying = true
            let scale = strip.traitCollection.displayScale
            step = (size.width / NoopDayStrip.visibleDays * scale).rounded() / scale
            flow.itemSize = CGSize(width: step, height: size.height)
            let side = (size.width - step) / 2
            strip.contentInset = UIEdgeInsets(top: 0, left: side, bottom: 0, right: side)
            flow.invalidateLayout()
        }

        func place(_ strip: UIScrollView) {
            current = index(of: committed ?? parent.selected)
            strip.contentOffset = CGPoint(x: offset(of: current, in: strip), y: 0)
            laying = false
        }

        // MARK: Moving

        func glide(_ strip: UIScrollView, to target: Int) {
            pending?.cancel()
            strip.setContentOffset(strip.contentOffset, animated: false)
            // A long way off: start close by, so the glide reads as arriving and not as a blur of days.
            if abs(current - target) > 14 {
                strip.contentOffset.x = offset(of: target + (current < target ? -7 : 7), in: strip)
            }
            let x = offset(of: target, in: strip)
            guard abs(strip.contentOffset.x - x) > 0.5 else { return }
            let animated = !UIAccessibility.isReduceMotionEnabled
            gliding = animated
            strip.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
        }

        private func commit(_ index: Int) {
            pending?.cancel()
            let day = day(at: index)
            guard day != committed else { return }
            committed = day
            parent.selected = day
        }

        private func settle(_ strip: UIScrollView) {
            let n = nearest(to: strip.contentOffset.x, in: strip)
            let x = offset(of: n, in: strip)
            if abs(strip.contentOffset.x - x) > 0.5 {
                strip.setContentOffset(CGPoint(x: x, y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
            }
            commit(n)
        }

        // MARK: Delegate

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard step > 1, !laying else { return }
            let n = nearest(to: scrollView.contentOffset.x, in: scrollView)
            guard n != current else { return }
            current = n
            guard !gliding, scrollView.isTracking || scrollView.isDecelerating else { return }
            NoopScrollDetent.pass()
            // The page below follows once the strip rests on a day, so a fling never waits on it.
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.commit(n) }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            gliding = false
            NoopHaptics.prepare()
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            // A release without speed is settled by a glide; a target here would snap with no motion.
            guard abs(velocity.x) > 0.1 else {
                targetContentOffset.pointee = scrollView.contentOffset
                return
            }
            targetContentOffset.pointee.x = offset(of: nearest(to: targetContentOffset.pointee.x, in: scrollView), in: scrollView)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settle(scrollView) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            settle(scrollView)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            gliding = false
            commit(nearest(to: scrollView.contentOffset.x, in: scrollView))
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "day", for: indexPath)
            let day = day(at: indexPath.item)
            let sessions = byDay[day] ?? []
            let planned = plannedDays.contains(day)
            cell.contentConfiguration = UIHostingConfiguration {
                NoopFitnessDayPill(date: day, sessions: sessions, planned: planned, isToday: day == parent.today,
                                   isSelected: day == marked)
            }
            .margins(.all, 0)
            .minSize(height: 0)
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            NoopScrollDetent.pass()
            commit(indexPath.item)
            glide(collectionView, to: indexPath.item)
        }
    }
}
#endif
