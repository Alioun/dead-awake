# What agent-focused keep-awake tools already do

Research for [issue #3](https://github.com/Alioun/dead-awake/issues/3), on the map in [issue #1](https://github.com/Alioun/dead-awake/issues/1). Surveyed on 2026-12-05 from shallow clones of each project's default branch. Source paths are relative to each repository, at the commit in the table. Nothing was installed or launched.

## Answer

About 25 open-source tools now keep a Mac awake for AI agents. They fall into three groups:

- **Closed-lid apps** set `pmset -a disablesleep 1` through a sudoers rule or a root helper. Insomnia, Double Shot, lidsomnia, lid-awake, pilot-light, Sleepless and Mac mini Mode all work this way, the same as Dead Awake.
- **Agent hooks and wrappers** hold a `caffeinate` assertion from prompt to Stop. These hold off idle sleep only. They don't survive a closed lid on battery.
- **Agents' own sleep inhibitors.** Claude Code, Codex and T3 Code each hold an idle-sleep assertion while a turn runs, and none of them holds a closed lid.

Three tools come closest to the Dead Awake goal:

- **lidsomnia** is a CLI. It reads Claude Code and Codex turn state through hooks and transcript writes, pushes phone alerts through ntfy with **Keep awake 1h** and **Sleep now** buttons, turns on Low Power Mode while the lid is closed, and stops at a battery temperature of 45 °C.
- **Double Shot** is a menu bar app. It finds six agent CLIs by process and decides whether they are working from CPU use and FSEvents on their session logs. It sends no alerts.
- **LidGuard** is a .NET CLI that is tested only on Windows. It sends Web Push, can ask on the phone before the machine sleeps, and has a policy for permission prompts while the lid is closed.

No tool combines a menu bar app, closed-lid running on battery, per-agent turn state and phone alerts with remote actions. No tool reliably tells "the agent finished" apart from "the agent is waiting for you".

Dead Awake already counts sleep requests as work. Claude Code's `caffeinate -i`, T3's `caffeinate -i -w` and Codex's `PreventUserIdleSystemSleep` assertion therefore already count for Sleep when idle, with no hooks. Dead Awake lacks these: per-agent awareness, any alert that leaves the Mac, remote control, a CLI or URL scheme, Low Power Mode on close, a battery temperature limit, and a run report.

## Tools at a glance

| Tool | Kind | Closed lid on battery | How it detects work | How it alerts | Notable |
|---|---|---|---|---|---|
| [vitkon/lidsomnia](https://github.com/vitkon/lidsomnia) `5f5022e` | Swift CLI, Homebrew | yes, sudoers `pmset` | wrapper holds while the command runs; injects Claude hooks (busy on `UserPromptSubmit`/`PreToolUse`/`PostToolUse`, idle on `Stop`/`Notification`); optional Codex hooks; auto-detect adopts unwrapped `claude`/`codex` processes and judges idle from transcript writes; 30 min idle timeout | ntfy push or webhook: low battery, heat, idle, job of 5+ min finished; buttons Keep awake 1h and Sleep now; warnings 5 min before idle release and 15 min before the battery floor | Low Power Mode while closed, battery temp 45 °C "bag mode", `doctor`, launchd watchdog resets sleep within 60 s |
| [noahelhadedy/double-shot](https://github.com/noahelhadedy/double-shot) `7525f59` | Swift menu bar, brew cask | yes, sudoers `pmset` | polls every 10 s for Claude Code, Codex, Gemini CLI, Cursor Agent, Copilot CLI, OpenCode and custom names; working means CPU share, a running tool call or session-log writes seen through FSEvents; stale after 20 min, 3 min grace | none, menu bar icon only | `doubleshot://` URL scheme, battery guard 20 %, heat stop, watchdog restores sleep if the app dies |
| [airtaxi/LidGuard](https://github.com/airtaxi/LidGuard) `3ff7893` | .NET CLI, NuGet; Windows first | yes, sudoers `pmset` on macOS | hooks for Claude Code, Codex, Copilot CLI, OpenCode; watches the hook's parent process; 12 min session timeout; "SoftLock" releases while the agent waits for input | webhooks before suspend and after session end; companion server sends Web Push; ask before sleep: a reply from the phone goes back to the agent | closed-lid permission policy deny/allow/ask (deny by default), emergency hibernate at a temperature, MCP server; tested only with Codex on Windows |
| [krishhgg/Insomnia](https://github.com/krishhgg/Insomnia) `3f474ff` | Swift menu bar, macOS 26+, ~2.2k stars | yes, sudoers `pmset` | none: timed sessions | local notifications on Low Power Mode changes and failures | days/hours/minutes timer, CLI `--session start\|extend\|end\|status`, freezes Slack/WhatsApp/Discord on close, iPhone hotspot failover, types `continue` into marked tmux panes after an outage, disables App Nap for agent apps, launchd backstop every 60 s |
| [accountsFON/lid-awake](https://github.com/accountsFON/lid-awake) `58aa541` | Swift menu bar | yes, `pmset` with a password or optional sudoers | none: on, or a 1/2/4/8 h timer | none | locks and mutes on close, backlight off; Master Power Mode adds a 1920×1080 virtual display so computer-use agents keep a screen; root shell watchdog stops at 15 % battery, timer end or app exit |
| [CyrisXD/pilot-light](https://github.com/CyrisXD/pilot-light) `53882a1` | Swift menu bar | yes, sudoers `pmset` | none | none, menu glyph | Low Power Mode while closed, display off, power metering, thermal stop at serious, then `pmset sleepnow` |
| [Aboudjem/Sleepless](https://github.com/Aboudjem/Sleepless) `2a690e5` | AppKit menu bar | yes, sudoers `pmset` | none | `display notification` with sound at timer end and battery floor | battery floor 5 to 50 %, no crash watchdog |
| [Pama-Lee/MacMiniMode](https://github.com/Pama-Lee/MacMiniMode) `f13eb4f` | Swift, root LaunchDaemon | power adapter only; battery floor 10 % in Always On | none | none | CLI `macminimode status\|on\|off\|auto`, health check |
| [fuji-mak/Capsomnia](https://github.com/fuji-mak/Capsomnia) `c5bf8d0` | Swift, notarized pkg | yes, sudoers helper | Caps Lock is the switch | red menu dot on errors | physical switch, timer CLI, lock on open |
| [jswladitya/WakeBee](https://github.com/jswladitya/WakeBee) `1760c0f` | Swift, AGPL, paid licence | yes, SMAppService daemon with a 30 s lease | none; README says it does not monitor agents | none | battery cutoff 20 to 80 %, battery time limit up to 240 min, needs nominal or fair thermal state |
| [ObservedObserver/Macchiato](https://github.com/ObservedObserver/Macchiato) `524fe8c` | Swift, SMAppService daemon | yes | none | none | no watchdog, sleep log tooling |
| [TurboKach/LidAwake](https://github.com/TurboKach/LidAwake) `256aa54` | Swift menu bar | yes, sudoers `pmset` | none | modal alerts only | sleep worker restores sleep when the app's pipe closes |
| Amphetamine 5.3.2 (closed source, Mac App Store) | menu bar app | yes, closed-display mode with Power Protect script on Apple Silicon | Triggers: app running or frontmost, CPU use, idle time, displays, USB/Bluetooth, power and battery, Wi-Fi, VPN, schedule; sessions while an app runs or a file downloads | sounds on session changes, floating alerts | AppleScript, hot keys, auto-end on low battery; Enhancer add-on gives triggers the full process list and a closed-display fail-safe |
| [newmarcel/KeepingYouAwake](https://github.com/newmarcel/KeepingYouAwake) `2be93dd` | menu bar `caffeinate` wrapper | no | timers only | activation notices | `keepingyouawake://activate?seconds=N` URL scheme, battery threshold |
| Claude Code CLI (closed source) | built in | no | holds `caffeinate -i -t 300` during a turn and respawns it | none | issues [#21432](https://github.com/anthropics/claude-code/issues/21432), [#81832](https://github.com/anthropics/claude-code/issues/81832) |
| Claude Desktop | built in | no | "Keep computer awake" setting while the app is open | none | [docs](https://code.claude.com/docs/en/desktop-scheduled-tasks): "Closing the laptop lid still puts it to sleep" |
| [openai/codex](https://github.com/openai/codex) `3ce8141` | built in, experimental, off by default | no | `PreventUserIdleSystemSleep` IOKit assertion while a turn runs | none | `prevent_idle_sleep` in `/experimental` |
| [pingdotgg/t3code](https://github.com/pingdotgg/t3code) `e91e627` | built in, on by default | no | `caffeinate -i -w <server pid>` while any run is preparing, starting or running, 60 s grace | none | setting "Keep awake while agents work" |
| [bfreis/claude-caffeinate](https://github.com/bfreis/claude-caffeinate) `6c47944` | Claude Code mod | yes, with an optional root daemon | turn running, background tasks or scheduled wake-ups pending | status line only | `caffeinate` flags are configurable |
| [emielmadonna/keep-awake-agents](https://github.com/emielmadonna/keep-awake-agents) `dc1d912` | bash LaunchAgent with a SwiftBar menu | yes, sudoers `pmset` in battery lid mode | `pgrep` for `claude`/`codex` every 15 s; CPU-time delta or a hook heartbeat within 180 s | none | battery floor 15 %, 8 h cap |
| [Iskrata/claude-pulse](https://github.com/Iskrata/claude-pulse) `524e360` | Swift menu bar | no | `ps` for `claude` above 3 % CPU every 5 s | "Ping" sound when a session starts waiting for input | waiting state from the `Notification` hook |
| Other hook plugins: [jul-sh](https://github.com/jul-sh/claude-caffeinate), [fgiova](https://github.com/fgiova/claude-caffeinate), [esaborit4code](https://github.com/esaborit4code/claude-code-keep-mac-awake), [qiudeng7/codex-caffeinate](https://github.com/qiudeng7/codex-caffeinate), [maxgfr/claudfeine](https://github.com/maxgfr/claudfeine), [morozander](https://github.com/morozander/keep-mac-awake) (Cursor), [marvelm/herdr-block-sleep](https://github.com/marvelm/herdr-block-sleep) | Claude Code, Codex, Cursor or Herdr hooks, or wrappers | power adapter only (`-s`) or not at all | prompt or tool use starts the hold, Stop or session end releases it | none | orphan handling ranges from `caffeinate -w` to none |

## Detail on each group

### Closed-lid apps with agent awareness

**lidsomnia.** Started 2026-11-08. It is built for Claude Code Remote Control sessions that the user drives from a phone (`README.md`).

- **How it detects work.** `lidsomnia claude` injects hooks through `--settings`, merged with any `--settings` the user passed. `UserPromptSubmit`, `PreToolUse` and `PostToolUse` mark the session busy. `Stop` and `Notification` mark it idle (`Sources/LidsomniaCore/ClaudeInjection.swift:6-7`).
- **When it releases.** The hold drops after `idleTimeoutMinutes` (30) of idle, while the session keeps running (`Sources/LidsomniaCore/Decision.swift:70-75`). A new prompt sends `SIGUSR1`, so the hold comes back at once (`docs/roadmap.md`, v1.1).
- **Unwrapped sessions.** With `autoDetect: true`, it adopts `claude` and `codex` processes it did not start. Their activity is the newest `*.jsonl` write under `~/.claude/projects/<cwd>` or `~/.codex/sessions` (`Sources/LidsomniaCore/AutoDetect.swift:109-121`, `:57-64`).
- **Safety.** Its rules run in order: manual release, battery at or below the floor while on battery, thermal state at `serious` or worse, battery temperature, then idle (`Decision.swift:53-68`). The sudoers rule allows `pmset -a disablesleep 0|1`, `pmset sleepnow` and `pmset -b lowpowermode 0|1` (`Sources/lidsomnia/Commands.swift:213`). A LaunchAgent watchdog runs every 60 s (`Commands.swift:267`).
- **Alerts.** Pushes go through ntfy or a webhook. The idle warning and the battery warning carry buttons that post to a control topic, and the watchdog acts on a tap within a minute (`README.md`, Phone alerts; `Sources/LidsomniaCore/Control.swift:96`).
- **Roadmap.** Next on its list: run reports covering how long the Mac was held, the battery used and why the run ended. Later: a menu bar indicator and allowed hours (`docs/roadmap.md`). Its roadmap rules out a privileged helper daemon and any way to switch the safety limits off.

**Double Shot.** It ships a table of agents with each one's executables, npm package paths, log folders, flags that mark a background run and subcommands that run as services (`Sources/*/Agents/AgentKind.swift:31-60`). It polls every 10 s (`Agents/AgentMonitor.swift:44`). It counts a session as busy when the session's process tree reaches a CPU share or has a tool call running. Session-log writes from FSEvents count as a sign of life (`AgentMonitor.swift:249-293`). It sends no notifications. The mug icon shows the state.

**LidGuard.** Its README lists Windows, systemd/logind Linux and macOS, and says it was tested only with Codex on Windows (`README.md:25`, `:111`). It has three features no other tool has:

- **Ask before sleep.** When a closed-lid session would let the machine sleep, LidGuard waits, and a reply sent from the Web Push dashboard goes back to the agent as its next prompt (`README.md:75-79`).
- **SoftLock.** The hold is released while the agent waits for input, and the session is kept (`README.md:123`).
- **Permission policy.** A permission prompt that comes in while the lid is closed gets deny, allow or ask, with deny as the default (`README.md:123`).

### Closed-lid apps without agent awareness

**Insomnia** has the most stars of any tool here, about 2.2k. It runs timed sessions without detecting work, and adds agent-related extras:

- It sends `SIGSTOP` to Slack, WhatsApp and Discord on lid close (`Sources/Insomnia/Model/Config.swift:176-178`).
- It has an opt-in setting that turns App Nap off for agent apps, listed by bundle ID, Claude and Codex among them (`Config.swift:95-99`, `:183-200`).
- It joins an iPhone hotspot when the Wi-Fi drops (`README.md:251`).
- After a long outage it types `continue` into tmux panes the user marked (`Sources/Insomnia/System/TmuxNudge.swift`).

**lid-awake** (accountsFON, by Five One Nine Marketing) adds **Master Power Mode**. While the lid is closed it adds a `CGVirtualDisplay` of 1920×1080, so an agent that uses the computer still has a screen. It skips the lock while closed and locks on open (`Sources/LidAwake/main.swift:152-164`, `README.md`). It also mutes on close (`main.swift:175-183`). Its root shell watchdog checks every 5 s for a stop flag, the app's exit, the deadline and a 15 % battery floor (`Resources/watchdog.sh`).

**pilot-light** turns on Low Power Mode per power source while the lid is closed and restores it on open (`main.swift:260-264`). It is the only app here besides lidsomnia that does.

**Amphetamine** is closed source. The source here is its [App Store listing](https://apps.apple.com/us/app/amphetamine/id937984704?mt=12) and the [Enhancer README](https://github.com/x74353/Amphetamine-Enhancer).

- **Triggers** can start a session when an app runs or is frontmost, on a CPU-use or idle-time threshold, and on displays, devices, power, network or a schedule.
- **Sessions** last a set time or until a clock time, or run while an app runs or while a file downloads.
- **Closed-display mode** needs a script on Apple Silicon. Power Protect, added in 5.3.1, runs that script without asking for a password.
- **The App Store sandbox** hides other processes from Amphetamine. The unsandboxed Enhancer writes `ps ax -c` into Amphetamine's container so triggers can see every process (`Scripts/amphetamine-enhancer-allProcesses.sh`).

The latest release is 5.3.2, from 2023-11-10. No trigger reads an agent's state.

### Agent hooks and wrappers

These plugins start `caffeinate` on `UserPromptSubmit` or `PreToolUse` and kill it on `Stop` or `SessionEnd`. The `caffeinate` man page says `-i` prevents idle sleep and `-s` "is valid only when system is running on AC power". So none of them keeps a closed MacBook running on battery. The exceptions are bfreis's optional root daemon (`plugins/caffeinate/lid/lidd.sh:37-40`) and keep-awake-agents' battery lid mode. Orphan handling varies:

- jul-sh ties the hold to the Claude process with `-w` and a 30 min `-t` (`scripts/caffeinate-hook.sh:39`).
- esaborit4code runs a launchd reaper that kills holds older than 2 h, including a healthy turn that runs longer (`caffeinate-watchdog.sh`).
- qiudeng7 and morozander leak the hold when Stop never fires.

Only claude-pulse, a sound, and LidGuard, a push, tell the user anything. claude-pulse plays its sound the moment a session starts waiting for input.

### Sleep inhibitors built into the agents

- **Claude Code CLI** spawns `caffeinate -i -t 300` during active sessions and respawns it ([#21432](https://github.com/anthropics/claude-code/issues/21432)). [#81832](https://github.com/anthropics/claude-code/issues/81832), open, reports that it kills the old `caffeinate` before it spawns the next one, which leaves gaps.
- **Claude Desktop** has a "Keep computer awake" setting, and its [docs](https://code.claude.com/docs/en/desktop-scheduled-tasks) say the lid still sleeps the Mac.
- **Codex** holds `PreventUserIdleSystemSleep` through IOKit while a turn runs (`codex-rs/utils/sleep-inhibitor/src/macos.rs:26`). The feature is experimental and off by default (`codex-rs/features/src/lib.rs`, `prevent_idle_sleep`).
- **T3 Code** runs `caffeinate -i -w <server pid>` while any run is `preparing`, `starting` or `running`, plus 60 s of grace (`apps/server/src/background/KeepAwake.ts:21`, `:59-62`, `:157-161`). The setting is on by default (`packages/contracts/src/settings.ts:1465`), and its label says "Closing a laptop lid still puts it to sleep".

Dead Awake's helper counts `PreventUserIdleSystemSleep`, `PreventSystemSleep` and `NoIdleSleepAssertion` from any program outside `/System/`, `/usr/libexec/`, `/usr/sbin/` and `/sbin/` as work (`Sources/LidAwakeHelperKit/BusySignals.swift:50-66`). `/usr/bin/caffeinate` is outside those folders. So a Claude Code turn, a T3 run and a Codex turn with `prevent_idle_sleep` on all reset Sleep when idle's quiet-minute count today. A gap in Claude Code's respawn loop costs at most one quiet minute, so it cannot end a session alone. What Dead Awake cannot see is a turn that has ended while the agent waits for the user, because every one of these agents drops its assertion then.

## What Dead Awake lacks that others have

| Feature | Who has it |
|---|---|
| Per-agent session state: which agent, busy or waiting, how many sessions | lidsomnia, Double Shot, LidGuard, claude-pulse |
| Hooks that tell "waiting for input" apart from "done" | lidsomnia (idle on `Notification`), LidGuard (SoftLock), claude-pulse |
| Alerts that leave the Mac: phone push or webhook | lidsomnia (ntfy, webhook), LidGuard (Web Push, webhooks) |
| Remote actions: extend, sleep now, reply to the agent | lidsomnia (buttons), LidGuard (reply dashboard) |
| "Job finished" alert | lidsomnia (jobs of 5+ min) |
| Wrap a command: hold while it runs, sleep after it | lidsomnia (`--sleep-after`), claudfeine |
| CLI or URL scheme | lidsomnia, Insomnia, Mac mini Mode, Capsomnia (CLI); Double Shot, KeepingYouAwake (URL scheme); Amphetamine (AppleScript) |
| Low Power Mode while closed | lidsomnia, pilot-light, Insomnia (below 40 %) |
| Battery temperature limit for a bag | lidsomnia (45 °C, warns 3 °C before, holds again 5 °C cooler) |
| Time left to the battery floor | lidsomnia |
| Virtual display for computer-use agents | lid-awake |
| Mute on close, freeze chat apps on close | lid-awake, Insomnia |
| Network failover to a phone hotspot | Insomnia |

## Gaps no tool fills

1. **One menu bar app with everything.** No app combines closed-lid running on battery, per-agent turn state for Claude Code, Codex and T3, and alerts with remote actions. lidsomnia has the logic but is a CLI and rules out a menu bar app for now. Double Shot has the menu bar app and the detection but no alerts. LidGuard is Windows first.
2. **A prompt "the agent needs you" push from a closed Mac.** lidsomnia alerts only when the idle timeout is near, 25 min after `Stop` or `Notification`. claude-pulse plays a local sound that nobody hears with the lid closed. LidGuard asks only when the session would end. No tool pushes a permission prompt or question to the phone as it happens.
3. **A run report.** No tool tells the user afterwards what kept the Mac awake, for how long, how much battery it used, how hot it got and why the session ended. lidsomnia lists run reports as next on its roadmap. Dead Awake's activity log holds most of this data but keeps it on the Mac.
4. **Orchestrator awareness.** T3 knows exactly when runs are active, and Claude Desktop knows when scheduled tasks are due. Neither shares that with a lid tool. Each holds only an idle assertion and says in its own UI that the lid still sleeps the Mac. No tool offers T3, Codex or Claude a small API to report "run started, run waiting, run done" with a name.
5. **A heat signal that works on Apple Silicon.** Most apps stop on `ProcessInfo.thermalState`. Dead Awake's README reports that state stayed nominal under full load on an M1 Air. Only lidsomnia reads battery temperature, and only LidGuard reads a CPU temperature, on Windows. No menu bar app uses a sensor that responds inside a bag.
6. **Agents waiting on the network.** A coding agent in an editor spends most of a turn waiting on a model server, with little CPU. Tools that judge work from CPU, like claude-pulse, keep-awake-agents and Dead Awake's processor-load sign, miss it. Tools that judge it from hooks or transcripts catch it only for the agents they know. Dead Awake's watched apps and the agents' own assertions cover part of this. No tool covers an unknown agent in a browser tab or a remote session.

## Sources

- Each repository's README and source at the commit in the table, read from shallow clones.
- `man caffeinate` on macOS 27.2.
- [Amphetamine on the Mac App Store](https://apps.apple.com/us/app/amphetamine/id937984704?mt=12), version 5.3.2.
- [Claude Code Desktop docs on scheduled tasks](https://code.claude.com/docs/en/desktop-scheduled-tasks).
- Claude Code issues [#21432](https://github.com/anthropics/claude-code/issues/21432) and [#81832](https://github.com/anthropics/claude-code/issues/81832).
- Dead Awake `README.md` and `Sources/LidAwakeHelperKit/BusySignals.swift` at `cb231fb`.
