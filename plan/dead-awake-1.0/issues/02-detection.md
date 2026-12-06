# 02: Detect agent sessions, builds and other sleep assertions as work

Status: ready-for-agent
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
