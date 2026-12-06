# 07: Alert through macOS notifications and ntfy pushes with two action buttons

Status: ready-for-agent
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
