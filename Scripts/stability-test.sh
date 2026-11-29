#!/bin/bash
# 長い時間動かしたときの安定性を確かめる（Issue #20）。
# 前提: Scripts/smoke-test.sh を先に実行し、アプリを ~/Applications に入れ、常駐を登録し、
#       Finder 拡張を有効にして監視フォルダ（~/terrapin-smoke）を Finder で開いてあること。
# 使い方: Scripts/stability-test.sh [結果の出力先]
# 確かめること:
#   1. 常駐を kill -9 で落としても、次の問い合わせで launchd が起動し直し、バッジの更新が動く（5 回）
#   2. Finder 拡張を落としても、Finder が起動し直し、常駐との通信が再開する
#   3. 書き換え・コミット・ブランチの切り替えを 300 回ほど続けても、メモリが増え続けず、止めれば CPU も落ち着く
#   4. 画面を 10 個続けて開いても常駐が落ちない
# ランナーには画面操作の許可が無い前提なので、System Events は使わない。
set -uo pipefail

OUT="${1:-smoke-output}"
ID="com.seventh-well.terrapin"
LABEL="$ID.agent"
APP="$HOME/Applications/Terrapin.app"
BIN="$APP/Contents/MacOS/Terrapin"
# Finder 拡張の実行ファイル（project.yml のターゲット名 TerrapinFinderSync がそのまま名前になる）。
EXT_EXEC="TerrapinFinderSync.appex/Contents/MacOS/TerrapinFinderSync"
DOMAIN="gui/$(id -u)"
WATCHED="$HOME/terrapin-smoke"
REPO="$WATCHED/sample-shop"
STRESS="$WATCHED/stress-garden"

# --- しきい値 ---
# メモリ: 最後の値が「最初の 2 倍」かつ「最初 +150MB」を両方超えたら FAIL。
#   2 倍だけだと、最初が小さい（数十 MB）ときに、キャッシュの温まりや割り当ての都合による増え方でも落ちてしまう。
#   +150MB だけだと、最初から大きいときの割合としての増え方を見逃す。両方を超えたときだけ「漏れている」とみなす。
#   150MB は、30 リポジトリ分の状態（RepositoryStore.maxRepositories）や追跡ファイルの一覧を持っても届かない大きさ。
MEM_RATIO_LIMIT=2
MEM_EXTRA_LIMIT_KB=$((150 * 1024))
# CPU: 操作を止めて落ち着いたあとの 15 秒で使った CPU 時間が 1.5 秒（10%）を超えたら空回りとみなす。
IDLE_SECONDS=15
IDLE_CPU_LIMIT_CS=150
# 書き換え・コミット・ブランチの切り替えの合計回数と、1 回ごとの待ち（秒）。
STRESS_OPS=300
STRESS_PAUSE=0.25

mkdir -p "$OUT"
SUMMARY="$OUT/stability.txt"
CMDLOG="$OUT/stability-commands.log"
MEMLOG="$OUT/stability-memory.txt"
: > "$SUMMARY"
: > "$CMDLOG"
: > "$MEMLOG"
failures=0
# このスクリプトの開始時刻。ログはここから後だけを見る（smoke-test.sh のログと混ぜないため）。
START="$(date '+%Y-%m-%d %H:%M:%S')"
started_at="$(date +%s)"

