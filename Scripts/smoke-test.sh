#!/bin/bash
# ビルドしたアプリを入れて、常駐サービス・通信・Finder 拡張がつながるかを確かめる。
# 使い方: Scripts/smoke-test.sh <Terrapin.app の場所> [結果の出力先]
set -uo pipefail

APP_SRC="$(cd "${1:?Terrapin.app の場所を指定してください}" && pwd)"
OUT="${2:-smoke-output}"
ID="com.seventh-well.terrapin"
EXT_ID="$ID.findersync"
LABEL="$ID.agent"
APP="$HOME/Applications/Terrapin.app"
BIN="$APP/Contents/MacOS/Terrapin"
APPEX="$APP/Contents/PlugIns/TerrapinFinderSync.appex"
DOMAIN="gui/$(id -u)"
WATCHED="$HOME/terrapin-smoke"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

mkdir -p "$OUT"
SUMMARY="$OUT/summary.txt"
: > "$SUMMARY"
failures=0

record() { # record <PASS|FAIL|INFO> <説明>
  echo "$1  $2" | tee -a "$SUMMARY"
  if [ "$1" = "FAIL" ]; then failures=$((failures + 1)); fi
}
check() { # check <説明> <コマンド...>
  local name="$1"; shift
  if "$@" >> "$OUT/commands.log" 2>&1; then record PASS "$name"; else record FAIL "$name"; fi
}
show_log() {
  log show --last 15m --info --debug --predicate "subsystem == \"$ID\"" 2>/dev/null
}
agent_pid() { # launchd が把握している常駐プロセスの番号（動いていなければ空）
  launchctl print "$DOMAIN/$LABEL" 2>/dev/null | awk '$1 == "pid" && $2 == "=" { print $3; exit }'
}
wait_for_log() { # wait_for_log <秒> <探す文字列>
  local i=0
  while [ "$i" -lt "$1" ]; do
    if show_log | grep -qF "$2"; then return 0; fi
    sleep 3; i=$((i + 3))
  done
  return 1
}

echo "== 1. インストール"
mkdir -p "$HOME/Applications"
rm -rf "$APP"
ditto "$APP_SRC" "$APP"
"$LSREGISTER" -f "$APP"
{
  echo "--- app";   codesign -dv --entitlements - "$APP" 2>&1
  echo "--- appex"; codesign -dv --entitlements - "$APPEX" 2>&1
  echo "--- agent plist"; cat "$APP/Contents/Library/LaunchAgents/$LABEL.plist"
  echo "--- service name"; /usr/libexec/PlistBuddy -c "Print :XPCMachServiceName" "$APP/Contents/Info.plist"
} > "$OUT/bundle.txt" 2>&1
check "アプリ内に常駐サービスの登録用ファイルがある" test -f "$APP/Contents/Library/LaunchAgents/$LABEL.plist"
check "Finder 拡張がアプリに入っている" test -d "$APPEX"
app_icon_ok() { # Xcode が asset catalog（AppIcon.appiconset）から作る Assets.car と、Info.plist に書き足すアイコンの名前
  test -f "$APP/Contents/Resources/Assets.car" &&
    [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleIconName" "$APP/Contents/Info.plist")" = "AppIcon" ]
}
check "アプリのアイコンが入っている（Assets.car と CFBundleIconName = AppIcon）" app_icon_ok
if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  record INFO "AppIcon.icns もある（CFBundleIconFile: $(/usr/libexec/PlistBuddy -c "Print :CFBundleIconFile" "$APP/Contents/Info.plist" 2>/dev/null)）"
else
  record INFO "AppIcon.icns は無い（Assets.car だけ）"
