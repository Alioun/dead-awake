#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SOURCE="build/Dead Awake.app"
TARGET="/Applications/Dead Awake.app"

if [[ ! -d "$SOURCE" ]]; then
    echo "ERROR: $SOURCE not found. Run scripts/build-app.sh first." >&2
    exit 1
fi

if pgrep -x DeadAwake >/dev/null; then
    pkill -x DeadAwake || true
    for _ in {1..50}; do
        pgrep -x DeadAwake >/dev/null || break
        sleep 0.1
    done
    if pgrep -x DeadAwake >/dev/null; then
        echo "ERROR: Dead Awake is still running." >&2
        exit 1
    fi
fi

rm -rf "$TARGET"
ditto "$SOURCE" "$TARGET"

echo "Installed $TARGET"
