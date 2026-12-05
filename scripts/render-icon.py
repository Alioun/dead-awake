#!/usr/bin/env python3
"""Draws the Dead Awake icon: a crescent moon in front of a rising sun, with two small z's.

Writes Resources/AppIcon.icon (the Icon Composer bundle that build-app.sh compiles with actool)
and, with --png, compiles it and saves docs/images/icon.png. Run it from anywhere:

    scripts/render-icon.py --png
"""

import json
import math
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
ICON = ROOT / "Resources" / "AppIcon.icon"
LAYER = "SunAndMoon.svg"

NIGHT = (0x0F, 0x1B, 0x33)
SUN = "#F5A623"
MOON = "#F4F1E8"
SNORE = "#9FB3D9"

# Everything is drawn on a 100 by 100 grid, then shrunk around the middle so the
# shapes keep clear of the rounded corners macOS cuts.
SCALE = 0.9


def point(x, y):
    return (50 + (x - 50) * SCALE, 50 + (y - 50) * SCALE)


def length(value):
    return value * SCALE


def fmt(value):
    return f"{value:.2f}".rstrip("0").rstrip(".")


def xy(p):
    return f"{fmt(p[0])} {fmt(p[1])}"


def arc_flags(center, start, end, middle):
    """The SVG large-arc and sweep flags of the arc from start to end that passes middle."""
    def angle(p):
        return math.atan2(p[1] - center[1], p[0] - center[0])

    a, b, m = angle(start), angle(end), angle(middle)
    tau = 2 * math.pi
    forward = (b - a) % tau
    if (m - a) % tau < forward:
        return (1 if forward > math.pi else 0), 1
    backward = (a - b) % tau
    return (1 if backward > math.pi else 0), 0


def crescent(outer, outer_radius, cutter, cutter_radius):
    """The part of the outer circle that the cutter circle does not cover, as a path."""
    (x1, y1), (x2, y2) = outer, cutter
    dx, dy = x2 - x1, y2 - y1
    d = math.hypot(dx, dy)
    along = (outer_radius**2 - cutter_radius**2 + d**2) / (2 * d)
    across = math.sqrt(outer_radius**2 - along**2)
    base = (x1 + along * dx / d, y1 + along * dy / d)
    first = (base[0] - across * dy / d, base[1] + across * dx / d)
    second = (base[0] + across * dy / d, base[1] - across * dx / d)
    away = (-dx / d, -dy / d)
    outer_middle = (x1 + outer_radius * away[0], y1 + outer_radius * away[1])
    inner_middle = (x2 + cutter_radius * away[0], y2 + cutter_radius * away[1])
    large1, sweep1 = arc_flags(outer, first, second, outer_middle)
    large2, sweep2 = arc_flags(cutter, second, first, inner_middle)
    r1, r2 = fmt(outer_radius), fmt(cutter_radius)
    return (
        f"M{xy(first)}A{r1} {r1} 0 {large1} {sweep1} {xy(second)}"
        f"A{r2} {r2} 0 {large2} {sweep2} {xy(first)}Z"
    )


def zed(left, top, size):
    a = point(left, top)
    b = point(left + size, top)
    c = point(left, top + size)
    d = point(left + size, top + size)
    return f"M{xy(a)}L{xy(b)}L{xy(c)}L{xy(d)}"


def svg():
    night = "#{:02X}{:02X}{:02X}".format(*NIGHT)
    sun_center = point(61, 39)
    sun_radius = length(14)
    moon_center, moon_radius = (40, 60), 23
    rays = []
    for index in range(8):
        angle = index * math.pi / 4
        inner = (61 + 20 * math.cos(angle), 39 + 20 * math.sin(angle))
        outer = (61 + 26.5 * math.cos(angle), 39 + 26.5 * math.sin(angle))
        # A ray the moon would half cover is left out, so no stub shows beside its tips.
        clearance = moon_radius + 6
        if min(math.dist(inner, moon_center), math.dist(outer, moon_center)) < clearance:
            continue
        rays.append(f"M{xy(point(*inner))}L{xy(point(*outer))}")
    moon = crescent(point(*moon_center), length(moon_radius), point(52.5, 51), length(19))
    snore = zed(15, 22, 9) + zed(29, 12, 6)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 100 100">
  <path d="{''.join(rays)}" fill="none" stroke="{SUN}" stroke-width="{fmt(length(4.5))}" stroke-linecap="round"/>
  <circle cx="{fmt(sun_center[0])}" cy="{fmt(sun_center[1])}" r="{fmt(sun_radius)}" fill="{SUN}"/>
  <path d="{moon}" fill="{night}" stroke="{night}" stroke-width="{fmt(length(7))}" stroke-linejoin="round"/>
  <path d="{moon}" fill="{MOON}"/>
  <path d="{snore}" fill="none" stroke="{SNORE}" stroke-width="{fmt(length(3))}" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
"""


def icon_json():
    red, green, blue = (channel / 255 for channel in NIGHT)
    return {
        "fill": {"solid": f"srgb:{red:.5f},{green:.5f},{blue:.5f},1.00000"},
        "groups": [
            {
                "layers": [{"glass": False, "image-name": LAYER, "name": "Sun and moon"}],
                "shadow": {"kind": "none", "opacity": 0},
                "specular": False,
                "translucency": {"enabled": False, "value": 0},
            }
        ],
        "supported-platforms": {"squares": ["macOS"]},
    }


def write_icon():
    assets = ICON / "Assets"
    if assets.exists():
        shutil.rmtree(assets)
    assets.mkdir(parents=True)
    (assets / LAYER).write_text(svg())
    (ICON / "icon.json").write_text(json.dumps(icon_json(), indent=2) + "\n")
    print(f"wrote {ICON.relative_to(ROOT)}")


def write_png():
    with tempfile.TemporaryDirectory() as work:
        subprocess.run(
            [
                "xcrun", "actool", str(ICON), "--compile", work, "--app-icon", "AppIcon",
                "--platform", "macosx", "--target-device", "mac", "--minimum-deployment-target", "13.0",
                "--output-partial-info-plist", f"{work}/partial.plist", "--errors", "--warnings",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        icns = pathlib.Path(work) / "AppIcon.icns"
        if not icns.exists():
            sys.exit("ERROR: actool did not produce AppIcon.icns")
        target = ROOT / "docs" / "images" / "icon.png"
        subprocess.run(
            ["sips", "-s", "format", "png", "-Z", "512", str(icns), "--out", str(target)],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        print(f"wrote {target.relative_to(ROOT)}")


if __name__ == "__main__":
    write_icon()
    if "--png" in sys.argv[1:]:
        write_png()
