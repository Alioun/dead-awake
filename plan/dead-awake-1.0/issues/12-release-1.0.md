# 12: Test with the lid closed, set version 1.0 and replace the inherited releases

Status: ready-for-human
Type: HITL task
Blocked by: 01, 02, 03, 04, 05, 06, 07, 08, 09, 10, 11
Sources: [Spec order and release slicing](https://github.com/Alioun/dead-awake/issues/10)

## Question

Release Dead Awake 1.0 once everything above has landed.

1. **Lid test.** The user installs the build from `main` on their own MacBook, starts a Claude Code session and a build, closes the lid and checks: the Mac stays awake while work runs, the phone gets the waiting push, "Keep awake 30 min", "Sleep now" and the status request work, and the Mac sleeps 5 minutes after the work ends. The run report shows the run.
2. **Hold `main`.** Land nothing else on `main` until step 4 is done. Tickets 01 to 11 are resolved by now, so the feeder has nothing to land here. Wait until every Build workflow run on `main` has finished (`gh run list -R Alioun/dead-awake -b main -w Build` shows none queued or in progress), because a running 2.0 build would publish v2.0 again after the deletion.
3. **Delete the inherited releases.** Delete the GitHub releases and tags v1.0, v1.1, v1.2 and v2.0.
4. **Set the version.** Set `CFBundleShortVersionString` in `Resources/Info.plist` to 1.0 and push. CI publishes "Dead Awake 1.0" with its DMG. Landings on `main` resume only after that run succeeds.
5. Check that the release page shows the DMG and that the in-app update check finds no newer version.

## Comments
