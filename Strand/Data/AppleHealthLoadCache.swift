import SwiftUI
import WhoopStore
import Foundation
import StrandImport

// MARK: - Apple Health (per-source page) — locked component system
//
// Vitaltrends-style, instrument-grade, uniform. ONE range control at the top
// (SegmentedPillControl), a LazyVGrid of fixed-height StatTiles (every metric the
// same 104pt tall), then ChartCard sections — Heart & Vitals, Activity & Energy,
// Body Composition, Sleep — each chart the same height with an avg/min/max footer.
//
// Everything reads from the "apple-health" source. ALL history is loaded once; the
// range control simply windows it client-side, RELATIVE TO THE LATEST data point
// (not "now"). Per the data contract a series may be SPARSE (weight/body-fat are
// weekly): if the selected window holds ≥1 point we SHOW THAT WINDOW (so W/M/3M stay
// visibly distinct); only when it holds ZERO points do we auto-expand to the smallest
// larger range that does. Tile heroes show the LATEST point with "as of <date>".

/// #833/v7.7.2 (Apple Health per-source freeze): the snapshot AppleHealthView.load() builds, parked on the
/// long-lived Repository so a re-mount (macOS keys the NavigationSplitView detail with `.id`, so every sidebar
/// switch cold-mounts the screen) can RESTORE it in-memory instead of re-running the whole apple-health history
/// read on the @MainActor. The exact twin of `InsightsLoadCache` for #833; holds load()'s three `@State`
/// outputs. Consumed only when the seq AND the dayKey still match (see `Repository.appleHealthLoadedSeq` /
/// `appleHealthLoadedDayKey`).
struct AppleHealthLoadCache {
    let appleRows: [AppleDaily]
    let workoutCount: Int
    let series: [String: [(day: String, value: Double)]]
}

// MARK: - Preview seam

