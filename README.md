# Dead Awake

Keeps your MacBook running with the lid closed.

Dead Awake is a menu bar app. It keeps the Mac awake with the lid shut while it is on power, and lets it sleep on battery. Versions 1.0 and 1.1 were called Lid Awake.

macOS sleeps on lid close unless an external display is attached, and `caffeinate` cannot stop that. The switch that can is `pmset -a disablesleep 1`, which needs root. Dead Awake turns that switch on and off from the menu bar.

## Install

1. Download `Dead-Awake-<version>.dmg` from the [latest release](https://github.com/Alioun/dead-awake/releases/latest).
2. Open it and drag "Dead Awake" onto the Applications folder.
3. Open Dead Awake from Applications. The app has no paid Apple signature, so macOS blocks the first launch. Open System Settings, go to Privacy & Security, and click "Open Anyway" next to the message about Dead Awake.

It runs on macOS 13 or later, on Apple Silicon and Intel Macs.

If Lid Awake is installed, quit it and move it to the Trash first. Both apps change the same setting, so a running Lid Awake turns it back on after Dead Awake turns it off, and its "Open at login" entry starts it again until the app is gone. `./build.sh` does this for the copy it installed in `~/Applications`.

## Behavior

- **Stay awake with lid closed** sets `disablesleep` to 1 while the Mac is on AC power. A sun icon means the setting is on, a moon means the Mac sleeps on lid close.
- **On battery** the app sets it back to 0 and shows "Paused on battery", so a closed Mac in a bag still sleeps. If the lid is already closed at the unplug, the app puts the Mac to sleep, because macOS made its lid decision while the setting was still on. Back on power, it turns the setting on again.
- **When the lid closes** while the setting is on, the app locks the screen and turns the built-in display off, as sleep would have. With an external display attached it does neither, since macOS then runs its own clamshell mode and you work on that display.
- **On quit**, and at logout or shutdown, the app sets it to 0. "Open at login" starts the app again with the last choice.
- While the app runs it owns the setting. A `disablesleep 1` made in a terminal counts as "on" when the app starts, and opening the menu puts back any later change.

## Privileges

The first click asks for an admin password once. The app then installs `/etc/sudoers.d/dead-awake-<user>`, which lets the current user run exactly `/usr/bin/pmset -a disablesleep 0`, `/usr/bin/pmset -a disablesleep 1` and `/usr/bin/pmset sleepnow` without a password, and nothing else. Every later change runs through `sudo -n`.

Until that approval, the app cannot turn the setting off. The menu then says "Not approved" and offers to approve. To remove the app's rights, quit it first so it turns lid sleep back on, then run `u=${USER//./_}; sudo rm -f /etc/sudoers.d/dead-awake-$u /etc/sudoers.d/lid-awake-$u`. The file names write each dot in the user name as `_`. The second file is the rule Lid Awake installed. Dead Awake uses it as it is.

## Build

```sh
./build.sh       # build, install as ~/Applications/Dead Awake.app and start it
./build.sh dmg   # build and pack build/Dead-Awake-<version>.dmg
```

The script compiles `DeadAwake.swift` with `swiftc` for both architectures and signs the bundle ad hoc. It needs only the Xcode command line tools.

## Release

GitHub Actions builds the DMG on every push and pull request. When a push to `main` carries a version in `Info.plist` (`CFBundleShortVersionString`) that has no release yet, the workflow publishes release `v<version>` with the DMG attached. To release, raise that version and push.

## License

MIT, see [LICENSE](LICENSE).
