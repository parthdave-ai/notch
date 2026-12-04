#!/bin/sh
set -eu
app=$1
target=$2
helpers="$app/Contents/Helpers/Speech"
mkdir -p "$helpers"
tar -xzf Resources/SpeechRuntime.tgz -C "$helpers"
cp Resources/SpeechRuntime-LICENSE.txt "$app/Contents/Resources/"
swiftc -warnings-as-errors -O -swift-version 5 -target "arm64-apple-macos$target" \
    Sources/Transcribe/SpeechModelAsset.swift ModelDownload/main.swift -o "$app/Contents/MacOS/NotchModelDownload"
codesign --force --sign - --identifier local.notch.models "$app/Contents/MacOS/NotchModelDownload"
