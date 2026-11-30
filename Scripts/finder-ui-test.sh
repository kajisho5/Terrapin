#!/bin/bash
# Finder の上での実際の表示と操作を確かめる: ショートカットメニューの項目、メニューから Commit 画面が開くこと、
# ブランチの切り替えがメニューに出ること、ツールバーの Terrapin の項目、バッジの表示（画面キャプチャの画素）。
#
# 使い方: Scripts/finder-ui-test.sh [結果の出力先]
# 前提（同じ実行機で先に済んでいること）:
# - Scripts/smoke-test.sh: アプリの導入・常駐の登録・Finder 拡張の有効化・監視フォルダの設定と、
#   確認用のリポジトリ（~/terrapin-smoke/finder-shop）とリポジトリではないフォルダ（~/terrapin-smoke/finder-outside）
# - Scripts/ui-test.sh: 画面テストのビルド（ここでは test-without-building で FinderIntegrationUITests を 1 本ずつ動かす）
#
# 画面テストの実行役はサンドボックスの中で動き、監視フォルダに書けない。そのため、ブランチの切り替えやコミットは
# このスクリプトが合間に行い、テストは読む・操作するだけにする。Finder の窓の用意（リスト表示・位置）は osascript で行う
# （GitHub の macOS の実行機には、osascript と bash に Finder・System Events を操作する許可が入っている）。
# 判定があいまいなものは合否にせず INFO として残す。失敗は FAIL として数える。
#
# 常駐（Host）は ~/Applications/Terrapin.app から launchd が起動している。テストの中の
# XCUIApplication(bundleIdentifier: "com.seventh-well.terrapin") は、bundle ID がテストの対象のアプリ（xctestrun の
# UITargetApp*）と同じなので「Target Application」として扱われ、動いている常駐を見ない（未起動 = 状態 1 の扱い）。
# UITargetAppPath が既定のビルドの場所のとき（実行 46342270457）も、導入先に書き換えたとき（実行 46348467019）も
# 同じで、Commit 画面は開いていた（常駐のログと添付の画面キャプチャ）のに見つけられなかった。一方、テストが起動して
# いない Finder（「Application 'com.apple.finder'」）は見えている。そこで、画面テストのビルドが作った xctestrun を写して
# TerrapinUITests からテストの対象のアプリの指定を取り除き、Terrapin を Finder と同じ扱いにして動かす（prepare_xctestrun）。
# FinderIntegrationUITests はテストの対象のアプリを使わない（XCUIApplication() を作らない）。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

OUT="${1:-finder-output}"
ID="com.seventh-well.terrapin"
EXT_ID="$ID.findersync"
APP="$HOME/Applications/Terrapin.app"
BIN="$APP/Contents/MacOS/Terrapin"
WATCHED="$HOME/terrapin-smoke"
REPO="$WATCHED/finder-shop"
OUTSIDE="$WATCHED/finder-outside"
SWITCHED_BRANCH="feature/finder-check"
START="$(date '+%Y-%m-%d %H:%M:%S')"
# バッジの色の画素がこれより少なければ「出ている」とは言わない（倍率 1 の画面での数。倍率の 2 乗を掛けて使う）。
# 実行 46321243887（1024x768・倍率 1・リスト表示）では、バッジは 1 つ 8x8 画素ほどで、色が合う画素は
# 橙 18・緑 14・青 8。窓の中のほかの場所に、橙・緑・青の画素は 0 だった。
BADGE_MIN_PIXELS_1X=6
# 追加のバッジ（青）は、描かれた色の半分（1470f6 前後）が見本の色（2f81f7）から R で 27 ずれ、許す差（28）の境目にある。
# そこで、境目に頼らない下限として、見本とほぼ同じ色（各色の差 1 以下）の画素の数を使う。実行 46321243887 と
# 46336023929 の badges-before.png では、青に近い画素（差 60 以内）は窓の中でバッジ 1 つの 6x6 画素の範囲にしか無く、
# 見本とほぼ同じ色が 4・境目の色が 4（数えて 8）で、2 回とも画素の位置まで同じだった。コミット後の画像では 0。
ADDED_MIN_PIXELS_1X=4
# 画面テストのビルド（Scripts/ui-test.sh の build-for-testing）が作る xctestrun の場所と、テストの対象のアプリの指定を取り除いた写し。
# build-for-testing は xctestrun をビルドの置き場所（-derivedDataPath build の build/Build/Products）に書く。
# 名前（スキーム名・SDK・アーキテクチャなどを含む）の決まりは公式の資料に書かれていないので、拡張子で探す。
# __TESTROOT__ は xctestrun のあるフォルダを指すので、写しも同じフォルダに置く（XCTESTRUN は見つけたあとで決める）。
PRODUCTS="build/Build/Products"
XCTESTRUN_NAME="terrapin-finder-ui-test.xctestrun"
XCTESTRUN=""
PLISTBUDDY="/usr/libexec/PlistBuddy"

