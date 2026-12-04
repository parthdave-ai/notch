#!/bin/bash
# Exercise the GUI frameworks against the production sources in a separately identified app.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in ""|--build-only|--headless) ;; *) echo "Usage: $0 [--build-only | --headless]" >&2; exit 2;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/notch-integration.XXXXXX")
app="$work/Notch Integration.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/UpdatePublicKey.txt "$app/Contents/Resources/"
# Exercise the Settings button against a predictable offline helper in the test bundle.
xcrun clang -x c - -o "$app/Contents/MacOS/NotchUpdate" <<'C'
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    if (getenv("NOTCH_TEST_UPDATE_UNAVAILABLE")) {
        puts("GitHub returned HTTP 503 for the release index.");
        return 1;
    }
    puts("current");
    return 0;
}
C
codesign --force --sign - --identifier local.notch.integration.update "$app/Contents/MacOS/NotchUpdate"
cp Resources/PreviewCoast.jpg Resources/AppIcon.icns "$app/Contents/Resources/"
info="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.notch.integration "$info"
plutil -replace CFBundleName -string 'Notch Integration' "$info"
plutil -replace CFBundleExecutable -string Integration "$info"
sources=()
while IFS= read -r -d '' source; do
    [[ "$source" == "Sources/App/main.swift" ]] || sources+=("$source")
done < <(find Sources -name '*.swift' -print0)
target=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
scripts/bundle-speech.sh "$app" "$target"
swiftc -O -whole-module-optimization -warnings-as-errors -swift-version 5 -target "arm64-apple-macos$target" \
    "${sources[@]}" Tests/AppIntegration/*.swift -o "$app/Contents/MacOS/Integration"
codesign --force --sign - "$app"
if [[ "${1:-}" == "--headless" ]]; then
    "$app/Contents/MacOS/Integration" --headless
    rm -rf "$work"
    exit 0
fi
say -v Samantha -o "$work/speech.aiff" "The purple flowers in the garden open every morning."
afconvert -f WAVE -d LEF32@48000 -c 1 "$work/speech.aiff" "$work/voice-isolation.wav"
if [[ "${1:-}" == "--build-only" ]]; then
    echo "$app"
    exit 0
fi
# LaunchServices supplies a window server and the normal hardware encoder.
if ! open -n "$app"; then
    echo "LaunchServices could not open the integration app. Test bundle: $app" >&2
    exit 1
fi
for ((second=0; second<180; second++)); do
    if [[ -f "$work/result.txt" ]]; then
        cat "$work/result.txt"
        if head -1 "$work/result.txt" | grep -qx PASS; then
            rm -rf "$work"
            exit 0
        fi
        exit 1
    fi
    sleep 1
done
echo "No result within 180 seconds. Test bundle and logs: $work" >&2
exit 1
