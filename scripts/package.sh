#!/bin/bash
# For the maintainer: signs the last build and makes the two files a release needs.
# Always sign with the same certificate. macOS ties permissions to it, so a new one
# would make everybody allow the calendar, Bluetooth and so on again.
#   TOPNOOK_SIGN="certificate name" scripts/package.sh
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/Build/Products/Release/Topnook.app"
[ -d "$app" ] || { echo "Nothing built. Run scripts/build.sh first."; exit 1; }
cp LICENSE THIRD_PARTY_LICENSES "$app/Contents/Resources/"
# Debug symbols hold the folder names of the Mac that built them.
for binary in "$app/Contents/MacOS/Topnook" "$app"/Contents/XPCServices/*.xpc/Contents/MacOS/*; do strip -S -x "$binary" 2>/dev/null; done
name="${TOPNOOK_SIGN:?Set TOPNOOK_SIGN to the certificate name}"
for item in "$app"/Contents/XPCServices/*.xpc "$app"; do
  codesign --force --sign "$name" --timestamp=none --preserve-metadata=entitlements,identifier "$item" 2>/dev/null
done
codesign --verify --deep --strict "$app"
rm -rf dist && mkdir dist
ditto -c -k --keepParent --norsrc "$app" dist/Topnook.zip
( cd dist && shasum -a 256 Topnook.zip > Topnook.zip.sha256 && cat Topnook.zip.sha256 )
