#!/bin/bash
# Builds build/Dead Awake.app as one universal app for Apple silicon and Intel, signed ad hoc.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# The Swift products keep LidAwake's names; the bundle carries Dead Awake's.
APP_NAME="Dead Awake"
APP_ID="io.github.alioun.dead-awake"
APP="build/$APP_NAME.app"
MACOS="$APP/Contents/MacOS"
# Swift product, file name in the bundle, signing identifier.
BINARIES=(
    "LidAwake DeadAwake $APP_ID"
    "LidAwakeHelper DeadAwakeHelper $APP_ID.helper"
    "LidAwakePower DeadAwakePower $APP_ID.power"
    "LidAwakeCLI dead-awake $APP_ID.cli"
)
ARCHS=(arm64 x86_64)

# The Swift driver links via clang with --sysroot, from which clang does not
# read the SDK version, so LC_BUILD_VERSION would record the deployment target
# as the SDK. Passing -isysroot to the linking clang records the real SDK.
# The linker's -S drops the debug map, which records the absolute paths of the
# source directories and object files.
# Each architecture gets its own scratch directory, because SwiftPM puts the
# products of every architecture in the same folder.
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
# The compiler writes the values of the Shortcuts actions' declarations to .swiftconstvalues
# files, which the App Intents step below reads. The protocol list is the one Xcode passes.
BUILD_TMP="$(mktemp -d)"
trap 'rm -rf "$BUILD_TMP"' EXIT
PROTOCOLS="$BUILD_TMP/const-protocols.json"
printf '%s\n' '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider","_IntentValueRepresentable","_AssistantIntentsProvider","_GenerativeFunctionExtractable","IntentValueQuery","Resolver"]' > "$PROTOCOLS"
BIN_DIRS=()
for ARCH in "${ARCHS[@]}"; do
    SCRATCH=".build/$ARCH"
    swift build -c release --arch "$ARCH" --scratch-path "$SCRATCH" \
        -Xswiftc -Xclang-linker -Xswiftc -isysroot \
        -Xswiftc -Xclang-linker -Xswiftc "$SDK_PATH" \
        -Xlinker -S \
        -Xswiftc -emit-const-values \
        -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file -Xswiftc -Xfrontend -Xswiftc "$PROTOCOLS"
    BIN_DIRS+=("$(swift build -c release --arch "$ARCH" --scratch-path "$SCRATCH" --show-bin-path)")
done

rm -rf "$APP"
mkdir -p "$MACOS"
for ENTRY in "${BINARIES[@]}"; do
    read -r PRODUCT FILE _ <<< "$ENTRY"
    SLICES=()
    for BIN_DIR in "${BIN_DIRS[@]}"; do
        SLICES+=("$BIN_DIR/$PRODUCT")
    done
    lipo -create -output "$MACOS/$FILE" "${SLICES[@]}"
done
cp Resources/Info.plist "$APP/Contents/Info.plist"

mkdir -p "$APP/Contents/Resources"

# Shortcuts lists the app's actions from Contents/Resources/Metadata.appintents. Xcode writes it
# with appintentsmetadataprocessor, which SwiftPM does not run and the Command Line Tools lack.
# A release build on CI must carry it; a local build without Xcode warns and goes on.
METADATA="$APP/Contents/Resources/Metadata.appintents/extract.actionsdata"
if xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
    CONST_VALUES="$(find ".build/${ARCHS[0]}" -name '*.swiftconstvalues' | grep -E '/LidAwake(-p)?\.build/' || true)"
    if [[ -z "$CONST_VALUES" ]]; then
        echo "ERROR: the compiler wrote no const values for the LidAwake module." >&2
        exit 1
    fi
    printf '%s\n' "$CONST_VALUES" > "$BUILD_TMP/const-values.txt"
    find "$ROOT/Sources/LidAwake" -name '*.swift' > "$BUILD_TMP/sources.txt"
    : > "$BUILD_TMP/metadata.txt"
    TOOLCHAIN="$(cd "$(dirname "$(xcrun --find swift)")/../.." && pwd)"
    XCODE_BUILD="$(xcodebuild -version | awk '/Build version/ { print $3 }')"
    xcrun appintentsmetadataprocessor \
        --toolchain-dir "$TOOLCHAIN" \
        --module-name LidAwake \
        --sdk-root "$SDK_PATH" \
        --xcode-version "$XCODE_BUILD" \
        --platform-family macOS \
        --deployment-target 13.0 \
        --bundle-identifier "$APP_ID" \
        --output "$APP/Contents/Resources" \
        --target-triple "${ARCHS[0]}-apple-macos13.0" \
        --binary-file "${BIN_DIRS[0]}/LidAwake" \
        --source-file-list "$BUILD_TMP/sources.txt" \
        --metadata-file-list "$BUILD_TMP/metadata.txt" \
        --static-metadata-file-list "$BUILD_TMP/metadata.txt" \
        --swift-const-vals-list "$BUILD_TMP/const-values.txt" \
        --compile-time-extraction \
        --deployment-aware-processing \
        --no-app-shortcuts-localization \
        --force
    for ACTION in SetModeIntent GetStatusIntent KeepAwakeIntent; do
        if ! grep -q "\"$ACTION\"" "$METADATA" 2>/dev/null; then
            echo "ERROR: $METADATA lacks the Shortcuts action $ACTION." >&2
            exit 1
        fi
    done
    echo "Shortcuts actions: SetModeIntent GetStatusIntent KeepAwakeIntent"
