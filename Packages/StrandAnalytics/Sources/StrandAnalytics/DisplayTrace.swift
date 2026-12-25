import Foundation

/// A platform-resolved snapshot of the on-device DATA VOLUME (#797): the read-set that backs
/// the screens, so import-driven lag shows what it's rendering over, not just frame stats. Every count is
/// already read from the STORE by the caller (never via the Repository / @Published view-models), so this
/// type is pure data.
public struct DataVolume: Sendable, Equatable {
    /// Total raw stream rows in the store (HR + RR + events + the biometric streams) , the dominant cost.
    public let dbRows: Int
    /// Number of distinct days that carry IMPORTED daily metrics (the #799 import surface).
    public let importedDays: Int
    /// Total detected/recorded workout rows.
    public let workouts: Int
    /// Rows touched by the most recent render the caller measured, or nil when it hasn't measured one yet.
    public let lastRenderRows: Int?

    public init(dbRows: Int, importedDays: Int, workouts: Int, lastRenderRows: Int?) {
        self.dbRows = dbRows; self.importedDays = importedDays
        self.workouts = workouts; self.lastRenderRows = lastRenderRows
    }
}
