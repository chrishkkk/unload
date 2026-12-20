#!/bin/bash
# Builds "build/Unload.app" for Apple silicon and Intel.
# Needs Xcode or Apple's Command Line Tools: xcode-select --install
set -euo pipefail
cd "$(dirname "$0")/.."
A="build/Unload.app"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
rm -rf "$A"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp src/Info.plist "$A/Contents/Info.plist"

# app icon: src/icon/icon-light.png shaped by tools/make_icon.swift
swiftc tools/make_icon.swift -o "$T/make_icon"; "$T/make_icon" src/icon/icon-light.png "$T/icon.png"
mkdir "$T/AppIcon.iconset"
for n in 16 32 128 256 512; do
  sips -z $n $n "$T/icon.png" --out "$T/AppIcon.iconset/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) "$T/icon.png" --out "$T/AppIcon.iconset/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$T/AppIcon.iconset" -o "$A/Contents/Resources/AppIcon.icns"

# the app: one binary for both kinds of Mac
for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos14" src/app/*.swift -o "$T/Unload-$arch"
done
lipo -create "$T"/Unload-* -output "$A/Contents/MacOS/Unload"

# ad-hoc signature with the hardened runtime (no Apple developer account needed)
codesign --force --options runtime --sign - --identifier com.chrishkkk.unload "$A"
echo "Built $A"