mkdir -p "$OUT"
SUMMARY="$OUT/summary.txt"
CMDLOG="$OUT/commands.log"
: > "$SUMMARY"
: > "$CMDLOG"
failures=0

record() { # record <PASS|FAIL|INFO> <説明>
  echo "$1  $2" | tee -a "$SUMMARY"
  if [ "$1" = "FAIL" ]; then failures=$((failures + 1)); fi
}
show_log() { # このスクリプトを始めてからの、アプリと拡張のログ
  log show --start "$START" --info --debug --predicate "subsystem == \"$ID\"" 2>/dev/null
}
count_log() { # count_log <探す文字列>
  show_log | grep -cF "$1" || true
}
wait_for_log_after() { # wait_for_log_after <秒> <探す文字列> <それまでの件数>
  local i=0
  while [ "$i" -lt "$1" ]; do
    if [ "$(count_log "$2")" -gt "$3" ]; then return 0; fi
    sleep 3; i=$((i + 3))
  done
  return 1
}
finish() {
  show_log > "$OUT/terrapin.log"
  echo
  echo "===== 結果（Finder） ====="
  cat "$SUMMARY"
  echo "失敗: $failures 件"
  exit "$failures"
}

# Finder の窓を 1 つだけにして、フォルダをリスト表示・決まった位置で開く。
open_finder_window() { # open_finder_window <フォルダ>
  osascript -e 'tell application "Finder" to close every window' >> "$CMDLOG" 2>&1
  open "$1" >> "$CMDLOG" 2>&1
  sleep 3
  if osascript >> "$CMDLOG" 2>&1 <<'APPLESCRIPT'
tell application "Finder"
  activate
  set w to front window
  set toolbar visible of w to true
  set current view of w to list view
  set bounds of w to {80, 80, 980, 640}
  set selection to {}
end tell
APPLESCRIPT
  then
    return 0
  fi
  record FAIL "Finder の窓をリスト表示・決まった位置にする（osascript）: $(basename "$1")"
  return 1
}