record() { # record <PASS|FAIL|INFO> <説明>
  echo "$1  $2" | tee -a "$SUMMARY"
  if [ "$1" = "FAIL" ]; then failures=$((failures + 1)); fi
}
check() { # check <説明> <コマンド...>
  local name="$1"; shift
  if "$@" >> "$CMDLOG" 2>&1; then record PASS "$name"; else record FAIL "$name"; fi
}
show_log() {
  log show --start "$START" --info --debug --predicate "subsystem == \"$ID\"" 2>/dev/null
}
count_log() { # count_log <探す文字列> … 開始からの出現回数
  show_log | grep -cF "$1" || true
}
count_changed_refresh() { # 状態が実際に変わった読み直しの回数
  show_log | grep -F "refreshed in" | grep -cF "changed: true" || true
}
agent_pid() { # launchd が把握している常駐プロセスの番号（動いていなければ空）
  launchctl print "$DOMAIN/$LABEL" 2>/dev/null | awk '$1 == "pid" && $2 == "=" { print $3; exit }'
}
extension_pid() { # Finder 拡張のプロセスの番号（いちばん新しいもの。無ければ空）
  pgrep -n -f "$EXT_EXEC" 2>/dev/null || true
}
rss_kb() { # rss_kb <pid> … 実メモリ（KB）。プロセスが無ければ空
  if [ -n "$1" ]; then ps -o rss= -p "$1" 2>/dev/null | tr -d ' '; fi
}
cpu_cs() { # cpu_cs <pid> … これまでに使った CPU 時間（1/100 秒）。ps の「分:秒.小数」を足し上げる
  if [ -n "$1" ]; then
    ps -o time= -p "$1" 2>/dev/null | tr -d ' ' | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%d\n", s * 100 + 0.5 }'
  fi
}
wait_until_increased() { # wait_until_increased <秒> <数える関数と引数...> … 呼び出し前の値より増えるまで待つ
  local limit="$1"; shift
  local before="$WAIT_BASE" i=0 now
  while [ "$i" -lt "$limit" ]; do
    now="$("$@")"
    if [ "${now:-0}" -gt "$before" ]; then return 0; fi
    sleep 2; i=$((i + 2))
  done
  return 1
}
wait_for_new_agent() { # wait_for_new_agent <秒> <前の pid> … 別の pid で常駐が動き出すまで待つ
  local i=0 now
  while [ "$i" -lt "$1" ]; do
    now="$(agent_pid)"
    if [ -n "$now" ] && [ "$now" != "$2" ]; then return 0; fi
    sleep 1; i=$((i + 1))
  done
  return 1
}
wait_for_agent_down() { # wait_for_agent_down <秒>
  local i=0
  while [ "$i" -lt "$1" ]; do
    if [ -z "$(agent_pid)" ]; then return 0; fi
    sleep 1; i=$((i + 1))
  done
  return 1
}
ensure_agent() { # 常駐が動いていなければ --ping で起動する
  if [ -z "$(agent_pid)" ]; then "$BIN" --ping >> "$CMDLOG" 2>&1; sleep 1; fi
}
elapsed() { echo "$(( $(date +%s) - started_at ))"; }

if [ ! -x "$BIN" ]; then
  record FAIL "アプリが $APP に入っている（先に smoke-test.sh を実行する）"
  exit 1
fi
if [ ! -d "$REPO/.git" ]; then
  record FAIL "疎通確認のサンプルリポジトリがある（先に smoke-test.sh を実行する）"
  exit 1
fi
ensure_agent

