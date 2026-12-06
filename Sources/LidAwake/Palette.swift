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

    // The run report, from the mock in docs/design/run-report-dark.tsx. The light values are
    // deeper so they read on white.
    static let amethyst = accent
    /// The chosen run in the sidebar and the stretch of sleep after a run.
    static let amethystWash = dynamic { color($0 ? 0x3A3550 : 0xE3DEFB) }
    /// Text on `amethystWash`.
    static let amethystText = dynamic { color($0 ? 0xB9ADFF : 0x4E3BC4) }
    /// Bars of builds and other programs. The light value keeps 3:1 against white.
    static let neutralBar = dynamic { color($0 ? 0x6B6B74 : 0x86868E) }
    /// The rule each lane's bars sit on.
    static let laneTrack = dynamic { color($0 ? 0x29292D : 0xE6E6EA) }
    static let batteryLine = dynamic { color($0 ? 0xC8C8CE : 0x4A4A52) }

    // The menu bar window, from the mock in docs/design/popover-dark.tsx. The window keeps the
    // system material, so the panel and the rules are drawn as tints over it. The light values
    // are the dark ones mirrored, deep enough to keep their steps on the light material.
    /// The recessed panel the "Tonight" strip sits on: #1B1B1E on #232326 in the mock.
    static let stripPanel = dynamic { $0 ? NSColor.black.withAlphaComponent(0.24) : NSColor.black.withAlphaComponent(0.045) }
    /// The rule each lane's bar sits on: #26262A on the panel.
    static let stripTrack = dynamic { $0 ? NSColor.white.withAlphaComponent(0.06) : NSColor.black.withAlphaComponent(0.08) }
    /// The thin mark at "now" on each lane: #4A4A51.
    static let stripNow = dynamic { $0 ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.26) }
    /// The last finished lane in the empty strip, a dimmed amethyst.
    static let doneBar = dynamic { color($0 ? 0x4A4466 : 0xC9C0F4) }
    /// The Mac's dashed projection to its sleep point.
    static let projection = dynamic { color($0 ? 0x6F62C4 : 0x9D90EC) }
    /// Clock times and the range above the strip; 4.5:1 or more on the panel.
    static let stripFaint = dynamic { color($0 ? 0x8A8A92 : 0x63636B) }
    /// The track of the Off, Automatic and On control: #36363B in the mock.
    static let switchTrack = dynamic { $0 ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.07) }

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
