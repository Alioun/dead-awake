# 08: Answer a status request over ntfy and accept mode changes from the phone

Status: ready-for-agent
Type: AFK task
Blocked by: 02, 03, 07
Sources: [Spec order and release slicing](https://github.com/Alioun/dead-awake/issues/10)

## Question

Let the user see what runs and change the mode from the phone, through the ntfy topics that ticket 07 set up.

- **Request.** Sending "status" to the command topic, or tapping a Status button, asks for the state. ntfy allows at most three buttons per push, so the waiting and all-done pushes carry Status as their third button beside "Keep awake 30 min" and "Sleep now", and the protection-stop push carries Status alone.
- **Answer.** One push that lists each session (agent, folder, state, elapsed time) and the power line ("Lid closed, on battery · 64 % · 36 °C"). It carries no prompt, question or output. Folder names pass through the ntfy server, which the Alerts section of Settings says in one line.
- **Controls.** The status push carries three buttons: Off, Automatic and On. Each sets the main switch as `dead-awake mode` does. "Keep awake 30 min" and "Sleep now" stay on the alert pushes and also work as typed commands.
- The command topic accepts exactly these commands: status, the three modes, keep awake and sleep now. Anything else is ignored. "On" from the phone still stops at the timer cap and the protections.

Reuse the session and power data behind `dead-awake status --json`. Test the command parser and the status text in unit tests.

## Comments
