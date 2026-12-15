#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
    "") name=BarZenArrivalProbe ;;
    --fixture) name=BarZenStatusProbe ;;
    --neighbor) name=BarZenNeighbor ;;
    *) echo "Usage: $0 [--fixture|--neighbor]" >&2; exit 2 ;;
esac
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.thezensuite.BarZen.test.$name</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
swiftc StatusItem.swift -o "$app/Contents/MacOS/$name"
codesign --force --sign - "$app"
"$app/Contents/MacOS/$name" "$@"
