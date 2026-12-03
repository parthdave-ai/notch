#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
app="$work/Notch.app"
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
plutil -replace CFBundleShortVersionString -string 2.10.0 "$app/Contents/Info.plist"
cp /usr/bin/true "$app/Contents/MacOS/Notch"
codesign --force --sign - "$app"
ditto -c -k --norsrc --keepParent "$app" "$work/fixture.zip"
swiftc -O -warnings-as-errors -D UPDATE_TESTS -parse-as-library -target arm64-apple-macos26 Updater/*.swift Tests/UpdateTests.swift -o "$work/check"
"$work/check" "$work"
