#!/bin/bash
# Removes SnipToolsMac and everything it keeps on this Mac, whether ./install.sh or Homebrew put it
# there. Recordings in ~/Movies/SnipToolsMac stay.
#   ./uninstall.sh   (Homebrew installs it as sniptoolsmac-uninstall)
set -u
APP="/Applications/SnipToolsMac.app"   # ./install.sh's copy, or a link to Homebrew's
ID="app.sniptoolsmac"
BREW_APP=""
command -v brew >/dev/null && BREW_APP="$(brew --prefix)/opt/sniptoolsmac/SnipToolsMac.app"

# Only the app itself can remove its login item, so it's asked to, then it quits.
if [ -e "$APP" ] || [ -d "$BREW_APP" ]; then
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

# Homebrew's copy goes last: this script may be Homebrew's own copy of it.
if [ -d "$BREW_APP" ]; then
  echo "▸ brew uninstall sniptoolsmac"
  exec brew uninstall sniptoolsmac
fi
echo "✓ SnipToolsMac is removed"
