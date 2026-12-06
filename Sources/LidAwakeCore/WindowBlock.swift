import Foundation

/// The rows below the messages in the menu bar window, top to bottom. Every setting lives in the
/// Settings window, which the `settings` row opens.
public enum WindowBlock: Hashable, CaseIterable {
    /// Opens the activity log window.
    case activityLog
    /// Opens the Settings window.
    case settings
    /// The divider above What's new, How to use Dead Awake and Quit.
    case closingDivider
    /// Opens the What's new window.
    case whatsNew
    /// Opens the How to use Dead Awake window.
    case howToUse
    case quit

    /// The same in every position.
    public static let list: [WindowBlock] = [.activityLog, .settings, .closingDivider, .whatsNew, .howToUse, .quit]
}
