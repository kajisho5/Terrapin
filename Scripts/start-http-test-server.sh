#!/bin/bash
# CI の画面テストの前に、認証つきの git の HTTP のテスト用サーバー（Scripts/test-git-http-server.py）を立てる。
# 使い方（リポジトリの最上位で）: Scripts/start-http-test-server.sh <フォルダ>
#         止めるとき:              Scripts/start-http-test-server.sh --stop
#
# 画面テストの実行役はサンドボックスの中で動き、127.0.0.1 で待ち受けられないので、先にここで立てる
# （LFS のサーバーと同じ理由）。<フォルダ> には port・auth.log・server.err・root・template.git ができ、
# 実行役は環境変数 TERRAPIN_UITEST_HTTP_SERVER（ci.yml では TEST_RUNNER_ を付けて渡す）でその場所を知る。
#
# macOS の「ローカルネットワーク」の許可の窓（Issue #98）を出さないための作り:
# - サーバーは launchd のデーモン（system の領域）として、この実行機の利用者の権限で動かす（UserName）。
#   Apple の TN3179 は「macOS automatically allows local network access by: Any daemon started by launchd」と書く
#   （https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy の
#   「macOS considerations」）。root で動かす方法と違い、作るファイルの持ち主は今までと同じ利用者のまま。
#   なお、UserName を付けたデーモンもこの例外に入るか、デーモンが作る子プロセス（git-http-backend）も入るかは、
#   TN3179 に書かれていない（推測。Mac の実行機の記録で確かめる）。
# - 待ち受けまで子プロセスを作らない（template.git と git-http-backend の場所は、ここで先に用意して渡す）。
#   待ち受けの前の処理は、窓を出していない LFS のサーバーと同じになる。
# - 画面テストの前に、ここで認証つきの要求を 1 回送る（サーバーが子プロセスの git を作る形を、画面テストより前に通す）。
#   そのあとで許可を求める窓が出ていないかを確かめ（Scripts/check-system-dialogs.sh）、出ていれば失敗で終わる
#   （画面テストに進ませず、ほかのテストを黙って覆わせない）。
#
# 終了コード: 0 = 窓は出ていない（サーバーが待ち受けなかったときも 0。そのときは画面テストの認証の 2 本が、飛ばされずに
# 失敗する）、1 = 許可を求める窓が出た・使い方の誤り。判定できなかったときは警告を出して 0。
set -u

LABEL="terrapin-ci.http-test-server"
DAEMON_PLIST="/Library/LaunchDaemons/${LABEL}.plist"

if [ "${1:-}" = "--stop" ]; then
  sudo -n launchctl bootout "system/${LABEL}" 2> /dev/null || true
  sudo -n rm -f "$DAEMON_PLIST"
  exit 0
fi
if [ "$#" -ne 1 ]; then
  echo "使い方: $0 <フォルダ> | --stop" >&2
  exit 1
fi

mkdir -p "$1/root" || exit 1
FOLDER="$(cd "$1" && pwd -P)"
REPOSITORY="$(pwd -P)"
TEMPLATE="$FOLDER/template.git"
STEP_LOG="$FOLDER/start.log"
: > "$STEP_LOG"
: > "$FOLDER/auth.log"
: > "$FOLDER/server.err"
rm -f "$FOLDER/port"

note() { # note <文>  画面（実行の記録）と start.log の両方に書く
  echo "$1"
  echo "$(date '+%H:%M:%S') $1" >> "$STEP_LOG"
}

# 1. リポジトリの元（main に README.md だけのコミットが 1 つ。名前と日時は固定の架空のもの）。
rm -rf "$TEMPLATE"
(
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME="Test User" GIT_AUTHOR_EMAIL=test@example.invalid GIT_AUTHOR_DATE=2026-01-01T09:00:00+0900
  export GIT_COMMITTER_NAME="Test User" GIT_COMMITTER_EMAIL=test@example.invalid GIT_COMMITTER_DATE=2026-01-01T09:00:00+0900
  git init --quiet --bare -b main "$TEMPLATE" &&
  blob="$(printf '# sample-shop\n' | git --git-dir "$TEMPLATE" hash-object -w --stdin)" &&
  tree="$(printf '100644 blob %s\tREADME.md\n' "$blob" | git --git-dir "$TEMPLATE" mktree)" &&
  commit="$(git --git-dir "$TEMPLATE" commit-tree "$tree" -m first)" &&
  git --git-dir "$TEMPLATE" update-ref refs/heads/main "$commit"
) || { echo "::error::template.git を作れない"; exit 1; }
note "template.git: $(GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git --git-dir "$TEMPLATE" rev-parse main)"

BACKEND="$(git --exec-path)/git-http-backend"
PYTHON="$(command -v python3)"
note "git: $(command -v git)（$(git --version)）"
note "git-http-backend: ${BACKEND}"
note "python3: ${PYTHON}（$("$PYTHON" -I -c 'import sys; print(sys.version.split()[0], sys.executable)')）"

