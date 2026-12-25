import Charts
import SwiftUI

// MARK: - Readings along a time, in dots

extension NoopKitDotColumns {
    /// `count` columns from `start` to `end`: each the mean of what was read in it, or what lies between two readings no
    /// further apart than `gap`; empty over a longer gap. `points` are oldest first.
    static func bars(_ points: [(time: Date, value: Double)], from start: Date, to end: Date, count: Int, gap: TimeInterval,
                     scale: ClosedRange<Double>, color: (Date) -> Color) -> [NoopKitDotBar] {
        let length = end.timeIntervalSince(start), size = scale.upperBound - scale.lowerBound
        guard count > 0, length > 0, size > 0 else { return [] }
        var next = points.partitioningIndex { $0.time >= start }
        return (0..<count).map { i in
            let from = start.addingTimeInterval(length * Double(i) / Double(count)), to = start.addingTimeInterval(length * Double(i + 1) / Double(count))
            var sum = 0.0, read = 0
            while next < points.count, points[next].time < to { sum += points[next].value; read += 1; next += 1 }
            var value = read > 0 ? sum / Double(read) : nil
            if value == nil, next > 0, next < points.count {
                let a = points[next - 1], b = points[next], apart = b.time.timeIntervalSince(a.time)
                if apart <= gap, apart > 0 { value = a.value + (b.value - a.value) * from.timeIntervalSince(a.time) / apart }
            }
            let middle = from.addingTimeInterval(to.timeIntervalSince(from) / 2)
            return NoopKitDotBar(part: value.map { ($0 - scale.lowerBound) / size }, color: color(middle))
        }
    }
}

private extension Array {
    /// The first index whose element meets `holds`, in an array where every later one does too.
    func partitioningIndex(_ holds: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if holds(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// The day's heart rate behind its chart, on the chart's own scales: the night in sleep's colour, a workout in strain's.
/// Drawn again only when the readings or the chart's width change, not while a finger moves over it.
struct NoopKitDayDots: View, Equatable {
    let recipe: NoopThemeRecipe
    let points: [NoopDayRecord.HeartPoint]
    let sleep: NoopDayRecord.Span?
    let sessions: [NoopDayRecord.Session]
    let start: Date, end: Date
    let scale: ClosedRange<Double>
    let width: CGFloat

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.points.count == b.points.count && a.points.last?.time == b.points.last?.time && a.points.first?.time == b.points.first?.time
            && a.sleep == b.sleep && a.sessions == b.sessions && a.start == b.start && a.end == b.end && a.scale == b.scale && a.width == b.width
    }

    var body: some View {
        let night = recipe.tone(.night), move = Color(hex: recipe.scores.strain)
        NoopKitDotColumns(columns: NoopKitDotColumns.bars(points.map { ($0.time, $0.bpm) }, from: start, to: end, count: Int(width / NoopKitDots.pitch),
                                                          gap: 15 * 60, scale: scale) { at in
            if let sleep, at >= sleep.start, at < sleep.end { night }
            else if sessions.contains(where: { at >= $0.start && at < $0.end }) { move } else { .white }
        })
    }
}
