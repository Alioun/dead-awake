# 09: Record each closed-lid run and show it in a run report window

Status: resolved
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

### Answer

`RunRecorder` in `Sources/LidAwakeCore` records each run. It takes the place of the activity log: the mode controller, the wake scheduler and the sleep recorder log their events to it. A run starts at a mode-on event and ends at the mode-off event. A run during which the lid never closed is dropped when it ends.

- **Record.** `RunRecord` holds the lid changes, one lane per session with its working and waiting stretches, battery and temperature samples taken each minute, the peak temperature, the run's events and the stop with its reason. A build lane is named after the busiest process, such as "Build · swift-frontend". Sleep and wake events mark the stretches the Mac slept, which don't count as awake time.
- **Storage.** `RunStore` keeps the last 60 finished runs in `runs.json` and the running one in `current-run.json`, both in the app's Application Support folder. A run left open by a quit or a crash ends where its record ends. Nothing moves over from the old activity log, and its file is deleted.
- **Window.** `RunReportWindow.swift` follows `docs/design/run-report-dark.tsx`. A sidebar lists runs newest first under This week and Earlier. The detail pane shows the heading, a sentence on how the run ended, the four facts, the session lanes and This Mac on one time axis, the battery line with the temperature peak, and the raw log behind a disclosure. `RunReportPresentation.swift` computes the text and geometry and is unit tested.
- **Menu.** The menu bar window's "Run report…" row stands where the Activity log row was. `ActivityLogWindow.swift` and the `log` command are gone. Ticket 05 redraws the popover and wires "+N more" to this window.
- **Languages.** Every string is in the 10 tables. `LocalizationTests` checks the session plural and the main report strings.
- **Tests.** `RunRecorderTests`, `RunStoreTests` and `RunReportPresentationTests`. `--render-window` draws the report in light, dark, with the raw log open, empty, and with a run the Mac slept through. `docs/images/run-report-dark.png` and `run-report-light.png` are in the README.