# 画面テストのビルドが作った xctestrun を写し、TerrapinUITests から「テストの対象のアプリ」の指定（UITargetApp* の
# キー）を取り除く（理由は先頭の説明）。xctestrun には形式が 2 つある（1: 最上位にテストの対象ごとの辞書、
# 2: TestConfigurations の中の TestTargets の配列。形式 2 は __xctestrun_metadata__ の FormatVersion が 2）。
# 元と写しの中身は $OUT/xctestrun に残す（失敗したときの手がかり）。
prepare_xctestrun() {
  local source changed=0 c t name
  mkdir -p "$OUT/xctestrun"
  # 写しそのものは除き、いちばん新しいものを使う。
  source="$(ls -t "$PRODUCTS"/*.xctestrun 2>/dev/null | grep -vF "$XCTESTRUN_NAME" | head -n 1)"
  if [ -z "$source" ]; then
    {
      echo "xctestrun が $PRODUCTS に無い。探した場所の中身:"
      for folder in build build/Build "$PRODUCTS" "$PRODUCTS/Debug"; do
        echo "--- ls -la ${folder}"
        ls -la "$folder" 2>&1
      done
      echo "--- build の下の xctestrun（深さ 6 まで）"
      find build -maxdepth 6 -name '*.xctestrun' 2>&1
    } >> "$CMDLOG"
    return 1
  fi
  XCTESTRUN="$(dirname "$source")/$XCTESTRUN_NAME"
  echo "xctestrun: $source -> $XCTESTRUN" >> "$CMDLOG"
  cp "$source" "$OUT/xctestrun/original.xctestrun" >> "$CMDLOG" 2>&1
  plutil -p "$source" > "$OUT/xctestrun/original.txt" 2>&1
  cp "$source" "$XCTESTRUN" || return 1
  echo "FormatVersion: $("$PLISTBUDDY" -c "Print :__xctestrun_metadata__:FormatVersion" "$XCTESTRUN" 2>&1)" >> "$CMDLOG"
  if "$PLISTBUDDY" -c "Print :TestConfigurations" "$XCTESTRUN" > /dev/null 2>&1; then
    c=0
    while "$PLISTBUDDY" -c "Print :TestConfigurations:$c" "$XCTESTRUN" > /dev/null 2>&1; do
      t=0
      while name="$("$PLISTBUDDY" -c "Print :TestConfigurations:$c:TestTargets:$t:BlueprintName" "$XCTESTRUN" 2>/dev/null)"; do
        echo "TestConfigurations:$c:TestTargets:$t:BlueprintName = $name" >> "$CMDLOG"
        if [ "$name" = "TerrapinUITests" ]; then
          remove_ui_target_app ":TestConfigurations:$c:TestTargets:$t" || return 1
          changed=$((changed + 1))
        fi
        t=$((t + 1))
      done
      c=$((c + 1))
    done
  elif "$PLISTBUDDY" -c "Print :TerrapinUITests" "$XCTESTRUN" > /dev/null 2>&1; then
    remove_ui_target_app ":TerrapinUITests" || return 1
    changed=1
  else
    echo "TestConfigurations も最上位の TerrapinUITests も無い（original.txt を見る）" >> "$CMDLOG"
  fi
  echo "テストの対象のアプリの指定を取り除いたテストの対象の数: $changed" >> "$CMDLOG"
  cp "$XCTESTRUN" "$OUT/xctestrun/finder.xctestrun" >> "$CMDLOG" 2>&1
  plutil -p "$XCTESTRUN" > "$OUT/xctestrun/finder.txt" 2>&1
  [ "$changed" -gt 0 ]
}
# テストの対象の辞書（PlistBuddy のキー）から、UITargetApp で始まるキー（アプリの場所・アプリに渡す環境変数と引数など）を
# 取り除く。UITargetAppPath が残っていたら失敗にする。
UI_TARGET_APP_KEYS="UITargetAppPath UITargetAppBundleIdentifier UITargetAppEnvironmentVariables UITargetAppCommandLineArguments UITargetAppPerformanceAntipatternCheckerEnabled"
remove_ui_target_app() { # remove_ui_target_app <テストの対象の辞書の PlistBuddy のキー>
  local key
  for key in $UI_TARGET_APP_KEYS; do
    if "$PLISTBUDDY" -c "Print ${1}:${key}" "$XCTESTRUN" > /dev/null 2>&1; then
      echo "${1}:${key} を取り除く（前: $("$PLISTBUDDY" -c "Print ${1}:${key}" "$XCTESTRUN" 2>&1 | head -n 1)）" >> "$CMDLOG"
      "$PLISTBUDDY" -c "Delete ${1}:${key}" "$XCTESTRUN" >> "$CMDLOG" 2>&1 || return 1
    fi
  done
  ! "$PLISTBUDDY" -c "Print ${1}:UITargetAppPath" "$XCTESTRUN" > /dev/null 2>&1
}

