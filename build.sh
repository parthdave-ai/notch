#!/bin/bash
# Builds the app next to this script, named after CFBundleName: Notch.app. No Xcode project, no dependencies.
# WARNINGS_AS_ERRORS=1 ./build.sh refuses to finish if the compiler warns about anything: automatic checks build this way.
set -eu
cd "$(dirname "$0")"
# The app's name, its program's name, its id and the oldest macOS it runs on are written in one place,
# Resources/Info.plist: read them from there.
info() { plutil -extract "$1" raw Resources/Info.plist; }
NAME=$(info CFBundleName)
EXE=$(info CFBundleExecutable)
ID=$(info CFBundleIdentifier)
MIN_MACOS=$(info LSMinimumSystemVersion)
mkdir -p .build
lock=.build/build.lock
shlock -p "$$" -f "$lock" || { echo "Another build is in progress." >&2; exit 1; }
work=''
destination="$NAME.app"
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ -n "$work" ] && [ -d "$work/Previous.app" ] && [ ! -e "$destination" ]; then
        mv "$work/Previous.app" "$destination" || {
            echo "The previous build is preserved at $work/Previous.app." >&2
            rm -f "$lock"
            exit 1
        }
    fi
    [ -z "$work" ] || rm -rf "$work"
    rm -f "$lock"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
work=$(mktemp -d .build/notch-build.XXXXXXXX)
APP="$work/$NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns Resources/PreviewCoast.jpg "$APP/Contents/Resources/"
# The version people see, from the VERSION file, and the build number: how many commits the code has (0 outside git).
# Both go into the built app's copy of Info.plist only, so a build leaves the repository as it was.
plutil -replace CFBundleShortVersionString -string "$(tr -d '[:space:]' < VERSION)" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 0)" "$APP/Contents/Info.plist"
# -target: the program is built for the oldest macOS that Info.plist names, so the two always agree.
# Every .swift file under Sources goes into one program, so no two of them may have the same name, even in different folders.
STRICT=""
if [ "${WARNINGS_AS_ERRORS:-}" = 1 ]; then STRICT="-warnings-as-errors"; fi
sources=()
while IFS= read -r -d '' source; do
    sources+=("$source")
done < <(find Sources -name '*.swift' -print0 | sort -z)
scripts/bundle-speech.sh "$APP" "$MIN_MACOS"
cp Resources/UpdatePublicKey.txt "$APP/Contents/Resources/"
cp install.sh "$APP/Contents/Resources/install-update.sh"
swiftc -O -swift-version 5 -target "arm64-apple-macos$MIN_MACOS" $STRICT -parse-as-library Updater/*.swift -o "$APP/Contents/MacOS/NotchUpdate"
codesign --force --sign - --identifier "$ID.updater" "$APP/Contents/MacOS/NotchUpdate"
swiftc -O -whole-module-optimization -swift-version 5 -target "arm64-apple-macos$MIN_MACOS" $STRICT "${sources[@]}" -o "$APP/Contents/MacOS/$EXE"
# Signed ad hoc, which needs no Apple developer account: no hardened runtime and no entitlements (only notarization
# needs those). The app is signed by its id, not by its exact contents, so macOS keeps its Screen Recording, camera and
# microphone permissions across rebuilds and updates instead of asking again each time. The cost, by Apple's rules for
# such a signature (TN3127; not tested): any program signed the same way under the same id could pass as this app and
# use those permissions. So the id must be one nobody else uses, and must never change.
codesign --force --sign - -r="designated => identifier \"$ID\"" "$APP"
codesign --verify --strict --deep "$APP"
# Commit the complete signed bundle. Removed resources disappear on rebuild, and a failed build
# leaves the previous working copy intact.
if [ -e "$destination" ] || [ -L "$destination" ]; then
    [ -d "$destination" ] && [ ! -L "$destination" ] || { echo "Unexpected build destination: $destination" >&2; exit 1; }
    mv "$destination" "$work/Previous.app"
fi
mv "$APP" "$destination"
rm -rf "$work/Previous.app"
# A release packs its own copy. Take it while this build still owns the lock, so another
# build or build-and-install cannot replace the app between signing and archiving.
if [ -n "${NOTCH_RELEASE_SNAPSHOT:-}" ]; then
    [ ! -e "$NOTCH_RELEASE_SNAPSHOT" ] && [ ! -L "$NOTCH_RELEASE_SNAPSHOT" ] || {
        echo "Release snapshot already exists: $NOTCH_RELEASE_SNAPSHOT" >&2
        exit 1
    }
    ditto "$destination" "$NOTCH_RELEASE_SNAPSHOT"
fi
# Keep the built bundle until the installer has verified and opened the replacement.
if [ "${1:-}" = install ]; then
    ./install.sh "$PWD/$destination"
    rm -rf "$destination"
fi
