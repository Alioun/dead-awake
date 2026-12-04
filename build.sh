#!/bin/bash
# Builds "Lid Awake.app" as a universal binary (Apple Silicon and Intel).
#   ./build.sh       also installs it into ~/Applications and starts it
#   ./build.sh dmg   also packs build/Lid-Awake-<version>.dmg, installs nothing (CI)
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-install}
case $mode in install|dmg) ;; *) echo "usage: $0 [dmg]" >&2; exit 2 ;; esac

app=build/"Lid Awake.app"
rm -rf build && mkdir -p "$app/Contents/MacOS"
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13" -o "build/LidAwake-$arch" LidAwake.swift
done
lipo -create -output "$app/Contents/MacOS/LidAwake" build/LidAwake-arm64 build/LidAwake-x86_64
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

if [ "$mode" = dmg ]; then
  version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
  mkdir build/dmg && cp -R "$app" build/dmg/ && ln -s /Applications build/dmg/Applications
  hdiutil create -quiet -volname "Lid Awake" -srcfolder build/dmg -format UDZO "build/Lid-Awake-$version.dmg"
  echo "built build/Lid-Awake-$version.dmg"
  exit 0
fi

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
