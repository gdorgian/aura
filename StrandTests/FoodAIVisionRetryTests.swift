import XCTest
@testable import NOOP_Staging

/// Food photos on OpenAI: a model that rejects `max_tokens` gets the request again with `max_completion_tokens`
/// (upstream #2947), as Svea's chat already did.
final class FoodAIVisionRetryTests: XCTestCase {
    final class Stub: URLProtocol {
        nonisolated(unsafe) static var queue: [(Int, String)] = []
        nonisolated(unsafe) static var bodies: [[String: Any]] = []
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buf = [UInt8](repeating: 0, count: 65_536)
                while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            }
            Self.bodies.append((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
            let (status, body) = Self.queue.isEmpty ? (500, "") : Self.queue.removeFirst()
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func session() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Stub.self]
        return URLSession(configuration: cfg)
    }

    override func setUp() { Stub.queue = []; Stub.bodies = [] }

    func testRejectedMaxTokensIsRetriedWithMaxCompletionTokens() async throws {
        Stub.queue = [(400, #"{"error":{"message":"Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead."}}"#),
                      (200, #"{"choices":[{"message":{"content":"{\"items\":[]}"}}]}"#)]
        let reply = try await FoodAI.vision(provider: .openAI, model: "gpt-5", key: "test", jpeg: Data([0xFF, 0xD8]),
                                            text: "what is this", session: session())
        XCTAssertEqual(reply, #"{"items":[]}"#)
        XCTAssertEqual(Stub.bodies.count, 2)
        XCTAssertNotNil(Stub.bodies[0]["max_tokens"])
        XCTAssertNil(Stub.bodies[1]["max_tokens"])
        XCTAssertNotNil(Stub.bodies[1]["max_completion_tokens"])
    }

    func testAModelThatTakesMaxTokensIsAskedOnce() async throws {
        Stub.queue = [(200, #"{"choices":[{"message":{"content":"ok"}}]}"#)]
        let reply = try await FoodAI.vision(provider: .openAI, model: "gpt-4o", key: "test", jpeg: Data([0xFF, 0xD8]),
                                            text: "what is this", session: session())
        XCTAssertEqual(reply, "ok")
        XCTAssertEqual(Stub.bodies.count, 1)
    }
}
