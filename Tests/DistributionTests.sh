#!/bin/sh
# Exercise failed builds and packages in a private checkout. Takes the already compiled app so
# the checks can sign, package and open its archives without recompiling or installing it.
set -eu
cd "$(dirname "$0")/.."
project=$PWD
source_app=${1:-"$project/Notch.app"}
source_app=$(cd "$source_app" && pwd -P)
codesign --verify --deep --strict "$source_app"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
repo="$tmp/project"
mkdir -p "$repo/scripts" "$repo/Sources" "$tmp/bin"
cp build.sh install.sh release.sh .gitignore "$repo"
cp scripts/package-dmg.sh scripts/rules.sh scripts/sign-update.swift scripts/bundle-speech.sh "$repo/scripts"
cp -R Updater ModelDownload "$repo/"
mkdir -p "$repo/Sources/Transcribe"
cp Sources/Transcribe/SpeechModelAsset.swift "$repo/Sources/Transcribe/"
cp -R Resources "$repo"
# The fixture signs its own archives without accessing the maintainer’s Keychain.
export NOTCH_UPDATE_SIGNING_KEY_FILE="$tmp/fixture-key"
rm "$repo/Resources/UpdatePublicKey.txt"
swift "$repo/scripts/sign-update.swift" init "$repo/Resources/UpdatePublicKey.txt"
cp VERSION CHANGELOG.md "$repo"
cp Sources/App/main.swift "$repo/Sources"
mkdir "$repo/Sources/New Segment"
touch "$repo/Sources/New Segment/Extra Tool.swift"
export TEST_MODEL_EXECUTABLE="$source_app/Contents/MacOS/NotchModelDownload"
export TEST_UPDATE_EXECUTABLE="$source_app/Contents/MacOS/NotchUpdate"
export TEST_EXECUTABLE="$source_app/Contents/MacOS/Notch"
cat > "$tmp/bin/swiftc" <<'SWIFT'
#!/bin/sh
set -eu
[ -z "${FAIL_COMPILER:-}" ] || exit 1
while [ "$#" -gt 0 ]; do
    if [ "$1" = -o ]; then
        case "$2" in
            */NotchUpdate) cp "$TEST_UPDATE_EXECUTABLE" "$2" ;;
            */NotchModelDownload) cp "$TEST_MODEL_EXECUTABLE" "$2" ;;
            *) cp "$TEST_EXECUTABLE" "$2" ;;
        esac
        exit
    fi
    case "$1" in Sources/*|ModelDownload/*|Updater/*) [ -f "$1" ] || { echo "Missing source argument: $1" >&2; exit 1; } ;; esac
    shift
done
exit 1
SWIFT
cat > "$tmp/bin/hdiutil" <<'IMAGE'
#!/bin/sh
[ -z "${FAIL_IMAGE:-}" ] || exit 1
exec /usr/bin/hdiutil "$@"
IMAGE
cat > "$tmp/bin/ditto" <<'COPY'
#!/bin/sh
set -eu
/usr/bin/ditto "$@"
# A concurrent build-and-install has consumed the checkout bundle right after ZIP creation.
if [ "$1" = -c ] && [ -n "${CONSUME_BUILD:-}" ]; then
    /bin/mv Notch.app "$CONSUME_BUILD"
fi
COPY
cat > "$tmp/bin/mv" <<'MOVE'
#!/bin/sh
if [ -n "${FAIL_OLD_APP_MOVE:-}" ] && [ "$1" = "$TEST_APPLICATIONS/Notch.app" ]; then exit 1; fi
if [ -n "${FAIL_PROMOTION:-}" ] && [ "$1" = -f ]; then
    case "$2" in */downloads/*) [ "$3" != dist/Notch.zip ] || exit 1 ;; esac
fi
exec /bin/mv "$@"
MOVE
cat > "$tmp/bin/curl" <<'DOWNLOAD'
#!/bin/sh
printf '%s\n' "$@" > "$DOWNLOAD_ARGS"
exit 1
DOWNLOAD
cat > "$tmp/bin/osascript" <<'QUIT'
#!/bin/sh
# Query an unregistered fixture id using the real AppKit bridge. Never send a quit to Notch.
set -eu
script=$(printf '%s\n' "$4" | sed 's/"local\.notch"/"invalid.notch.distribution.fixture"/g')
/usr/bin/osascript -l JavaScript -e "$script"
printf '%s\n' "${TEST_RUNNING_PID:-}"
QUIT
cat > "$tmp/bin/open" <<'OPEN'
#!/bin/sh
version=$(plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist") || exit 1
printf '%s\n' "$version" >> "$OPEN_LOG"
[ "$version" != "${REJECT_VERSION:-}" ]
OPEN
cat > "$tmp/bin/pgrep" <<'PROCESS'
#!/bin/sh
# An unrelated command-line program named Notch remains alive throughout the installation.
exit 0
PROCESS
cat > "$tmp/bin/trash" <<'TRASH'
#!/bin/sh
set -eu
mv "$1" "$TEST_TRASH/Previous.app"
TRASH
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"
export DOWNLOAD_ARGS="$tmp/download-args"
cd "$repo"
git init -q
git add .
git -c commit.gpgsign=false -c user.name=Test -c user.email=test@example.invalid commit -qm fixture
version=$(cat VERSION)

expect_failure() {
    if "$@"; then echo "Unexpected success: $*" >&2; exit 1; fi
}
./build.sh
ditto Notch.app "$tmp/previous.app"
printf '0.0.1\n' > VERSION
expect_failure env FAIL_COMPILER=yes ./build.sh
diff -rq "$tmp/previous.app" Notch.app
codesign --verify --deep --strict Notch.app
git restore VERSION
shlock -p "$$" -f .build/build.lock
expect_failure ./build.sh
diff -rq "$tmp/previous.app" Notch.app
rm .build/build.lock
touch Notch.app/Contents/Resources/removed-resource
./build.sh
test ! -e Notch.app/Contents/Resources/removed-resource
echo 'PASS failed or overlapping builds preserve the previous signed bundle and rebuilding drops stale resources'

expect_failure ./install.sh
grep -Fxq 'https://github.com/parthdave-ai/notch/releases/latest/download/Notch.zip' "$DOWNLOAD_ARGS"
echo 'PASS the public installer requests the published release'

# Exercise the actual swap and rollback in a private Applications folder, with launch,
# quit and Trash restricted to fixture services. Keep the production install path fixed.
export TEST_APPLICATIONS="$tmp/Applications" TEST_TRASH="$tmp/Trash" OPEN_LOG="$tmp/open.log"
mkdir "$TEST_APPLICATIONS" "$TEST_TRASH"
sed -e 's|^app_root=/Applications$|app_root="$TEST_APPLICATIONS"|' \
    -e 's|in /Applications\||in "$TEST_APPLICATIONS"\|/Applications\||' -e 's|/usr/bin/trash |trash |' install.sh > "$tmp/fixture-install.sh"
grep -Fxq 'app_root="$TEST_APPLICATIONS"' "$tmp/fixture-install.sh"
grep -Fq 'then trash ' "$tmp/fixture-install.sh"
installed="$TEST_APPLICATIONS/Notch.app"
ditto Notch.app "$installed"
plutil -replace CFBundleShortVersionString -string 0.0.1 "$installed/Contents/Info.plist"
codesign --force --sign - "$installed"
expect_failure env REJECT_VERSION="$version" sh "$tmp/fixture-install.sh" Notch.app
test "$(cat "$OPEN_LOG")" = "$version"
test "$(plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")" = 0.0.1
codesign --verify --strict "$installed"
: > "$OPEN_LOG"
expect_failure env REJECT_VERSION="$version" TEST_RUNNING_PID=2147483600 sh "$tmp/fixture-install.sh" Notch.app
test "$(tail -n1 "$OPEN_LOG")" = 0.0.1
: > "$OPEN_LOG"
expect_failure env FAIL_OLD_APP_MOVE=yes TEST_RUNNING_PID=2147483600 sh "$tmp/fixture-install.sh" Notch.app
test "$(cat "$OPEN_LOG")" = 0.0.1
sh "$tmp/fixture-install.sh" Notch.app
diff -rq Notch.app "$installed"
codesign --verify --strict "$installed"
test "$(plutil -extract CFBundleShortVersionString raw "$TEST_TRASH/Previous.app/Contents/Info.plist")" = 0.0.1
echo 'PASS installer ignores unrelated processes, restores the prior app and its running state after failed launch, and retries successfully'

# A live app hands over only after the installer holds a verified copy on the target volume.
plutil -replace CFBundleShortVersionString -string 0.0.1 "$installed/Contents/Info.plist"
codesign --force --sign - "$installed"
update_stage="$tmp/app-handoff"
mkdir "$update_stage"
ditto Notch.app "$update_stage/Notch.app"
sleep 60 &
old_pid=$!
sh "$tmp/fixture-install.sh" --update "$update_stage/Notch.app" "$installed" 0.0.1 "$old_pid" "$version" &
installer_pid=$!
for i in $(seq 1 60); do [ ! -f "$update_stage/ready" ] || break; sleep 0.1; done
test -f "$update_stage/ready"
test "$(plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")" = 0.0.1
kill "$old_pid"
wait "$old_pid" || true
wait "$installer_pid"
codesign --verify --deep --strict "$installed"
test "$(plutil -extract CFBundleShortVersionString raw "$installed/Contents/Info.plist")" = "$version"
expect_failure sh "$tmp/fixture-install.sh" --update "$update_stage/Notch.app" "$installed" "$version" "$$" "$version"
echo 'PASS automatic installation waits for the old app to exit and relaunches the verified version'

mkdir "$tmp/directory.dmg"
ln -s "$tmp/directory.dmg" "$tmp/link.dmg"
expect_failure scripts/package-dmg.sh Notch.app "$tmp/directory.dmg"
expect_failure scripts/package-dmg.sh Notch.app "$tmp/link.dmg"
test -z "$(ls -A "$tmp/directory.dmg")"
echo 'PASS packaging rejects a directory or directory link at the download path'

mkdir -p .build/test/Generated.xcworkspace
scripts/rules.sh Notch.app
echo 'PASS ignored build products leave the source checks intact'

assets() { (cd dist && shasum -a 256 Notch*); }
mkdir -p dist
for asset in "Notch-$version.dmg" "Notch-$version.zip" "Notch-$version.sha256" \
             "Notch-$version-notes.md" Notch.dmg Notch.zip; do
    printf 'previous %s\n' "$asset" > "dist/$asset"
done
assets > "$tmp/previous.sha256"
expect_failure env FAIL_IMAGE=yes ./release.sh
assets > "$tmp/after.sha256"
cmp "$tmp/previous.sha256" "$tmp/after.sha256"
expect_failure env FAIL_PROMOTION=yes ./release.sh
assets > "$tmp/after.sha256"
cmp "$tmp/previous.sha256" "$tmp/after.sha256"
CONSUME_BUILD="$tmp/installed-build.app" ./release.sh
test ! -e Notch.app
test -d "$tmp/installed-build.app"
test -s "dist/Notch-$version.zip.sig"
index=dist/Notch-update.json
test "$(plutil -extract tag_name raw "$index")" = "v$version"
test "$(plutil -extract assets.0.name raw "$index")" = "Notch-$version.zip"
test "$(plutil -extract assets.0.size raw "$index")" = "$(stat -f %z "dist/Notch-$version.zip")"
test "$(plutil -extract assets.0.digest raw "$index")" = "sha256:$(shasum -a 256 "dist/Notch-$version.zip" | cut -d ' ' -f1)"
test "$(plutil -extract assets.1.name raw "$index")" = "Notch-$version.zip.sig"
test "$(plutil -extract assets.1.size raw "$index")" = "$(stat -f %z "dist/Notch-$version.zip.sig")"
echo 'PASS public release index names the signed ZIP and matches its size and digest'
cmp "dist/Notch-$version.zip" dist/Notch.zip
cmp "dist/Notch-$version.dmg" dist/Notch.dmg
(cd dist && shasum -c "Notch-$version.sha256")
echo 'PASS failed packages preserve previous downloads, partial publication rolls back and concurrent checkout replacement leaves published archives intact'
