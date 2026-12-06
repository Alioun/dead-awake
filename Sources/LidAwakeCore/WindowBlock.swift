import Foundation

/// The rows at the bottom of the menu bar window, top to bottom. Every setting lives in the
/// Settings window, which the `settings` row opens.
public enum WindowBlock: Hashable, CaseIterable {
    /// Opens the run report window, which also holds the raw log of each run.
    case runReport
    /// Opens the Settings window.
    case settings
    case quit

    /// The same in every position.
    public static let list: [WindowBlock] = [.runReport, .settings, .quit]
}
