#!/bin/bash
# Builds ~/Applications/Playroom.app: a window around ../index.html (loaded live, so page edits need no rebuild).
# Needs Xcode command line tools.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Playroom.app"; C="$APP/Contents"
rm -rf "$APP"; mkdir -p "$C/MacOS" "$C/Resources"
swiftc -O "$HERE/main.swift" -o "$C/MacOS/Playroom"
cp "$HERE/Playroom.icns" "$C/Resources/"
cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Playroom</string>
  <key>CFBundleIdentifier</key><string>dev.zac.playroom</string>
  <key>CFBundleExecutable</key><string>Playroom</string>
  <key>CFBundleIconFile</key><string>Playroom</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
~/Projects/letter-icons/glass/apply.sh Playroom "$APP" keep 2>/dev/null || true  # my layered icon, if this Mac has it
touch "$APP"; echo "$APP"
