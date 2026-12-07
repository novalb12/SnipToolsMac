#!/bin/bash
# Builds SnipToolsMac.app and signs it ad hoc (no certificate, no Apple account).
# ./install.sh and the Homebrew formula both build with it.
#   ./build.sh <folder>                     release build into <folder>/SnipToolsMac.app
#   ./build.sh --debug <folder>             debug build
#   ./build.sh --disable-sandbox <folder>   when the build already runs in a sandbox (Homebrew)
set -euo pipefail

cd "$(dirname "$0")"
APP_NAME="SnipToolsMac"
BUNDLE_ID="app.sniptoolsmac"
CONFIG="release"
SANDBOX=""
OUT=""
for arg in "$@"; do
  case "$arg" in
    --debug) CONFIG="debug" ;;
    --disable-sandbox) SANDBOX="--disable-sandbox" ;;
    *) OUT="$arg" ;;
  esac
done
[ -n "$OUT" ] || { echo "usage: ./build.sh [--debug] [--disable-sandbox] <folder>" >&2; exit 2; }

SCRATCH="$HOME/Library/Caches/SnipToolsMacBuild"
APP="$OUT/$APP_NAME.app"

echo "▸ swift build ($CONFIG)"
swift build -c "$CONFIG" --scratch-path "$SCRATCH" $SANDBOX
BIN_DIR="$(swift build -c "$CONFIG" --scratch-path "$SCRATCH" $SANDBOX --show-bin-path)"

echo "▸ assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp resources/Info.plist "$APP/Contents/Info.plist"
cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad hoc, macOS treats each new build as a new app: its Screen Recording (and microphone)
# permission is given again. The app clears the old one on its first run (Permissions.forgetOldBuild).
echo "▸ signing ad hoc"
codesign --force --timestamp=none --identifier "$BUNDLE_ID" --sign - "$APP"
