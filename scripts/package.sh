#!/bin/bash
# Packs build/Unload.app into build/Unload-<version>.dmg, ready to attach to a GitHub release.
# Run scripts/build.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
A="build/Unload.app"
[ -d "$A" ] || { echo "Build the app first: make build"; exit 1; }
V=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$A/Contents/Info.plist")
OUT="build/Unload-$V.dmg"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ditto "$A" "$T/Unload.app"
ln -s /Applications "$T/Applications"          # drag the app onto this to install it
rm -f "$OUT"
hdiutil create -quiet -volname "Unload" -srcfolder "$T" -fs HFS+ -format UDZO "$OUT"
echo "Packed $OUT"
