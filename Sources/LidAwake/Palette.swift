import AppKit
import LidAwakeCore
import SwiftUI

enum Palette {
    /// Amethyst, the one accent.
    static let accent = dynamic(Accent.color)
    /// A symbol drawn on an accent-colored background, such as the checkmark badge.
    static let onAccent = dynamic(Accent.onAccent)

    static func cardBackground(_ look: WindowLook) -> Color {
        look.hasTranslucentCards ? glassCardFill : opaqueCardBackground
    }

    /// The border of a card that is not selected, and of the neutral banner.
    static func cardBorder(_ look: WindowLook) -> Color {
        look.hasTranslucentCards ? glassCardBorder : opaqueCardBorder
    }

    /// What's new: behind every picture.
    static let pictureBackground = dynamic(PicturePalette.background)
    /// What's new: secondary text.
    static let readableSecondary = dynamic(PicturePalette.secondaryText)

    static let valueBackground = Color(nsColor: .quaternaryLabelColor)
    /// The track of a switch that is off, as in the mockup.
    static let switchOff = dynamic { color($0 ? 0x6E717A : 0x8E9197) }

    private static let opaqueCardBackground = Color(nsColor: .controlBackgroundColor)
    private static let opaqueCardBorder = Color(nsColor: .tertiaryLabelColor)
    private static let glassCardFill = dynamic(GlassCard.fill)
    private static let glassCardBorder = dynamic(GlassCard.border)

    private static func dynamic(_ rgb: ThemedRGB) -> Color {
        dynamic { color(rgb.value(isDark: $0)) }
    }

    private static func dynamic(_ tint: ThemedTint) -> Color {
        dynamic { isDark in
            let value = tint.value(isDark: isDark)
            return color(value.rgb, alpha: value.opacity)
        }
    }

    private static func dynamic(_ make: @escaping (_ isDark: Bool) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark])
            return make(match == .darkAqua || match == .vibrantDark)
        })
    }

    private static func color(_ rgb: UInt32, alpha: Double = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: CGFloat(alpha)
        )
    }
}