fi
# 画面の言葉の表（Issue #27、docs/LOCALIZATION.md）。String Catalog（.xcstrings）から Xcode が作る <言語>.lproj/<表>.strings。
localized_value_is() { # localized_value_is <バンドル> <言語> <表> <鍵> <期待する値>
  local file="$1/Contents/Resources/${2}.lproj/${3}.strings"
  test -f "$file" && [ "$(plutil -extract "$4" raw -o - "$file" 2>/dev/null)" = "$5" ]
}
for lang in en ja; do
  for table in Localizable TerrapinCore TerrapinIPC InfoPlist; do
    check "アプリに ${lang}.lproj/${table}.strings がある" test -f "$APP/Contents/Resources/${lang}.lproj/${table}.strings"
  done
  check "Finder 拡張に ${lang}.lproj/TerrapinIPC.strings がある" test -f "$APPEX/Contents/Resources/${lang}.lproj/TerrapinIPC.strings"
done
check "英語の表の値（コミットメッセージ → Commit Message）" localized_value_is "$APP" en Localizable "コミットメッセージ" "Commit Message"
# 日本語の値は鍵と同じ文。Xcode がこの項目を省くと ja.lproj の表が欠け、日本語の Mac で英語の表が使われるおそれがある。
check "日本語の表に鍵と同じ値の項目が入っている（無ければ Xcode が ja.lproj の項目を省いた。日本語の Mac で英語が出るおそれ）" \
  localized_value_is "$APP" ja Localizable "コミットメッセージ" "コミットメッセージ"
check "Info.plist に CFBundleLocalizations（en と ja）がある" \
  test "$(/usr/libexec/PlistBuddy -c "Print :CFBundleLocalizations" "$APP/Contents/Info.plist" 2>/dev/null | tr -d ' ' | grep -cE '^(en|ja)$')" = 2
check "英語の複数形の表（Localizable.stringsdict）がある（1 commit / 2 commits の選び分け）" \
  test -f "$APP/Contents/Resources/en.lproj/Localizable.stringsdict"
