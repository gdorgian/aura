/// A day's steps while the strap keeps its history locked (`StrapHistoryHold`): the strap still hands over a few
/// seconds now and then, so its count for the day is a handful, not none. Each time the locked strap refuses its
/// history, Aura marks the day with the count it had by then, and Automatic takes the larger of strap and phone on
/// a marked day. A day without a mark is never touched, however small its count.
public enum HeldSteps {
    /// The series that holds the marks: per day, the strap's count when the strap last refused.
    public static let key = "steps_history_held"

    /// A count that has grown past the mark by this much means the day's history came after all (the lock was
    /// lifted): the strap keeps the day. The seconds a locked strap lets through stay far below it.
    static let landed = 500.0

    /// The phone's count when it stands in for the strap's on a marked day, else nil: the strap keeps the day. Never
    /// a sum, because both count the same steps.
    public static func phone(_ phone: Double?, insteadOf strap: Double?, mark: Double?) -> Double? {
        guard let phone, let mark, phone > (strap ?? 0), (strap ?? 0) < mark + landed else { return nil }
        return phone
    }
}
