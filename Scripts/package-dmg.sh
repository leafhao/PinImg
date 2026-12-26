#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
work=$(mktemp -d .build/dmg.XXXXXXXX)
mount="$PWD/$work/mounted"
cleanup() {
  if [[ -d "$mount/PinImg.app" ]]; then
    hdiutil detach "$mount" -quiet || return
  fi
  rm -rf "$work"
}
trap cleanup EXIT
name=PinImg-Universal.dmg
BUILD_DIR="$work" ./build.sh --universal
mkdir "$work/volume" "$mount"
ditto --noextattr --noqtn "$work/PinImg.app" "$work/volume/PinImg.app"
ln -s /Applications "$work/volume/Applications"
hdiutil create -quiet -fs HFS+ -format UDZO -volname PinImg \
  -srcfolder "$work/volume" "$work/$name"
hdiutil verify -quiet "$work/$name"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/$name"
app="$mount/PinImg.app"
test "$(readlink "$mount/Applications")" = /Applications
cmp Resources/Info.plist "$app/Contents/Info.plist"
codesign --verify --deep --strict --all-architectures "$app"
cmp "$work/PinImg.app/Contents/MacOS/PinImg" "$app/Contents/MacOS/PinImg"
xcrun lipo -archs "$app/Contents/MacOS/PinImg"
# Exercise the native slice of the packaged app without starting the menu bar or capturing the screen.
"$app/Contents/MacOS/PinImg" --ocr-worker < Tests/ocr-sample.png > "$work/ocr.json"
python3 - "$work/ocr.json" <<'PYTHON'
import json, sys
with open(sys.argv[1]) as f:
    text = "".join(line["text"] for line in json.load(f))
print("Native OCR:", text)
if "截图" not in text or "2026" not in text:
    sys.exit("Unexpected OCR result")
PYTHON
hdiutil detach "$mount" -quiet
(cd "$work" && shasum -a 256 "$name" > "$name.sha256")
mv "$work/$name" "$work/$name.sha256" .build/
(cd .build && shasum -a 256 -c "$name.sha256")