# FinderIntegrationUITests のテストを 1 本動かし、結果を記録する。
# xctestrun を用意できなかったときは、これまでどおりスキームで動かす（Commit 画面の確認は常駐を見られずに失敗する。
# その原因は「1. 前提」の FAIL に出ている）。
run_ui_test() { # run_ui_test <テスト名> <説明> <ブランチ名>
  local method="$1" name="$2" branch="$3"
  local result="$OUT/$method.xcresult"
  rm -rf "$result"
  if [ "$xctestrun_ready" = "yes" ]; then
    set -- -xctestrun "$XCTESTRUN"
  else
    set -- -project Terrapin.xcodeproj -scheme Terrapin -derivedDataPath build
  fi
  TEST_RUNNER_TERRAPIN_FINDER_UITEST_REPO="$REPO" \
  TEST_RUNNER_TERRAPIN_FINDER_UITEST_OUTSIDE="$OUTSIDE" \
  TEST_RUNNER_TERRAPIN_FINDER_UITEST_BRANCH="$branch" \
    xcodebuild test-without-building \
      "$@" \
      -destination 'platform=macOS' \
      -only-testing:"TerrapinUITests/FinderIntegrationUITests/$method" \
      -resultBundlePath "$result" \
      > "$OUT/$method.log" 2>&1
  local status=$?
  if grep -qE "Test Case .*$method.* passed" "$OUT/$method.log"; then
    record PASS "$name"
  elif grep -qE "Test Case .*$method.* skipped" "$OUT/$method.log"; then
    record INFO "未確認（テストが飛ばした）: $name — $(grep -m 1 -E "Test skipped|skipped -" "$OUT/$method.log" | sed -E 's/.*skipped[^-]*- *//')"
  else
    record FAIL "${name}（終了コード ${status}。理由は $method.log）"
    grep -E "error:|failed" "$OUT/$method.log" | sort -u | head -n 10 | sed 's/^/    /' | tee -a "$SUMMARY"
  fi
  # 画面キャプチャとメニューの項目名を取り出す（Xcode 16 以降の xcresulttool。取れなくても合否には関わらない）。
  if [ -d "$result" ]; then
    mkdir -p "$OUT/attachments/$method"
    if ! xcrun xcresulttool export attachments --path "$result" --output-path "$OUT/attachments/$method" >> "$CMDLOG" 2>&1; then
      record INFO "$method の添付（画面キャプチャ）を取り出せなかった（xcresult は残してある）"
    fi
  fi
}

# 画面キャプチャを撮り、Finder の窓の範囲（サイドバーを除く）のバッジの色の画素を数える。結果は <名前>.txt。
capture_badges() { # capture_badges <名前>
  local name="$1"
  osascript -e 'tell application "Finder" to activate' -e 'tell application "Finder" to set selection to {}' >> "$CMDLOG" 2>&1
  sleep 3
  if ! screencapture -x "$OUT/$name.png" >> "$CMDLOG" 2>&1 || [ ! -s "$OUT/$name.png" ]; then
    record FAIL "画面キャプチャを撮る（${name}）"
    return 1
  fi
  local bounds screen sidebar width left top right bottom
  bounds="$(osascript -e 'tell application "Finder" to get bounds of front window' 2>> "$CMDLOG")"
  screen="$(osascript -e 'tell application "Finder" to get bounds of window of desktop' 2>> "$CMDLOG")"
  sidebar="$(osascript -e 'tell application "Finder" to get sidebar width of front window' 2>> "$CMDLOG")"
  echo "$name: window=$bounds desktop=$screen sidebar=${sidebar:-不明}" >> "$CMDLOG"
  width="$(echo "$screen" | awk -F', *' '{ print $3 }')"
  IFS=', ' read -r left top right bottom <<< "$(echo "$bounds" | tr -s ', ' ' ')"
  if [ -z "$width" ] || [ -z "$bottom" ]; then
    record FAIL "Finder の窓と画面の大きさを読む（${name}）"
    return 1
  fi
  # サイドバー（タグの橙・緑の丸がある）を数えないよう、左端をサイドバーの幅だけずらす。
  case "$sidebar" in ''|*[!0-9]*) sidebar=0 ;; esac
  left=$((left + sidebar))
  if ! python3 Scripts/badge-pixels.py count "$OUT/$name.png" --region "$left,$top,$right,$bottom" --screen-width "$width" \
       > "$OUT/$name.txt" 2>> "$CMDLOG"; then
    record FAIL "バッジの画素を数える（${name}）"
    return 1
  fi
  cat "$OUT/$name.txt" >> "$CMDLOG"
  return 0
}
pixels() { # pixels <名前> <状態>
  awk -v state="$2" '$1 == state { print $2 }' "$OUT/$1.txt" 2>/dev/null
}
# バッジ 1 つ分とみなす最少の画素数（画面の倍率の 2 乗を掛ける）。倍率は badge-pixels.py の先頭行（# image ... scale <倍率>）。
badge_min_pixels() { # badge_min_pixels <名前> [倍率 1 での下限（既定は BADGE_MIN_PIXELS_1X）]
  awk -v base="${2:-$BADGE_MIN_PIXELS_1X}" '
    $1 == "#" { for (i = 1; i < NF; i++) if ($i == "scale") scale = $(i + 1) }
    END { if (scale == "") scale = 1; printf "%d\n", base * scale * scale + 0.5 }
  ' "$OUT/$1.txt" 2>/dev/null
}

