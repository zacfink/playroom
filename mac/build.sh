#!/bin/bash
# Builds ~/Applications/Playroom.app: a window around ../index.html (loaded live, so page edits need no rebuild).
# Needs Xcode command line tools + Pillow (icon.py).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HOME/Applications/Playroom.app"; C="$APP/Contents"
rm -rf "$APP"; mkdir -p "$C/MacOS" "$C/Resources"
swiftc -O "$HERE/main.swift" -o "$C/MacOS/Playroom"
python3 "$HERE/icon.py"
T="$(mktemp -d)"; mkdir -p "$T/Playroom.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$HERE/icon.png" --out "$T/Playroom.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$HERE/icon.png" --out "$T/Playroom.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$T/Playroom.iconset" -o "$C/Resources/Playroom.icns"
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
~/Projects/letter-icons/glass/apply.sh Playroom "$APP" keep || true
touch "$APP"; echo "$APP"
