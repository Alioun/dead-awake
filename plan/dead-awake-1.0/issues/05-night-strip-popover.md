# 05: Rebuild the popover as the Night strip and draw the closed-laptop menu bar icon

Status: resolved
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

### Answer

`ContentView.swift` draws the Night strip from `docs/design/popover-dark.tsx` and `popover-empty-dark.tsx`. `NightStrip` in `Sources/LidAwakeCore` computes the lanes, the axis and the sentences and is unit tested.

- **Status.** Line 1 is "Waiting for you", "N agents working", "N jobs running" or "Nothing running", from the plural tables. Line 2 gives the lid, the power source, the battery percent and the temperature, and says when the mode is paused.
- **Strip.** Up to 4 lanes, waiting first, then by start time. "+N more" opens the run report. A build with a busy process is named "Build". This Mac runs as a rule to now, then dashed to a crescent while the Mac will sleep at a known point, and to the edge in On without a timer. It stops at now in Off, while a protection pauses the hold, after a hold was stopped or refused while work runs, and when only waiting agents remain after the grace period. The sentence below says when the Mac sleeps. With nothing running, the strip shows the last finished lane of the last run, dimmed, or only the sentence when nothing ran.
- **Control and rows.** Off, Automatic and On are one segmented control with an amethyst pill and one explanation line. VoiceOver reads it as a picker named "Mode". The rows are Run report…, Settings… and Quit Dead Awake with ⌘R, ⌘, and ⌘Q. "What's new" and "How to use Dead Awake" moved to a row of buttons in Settings, General.
- **Menu bar icon.** `MenuBarIcon.swift` draws the closed laptop on an 18 by 12 grid. Every state is a template image except waiting, which draws the filled lid in the menu bar's label color plus the amethyst dot. `MenuBarGlyph` picks the state and its VoiceOver label. The mode cards, `ModeIcon.swift`, `ModeCardMotion.swift` and `ModeSwitchMeasure.swift` are gone.
- **Languages.** Every new string is in the 10 tables. The counts are plurals in `Localizable.stringsdict`. `LocalizationTests.testMenuBarWindowCounts` checks them.
- **Finish.** `--render-window` draws the window with the mock's sessions, many sessions, the empty strip, On and Off, in light and dark. The renders match the PNGs in `docs/design/`. The impeccable pipeline's browser checks don't apply to a SwiftUI app, so the renders stood in for them. `DESIGN.md` and `.impeccable/design.json` record the system. The README's window screenshots still show the mode cards. Ticket 11 replaces them with the README.