echo "== 1. 常駐の強制終了からの立ち直り（5 回）"
# 常駐は KeepAlive を持たないので、落ちたあとは次の問い合わせで launchd が起動し直す。
# 起動し直した常駐はリポジトリを何も覚えていないので、Finder で新しいフォルダを開いて
# 拡張から問い合わせを起こす（これで監視が始まる）。開くフォルダは無視される build/ の下に作り、
# git の状態を変えないようにする。
NOTE="$REPO/recover-note.txt"
for round in 1 2 3 4 5; do
  old="$(agent_pid)"
  if [ -z "$old" ]; then
    record FAIL "[$round 回目] 落とす前に常駐が動いている"
    ensure_agent
    continue
  fi
  kill -9 "$old" >> "$CMDLOG" 2>&1
  if wait_for_agent_down 10; then
    record PASS "[$round 回目] kill -9 で常駐が止まった（pid ${old}）"
  else
    record FAIL "[$round 回目] kill -9 で常駐が止まった（pid ${old}）"
  fi
  dir="$REPO/build/recover-$round"
  mkdir -p "$dir"
  open "$dir" >> "$CMDLOG" 2>&1
  how="拡張からの問い合わせ"
  if ! wait_for_new_agent 20 "$old"; then
    how="--ping"
    "$BIN" --ping >> "$CMDLOG" 2>&1
    wait_for_new_agent 10 "$old"
  fi
  new="$(agent_pid)"
  echo "[$round] pid: $old -> ${new:-なし}（${how}）" >> "$CMDLOG"
  if [ -n "$new" ] && [ "$new" != "$old" ]; then
    record PASS "[$round 回目] launchd が常駐を起動し直した（${how}、pid ${new}）"
  else
    record FAIL "[$round 回目] launchd が常駐を起動し直した"
    continue
  fi
  sleep 3   # 拡張の問い合わせで状態を読み込み、ファイル監視が始まるのを待つ
  # 未追跡のファイルを足す・消すを交互に行い、毎回「状態が変わった」読み直しになるようにする。
  WAIT_BASE="$(count_changed_refresh)"
  if [ -f "$NOTE" ]; then rm -f "$NOTE"; else echo "round $round" > "$NOTE"; fi
  if ! wait_until_increased 12 count_changed_refresh; then
    # 監視の開始より書き換えが早かった場合に備えて、もう一度だけ書き換える。
    if [ -f "$NOTE" ]; then rm -f "$NOTE"; else echo "round $round retry" > "$NOTE"; fi
    wait_until_increased 12 count_changed_refresh
  fi
  if [ "$(count_changed_refresh)" -gt "$WAIT_BASE" ]; then
    record PASS "[$round 回目] 起動し直したあと、保存からバッジ更新までの読み直しが動く"
  else
    record FAIL "[$round 回目] 起動し直したあと、保存からバッジ更新までの読み直しが動く"
  fi
done
rm -f "$NOTE"
record INFO "ここまで $(elapsed) 秒"

echo "== 2. Finder 拡張の立ち直り"
ensure_agent
host_before="$(agent_pid)"
ext_old="$(extension_pid)"
if [ -z "$ext_old" ]; then
  record FAIL "落とす前に Finder 拡張のプロセスが動いている"
else
  record PASS "落とす前に Finder 拡張のプロセスが動いている（pid ${ext_old}）"
  launched_before="$(count_log "extension launched")"
  pong_before="$(count_log "extension] ping -> pong")"
  folders_before="$(count_log "watched folders applied")"
  status_before=$(( $(count_log "badges applied") + $(count_log "menu context: ") ))
  pkill -9 -f "$EXT_EXEC" >> "$CMDLOG" 2>&1
  sleep 2
  check "Finder 拡張のプロセスが止まった" test "$(extension_pid)" != "$ext_old"
  WAIT_BASE="$launched_before"
  if ! wait_until_increased 20 count_log "extension launched"; then
    # Finder が自分から起動し直さないときは、フォルダを開いて拡張が要る状況を作る。
    mkdir -p "$REPO/build/extension-restart"
    open "$REPO/build/extension-restart" >> "$CMDLOG" 2>&1
    wait_until_increased 30 count_log "extension launched"
  fi
  ext_new="$(extension_pid)"
  echo "拡張の pid: $ext_old -> ${ext_new:-なし}" >> "$CMDLOG"
  if [ -n "$ext_new" ] && [ "$ext_new" != "$ext_old" ] && [ "$(count_log "extension launched")" -gt "$launched_before" ]; then
    record PASS "Finder が拡張を起動し直した（pid ${ext_new}）"
  else
    record FAIL "Finder が拡張を起動し直した"
  fi
  WAIT_BASE="$pong_before"
  check "起動し直した拡張 → 常駐の ping が pong を返す" wait_until_increased 30 count_log "extension] ping -> pong"
  WAIT_BASE="$folders_before"
  check "起動し直した拡張に監視フォルダが反映される" wait_until_increased 20 count_log "watched folders applied"
  status_count() { echo $(( $(count_log "badges applied") + $(count_log "menu context: ") )); }
  WAIT_BASE="$status_before"
  if ! wait_until_increased 20 status_count; then
    open "$REPO" >> "$CMDLOG" 2>&1
    wait_until_increased 20 status_count
  fi
  check "起動し直した拡張が常駐から状態（バッジか右クリックメニューの状況）を受け取る" test "$(status_count)" -gt "$status_before"
  if [ "$(agent_pid)" = "$host_before" ]; then
    record INFO "拡張を落としても常駐はそのまま（pid ${host_before}）"
  else
    record INFO "拡張を落としたあと常駐の pid が変わった（${host_before:-なし} -> $(agent_pid)）"
  fi
