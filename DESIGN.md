---
name: Dead Awake
description: Keeps a Mac awake with the lid closed while coding agents and builds run.
colors:
  amethyst: "#8E7CF7"
  amethyst-light: "#6A55E0"
  amethyst-text: "#B9ADFF"
  amethyst-text-light: "#4E3BC4"
  amethyst-wash: "#3A3550"
  amethyst-wash-light: "#E3DEFB"
  done-bar: "#4A4466"
  done-bar-light: "#C9C0F4"
  projection: "#6F62C4"
  projection-light: "#9D90EC"
  neutral-bar: "#6B6B74"
  neutral-bar-light: "#86868E"
  strip-faint: "#8A8A92"
  strip-faint-light: "#63636B"
  on-accent: "#17181B"
  on-accent-light: "#FFFFFF"
typography:
  status:
    fontFamily: "SF Pro, system-ui"
    fontSize: "17px"
    fontWeight: 600
    letterSpacing: "-0.17px"
  power:
    fontFamily: "SF Pro, system-ui"
    fontSize: "12.5px"
    fontWeight: 400
  lane-name:
    fontFamily: "SF Pro, system-ui"
    fontSize: "12.5px"
    fontWeight: 600
  caption:
    fontFamily: "SF Pro, system-ui"
    fontSize: "11.5px"
    fontWeight: 400
    fontFeature: "tnum"
  axis:
    fontFamily: "SF Pro, system-ui"
    fontSize: "10.5px"
    fontWeight: 400
    fontFeature: "tnum"
  menu-row:
    fontFamily: "SF Pro, system-ui"
    fontSize: "13px"
    fontWeight: 400
rounded:
  pill: "5px"
  control: "7px"
  panel: "10px"
spacing:
  hair: "2px"
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
components:
  strip-panel:
    rounded: "{rounded.panel}"
    padding: "12px 8px"
  mode-switch-selected:
    backgroundColor: "{colors.amethyst}"
    textColor: "{colors.on-accent}"
    rounded: "{rounded.pill}"
    typography: "{typography.power}"
  lane-bar-working:
    backgroundColor: "{colors.amethyst}"
    height: "8px"
  lane-bar-build:
    backgroundColor: "{colors.neutral-bar}"
    height: "8px"
  menu-row:
    typography: "{typography.menu-row}"
    rounded: "{rounded.pill}"
    padding: "4px 10px"
---

# Design System: Dead Awake

## Overview

**Creative North Star: "The Night Chart"**

Dead Awake draws the running work as a sleep tracker draws a night. Each agent session, build or program that holds the Mac awake gets a lane from its start to now, and the Mac's own lane runs on to the point where it will sleep. The menu bar window answers one question at a glance: what keeps this Mac awake, and when will it sleep?

The app is a native macOS app. It uses the system font, system materials, the standard window chrome and Settings panes. It differs from other keep-awake apps through layout, state and one accent, never through a custom skin. It follows the system appearance, and the user has no theme or accent picker.

Density is that of a menu bar window, 344 points wide. Text names the work first and the power state second.

**Key Characteristics:**
- One accent, amethyst, carries all live state.
- Times and percentages use tabular figures.
- Depth comes from tints over the system material, never from shadows.
- The menu bar icon is a template glyph, except while an agent waits.

## Colors

One fixed amethyst on the system's neutral materials. Every color has a dark and a deeper light value, and the light value keeps its contrast on white.

### Primary
- **Amethyst** (dark `amethyst`, light `amethyst-light`): working lanes, the selected mode, the Mac's lane up to now and the waiting dot in the menu bar. It is the only saturated color in the app.
- **Amethyst ink** (`amethyst-text`, `amethyst-text-light`): text and outlines drawn in the accent, such as the waiting ring, the crescent and the chosen run in the run report.
- **Amethyst wash** (`amethyst-wash`, `amethyst-wash-light`): the chosen run in the run report sidebar and the stretch of sleep after a run.

### Neutral
- **Dimmed amethyst** (`done-bar`, `done-bar-light`): the last finished run in the empty strip.
- **Projection** (`projection`, `projection-light`): the dashed line from now to the Mac's sleep point.
- **Build grey** (`neutral-bar`, `neutral-bar-light`): builds and other programs that hold a sleep assertion. Agents and named runs draw in amethyst.
- **Faint figures** (`strip-faint`, `strip-faint-light`): clock times and the range above the strip, at 4.5:1 or more on the panel.
- **Tints**: the strip panel is black at 24% in dark and 4.5% in light. The lane rule is white at 6% or black at 8%. The now mark is white at 22% or black at 26%. The mode track is white at 9% or black at 7%.

### Named Rules
**The One Accent Rule.** Amethyst marks live work and the chosen mode, nothing else. A new state gets a shape, an outline or a tint of amethyst before it gets a second hue.

