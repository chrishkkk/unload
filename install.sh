#!/bin/bash
# Builds Unload, puts it in Applications, and starts it whenever a drive is connected.
set -euo pipefail
cd "$(dirname "$0")"
scripts/build.sh
DEST=/Applications
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
APP="$DEST/Unload.app"
launchctl bootout "gui/$(id -u)/com.chrishkkk.unload.agent" 2>/dev/null || true   # stop the running copy
rm -rf "$APP"
ditto "build/Unload.app" "$APP"
"$APP/Contents/MacOS/Unload" --install-agent
echo "Installed $APP"
open "$APP"            # opens Settings: choose where your clips go
