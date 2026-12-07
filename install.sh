#!/bin/bash
# Build SnipToolsMac.app on this Mac (see build.sh), install it to /Applications and launch it.
#   ./install.sh              release build, install, launch
#   ./install.sh --no-launch  build + install only
#   ./install.sh --debug      debug build
set -euo pipefail

cd "$(dirname "$0")"
APP_NAME="SnipToolsMac"
BUNDLE_ID="app.sniptoolsmac"
MODE=""
LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --debug) MODE="--debug" ;;
    --no-launch) LAUNCH=0 ;;
  esac
done

STAGE="$HOME/Library/Caches/SnipToolsMacBuild/stage"
DEST="/Applications/$APP_NAME.app"

# Homebrew keeps its own copy and updates it itself. Two copies would share one app id.
if command -v brew >/dev/null && brew list --formula sniptoolsmac >/dev/null 2>&1; then
  echo "SnipToolsMac is installed with Homebrew. Update it with: brew upgrade sniptoolsmac" >&2
  echo "To use ./install.sh instead, run 'brew uninstall sniptoolsmac' first." >&2
  exit 1
fi

./build.sh $MODE "$STAGE"

echo "▸ installing to $DEST"
if pgrep -x "$APP_NAME" >/dev/null; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.3; done
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.3
fi
rm -rf "$DEST"
ditto "$STAGE/$APP_NAME.app" "$DEST"

if [ "$LAUNCH" = 1 ]; then
  echo "▸ launching"
  open "$DEST"
fi
echo "✓ done"
