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

echo "== 2. 監視フォルダ（架空のサンプル）"
mkdir -p "$WATCHED/sample-shop/ドキュメント"
echo "sample" > "$WATCHED/sample-shop/README.md"
echo "sample" > "$WATCHED/sample-shop/ドキュメント/設計メモ.md"
echo "sample" > "$WATCHED/sample-shop/scratch notes.txt"
defaults write "$ID" watchedFolders -array "$WATCHED"

echo "== 3. 常駐サービスの登録"
"$BIN" --register-agent > "$OUT/register.txt" 2>&1
register_status=$?
cat "$OUT/register.txt"
if [ "$register_status" -eq 0 ]; then
  record PASS "SMAppService で常駐サービスを登録できる"
else
  record FAIL "SMAppService で常駐サービスを登録できる（終了コード $register_status）"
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
if wait_for_log 30 "badges requested"; then
  record PASS "拡張がバッジを問い合わせる"
else
  record FAIL "拡張がバッジを問い合わせる"
fi

echo "== 7. URL での受け渡し（保険の経路）"
open "terrapin://action?name=poc-url&target=$WATCHED/sample-shop" >> "$OUT/commands.log" 2>&1
if wait_for_log 30 "action poc-url"; then
  record PASS "URL で渡した操作が Host に届く"
else
  record FAIL "URL で渡した操作が Host に届く"
fi

echo "== 8. 画面キャプチャ（取れた場合のみ）"
sleep 2
if screencapture -x "$OUT/screen.png" >> "$OUT/commands.log" 2>&1 && [ -s "$OUT/screen.png" ]; then
  record INFO "画面キャプチャを保存した"
else
  record INFO "画面キャプチャは取れなかった"
fi
record INFO "右クリックメニューの表示と押下は自動では確認していない"

show_log > "$OUT/terrapin.log"
log show --last 15m --predicate 'process == "pkd" OR process == "FinderSyncExtensionHost" OR eventMessage CONTAINS[c] "terrapin"' 2>/dev/null | tail -n 400 > "$OUT/system.log"

echo
echo "===== 結果 ====="
cat "$SUMMARY"
echo "失敗: $failures 件"
exit "$failures"
