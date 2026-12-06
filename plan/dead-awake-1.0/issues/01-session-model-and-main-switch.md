# 01: Replace LidAwake's modes with a session model and an Off, Automatic and On switch

Status: resolved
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

### Answer

The core is built in `Sources/LidAwakeCore` and replaces LidAwake's two modes.

- `WorkSession` and `SessionRegistry` hold the sessions. Tickets 02, 03 and 04 call `begin`, `update` and `finish` on the registry. Only a session in the working state counts as work. The registry keeps the last 50 finished sessions for the run report.
- `MainSwitch` has Off, Automatic and On, and `KeepAwakeDecision` decides from the switch and the sessions whether the Mac is held awake. `ModeController` carries out that decision through the existing root helper. `LidAwakeShared` and the helper are unchanged. The app sends the helper an idle count of 0 and no watched apps, so it decides the end of work itself.
- In Automatic the hold ends `workEndGraceMinutes` after the last working session stops, 5 by default. New work during that time restarts the count.
- The battery temperature limit reads AppleSmartBattery's temperature through IOKit, 45 °C by default. The thermal check, the battery limit, "Only while charging", lock on lid close and the timer cap stay as they were, and the timer caps Automatic and On.
- Every stop is a `RunStop` with a reason. The new reasons are `workDone` and `batteryHot`, and the activity log stores them.

Defaults the agent chose where the ticket left room:

- On is never restored at launch. A stored On starts as Automatic, so a restart never keeps a closed Mac awake without work.
- After a stop for a protection, the timer or an error, Automatic holds again only once no session works, and On falls back to Automatic. A stop never restarts at once for the same work.
- Wake at in Off or in an idle Automatic holds the Mac for the grace period, then the switch goes back to Off.
- Log entries from the old modes read as On, since both kept the Mac awake whatever ran.
- The watched apps list stays stored but no longer reaches the helper. Ticket 02 decides whether it feeds build detection.
- Keep Screen On is now a setting that holds the display awake during any hold, since it is no longer a mode.
