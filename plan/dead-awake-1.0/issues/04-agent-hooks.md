# 04: Connect Claude Code and Codex hooks that report working, waiting and done

Status: resolved
Type: AFK task
Blocked by: 02, 03, 06
Sources: [How coding agents and long jobs show they are working](https://github.com/Alioun/dead-awake/issues/2), [Agent awareness: what counts as an agent at work](https://github.com/Alioun/dead-awake/issues/6)

## Question

Hooks are the only signal that tells a finished agent from one waiting for input. Add a "Connect" button per agent in Settings that writes hooks calling `dead-awake report` into `~/.claude/settings.json` for Claude Code and `~/.codex/config.toml` for Codex.

- Map each agent's hook events to working, waiting and done, keyed by session and project folder, so two sessions in two folders stay apart.
- Connect merges into the existing file and keeps every other setting. A second Connect changes nothing. A "Disconnect" removes only Dead Awake's entries.
- The process-exit check from ticket 02 ends a session whose agent crashed without firing a hook.
- The hook command passes no prompt, question or output to Dead Awake.

Test the merge and removal against sample settings files.

## Comments

### Answer

The hooks call a new verb, `dead-awake hook claude-code|codex`, in place of `dead-awake report`. The hook's JSON arrives on stdin, so the verb reads the event, session id and folder there. It reads nothing else: the event name, session id, `cwd`, tool name and notification type are the only fields it decodes. It never starts the app, waits at most 2 seconds, prints nothing and always exits 0.

- **Events.** `HookEvents` in `Sources/LidAwakeShared/AgentHookEvents.swift` maps them. Claude Code: `UserPromptSubmit`, `PreToolUse` and `PostToolUse` are working, `PreToolUse` of `AskUserQuestion`, `PermissionRequest` and the `permission_prompt` and `elicitation_dialog` notifications are waiting, and `Stop`, `StopFailure`, `SessionEnd` and the `idle_prompt` notification are done. Esc skips `Stop`, so `idle_prompt` ends that turn a minute later. Codex: the same working events, `PermissionRequest` waiting, and `Stop`, `Interrupt` and `SessionEnd` done. Subagent events stay out because they carry the main session's id.
- **Sessions.** Each report becomes the agent session `hook:<agent>:<session id>` with its project folder. The verb walks up from its parent process to the agent's process, by name or, for Claude Code's native install, by its `/claude/versions/` path. The session carries that pid and start time, so ticket 02's exit check ends it after a crash.
- **Detection.** A detected agent with a hook session shows once. After a turn ends, it shows again as working while what it started uses the processor or holds a sleep request. A waiting hook session counts as working while its agent's child processes are busy. A working hook session waits after its agent stayed quiet for 15 minutes, which ends a turn the user interrupted in T3 Code.
- **Files.** `AgentHookInstaller` in `Sources/LidAwakeCore/AgentHooks.swift` writes `settings.json` under `CLAUDE_CONFIG_DIR` or `~/.claude`. For Codex it writes `hooks.json` under `CODEX_HOME` or `~/.codex`, or a marked block in `config.toml` when the user keeps hooks of their own there. Merges keep key order and number text, follow links, keep permissions and skip unchanged files. Disconnect removes only handlers whose command ends in `dead-awake' hook <agent>`, and keeps Codex's `[hooks.state]` approval records.
- **Settings.** Settings > Agents opens with an "Agent hooks" section: one row per agent with its state and Connect or Disconnect, both offered for out-of-date hooks. Codex asks the user to approve new hooks once with `/hooks`, and the row says so.
- **Tests.** `AgentHooksTests` runs merge and removal against sample Claude Code and Codex files and in a temporary home. `HookCommandTests`, `HookEventsTests`, `DetectionTests` and `CommandLineServiceTests` cover the verb, the mapping and the sessions.
- **Left open.** An app opened from Finder misses a `CLAUDE_CONFIG_DIR` or `CODEX_HOME` set only in a shell profile. An npm install of Claude Code runs as `node`, so its sessions have no process to watch. Starting a hold clears finished sessions, so an idle agent can come back as an extra waiting row.
