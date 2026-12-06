# 09: Record each closed-lid run and show it in a run report window

Status: ready-for-agent
Type: AFK task
Blocked by: 01, 02
Sources: [Keep, rework or drop each LidAwake feature](https://github.com/Alioun/dead-awake/issues/5), [Visual design built around running work](https://github.com/Alioun/dead-awake/issues/9), `docs/design/run-report-dark.png`

## Question

Replace LidAwake's activity log with a run report per closed-lid run. Load the `impeccable` skill and build from `docs/design/run-report-dark.tsx`.

- **Record.** For each run: the sessions that kept the Mac awake and their lanes over time, awake time, battery used, battery and temperature samples, peak temperature, and why it ended (work done, sleep now, a protection, the timer cap, the user).
- **Window.** A sidebar lists runs newest first. The detail pane shows the heading, a sentence on how the run ended, the four facts, the session lanes on a time axis, a battery line with the temperature peak marked, and the raw log collapsed behind a disclosure.
- Keep a bounded history, such as the last 60 runs, and migrate nothing from the old activity log.
- Remove `ActivityLogWindow.swift` once the report replaces it. Add a temporary "Run report…" row to the current popover. Ticket 05 redraws the popover and wires "+N more" to this window.

## Comments
