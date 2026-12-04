#!/bin/bash
# Builds "Lid Awake.app" and installs it into ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"
app=build/"Lid Awake.app"
rm -rf build && mkdir -p "$app/Contents/MacOS"
swiftc -O -o "$app/Contents/MacOS/LidAwake" LidAwake.swift
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
dest=~/Applications/"Lid Awake.app"
# SIGTERM quits the app cleanly, which turns lid sleep back on before the swap.
if pkill -x LidAwake; then
  for _ in $(seq 50); do pgrep -qx LidAwake || break; sleep 0.1; done
  # A copy stuck on its password prompt cannot quit; the new copy takes over the battery watch.
  pkill -9 -x LidAwake && sleep 0.5 || true
fi
rm -rf "$dest" && mkdir -p ~/Applications && cp -R "$app" "$dest"
osascript -e "tell application \"Finder\" to open (POSIX file \"$dest\" as alias)" >/dev/null
echo "installed and started $dest"
