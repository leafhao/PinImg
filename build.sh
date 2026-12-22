#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
app=.build/PinImg.app
out=$app/Contents
mkdir -p "$out"/{MacOS,Resources} .build/PinImg.iconset
cp Resources/Info.plist "$out/"
if [[ ! -f "$out/Resources/PinImg.icns" || Scripts/Icon.swift -nt "$out/Resources/PinImg.icns" ]]; then
  xcrun swift Scripts/Icon.swift .build/PinImg.iconset
  iconutil -c icns .build/PinImg.iconset -o "$out/Resources/PinImg.icns"
fi
xcrun swiftc -swift-version 5 -O -whole-module-optimization Sources/*.swift -o "$out/MacOS/PinImg"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"
echo "$PWD/$app"
