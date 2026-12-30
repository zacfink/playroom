#!/bin/bash
# Bundles the current Playroom page + shelves into the app (the offline copy), then builds.
#   ./build.sh            simulator build
#   ./build.sh device ID  build for a device and install it (wireless works once the device is paired)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$HERE/.."
python3 - "$ROOT" "$HERE/Playroom/Web" <<'PY'
import json, sys, pathlib
root, web = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
web.mkdir(parents=True, exist_ok=True)
shelves = {f.name.split(".")[0]: json.loads(f.read_text()) for f in sorted((root / "shelves").glob("*.playroom.json"))}
(web / "shelves.json").write_text(json.dumps(shelves))
comp_dir = root / "components"
bundled = {}
if comp_dir.exists():
    for p in sorted(comp_dir.rglob("*.html")):
        if p.is_file() and not any(part.startswith(".") for part in p.relative_to(comp_dir).parts):
            bundled["/".join(p.relative_to(comp_dir).parts)] = p.read_text(encoding="utf-8", errors="replace")
(web / "bundled-components.json").write_text(json.dumps(bundled))
PY
cp "$ROOT/mac/icon-ios.png" "$HERE/Playroom/Assets.xcassets/AppIcon.appiconset/icon.png"
cd "$HERE" && xcodegen generate -q
if [ "${1:-}" = device ]; then
  # the device's own id (not generic iOS) so Xcode adds it to the signing profile
  xcodebuild -project Playroom.xcodeproj -scheme Playroom -destination "id=$2" -derivedDataPath build -allowProvisioningUpdates -allowProvisioningDeviceRegistration build -quiet
  xcrun devicectl device install app --device "$2" build/Build/Products/Debug-iphoneos/Playroom.app
else
  xcodebuild -project Playroom.xcodeproj -scheme Playroom -destination 'generic/platform=iOS Simulator' -derivedDataPath build build -quiet
fi
