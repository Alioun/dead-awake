import Combine
import Foundation

/// The blocks below the messages, top to bottom, down to the Quit row.
public enum WindowBlock: Hashable {
    /// The row that collapses and expands the settings.
    case settingsToggle
    /// The SAFETY section: the protections and the timer cap.
    case safety
    /// The SLEEP AND WAKE section: the rows of `SleepAndWakeRow`.
    case sleepAndWake
    case settingsDivider
    /// The GENERAL section header above the general setting rows.
    case generalHeader
    case lockScreen
    /// Keep the screen on while the lid is open.
    case keepScreenOn
    case launchAtLogin
    case checkForUpdates
    case appearance
    case accent
    /// Installs the dead-awake command line tool in /usr/local/bin.
    case commandLineTool
    /// Opens the activity log window.
    case activityLog
    /// The divider above What's new, How to use Dead Awake and Quit.
    case closingDivider
    /// Opens the What's new window.
    case whatsNew
    /// Opens the How to use Dead Awake window.
    case howToUse
    case quit

    /// `isGeneralExpanded` hides the general rows under their header; the SLEEP AND WAKE
    /// section keeps its header and hides its rows itself (`SleepAndWakeRow.list`).
    public static func list(
        isExpanded: Bool,
        showsAppearance: Bool,
        isGeneralExpanded: Bool = true
    ) -> [WindowBlock] {
        var blocks: [WindowBlock] = [.settingsToggle]
        if isExpanded {
            blocks += [.safety, .sleepAndWake, .settingsDivider, .generalHeader]
            if isGeneralExpanded {
                blocks += [.lockScreen, .keepScreenOn, .launchAtLogin, .checkForUpdates]
                if showsAppearance {
                    blocks.append(.appearance)
                }
                blocks += [.accent, .commandLineTool, .activityLog]
            }
        }
        // Shown in every position and every build, collapsed too.
        blocks += [.closingDivider, .whatsNew, .howToUse, .quit]
        return blocks
    }
}

/// Kept apart from `SafetyPreferences`: whether the settings are expanded is never sent to the helper.
@MainActor
public final class SettingsDisclosurePreference: ObservableObject {
    public static let key = "settingsExpanded"
    public static let sleepAndWakeKey = "sleepAndWakeExpanded"
    public static let generalKey = "generalExpanded"

    /// The settings as a whole; collapsed until chosen otherwise.
    @Published public var isExpanded: Bool {
        didSet { defaults.set(isExpanded, forKey: Self.key) }
    }

    /// The SLEEP AND WAKE section within the expanded settings; expanded until chosen otherwise.
    @Published public var isSleepAndWakeExpanded: Bool {
        didSet { defaults.set(isSleepAndWakeExpanded, forKey: Self.sleepAndWakeKey) }
    }

    /// The GENERAL section within the expanded settings; expanded until chosen otherwise.
    @Published public var isGeneralExpanded: Bool {
        didSet { defaults.set(isGeneralExpanded, forKey: Self.generalKey) }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isExpanded = defaults.bool(forKey: Self.key)
        isSleepAndWakeExpanded = defaults.object(forKey: Self.sleepAndWakeKey) as? Bool ?? true
        isGeneralExpanded = defaults.object(forKey: Self.generalKey) as? Bool ?? true
    }
}

/// Blocks drawn together. The general setting rows and the rows at the bottom sit closer to
/// each other, to their header and to the dividers around them than the other blocks do.
public enum WindowBlockGroup: Hashable {
    case block(WindowBlock)
    /// Dividers, the general header and compact rows, at least one row among them.
    case compactRows([WindowBlock])

    public static func groups(_ blocks: [WindowBlock]) -> [WindowBlockGroup] {
        var groups: [WindowBlockGroup] = []
        var run: [WindowBlock] = []
        func flush() {
            if run.contains(where: \.isCompactRow) {
                groups.append(.compactRows(run))
            } else {
                groups += run.map(WindowBlockGroup.block)
            }
            run = []
        }
        for block in blocks {
            if block.isCompactRow || [.settingsDivider, .generalHeader, .closingDivider].contains(block) {
                run.append(block)
            } else {
                flush()
                groups.append(.block(block))
            }
        }
        flush()
        return groups
    }
}

extension WindowBlock {
    var isGeneralSettingRow: Bool {
        switch self {
        case .lockScreen, .keepScreenOn, .launchAtLogin, .checkForUpdates, .appearance, .accent, .commandLineTool, .activityLog:
            return true
        case .settingsToggle, .safety, .sleepAndWake, .settingsDivider, .generalHeader,
             .closingDivider, .whatsNew, .howToUse, .quit:
            return false
        }
    }

    /// Rows of the menu-like lists: the general settings and the rows at the bottom.
    var isCompactRow: Bool {
        isGeneralSettingRow || [.whatsNew, .howToUse, .quit].contains(self)
    }
}
