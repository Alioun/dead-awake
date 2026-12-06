# 03: Ship a dead-awake command line tool for scripts and hooks

Status: resolved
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

### Answer

The tool is the `LidAwakeCLI` product, built into the bundle as `Contents/MacOS/dead-awake`. Its logic lives in `Sources/LidAwakeCLIKit`. It talks to the app over a Unix socket at `~/Library/Application Support/io.github.alioun.dead-awake/cli.sock`, which only the same user may open, with one JSON request and reply per line. The protocol is in `Sources/LidAwakeShared/CommandLineProtocol.swift`, and the app side is `CommandLineServer` and `CommandLineService` in `Sources/LidAwakeCore`. No network port opens.

- **run.** `run [--notify] [--name N] -- <cmd>` opens a named run session for as long as the command runs and exits with its code. A command killed by a signal kills the tool with the same signal. The session is named after the program's file name only, because an agent's arguments can hold its prompt. The session ends when the tool's connection closes, so a killed tool leaves nothing behind. When the app cannot be reached, the command still runs, with a warning. `--notify` travels to the app as `FinishedRun.notify`, and `CommandLineService.runFinished` hands it on. Ticket 07 connects that to the alert routing.
- **status.** `status` prints the mode, the sleep time and the running sessions. `status --json` prints the shape the README documents, with `schema: 1`, every field present and nulls for missing values. `CommandLineProtocolTests` pins the exact text.
- **mode and report.** `mode off|auto|on` moves the main switch and reports why when it could not move, such as a pending admin prompt. Requests wait until launch has restored the saved switch. `report <name> working|waiting|done` keeps one session per name. Shown names are cut at 120 characters.
- **Starting the app.** When nothing answers, the tool runs `open -g` on the app that holds it, with a minimal environment, and waits up to 10 seconds.
- **Install.** The General settings row "Install command line tool" links `/usr/local/bin/dead-awake` behind the admin prompt, through `CommandLineToolInstaller`. It refuses to replace a file that is not a link. The README lists the uninstall step.
- **Languages.** All messages, the tool's included, are in the 10 string tables. The tool picks the user's language from the app bundle, also through the link.
- **Tests.** `ToolCommandTests` covers argument parsing, run names, plain status and child processes. `CommandLineServiceTests` covers the service, a real socket and the installer.
