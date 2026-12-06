import XCTest
@testable import LidAwakeCore

final class WindowAppearanceTests: XCTestCase {
    func testSystem26IsGlass() {
        XCTAssertEqual(WindowLook(isSystem26OrLater: true, reduceTransparency: false), .glass)
        XCTAssertTrue(WindowLook.glass.hasTranslucentCards)
    }

    func testOlderSystemKeepsStandardLook() {
        for reduce in [false, true] {
            let look = WindowLook(isSystem26OrLater: false, reduceTransparency: reduce)
            XCTAssertEqual(look, .standard)
            XCTAssertFalse(look.hasTranslucentCards)
        }
    }

    func testGlassWithReduceTransparencyHasOpaqueCards() {
        let look = WindowLook(isSystem26OrLater: true, reduceTransparency: true)
        XCTAssertEqual(look, .glassOpaqueCards)
        XCTAssertFalse(look.hasTranslucentCards)
    }

    func testGlassCardFill() {
        XCTAssertEqual(GlassCard.fill.value(isDark: false), .init(rgb: 0xFFFFFF, opacity: 0.50))
        XCTAssertEqual(GlassCard.fill.value(isDark: true), .init(rgb: 0xFFFFFF, opacity: 0.07))
    }

    func testGlassCardBorder() {
        XCTAssertEqual(GlassCard.border.value(isDark: false), .init(rgb: 0x000000, opacity: 0.10))
        XCTAssertEqual(GlassCard.border.value(isDark: true), .init(rgb: 0xFFFFFF, opacity: 0.14))
    }
}
