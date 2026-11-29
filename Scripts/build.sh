#!/bin/bash
# アプリと Finder 拡張をビルドする（成果物は build/Build/Products/ 以下）。
set -uo pipefail
cd "$(dirname "$0")/.."
CONFIGURATION="${1:-Debug}"
xcodebuild build \
  -project Terrapin.xcodeproj \
  -scheme Terrapin \
  -configuration "$CONFIGURATION" \
  -derivedDataPath build \
  -destination 'platform=macOS' \
  > build.log 2>&1
status=$?
# 全文は build.log に残し、画面には要点だけ出す。
grep -E "error:|warning:|\*\* BUILD" build.log | sort -u | tail -n 200
exit "$status"
