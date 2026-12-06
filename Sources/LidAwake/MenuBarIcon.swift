import AppKit
import LidAwakeCore
import SwiftUI

/// A closed laptop seen side-on, from docs/design/menu-bar-icon.tsx: the lid on an 18 × 12 grid
/// with y pointing down, the base under it, a short dash above while work runs and an accent dot
/// while an agent waits.
enum LaptopGlyph {
    static let size = NSSize(width: 18, height: 12)
    static let lineWidth: CGFloat = 1.3
    /// Off draws the outline at this opacity.
    static let dimmed: CGFloat = 0.45

    static let lid = CGRect(x: 1.5, y: 5, width: 15, height: 3.2)
    static let lidRadius: CGFloat = 1.2
    static let base = (CGPoint(x: 0.8, y: 9.8), CGPoint(x: 17.2, y: 9.8))
    static let dash = (CGPoint(x: 6, y: 2.6), CGPoint(x: 12, y: 2.6))
    static let dotCenter = CGPoint(x: 15.6, y: 2.2)
    static let dotRadius: CGFloat = 1.9

    /// The image for the menu bar. Every state but waiting is a template image, so the system
    /// picks its color; the waiting one carries the accent dot and draws the laptop in the menu
    /// bar's label color itself.
    static func menuBarImage(for glyph: MenuBarGlyph) -> NSImage {
        images[glyph] ?? NSImage()
    }

    private static let images = Dictionary(uniqueKeysWithValues: MenuBarGlyph.allCases.map { ($0, image(for: $0)) })

    private static func image(for glyph: MenuBarGlyph) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink: CGColor = glyph == .waiting ? NSColor.labelColor.cgColor : .black
            draw(glyph, in: context, ink: ink, accent: accent(isDark: isDark))
            return true
        }
        image.isTemplate = glyph != .waiting
        image.accessibilityDescription = glyph.accessibilityLabel
        return image
    }

    private static func accent(isDark: Bool) -> CGColor {
        let rgb = Accent.color.value(isDark: isDark)
        return CGColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }

    static func draw(_ glyph: MenuBarGlyph, in context: CGContext, ink: CGColor, accent: CGColor) {
        context.saveGState()
        defer { context.restoreGState() }
        if glyph == .off {
            context.setAlpha(dimmed)
        }
        context.setStrokeColor(ink)
        context.setFillColor(ink)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)

        let lidPath = CGPath(roundedRect: lid, cornerWidth: lidRadius, cornerHeight: lidRadius, transform: nil)
        let isFilled = glyph == .working || glyph == .waiting || glyph == .on
        context.addPath(lidPath)
        context.drawPath(using: isFilled ? .fillStroke : .stroke)

        context.move(to: base.0)
        context.addLine(to: base.1)
        if glyph == .working {
            context.move(to: dash.0)
            context.addLine(to: dash.1)
        }
        context.strokePath()

        if glyph == .waiting {
            context.setFillColor(accent)
            context.fillEllipse(in: CGRect(
                x: dotCenter.x - dotRadius,
                y: dotCenter.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            ))
        }
    }
}

struct MenuBarIcon: View {
    @ObservedObject var controller: ModeController
    @ObservedObject var registry: SessionRegistry

    var body: some View {
        let glyph = MenuBarGlyph(mode: controller.shownMode, sessions: registry.sessions)
        Image(nsImage: LaptopGlyph.menuBarImage(for: glyph))
            .renderingMode(glyph == .waiting ? .original : .template)
            .accessibilityLabel(Text(verbatim: glyph.accessibilityLabel))
    }
}
