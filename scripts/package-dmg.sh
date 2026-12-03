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
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/volume"
ditto "$app" "$work/volume/$name.app"
ln -s /Applications "$work/volume/Applications"
codesign --verify --strict --deep "$work/volume/$name.app"

# Build the filesystem directly from its folder, without mounting a temporary disk.
hdiutil makehybrid -quiet -hfs -hfs-volume-name "$name" -hfs-openfolder "$work/volume" \
    -o "$work/volume.dmg" "$work/volume"
hdiutil convert -quiet -format UDZO -o "$work/compressed.dmg" "$work/volume.dmg"
hdiutil verify -quiet "$work/compressed.dmg"
mv -f "$work/compressed.dmg" "$output"
