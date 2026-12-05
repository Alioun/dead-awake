# How coding agents and long jobs show they are working

Research for [issue #2](https://github.com/Alioun/dead-awake/issues/2), part of the map in [issue #1](https://github.com/Alioun/dead-awake/issues/1). Checked on 2026-12-05 on macOS 27.2.1, Apple silicon.

## Question

How can a Mac app tell, without root, that a coding agent or long job is working, finished, or waiting for input? The tools covered are Claude Code, Codex CLI, T3 Code threads, Cursor and terminal builds.

## Short answer

Two signals carry the answer. Everything else is a fallback.

1. **Sleep assertions held by the tool itself.** T3 Code holds one by default while any agent run is active. Interactive Claude Code holds one while it is busy. Codex holds one only when the user turns on an experimental feature. Dead Awake's helper already reads these with `IOPMCopyAssertionsByProcess`, so for T3 Code and an interactive Claude Code session it already sees "working" and, when the assertion goes away, "not working anymore". An assertion can't tell "finished" from "waiting for input".
2. **Agent hooks.** Claude Code, Codex and Cursor each run a user-configured command at the start of a turn, at its end, and (Claude Code and Codex) when the agent asks for approval. That is the only way to tell "finished" from "waiting for input" exactly. It needs one-time setup in each tool and does not fire when the agent process crashes or is killed, so it needs a process-exit check as a backstop.

Processor time of a watched app's child processes, the current Watched apps signal, separates a working agent from an idle one only by a small margin. It works well for builds and renders. Every signal in this note keeps working with the lid closed and the screen locked, because the helper and the agents keep running as the user under `SleepDisabled`.

## What Dead Awake reads today

`Sources/LidAwakeHelperKit/BusySignals.swift` and `IdleWatcher.swift` take one reading per sample and decide once a minute:

- **Sleep requests.** `IOPMCopyAssertionsByProcess` lists every assertion by owning PID (`BusySignals.swift:176`). Only `PreventUserIdleSystemSleep`, `PreventSystemSleep` and `NoIdleSleepAssertion` count (`BusySignals.swift:53`). Requests from `/System/`, `/usr/libexec/`, `/usr/sbin/` and `/sbin/` are left out, except Safari downloads (`BusySignals.swift:62`). `/usr/bin/caffeinate` is not in those directories, so a `caffeinate` assertion counts. A request seen at any sample in a minute counts for the whole minute (`IdleWatcher.swift:52`).
- **Processor load.** `host_statistics(HOST_CPU_LOAD_INFO)` gives busy core-seconds. A minute above 1.5 cores counts as work, and three such minutes in a row reset the idle count (`IdleWatcher.swift:26`, `IdleWatcher.swift:183`).
- **Watched apps.** `proc_listallpids` and `proc_pid_rusage` read every process of the user. A group is a process whose parent runs from inside the watched `.app` while its own executable lies outside it, plus all its descendants. A group that spends more than 0.5 processor seconds in a minute makes the app busy (`Sources/LidAwakeShared/WatchedApps.swift:41`).
- **Input.** `HIDIdleTime` from the `IOHIDSystem` registry entry (`BusySignals.swift:154`). Input in the last 60 seconds counts as work.

Two details matter for agents:

- `proc_name` returns the executable's file name. Claude Code installs as `~/.local/share/claude/versions/<version>` behind a `~/.local/bin/claude` symlink, so the helper names it `2.1.337`, not `claude`, in the busiest-process field and in holder names.
- A `caffeinate` assertion is shown as held by `caffeinate`. The assertion dictionary also carries `AssertionOnBehalfOfPID` when `caffeinate` was started with `-w` or a command (seen in a live dump, see below). That key is not in the public header, so the parent PID from `proc_pidinfo` is the documented way to name the real owner.

## Findings per tool

### T3 Code

T3 Code's server holds a sleep inhibitor while any run is active. The bundled server source (`src/background/KeepAwake.ts` inside `app.asar` of the T3 Code Nightly build installed on 2026-12-04) does this:

- On macOS it runs `sh -c 'echo && exec caffeinate -i -w "$0"' <serverPid>`. `-i` creates a `PreventUserIdleSystemSleep` assertion, and `-w` ends it when the server process exits.
- It holds while `SELECT EXISTS (... FROM orchestration_v2_projection_runs WHERE status IN ('preparing', 'starting', 'running'))` is true, re-checked on every `run.created` and `run.updated` event.
- It releases 60 seconds after that turns false (`RELEASE_GRACE = seconds(60)`).
- The setting `keepAwakeWhileAgentsWork` defaults to `true`. Its schema comment says: "Holds an OS sleep inhibitor while any run is active; closing a laptop lid still sleeps it."

The run statuses are `preparing`, `queued`, `starting`, `running`, `waiting`, `completed`, `interrupted`, `failed`, `cancelled` and `rolled_back`. `waiting` is not in the held set. In the same bundle, approval requests and user-input requests create nodes with `status: "waiting"`. So the assertion most likely drops 60 seconds after a thread stops to ask the user something. That link between node and run status is an inference from the code, not a documented behavior.

Observed live: `pmset -g assertions` showed `pid 44178(caffeinate) ... PreventUserIdleSystemSleep named: "caffeinate command-line tool"`, "caffeinate asserting on behalf of Process ID 9095", and PID 9095 was T3 Code's server, started with `caffeinate -i -w 9095`. A direct `IOPMCopyAssertionsByProcess` dump gave `AssertType = PreventUserIdleSystemSleep`, `AssertPID = 44178` and `AssertionOnBehalfOfPID = 9095`.

The Claude Code and Codex processes that T3 Code starts are children of the server, which runs from inside the T3 Code app bundle. Their executables lie outside it, so with T3 Code on the Watched apps list each agent process is its own group.

T3 Code also has a local server with a WebSocket API at `/ws`. It needs T3 Code's own authentication and its protocol is internal, so this note does not treat it as a signal for a third-party app.

### Claude Code

**Hooks.** The [hooks reference](https://code.claude.com/docs/en/hooks) lists these events that matter here:

- `UserPromptSubmit`: "When a prompt is submitted, before Claude processes it. Also fires on turns Claude Code starts on its own."
- `Stop`: "Runs when the main Claude Code agent has finished responding. Does not run if the stoppage occurred due to a user interrupt. API errors fire StopFailure instead." Its input carries `background_tasks` and `session_crons`, which "let hooks distinguish 'session is done' from 'session is paused waiting for background work to wake it back up'."
- `StopFailure`: "When the turn ends due to an API error", with `error` such as `rate_limit`, `authentication_failed`, `billing_error` or `server_error`.
- `PermissionRequest`: "When a tool call needs a permission decision." This is the immediate signal for "waiting for approval".
- `Notification` with matcher `permission_prompt`: "Claude needs you to approve a tool use ... and the prompt has waited about six seconds." With `idle_prompt`: "Claude finished responding about 60 seconds ago and you haven't typed since." `elicitation_dialog` covers an MCP server asking for input. Hooks receive these "even with desktop notifications turned off".
- `SessionStart` and `SessionEnd` (with `reason`). `SessionEnd` hooks share a 1.5-second budget.

Every hook gets `session_id`, `transcript_path`, `cwd` and `hook_event_name` on stdin. Hooks live in `~/.claude/settings.json`, a project's `.claude/settings.json`, a plugin's `hooks/hooks.json` and other places. A command hook can set `"async": true` so it doesn't delay the agent. Hooks can be HTTP hooks too, which POST the same JSON to a URL.

**Built-in sleep inhibitor.** Claude Code 2.1.337 has a reference-counted inhibitor class. On macOS it spawns `caffeinate -i -t 300`, restarts it every 240 seconds while held, and kills it 30 seconds after the last release. The interactive session acquires it while its state is `busy`, unless a plugin module named `cc-plugin-keep-awake` is active. This comes from the compiled binary's strings, not from documentation, so any release may change it. [anthropics/claude-code#21432](https://github.com/anthropics/claude-code/issues/21432) reports the same `caffeinate -i -t 300` behavior and asks for an opt-out. A Claude Code process that T3 Code drives held no assertion of its own during this check, so the inhibitor seems limited to the interactive terminal session.

**Transcripts.** Each session appends to a JSONL file under the config directory's `projects/<encoded cwd>/<session id>.jsonl`, normally `~/.claude/projects/`. `CLAUDE_CONFIG_DIR` moves it. The hooks reference says the transcript "is written asynchronously and may lag".

### Codex CLI

**Hooks.** The [hooks page](https://learn.chatgpt.com/docs/hooks.md) lists `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `Stop`, `SubagentStop`, `PreModelRequest`, `PostModelRequest`, `Interrupt`, `SessionStart`, `SubagentStart` and `SessionEnd`.

- `Stop` runs at the end of a turn and receives `stop_hook_active` and `last_assistant_message`.
- `PermissionRequest` "runs when Codex is about to ask for approval, such as a shell escalation or managed-network approval."
- `Interrupt` "runs when you interrupt an active turn on the main thread."
- `SessionEnd` runs when a conversation closes, and also "after 30 minutes idle with no connected client".

"Hooks are enabled by default", configured in `~/.codex/hooks.json` or `[hooks]` in `~/.codex/config.toml`. "Non-managed hooks must be reviewed and trusted before they run", by hash, so the user confirms a new or changed hook once in `/hooks` or in the desktop app.

**`notify`.** The [config reference](https://learn.chatgpt.com/docs/config-file/config-reference) describes `notify` as a "Command invoked for notifications; receives a JSON payload from Codex." The source (`codex-rs/hooks/src/legacy_notify.rs` at openai/codex `3ce8141`) shows the payload type `agent-turn-complete` with `thread-id`, `turn-id`, `input-messages` and `last-assistant-message`. It reports a finished turn only.

**Sleep inhibitor.** `features.prevent_idle_sleep` will "Prevent the machine from sleeping while a turn is actively running (experimental; off by default)". The source (`codex-rs/utils/sleep-inhibitor/src/macos.rs`) calls `IOPMAssertionCreateWithName` with `PreventUserIdleSystemSleep` and the name "Codex is running an active turn". Only the terminal interface uses it (`codex-rs/tui/src/chatwidget/turn_lifecycle.rs`), acquiring at turn start and releasing at turn finish. Codex started as an app server, which is how T3 Code runs it, holds no assertion.

**Logs.** Codex writes session rollouts under `~/.codex/sessions/YYYY/MM/DD/` (seen on disk) and logs under `$CODEX_HOME/log`. The hooks page says the transcript format "isn't a stable interface for hooks."

### Cursor

On 2026-12-05 `https://cursor.com/docs/hooks.md` redirected to `https://docs.grok.com/build/agents-window/hooks.md`, a page that documents `.cursor/hooks.json` and `cursor_version` fields. Per that page:

- Hooks live in `~/.cursor/hooks.json`, `<project>/.cursor/hooks.json` and an enterprise path. Cursor also "supports loading hooks from third-party tools like Claude Code."
- `beforeSubmitPrompt` fires before a prompt is sent. `stop` is "Called when the agent loop ends" with `status` of `completed`, `aborted` or `error`. `sessionEnd` gives `reason`, `duration_ms` and `final_status`.
- No hook fires when the agent waits for the user. `beforeShellExecution` can answer `ask`, which is the hook asking for approval, not a report that the agent is waiting.
- User-level hooks don't run in cloud agents, and the terminal interface reads hooks from a different place with different event names.

Cursor's agent loop runs in its extension host, an executable inside `Cursor.app`. Watched apps counts only processes whose executable lies outside the app folder, so it sees the commands Cursor's agent runs in a terminal but not the agent's own work. Cursor was not installed on the test Mac, so whether it holds a sleep assertion is unverified.

### Terminal builds and other long jobs

- A build, test run or render keeps several cores busy, so the load signal and Watched apps both see it reliably.
- `caffeinate -i <command>` holds an assertion for exactly the command's lifetime. The README already recommends it.
- `kqueue` with `EVFILT_PROC` and `NOTE_EXIT` reports when any PID the user can see exits. `NOTE_EXITSTATUS` gives the exit status but is "Valid only on child processes" (kqueue(2)), so Dead Awake can learn that a job ended but not whether it succeeded.
- `proc_pid_rusage` with `RUSAGE_INFO_V2`, which the helper already calls, also returns `ri_diskio_bytesread` and `ri_diskio_byteswritten` per process. Disk-heavy jobs such as video exports could count through them.

## Measurements

**Processor time of Claude Code processes.** Six Claude Code processes run by T3 Code were sampled with `ps` 120 seconds apart. The one known to be mid-turn (this research agent, streaming and running tools) used 3.2 seconds, 1.6 seconds per minute. The others used between 0.3 and 0.9 seconds per minute, and their state was not recorded. Watched apps' threshold is 0.5 seconds per minute, so an idle Claude Code process sits just below it and a working one only a few times above. The load signal of 1.5 cores never sees an agent that is waiting on its model.

**Per-process network bytes.** `nettop -P -L 1` ran without root and listed cumulative bytes in and out per process, including every Claude Code process. A turn streams tokens, so a rising byte count would track "talking to the model". `nettop` is built on the private NetworkStatistics framework and means starting a program, which the helper avoids today.

## Signals

"Lid closed and locked" means the Mac runs with the lid closed under `SleepDisabled` and the screen locked, which is the state Run with Lid Closed creates. Screen lock does not stop the user's processes, and the helper is a launch agent in the user's session.

| Signal | Tells | Reliability | Needs the tool's cooperation | Lid closed and locked |
| :- | :- | :- | :- | :- |
| Sleep assertion of T3 Code (`caffeinate -i -w`) | A run is active, drops 60 s after the last run ends or, most likely, starts waiting | High, on by default, not documented | No, built in | Yes |
| Sleep assertion of interactive Claude Code (`caffeinate -i -t 300`) | The session is busy, drops 30 s after it goes idle | Medium, undocumented and absent when another program drives Claude Code | No, built in | Yes |
| Sleep assertion of Codex (`prevent_idle_sleep`) | A turn is running in the terminal interface | High when on, off by default and absent in app-server mode | Yes, the user turns on an experimental feature | Yes |
| `caffeinate` wrapped around a command | The command is running | High | Yes, the user starts the command that way | Yes |
| Claude Code hooks (`UserPromptSubmit`, `Stop`, `StopFailure`, `PermissionRequest`, `Notification`, `SessionEnd`) | Turn started, finished, failed, waiting for approval or input, session ended | High, documented, silent on crash or kill | Yes, hook setup in settings | Yes |
| Codex hooks (`UserPromptSubmit`, `Stop`, `PermissionRequest`, `Interrupt`, `SessionEnd`) | Turn started, finished, waiting for approval, interrupted, session ended | High, documented, silent on crash, each hook needs one trust confirmation | Yes, hook setup and trust | Yes |
| Codex `notify` (`agent-turn-complete`) | Turn finished | High for that one event | Yes, `notify` in config | Yes |
| Cursor hooks (`beforeSubmitPrompt`, `stop`, `sessionEnd`) | Turn started, finished with status, session ended, no waiting event | High in the editor, differs in the terminal interface and cloud agents | Yes, hook setup | Yes |
| Processor time of a watched app's child processes | Something the app started did work | High for builds, low for agents (idle 0.3 to 0.9 s per minute against a 0.5 s threshold), misses Cursor's own agent | No | Yes |
| System load above 1.5 cores | Heavy local work | High for builds and renders, never sees an agent waiting on its model | No | Yes |
| Process exists, exits (`proc_listallpids`, `kqueue NOTE_EXIT`) | The agent or job is alive or gone, no exit status for non-children | High for "gone", says nothing about busy or idle | No | Yes |
| Transcript or rollout file writes (`~/.claude/projects`, `~/.codex/sessions`) | The session wrote something recently | Medium, formats are not stable interfaces and writes lag | No | Yes |
| Per-process network bytes (`nettop`) | The process is talking to a server | Medium, private framework, starts a program | No | Yes |
| Input idle time (`HIDIdleTime`) | A person is at the Mac | High, but about the person, not the agent | No | Yes, no input arrives with the lid closed |

## What this means for the spec

- **Name the owner of an assertion.** Show "T3 Code" or "Claude Code" instead of `caffeinate`, by following the `caffeinate` process's parent PID, and name Claude Code by its path instead of `proc_name`, which returns the version number.
- **Hooks are the only way to "finished" and "waiting".** A small `dead-awake` command that a hook calls, keyed by `session_id` with the agent's PID, would let the helper track each session as working, waiting for the user, finished or failed. A one-click installer could add the hooks for Claude Code (`~/.claude/settings.json`), Codex (`~/.codex/hooks.json`, then one trust confirmation) and Cursor (`~/.cursor/hooks.json`). The helper watches the PID with `kqueue NOTE_EXIT`, so a crashed agent can't hold the Mac awake.
- **"Waiting for input" needs a decision.** A thread that waits for the user does no work. With the lid closed, nobody answers it, so sleeping saves power but stops the work. The spec must say whether Dead Awake sleeps, keeps waiting for a while or alerts the user, which ties into the remote status item on the map.
- **Keep CPU signals for builds.** Watched apps stays useful for terminals and builds. Its threshold is too close to an idle agent's background work to be the main agent signal.

## Open points

- Whether T3 Code's run status turns to `waiting` for every approval and question, as the node code suggests. A short test with a thread that asks for approval would confirm it.
- Whether App Nap or the screen lock throttles a GUI app that hosts an agent (T3 Code, Cursor) on a closed Mac. Nothing in this check showed it, but it was not tested.
- Whether Cursor holds a sleep assertion of its own.

## Sources

- Claude Code hooks reference: <https://code.claude.com/docs/en/hooks>
- Claude Code 2.1.337 binary, strings of the sleep inhibitor class (local inspection)
- anthropics/claude-code issue 21432: <https://github.com/anthropics/claude-code/issues/21432>
- Codex hooks: <https://learn.chatgpt.com/docs/hooks.md>
- Codex config reference: <https://learn.chatgpt.com/docs/config-file/config-reference>
- openai/codex at `3ce8141`: `codex-rs/utils/sleep-inhibitor/src/macos.rs`, `codex-rs/tui/src/chatwidget/turn_lifecycle.rs`, `codex-rs/features/src/lib.rs`, `codex-rs/hooks/src/legacy_notify.rs`
- T3 Code Nightly, server bundle in `app.asar` (`src/background/KeepAwake.ts`, server settings schema, orchestration run statuses), local inspection
- Cursor hooks, served at <https://docs.grok.com/build/agents-window/hooks.md> after a redirect from <https://cursor.com/docs/hooks.md>
- Apple, `IOKit.framework/Headers/pwr_mgt/IOPMLib.h` in the macOS SDK: `IOPMCopyAssertionsByProcess`, `kIOPMAssertPreventUserIdleSystemSleep` ("The system may still sleep for lid close, Apple menu, low battery, or other sleep reasons")
- Apple man pages: caffeinate(8), kqueue(2)
- Local checks: `pmset -g assertions`, an `IOPMCopyAssertionsByProcess` dump, `ps` CPU samples, `nettop -P -L 1`
- This repository: `Sources/LidAwakeHelperKit/BusySignals.swift`, `Sources/LidAwakeHelperKit/IdleWatcher.swift`, `Sources/LidAwakeShared/WatchedApps.swift`, `README.md`
