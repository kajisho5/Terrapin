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
# 失敗の内容と件数は必ず画面に出す（テストが増えても、末尾だけを出す形では失敗の行が流れてしまうため）。
echo "== 失敗したテストと理由"
grep -E "error:|Test Case .* failed" uitest.log | sort -u || echo "（なし）"
echo "== 件数"
grep -E "Executed [0-9]+ test|\*\* TEST" uitest.log | sort -u | tail -n 6
echo "== 通ったテスト: $(grep -cE "Test Case .* passed" uitest.log) 本"
exit "$status"
