#!/bin/sh
# Builds Foxbrush.app into the folder given as $1 (default: ./build).
set -e
cd "$(dirname "$0")"
app="${1:-build}/Foxbrush.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns assets/menubar.png "$app/Contents/Resources/"
swiftc -O Sources/*.swift -o "$app/Contents/MacOS/foxbrush"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
