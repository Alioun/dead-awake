import Foundation

/// An sRGB color as 0xRRGGBB for the light and the dark appearance.
public struct ThemedRGB: Equatable {
    public let light: UInt32
    public let dark: UInt32

    public init(light: UInt32, dark: UInt32) {
        self.light = light
        self.dark = dark
    }

    public func value(isDark: Bool) -> UInt32 {
        isDark ? dark : light
    }
}

/// The app's one accent, amethyst. There is no choice: the app follows the system appearance.
public enum Accent {
    public static let color = ThemedRGB(light: 0x6A55E0, dark: 0x8E7CF7)

    /// A symbol drawn on an accent-colored background.
    public static let onAccent = ThemedRGB(light: 0xFFFFFF, dark: 0x17181B)
}

/// WCAG 2 contrast of sRGB colors given as 0xRRGGBB.
public enum Contrast {
    public static func ratio(_ first: UInt32, _ second: UInt32) -> Double {
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    public static func luminance(_ rgb: UInt32) -> Double {
        func linear(_ shift: UInt32) -> Double {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
    }
}
