# Lid Awake

A menu bar app that keeps a MacBook running with its lid closed while it is on power.

macOS sleeps on lid close unless an external display is attached, and `caffeinate` cannot stop that. The switch that can is `pmset -a disablesleep 1`, which needs root. Lid Awake turns that switch on and off from the menu bar.

## Behavior

- **Stay awake with lid closed** sets `disablesleep` to 1 while the Mac is on AC power. A sun icon means the setting is on, a moon means the Mac sleeps on lid close.
- **On battery** the app sets it back to 0 and shows "Paused on battery", so a closed Mac in a bag still sleeps. Back on power, it turns the setting on again.
- **On quit**, and at logout or shutdown, the app sets it to 0. "Open at login" starts the app again with the last choice.
- A `disablesleep 1` made in a terminal counts as "on" when the app starts.

## Privileges

The first click asks for an admin password once. The app then installs `/etc/sudoers.d/lid-awake`, which lets the current user run exactly `/usr/bin/pmset -a disablesleep 0` and `/usr/bin/pmset -a disablesleep 1` without a password, and nothing else. Every later toggle runs those through `sudo -n`. To remove the app's rights, delete that file with `sudo rm /etc/sudoers.d/lid-awake`.

## Build

```sh
./build.sh
```

The script compiles `LidAwake.swift` with `swiftc`, signs the bundle ad hoc and installs it as `~/Applications/Lid Awake.app`. It needs only the Xcode command line tools.