fi
record INFO "ここまで $(elapsed) 秒"

echo "== 3. メモリの増え方（書き換え・コミット・ブランチの切り替えを $STRESS_OPS 回）"
# 架空のリポジトリを監視フォルダ内に作り、Finder で開いて常駐に監視させる。
rm -rf "$STRESS"
mkdir -p "$STRESS/Sources"
stress_git() { git -C "$STRESS" -c user.name="Test User" -c user.email="test@example.invalid" "$@" >> "$CMDLOG" 2>&1; }
stress_git init -b main
for n in 1 2 3 4 5 6 7 8 9 10; do echo "struct Plant$n {}" > "$STRESS/Sources/Plant$n.swift"; done
echo "# 架空の庭アプリ" > "$STRESS/README.md"
stress_git add -A
stress_git commit -q -m "はじめのコミット"
stress_git branch feature/watering
open "$STRESS" >> "$CMDLOG" 2>&1
sleep 5
ensure_agent
host_pid="$(agent_pid)"
ext_pid="$(extension_pid)"
sample_memory() { # sample_memory <見出し>
  local h e
  h="$(rss_kb "$host_pid")"; e="$(rss_kb "$ext_pid")"
  echo "$1  常駐 ${h:-なし} KB（pid ${host_pid:-なし}）  拡張 ${e:-なし} KB（pid ${ext_pid:-なし}）" | tee -a "$MEMLOG"
}
sample_memory "最初"
host_first="$(rss_kb "$host_pid")"
ext_first="$(rss_kb "$ext_pid")"
refresh_first="$(count_log "refreshed in")"
branches=(main feature/watering)
current=0
i=0
while [ "$i" -lt "$STRESS_OPS" ]; do
  case $((i % 3)) in
    0) echo "水やり $i" > "$STRESS/Sources/Plant$(( (i / 3) % 10 + 1 )).swift" ;;   # 書き換え
    1) stress_git add -A; stress_git commit -q -m "水やりの記録 $i" ;;               # コミット
    2) current=$((1 - current)); stress_git switch -q "${branches[$current]}" ;;    # ブランチの切り替え
  esac
  i=$((i + 1))
  if [ "$i" -eq $((STRESS_OPS / 2)) ]; then sample_memory "途中（$i 回）"; fi
  sleep "$STRESS_PAUSE"
done
sample_memory "操作の直後（$i 回）"
refresh_last="$(count_log "refreshed in")"
record INFO "操作のあいだの読み直し: $((refresh_last - refresh_first)) 回"
check "操作のあいだ状態が読み直される" test "$refresh_last" -gt "$refresh_first"
check "操作のあいだ常駐が落ちない（pid が変わらない）" test "$(agent_pid)" = "$host_pid"
check "操作のあいだ拡張が落ちない（pid が変わらない）" test "$(extension_pid)" = "$ext_pid"

