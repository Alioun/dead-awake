# 06: Move secondary options into a standard macOS Settings window

Status: resolved
Type: AFK task
Blocked by: 01, 02
Sources: [Keep, rework or drop each LidAwake feature](https://github.com/Alioun/dead-awake/issues/5)

## Question

Give Dead Awake a standard macOS Settings window that holds everything the popover no longer shows.

- General: the minutes before a closed Mac sleeps after the work ends (5 by default), "Keep the screen on while the lid is open", Wake at, launch at login.
- Protections: battery temperature limit (45 °C), heat, battery limit, "Only while charging", lock on lid close, timer cap.
- Agents: the "also count this app" list from ticket 02, moved here from `WatchedAppsWindow.swift`, which goes away. Ticket 04 adds the Connect buttons here, and ticket 07 adds Alerts.
- Drop the theme and accent pickers. The app follows the system appearance.
- Keep What's new, rewritten with news for Dead Awake only, and keep the automatic-logout warning and the update check as they are.

## Comments

### Answer

Settings is a standard macOS Settings window, opened from the "Settings…" row of the menu window or with ⌘,. `SettingsWindowController` in `Sources/LidAwake/SettingsWindow.swift` builds it as an `NSTabViewController` with toolbar tabs in the `.preference` style, one `NSHostingController` per pane, and keeps one window that reopens on the pane shown last (`SettingsPane` in `Sources/LidAwakeCore`). The SwiftUI `Settings` scene was left out because it does not open reliably from a menu bar app without a Dock icon on macOS 14 and later. The window answers ⌘W and Esc, since the app has no main menu.

- **General.** Sleep after the work ends (5 min by default), Keep the screen on while the lid is open, Wake at with its time and switch, Launch at login, Check for updates and the command line tool row. They are grouped SwiftUI forms in `Sources/LidAwake/SettingsPanes.swift`.
- **Protections.** Stop when the Mac gets hot, the battery temperature limit (45 °C), Only while charging, Stop on low battery, Turn off after and Lock screen when the lid closes. Battery rows turn off on a Mac without a battery and say why.
- **Agents.** The app list moved from `WatchedAppsWindow.swift`, which is gone, into `Sources/LidAwake/AgentsSettingsPane.swift`. Ticket 04 adds the Connect buttons there and ticket 07 adds Alerts.
- **Appearance.** The theme, accent and window style pickers are gone. The app follows the system appearance with one amethyst accent, `#6A55E0` light and `#8E7CF7` dark, in `Accent.swift`. The bundle also names it as its `AccentColor` (`Resources/Accent.xcassets`, `NSAccentColorName`), so AppKit controls such as the selected Settings tab use it while the system accent is Multicolor. This covers the accent part of ticket 05.
- **Menu window.** The settings sections left the popover. It keeps the mode cards, sessions, Activity log, Settings, What's new, How to use and Quit.
- **What's new.** It lists the Dead Awake 1.0 news only. The automatic-logout warning and the update check are unchanged.
- **Checks.** `swift test` (610 tests) and `scripts/check-localizations.sh` pass. 11 new strings are in all 10 tables and 16 unused ones are gone. `--render-window` renders each pane in light and dark.
