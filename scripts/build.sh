#!/bin/bash
# Builds Topnook from source. Needs Xcode. The app ends up in build/Build/Products/Release.
# Signed without a developer account, so hardened runtime is off: with it on, macOS
# refuses the bundled frameworks because their team IDs differ.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release \
  -derivedDataPath build -destination 'platform=macOS,arch=arm64' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= ENABLE_HARDENED_RUNTIME=NO \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  build > build-log.txt 2>&1
code=$?
grep -E "^/.*error:|BUILD (SUCCEEDED|FAILED)" build-log.txt | sort -u
exit $code
