#!/bin/bash
# macOS が画面に出している、許可を求める窓（ローカルネットワーク・通知など）があるかを確かめて記録する。
# 使い方: Scripts/check-system-dialogs.sh <記録のフォルダ> <場面の名前>
#
# この窓は com.apple.UserNotificationCenter が出す（実行 46348467019 の uitest.log の
# 「Dialog at {{382.0, 118.0}, {260.0, 250.0}} from Application 'com.apple.UserNotificationCenter'」と、
# 実行 46358972920 の画面の「Allow “Python” to find devices on local networks?」が同じ位置と大きさ）。
# 窓が出ていると、画面テストのクリックを覆って落とす（Issue #98）。黙って覆わせないよう、ここで見つけて記録する。
#
# - 窓の有無と中の文字は、テストの外のアクセシビリティ（System Events）で読む（GitHub の macOS の実行機には、
#   osascript に System Events を操作する許可が入っている。Scripts/finder-ui-test.sh と同じ）。
# - <記録のフォルダ>/system-dialogs-<場面>.txt に結果を、screen-<場面>.png に画面全体を残す。
# - 終了コード: 0 = 窓は無い、1 = 窓がある（文字を標準出力にも出す）、2 = 判定できなかった（osascript が失敗した）。
set -u

if [ "$#" -ne 2 ]; then
  echo "使い方: $0 <記録のフォルダ> <場面の名前>" >&2
  exit 2
fi
OUT="$1"
SCENE="$2"
mkdir -p "$OUT"
REPORT="$OUT/system-dialogs-${SCENE}.txt"

screencapture -x "$OUT/screen-${SCENE}.png" > /dev/null 2>&1 || true

# 窓ごとに「window <x>,<y> <幅>x<高さ>」の行と、その中の文字の行（字下げ 2）を返す。窓が無ければ空。
# bash 3.2 は $( ) の中のヒアドキュメントの解析に弱いので、AppleScript はいったんファイルに書いてから渡す。
SCRIPT="$OUT/system-dialogs.applescript"
cat > "$SCRIPT" <<'APPLESCRIPT'
set report to ""
tell application "System Events"
  repeat with p in (every application process whose bundle identifier is "com.apple.UserNotificationCenter")
    repeat with w in (every window of p)
      set report to report & "window"
      try
        set p0 to position of w
        set s0 to size of w
        set report to report & " " & (item 1 of p0) & "," & (item 2 of p0) & " " & (item 1 of s0) & "x" & (item 2 of s0)
      end try
      set report to report & linefeed
      try
        repeat with e in (entire contents of w)
          try
            if class of e is static text then
              set report to report & "  " & ((value of e) as text) & linefeed
            end if
          end try
        end repeat
      end try
    end repeat
  end repeat
end tell
return report
APPLESCRIPT
found="$(osascript "$SCRIPT" 2> "$REPORT.err")"
status=$?
rm -f "$SCRIPT"

{
  echo "場面: ${SCENE}"
  echo "時刻: $(date '+%Y-%m-%d %H:%M:%S')"
} > "$REPORT"
if [ "$status" -ne 0 ]; then
  {
    echo "判定できなかった（osascript の終了コード ${status}）:"
    cat "$REPORT.err"
  } >> "$REPORT"
  rm -f "$REPORT.err"
  cat "$REPORT"
  exit 2
fi
rm -f "$REPORT.err"
if [ -z "$(printf '%s' "$found" | tr -d '[:space:]')" ]; then
  echo "許可を求める窓は無い" >> "$REPORT"
  exit 0
fi
{
  echo "許可を求める窓がある（com.apple.UserNotificationCenter）:"
  printf '%s\n' "$found"
} >> "$REPORT"
cat "$REPORT"
exit 1
