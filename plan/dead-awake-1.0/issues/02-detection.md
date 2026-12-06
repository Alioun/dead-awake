# 02: Detect agent sessions, builds and other sleep assertions as work

Status: resolved
Type: AFK task
Blocked by: 01
Sources: [How coding agents and long jobs show they are working](https://github.com/Alioun/dead-awake/issues/2), [Agent awareness: what counts as an agent at work](https://github.com/Alioun/dead-awake/issues/6)

## Question

Feed sessions into the session model from three detectors that need no setup.

- **Sleep assertions.** Any program that holds a sleep assertion counts as work, shown under its process name. T3 Code and interactive Claude Code hold one while busy. The root tool already reads assertions.
- **Process scan.** Find Claude Code, Codex and T3 Code by process name, CPU use and writes to their session logs. Each process becomes its own session with its project folder from the working directory, shown as "Claude Code · dead-awake: working".
- **Builds.** Load above 1.5 cores counts as work, shown as "Build running: <busiest process>".
- **Also count this app.** A manual list of apps that count as work while they run, for builds and renders. It replaces the app picker inside LidAwake's watched apps window. Ticket 06 moves the list into Settings and removes `WatchedAppsWindow.swift`.
- **Process-exit check.** A session whose process has exited ends, even when no hook reported it.

When a detector and a hook (ticket 04) describe the same process, the session shows once. Unit tests cover the merge, the 1.5-core threshold and the exit check with fake process data.

## Comments

### Answer

Detection runs in the app, in `Sources/LidAwakeCore/WorkDetector.swift` and `WorkDetection.swift`. It scans every 10 seconds in every switch position, so the popover lists work in Off too. It reads only what any program of the user may read, so it needs no setup.

- `DetectionRules` turns each scan into sessions. `DetectionChanges` merges them into `SessionRegistry` and runs the exit check. Both are pure and tested with fake process data in `Tests/LidAwakeCoreTests/DetectionTests.swift`.
- **Process scan.** The processes named `claude` and `codex` and the main executable of any `T3 Code*.app` are agent sessions, each with its working directory as the project folder. A working directory of home or `/` names no project. An agent works while it was active in the last 60 seconds, and waits otherwise. Active means one of three things: it holds a sleep assertion, it and the programs it started used more than 0.05 cores since the last scan, or its session log changed. The Claude Code log is the newest `.jsonl` in `~/.claude/projects/<folder>/`. The Codex log is the `.jsonl` it holds open under `~/.codex/sessions/`. T3 Code's processor use does not count, because its window keeps it busy.
- **Sleep assertions.** Each other holder is a session under its process name. An assertion held by an agent or by a program it started goes into that agent's session, so T3 Code and Claude Code show once. The rules that leave out system and display assertions moved from the helper into `LidAwakeShared`, together with the process and assertion readers.
- **Builds.** Load above 1.5 cores, averaged over the last minute, is one session named "Build running: <busiest process>".
- **Also count this app.** The stored watched apps list now counts each app as work while it runs. The Watched Apps window says so, and the old measurement of what an app started is gone.
- **Merge and exit.** `WorkSession` carries an optional process (pid and start time). A detected session whose pid already has a session from a hook or the CLI is left out. Any running session whose process exited ends, and an unreadable process list ends nothing. Ticket 04 only has to pass the agent's pid. Each scan reaches the registry through `SessionRegistry.batch` as one change, so ModeController never sees a moment without work while one agent stops and another starts.
