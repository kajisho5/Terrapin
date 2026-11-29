#!/usr/bin/env python3
"""Finder のツールバー項目に出すテンプレート画像（単色の六角形）を作る。

標準ライブラリだけで PNG を書く。黒＋透明度だけの画像にして、Asset Catalog でテンプレート指定する
（色は Finder がライト・ダークに合わせて付ける）。形は App/Sources/UI/BadgeIcon.swift の Hexagon と同じ
（頂点が上下、外周から 6% 内側）。中に小さな六角形の穴をあけ、甲羅らしく見せる。

使い方: python3 Scripts/make-toolbar-icon.py
"""

import json
import os
import struct
import zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IMAGESET = os.path.join(ROOT, "FinderSyncExtension", "Resources", "Assets.xcassets", "toolbar-terrapin.imageset")
NAME = "toolbar-terrapin"
POINTS = 16
SUBSAMPLES = 4  # 1 ピクセルを 4x4 に分けて縁をなめらかにする


def hexagon(cx, cy, width, height):
    """頂点が上下にある六角形の頂点（時計回り）。"""
    left, right = cx - width / 2, cx + width / 2
    top, bottom = cy - height / 2, cy + height / 2
    quarter = height / 4
    return [(cx, top), (right, top + quarter), (right, bottom - quarter), (cx, bottom), (left, bottom - quarter), (left, top + quarter)]


def inside(point, polygon):
    x, y = point
    result = False
    j = len(polygon) - 1
    for i, (xi, yi) in enumerate(polygon):
        xj, yj = polygon[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
            result = not result
        j = i
    return result


def render(size):
    inset = size * 0.06
    outer = hexagon(size / 2, size / 2, size - inset * 2, size - inset * 2)
    hole = hexagon(size / 2, size / 2, size * 0.38, size * 0.38)
    rows = []
    for py in range(size):
        row = bytearray()
        for px in range(size):
            hits = 0
            for sy in range(SUBSAMPLES):
                for sx in range(SUBSAMPLES):
                    point = (px + (sx + 0.5) / SUBSAMPLES, py + (sy + 0.5) / SUBSAMPLES)
                    if inside(point, outer) and not inside(point, hole):
                        hits += 1
            alpha = round(255 * hits / (SUBSAMPLES * SUBSAMPLES))
            row += bytes((0, 0, 0, alpha))
        rows.append(bytes(row))
    return rows


def png(size, rows):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)  # 8 ビット RGBA
    raw = b"".join(b"\x00" + row for row in rows)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def main():
    os.makedirs(IMAGESET, exist_ok=True)
    images = []
    for scale in (1, 2):
        size = POINTS * scale
        filename = f"{NAME}.png" if scale == 1 else f"{NAME}@{scale}x.png"
        with open(os.path.join(IMAGESET, filename), "wb") as handle:
            handle.write(png(size, render(size)))
        images.append({"idiom": "mac", "scale": f"{scale}x", "filename": filename})
    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "template"},
    }
    with open(os.path.join(IMAGESET, "Contents.json"), "w") as handle:
        json.dump(contents, handle, indent=2)
        handle.write("\n")
    print(f"wrote {IMAGESET}")


if __name__ == "__main__":
    main()
