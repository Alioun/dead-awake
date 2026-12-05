#!/bin/bash
# Builds the universal app and packs it into build/Dead-Awake-<version>.dmg.
# Dead Awake has no Developer ID, so neither the app nor the disk image is notarized.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="Dead Awake"
APP="build/$APP_NAME.app"

step() {
    echo ""
    echo "==> $*"
}

step "Building $APP"
./scripts/build-app.sh

step "Checking the signature"
codesign --verify --strict --deep --verbose=2 "$APP"
for BINARY in "$APP"/Contents/MacOS/*; do
    echo "$(basename "$BINARY"): $(lipo -archs "$BINARY")"
done

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
DMG="build/Dead-Awake-$VERSION.dmg"

step "Creating $DMG"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create \
    -quiet \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING" \
    -fs HFS+ \
    -format UDZO \
    "$DMG"
hdiutil verify -quiet "$DMG"

step "Done"
echo "DMG:     $ROOT/$DMG"
SIZE="$(stat -f %z "$DMG")"
echo "Size:    $SIZE bytes ($(awk -v s="$SIZE" 'BEGIN { printf "%.1f MiB", s / 1048576 }'))"
echo "SHA-256: $(shasum -a 256 "$DMG" | cut -d ' ' -f 1)"
