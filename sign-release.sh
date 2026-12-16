#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export LC_ALL=C
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
name="BarZen-$version-arm64.dmg"
test "$(uname -m)" = arm64
(cd dist && shasum -a 256 -c "$name.sha256")
tools=$(dirname "$(find .build/artifacts -name generate_appcast -type f -print -quit)")
bundle=$(plutil -extract CFBundleIdentifier raw Info.plist)
# Keep the existing signing key. Only the generated feed follows the new bundle ID.
account=$(plutil -extract sparkleSigningAccount raw ZenApp.json)
expected=$(plutil -extract SUPublicEDKey raw Info.plist)
test "$("$tools/generate_keys" --account "$account" -p)" = "$expected"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cp "dist/$name" "$stage/"
base="https://github.com/thezensuite/bar-zen/releases/download/v$version"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$base/" "$stage"
grep -Fq "$base/$name" "$stage/appcast.xml"
grep -Fq "<sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>" "$stage/appcast.xml"
grep -q 'sparkle:edSignature=' "$stage/appcast.xml"
signature=$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$stage/appcast.xml")
"$tools/sign_update" --account "$account" --verify "$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$stage/$name" "$signature"
mv "$stage/appcast.xml" dist/appcast.xml
