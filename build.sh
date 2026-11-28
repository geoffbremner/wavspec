#!/bin/bash
# Builds build/WavSpec.app with Apple's Command Line Tools only. No Xcode.
#
#   ./build.sh                 universal app (arm64 + x86_64)
#   ARCHS=arm64 ./build.sh     one architecture
#
# Steps: compile each architecture, join with lipo, lay out the bundle, draw the icon,
# sign ad-hoc, then run the app's own --check on each architecture.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME="WavSpec"
MIN_MACOS="15.0"
ARCHS="${ARCHS:-arm64 x86_64}"
WORK="$ROOT/build/work"
STAGE="$WORK/$NAME.app"
OUT="$ROOT/build/$NAME.app"
CHECK_AUDIO="${CHECK_AUDIO:-/System/Library/Sounds/Glass.aiff}"

STEP="starting"
trap 'echo "build: failed at: $STEP. build/$NAME.app was not changed." >&2' ERR

die() {
    echo "build: $*" >&2
    exit 1
}

STEP="finding the toolchain"
INSTALL_HINT="Install Apple's Command Line Tools with 'xcode-select --install', then run this again."
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2> /dev/null)" || die "No macOS SDK. $INSTALL_HINT"
for tool in swiftc lipo otool codesign iconutil plutil; do
    xcrun --find "$tool" > /dev/null 2>&1 || command -v "$tool" > /dev/null || die "Can't find $tool. $INSTALL_HINT"
done

STEP="compiling"
rm -rf "$WORK"
mkdir -p "$WORK/ModuleCache"
SLICES=()
for arch in $ARCHS; do
    case "$arch" in
        arm64 | x86_64) ;;
        *) die "Unknown architecture '$arch' in ARCHS. Use arm64, x86_64 or both." ;;
    esac
    echo "Compiling for $arch..."
    xcrun swiftc \
        -sdk "$SDK_PATH" \
        -target "$arch-apple-macos$MIN_MACOS" \
        -swift-version 5 \
        -O -whole-module-optimization \
        -module-name "$NAME" \
        -module-cache-path "$WORK/ModuleCache" \
        "$ROOT"/Sources/*.swift \
        -o "$WORK/$NAME-$arch"
    SLICES+=("$WORK/$NAME-$arch")
done

STEP="assembling the app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
xcrun lipo -create "${SLICES[@]}" -output "$STAGE/Contents/MacOS/$NAME"
cp "$ROOT/Info.plist" "$STAGE/Contents/Info.plist"
plutil -lint "$STAGE/Contents/Info.plist" > /dev/null
printf 'APPL????' > "$STAGE/Contents/PkgInfo"

STEP="making the app icon"
mkdir -p "$WORK/AppIcon.iconset"
"$STAGE/Contents/MacOS/$NAME" --icon "$WORK/AppIcon.iconset"
iconutil -c icns "$WORK/AppIcon.iconset" -o "$STAGE/Contents/Resources/AppIcon.icns"

STEP="signing"
codesign --force --sign - "$STAGE"
codesign --verify --deep --strict "$STAGE"

STEP="checking the built app"
for arch in $ARCHS; do
    recorded="$(xcrun otool -arch "$arch" -l "$STAGE/Contents/MacOS/$NAME" | awk '/LC_BUILD_VERSION/{f=1} f&&$1=="minos"{print $2;exit}')"
    [ "$recorded" = "$MIN_MACOS" ] || die "The $arch slice records minimum macOS '$recorded' instead of $MIN_MACOS."
    # This Mac may not be able to run the slice: arm64 on an Intel Mac, or x86_64 without Rosetta.
    if ! arch "-$arch" /usr/bin/true 2> /dev/null; then
        echo "Skipping the $arch run check: this Mac can't run $arch programs."
        continue
    fi
    echo "Checking the $arch slice with $(basename "$CHECK_AUDIO")..."
    arch "-$arch" "$STAGE/Contents/MacOS/$NAME" --check "$CHECK_AUDIO" "$WORK/check-$arch.png"
done

STEP="moving the app into build/"
rm -rf "$OUT"
mv "$STAGE" "$OUT"

trap - ERR
echo ""
echo "Built build/$NAME.app ($(xcrun lipo -archs "$OUT/Contents/MacOS/$NAME"), macOS $MIN_MACOS or later)."