elif [[ -n "${CI:-}" ]]; then
    echo "ERROR: appintentsmetadataprocessor not found; select Xcode with xcode-select." >&2
    exit 1
else
    echo "WARNING: appintentsmetadataprocessor needs Xcode; this build has no Shortcuts actions." >&2
fi

# actool can exit with 0 after an error, so the outputs are checked below.
ICON_TMP="$BUILD_TMP/icon"
mkdir -p "$ICON_TMP"
# Accent.xcassets holds AccentColor, which Info.plist names as the app's accent, so AppKit
# controls such as the selected Settings tab use amethyst when the system accent is Multicolor.
xcrun actool Resources/AppIcon.icon Resources/Accent.xcassets \
    --compile "$APP/Contents/Resources" \
    --app-icon AppIcon \
    --accent-color AccentColor \
    --platform macosx \
    --target-device mac \
    --minimum-deployment-target 13.0 \
    --output-partial-info-plist "$ICON_TMP/partial.plist" \
    --output-format human-readable-text --errors --warnings --notices
for ICON_FILE in Assets.car AppIcon.icns; do
    if [[ ! -f "$APP/Contents/Resources/$ICON_FILE" ]]; then
        echo "ERROR: actool did not produce $ICON_FILE from Resources/AppIcon.icon." >&2
        exit 1
    fi
done

for LPROJ in Resources/*.lproj; do
    plutil -lint -s "$LPROJ"/*.strings
    cp -R "$LPROJ" "$APP/Contents/Resources/"
done

# Dead Awake has no Developer ID. The app and the helper check each other by
# signing identifier only, so each executable gets its own identifier and the
# bundle takes its identifier from Info.plist.
for ENTRY in "${BINARIES[@]:1}"; do
    read -r _ FILE IDENTIFIER <<< "$ENTRY"
    codesign --force --sign - --identifier "$IDENTIFIER" "$MACOS/$FILE"
done
codesign --force --sign - "$APP"

# Read the requirements back from the binaries, so the check uses exactly
# what the app and the helper enforce at run time.
HELPER="$MACOS/DeadAwakeHelper"
APP_REQ="$(strings "$HELPER" | grep -m 1 -x -F "identifier \"$APP_ID\"" || true)"
HELPER_REQ="$(strings "$MACOS/DeadAwake" | grep -m 1 -x -F "identifier \"$APP_ID.helper\"" || true)"
if [[ -z "$APP_REQ" || -z "$HELPER_REQ" ]]; then
    echo "ERROR: code signing requirements not found in the binaries." >&2
    exit 1
fi
codesign --verify --strict -R="$HELPER_REQ" "$HELPER"
codesign --verify --strict -R="$APP_REQ" "$APP"
echo "Signatures satisfy the app and helper requirements"

for ENTRY in "${BINARIES[@]}"; do
    read -r _ FILE _ <<< "$ENTRY"
    codesign --verify --strict "$MACOS/$FILE"
    BINARY_ARCHS="$(lipo -archs "$MACOS/$FILE")"
    for ARCH in "${ARCHS[@]}"; do
        if [[ " $BINARY_ARCHS " != *" $ARCH "* ]]; then
            echo "ERROR: $MACOS/$FILE has '$BINARY_ARCHS', which lacks $ARCH." >&2
            exit 1
        fi
    done
    echo "$FILE: $BINARY_ARCHS"
done
codesign --verify --strict --deep "$APP"

echo "Built $APP"
