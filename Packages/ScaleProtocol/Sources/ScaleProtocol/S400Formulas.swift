import Foundation

/// The place where a build can put a fit of its own to the numbers Xiaomi shows for the S400. This source has none:
/// `S400PublishedFormulas` works out the body composition.
public enum S400XiaomiFit {
    public static let isInstalled = false

    public static func compute(_ i: S400Inputs) -> S400Composition? { nil }
}
