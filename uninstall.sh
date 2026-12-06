#!/bin/bash
# Removes SnipToolsMac and everything it keeps on this Mac. Recordings in ~/Movies/SnipToolsMac stay.
#   ./uninstall.sh
set -u
APP="/Applications/SnipToolsMac.app"
ID="app.sniptoolsmac"

# Only the app itself can remove its login item, so it's asked to, then it quits.
if [ -d "$APP" ]; then
  echo "▸ turning off Open at login"
  open -g "sniptoolsmac://uninstall"
  sleep 1
  for _ in $(seq 1 40); do pgrep -x SnipToolsMac >/dev/null || break; sleep 0.25; done
  pkill -x SnipToolsMac 2>/dev/null
fi

# tccutil finds the app by its bundle id only while it is still installed, so this comes before removing it.
echo "▸ removing its permissions"
tccutil reset All "$ID" >/dev/null 2>&1 || true

echo "▸ removing the app, its settings, log, caches and build cache"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null
rm -rf "$APP" "$HOME/Library/Logs/SnipToolsMac" "$HOME/Library/Caches/$ID" "$HOME/Library/Caches/SnipToolsMacBuild" \
       "${TMPDIR:-/tmp}/SnipToolsMac"
defaults delete "$ID" 2>/dev/null; rm -f "$HOME/Library/Preferences/$ID.plist"
rmdir "$HOME/Movies/SnipToolsMac" 2>/dev/null   # only when empty: recordings are kept
echo "✓ SnipToolsMac is removed"
