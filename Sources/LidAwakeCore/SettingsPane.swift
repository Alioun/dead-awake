import Foundation

/// A pane of the Settings window, in the order of its toolbar.
public enum SettingsPane: String, CaseIterable {
    /// The wait before a closed Mac sleeps, the screen, Wake at, launch at login and updates.
    case general
    /// Heat, battery, the timer cap and the screen lock.
    case protections
    /// Apps that count as work while they are open.
    case agents
    /// Which alerts go out, and the phone that gets ntfy pushes.
    case alerts

    public static let storedKey = "settingsPane"

    /// The pane the window opened on last, or General.
    public static func stored(in defaults: UserDefaults = .standard) -> SettingsPane {
        defaults.string(forKey: storedKey).flatMap(SettingsPane.init(rawValue:)) ?? .general
    }

    public func store(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storedKey)
    }

    /// The SF Symbol in the toolbar.
    public var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .protections: return "shield.lefthalf.filled"
        case .agents: return "terminal"
        case .alerts: return "bell.badge"
        }
    }

    public var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .protections: return String(localized: "Protections")
        case .agents: return String(localized: "Agents")
        case .alerts: return String(localized: "Alerts")
        }
    }
}
