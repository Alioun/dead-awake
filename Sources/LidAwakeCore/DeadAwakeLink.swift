import Foundation

/// A `deadawake://` link. Any web page can open one, so no link puts the Mac to sleep.
public enum DeadAwakeLink: Equatable {
    /// `deadawake://mode/off`, `deadawake://mode/auto` or `deadawake://mode/on` moves the main switch.
    case mode(MainSwitch)
    /// `deadawake://window` opens the window under the menu bar icon.
    case openWindow
    /// `deadawake://report` opens the run report.
    case openRunReport

    public static let scheme = "deadawake"

    /// Nil for a link of another scheme or one Dead Awake does not know.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased().split(separator: "/").map(String.init)
        switch (host, path) {
        case ("mode", ["off"]):
            self = .mode(.off)
        case ("mode", ["auto"]), ("mode", ["automatic"]):
            self = .mode(.automatic)
        case ("mode", ["on"]):
            self = .mode(.on)
        case ("window", []):
            self = .openWindow
        case ("report", []):
            self = .openRunReport
        default:
            return nil
        }
    }
}