# 2. launchd のデーモンの設定を作る（plistlib で書く。パスに記号があっても壊れない）。
"$PYTHON" -I - "$FOLDER/launchd.plist" "$LABEL" "$(id -un)" "$(id -gn)" "$REPOSITORY" "$FOLDER" \
  "${PATH}" "${HOME}" "$PYTHON" "$BACKEND" <<'PY' || { echo "::error::launchd の設定を作れない"; exit 1; }
import plistlib
import sys

path, label, user, group, repository, folder, search_path, home, python, backend = sys.argv[1:]
job = {
    "Label": label,
    "UserName": user,
    "GroupName": group,
    "ProgramArguments": [
        python, "-I", repository + "/Scripts/test-git-http-server.py",
        "--root", folder + "/root", "--user", "sample-user", "--password", "sample-pass-123",
        "--template", folder + "/template.git", "--http-backend", backend,
        "--port-file", folder + "/port", "--log", folder + "/auth.log", "--lifetime", "5400",
    ],
    "WorkingDirectory": repository,
    "EnvironmentVariables": {"PATH": search_path, "HOME": home},
    "StandardInPath": "/dev/null",
    "StandardOutPath": folder + "/server.err",
    "StandardErrorPath": folder + "/server.err",
    "RunAtLoad": True,
    "KeepAlive": False,
    # 作るファイルを、実行役（同じ利用者のサンドボックス）が読めるように（022）。
    "Umask": 18,
}
with open(path, "wb") as output:
    plistlib.dump(job, output)
PY

# 3. デーモンとして起動する（前の実行の残りがあれば先に外す）。
sudo -n launchctl bootout "system/${LABEL}" > /dev/null 2>&1 || true
# 記録（start.log）は、この利用者の権限で書く（sudo の出力をこちらで受け取って足す）。
# shellcheck disable=SC2024
if ! sudo -n install -o root -g wheel -m 644 "$FOLDER/launchd.plist" "$DAEMON_PLIST" >> "$STEP_LOG" 2>&1 ||
   ! sudo -n launchctl bootstrap system "$DAEMON_PLIST" >> "$STEP_LOG" 2>&1; then
  echo "::error::認証つきの git の HTTP のテスト用サーバーを launchd のデーモンとして起動できない（start.log を見る）"
  cat "$STEP_LOG"
fi

for _ in $(seq 50); do [ -f "$FOLDER/port" ] && break; sleep 0.2; done
SERVER_PID="$(pgrep -f "$REPOSITORY/Scripts/test-git-http-server.py" | head -n 1)"
note "サーバーのプロセス: ${SERVER_PID:-無し}"
if [ -n "$SERVER_PID" ]; then
  ps -o pid,ppid,user,stat,etime,command -p "$SERVER_PID" >> "$STEP_LOG" 2>&1
fi
# shellcheck disable=SC2024
sudo -n launchctl print "system/${LABEL}" >> "$STEP_LOG" 2>&1 || true

if [ -f "$FOLDER/port" ]; then
  PORT="$(cat "$FOLDER/port")"
  note "port: ${PORT}"
  # 4. 認証つきの要求を 1 回（リポジトリ warm-up.git はサーバーが template.git から写して作る）。30 秒で打ち切る。
  if GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
     GIT_HTTP_LOW_SPEED_LIMIT=1 GIT_HTTP_LOW_SPEED_TIME=30 \
     git ls-remote "http://sample-user:sample-pass-123@127.0.0.1:${PORT}/warm-up.git" main >> "$STEP_LOG" 2>&1; then
    note "認証つきの要求に答えた"
  else
    echo "::error::認証つきの git の HTTP のテスト用サーバーが、認証つきの要求に答えない（start.log・server.err を見る）"
  fi
else
  # 待ち受けないときは止めずに進む。画面テストの認証の 2 本が、理由を書いて失敗する（飛ばさない）。
  echo "::error::認証つきの git の HTTP のテスト用サーバーが 10 秒たっても待ち受けを始めない（server.err を見る）"
  if [ -n "$SERVER_PID" ]; then
    # どこで止まっているか（呼び出しの履歴）を server.err に書かせる（faulthandler の SIGUSR1）。
    kill -USR1 "$SERVER_PID" 2> /dev/null && sleep 1
  fi
fi
echo "--- server.err"
cat "$FOLDER/server.err"
echo "--- auth.log"
cat "$FOLDER/auth.log"

# 5. 許可の窓は、操作のすぐあとではなく少し遅れて出ることがあるので、3 秒待ってから見る。
sleep 3
Scripts/check-system-dialogs.sh "$FOLDER/dialogs" after-server-start
case $? in
  0) note "許可を求める窓は出ていない" ;;
  1)
    echo "::error::テスト用サーバーを立てたあとに、macOS の許可を求める窓が出た（Issue #98）。画面テストに進まない。記録は $FOLDER/dialogs"
    exit 1
    ;;
  *) echo "::warning::許可を求める窓が出ているかを判定できなかった（$FOLDER/dialogs）" ;;
esac
exit 0
