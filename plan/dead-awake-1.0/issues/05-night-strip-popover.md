# 05: Rebuild the popover as the Night strip and draw the closed-laptop menu bar icon

Status: ready-for-agent
Type: AFK task
Blocked by: 01, 06, 09
Sources: [Visual design built around running work](https://github.com/Alioun/dead-awake/issues/9), `.impeccable/surfaces/sources-lidawake-contentview-swift.md`, `docs/design/`

## Question

Replace LidAwake's mode cards in `ContentView.swift` with the chosen Night strip design. The Settings window (06) and the run report (09) exist by now, so the popover keeps no settings of its own and its rows open those windows. Load the `impeccable` skill and follow the surface brief's direction contract. Build from the `.tsx` code exports in `docs/design/`, with the PNGs as the visual reference.

- Status line 1 names the work ("Waiting for you", "2 agents working", "Nothing running"). Line 2 gives the power state.
- The "Tonight" strip shows up to 4 lanes, waiting sessions first, then by start time, then "+N more", which opens the run report. Working lanes are accent bars, a waiting session ends in an accent ring at "now", builds are grey. The This Mac lane runs dashed past "now" to a crescent, with "Sleeps 5 min after the last session ends." below.
- The Off, Automatic and On segmented control with one line explaining the selected position. Menu rows: Run report…, Settings…, Quit Dead Awake.
- Empty state: "Nothing running", the last finished run dimmed, and "Closing the lid now puts the Mac to sleep."
- Menu bar icon: a template glyph of a closed laptop seen side-on. Off is dimmed, Automatic idle is an outline, running work fills it with a short dash above, a waiting agent adds an amethyst dot, On is filled with no mark.
- One fixed accent, amethyst: `#8E7CF7` in dark appearance, near `#6A55E0` in light. Remove the accent picker and `Accent.swift`'s choices. Derive light values from the dark mocks.

This ticket ends with impeccable's finish review and `DESIGN.md` written by its document step.

## Comments

### From 06

Ticket 06 already removed the accent picker and `Accent.swift`'s choices. `Accent.color` is the amethyst, `#6A55E0` light and `#8E7CF7` dark, and the bundle names it as its `AccentColor` (`Resources/Accent.xcassets`, `NSAccentColorName` in `Resources/Info.plist`). Change both together if the light value moves; `AccentTests.testAccentColorAssetMatches` checks that they agree.
