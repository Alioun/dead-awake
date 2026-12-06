# 10: Add the deadawake:// URL scheme and three Shortcuts actions

Status: ready-for-agent
Type: AFK task
Blocked by: 03, 09
Sources: [CLI and automation surface](https://github.com/Alioun/dead-awake/issues/8)

## Question

- **URL scheme.** `deadawake://mode/off`, `deadawake://mode/auto` and `deadawake://mode/on`, plus links that open the popover's window and the run report. No link puts the Mac to sleep, since any web page can open one.
- **Shortcuts.** App Intents for Set Mode (Off, Automatic or On), Get Status (the sessions and the power state, from the same data as `dead-awake status --json`) and Keep Awake for N Minutes, which still stops at the timer cap and the protections.

Register the scheme in `Resources/Info.plist`. Test URL parsing in unit tests.

## Comments
