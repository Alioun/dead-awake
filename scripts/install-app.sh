#!/bin/bash
# Quits any running copy, installs build/Dead Awake.app into /Applications and starts it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SOURCE="build/Dead Awake.app"
TARGET="/Applications/Dead Awake.app"

if [[ ! -d "$SOURCE" ]]; then
    echo "ERROR: $SOURCE not found. Run scripts/build-app.sh first." >&2
    exit 1
fi

# DeadAwake is the executable of Dead Awake 1.2 and later, LidAwake the one of
# versions 1.0 and 1.1 and of upstream LidAwake. SIGTERM lets a copy quit cleanly,
# which turns lid sleep back on. A copy that is still running after 5 seconds,
# for example one stuck on a password prompt, is killed.
for EXE in DeadAwake LidAwake; do
    if pkill -x "$EXE"; then
        for _ in {1..50}; do
            pgrep -qx "$EXE" || break
            sleep 0.1
        done
        if pgrep -qx "$EXE"; then
            pkill -9 -x "$EXE" || true
            sleep 0.5
        fi
    fi
done

# Copies that the 1.x build script installed would start again through their own login item.
rm -rf "$HOME/Applications/Dead Awake.app" "$HOME/Applications/Lid Awake.app"

rm -rf "$TARGET"
ditto "$SOURCE" "$TARGET"
echo "Installed $TARGET"

# Finder starts the app, so it does not inherit this shell's environment.
osascript -e "tell application \"Finder\" to open (POSIX file \"$TARGET\" as alias)" >/dev/null
echo "Started $TARGET"
