#!/bin/zsh
# Builds ENTITY Voice.app (release, size-optimized), signs it, and installs it to /Applications.
#
#   ./build.sh                 tests, builds, signs and installs to /Applications
#   ./build.sh --dmg           same, plus dist/ENTITY-Voice-<version>.dmg
#   ./build.sh --no-install    tests, builds and signs into "build/ENTITY Voice.app" only (nothing is quit or replaced)
#   ./build.sh --out DIR       with --no-install: put the signed app in DIR instead of build/
#   ./build.sh --dev           also compiles the developer modes (--exec, --listen-test, VOX_LOG …), which can
#                              use the app's microphone and Accessibility permissions; never ship a --dev build
set -euo pipefail
cd "$(dirname "$0")"

dmg=0; install=1; dev=0; out=""
while (( $# )); do
    case "$1" in
        --dmg) dmg=1 ;;
        --no-install) install=0 ;;
        --dev) dev=1 ;;
        --out) shift; out="${1:?--out needs a directory}" ;;
        *) echo "Unknown option: $1"; exit 2 ;;
    esac
    shift
done

./test.sh || { echo "Command tests failed; not installing."; exit 1; }
flags=()
(( dev )) && flags=(-Xswiftc -DVOX_DEV)
swift build -c release --arch arm64 "${flags[@]}"
BIN=$(swift build -c release --arch arm64 "${flags[@]}" --show-bin-path)
NAME="ENTITY Voice"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[ -f Icon/AppIcon.icns ] || swift Icon/make-icon.swift Icon
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BIN/Vox" "$APP/Contents/MacOS/$NAME"
cp Info.plist "$APP/Contents/Info.plist"
# A fixed designated requirement keeps macOS permissions (Accessibility, Microphone) across rebuilds;
# plain ad-hoc signing ties them to the binary hash, which changes every build.
codesign --force --sign - --identifier local.vox.assistant -r='designated => identifier "local.vox.assistant"' "$APP"
codesign --verify --strict "$APP"

if (( ! install )); then
    if [[ -n "$out" ]]; then
        mkdir -p "$out"
        rm -rf "$out/$NAME.app"
        ditto "$APP" "$out/$NAME.app"
        rm -rf build
        APP="$out/$NAME.app"
    fi
    echo "Built $APP (not installed)"
else
    pkill -x "$NAME" || true
    pkill -x Vox || true                     # 1.3 and earlier
    rm -rf "/Applications/$NAME.app" /Applications/Vox.app
    ditto "$APP" "/Applications/$NAME.app"
    rm -rf build
    touch "/Applications/$NAME.app"   # refresh the Finder/Dock icon cache
    APP="/Applications/$NAME.app"
    echo "Installed $APP"
fi

# --dmg also makes a drag-to-install disk image in dist/.
if (( dmg )); then
    mkdir -p dist
    STAGE=$(mktemp -d)
    DMG="dist/ENTITY-Voice-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist).dmg"
    ditto "$APP" "$STAGE/$NAME.app"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -quiet "$DMG"
    rm -rf "$STAGE"
    echo "Created $DMG"
fi
