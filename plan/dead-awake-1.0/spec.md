# Dead Awake 1.0

Dead Awake 1.0 keeps a Mac awake with the lid closed while coding agents and builds run, and lets it sleep when the work ends. It ships as one release numbered 1.0. Dead Awake has no users yet, so the earlier 1.x and 2.0 releases inherited from the fork are deleted when 1.0 publishes.

The decisions behind this spec live on the GitHub map [Set Dead Awake apart from LidAwake](https://github.com/Alioun/dead-awake/issues/1). Each ticket below names the decision tickets it builds on. [PRODUCT.md](../../PRODUCT.md) holds the product facts, and [docs/design/](../../docs/design/) holds the mocks.

## Rules for every ticket

- Read `PRODUCT.md` first. Its principles decide open details: name the work first, Automatic is the normal case, sleeping is the safe ending, and no alert or report ever carries an agent's prompt, question or output.
- Translate every new or changed string into all 10 languages in `Resources/*.lproj`. `swift test` and `scripts/check-localizations.sh` pass before landing.
- The app is macOS only. A ticket builds and tests on a Mac with Swift. A thread that runs on a machine without macOS gives the ticket back.
- `CFBundleShortVersionString` in `Resources/Info.plist` stays at 2.0 until the release ticket. Every push to `main` runs CI, which publishes a release only for a version that has none, so pushes before the release ticket publish nothing.
- The Swift targets keep their LidAwake names. Renaming modules is no part of 1.0.
- Each ticket lands on `main` after one independent review. UI tickets get a design reviewer.

## Tickets

| # | Ticket | Blocked by |
| --- | --- | --- |
| 01 | [Session model and main switch](issues/01-session-model-and-main-switch.md), resolved | None |
| 02 | [Detect agents, builds and sleep assertions](issues/02-detection.md), resolved | 01 |
| 03 | [The dead-awake command line tool](issues/03-cli.md), resolved | 01 |
| 04 | [Claude Code and Codex hooks](issues/04-agent-hooks.md), resolved | 02, 03, 06 |
| 05 | [Night strip popover and menu bar icon](issues/05-night-strip-popover.md), resolved | 01, 06, 09 |
| 06 | [Settings window](issues/06-settings-window.md), resolved | 01, 02 |
| 07 | [Alerts through notifications and ntfy](issues/07-alerts.md), resolved | 01, 06 |
| 08 | [Remote status and control over ntfy](issues/08-remote-status.md) | 02, 03, 07 |
| 09 | [Run report](issues/09-run-report.md), resolved | 01, 02 |
| 10 | [URL scheme and Shortcuts actions](issues/10-url-scheme-and-shortcuts.md), resolved | 03, 09 |
| 11 | [README, About window and repository page](issues/11-readme-and-about.md) | 03 to 10 |
| 12 | [Release 1.0](issues/12-release-1.0.md) | 01 to 11 |

Tickets 01 to 11 are for an agent. Ticket 12 needs the user's closed-lid test on their own Mac.
