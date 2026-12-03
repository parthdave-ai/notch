#!/bin/sh
# Install the current packaged build, or pass a locally built Notch.app as the only argument.
set -eu
fail() { echo "Notch: $*" >&2; exit 1; }
updating=''
if [ "${1:-}" = --update ] && [ "$#" = 6 ]; then updating=yes
elif [ "$#" -gt 1 ]; then fail "Usage: install.sh [path/to/Notch.app]"; fi
[ "$(uname -s)" = Darwin ] || fail "Notch runs on macOS only."
[ "$(uname -m)" = arm64 ] || fail "Notch needs Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || fail "Notch needs macOS 26 or later."

app_root=/Applications
installed="$app_root/Notch.app"
if [ -n "$updating" ]; then
    installed=$3
    app_root=$(dirname "$installed")
    case "$app_root" in /Applications|/Applications/*|"$HOME/Applications"|"$HOME/Applications/"*) ;; *) fail "Move the installed app to Applications before updating." ;; esac
    case "$5" in ''|0|*[!0-9]*) fail "Invalid running process." ;; esac
    # Compare all three version components. The displayed build number counts commits and is unrelated.
    awk -v old="$4" -v new="$6" 'BEGIN {
        if (old !~ /^[0-9]+[.][0-9]+[.][0-9]+$/ || new !~ /^[0-9]+[.][0-9]+[.][0-9]+$/) exit 1
        split(old,a,"[.]"); split(new,b,"[.]")
        for (i=1; i<=3; i++) if (a[i]+0 != b[i]+0) exit !(b[i]+0 > a[i]+0)
        exit 1
    }' || fail "The update must be newer than the installed version."
fi
work=$(mktemp -d)
stage=''
lock=''
new_in_place=''
installed_ok=''
running=''
replacing_existing=''
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ -n "$stage" ] && [ -z "$installed_ok" ]; then
        if [ -n "$new_in_place" ] && [ ! -e "$stage/New.app" ] && [ -d "$installed" ]; then mv "$installed" "$stage/Rejected.app" || true; fi
        if [ -d "$stage/Previous.app" ] && [ ! -e "$installed" ]; then
            mv "$stage/Previous.app" "$installed" || true
        fi
        if [ -n "$replacing_existing" ] && [ -n "$running" ] && [ -d "$installed" ] && [ ! -e "$stage/Previous.app" ]; then
            open "$installed" || true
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
if [ -n "$updating" ]; then
    source_app=$2
elif [ "$#" = 1 ]; then
    source_app=$1
else
    echo "Downloading Notch…"
    curl -fL --progress-bar 'https://github.com/parthdave-ai/notch/releases/latest/download/Notch.zip' -o "$work/Notch.zip"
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
# Ask only this user's registered copies of the app to finish their work. The OCR warm-up
# helper and unrelated command-line programs can also have the process name Notch.
if [ -n "$updating" ]; then
    verify "$installed" && [ "$(plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")" = "$4" ] ||
        fail "The installed version changed during the update."
    [ "$version" = "$6" ] || fail "The staged version differs from the signed release."
    running=$5
    # The app quits only after the target is writable and the replacement has verified.
    touch "$(dirname "$source_app")/ready"
else
running=$(osascript -l JavaScript -e '
    ObjC.import("AppKit");
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("local.notch");
    const pids = [];
    for (let i = 0; i < apps.count; i++) {
        const app = apps.objectAtIndex(i);
        const pid = app.processIdentifier;
        if (app.activationPolicy === 2 || pid <= 0 || app.terminated) continue;
        if (!app.terminate && !app.terminated) throw Error("Could not ask Notch to quit.");
        pids.push(pid);
    }
    pids.join(" ");
') || fail "Could not check or quit the running app."
fi
for pid in $running; do
    attempts=0
    while kill -0 "$pid" 2>/dev/null; do
        attempts=$((attempts + 1))
        [ "$attempts" -le 40 ] || fail "Notch is still running. Let the current operation finish, then run this again."
        sleep 0.25
    done
done
if [ -d "$installed" ]; then
    replacing_existing=yes
    mv "$installed" "$stage/Previous.app"
fi
new_in_place=yes
mv "$stage/New.app" "$installed"
verify "$installed" && open "$installed" || fail "Could not open the installed build."
installed_ok=yes
if [ -d "$stage/Previous.app" ]; then /usr/bin/trash "$stage/Previous.app" || true; fi
echo "Installed and opened Notch $version."
