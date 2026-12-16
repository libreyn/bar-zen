#!/bin/bash
# Only this step receives the product's existing Sparkle private key.
set -euo pipefail
umask 077
export LC_ALL=C
: "${SPARKLE_PRIVATE_KEY:?}" "${RUNNER_TEMP:?}"
tools="$RUNNER_TEMP/sparkle/bin"
key=$(mktemp "$RUNNER_TEMP/sparkle-key.XXXXXXXX")
trap 'rm -f "$key"' EXIT
printf '%s' "$SPARKLE_PRIVATE_KEY" > "$key"
unset SPARKLE_PRIVATE_KEY
out="$RUNNER_TEMP/final"
name=$(python3 -B ci/delivery.py filename)
version=$(plutil -extract CFBundleShortVersionString raw "$RUNNER_TEMP/image/$(plutil -extract product raw ZenApp.json).app/Contents/Info.plist")
repo=$(plutil -extract repository raw ZenApp.json)
"$tools/generate_appcast" --ed-key-file "$key" \
    --download-url-prefix "https://github.com/$repo/releases/download/v$version/" "$out"
test -s "$out/appcast-v2.xml"
cp ci/legacy.xml "$out/appcast.xml"
(cd "$out" && shasum -a 256 "$name" > "$name.sha256")
"$RUNNER_TEMP/verify" Info.plist "$out/appcast-v2.xml" "$out/$name"
python3 -B ci/delivery.py verify
