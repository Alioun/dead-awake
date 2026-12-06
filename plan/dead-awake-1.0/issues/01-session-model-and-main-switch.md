# 01: Replace LidAwake's modes with a session model and an Off, Automatic and On switch

Status: ready-for-agent
Type: AFK task
Blocked by: None (can start immediately)
Sources: [Keep, rework or drop each LidAwake feature](https://github.com/Alioun/dead-awake/issues/5), [Agent awareness: what counts as an agent at work](https://github.com/Alioun/dead-awake/issues/6)

## Question

Build the core that every later ticket uses: a list of running work sessions and a main switch that decides from them whether a closed Mac stays awake.

- **Session.** One unit of work with a kind (agent, build, sleep assertion, named run), a display name, a project folder when known, a state (working, waiting, finished) and a start time. Detection (ticket 02), hooks (04) and the CLI (03) add and update sessions through one API in `LidAwakeCore`.
- **Main switch.** Off is normal sleep. Automatic keeps a closed Mac awake only while a session works. On keeps it awake until the user turns it off or a protection or the timer cap stops it. A fresh install starts in Automatic. The switch replaces LidAwake's Run with Lid Closed toggle and its mode cards in `ModeController`.
- **When work ends.** In Automatic, a closed Mac sleeps 5 minutes after no session is working. A waiting agent counts as idle. The 5 minutes is a stored preference that the Settings window (06) exposes.
- **Protections.** Keep the thermal-state check and add a battery temperature limit, 45 °C by default. Keep the battery limit, "Only while charging" (on by default), lock on lid close and the timer cap, which now caps both Automatic and On.
- Every stop records why it happened, so alerts (07) and the run report (09) can say it.

Cover the session rules and the 5-minute ending with unit tests in `Tests/LidAwakeCoreTests`. The existing popover may show the new state in a plain way until ticket 05 redraws it.

## Comments
