import Foundation

/// How the window is drawn. It follows the system: there is no appearance choice.
public enum WindowLook: Equatable {
    /// macOS 13–15: system background, opaque cards.
    case standard
    /// macOS 26 and later: system material, translucent cards.
    case glass
    /// Glass with Reduce Transparency on: system background, opaque cards.
    case glassOpaqueCards

    public init(isSystem26OrLater: Bool, reduceTransparency: Bool) {
        guard isSystem26OrLater else {
            self = .standard
            return
        }
        self = reduceTransparency ? .glassOpaqueCards : .glass
    }

    public var hasTranslucentCards: Bool {
        self == .glass
    }

    public static var isSystem26OrLater: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
    }
}

/// An sRGB color with opacity for the light and the dark appearance.
public struct ThemedTint: Equatable {
    public struct Tint: Equatable {
        public let rgb: UInt32
        public let opacity: Double
    }

    public let light: Tint
    public let dark: Tint

    public func value(isDark: Bool) -> Tint {
        isDark ? dark : light
    }
}

/// Fill and border of cards and the neutral banner in the glass look.
public enum GlassCard {
    public static let fill = ThemedTint(
        light: .init(rgb: 0xFFFFFF, opacity: 0.50),
        dark: .init(rgb: 0xFFFFFF, opacity: 0.07)
    )
    /// The border of a card that is not selected; a selected card uses the accent.
    public static let border = ThemedTint(
        light: .init(rgb: 0x000000, opacity: 0.10),
        dark: .init(rgb: 0xFFFFFF, opacity: 0.14)
    )
}
