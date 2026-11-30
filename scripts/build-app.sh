#!/bin/bash
# Builds dist/Ambilight.app (release, Apple silicon). Usage: scripts/build-app.sh [--install]
#
# Signing: uses the first "Apple Development" identity in the keychain if there is one, so the
# Screen Recording permission survives rebuilds; otherwise ad-hoc. Override with CODESIGN_IDENTITY.
set -euo pipefail
cd "$(dirname "$0")/.."
# SwiftPM stamps the deployment target (14.0) as the SDK version, which makes macOS 26 run the app in
# compatibility mode with pre-Liquid Glass controls. Record the real SDK version instead.
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
swift build -c release --arch arm64 -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$SDK_VERSION"
APP=dist/Ambilight.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Ambilight" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${IDENTITY:-ad-hoc})"
(cd dist && rm -f Ambilight.zip && ditto -c -k --keepParent Ambilight.app Ambilight.zip)
if [ "${1:-}" = "--install" ]; then
  pkill -x Ambilight || true
  rm -rf /Applications/Ambilight.app
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Ambilight.app"
fi
