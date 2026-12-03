#!/bin/sh
# Wrap an already signed build in an HFS+ image with a drag-to-Applications link.
set -eu

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 path/to/Notch.app path/to/Notch.dmg" >&2
    exit 2
fi
app=$1
output=$2
case $output in *.dmg) ;; *) echo "The output must end in .dmg" >&2; exit 2 ;; esac
if [ -L "$output" ] || { [ -e "$output" ] && [ ! -f "$output" ]; }; then
    echo "Unexpected disk image destination: $output" >&2
    exit 1
fi
name=$(plutil -extract CFBundleName raw "$app/Contents/Info.plist")
codesign --verify --strict --deep "$app"

# Build next to the output so a failed repackage leaves the previous download in place.
work=$(mktemp -d "$(dirname "$output")/.notch-dmg.XXXXXX")
mounted=''
cleanup() {
    if [ -n "$mounted" ]; then
        hdiutil detach -quiet "$mounted" || { echo "Could not detach $mounted" >&2; return 1; }
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/volume"
ditto "$app" "$work/volume/$name.app"
ln -s /Applications "$work/volume/Applications"
codesign --verify --strict --deep "$work/volume/$name.app"

# A hybrid HFS image adds FinderInfo to the nested updater and invalidates its signature.
hdiutil create -quiet -fs HFS+ -format UDZO -volname "$name" -srcfolder "$work/volume" "$work/compressed.dmg"
hdiutil verify -quiet "$work/compressed.dmg"
mkdir "$work/mount"
mountpoint=$(cd "$work/mount" && pwd -P)
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mountpoint" "$work/compressed.dmg"
mounted=$mountpoint
[ "$(readlink "$mounted/Applications")" = /Applications ]
codesign --verify --strict --deep "$mounted/$name.app"
ditto "$mounted/$name.app" "$work/copied.app"
codesign --verify --strict --deep "$work/copied.app"
hdiutil detach -quiet "$mounted"
mounted=''
mv -f "$work/compressed.dmg" "$output"