echo "== 1. 前提（smoke-test.sh が作った状態）"
if [ -d "$REPO/.git" ] && [ -f "$OUTSIDE/readme.txt" ]; then
  record PASS "確認用のリポジトリとリポジトリの外のフォルダがある"
else
  record FAIL "確認用のリポジトリとリポジトリの外のフォルダがある（smoke-test.sh の 9 を先に動かす）"
  finish
fi
git -C "$REPO" status --porcelain > "$OUT/state-start.txt" 2>&1
cat "$OUT/state-start.txt" >> "$CMDLOG"
if grep -q "^ M CartView.swift" "$OUT/state-start.txt" && grep -q "^?? memo.txt" "$OUT/state-start.txt" \
   && [ "$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null)" = "main" ]; then
  record PASS "確認用のリポジトリが main で、変更と未追跡のファイルがある"
else
  record FAIL "確認用のリポジトリが main で、変更と未追跡のファイルがある"
fi
if defaults read "$ID" watchedFolders 2>/dev/null | grep -qF "$WATCHED"; then
  record PASS "監視フォルダが設定されている"
else
  record FAIL "監視フォルダが設定されている"
fi
if "$BIN" --ping >> "$CMDLOG" 2>&1; then
  record PASS "常駐（Host）へ ping すると pong が返る"
else
  record FAIL "常駐（Host）へ ping すると pong が返る"
fi
pluginkit -m -A -D -v -i "$EXT_ID" > "$OUT/pluginkit.txt" 2>&1
if grep -q "^+.*$EXT_ID" "$OUT/pluginkit.txt"; then
  record PASS "Finder 拡張が有効になっている"
else
  record FAIL "Finder 拡張が有効になっている"
fi
xctestrun_ready=no
if prepare_xctestrun; then
  xctestrun_ready=yes
  record PASS "テストの対象のアプリの指定を取り除いた xctestrun を用意した（Terrapin を Finder と同じ扱いで見る）"
else
  record FAIL "テストの対象のアプリの指定を取り除いた xctestrun を用意した（Terrapin を Finder と同じ扱いで見る。commands.log を見る）"
fi

echo "== 2. Finder の表示の固定（リスト表示）とツールバー"
defaults write com.apple.finder FXPreferredViewStyle -string Nlsv >> "$CMDLOG" 2>&1
defaults read com.apple.finder "NSToolbar Configuration Browser" > "$OUT/finder-toolbar-before.txt" 2>&1
# ツールバーの並び（TB Item Identifiers）に拡張の項目を足せるか試す。Finder Sync の項目の識別子は公開されていないため、
# 拡張の bundle ID を足してみる（効かなければ、テストが「ツールバーをカスタマイズ」から足す）。
# どちらで足せたかは、終わったあとの並び（finder-toolbar-after.txt）で分かる。
killall Finder >> "$CMDLOG" 2>&1
sleep 2
FINDER_PLIST="$OUT/finder-defaults.plist"
if defaults export com.apple.finder "$FINDER_PLIST" >> "$CMDLOG" 2>&1 \
   && /usr/libexec/PlistBuddy -c "Print ':NSToolbar Configuration Browser:TB Item Identifiers'" "$FINDER_PLIST" >> "$CMDLOG" 2>&1; then
  if /usr/libexec/PlistBuddy -c "Print ':NSToolbar Configuration Browser:TB Item Identifiers'" "$FINDER_PLIST" | grep -qF "$EXT_ID"; then
    record INFO "ツールバーの並びに拡張の bundle ID がすでにある"
  elif /usr/libexec/PlistBuddy -c "Add ':NSToolbar Configuration Browser:TB Item Identifiers:' string $EXT_ID" "$FINDER_PLIST" >> "$CMDLOG" 2>&1 \
       && defaults import com.apple.finder "$FINDER_PLIST" >> "$CMDLOG" 2>&1; then
    record INFO "ツールバーの並びに拡張の bundle ID を足した（効くかは未確認）"
  else
    record INFO "ツールバーの並びを書き換えられなかった"
  fi
