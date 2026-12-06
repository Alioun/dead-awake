# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

## Users

People who close their MacBook's lid while coding agents, builds or renders keep running. They start a Claude Code, Codex or T3 Code session or a long build, close the lid, and carry the Mac in a bag or leave it on a desk. They want the work to finish, the Mac to sleep once it is done, and a phone alert when an agent stops to wait for an answer.

## Product Purpose

Dead Awake keeps a Mac awake with the lid closed while coding agents and builds run, and lets it sleep when the work ends. Success is a run that finishes with the lid closed, a Mac that went to sleep a few minutes later, and a user who learned on the phone when an agent needed them.

## Positioning

Pitch: "Keeps your Mac awake with the lid closed while coding agents and builds run."

Dead Awake knows which agent session is running and in which project, and whether it is working, waiting or finished. Other keep-awake apps offer a switch and a timer. Dead Awake's default position, Automatic, keeps a closed Mac awake only while work runs: an agent session, a build or another program that holds a sleep assertion.

Dead Awake is a fork of [LidAwake](https://github.com/Vladimir-Podgornyi/LidAwake) by Vladimir Podgornyi and credits it in the README and the About window.

## Operating Context

- The Mac runs agent CLIs and apps: Claude Code, Codex and T3 Code, plus builds that keep the CPU busy.
- The user glances at the menu bar icon or opens the popover to check what is running before closing the lid.
- While the lid is closed, the user only sees the phone: ntfy pushes with "Keep awake 30 min" and "Sleep now" buttons.
- Scripts and hooks talk to the app through the `dead-awake` CLI, the `deadawake://` URL scheme and Shortcuts actions.

## Capabilities and Constraints

- Main switch with three positions: Off, Automatic and On. A fresh install starts in Automatic.
- Detection through sleep assertions, Claude Code and Codex hooks, and a process scan. Each session shows with its project folder.
- In Automatic, a closed Mac sleeps 5 minutes after no work is left running. An agent that waits for input counts as idle, so a running build or another sleep assertion still keeps the Mac awake. The user can change the 5 minutes. On stays awake until the user turns it off or a protection or the timer cap stops it.
- Protections: heat (thermal state and a 45 °C battery limit), low battery, "Only while charging" (on by default) and a timer cap.
- A run report per session: what kept the Mac awake, for how long, battery used, peak temperature and why it ended.
- Alerts: macOS notifications with the lid open, ntfy pushes with it closed, joined through a QR code.
- Surfaces: a menu bar icon that shows state without text, a short popover for the running work, the switch and the power line, and normal macOS windows for Settings and the run report.
- Free, MIT-licensed, ad hoc signed, not notarized. Root access goes through a sudoers-approved root tool.
- 10 languages: English, German, Spanish, French, Italian, Japanese, Korean, Brazilian Portuguese, Russian and Simplified Chinese.

## Brand Commitments

- The name "Dead Awake" and the app icon carry the joke. Copy says plainly what happens and never plays on "undead".
- The app follows the system appearance with one fixed accent. There is no theme or accent picker.
- Dead Awake looks like a native macOS app: system font, SF Symbols, vibrancy and standard controls. It stands apart from LidAwake through layout, state and its accent, not a custom skin.

## Evidence on Hand

- Screenshots of the inherited LidAwake layout in `docs/images/`.
- No testimonials, user counts or benchmarks exist. Do not invent them.

## Product Principles

- Name the work first. The status line says what runs ("Claude Code · dead-awake: working"), and the power state comes second.
- Automatic is the normal case. The user should rarely need to touch the switch.
- Sleeping is the safe ending. When in doubt, Dead Awake lets the Mac sleep and says why.
- Never leak an agent's prompt, question or output into an alert or a report.
