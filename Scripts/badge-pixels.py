#!/usr/bin/env python3
"""画面キャプチャ（PNG）の中に、Finder 拡張のバッジの色の画素がいくつあるかを数える。

Finder 拡張のバッジは画面には描かれるが、アクセシビリティの情報には出ない。そのため、表示の確認は
画面キャプチャの画素で行う。色は FinderSyncExtension/Resources/Assets.xcassets の badge-*.png
（@2x）から、不透明な画素でいちばん多い色を取る。標準ライブラリだけで PNG を読む。

使い方:
  python3 Scripts/badge-pixels.py colors
      バッジごとの色（R G B）を出す。
  python3 Scripts/badge-pixels.py count <画面.png> [--region 左,上,右,下] [--screen-width 幅] [--tolerance 差]
      バッジごとに、色の近い画素の数を「<状態> <数>」の行で出す。
      --region は画面上の範囲（ポイント。Finder の `bounds of window` と同じ左上原点）。
      --screen-width は画面の幅（ポイント）。PNG の幅との比で、Retina などの倍率を求める。
      --tolerance は R・G・B それぞれの差の上限（既定 28。色の管理や縁のなめらかさによるずれを許す）。
"""

import os
import struct
import sys
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "FinderSyncExtension", "Resources", "Assets.xcassets")
STATES = ["conflict", "modified", "added", "untracked", "clean", "ignored"]
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


class PNGError(Exception):
    pass


def read_png(path):
    """PNG を読み、(幅, 高さ, 1 画素あたりのバイト数, 行ごとの bytes の一覧) を返す。
    8 ビットの RGB・RGBA・グレー・グレー＋透明度で、インターレースなしのものだけを読む。"""
    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(PNG_SIGNATURE):
        raise PNGError(f"{path}: PNG ではない")
    position = len(PNG_SIGNATURE)
    header = None
    compressed = []
    while position < len(data):
        if position + 8 > len(data):
            raise PNGError(f"{path}: チャンクが途中で切れている")
        length, kind = struct.unpack(">I4s", data[position:position + 8])
        body = data[position + 8:position + 8 + length]
        position += 12 + length
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            compressed.append(body)
        elif kind == b"IEND":
            break
    if header is None:
        raise PNGError(f"{path}: IHDR が無い")
    width, height, depth, color_type, _, _, interlace = header
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(color_type)
    if depth != 8 or channels is None or interlace != 0:
        raise PNGError(f"{path}: 読めない形式（ビット数 {depth}、色の種類 {color_type}、インターレース {interlace}）")
    raw = zlib.decompress(b"".join(compressed))
    stride = width * channels
    rows = []
    previous = bytearray(stride)
    offset = 0
    for _ in range(height):
        kind = raw[offset]
        line = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += 1 + stride
        unfilter(kind, line, previous, channels)
        rows.append(bytes(line))
        previous = line
    return width, height, channels, rows


def unfilter(kind, line, previous, bpp):
    """PNG の行のフィルタを外す（その場で書き換える）。"""
    if kind == 0:
        return
    for i in range(len(line)):
        left = line[i - bpp] if i >= bpp else 0
        up = previous[i]
        if kind == 1:
            line[i] = (line[i] + left) & 0xFF
        elif kind == 2:
            line[i] = (line[i] + up) & 0xFF
        elif kind == 3:
            line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
        elif kind == 4:
            upper_left = previous[i - bpp] if i >= bpp else 0
            estimate = left + up - upper_left
            pa, pb, pc = abs(estimate - left), abs(estimate - up), abs(estimate - upper_left)
            if pa <= pb and pa <= pc:
                predictor = left
            elif pb <= pc:
                predictor = up
            else:
                predictor = upper_left
            line[i] = (line[i] + predictor) & 0xFF
        else:
            raise PNGError(f"知らないフィルタ {kind}")


def pixel(row, x, channels):
    """(R, G, B, 透明度) を返す。"""
    i = x * channels
    if channels == 1:
        value = row[i]
        return value, value, value, 255
    if channels == 2:
        value = row[i]
        return value, value, value, row[i + 1]
    if channels == 3:
        return row[i], row[i + 1], row[i + 2], 255
    return row[i], row[i + 1], row[i + 2], row[i + 3]


def badge_color(state):
    """バッジ画像の、不透明な画素でいちばん多い色。白・黒に近い色（中の記号や縁）は除く。
    未追跡（untracked）と無視（ignored）は灰色なので、Finder の画面の灰色と区別しにくい。判定には使わず参考にとどめる。"""
    path = os.path.join(ASSETS, f"badge-{state}.imageset", f"badge-{state}@2x.png")
    width, height, channels, rows = read_png(path)
    counts = {}
    for row in rows:
        for x in range(width):
            r, g, b, a = pixel(row, x, channels)
            if a < 250:
                continue
            if max(r, g, b) - min(r, g, b) < 16 and (min(r, g, b) > 225 or max(r, g, b) < 30):
                continue  # 白い記号・黒い縁は数えない
            key = (r, g, b)
            counts[key] = counts.get(key, 0) + 1
    if not counts:
        raise PNGError(f"{path}: 不透明な色の画素が無い")
    return max(counts.items(), key=lambda item: item[1])[0]


def count(path, region, screen_width, tolerance):
    width, height, channels, rows = read_png(path)
    scale = width / screen_width if screen_width else 1.0
    if region:
        left, top, right, bottom = (int(round(value * scale)) for value in region)
        left, top = max(0, left), max(0, top)
        right, bottom = min(width, right), min(height, bottom)
    else:
        left, top, right, bottom = 0, 0, width, height
    if right <= left or bottom <= top:
        raise PNGError(f"範囲が画像の外: {region}（倍率 {scale:.2f}、画像 {width}x{height}）")
    colors = {state: badge_color(state) for state in STATES}
    totals = {state: 0 for state in STATES}
    for y in range(top, bottom):
        row = rows[y]
        for x in range(left, right):
            r, g, b, _ = pixel(row, x, channels)
            for state, (cr, cg, cb) in colors.items():
                if abs(r - cr) <= tolerance and abs(g - cg) <= tolerance and abs(b - cb) <= tolerance:
                    totals[state] += 1
    print(f"# image {width}x{height} scale {scale:.2f} region {left},{top},{right},{bottom} tolerance {tolerance}")
    for state in STATES:
        print(f"{state} {totals[state]}")


def main(argv):
    if len(argv) < 2 or argv[1] not in ("colors", "count"):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        if argv[1] == "colors":
            for state in STATES:
                r, g, b = badge_color(state)
                print(f"{state} {r} {g} {b}")
            return 0
        if len(argv) < 3:
            print("count には画像の場所が要る", file=sys.stderr)
            return 2
        region, screen_width, tolerance = None, None, 28
        options = argv[3:]
        while options:
            name = options.pop(0)
            if not options:
                print(f"{name} の値が無い", file=sys.stderr)
                return 2
            value = options.pop(0)
            if name == "--region":
                region = [float(part) for part in value.split(",")]
                if len(region) != 4:
                    print("--region は 左,上,右,下 の 4 つ", file=sys.stderr)
                    return 2
            elif name == "--screen-width":
                screen_width = float(value)
            elif name == "--tolerance":
                tolerance = int(value)
            else:
                print(f"知らない指定: {name}", file=sys.stderr)
                return 2
        count(argv[2], region, screen_width, tolerance)
        return 0
    except (PNGError, OSError, ValueError, zlib.error) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
