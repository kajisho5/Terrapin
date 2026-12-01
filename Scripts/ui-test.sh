#!/bin/bash
# 画面を実際に操作するテスト（XCUITest）を実行する。全文は uitest.log に残し、画面には要点だけ出す。
# 画面の見た目を撮るテスト（ScreenshotGallery*）の画像は、終わったあと build/gallery-raw に集める
# （一覧のページにするのは Scripts/build-gallery.py）。
# 引数はそのまま xcodebuild の実行の段（test-without-building）に渡す
# （例: -skip-testing:TerrapinUITests/ScreenshotGalleryMoreUITests）。引数なしなら全部。
# 最初の引数が --build-only のときは、ビルド（build-for-testing）だけを行い、テストは動かさない
# （CI の「アプリのビルドと疎通確認」が、Finder の確認に要る xctestrun を作るのに使う）。
# CI では、テストを組に分けて別々の実行機で動かす（組分けは Scripts/ui-test-groups.py）。
#
# ビルド（build-for-testing）と実行（test-without-building）の 2 段に分ける。`xcodebuild test` は xctestrun を
# 残さないが、build-for-testing は xctestrun（テストの実行の設定）をビルドの置き場所（build/Build/Products）に書く
# （TN2339・xcodebuild.xctestrun(5)）。Finder の確認（Scripts/finder-ui-test.sh）は、その xctestrun を書き換えずに
# 使う。ビルドも実行も 1 回ずつで、`xcodebuild test` と同じ量の仕事になる。
set -uo pipefail
cd "$(dirname "$0")/.."
build_only=no
if [ "${1:-}" = "--build-only" ]; then
  build_only=yes
  shift
  if [ "$#" -gt 0 ]; then
    echo "--build-only にほかの引数は付けられない: $*" >&2
    exit 2
  fi
fi
result_bundle=build/uitest.xcresult
gallery_raw=build/gallery-raw
# 撮った画像は、結果バンドルの添付から取り出す（実行役はサンドボックスの中で動き、書いたファイルは
# 実行役のコンテナの中にしか置けないため。コンテナのフォルダは取り出せなかったときの予備にする）。
rm -rf "$result_bundle" "$gallery_raw"
for folder in "$HOME"/Library/Containers/*/Data/Library/Caches/terrapin-gallery; do
  [ -d "$folder" ] && rm -rf "$folder"
done
rm -f build/Build/Products/*.xctestrun
xcodebuild build-for-testing \
  -project Terrapin.xcodeproj \
  -scheme Terrapin \
  -derivedDataPath build \
  -destination 'platform=macOS' \
  > uitest.log 2>&1
status=$?
if [ "$build_only" = "yes" ]; then
  if [ "$status" -eq 0 ]; then
    echo "== 画面テストのビルド（build-for-testing）ができた。xctestrun:"
    ls -l build/Build/Products/*.xctestrun
  else
    echo "== 画面テストのビルド（build-for-testing）に失敗した（終了コード ${status}）"
    grep -E "error:" uitest.log | sort -u
    tail -n 30 uitest.log
  fi
  exit "$status"
fi
if [ "$status" -eq 0 ]; then
  echo "== xctestrun（build-for-testing が書いたもの）" >> uitest.log
  ls -l build/Build/Products/*.xctestrun >> uitest.log 2>&1
  # 実行は、スキームとビルドの置き場所から（-derivedDataPath build の build/Build/Products にあるテストを使う）。
  # TEST_RUNNER_ を付けた環境変数は、これまでどおり実行役に渡る。
  xcodebuild test-without-building \
    -project Terrapin.xcodeproj \
    -scheme Terrapin \
    -derivedDataPath build \
    -destination 'platform=macOS' \
    -resultBundlePath "$result_bundle" \
    ${1+"$@"} \
    >> uitest.log 2>&1
  status=$?
else
  echo "== 画面テストのビルド（build-for-testing）に失敗した（終了コード ${status}）。テストは動かしていない"
fi
# 失敗の内容と件数は必ず画面に出す（テストが増えても、末尾だけを出す形では失敗の行が流れてしまうため）。
echo "== 失敗したテストと理由"
grep -E "error:|Test Case .* failed" uitest.log | sort -u || echo "（なし）"
echo "== 件数"
# 全体の件数（飛ばしの数を含む）は最後の Executed の行。並べ替えて末尾を取ると、桁の多い全体の行が落ちる。
grep -E "\*\* TEST" uitest.log | sort -u
grep -E "Executed [0-9]+ test" uitest.log | tail -n 1
echo "== 通ったテスト: $(grep -cE "Test Case .* passed" uitest.log) 本"
# 1 本も動かなかったときは失敗にする（-only-testing の名前の書き間違いなどで、何も確かめないまま成功になるのを防ぐ）。
executed="$(grep -E "Executed [0-9]+ test" uitest.log | tail -n 1 | sed -E 's/.*Executed ([0-9]+) test.*/\1/')"
if [ "$status" -eq 0 ] && [ "${executed:-0}" -eq 0 ]; then
  echo "== テストが 1 本も動かなかった（引数: $*）。失敗として扱う"
  status=1
fi
echo "== 飛ばしたテストと理由"
grep -E ": Test skipped - " uitest.log | sed -E 's/^.*-\[([^]]*)\] : Test skipped - /\1: /' | sort -u || echo "（なし）"

# 画面の見た目の画像を集める（結果バンドルの添付と、実行役のコンテナの両方。重なりは build-gallery.py が除く）。
# 集められなくてもテストの結果（終了コード）は変えない。
mkdir -p "$gallery_raw"
if [ -d "$result_bundle" ] && xcrun xcresulttool export attachments \
    --path "$result_bundle" --output-path "$gallery_raw/attachments" > "$gallery_raw/export.log" 2>&1; then
  echo "== 画面の画像（結果バンドルの添付）: $(find "$gallery_raw/attachments" -name '*.png' | wc -l | tr -d ' ') 枚（失敗時の画像を含む）"
else
  echo "== 画面の画像（結果バンドルの添付）: 取り出せなかった（$gallery_raw/export.log）"
fi
for folder in "$HOME"/Library/Containers/*/Data/Library/Caches/terrapin-gallery; do
  [ -d "$folder" ] || continue
  mkdir -p "$gallery_raw/container"
  cp -R "$folder"/. "$gallery_raw/container/" || echo "（${folder} を写せなかった）"
done
echo "== 画面の画像（実行役のコンテナ）: $(find "$gallery_raw" -path '*container*' -name '*.png' | wc -l | tr -d ' ') 枚"
exit "$status"