else
  record INFO "Finder の設定にツールバーの並び（NSToolbar Configuration Browser）が無い。テストがカスタマイズの画面から足す"
fi
killall Finder >> "$CMDLOG" 2>&1
sleep 5
open -a Finder >> "$CMDLOG" 2>&1
sleep 3

echo "== 3. リポジトリの外のショートカットメニュー"
outside_before="$(count_log "menu context: inside=false")"
if open_finder_window "$OUTSIDE"; then
  if wait_for_log_after 45 "menu context: inside=false" "$outside_before"; then
    record PASS "拡張がリポジトリの外の状況を受け取る"
  else
    record FAIL "拡張がリポジトリの外の状況を受け取る"
  fi
  run_ui_test testContextMenuOutsideRepositoryShowsCloneAndInit \
    "リポジトリの外のショートカットメニューに Git Clone... と Git Create repository here (init) が出る" main
fi

echo "== 4. リポジトリの中のショートカットメニューと、メニューからの Commit 画面"
inside_before="$(count_log "menu context: inside=true branch=main changes=true")"
if open_finder_window "$REPO"; then
  if wait_for_log_after 45 "menu context: inside=true branch=main changes=true" "$inside_before"; then
    record PASS "拡張がリポジトリの状況（main・変更あり）を受け取る"
  else
    record FAIL "拡張がリポジトリの状況（main・変更あり）を受け取る"
  fi
  sleep 5   # バッジが付くまで待つ
  if capture_badges badges-before; then
    modified_before="$(pixels badges-before modified)"
    added_before="$(pixels badges-before added)"
    clean_before="$(pixels badges-before clean)"
    badge_min="$(badge_min_pixels badges-before)"
    added_min="$(badge_min_pixels badges-before "$ADDED_MIN_PIXELS_1X")"
    if [ "${modified_before:-0}" -ge "${badge_min:-6}" ]; then
      record PASS "変更のあるファイルのバッジ（橙）の画素がある（${modified_before}。バッジ 1 つ分の下限 ${badge_min}）"
    else
      record FAIL "変更のあるファイルのバッジ（橙）の画素がある（${modified_before:-不明}。バッジ 1 つ分の下限 ${badge_min:-不明}。badges-before.png）"
    fi
    # 青の下限は、境目の色の画素が数えられなくても残る、見本とほぼ同じ色の画素の数（ADDED_MIN_PIXELS_1X の説明）。
    if [ "${added_before:-0}" -ge "${added_min:-4}" ]; then
      record PASS "追加したファイルのバッジ（青）の画素がある（${added_before}。下限 ${added_min}）"
    else
      record FAIL "追加したファイルのバッジ（青）の画素がある（${added_before:-不明}。下限 ${added_min:-不明}。badges-before.png）"
    fi
  fi
  run_ui_test testContextMenuOnModifiedFileShowsCommitSyncDiffAndSubmenu \
    "変更のあるファイルのショートカットメニューに Git Commit -> \"main\"...・Git Sync・Diff・下位メニュー Terrapin が出る" main
  run_ui_test testContextMenuOnUntrackedFileShowsAddAndIgnore \
    "未追跡のファイルのショートカットメニューの下位メニューに Add と Add to .gitignore... が出る" main
  commit_before="$(count_log "commit window opened")"
  menu_action_before="$(count_log "menu action: commit")"
  run_ui_test testCommitItemOpensCommitWindow "ショートカットメニューの Git Commit を押すと Commit 画面が開く" main
  if [ "$(count_log "menu action: commit")" -gt "$menu_action_before" ]; then
    record PASS "拡張がメニューの Commit の押下を受け取る（menu action: commit）"
  else
    record FAIL "拡張がメニューの Commit の押下を受け取る（menu action: commit）"
  fi
  if [ "$(count_log "commit window opened")" -gt "$commit_before" ]; then
    record PASS "常駐のログに commit window opened が出る（Finder のメニューから）"
  else
    record FAIL "常駐のログに commit window opened が出る（Finder のメニューから）"
  fi
