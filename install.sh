#!/bin/bash
# Build SnipToolsMac.app on this Mac, sign it, install it to /Applications and launch it.
#   ./install.sh              release build, install, launch
#   ./install.sh --no-launch  build + install only
#   ./install.sh --debug      debug build
set -euo pipefail

cd "$(dirname "$0")"
APP_NAME="SnipToolsMac"
BUNDLE_ID="app.sniptoolsmac"
CONFIG="release"
LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="debug" ;;
    --no-launch) LAUNCH=0 ;;
  esac
done

SCRATCH="$HOME/Library/Caches/SnipToolsMacBuild"
STAGE="$SCRATCH/stage/$APP_NAME.app"
DEST="/Applications/$APP_NAME.app"

echo "▸ swift build ($CONFIG)"
swift build -c "$CONFIG" --scratch-path "$SCRATCH"
BIN_DIR="$(swift build -c "$CONFIG" --scratch-path "$SCRATCH" --show-bin-path)"

echo "▸ assembling bundle"
rm -rf "$SCRATCH/stage"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$STAGE/Contents/MacOS/$APP_NAME"
cp resources/Info.plist "$STAGE/Contents/Info.plist"
[ -f resources/AppIcon.icns ] && cp resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"

# Sign. Ad-hoc by default: no certificate and no Apple account. macOS then treats each new build
# as a new app, so its Screen Recording (and microphone) permission has to be given again.
# To keep it across rebuilds, sign with a code-signing certificate from your keychain instead:
#   SIGN_IDENTITY="Certificate Name" ./install.sh
if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "▸ signing with \"$SIGN_IDENTITY\""
  codesign --force --timestamp=none --identifier "$BUNDLE_ID" --sign "$SIGN_IDENTITY" "$STAGE"
else
  echo "▸ signing ad-hoc"
  codesign --force --timestamp=none --identifier "$BUNDLE_ID" --sign - "$STAGE"
fi
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
OLD_HASH="$(cdhash "$DEST" || true)"
NEW_HASH="$(cdhash "$STAGE")"

echo "▸ installing to $DEST"
if pgrep -x "$APP_NAME" >/dev/null; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.3; done
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.3
fi
rm -rf "$DEST"
ditto "$STAGE" "$DEST"

# An ad-hoc build that changed can't use the old permission entry, but System Settings would
# still show it switched on. Clear it so macOS simply asks again.
if [ -z "${SIGN_IDENTITY:-}" ] && [ -n "$OLD_HASH" ] && [ "$OLD_HASH" != "$NEW_HASH" ]; then
  tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
  tccutil reset Microphone "$BUNDLE_ID" >/dev/null 2>&1 || true
  defaults delete "$BUNDLE_ID" askedForScreenRecording >/dev/null 2>&1 || true   # so the app asks once more
  echo "▸ new build: macOS will ask for the Screen Recording permission again"
fi

if [ "$LAUNCH" = 1 ]; then
  echo "▸ launching"
  open "$DEST"
fi
echo "✓ done"
