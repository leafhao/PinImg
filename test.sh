#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
export MACOSX_DEPLOYMENT_TARGET=14.0
xcrun swiftc -swift-version 5 -O -whole-module-optimization -D TESTING Sources/*.swift Tests/*.swift -o .build/PinImgTests
.build/PinImgTests --self-test
if [[ "${1:-}" == "--ocr" ]]; then
 .build/PinImg.app/Contents/MacOS/PinImg --ocr-worker < .build/OCR-input.png > .build/OCR.json
 python3 - <<'PY'
import json
data=json.load(open('.build/OCR.json'))
print(data)
text=''.join(line['text'] for line in data)
assert '2026' in text and '截图' in text
PY
fi