**The Waiting Rule.** A waiting agent is the one state the app raises: a ring at now in the strip, an amethyst dot on the menu bar glyph and "Waiting for you" as the status line.

## Typography

**Font:** SF Pro, the system font, at fixed point sizes. No custom font ships.

**Character:** plain system type, weight and size doing the hierarchy, kerning tightened only on the status line.

### Hierarchy
- **Status** (600, 17 pt, tracking -0.17): line 1 of the window, what runs ("2 agents working").
- **Power** (400, 12.5 pt, secondary label color): line 2, the lid and power state. The mode control's labels use the same size, semibold when selected.
- **Lane name** (600, 12.5 pt): an agent or job name in the strip, followed by its project in caption size.
- **Caption** (400, 11.5 pt, tabular): lane status lines, the sleep sentence and the mode explanation.
- **Axis** (400, 10.5 pt, tabular, faint): clock ticks and "now".
- **Menu row** (400, 13 pt): Run report…, Settings… and Quit Dead Awake, with shortcuts at 12 pt in the tertiary color.

### Named Rules
**The Tabular Rule.** Every time, duration and percentage uses tabular figures, so numbers don't shift as they tick.

## Layout

The menu bar window is a single column 344 points wide. The header has 16 points of side padding and 14 at the top. The strip panel sits 8 points from each edge, with 12 points of vertical and 8 of horizontal padding inside. Lanes stack 10 points apart. Each lane is a heading line over a 14-point track. "Now" sits at 87.5% of the track's width, and the axis spans from a rounded start time to now. The mode control follows with 6 points between it and its optional caption, then a divider and the menu rows.

The fixed part (status, strip, mode control) never scrolls. Messages and menu rows scroll when the screen is short.

## Elevation & Depth

The app is flat. Depth comes from tonal layering: the strip panel is a dark tint recessed into the window's system material, and the selected mode is an amethyst pill on a tinted track. No element casts a shadow.

### Named Rules
**The Recessed Panel Rule.** Data sits on a recessed tint. Controls sit on the material itself.

## Shapes

Corners are continuous rounded rectangles: 10 points for panels and banners, 7 for the mode track, 5 for the selected pill and menu row highlights. Lane bars are capsules 8 points high. The lane rule is a 2-point capsule. The waiting ring is 12 points across with a 2-point stroke. The sleep point is a crescent outline at 1.3 points.

The menu bar glyph is a closed laptop seen side-on on an 18 by 12 point grid: a lid of 15 by 3.2 points with a 1.2-point radius over a base line, stroked at 1.3 points.

## Components

### Night strip
The window's signature. Up to 4 lanes, waiting first, then by start time, then "+N more", which opens the run report. A working lane is an amethyst bar to now. A waiting lane's bar ends in an amethyst ring at now. A build is a grey bar. The This Mac lane is an amethyst rule to now. When the Mac will sleep at a known point, a dashed projection runs on to a crescent, with a sentence such as "Sleeps 5 min after the last session ends." below. In On without a timer the rule runs to the edge. When the Mac sleeps as usual (Off, a paused or stopped hold, or only waiting agents after the grace period), the rule stops at now and the sentence says what closing the lid does. When nothing runs, the strip shows the last finished lane in dimmed amethyst above the sentence for the current mode.

### Mode control
- **Shape:** a tinted track (7 pt radius) holding three equal segments: Off, Automatic, On.
- **Selected:** an amethyst pill (5 pt radius) with the on-accent text color, which moves between segments.
- **Accessibility:** VoiceOver reads it as a standard segmented picker named "Mode".
- Explain the selected mode in one line below the control only when the label and sleep sentence leave its effect unclear.

### Menu rows
- **Style:** full-width rows at 13 pt with the shortcut right-aligned.
- **Hover:** a 5 pt rounded highlight in the primary label color at 8%.

### Menu bar icon
- **Off:** the outline at 45% opacity.
- **Automatic, idle:** the outline.
- **Working:** the filled lid with a short dash above it.
- **Waiting:** the filled lid with an amethyst dot at the top right, without the dash. It is the one non-template image, drawn in the label color of the current menu bar appearance.
- **On:** the filled lid with no mark.

## Do's and Don'ts

### Do:
- **Do** use system materials, standard controls and SF Symbols, and add the accent only where state lives.
- **Do** give every new live state a lane mark that works in both appearances, checked against the panel tint.
- **Do** keep the status line about the work and line 2 about power.

### Don't:
- **Don't** add a second accent color or a theme picker.
- **Don't** draw shadows or glows on strip marks or controls.
- **Don't** put an agent's prompt, question or output into the window, an alert or a report.
- **Don't** return to stacked mode cards. The three modes live in one segmented control.
