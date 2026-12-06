# 04: Connect Claude Code and Codex hooks that report working, waiting and done

Status: ready-for-agent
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
