#!/bin/bash
# 画面を実際に操作するテスト（XCUITest）を実行する。全文は uitest.log に残し、画面には要点だけ出す。
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild test \
  -project Terrapin.xcodeproj \
  -scheme Terrapin \
  -derivedDataPath build \
  -destination 'platform=macOS' \
  > uitest.log 2>&1
status=$?
grep -E "Test Case|error:|\*\* TEST|Executed [0-9]+ test" uitest.log | sort -u | tail -n 80
exit "$status"
