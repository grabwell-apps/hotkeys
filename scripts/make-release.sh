#!/bin/zsh
# Packages a built app for installing without the source: build/release/<APP_NAME with dashes>-<VERSION>.dmg (the app and a link
# to Applications), INSTALL.txt and SHA256SUMS.txt. Run ./scripts/build-app.sh first. Publishing is a separate, manual step.
set -euo pipefail
cd "$(dirname "$0")/.."
source "${APP_ENV:-./app.env}"
APP="build/$APP_NAME.app"
[ -d "$APP" ] || { echo "No $APP: run ./scripts/build-app.sh first" >&2; exit 1; }
BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[ "$BUILT" = "$VERSION" ] || { echo "$APP is version $BUILT, app.env says $VERSION: rebuild first" >&2; exit 1; }
[ -x "$APP/Contents/Resources/bin/${CLI_NAME:-grabwell-hotkeys}" ] || { echo "The command-line tool is missing from $APP: rebuild" >&2; exit 1; }
codesign --verify --deep "$APP"

OUT=build/release
# Dashes, not spaces: GitHub turns spaces in uploaded file names into dots, which would break SHA256SUMS.txt.
NAME="${APP_NAME// /-}-$VERSION"
rm -rf "$OUT"; mkdir -p "$OUT"

# Install notes, shipped in the disk image and next to it.
cat > "$OUT/INSTALL.txt" <<NOTES
$APP_NAME $VERSION: installing

1. Open $NAME.dmg and drag $APP_NAME to Applications.
2. The app is not signed by an Apple Developer ID, so the first time macOS refuses to open it. Either:
   - open it once, then System Settings › Privacy & Security › "Open Anyway"; or
   - in Terminal: xattr -dr com.apple.quarantine "/Applications/$APP_NAME.app"
3. Allow $APP_NAME under System Settings › Privacy & Security › Accessibility when it asks: without it the app can't
   see your shortcuts. The welcome window opens the right page and closes by itself once it's allowed.
   On a standard (non-admin) account, copying to Applications, "Open Anyway" and the Accessibility switch each ask
   for an administrator's name and password. Without one, drag the app to Applications inside your home folder
   (~/Applications) and use the xattr line above with that path; the Accessibility switch still needs an admin.
4. Updating from an older copy? macOS may keep the old copy's permission: if hotkeys don't work, use
   Settings › Status › Reset Permissions & Restart, then allow it again.
5. Command line (optional): Settings › App & Updates › Install Command-Line Tool puts ${CLI_NAME:-grabwell-hotkeys} in ~/bin.

Uninstalling: quit the app, move it to the Bin, and delete ~/Library/Application Support/$APP_NAME to remove your
settings (Help › Uninstalling has the full list).

Everything stays on this Mac. Keys are only matched against your hotkeys, never stored or sent. The app goes online
only to check for updates when you ask (automatic checks are off unless you turn them on), or when one of your own
hotkeys does.
Requires macOS 14 or later, built for $(uname -m).
NOTES

# Disk image: the app (copied with ditto so signatures and attributes stay intact), Applications, the notes.
STAGE=$(mktemp -d "/tmp/${APP_NAME// /-}-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
cp "$OUT/INSTALL.txt" "$STAGE/INSTALL.txt"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
  "$OUT/$NAME.dmg"
hdiutil verify -quiet "$OUT/$NAME.dmg"

(cd "$OUT" && shasum -a 256 "$NAME.dmg" INSTALL.txt > SHA256SUMS.txt)
echo "$OUT/$NAME.dmg"
