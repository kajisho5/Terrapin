#!/bin/bash
# アプリと Finder 拡張をビルドする（成果物は build/Build/Products/ 以下）。
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION="${1:-Debug}"
xcodebuild build \
  -project Terrapin.xcodeproj \
  -scheme Terrapin \
  -configuration "$CONFIGURATION" \
  -derivedDataPath build \
  -destination 'platform=macOS' \
  | tee build.log | grep -E "error|warning: |BUILD|Signing|CodeSign " || true
test "${PIPESTATUS[0]}" -eq 0
