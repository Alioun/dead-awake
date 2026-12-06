# 03: Ship a dead-awake command line tool for scripts and hooks

Status: ready-for-agent
Type: AFK task
Blocked by: 01
Sources: [CLI and automation surface](https://github.com/Alioun/dead-awake/issues/8)

## Question

Add a `dead-awake` command inside the app bundle that talks to the running app and opens no network port.

- `run [--notify] -- <cmd>` holds a session while the command runs and passes its exit code through. `--notify` sends an alert such as "make release finished (exit 0)" through the normal alert routing once ticket 07 exists.
- `status [--json]` prints the sessions and the power state. The JSON shape is documented in the README and stays stable, since Shortcuts (10) and remote status (08) reuse it.
- `mode off|auto|on` sets the main switch.
- `report <name> working|waiting|done` lets any script or agent announce a named run.
- When the app is not running, the command starts it first.
- A menu item, "Install command line tool", links `/usr/local/bin/dead-awake` to the bundle and asks for the admin password.

Test argument parsing and the JSON encoding in unit tests.

## Comments