# 空回りの確認: 予約済みの読み直し（最大 2 秒待ち）が終わるまで少し待ってから 15 秒間を測る。
sleep 5
idle_refresh_before="$(count_log "refreshed in")"
host_cpu_before="$(cpu_cs "$host_pid")"; ext_cpu_before="$(cpu_cs "$ext_pid")"
sleep "$IDLE_SECONDS"
idle_refresh_after="$(count_log "refreshed in")"
host_cpu_after="$(cpu_cs "$host_pid")"; ext_cpu_after="$(cpu_cs "$ext_pid")"
host_idle_cs=$(( ${host_cpu_after:-0} - ${host_cpu_before:-0} ))
ext_idle_cs=$(( ${ext_cpu_after:-0} - ${ext_cpu_before:-0} ))
echo "止めてからの $IDLE_SECONDS 秒: 常駐 CPU ${host_idle_cs}0 ms、拡張 CPU ${ext_idle_cs}0 ms、読み直し $idle_refresh_before -> $idle_refresh_after" | tee -a "$MEMLOG"
ps -o pid,%cpu,rss,time,comm -p "${host_pid:-1},${ext_pid:-1}" >> "$MEMLOG" 2>&1
check "操作を止めたあとは読み直しが起きない" test "$idle_refresh_after" -eq "$idle_refresh_before"
check "操作を止めたあと常駐の CPU が空回りしない（$IDLE_SECONDS 秒で ${IDLE_CPU_LIMIT_CS}0 ms 以下）" test -n "$host_cpu_after" -a "$host_idle_cs" -le "$IDLE_CPU_LIMIT_CS"
check "操作を止めたあと拡張の CPU が空回りしない（$IDLE_SECONDS 秒で ${IDLE_CPU_LIMIT_CS}0 ms 以下）" test -n "$ext_cpu_after" -a "$ext_idle_cs" -le "$IDLE_CPU_LIMIT_CS"

sample_memory "最後（止めて $IDLE_SECONDS 秒後）"
# shellcheck disable=SC2317  # check から間接に呼ぶ
memory_ok() { # memory_ok <最初 KB> <最後 KB> … 2 倍かつ +150MB を両方超えたら失敗
  local first="$1" last="$2"
  [ -n "$first" ] && [ -n "$last" ] || return 1
  [ "$last" -le $((first * MEM_RATIO_LIMIT)) ] || [ "$last" -le $((first + MEM_EXTRA_LIMIT_KB)) ]
}
host_last="$(rss_kb "$host_pid")"
ext_last="$(rss_kb "$ext_pid")"
check "常駐のメモリが増え続けない（${host_first:-?} KB -> ${host_last:-?} KB）" memory_ok "$host_first" "$host_last"
check "拡張のメモリが増え続けない（${ext_first:-?} KB -> ${ext_last:-?} KB）" memory_ok "$ext_first" "$ext_last"
record INFO "ここまで $(elapsed) 秒"

echo "== 4. 同時の操作（URL で画面を 10 個続けて開く）"
ensure_agent
host_pid="$(agent_pid)"
WAIT_BASE="$(count_log "window opened")"
for spec in "commit|" "log|" "status|" "reflog|" "refs|" "remotes|" "switch|" "stash-pop|" "blame|README.md" "info|README.md"; do
  IFS='|' read -r action selected <<< "$spec"
  url="terrapin://action?name=$action&target=$REPO"
  if [ -n "$selected" ]; then url="$url&selected=$REPO/$selected"; fi
  open "$url" >> "$CMDLOG" 2>&1
done
opened_ok=""
for _ in $(seq 1 20); do
  if [ "$(count_log "window opened")" -ge $((WAIT_BASE + 10)) ]; then opened_ok=1; break; fi
  sleep 3
done
record INFO "開いた画面: $(( $(count_log "window opened") - WAIT_BASE )) 個"
check "続けて送った 10 個の画面がすべて開く" test -n "$opened_ok"
check "画面を続けて開いても常駐が落ちない（pid が変わらない）" test -n "$host_pid" -a "$(agent_pid)" = "$host_pid"
check "画面を開いたあとも常駐に ping が届く" "$BIN" --ping
sleep 2
screencapture -x "$OUT/stability-windows.png" >> "$CMDLOG" 2>&1
# アプリを終わらせずに窓だけを閉じる手段が無いので、常駐を止めて閉じ、次の確認の前に起動し直す。
launchctl kill TERM "$DOMAIN/$LABEL" >> "$CMDLOG" 2>&1
check "開いた画面を閉じるため常駐を止めた" wait_for_agent_down 10
"$BIN" --ping >> "$CMDLOG" 2>&1
check "止めた常駐が次の接続で起動し直す" wait_for_new_agent 10 "$host_pid"

show_log > "$OUT/stability.log"
record INFO "所要時間 $(elapsed) 秒"

echo
echo "===== 結果（安定性） ====="
cat "$SUMMARY"
echo "失敗: $failures 件"
exit "$failures"
