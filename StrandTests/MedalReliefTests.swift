import XCTest
@testable import NOOP_Staging

/// The maths that turn a flat data picture into struck metal, and the case it lies in.
final class MedalReliefTests: XCTestCase {
    private let side = 160

    /// A data picture with metal where `inside` is more than 0, its edge antialiased over one dot.
    private func picture(metal: UInt8 = 255, _ inside: (Float, Float) -> Float) -> [UInt8] {
        var dots = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4, cover = min(1, max(0, inside(Float(x) + 0.5, Float(y) + 0.5) + 0.5))
                dots[i] = UInt8(Float(metal) * cover)
                dots[i + 1] = 128
                dots[i + 3] = 255
            }
        }
        return dots
    }

    private func disc(_ radius: Float, metal: UInt8 = 255) -> [UInt8] {
        picture(metal: metal) { x, y in radius - hypot(x - 80, y - 80) }
    }

    func testTheEdgeOfADiscIsFoundBetweenTheDots() {
        let radius: Float = 40.3
        let dots = disc(radius)
        var shape = MedalRelief.Field(side)
        for i in shape.values.indices { shape[i] = Float(dots[i * 4]) / 255 }
        let far = MedalRelief.outline(shape)
        for y in 0..<side {
            for x in 0..<side {
                let known = radius - hypot(Float(x) + 0.5 - 80, Float(y) + 0.5 - 80)
                if abs(known) < 6 { XCTAssertEqual(far[y * side + x], known, accuracy: 0.6, "\(x), \(y)") }
            }
        }
    }

    func testWallsStandOnTheOutlineAndFaceOut() {
        let relief = MedalRelief(disc(40.3), side: side, engraved: false)
        XCTAssertEqual(relief.levels, [.high])
        XCTAssertFalse(relief.edges.isEmpty)
        XCTAssertTrue(relief.edges.count.isMultiple(of: 6))
        for corner in relief.corners {
            let r = hypot(corner.x, corner.y)
            XCTAssertEqual(r * 80, 40.3, accuracy: 0.4)
            XCTAssertGreaterThan((corner.x * corner.nx + corner.y * corner.ny) / r, 0.98)
            XCTAssertEqual(corner.height, MedalRelief.Level.high.height)
        }
        // Closed all the way round: every foot has one wall on each side.
        var uses = [UInt32: Int]()
        for i in stride(from: 0, to: relief.edges.count, by: 6) {
            uses[relief.edges[i], default: 0] += 1
            uses[relief.edges[i + 1], default: 0] += 1
        }
        XCTAssertTrue(uses.values.allSatisfy { $0 == 2 })
    }

    func testAThinLineHasNoWallsAndAThinSymbolLowOnes() {
        let line = MedalRelief(picture { x, y in min(1 - abs(y - 80), 60 - abs(x - 80)) }, side: side, engraved: false)
        XCTAssertTrue(line.levels.isEmpty)
        XCTAssertTrue(line.corners.isEmpty)
        let bar = MedalRelief(picture { x, y in min(3.2 - abs(y - 80), 60 - abs(x - 80)) }, side: side, engraved: false)
        XCTAssertEqual(bar.levels, [.low])
    }

    func testQuietMetalIsStruckLikeFullMetal() {
        let full = MedalRelief(disc(30), side: side, engraved: false), quiet = MedalRelief(disc(30, metal: 150), side: side, engraved: false)
        XCTAssertEqual(quiet.levels, full.levels)
        XCTAssertEqual(Double(quiet.corners.count), Double(full.corners.count), accuracy: 24)
    }

    func testABackIsOnlyEngraved() {
        let back = MedalRelief(disc(40), side: side, engraved: true)
        XCTAssertTrue(back.levels.isEmpty)
        XCTAssertTrue(back.edges.isEmpty)
        XCTAssertTrue(back.slopes.contains { $0 != 0 })
    }

    func testEveryDesignHasABodyOfWholeTriangles() throws {
        for item in AuraMedalArt.items { XCTAssertNotNil(MedalBody(rawValue: item.mesh), item.key) }
        for body in MedalBody.allCases {
            let shape = body.build()
            XCTAssertTrue(shape.edges.count.isMultiple(of: 3))
            XCTAssertLessThan(Int(try XCTUnwrap(shape.edges.max())), shape.vertices.count)
            for v in shape.vertices {
                // The corner of a seal reaches furthest: 0.956 times the fourth root of 2.
                XCTAssertLessThanOrEqual(hypot(v.x, v.y), 1.137)
                XCTAssertEqual(v.nx * v.nx + v.ny * v.ny + v.nz * v.nz, 1, accuracy: 0.001)
            }
            // The field lies inside the frame's inner half, and the outline does not.
            for i in shape.edges[shape.field] { XCTAssertTrue(body.holds(shape.vertices[Int(i)].x, shape.vertices[Int(i)].y), "\(body)") }
            for turn in stride(from: Float(0), to: 1, by: 0.01) { XCTAssertFalse(body.holds(body.edge(turn).at.x, body.edge(turn).at.y), "\(body)") }
        }
    }
}
