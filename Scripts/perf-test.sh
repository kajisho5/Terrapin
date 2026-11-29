#!/bin/bash
# 大きなリポジトリでの状態読み取りの速度とメモリを測り、perf-output/ に結果を出す。
#
#   Scripts/perf-test.sh
#   TERRAPIN_PERF_SIZES=1000,5000 Scripts/perf-test.sh   # ファイル数を変える（既定は 10000,100000）
#
# 出力:
#   perf-output/perf.txt  PERF の行だけ
#   perf-output/perf.md   機械の情報と Markdown の表
#   perf-output/raw.log   swift test の出力全部（失敗の調査用）
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/perf-output"
mkdir -p "$OUT"
: > "$OUT/perf.txt"

cd "$ROOT/Packages/TerrapinCore"
set +e
TERRAPIN_PERF=1 swift test --filter PerformanceMeasurementTests 2>&1 | tee "$OUT/raw.log"
STATUS=${PIPESTATUS[0]}
set -e

grep '^PERF ' "$OUT/raw.log" > "$OUT/perf.txt" || true
if [ "$STATUS" -ne 0 ]; then
    echo "swift test が失敗した（終了コード ${STATUS}）。$OUT/raw.log を見てください" >&2
    exit "$STATUS"
fi
if [ ! -s "$OUT/perf.txt" ]; then
    echo "PERF の行が 1 つも出なかった（テストが飛ばされた可能性）。$OUT/raw.log を見てください" >&2
    exit 1
fi

# 機械の情報。
GIT_VERSION="$(git --version 2>&1 || echo '取得できない')"
UNAME="$(uname -a)"
if command -v sysctl >/dev/null 2>&1 && [ "$(uname -s)" = "Darwin" ]; then
    CPUS="$(sysctl -n hw.ncpu)"
    SW_VERS="$(sw_vers 2>&1 | tr '\n' ' ')"
else
    CPUS="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN)"
    SW_VERS=""
fi

{
    echo "# 計測結果"
    echo
    echo "- 日時: $(date -u '+%Y-%m-%d %H:%M:%S') UTC"
    echo "- git: $GIT_VERSION"
    echo "- uname: $UNAME"
    [ -n "$SW_VERS" ] && echo "- sw_vers: $SW_VERS"
    echo "- CPU 数: $CPUS"
    echo "- 測定はそれぞれ 3 回の中央値。最大メモリはプロセス全体の最大値で、小さいサイズから順に測るため後のほど大きく出る。"
    echo "- git_status_<設定>_<読み方>: nolock はアプリと同じ --no-optional-locks 付き、locked は外したもの（索引へ書き戻せる）、nolock_primed は locked の後に書き戻された索引のまま nolock で読んだもの。補足の untr / fsmn は索引に untracked cache / fsmonitor の拡張があるか。seconds=NA はその環境で使えなかったもの。"
    echo
    echo "| 項目 | ファイル数 | 秒 | 補足 |"
    echo "| --- | ---: | ---: | --- |"
    # 行の形: PERF <項目> files=<N> seconds=<秒> [key=value ...]
    awk '
        {
            item = $2; files = ""; seconds = ""; extra = ""
            for (i = 3; i <= NF; i++) {
                if ($i ~ /^files=/)        { files = substr($i, 7) }
                else if ($i ~ /^seconds=/) { seconds = substr($i, 9) }
                else                       { extra = extra (extra == "" ? "" : " ") $i }
            }
            gsub(/\|/, "\\|", extra)
            printf "| %s | %s | %s | %s |\n", item, files, seconds, extra
        }
    ' "$OUT/perf.txt"
} > "$OUT/perf.md"

echo "出力しました: $OUT/perf.txt $OUT/perf.md"
