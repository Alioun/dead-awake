import Foundation

/// `--log-window-geometry`: the app runs as usual and prints the geometry of the menu bar window,
/// What's new and How to use Dead Awake each time one opens or changes height.
enum WindowGeometryLog {
    static let flag = "--log-window-geometry"
    static let isEnabled = CommandLine.arguments.contains(flag)
}
