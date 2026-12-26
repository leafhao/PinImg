#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET
MACOSX_DEPLOYMENT_TARGET=$(/usr/libexec/PlistBuddy -c Print:LSMinimumSystemVersion Resources/Info.plist)
build="${BUILD_DIR:-.build}"
app="$build/PinImg.app"
out=$app/Contents
mkdir -p "$out"/{MacOS,Resources} "$build/PinImg.iconset"
cp Resources/Info.plist "$out/"
if [[ ! -f "$out/Resources/PinImg.icns" || Scripts/Icon.swift -nt "$out/Resources/PinImg.icns" ]]; then
  xcrun swift Scripts/Icon.swift "$build/PinImg.iconset"
  iconutil -c icns "$build/PinImg.iconset" -o "$out/Resources/PinImg.icns"
fi
flags=(-swift-version 5 -O -whole-module-optimization)
bin="$out/MacOS/PinImg"
case "${1:-}" in
  --universal)
    for cpu in arm64 x86_64; do
      xcrun swiftc "${flags[@]}" -target "$cpu-apple-macosx$MACOSX_DEPLOYMENT_TARGET" \
        Sources/*.swift -o "$build/PinImg-$cpu"
    done
    xcrun lipo -create "$build/PinImg-arm64" "$build/PinImg-x86_64" -output "$bin"
    for cpu in arm64 x86_64; do
      xcrun lipo -archs "$bin" | tr ' ' '\n' | grep -qx "$cpu"
    done
    ;;
  "") xcrun swiftc "${flags[@]}" Sources/*.swift -o "$bin" ;;
  *) echo "Usage: ./build.sh [--universal]" >&2; exit 2 ;;
esac
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict --all-architectures "$app"
echo "$PWD/$app"
