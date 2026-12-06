import XCTest
@testable import LidAwakeCore

final class AccentTests: XCTestCase {
    func testAmethystInBothAppearances() {
        XCTAssertEqual(Accent.color.value(isDark: false), 0x6A55E0)
        XCTAssertEqual(Accent.color.value(isDark: true), 0x8E7CF7)
    }

    /// The app's AccentColor asset, which AppKit uses for its own controls, matches `Accent.color`.
    func testAccentColorAssetMatches() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Accent.xcassets/AccentColor.colorset/Contents.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let colors = try XCTUnwrap(json["colors"] as? [[String: Any]])
        XCTAssertEqual(colors.count, 2)
        for entry in colors {
            let isDark = (entry["appearances"] as? [[String: String]])?.contains { $0["value"] == "dark" } ?? false
            let color = try XCTUnwrap(entry["color"] as? [String: Any])
            let parts = try XCTUnwrap(color["components"] as? [String: String])
            let value = try ["red", "green", "blue"].reduce(0) { result, key in
                let text = try XCTUnwrap(parts[key]).replacingOccurrences(of: "0x", with: "")
                return result << 8 | Int(try XCTUnwrap(Int(text, radix: 16)))
            }
            XCTAssertEqual(UInt32(value), Accent.color.value(isDark: isDark), "dark=\(isDark)")
        }
    }

    func testOnAccentColors() {
        XCTAssertEqual(Accent.onAccent.value(isDark: false), 0xFFFFFF)
        XCTAssertEqual(Accent.onAccent.value(isDark: true), 0x17181B)
    }

    /// 3:1 is the least contrast for a symbol.
    func testSymbolOnAccentIsReadable() {
        for isDark in [false, true] {
            let ratio = Contrast.ratio(Accent.onAccent.value(isDark: isDark), Accent.color.value(isDark: isDark))
            XCTAssertGreaterThanOrEqual(ratio, 3, "dark=\(isDark)")
        }
    }

    /// The accent stands out from the window background as a control color must.
    func testAccentStandsOutFromWindowBackground() {
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Accent.color.value(isDark: false), 0xFFFFFF), 3)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(Accent.color.value(isDark: true), 0x1E1E1E), 3)
    }

    func testContrastRatio() {
        XCTAssertEqual(Contrast.ratio(0xFFFFFF, 0x000000), 21, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(0x000000, 0xFFFFFF), 21, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(0x007AFF, 0x007AFF), 1, accuracy: 0.001)
        XCTAssertEqual(Contrast.ratio(0xFFFFFF, 0x007AFF), 4.02, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(0x17181B, 0x007AFF), 4.42, accuracy: 0.01)
    }
}
