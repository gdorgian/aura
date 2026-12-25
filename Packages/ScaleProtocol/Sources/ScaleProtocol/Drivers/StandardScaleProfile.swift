import Foundation

/// Who a scale with its own user memory is told about.
public struct ScaleUserProfile: Equatable, Sendable {
    /// A day as people say it: the month counts from 1.
    public struct Birthday: Equatable, Sendable {
        let year: Int, month: Int, day: Int

        public init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

        var isPlausible: Bool { (1900...9999).contains(year) && (1...12).contains(month) && (1...31).contains(day) }
    }

    /// Scales take at most three letters of it.
    let name: String
    let birthday: Birthday

    public init(name: String, birthday: Birthday) { self.name = name; self.birthday = birthday }

    /// Scales want to know how active a person is, from 1 to 5. Aura does not ask, so they get the lowest.
    static let activityOnScale: UInt8 = 1
}

/// A user a scale has stored, with what an owner would recognise. What the scale does not send stays nil.
public struct ScaleListedUser: Equatable, Sendable {
    /// The user's slot, or the place in the list on the older Beurer models.
    public var slot: Int
    /// The older Beurer models know their users by this number.
    public var beurerId: UInt64?
    public var initials: String?
    public var birthYear: Int?
}

/// What only the owner can do.
public enum ScaleUserInteraction: Equatable, Sendable {
    /// Say which user the wearer is, or agree to a new one. An empty list leaves the new one.
    case chooseUser([ScaleListedUser])
    /// Step on once, so that the scale can finish the new user.
    case stepOn
}

/// Why the wearer has no user on the scale.
enum StandardScaleIssue: Equatable, Sendable {
    case profileRequired
    /// Carries the scale's own code.
    case registerFailed(Int)
    case consentRejected
}
