---
version: 1
slug: "sources-lidawake-contentview-swift"
primary_target: "Sources/LidAwake/ContentView.swift"
related_targets: ["Sources/LidAwake/ActivityLogWindow.swift"]
---

# Menu bar popover and run report

Scope: the menu bar icon, the popover it opens and the run report window. Mode: Operate. Settings is a standard macOS Settings window and follows the same tokens.

Audience and job: a developer checks what runs before closing the lid, and later checks how the night went. The popover answers "what keeps this Mac awake, and when will it sleep?" in one glance.

Mocks: Paper file "Dead Awake Mocks", page "Visual design built around running work" (https://app.paper.design/file/01M95MVE2DP214SC38KNJ1S0T7/p-1-0). Exports live in `docs/design/`.

## Direction contract

THESIS: The popover is a night chart of the running work. Each session gets a lane from its start to now, and the Mac's own lane runs on to the projected sleep point. It refuses LidAwake's stack of mode cards and the plain status-dot menu.

OWN-WORLD: Native macOS: SF Pro, system materials, standard segmented control and menu rows. One fixed accent, amethyst (#8E7CF7 in dark appearance, a deeper value near #6A55E0 in light). Working lanes are solid accent bars. A waiting session ends in an accent ring at "now". Builds are neutral grey bars. The sleep point is a crescent outline. Tabular figures for every time and percentage.

STORY: The user sees what waits for them, what still works, how long the Mac has been awake and that it sleeps 5 minutes after the last session ends. They leave the switch on Automatic and close the lid.

FIRST VIEWPORT: Status line 1 at 17 pt semibold ("Waiting for you", "2 agents working", "Nothing running"). Line 2 at 12.5 pt secondary gives the power state. Below, the "Tonight" strip on a recessed panel: up to 4 lanes (waiting first, then by start time, then "+N more"), the This Mac lane with its dashed projection and crescent, an axis, and the sleep sentence. Then the Off, Automatic and On segmented control, with a caption only when the effect of the selected mode is unclear. Then menu rows: Run report…, Settings…, Quit Dead Awake.

FORM: Sleep tracker night chart (hypnogram), position 5 of 7 on the agent's ordered list. seed:e8043e74fa21dec3

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance

## Decided details

- Menu bar icon: a template glyph of a closed laptop seen side-on. Off is dimmed, Automatic idle is an outline, running work fills it and adds a short dash above, a waiting agent adds an amethyst dot, and On is filled with no mark.
- Run report window: a sidebar of closed-lid runs, newest first. The detail pane shows the heading, a sentence on how the run ended, four facts (awake time, battery used, peak temperature, how it ended), the same lanes on a time axis, a battery line with the temperature peak marked, and a collapsed raw log.
- Empty state: "Nothing running", the last finished run dimmed in the strip, and "Closing the lid now puts the Mac to sleep."

## Unresolved

- Light appearance values beyond the accent are the implementer's, derived from the dark mocks.
- The app icon keeps its navy, amber and cream. Re-tinting it toward amethyst is not decided.
