#!/bin/zsh
# Builds Grabwell Hotkeys and wraps it in a .app in ./build. Every name and identifier comes from app.env.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG=${1:-release}
source "${APP_ENV:-./app.env}"

# At most BUILD_JOBS compilers at once (default 2), at low priority, so the build doesn't take over the Mac.
JOBS="${BUILD_JOBS:-2}"
nice -n 15 swift build -c "$CONFIG" -j "$JOBS"
BIN_DIR="$(swift build -c "$CONFIG" -j "$JOBS" --show-bin-path)"
APP="build/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacApp" "$APP/Contents/MacOS/$EXECUTABLE_NAME"
# The command-line tool and the AppleScript dictionary (M15).
mkdir -p "$APP/Contents/Resources/bin"
cp "$BIN_DIR/CLITool" "$APP/Contents/Resources/bin/${CLI_NAME:-grabwell-hotkeys}"
cp Packaging/GrabwellHotkeys.sdef "$APP/Contents/Resources/"

if [ ! -f Packaging/AppIcon.icns ]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o Packaging/AppIcon.icns
  rm -rf build/AppIcon.iconset
fi
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [ -d Packaging/Localizations ]; then
  for lp in Packaging/Localizations/*.lproj; do cp -R "$lp" "$APP/Contents/Resources/"; done
fi

xml() { print -r -- "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleDisplayName</key><string>$(xml "$APP_NAME")</string>
  <key>CFBundleIdentifier</key><string>$(xml "$BUNDLE_ID")</string>
  <key>CFBundleExecutable</key><string>$(xml "$EXECUTABLE_NAME")</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleShortVersionString</key><string>$(xml "$VERSION")</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHumanReadableCopyright</key><string>$(xml "${COPYRIGHT:-}")</string>
  <key>NSAppleEventsUsageDescription</key><string>Your hotkeys can control other apps (choose menu items, run scripts) when you ask them to.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Hotkeys can run when a Bluetooth device connects or disconnects, if you set one up to.</string>
  <key>UTExportedTypeDeclarations</key>
  <array><dict><key>UTTypeIdentifier</key><string>com.grabwell.hotkeys.macro</string>
    <key>UTTypeDescription</key><string>Grabwell Hotkeys recording</string>
    <key>UTTypeConformsTo</key><array><string>public.json</string></array>
    <key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>ghmacro</string></array></dict></dict></array>
  <key>CFBundleDocumentTypes</key>
  <array><dict><key>CFBundleTypeName</key><string>Grabwell Hotkeys recording</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSItemContentTypes</key><array><string>com.grabwell.hotkeys.macro</string></array></dict></array>
  <key>NSServices</key>
  <array><dict><key>NSMenuItem</key><dict><key>default</key><string>Run a Grabwell Hotkey on the Selection</string></dict>
    <key>NSMessage</key><string>runOnSelection</string>
    <key>NSPortName</key><string>$(xml "$APP_NAME")</string>
    <key>NSSendTypes</key><array><string>NSStringPboardType</string><string>public.utf8-plain-text</string><string>NSFilenamesPboardType</string><string>public.file-url</string></array></dict></array>
  <key>AppHomePage</key><string>$(xml "${HOME_URL:-}")</string>
  <key>UpdateFeedURL</key><string>$(xml "${UPDATE_URL:-}")</string>
  <key>FeedbackURL</key><string>$(xml "${FEEDBACK_URL:-}")</string>
  <key>NSAppleScriptEnabled</key><true/>
  <key>OSAScriptingDefinition</key><string>GrabwellHotkeys.sdef</string>
  <key>CFBundleURLTypes</key>
  <array><dict><key>CFBundleURLName</key><string>$(xml "$BUNDLE_ID")</string>
    <key>CFBundleURLSchemes</key><array><string>grabwell-hotkeys</string></array></dict></array>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null

# Signing: our self-signed "Grabwell Utilities" certificate when this Mac has it (the app keeps its Accessibility
# permission across updates), otherwise ad hoc. Setup and backup: ~/.grabwell-signing/README.txt.
SIGN_DIR="${GRABWELL_SIGNING_DIR:-$HOME/.grabwell-signing}"
SIGN_KC="$HOME/Library/Keychains/grabwell-signing.keychain-db"
if [ -f "$SIGN_DIR/keychain-password.txt" ] && [ -f "$SIGN_KC" ]; then
  security unlock-keychain -p "$(cat "$SIGN_DIR/keychain-password.txt")" "$SIGN_KC"
  SIGN_ARGS=(--keychain "$SIGN_KC" --sign "Grabwell Utilities")
else
  SIGN_ARGS=(--sign -)
fi
# Debug symbols and local symbol names stay out of what ships (they carry build paths).
strip -S -x "$APP/Contents/MacOS/$EXECUTABLE_NAME" "$APP/Contents/Resources/bin/${CLI_NAME:-grabwell-hotkeys}"
codesign --force "${SIGN_ARGS[@]}" "$APP/Contents/Resources/bin/${CLI_NAME:-grabwell-hotkeys}" >/dev/null
codesign --force "${SIGN_ARGS[@]}" "$APP" >/dev/null
echo "built $APP"