fi

echo "== 5. ブランチの切り替え後のメニュー"
switched_before="$(count_log "menu context: inside=true branch=$SWITCHED_BRANCH")"
if git -C "$REPO" switch -c "$SWITCHED_BRANCH" >> "$CMDLOG" 2>&1; then
  # 窓は開いたまま（拡張が常駐からの知らせで状況を取り直すことを確かめる）。
  if wait_for_log_after 45 "menu context: inside=true branch=$SWITCHED_BRANCH" "$switched_before"; then
    record PASS "ブランチの切り替えが拡張に伝わる（${SWITCHED_BRANCH}）"
  else
    record FAIL "ブランチの切り替えが拡張に伝わる（${SWITCHED_BRANCH}）"
  fi
  run_ui_test testContextMenuFollowsSwitchedBranch \
    "ブランチの切り替え後、ショートカットメニューの Commit の項目が Git Commit -> \"$SWITCHED_BRANCH\"... になる" "$SWITCHED_BRANCH"
  run_ui_test testToolbarItemShowsBranchMenu \
    "ツールバーの Terrapin の項目を押すと「ブランチ: ${SWITCHED_BRANCH}」（英語の Mac では「Branch: ${SWITCHED_BRANCH}」）のメニューが出る" "$SWITCHED_BRANCH"
  defaults read com.apple.finder "NSToolbar Configuration Browser" > "$OUT/finder-toolbar-after.txt" 2>&1
else
  record FAIL "確認用のリポジトリでブランチを切り替える（${SWITCHED_BRANCH}）"
fi

echo "== 6. コミット後のバッジ"
clean_context_before="$(count_log "branch=$SWITCHED_BRANCH changes=false")"
if git -C "$REPO" add -A >> "$CMDLOG" 2>&1 \
   && git -C "$REPO" -c user.name="Test User" -c user.email="test@example.invalid" commit -m "Finder の確認" >> "$CMDLOG" 2>&1; then
  git -C "$REPO" status --porcelain > "$OUT/state-after-commit.txt" 2>&1
  if wait_for_log_after 45 "branch=$SWITCHED_BRANCH changes=false" "$clean_context_before"; then
    record PASS "コミット後、拡張が「変更なし」の状況を受け取る"
  else
    record FAIL "コミット後、拡張が「変更なし」の状況を受け取る"
  fi
  sleep 5
  if [ -n "${modified_before:-}" ] && capture_badges badges-after; then
    modified_after="$(pixels badges-after modified)"
    clean_after="$(pixels badges-after clean)"
    echo "バッジの画素: 変更 ${modified_before} -> ${modified_after:-不明}、変更なし ${clean_before:-不明} -> ${clean_after:-不明}" | tee -a "$CMDLOG"
    # 変更のバッジ（橙）は 1 つ分以上あったものが 4 分の 1 以下になり、変更なし（緑）はバッジ 1 つ分以上増える。
    if [ "${modified_before:-0}" -ge "${badge_min:-6}" ] && [ -n "${modified_after:-}" ] && [ -n "${clean_after:-}" ] \
       && [ "$modified_after" -le $((modified_before / 4)) ] \
       && [ "$clean_after" -ge $((${clean_before:-0} + ${badge_min:-6})) ]; then
      record PASS "コミット後、変更のバッジ（橙）が消え、変更なしのバッジ（緑）が増える（橙 ${modified_before} -> ${modified_after}、緑 ${clean_before} -> ${clean_after}）"
    else
      record FAIL "コミット後、変更のバッジ（橙）が消え、変更なしのバッジ（緑）が増える（橙 ${modified_before} -> ${modified_after:-不明}、緑 ${clean_before:-不明} -> ${clean_after:-不明}。badges-before.png と badges-after.png）"
    fi
  fi
else
  record FAIL "確認用のリポジトリでコミットする"
fi

finish
