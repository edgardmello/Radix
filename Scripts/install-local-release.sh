#!/bin/bash
# Builds the current checkout as Release and installs it into /Applications.
#
# Release normally requires a "Developer ID Application" certificate. For
# local use we build ad-hoc instead, then deep re-sign the bundle: the
# embedded Sparkle.framework ships with the vendor's Team ID, and dyld
# aborts at launch when a non-platform framework's Team ID differs from the
# main binary's ("different Team IDs" library-validation crash).
set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED=.build/xcode-derived-data
APP="$DERIVED/Build/Products/Release/Sektora.app"

xcodebuild -project Radix.xcodeproj -scheme Radix \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" \
  DEVELOPMENT_TEAM="" PROVISIONING_PROFILE_SPECIFIER="" build

codesign --force --deep --sign - "$APP"

# Stop any running copy (installed or Debug) before replacing the bundle.
pkill -f "Sektora.app/Contents/MacOS/Sektora" 2>/dev/null || true
pkill -f "Radix.app/Contents/MacOS/Radix" 2>/dev/null || true
sleep 1

# Remove the legacy pre-rebrand bundle, then install Sektora.
rm -rf /Applications/Radix.app
rm -rf /Applications/Sektora.app
ditto "$APP" /Applications/Sektora.app
open /Applications/Sektora.app

echo "Installed $(defaults read /Applications/Sektora.app/Contents/Info.plist CFBundleShortVersionString) (build $(defaults read /Applications/Sektora.app/Contents/Info.plist CFBundleVersion))"