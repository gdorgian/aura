#if os(iOS)
import XCTest
import Biscuit
@testable import NOOP_Staging

@MainActor
final class NoopBiscuitStyleTests: XCTestCase {
    func testEveryPickedCoatKeepsTheEyesReadable() {
        let eye = BiscuitColor(hex: 0xFBF6EA)
        for preset in NoopBiscuitStyle.presets {
            XCTAssertGreaterThanOrEqual(NoopBiscuitStyle.contrast(preset.color, eye), NoopBiscuitStyle.minimumContrast, preset.name)
        }
        for earned in NoopBiscuitEarnedCoat.allCases {
            XCTAssertGreaterThanOrEqual(NoopBiscuitStyle.contrast(earned.color, eye), NoopBiscuitStyle.minimumContrast, earned.title)
        }
    }

    func testAPaleCustomColourIsDarkened() {
        let pale = BiscuitColor(hex: 0xF2EEDD)
        let fixed = NoopBiscuitStyle.readable(pale)
        XCTAssertGreaterThanOrEqual(NoopBiscuitStyle.contrast(fixed, BiscuitColor(hex: 0xFBF6EA)), NoopBiscuitStyle.minimumContrast)
        XCTAssertEqual(NoopBiscuitStyle.readable(NoopBiscuitStyle.presets[0].color), NoopBiscuitStyle.presets[0].color)
    }

    func testCoatKeysRoundTrip() {
        for coat in [NoopBiscuitCoat.recovery, .seasonal, .preset(3), .earned(.gold), .custom(0x4DB872)] {
            XCTAssertEqual(NoopBiscuitCoat(key: coat.key), coat)
        }
        XCTAssertNil(NoopBiscuitCoat(key: "preset:99"))
    }
}
#endif
