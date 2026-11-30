#!/bin/sh
# Install the current packaged build, or pass a locally built Notch.app as the only argument.
set -eu
fail() { echo "Notch: $*" >&2; exit 1; }
[ "$#" -le 1 ] || fail "Usage: install.sh [path/to/Notch.app]"
[ "$(uname -s)" = Darwin ] || fail "Notch runs on macOS only."
[ "$(uname -m)" = arm64 ] || fail "Notch needs Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "Notch needs macOS 26 or later."

app_root=/Applications
installed="$app_root/Notch.app"
work=$(mktemp -d)
stage=''
lock=''
new_in_place=''
installed_ok=''
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ -n "$stage" ] && [ -z "$installed_ok" ]; then
        if [ -n "$new_in_place" ] && [ ! -e "$stage/New.app" ] && [ -d "$installed" ]; then mv "$installed" "$stage/Rejected.app" || true; fi
        if [ -d "$stage/Previous.app" ] && [ ! -e "$installed" ]; then
            if mv "$stage/Previous.app" "$installed"; then open "$installed" || true; fi
        fi
    fi
    if [ -n "$stage" ] && [ -d "$stage" ]; then
        if [ -e "$stage/Previous.app" ]; then echo "The previous app is preserved in $stage/Previous.app." >&2
        else rm -rf "$stage"; fi
    fi
    [ -z "$lock" ] || rm -f "$lock"
    rm -rf "$work"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

bundle_id() { plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist"; }
verify() { [ -d "$1" ] && [ ! -L "$1" ] && [ "$(bundle_id "$1")" = local.notch ] && codesign --verify --strict "$1"; }
if [ "$#" = 1 ]; then
    source_app=$1
else
    echo "Downloading Notch…"
    curl -fL --progress-bar 'https://raw.githubusercontent.com/parthdave-ai/notch/main/Notch.app.zip' -o "$work/Notch.zip"
    ditto -x -k "$work/Notch.zip" "$work"
    source_app="$work/Notch.app"
fi
verify "$source_app" || fail "The new app is missing, damaged, or has a different bundle identifier."
stage=$(mktemp -d "$app_root/.notch-install.XXXXXXXX")
shlock -p "$$" -f "$app_root/.notch-install.lock" || fail "Another installation is in progress."
lock="$app_root/.notch-install.lock"
if [ -e "$installed" ] || [ -L "$installed" ]; then
    [ -d "$installed" ] && [ ! -L "$installed" ] && [ "$(bundle_id "$installed")" = local.notch ] || fail "A different application occupies $installed."
fi
ditto "$source_app" "$stage/New.app"
verify "$stage/New.app" && cmp -s "$source_app/Contents/MacOS/Notch" "$stage/New.app/Contents/MacOS/Notch" || fail "The staged copy failed verification."
version=$(plutil -extract CFBundleShortVersionString raw "$stage/New.app/Contents/Info.plist") && [ -n "$version" ] || fail "The staged app is missing its release version."
if [ "$#" = 0 ]; then xattr -dr com.apple.quarantine "$stage/New.app" 2>/dev/null || true; fi
if pgrep -x Notch >/dev/null; then
    osascript -e 'tell application id "local.notch" to quit' >/dev/null 2>&1 || true
    attempts=0
    while pgrep -x Notch >/dev/null; do
        attempts=$((attempts + 1))
        [ "$attempts" -le 40 ] || fail "Notch is still running. Let the current operation finish, then run this again."
        sleep 0.25
    done
fi
if [ -d "$installed" ]; then mv "$installed" "$stage/Previous.app"; fi
new_in_place=yes
mv "$stage/New.app" "$installed"
verify "$installed" && open "$installed" || fail "Could not open the installed build."
installed_ok=yes
if [ -d "$stage/Previous.app" ]; then /usr/bin/trash "$stage/Previous.app" || true; fi
echo "Installed and opened Notch $version."
