import Foundation

/// Hands items to one background queue, which takes them one at a time in the order they were appended. The caller
/// only pays for the hand-over. Nothing is ever dropped: a burst waits in the queue.
///
/// `handle` must never wait for the main thread, because `drained` lets the main thread wait for it.
public final class OrderedSink<Item: Sendable>: Sendable {
    private let queue: DispatchQueue
    private let handle: @Sendable (Item) -> Void

    public init(label: String, qos: DispatchQoS = .utility, handle: @escaping @Sendable (Item) -> Void) {
        queue = DispatchQueue(label: label, qos: qos, autoreleaseFrequency: .workItem)
        self.handle = handle
    }

    public func append(_ item: Item) {
        queue.async { [handle] in handle(item) }
    }

    /// Runs `read` once everything appended before this call is handled, and before anything appended after it.
    public func drained<T>(_ read: () throws -> T) rethrows -> T {
        try queue.sync(execute: read)
    }
}
