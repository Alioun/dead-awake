<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Dead Awake app icon: a closed laptop with amber rays on a dark blue background">
</p>

<h1 align="center">Dead Awake</h1>

<p align="center">A macOS menu bar app that keeps your Mac awake, even with the lid closed.</p>

<p align="center">macOS 13+ · Apple silicon and Intel · MIT</p>

Dead Awake is a fork of [LidAwake](https://github.com/Vladimir-Podgornyi/LidAwake) by Vladimir Podgornyi. It keeps every LidAwake feature and its whole interface, leaves out LidAwake Pro, and installs its privileged helper without a paid Apple Developer ID. Version 2.0 replaces the small Dead Awake 1.x app and keeps its lid behaviors: it runs only while charging by default, sleeps a closed Mac when it switches to battery, and locks the screen and turns the display off when the lid closes.

## Why Dead Awake

- Keeps the Mac running with the lid closed. No external display is needed.
- Stops by itself when the Mac gets hot, when the battery runs low, when the timer ends or when the work is done, and runs only while charging unless you turn that off.
- Can wake the Mac at a set time every day, keep it running while the work goes on and let it sleep when the work is done.
- If the app quits unexpectedly or stops responding, normal sleep returns by itself within two minutes.
- Open source under the MIT license, with no account and no analytics. The only network activity is a daily check for updates, and it can be turned off.
- The interface is in English, German, Russian, Simplified Chinese, Japanese, French, Spanish, Brazilian Portuguese, Korean and Italian.

## Install

1. Download `Dead-Awake-<version>.dmg` from the [latest release](https://github.com/Alioun/dead-awake/releases/latest).
2. Open the DMG and drag Dead Awake to Applications.
3. Open Dead Awake from Applications. Its icon appears in the menu bar.

Dead Awake is signed ad hoc and not notarized, so macOS blocks the first launch:

- **macOS 15 and later.** Open the app once and close the warning. Then go to System Settings > Privacy & Security, scroll down to the message about Dead Awake and click Open Anyway. Confirm with your password.
- **macOS 13 and 14.** Control-click Dead Awake in Applications, choose Open, then click Open in the dialog.

Instead of these steps, you can remove the quarantine flag in Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/Dead Awake.app"
```

Launch at login is on by default and is set up on the first launch from Applications. After login the app starts in Off and does not turn a mode on by itself.

### Approve the helper once

The first time you choose Run with Lid Closed or turn on Wake at, the window shows Approval needed with an Approve button. Approve opens the macOS administrator prompt, which asks for your password once. With it, Dead Awake does three things:

- It copies its root tool to `/Library/PrivilegedHelperTools/io.github.alioun.dead-awake.power`, owned by root. The app computes the tool's SHA-256 before the prompt opens. Root installs its copy only when the bytes match, so a tool swapped in the bundle while the prompt waits is refused.
- It writes the sudoers rule `/etc/sudoers.d/dead_awake_uid_<uid>`, named by your numeric user ID, which lets your user run that tool through `sudo` without a password. `visudo` checks the rule before it is installed.
- It removes the sudoers rules that Dead Awake 1.x left behind for your user. Another account's rule stays, even when its file name matches.

Then it registers its helper as a launch agent in `~/Library/LaunchAgents` without asking, and the mode turns on. When an update changes the root tool, the window asks for approval again. The helper is installed only when the app is in the Applications folder. macOS may show a notification that Dead Awake added a background item. If background items for Dead Awake are turned off in System Settings > General > Login Items & Extensions, the helper cannot start and the window says so.

Requirements:

- macOS 13 or later.
- An administrator password for the one approval.

The DMG holds one app for Apple silicon and Intel. LidAwake was developed and tested on a MacBook Air (M1) with macOS 26. Dead Awake 2.0 has not been tested on an Intel Mac. The Glass appearance is available only on macOS 26 and later.

## What it does

Dead Awake keeps a Mac from sleeping in two situations: when you step away from the desk, and when the laptop is closed and travels with you. It lives in the menu bar, has no Dock icon, and offers one switch with three positions, so only one mode can be on at a time.

The window shows the three modes as cards. Only the selected one carries its short description. Below them are Settings, What's new and How to use Dead Awake. In Settings, the Sleep and wake and General sections can be collapsed.

| | Off | Keep Screen On | Run with Lid Closed |
|---|---|---|---|
| For | normal use | stepping away from the desk | the road |
| Screen | as usual | stays on | turns off and locks when the lid closes |
| Closing the lid | the Mac sleeps | the Mac sleeps | the Mac keeps running |
| Helper | not used | not used | required |
| Protections | none | timer only | all five |

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
    <img src="docs/images/window-light.png" width="320" alt="The Dead Awake window with Run with Lid Closed selected and the settings collapsed">
  </picture>
  <img src="docs/images/keep-screen-on.png" width="320" alt="The Dead Awake window with Keep Screen On selected and the Turn off after timer under the mode cards">
</p>

## Protections

Each protection is turned on separately in Settings.

| Protection | What it does | Default |
|---|---|---|
| Stop when the Mac gets hot | Ends the mode when macOS reports the thermal state as serious or critical | on |
| Stop on low battery | Ends the mode when the Mac runs on battery and the charge is at or below the limit, from 10 to 50 %. Not used while Only while charging is on, because the mode is already paused on battery | on, 20 % |
| Only while charging | Pauses the mode on battery power and resumes it when power is connected. The Turn off after timer keeps counting during the pause | on |
| Turn off after | Ends the mode after the chosen time, from 30 min to 8 hours, counted from the moment it was switched on | off, 2 hours. Set once to 4 hours when Sleep when idle and watched apps first meet, see [Watched apps](#watched-apps) |
| Sleep when idle | Ends the mode when nothing has been working on the Mac for the chosen time, from 10 to 60 min | off, 20 min. Turns itself off when the mode ends |

The timer applies to both modes. The other four protections apply only to Run with Lid Closed.

In Run with Lid Closed, the protections and the timer run in the helper, not in the app, so they keep working if the app crashes or stops responding. If the battery level, the power source or the thermal state cannot be read while the matching protection is on, the mode turns off.

When the Mac switches to battery with the lid closed and Only while charging is on, the helper clears the sleep flag and puts the Mac to sleep at once. macOS decides about lid sleep when the lid closes and does not decide again when the flag is cleared later, so without this step the closed Mac would keep running.

When a protection ends or pauses the mode, Dead Awake shows a notification and the reason in its window. While Run with Lid Closed waits for power, the window shows a Dead Awake paused banner. If the app was not running when the mode ended, it shows the reason the next time it starts.

Lock screen when the lid closes is on by default and locks the screen as soon as the lid closes in Run with Lid Closed. Dead Awake then turns the display off with `pmset displaysleepnow`, also when the lock is turned off. Neither happens while an external display is connected, because the closed Mac then works like macOS's own clamshell mode. The lock uses a private macOS function. If a macOS version does not have it, the window says so.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
    <img src="docs/images/settings-light.png" width="320" alt="The Dead Awake window in Run with Lid Closed with all settings expanded">
  </picture>
</p>

### Sleep when idle

Turn it on when the Mac has a long job to finish with the lid closed: an AI coding agent such as Claude Code or Codex, a build, a video render. When the job is done, the mode ends. With the lid closed, the Mac then goes to sleep. With the lid open, the usual macOS sleep settings apply.

Each minute the helper looks for four signs of work:

- The processor load, averaged over the minute, is above about 1.5 cores.
- A program asks macOS not to sleep, as the `caffeinate` command does.
- Programs started by an app from [Watched apps](#watched-apps) used the processor.
- The keyboard, mouse or trackpad was used.

A minute with none of them is a quiet minute. When the chosen number of quiet minutes is reached, the mode ends. A sleep request, work in a watched app or input starts the count over. A short burst of load only holds the count where it is. Load that lasts three minutes in a row starts it over.

Network and disk activity by themselves are not counted, so a download keeps the Mac awake only if the program downloading asks macOS not to sleep, as Safari does. Sleep requests from the services of macOS itself and a program that waits for your answer are not counted either.

The helper runs as your user, so it sees only your own processes. Processes of root and of other users count neither as watched-app work nor as the busiest process in the run report.

While the mode is on, the row in Settings shows what is keeping the Mac awake or how many quiet minutes have been counted.

Sleep when idle applies to one session. When Run with Lid Closed turns off, for any reason, the setting turns itself off too, so the next session keeps the Mac awake until you turn it on again.

If a tool does not ask macOS to stay awake and uses little processor time, Dead Awake cannot tell that it is working. Start it through `caffeinate`, which holds a sleep request until the command exits:

```sh
caffeinate -i make release
```

### Watched apps

A coding agent in an editor thinks on a server and barely uses the processor, so on its own it can look idle. Watched apps in Settings fixes that: choose the editor or terminal you run it in. When a program that app started, together with the programs it started in turn, uses more than 0.5 seconds of processor time in a minute, Dead Awake counts that minute as work. A program that only waits does not count. The app's own processes, its windows included, are not counted as its work. Typing or clicking in it counts as keyboard and mouse use, as in any other app. The window lists the apps that are open now and the watched apps that are not, and marks the ones whose started programs are working.

<p align="center">
  <img src="docs/images/watched-apps.png" width="440" alt="The Watched apps window: Example Editor and Example Shell are watched, and the programs Example Editor started are working">
</p>

The first time Sleep when idle is on and the list has an app, in either order, Turn off after is set to 4 hours if it is off, so a stuck app can't keep the Mac awake forever. If a mode is running, this happens when it ends. It happens once, until the list is emptied, and not when Sleep when idle is on only for a session started by Wake at. You can change it in Settings.

A closed laptop in a bag cools poorly. The protections reduce the risk but do not remove it. The thermal protection reacts only to what macOS itself reports as overheating. In tests on a MacBook Air (M1) under full processor load, the system reported a nominal thermal state throughout, so this protection has never been seen to trip.

### Watching a movie on an external display

To keep a movie playing on a TV or monitor with the lid closed, connect power, choose Run with Lid Closed and turn off Sleep when idle, because a video player does not count as work. With the external display connected, Dead Awake neither locks the screen nor turns the display off when the lid closes. If macOS switches the external display to another desktop when the lid closes, turn off Automatically rearrange Spaces based on most recent use in System Settings > Desktop & Dock.

## Wake at

Closed the Mac for the night, but need it in the morning for a scheduled job? Turn on Wake at in Settings and choose the time. Every day at that time the Mac wakes up, and if it is on power, Dead Awake turns on Run with Lid Closed with Sleep when idle for that session. The Mac keeps running while the work goes on and goes back to sleep when it is done.

- On battery, the mode is not turned on and the Mac goes back to sleep. With the lid closed, macOS wakes a Mac on battery only briefly and does not tell apps about it.
- The mode is turned on only after a wake at the chosen time, and only when Off is selected. If the Mac is already awake at that time, nothing changes.
- Dead Awake must be running. If it is not, the Mac wakes up and goes back to sleep.
- The helper schedules the next two wakes with macOS through the root tool. `pmset -g sched` lists them under `io.github.alioun.dead-awake.helper`. Turning Wake at off, or unregistering the helper, removes them.

## Run report

Run report… opens a window with one entry for each time the Mac stayed awake with its lid closed. The sidebar lists the runs, newest first. A run shows how it ended, how long the Mac was awake, the battery it used, the peak battery temperature and why it stopped: all work was done, the timer cap ran out, a protection such as low battery stopped it, or you turned it off. Below that, each agent session and build has a lane on a time axis, with the stretches it waited drawn as outlines, and a line shows the battery level with the temperature peak marked. The raw log of the run is folded away at the bottom.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/run-report-dark.png">
    <img src="docs/images/run-report-light.png" width="720" alt="The Run report window with a night run: three session lanes, the battery falling from 95% to 64% and a temperature peak of 41 °C">
  </picture>
</p>

Dead Awake keeps the last 60 runs in a file on this Mac, `~/Library/Application Support/io.github.alioun.dead-awake/runs.json`, readable only by your user account. It is never sent anywhere. A run holds session names and project folder names, never what a session was asked or printed.

## Automatic logout

macOS can log you out after a period of inactivity. The setting is in System Settings > Privacy & Security > Advanced… > Log out automatically after inactivity. The Advanced… button is at the bottom of Privacy & Security. Logging out quits all apps, Dead Awake included, so the mode ends with the session. Dead Awake only reads this setting. It does not change it or work around it.

When the setting is on and Keep Screen On or Run with Lid Closed is selected, the window shows macOS will log you out with the delay, the path to the switch and a button that opens the Advanced… window of Privacy & Security. On versions other than macOS 26 the button may open Privacy & Security itself. The warning is not shown when Turn off after is on and set no longer than the logout delay, because the timer ends the mode first. The warning can be dismissed with its close button. It comes back only if the logout delay is set shorter than it was when dismissed.

To see what Dead Awake reads:

```sh
"/Applications/Dead Awake.app/Contents/MacOS/DeadAwake" --auto-logout-status
```

It prints `auto-logout=` followed by the delay in seconds, or `auto-logout=off`.

## Updates

Once a day the app asks `github.com` for the number of the latest Dead Awake release, and if that gives no answer the app can use, `api.github.com`. The requests carry no data about you or your Mac. Their User-Agent contains only the app version. Nothing is downloaded. If a newer version exists, the window shows Update available with a Download button that opens the releases page. A failed check is silent.

The check is turned off with the Check for updates toggle in Settings, and then no requests are made. Updates are installed by hand: download the new DMG, choose Quit Dead Awake, and drag Dead Awake over the old copy in Applications. Finder does not replace the app while it is running. The new copy needs Open Anyway again, and it asks for approval again when its root tool changed.

Dead Awake makes no other network requests and contains no analytics. The helper does not use the network.

## Command line tool

Scripts, hooks and agents talk to Dead Awake through the `dead-awake` command, which lives inside the app. In the Dead Awake window, open Settings and choose Install command line tool under General. macOS asks for your administrator password once, and Dead Awake links `/usr/local/bin/dead-awake` to the copy in the app. Without the link, run it as `"/Applications/Dead Awake.app/Contents/MacOS/dead-awake"`.

```sh
dead-awake run -- make release             # keeps the Mac awake while make runs, exits with its code
dead-awake run --notify -- ./deploy.sh     # the same, and asks for an alert when it ends
dead-awake run --name nightly -- ./job.sh  # names the session instead of using the program's name
dead-awake status                          # the mode and the running sessions
dead-awake status --json                   # the same as JSON, shape below
dead-awake mode off                        # off, auto or on, as the switch in the window
dead-awake report "data import" working    # announces a named run: working, waiting or done
```

- **`run`** adds a session named after the program, such as `make`, in the current folder, and holds it until the command exits. The arguments stay out of the name, because they can hold an agent's prompt. Pass `--name` for a more telling name. The command shares the terminal, so Control-C reaches it as usual. When `dead-awake` is killed, the session ends with it. When the app cannot be reached, the command still runs, and `dead-awake` warns that no session holds the Mac.
- **`report`** keeps one session per name. The window and the status show the first 120 characters of a name. `working` counts as work, `waiting` counts as idle, and `done` ends the session. The session stays after the reporting script exits, until a `done` arrives.
- **`mode`** moves the switch. If the helper needs your approval first, `dead-awake` prints what the window asks for and exits with 1.
- When Dead Awake is not running, `dead-awake` starts it first and waits up to 10 seconds for it.

Exit codes: `run` exits with the command's code, or 128 plus the signal number when a signal ended it. It exits with 127 when the command is not found and 126 when it cannot run. Every command exits with 64 for wrong arguments, 69 when Dead Awake cannot be reached and 1 when Dead Awake refuses the request.

`status --json` prints this shape. Shortcuts actions and remote status use the same fields, so fields are only ever added, and `schema` goes up if one changes its meaning.

```json
{
  "keepingAwake" : true,
  "mode" : "automatic",
  "paused" : false,
  "schema" : 1,
  "sessions" : [
    {
      "changedAt" : "2026-11-30T00:01:30Z",
      "folder" : "/Users/me/projects/app",
      "id" : "report:data import",
      "kind" : "namedRun",
      "name" : "data import",
      "startedAt" : "2026-11-30T00:00:00Z",
      "state" : "working"
    }
  ],
  "sleepsAt" : null
}
```

- `mode` is `off`, `automatic` or `on`.
- `keepingAwake` is true while Dead Awake keeps the Mac from sleeping with the lid closed. `paused` is true while that hold waits on battery for the charger.
- `sleepsAt` is when the Mac may sleep after the work ended, or null outside that wait. Times are ISO 8601 in UTC.
- `sessions` lists the running sessions and the recently finished ones, in the order they started. `kind` is `agent`, `build`, `sleepAssertion` or `namedRun`. `state` is `working`, `waiting` or `finished`. `folder` is null when the folder is unknown.

The command reaches the app through a socket file, `~/Library/Application Support/io.github.alioun.dead-awake/cli.sock`, which only your user account can open. The app answers only processes that run as you, and it opens no network port.

## Links and Shortcuts

Dead Awake opens `deadawake://` links, so a bookmark, a launcher or another app can move the switch or open a window:

| Link | What it does |
| --- | --- |
| `deadawake://mode/off` | Moves the switch to Off |
| `deadawake://mode/auto` | Moves the switch to Automatic |
| `deadawake://mode/on` | Moves the switch to On |
| `deadawake://window` | Opens the window under the menu bar icon |
| `deadawake://report` | Opens the run report |

Any web page can open a link, so no link puts the Mac to sleep. When the switch cannot move, for example because the helper needs your approval, the window opens and says why.

The Shortcuts app lists three Dead Awake actions:

- **Set Mode** moves the switch to Off, Automatic or On, as `dead-awake mode` does.
- **Get Status** returns the text of `dead-awake status --json`, in the shape above. Pass it to Get Dictionary from Input to read single fields.
- **Keep Awake for Minutes** keeps the Mac awake for 1 to 1440 minutes, even when no work runs. The timer cap and the protections still end the hold. When the switch is Off, the action moves it to Automatic first. In On it changes nothing, since On already holds the Mac.

An action fails with the reason when Dead Awake refuses it, as the command line tool does.

## How the helper works

Run with Lid Closed sets the system flag `SleepDisabled`, as `pmset -a disablesleep 1` does. Three parts work together:

- **The app** runs as you and shows the window. It talks to the helper over XPC.
- **The helper** is a launch agent in your login session, `~/Library/LaunchAgents/io.github.alioun.dead-awake.helper.plist`. It runs as you, holds the session and runs the protections.
- **The root tool** is the only part that runs as root. The helper starts it through `sudo -n`, allowed by the sudoers rule from the approval. The tool accepts exactly five commands: turn `SleepDisabled` on or off, sleep the Mac now, schedule or cancel a wake, and print its build. It refuses everything else.

More details:

- **Lease.** The helper keeps the flag only while the app keeps renewing the session. The app renews every 30 seconds, and the lease lasts two minutes of awake time. If the renewals stop, the helper clears the flag and normal sleep returns. Quitting Dead Awake turns the mode off first.
- **At login, not at boot.** launchd starts the helper when you log in and again after a crash. On start it clears a flag that it set earlier and, if that fails, retries every 30 seconds. With nothing to do it exits after two minutes. When you log out or shut down, the helper clears its flag before it exits. After a power loss, a flag the helper had set stays until you log in again. When the app starts, it also ends a session left over from its previous run.
- **Someone else's flag.** If `SleepDisabled` was set by another program, Dead Awake does not clear it. The helper records the flags it sets in `~/Library/Application Support/io.github.alioun.dead-awake`. If the other program clears its flag during a Dead Awake session, the helper sets the flag again and treats it as its own.
- **Trust boundary.** An ad hoc signature carries no team, so the app and the helper check each other by signing identifier only. A program running as your user could sign itself with that identifier and talk to the helper. The same program could also run the root tool through `sudo` directly, because the sudoers rule allows that for your user. Both paths reach the same five commands, and only root can change the installed tool. The XPC check therefore protects exactly as much as the sudoers rule: any program running as you can keep the Mac awake, put it to sleep or schedule a wake, and gets nothing more as root.

Keep Screen On does not use the helper. It holds a power assertion that prevents idle display sleep, as `caffeinate -d` does.

This design replaces LidAwake's root daemon, which depends on the Developer ID signature of the LidAwake developer. A launch agent registered through `SMAppService` with an ad hoc signature stops after an update, because macOS ties it to the old binary. A plain plist loaded with `launchctl bootstrap` keeps working when the app is replaced.

## If the Mac does not sleep

Check the flag:

```sh
pmset -g | grep SleepDisabled
```

`SleepDisabled 1` means sleep is disabled. `SleepDisabled 0` or no such line means it is not.

To clear the flag by hand, first set Dead Awake to Off or quit it, otherwise the helper sets the flag again on the next renewal. Then run:

```sh
sudo pmset -a disablesleep 0
```

This also clears a flag that another program has set.

To see the state of the root tool and the helper:

```sh
"/Applications/Dead Awake.app/Contents/MacOS/DeadAwake" --helper-status
```

If Sleep when idle ended while a program was asking the Mac to stay awake, the helper may have failed to read the sleep requests. It writes these failures to the system log, with the code macOS returned:

```sh
/usr/bin/log show --last 1d --predicate 'subsystem == "io.github.alioun.dead-awake.helper"'
```

## Uninstall

The helper's plist points into the app bundle, so unregister it before deleting the app.

1. In the Dead Awake window, choose Off, open Settings and turn off Launch at login.
2. Choose Quit Dead Awake.
3. Unregister the helper and remove the wakes it scheduled:

   ```sh
   "/Applications/Dead Awake.app/Contents/MacOS/DeadAwake" --uninstall-helper
   ```

   Without the app, remove the launch agent by hand:

   ```sh
   launchctl bootout "gui/$UID/io.github.alioun.dead-awake.helper"
   rm ~/Library/LaunchAgents/io.github.alioun.dead-awake.helper.plist
   ```

4. Remove the root tool and the sudoers rules:

   ```sh
   sudo rm -f /Library/PrivilegedHelperTools/io.github.alioun.dead-awake.power "/etc/sudoers.d/dead_awake_uid_$(id -u)" "/etc/sudoers.d/dead-awake-${USER//./_}" "/etc/sudoers.d/lid-awake-${USER//./_}"
   ```

   The last two names come from Dead Awake 1.x. Accounts named `first.last` and `first_last` share them, so leave them out when another account on this Mac shares yours.

5. Remove the command line tool's link, if you installed it:

   ```sh
   sudo rm -f /usr/local/bin/dead-awake
   ```

6. Move Dead Awake from Applications to the Trash.
7. Optionally, remove the settings and the folder with the run report and the helper's records:

   ```sh
   defaults delete io.github.alioun.dead-awake
   rm -r "$HOME/Library/Application Support/io.github.alioun.dead-awake"
   ```

## Build from source

You need macOS and Xcode 26. The scripts call `swift build`, `lipo`, `xcrun actool` and `codesign`. The project is a Swift package without an Xcode project file.

```sh
swift test                          # runs the unit tests
scripts/check-localizations.sh      # checks that every interface string exists in all ten languages
scripts/build-app.sh                # builds build/Dead Awake.app for Apple silicon and Intel
scripts/install-app.sh              # quits running copies, installs to /Applications and starts the app
scripts/release.sh                  # builds the app and packs build/Dead-Awake-<version>.dmg
```

`build-app.sh` builds each architecture in its own scratch folder under `.build`, joins the three executables with `lipo` and signs everything ad hoc. Each executable gets its own signing identifier, and the script checks that the app and the helper accept each other. `release.sh` packs the DMG without notarization.

`install-app.sh` quits Dead Awake and Lid Awake, the name of Dead Awake 1.0 and 1.1, and kills a copy that is still running after 5 seconds. It removes the copies that the 1.x build script put in `~/Applications`, installs the app to `/Applications` and starts it through Finder.

To release, raise `CFBundleShortVersionString` in `Resources/Info.plist` and push to `main`. The Build workflow runs the tests and the localization check, builds the DMG and creates the release `v<version>` with it when that release does not exist yet.

## Languages

The interface is in English, German, Russian, Simplified Chinese, Japanese, French, Spanish, Brazilian Portuguese, Korean and Italian. The language follows the system settings. To use another of these languages for this app only, choose Dead Awake in System Settings > General > Language & Region > Applications and select the language.

The translations come from LidAwake. Moon reviewed its Korean translation.

## License and credit

Dead Awake is a fork of [LidAwake](https://github.com/Vladimir-Podgornyi/LidAwake) by Vladimir Podgornyi, released under the [MIT license](LICENSE). The license keeps the LidAwake copyright notice beside the one for the Dead Awake changes. The How to use Dead Awake window credits LidAwake in every language and links to it.
