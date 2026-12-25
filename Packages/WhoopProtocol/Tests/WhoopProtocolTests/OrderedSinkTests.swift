import XCTest
@testable import WhoopProtocol

final class OrderedSinkTests: XCTestCase {
    /// Filled only on the sink's queue and read only through `drained`, as the strap log's own lines are.
    private final class Box: @unchecked Sendable {
        var items: [Int] = []
        var ranOnMain = false
    }

    private func sink(_ box: Box, slow: Bool = false) -> OrderedSink<Int> {
        OrderedSink(label: "test") { item in
            if slow, item == 0 { Thread.sleep(forTimeInterval: 0.2) }
            if Thread.isMainThread { box.ranOnMain = true }
            box.items.append(item)
        }
    }

    /// Far more than any sync logs at once: nothing is dropped and nothing changes place.
    func testABurstKeepsEveryItemInOrder() {
        let box = Box(), sink = sink(box)
        for i in 0..<50_000 { sink.append(i) }
        XCTAssertEqual(sink.drained { box.items }, Array(0..<50_000))
        XCTAssertFalse(box.ranOnMain, "the work belongs off the main thread")
    }

    /// The hand-over returns while the first item is still being handled, and a read waits for all of them.
    func testAppendDoesNotWaitAndAReadSeesWhatCameBeforeIt() {
        let box = Box(), sink = sink(box, slow: true)
        let start = Date()
        for i in 0..<10 { sink.append(i) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1, "append must not wait for the item it hands over")
        XCTAssertEqual(sink.drained { box.items }, Array(0..<10))
    }

    /// Lines come from more than one thread; each thread's own lines keep their order.
    func testEachCallersItemsKeepTheirOrder() {
        let box = Box(), sink = sink(box)
        DispatchQueue.concurrentPerform(iterations: 8) { caller in
            for i in 0..<1_000 { sink.append(caller * 1_000 + i) }
        }
        let items = sink.drained { box.items }
        XCTAssertEqual(items.count, 8_000)
        for caller in 0..<8 {
            XCTAssertEqual(items.filter { $0 / 1_000 == caller }, (0..<1_000).map { caller * 1_000 + $0 })
        }
    }
}