check "パッケージの文の英語の表の値（最新 → Up to date）" localized_value_is "$APP" en TerrapinCore "最新" "Up to date"
check "Finder 拡張の英語の表の値（変更あり → Has changes）" localized_value_is "$APPEX" en TerrapinIPC "変更あり" "Has changes"
check "Info.plist の説明の英語の値が Info.plist と同じ" localized_value_is "$APP" en InfoPlist NSLocalNetworkUsageDescription \
  "$(/usr/libexec/PlistBuddy -c "Print :NSLocalNetworkUsageDescription" "$APP/Contents/Info.plist")"
{
  echo "--- CFBundleDevelopmentRegion"; /usr/libexec/PlistBuddy -c "Print :CFBundleDevelopmentRegion" "$APP/Contents/Info.plist"
  echo "--- lproj"; ls -d "$APP"/Contents/Resources/*.lproj "$APPEX"/Contents/Resources/*.lproj
} >> "$OUT/bundle.txt" 2>&1

echo "== 2. 監視フォルダ（架空のサンプルリポジトリ）"
REPO="$WATCHED/sample-shop"
rm -rf "$WATCHED"
mkdir -p "$REPO/ドキュメント" "$REPO/Sources"
repo_git() { git -C "$REPO" -c user.name="Test User" -c user.email="test@example.invalid" "$@" >> "$OUT/commands.log" 2>&1; }
repo_git init -b main
printf 'build/\n' > "$REPO/.gitignore"
echo "v1" > "$REPO/README.md"
echo "v1" > "$REPO/CartView.swift"
echo "v1" > "$REPO/ドキュメント/設計メモ.md"
echo "v1" > "$REPO/Sources/CartStore.swift"
repo_git add -A
repo_git commit -m "first"
echo "v2" > "$REPO/CartView.swift"                 # 変更
echo "new" > "$REPO/BadgeLabel.swift"              # 追加（ステージ済み）
repo_git add BadgeLabel.swift
echo "memo" > "$REPO/scratch notes.txt"            # 未追跡
mkdir -p "$REPO/build" && echo "bin" > "$REPO/build/out.o"   # 無視
defaults write "$ID" watchedFolders -array "$WATCHED"

echo "== 3. 常駐サービスの登録"
"$BIN" --register-agent > "$OUT/register.txt" 2>&1
register_status=$?
cat "$OUT/register.txt"
if [ "$register_status" -eq 0 ]; then
  record PASS "SMAppService で常駐サービスを登録できる"
else
  record FAIL "SMAppService で常駐サービスを登録できる（終了コード ${register_status}）"
  # 以降の通信確認を続けるため、同じ内容を launchctl で直接登録する。
  MANUAL="$OUT/manual-agent.plist"
  cp "$APP/Contents/Library/LaunchAgents/$LABEL.plist" "$MANUAL"
  /usr/libexec/PlistBuddy -c "Delete :BundleProgram" -c "Add :Program string $BIN" "$MANUAL"
  if launchctl bootstrap "$DOMAIN" "$MANUAL" >> "$OUT/commands.log" 2>&1; then
    record INFO "代わりに launchctl で直接登録して続行"
  else
    record INFO "launchctl での直接登録も失敗"
  fi
fi
launchctl print "$DOMAIN/$LABEL" > "$OUT/launchctl.txt" 2>&1
check "launchd に常駐サービスが登録されている" grep -q "$LABEL" "$OUT/launchctl.txt"

echo "== 4. 通信（サンドボックス外から）"
"$BIN" --ping > "$OUT/ping1.txt" 2>&1; ping1=$?
cat "$OUT/ping1.txt"
check "Host へ ping すると pong が返る" test "$ping1" -eq 0
pid_before="$(agent_pid)"
check "常駐プロセスが動いている" test -n "$pid_before"

echo "== 5. 自動起動（Host を止めてから接続）"
launchctl kill TERM "$DOMAIN/$LABEL" >> "$OUT/commands.log" 2>&1
sleep 3
check "Host が止まった" test -z "$(agent_pid)"
"$BIN" --ping > "$OUT/ping2.txt" 2>&1; ping2=$?
cat "$OUT/ping2.txt"
pid_after="$(agent_pid)"
echo "pid: ${pid_before:-なし} -> ${pid_after:-なし}" | tee -a "$OUT/commands.log"
check "止まっている Host が接続で自動起動する" test "$ping2" -eq 0 -a -n "$pid_after" -a "$pid_after" != "$pid_before"

echo "== 5b. 常駐の場所とバージョン、認証の入力の準備"
"$BIN" --agent-identity > "$OUT/agent-identity.txt" 2>&1; identity=$?
cat "$OUT/agent-identity.txt"
check "動いている常駐が、このアプリと同じ場所・同じバージョンと判定される" grep -q "agent decision: keep (same)" "$OUT/agent-identity.txt"
check "常駐の確認コマンドが成功で終わる" test "$identity" -eq 0
askpass_script="$(ls "$HOME/Library/Application Support/Terrapin"/askpass-*.sh 2>/dev/null | head -1)"
if [ -n "$askpass_script" ]; then
  ls -l "$askpass_script" >> "$OUT/commands.log" 2>&1
  check "認証の入力用スクリプトが本人だけ実行できる権限で置かれている" test "$(stat -f %Lp "$askpass_script")" = "700"
  check "認証の入力用スクリプトがアプリの実行ファイルを指している" grep -q -- "--askpass" "$askpass_script"
else
  record FAIL "認証の入力用スクリプトが置かれている"
fi

echo "== 6. Finder 拡張"
# ビルド時に自動登録されたコピーが残っていると拡張が二重に起動するので外す。
pluginkit -r "$APP_SRC/Contents/PlugIns/TerrapinFinderSync.appex" >> "$OUT/commands.log" 2>&1
pluginkit -a "$APPEX" >> "$OUT/commands.log" 2>&1
pluginkit -e use -i "$EXT_ID" >> "$OUT/commands.log" 2>&1
sleep 2
pluginkit -m -A -D -v -i "$EXT_ID" > "$OUT/pluginkit.txt" 2>&1
cat "$OUT/pluginkit.txt"
check "拡張が登録され、有効になっている" grep -q "^+.*$EXT_ID" "$OUT/pluginkit.txt"

open "$WATCHED/sample-shop"
if wait_for_log 60 "extension launched"; then
  record PASS "Finder が拡張を起動した"
else
  record FAIL "Finder が拡張を起動した"
  killall Finder >> "$OUT/commands.log" 2>&1; sleep 5; open "$WATCHED/sample-shop"
  if wait_for_log 45 "extension launched"; then record INFO "Finder の再起動後に拡張が起動した"; fi
fi
if wait_for_log 30 "extension] ping -> pong"; then
  record PASS "拡張（サンドボックス内）→ Host の ping が pong を返す"
else
  record FAIL "拡張（サンドボックス内）→ Host の ping が pong を返す"
fi
if wait_for_log 30 "watched folders applied: 1"; then
  record PASS "監視フォルダが拡張に反映される"
else
  record FAIL "監視フォルダが拡張に反映される"
fi
if wait_for_log 30 "badges applied"; then
  record PASS "拡張が Host から状態を受け取りバッジを付ける"
else
  record FAIL "拡張が Host から状態を受け取りバッジを付ける"
fi
if wait_for_log 20 "menu context: inside=true branch=main changes=true"; then
  record PASS "拡張がショートカットメニュー用の状況（リポジトリ内・ブランチ名・変更あり）を受け取る"
else
  record FAIL "拡張がショートカットメニュー用の状況（リポジトリ内・ブランチ名・変更あり）を受け取る"
fi
if wait_for_log 20 "menu context upstream: "; then
  record PASS "拡張が上流との差（ツールバー用）を受け取る"
else
  record FAIL "拡張が上流との差（ツールバー用）を受け取る"
fi
if show_log | grep -q "toolbar image is missing"; then
  record FAIL "ツールバー用の画像を読み込める"
else
  record PASS "ツールバー用の画像を読み込める（読み込み失敗のログが無い）"
fi
sleep 3
screencapture -x "$OUT/badges-before.png" >> "$OUT/commands.log" 2>&1

echo "== 6b. 保存からバッジ更新まで"
count_refresh() { show_log | grep -c "refreshed in" || true; }
before_count="$(count_refresh)"
echo "v2" > "$REPO/README.md"                      # 変更なし → 変更
latency=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 2
  line="$(show_log | grep "refreshed in" | grep "changed: true" | tail -n 1)"
  if [ "$(count_refresh)" -gt "$before_count" ] && [ -n "$line" ]; then
    latency="$(echo "$line" | sed -E 's/.*refreshed in ([0-9]+) ms.*/\1/')"
    break
  fi
done
echo "更新までの時間: ${latency:-不明} ms" | tee -a "$OUT/commands.log"
check "ファイルを保存すると状態が読み直される" test -n "$latency"
check "保存から読み直し完了まで 1 秒以内" test -n "$latency" -a "${latency:-99999}" -lt 1000
sleep 3
screencapture -x "$OUT/badges-after.png" >> "$OUT/commands.log" 2>&1

echo "== 6c. 空回りしない（何も変えずに 15 秒）"
sleep 3
idle_before="$(count_refresh)"
sleep 15
idle_after="$(count_refresh)"
echo "読み直し回数: $idle_before -> $idle_after" | tee -a "$OUT/commands.log"
check "変更が無いあいだは読み直しが起きない" test "$idle_after" -eq "$idle_before"
ps -A -o %cpu,comm | grep -E "Terrapin" >> "$OUT/commands.log" 2>&1

echo "== 7. URL での受け渡し（保険の経路）"
open "terrapin://action?name=settings&target=$WATCHED/sample-shop" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "action settings"; then
  record PASS "URL で渡した操作が Host に届く"
else
  record FAIL "URL で渡した操作が Host に届く"
fi

sleep 2
screencapture -x "$OUT/settings.png" >> "$OUT/commands.log" 2>&1   # 上の URL で設定画面が開いているはず

echo "== 7b. 差分画面"
open "terrapin://action?name=diff&target=$REPO&selected=$REPO/CartView.swift&selected=$REPO/scratch%20notes.txt" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "diff window opened: 2 file(s)"; then
  record PASS "差分画面が開く"
else
  record FAIL "差分画面が開く"
fi
sleep 3
screencapture -x "$OUT/diff.png" >> "$OUT/commands.log" 2>&1

echo "== 7c. Commit 画面と Pull 画面"
open "terrapin://action?name=commit&target=$REPO" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "commit window opened"; then
  record PASS "Commit 画面が開く"
else
  record FAIL "Commit 画面が開く"
fi
sleep 4
screencapture -x "$OUT/commit.png" >> "$OUT/commands.log" 2>&1
open "terrapin://action?name=pull&target=$REPO" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "operation window opened: Pull"; then
  record PASS "Pull 画面が開く"
else
  record FAIL "Pull 画面が開く"
fi
sleep 3
screencapture -x "$OUT/pull.png" >> "$OUT/commands.log" 2>&1
if wait_for_log 20 "login environment captured: true"; then
  record PASS "ログインシェルの環境（PATH）を取得できる"
else
  record FAIL "ログインシェルの環境（PATH）を取得できる"
fi
echo "== 7d. 履歴画面"
# 図に枝分かれが出るよう、ブランチとマージを足す（架空の内容。新しいファイルだけを足す）。
# 未コミットの変更（CartView.swift の変更、ステージ済みの BadgeLabel.swift、未追跡の scratch notes.txt など）は
# マージの邪魔になるので一時的に退避し、最後に main に戻ってから元どおりステージの状態ごと戻す。
repo_git stash push -u -m "smoke-log-section"
repo_git switch -c feature/payment
echo "struct PaymentView {}" > "$REPO/Sources/PaymentView.swift"
repo_git add Sources/PaymentView.swift
repo_git commit -m "決済画面の骨組みを追加"
echo "struct PaymentStore {}" > "$REPO/Sources/PaymentStore.swift"
repo_git add Sources/PaymentStore.swift
repo_git commit -m "決済の状態管理を追加"
repo_git switch main
echo "1. タグを付ける" > "$REPO/ドキュメント/リリース手順.md"
repo_git add "ドキュメント/リリース手順.md"
repo_git commit -m "リリース手順を追加"
repo_git merge --no-ff feature/payment -m "Merge branch 'feature/payment'"
repo_git tag v0.1.0
repo_git switch -c feature/coupon
echo "struct CouponView {}" > "$REPO/Sources/CouponView.swift"
repo_git add Sources/CouponView.swift
repo_git commit -m "クーポン入力欄を追加"
repo_git switch main
repo_git stash pop --index
git -C "$REPO" log --oneline --graph --all --decorate >> "$OUT/commands.log" 2>&1
git -C "$REPO" status --short >> "$OUT/commands.log" 2>&1
open "terrapin://action?name=log&target=$REPO" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "log window opened"; then
  record PASS "履歴画面が開く"
else
  record FAIL "履歴画面が開く"
fi
sleep 3
screencapture -x "$OUT/log.png" >> "$OUT/commands.log" 2>&1

echo "== 7e. そのほかの画面（開けることと見た目の記録）"
# 操作名|ログに出る名前|選択するファイル（無ければ空）
for spec in "switch|switch|" "branch|create-branch|" "tag|create-tag|" "refs|ref-browser|" "remotes|remotes|" \
            "merge|merge|" "rebase|rebase|" "reflog|reflog|" "conflicts|conflicts|" \
            "stash-save|stash-save|" "stash-pop|stash-list|" "revert|revert|" "cleanup|cleanup|" \
            "ignore|ignore|scratch%20notes.txt" "rename|rename|README.md" "remove|remove|README.md" \
            "blame|blame|README.md" "bisect|bisect|" "export|export|" "create-patch|create-patch|" "apply-patch|apply-patch|" \
            "status|status|" "submodules|submodules|" "worktrees|worktrees|" "lfs|lfs|" \
            "revision-graph|revision-graph|" "repo-browser|repo-browser|" \
            "request-pull|request-pull|" "svn|svn|" \
            "move|move|README.md" "info|info|README.md"; do
  IFS='|' read -r action logname selected <<< "$spec"
  url="terrapin://action?name=$action&target=$REPO"
  if [ -n "$selected" ]; then url="$url&selected=$REPO/$selected"; fi
  open "$url" >> "$OUT/commands.log" 2>&1
  if wait_for_log 20 "$logname window opened"; then
    record PASS "$logname 画面が開く"
  else
    record FAIL "$logname 画面が開く"
  fi
  sleep 2
  screencapture -x "$OUT/window-$logname.png" >> "$OUT/commands.log" 2>&1
done
open "terrapin://action?name=clone&target=$WATCHED" >> "$OUT/commands.log" 2>&1
if wait_for_log 20 "clone window opened"; then
  record PASS "clone 画面が開く"
else
  record FAIL "clone 画面が開く"
fi
sleep 2
screencapture -x "$OUT/window-clone.png" >> "$OUT/commands.log" 2>&1

echo "== 7f. ダーク表示"
defaults write "$ID" appearance dark
launchctl kill TERM "$DOMAIN/$LABEL" >> "$OUT/commands.log" 2>&1
sleep 3
for spec in "commit|commit" "log|log" "merge|merge"; do
  IFS='|' read -r action logname <<< "$spec"
  before="$(show_log | grep -c "$logname window opened" || true)"
  open "terrapin://action?name=$action&target=$REPO" >> "$OUT/commands.log" 2>&1
  opened=""
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 2
    if [ "$(show_log | grep -c "$logname window opened" || true)" -gt "$before" ]; then opened=1; break; fi
  done
  if [ -n "$opened" ]; then record PASS "ダーク表示で $logname 画面が開く"; else record FAIL "ダーク表示で $logname 画面が開く"; fi
  sleep 3
  screencapture -x "$OUT/dark-$logname.png" >> "$OUT/commands.log" 2>&1
done
defaults delete "$ID" appearance >> "$OUT/commands.log" 2>&1
record INFO "Mac 付属の git: $(/usr/bin/git --version 2>&1 | head -n 1)"

echo "== 7g. コマンドラインの terrapin（docs/CLI.md）"
CLI="$APP/Contents/Helpers/terrapin"
check "アプリの束の中に terrapin があり実行できる" test -x "$CLI"
{ echo "--- cli"; codesign -dv "$CLI" 2>&1; } >> "$OUT/bundle.txt"
app_short="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
app_build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
cli_version="$("$CLI" --version 2>> "$OUT/commands.log")"
echo "terrapin --version: ${cli_version:-（出力なし）}" | tee -a "$OUT/commands.log"
check "terrapin --version がアプリのバージョンと一致する" test "$cli_version" = "terrapin ${app_short} (${app_build})"
# status --json: 常駐が持つ状態を JSON で返す。ブランチと変更の数を git の答えと比べる（JSON は macOS 付属の JavaScript で読む）。
# 状態の読み直し（ファイル監視のあと）が終わっていないことがあるので、合うまで少し待つ。
expected_branch="$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>> "$OUT/commands.log")"
expected_total="$(git -C "$REPO" status --porcelain --untracked-files=normal 2>> "$OUT/commands.log" | wc -l | tr -d ' ')"
expected="1|${expected_branch}|${expected_total}"
cli_status=""; parsed=""
for _ in 1 2 3 4 5; do
  "$CLI" status --json "$REPO" > "$OUT/cli-status.json" 2>> "$OUT/commands.log"; cli_status=$?
  parsed="$(osascript -l JavaScript -e 'function run(argv) { var o = JSON.parse(argv[0]); return [o.schemaVersion, o.branch, o.changes.total].join("|"); }' "$(cat "$OUT/cli-status.json")" 2>> "$OUT/commands.log")"
  if [ "$cli_status" -eq 0 ] && [ "$parsed" = "$expected" ]; then break; fi
  sleep 3
done
cat "$OUT/cli-status.json" >> "$OUT/commands.log"
echo "status --json: ${parsed:-（読めない）} / git: ${expected}" | tee -a "$OUT/commands.log"
check "terrapin status --json が成功で終わる" test "$cli_status" -eq 0
check "terrapin status --json のブランチ名と変更の数が git と合う" test "$parsed" = "$expected"
before="$(show_log | grep -c "commit window opened" || true)"
"$CLI" commit "$REPO" >> "$OUT/commands.log" 2>&1; cli_commit=$?
check "terrapin commit が成功で終わる" test "$cli_commit" -eq 0
opened=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 2
  if [ "$(show_log | grep -c "commit window opened" || true)" -gt "$before" ]; then opened=1; break; fi
done
if [ -n "$opened" ]; then record PASS "terrapin commit で Commit 画面が開く"; else record FAIL "terrapin commit で Commit 画面が開く"; fi
sleep 2
screencapture -x "$OUT/cli-commit.png" >> "$OUT/commands.log" 2>&1
NOT_REPO="$(mktemp -d)"
"$CLI" status --json "$NOT_REPO" >> "$OUT/commands.log" 2>&1; outside_status=$?
"$CLI" commit "$NOT_REPO" >> "$OUT/commands.log" 2>&1; outside_commit=$?
echo "リポジトリの外の終了コード: status ${outside_status} / commit ${outside_commit}" | tee -a "$OUT/commands.log"
check "リポジトリの外では terrapin status が 0 以外で終わる" test "$outside_status" -ne 0
check "リポジトリの外では terrapin commit が 0 以外で終わる" test "$outside_commit" -ne 0
rm -rf "$NOT_REPO"

echo "== 7h. ショートカット App に出す操作（App Intents、docs/SHORTCUTS.md）"
# Xcode がビルドのときにコードから取り出す情報（Metadata.appintents）。これが無いと、ショートカット App に操作が出ない。
# ショートカット App からの実行そのものは、ここでは確かめていない（docs/MANUAL_CHECK.md の 20）。
INTENTS_METADATA="$(find "$APP/Contents" -type d -name "Metadata.appintents" 2>> "$OUT/commands.log" | head -n 1)"
echo "Metadata.appintents: ${INTENTS_METADATA:-（無い）}" | tee -a "$OUT/commands.log"
check "アプリに App Intents の情報（Metadata.appintents）が入っている" test -n "$INTENTS_METADATA"
intents_listed() { # 2 つのインテントの型の名前が、取り出された情報の中にある
  grep -rqa "GetRepositoryStatusIntent" "$INTENTS_METADATA" && grep -rqa "OpenTerrapinWindowIntent" "$INTENTS_METADATA"
}
if [ -n "$INTENTS_METADATA" ]; then
  { echo "--- Metadata.appintents"; ls -la "$INTENTS_METADATA"; } >> "$OUT/bundle.txt" 2>&1
  check "App Intents の情報に、状態を得る操作と画面を開く操作が入っている" intents_listed
fi
check "ショートカット App の文の日本語の値（Get Repository Status → リポジトリの状態を取得）" \
  localized_value_is "$APP" ja AppIntents "Get Repository Status" "リポジトリの状態を取得"
{ echo "--- ja.lproj"; ls "$APP/Contents/Resources/ja.lproj"; } >> "$OUT/bundle.txt" 2>&1

echo "== 7i. Finder の「サービス」（Issue #81、docs/DESIGN.md の 2.6）"
# 宣言（Info.plist の NSServices）と、名前の訳（ServicesMenu.strings）がアプリに入っていること。
# Finder からサービスを押す操作は、ここでは確かめていない（docs/MANUAL_CHECK.md の 24）。
services_declared() { # 3 つのサービスが、同じメッセージと Commit・Diff・Log の印で宣言されている
  local i data
  for i in 0 1 2; do
    [ "$(/usr/libexec/PlistBuddy -c "Print :NSServices:${i}:NSMessage" "$APP/Contents/Info.plist" 2>/dev/null)" = "openInTerrapin" ] || return 1
    data="$(/usr/libexec/PlistBuddy -c "Print :NSServices:${i}:NSUserData" "$APP/Contents/Info.plist" 2>/dev/null)"
    echo "NSServices ${i}: ${data}"
  done | tee -a "$OUT/commands.log" | grep -c -E ': (commit|diff|log)$' | grep -qx 3
}
check "Info.plist に Commit・Diff・Log のサービスの宣言がある" services_declared
check "サービスの名前の日本語の値（Open Commit in Terrapin → Terrapin で Commit を開く）" \
  localized_value_is "$APP" ja ServicesMenu "Open Commit in Terrapin" "Terrapin で Commit を開く"

echo "== 8. 画面キャプチャ（取れた場合のみ）"
sleep 2
if screencapture -x "$OUT/screen.png" >> "$OUT/commands.log" 2>&1 && [ -s "$OUT/screen.png" ]; then
  record INFO "画面キャプチャを保存した"
else
  record INFO "画面キャプチャは取れなかった"
fi
record INFO "ショートカットメニューの表示と押下は自動では確認していない"

echo "== 9. Finder の画面テスト用の状態（Scripts/finder-ui-test.sh が使う）"
# 画面テストの実行役はサンドボックスの中で動き、監視フォルダに書けないため、ここで用意しておく。
# 監視フォルダの中に、変更・追加・未追跡・変更なしのファイルを 1 つずつ持つリポジトリと、リポジトリではないフォルダを作る。
FINDER_REPO="$WATCHED/finder-shop"
FINDER_OUTSIDE="$WATCHED/finder-outside"
rm -rf "$FINDER_REPO" "$FINDER_OUTSIDE"
mkdir -p "$FINDER_REPO" "$FINDER_OUTSIDE"
finder_git() { git -C "$FINDER_REPO" -c user.name="Test User" -c user.email="test@example.invalid" "$@" >> "$OUT/commands.log" 2>&1; }
finder_ready=1
echo "v1" > "$FINDER_REPO/README.md"
echo "v1" > "$FINDER_REPO/CartView.swift"
finder_git init -b main || finder_ready=""
finder_git add -A || finder_ready=""
finder_git commit -m "first" || finder_ready=""
echo "v2" > "$FINDER_REPO/CartView.swift"            # 変更
echo "new" > "$FINDER_REPO/BadgeLabel.swift"         # 追加（ステージ済み）
finder_git add BadgeLabel.swift || finder_ready=""
echo "memo" > "$FINDER_REPO/memo.txt"                # 未追跡
echo "outside" > "$FINDER_OUTSIDE/readme.txt"        # リポジトリの外
git -C "$FINDER_REPO" status --porcelain > "$OUT/finder-state.txt" 2>&1
cat "$OUT/finder-state.txt"
if [ -n "$finder_ready" ] && grep -q "^ M CartView.swift" "$OUT/finder-state.txt" && grep -q "^A  BadgeLabel.swift" "$OUT/finder-state.txt" \
   && grep -q "^?? memo.txt" "$OUT/finder-state.txt"; then
  record PASS "Finder の画面テスト用のリポジトリ（変更・追加・未追跡）を用意した"
else
  record FAIL "Finder の画面テスト用のリポジトリ（変更・追加・未追跡）を用意した"
fi

show_log > "$OUT/terrapin.log"
log show --last 15m --predicate 'process == "pkd" OR process == "FinderSyncExtensionHost" OR eventMessage CONTAINS[c] "terrapin"' 2>/dev/null | tail -n 400 > "$OUT/system.log"

echo
echo "===== 結果 ====="
cat "$SUMMARY"
echo "失敗: $failures 件"
exit "$failures"
