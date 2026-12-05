#!/bin/bash
# Builds "Dead Awake.app" as a universal binary (Apple Silicon and Intel).
#   ./build.sh       also installs it into ~/Applications and starts it
#   ./build.sh dmg   also packs build/Dead-Awake-<version>.dmg, installs nothing (CI)
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-install}
case $mode in install|dmg) ;; *) echo "usage: $0 [dmg]" >&2; exit 2 ;; esac

app=build/"Dead Awake.app"
rm -rf build && mkdir -p "$app/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13" -o "build/DeadAwake-$arch" DeadAwake.swift
done
lipo -create -output "$app/Contents/MacOS/DeadAwake" build/DeadAwake-arm64 build/DeadAwake-x86_64
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

if [ "$mode" = dmg ]; then
  version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
  mkdir build/dmg && cp -R "$app" build/dmg/ && ln -s /Applications build/dmg/Applications
  hdiutil create -quiet -volname "Dead Awake" -srcfolder build/dmg -format UDZO "build/Dead-Awake-$version.dmg"
  echo "built build/Dead-Awake-$version.dmg"
  exit 0
fi

dest=~/Applications/"Dead Awake.app"
# SIGTERM quits the app cleanly, which turns lid sleep back on before the swap.
# LidAwake is the executable of versions 1.0 and 1.1, which would fight the new copy over the setting.
for exe in DeadAwake LidAwake; do
  if pkill -x "$exe"; then
    for _ in $(seq 50); do pgrep -qx "$exe" || break; sleep 0.1; done
    # A copy stuck on its password prompt cannot quit; the new copy takes over the battery watch.
    pkill -9 -x "$exe" && sleep 0.5 || true
  fi
done
# The old copy this script installed would start again through its own "Open at login" entry.
rm -rf ~/Applications/"Lid Awake.app"
rm -rf "$dest" && mkdir -p ~/Applications && cp -R "$app" "$dest"
osascript -e "tell application \"Finder\" to open (POSIX file \"$dest\" as alias)" >/dev/null
echo "installed and started $dest"
