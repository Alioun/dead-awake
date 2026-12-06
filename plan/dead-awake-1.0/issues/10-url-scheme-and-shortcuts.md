# 10: Add the deadawake:// URL scheme and three Shortcuts actions

Status: resolved
Type: AFK task
Blocked by: 03, 09
Sources: [CLI and automation surface](https://github.com/Alioun/dead-awake/issues/8)

## Question

- **URL scheme.** `deadawake://mode/off`, `deadawake://mode/auto` and `deadawake://mode/on`, plus links that open the popover's window and the run report. No link puts the Mac to sleep, since any web page can open one.
- **Shortcuts.** App Intents for Set Mode (Off, Automatic or On), Get Status (the sessions and the power state, from the same data as `dead-awake status --json`) and Keep Awake for N Minutes, which still stops at the timer cap and the protections.

Register the scheme in `Resources/Info.plist`. Test URL parsing in unit tests.

## Comments

### Answer

`DeadAwakeLink` in `Sources/LidAwakeCore/DeadAwakeLink.swift` parses the links, and `Automation` in `Sources/LidAwakeCore/Automation.swift` carries them out for the links and Shortcuts alike. It moves the switch through the same path as `dead-awake mode`, so a refusal reads the same.

- **Links.** `deadawake://mode/off`, `mode/auto` (also `mode/automatic`) and `mode/on` move the switch. `deadawake://window` opens the menu bar window by clicking the icon, and `deadawake://report` opens the run report. Case and a trailing slash do not matter, and any other link is logged and ignored. No link sleeps the Mac. When a mode link is refused, the window opens and shows the reason. `Resources/Info.plist` registers the scheme under `CFBundleURLTypes`.
- **Shortcuts.** `Sources/LidAwake/ShortcutsActions.swift` holds Set Mode, Get Status and Keep Awake for Minutes. Get Status returns the text of `dead-awake status --json`. Keep Awake takes 1 to 1440 minutes and calls `ModeController.keepAwake(minutes:)`, so the timer cap and the protections still end the hold. Defaults chosen: in Off it moves the switch to Automatic first, and in On it changes nothing, so no deadline carries into a later Automatic. An action that Dead Awake refuses fails with the reason. The actions reach the app through `AppAutomation`, and an action that runs while the app launches waits for it.
- **Build.** SwiftPM does not write the App Intents metadata that Shortcuts reads. `scripts/build-app.sh` now builds with `-emit-const-values` and runs Xcode's `appintentsmetadataprocessor` into `Contents/Resources/Metadata.appintents`, then checks that all three actions are there. CI fails without it, and a Mac with only the Command Line Tools builds the app without the actions and warns. `scripts/check-localizations.sh` also counts the `Summary("…")` strings, which Shortcuts reads with `${parameter}` placeholders.
- **Tests.** `DeadAwakeLinkTests` covers the links, including that none sleeps the Mac. `AutomationTests` and three `ModeControllerTests` cover the status text, refusals and Keep Awake in each switch position.
- **Left open.** Nobody has opened a link or run an action in the running app yet. The metadata step ran with Xcode 27. CI's Xcode 26 may lay out the build folder differently, and the step then fails CI with a clear error.
