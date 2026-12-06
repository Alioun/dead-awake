# 07: Alert through macOS notifications and ntfy pushes with two action buttons

Status: resolved
Type: AFK task
Blocked by: 01, 06
Sources: [Alerts when a job finishes or an agent waits](https://github.com/Alioun/dead-awake/issues/7)

## Question

Tell the user when an agent waits, when all work is done and when a protection stopped the session.

- **Routing.** With the lid open, an alert is a macOS notification. With the lid closed, it is an ntfy push.
- **Joining.** Dead Awake generates a long random topic and shows it as a QR code in the Alerts section of Settings. ntfy.sh is the default server. A setting takes a self-hosted server URL and an access token, stored in the Keychain.
- **Events.** On by default: an agent is waiting, all work is done and the Mac sleeps after the grace period, a protection stopped the session. Off by default: each finished agent.
- **Buttons.** The waiting and all-done pushes carry "Keep awake 30 min" and "Sleep now". Dead Awake listens on a second random command topic over an outbound connection and opens no port. "Keep awake" still stops at the timer cap and the protections.
- **Content.** An alert names the agent and the project folder, such as "Claude Code · dead-awake is waiting for you", and never carries the agent's prompt, question or output.

Test routing and message text in unit tests with a fake ntfy client.

## Comments

### Answer

`AlertCenter` in `Sources/LidAwakeCore/Alerts.swift` decides which alerts go out and sends each one. `AlertPreferences` stores the user's choices, and `Ntfy.swift` holds the ntfy client, the command listener and the Keychain token store. The app makes one `AlertCenter` and passes it to the mode controller as its notifier.

- **Routing.** An alert is a macOS notification while the lid is open, and also while it is closed with an external display connected, as in clamshell mode. With the lid closed and pushes on, it is an ntfy push. A push that fails is shown as a notification instead. No alert about the work goes out while the switch is Off.
- **Joining.** Phone pushes are off until the user turns on "Send alerts to my phone" in the new Alerts pane of Settings. That makes two random topics of 32 base32 characters (160 bits): one for alerts and one for commands. The pane shows the alert topic's link as a QR code, with "Copy link" and "New topics…". The server defaults to ntfy.sh and saves once the user is done typing, so no half-typed host gets the token. The access token is a generic password in the login Keychain.
- **Events.** "An agent is waiting for you", "All work is done", "A protection stopped the session" and "Each agent that finishes", the last one off by default. A session that switches between working and waiting is announced once in 5 minutes. "All work is done" fires when the grace period starts after a hold in which work ran. It is announced at most once in 5 minutes, and skipped when a waiting alert went out for the same change. `dead-awake run --notify` always announces its end.
- **Buttons.** The waiting and all-done alerts carry "Keep awake 30 min" and "Sleep now". They are notification actions on the Mac and ntfy `http` actions on the phone. The app listens to the command topic over an outgoing connection, opens no port, accepts only those two words and drops commands older than 2 minutes. Keep awake holds Automatic until the later of 30 minutes from now and the end of the grace period. The timer cap and the protections still end it. It is refused while Off, after a protection stopped the work, or when the hold cannot start. Sleep now ends the hold with the new stop reason `sleepNow`, which keeps Automatic from holding again like a protection, then runs `pmset sleepnow`.
- **Content.** An alert names the agent and the last part of the project folder, such as "Claude Code · dead-awake is waiting for you", and never carries a prompt, question or output.
- **Checks.** `swift test` (658 core and 18 CLI tests) and `scripts/check-localizations.sh` pass, with 28 new strings in all 10 tables. `AlertsTests.swift` covers routing, message text and the ntfy JSON with a fake ntfy client. `--render-window` renders the pane in light and dark, with pushes off and on.
- **Open.** `pmset sleepnow` without root and saving the server on ⌘W were not tried on a real Mac. The translations need a native speaker's read before release.
