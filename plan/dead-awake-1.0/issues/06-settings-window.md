# 06: Move secondary options into a standard macOS Settings window

Status: ready-for-agent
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
