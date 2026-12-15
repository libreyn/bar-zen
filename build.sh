#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export LC_ALL=C
swift build -c release
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/image/BarZen.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
cp "$(swift build -c release --show-bin-path)/BarZen" "$app/Contents/MacOS/"
sparkle=$(find .build/artifacts -type d -name Sparkle.xcframework -print -quit)
test -n "$sparkle"
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/macos-arm64_x86_64/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$(dirname "$sparkle")/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
install -m 0644 .build/checkouts/zen-kit/LICENSE "$app/Contents/Resources/ZenKit-LICENSE.txt"
install -m 0644 LICENSE "$app/Contents/Resources/LICENSE.txt"
install -m 0644 NOTICE "$app/Contents/Resources/NOTICE.txt"
cp Info.plist "$app/Contents/"
icons="$stage/AppIcon.iconset"
mkdir -p "$icons" "$app/Contents/Resources"
for side in 16 32 128 256 512; do
    sips -z "$side" "$side" Resources/AppIcon.png --out "$icons/icon_${side}x${side}.png" >/dev/null
    sips -z "$((side*2))" "$((side*2))" Resources/AppIcon.png --out "$icons/icon_${side}x${side}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarTemplate*.png "$app/Contents/Resources/"
xattr -cr "$app"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$stage/image/Applications"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="BarZen-$version-$(uname -m).dmg"
hdiutil create -quiet -volname BarZen -srcfolder "$stage/image" -format UDZO "$stage/$name"
hdiutil verify -quiet "$stage/$name"
mv "$stage/$name" dist/
if [[ -e dist/BarZen.app ]]; then mv dist/BarZen.app "$stage/old.app"; fi
mv "$app" dist/
(cd dist && shasum -a 256 "$name" > "$name.sha256")
