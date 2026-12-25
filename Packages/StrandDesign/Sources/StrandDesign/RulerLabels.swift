import Foundation

/// Where the labels of the marks on one line go, so labels of marks that lie close together do not run into
/// each other: each label stays as near its mark as it can, in the marks' order, inside the line.
public enum RulerLabels {
    /// The centre of each label, in the order of `marks` (positions along a line of `length`). Every label is
    /// `width` wide. `width` must let them all fit: `marks.count * width + (marks.count - 1) * gap <= length`.
    public static func centres(marks: [Double], width: Double, gap: Double, length: Double) -> [Double] {
        guard !marks.isEmpty else { return [] }
        let step = width + gap
        let order = marks.indices.sorted { (marks[$0], $0) < (marks[$1], $1) }
        // With the steps taken off, labels may touch but not swap: neighbours in the wrong order share their mean.
        var runs: [(sum: Double, count: Int)] = []
        for (rank, i) in order.enumerated() {
            runs.append((marks[i] - Double(rank) * step, 1))
            while runs.count > 1, runs[runs.count - 2].sum / Double(runs[runs.count - 2].count)
                    > runs[runs.count - 1].sum / Double(runs[runs.count - 1].count) {
                let last = runs.removeLast()
                runs[runs.count - 1].sum += last.sum
                runs[runs.count - 1].count += last.count
            }
        }
        let low = width / 2, high = max(low, length - width / 2 - Double(marks.count - 1) * step)
        var centres = marks
        var rank = 0
        for run in runs {
            let at = min(max(run.sum / Double(run.count), low), high)
            for _ in 0..<run.count {
                centres[order[rank]] = at + Double(rank) * step
                rank += 1
            }
        }
        return centres
    }

    /// The range the line covers: every value with room at both ends, and never under `minSpan`, so a small
    /// difference is not drawn as a large one.
    public static func range(_ values: [Double], minSpan: Double) -> ClosedRange<Double>? {
        guard let low = values.min(), let high = values.max() else { return nil }
        let span = max(minSpan, (high - low) * 1.3), mid = (low + high) / 2
        return (mid - span / 2)...(mid + span / 2)
    }
}
