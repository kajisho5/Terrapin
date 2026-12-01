#!/usr/bin/env python3
"""画面一覧（CI の gallery ジョブ）の成果物から、README と紹介サイトに載せる画面の絵を写す。

使い方:
  python3 Scripts/update-screenshots.py --language <ja|en> <画面一覧のフォルダ>
  python3 Scripts/update-screenshots.py --language <ja|en> --check

  画面一覧のフォルダは、成果物 `gallery` を展開したフォルダ（中に build/gallery/images がある）か、
  `Scripts/build-gallery.py` の出力先（中に images がある）。絵そのものは Mac の実行機でしか撮れない。

言語ごとの置き場所（ファイル名はどちらの言語も同じ）:
  ja: docs/screenshots/         と site/src/assets/screens/
  en: docs/screenshots/en/      と site/src/assets/screens/en/

  README 用は <画面>-<light|dark>.png（SCREENS の画面すべて）。サイト用は SITE_FILES（Commit の 2 枚と、
  その左上の切り出し、履歴の左上の切り出し）。

写す前に、その言語の絵が画面一覧に全部あるか、切り出す範囲が絵に収まるかを確かめる。1 枚でも欠けていれば
何も書かずに終了コード 1 で終わる（一部だけ新しい絵・言語の混ざった絵にしない）。
--check は、置き場所に 1 組がそろっているかだけを確かめる（そろっていれば 0、欠けていれば 1）。何も書かない。

標準ライブラリだけを使う。
"""

import argparse
import os
import shutil
import struct
import sys
import zlib

REPOSITORY = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APPEARANCES = ("light", "dark")

# README とサイトに載せる画面: 絵の名前 → 言語ごとの画面一覧の id。
# id は UITests/ScreenshotGalleryUITests.swift（ja）と ScreenshotGalleryEnglishReadmeUITests（en）の GalleryShot の id。
SCREENS = {
    "commit": {"ja": "commit", "en": "en-commit"},
    "diff-unified": {"ja": "diff-unified", "en": "en-diff-unified"},
    "status": {"ja": "status", "en": "en-status"},
    "rebase": {"ja": "rebase", "en": "en-rebase"},
    "log": {"ja": "log", "en": "en-log-all"},
    "merge-editor": {"ja": "merge-editor", "en": "en-merge-editor"},
    "settings-badges": {"ja": "settings-badges", "en": "en-settings-badges"},
}

# 言語ごとの置き場所（リポジトリの根からの相対パス）。
README_FOLDERS = {"ja": "docs/screenshots", "en": "docs/screenshots/en"}
SITE_FOLDERS = {"ja": "site/src/assets/screens", "en": "site/src/assets/screens/en"}

# サイト用の絵: ファイル名 → (画面, 明るさ, 切り出す範囲)。範囲は (左, 上, 幅, 高さ) で、None ならそのまま写す。
# 範囲は 1 倍で撮った絵（窓の幅 976）での位置。site/src/lib/screens.ts の names と合わせる。
SITE_FILES = {
    "commit-light.png": ("commit", "light", None),
    "commit-dark.png": ("commit", "dark", None),
    "commit-light-crop.png": ("commit", "light", (0, 0, 620, 300)),
    "commit-dark-crop.png": ("commit", "dark", (0, 0, 620, 300)),
    "log-graph-dark.png": ("log", "dark", (0, 72, 352, 194)),
}

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
# 切り出した絵に残すチャンク（色の扱いに関わるもの）。大きさや撮影の情報（eXIf・iTXt など）は元の絵のものなので残さない。
KEPT_CHUNKS = (b"iCCP", b"sRGB", b"gAMA", b"cHRM", b"pHYs")


class ScreenshotError(Exception):
    pass


# MARK: - PNG の読み書き（切り出し用）

def read_chunks(path):
    """PNG のチャンクを [(種類, 中身)] で返す。"""
    with open(path, "rb") as handle:
        data = handle.read()
    if not data.startswith(PNG_SIGNATURE):
        raise ScreenshotError(f"{path}: PNG ではない")
    chunks = []
    position = len(PNG_SIGNATURE)
    while position < len(data):
        if position + 8 > len(data):
            raise ScreenshotError(f"{path}: チャンクが途中で切れている")
        length, kind = struct.unpack(">I4s", data[position:position + 8])
        body = data[position + 8:position + 8 + length]
        if len(body) != length:
            raise ScreenshotError(f"{path}: チャンクが途中で切れている")
        chunks.append((kind, body))
        position += 12 + length
        if kind == b"IEND":
            break
    return chunks


def png_header(path, chunks):
    """(幅, 高さ, 1 画素あたりのバイト数, 色の種類)。8 ビット・インターレースなしの RGB / RGBA / グレーだけを扱う。"""
    if not chunks or chunks[0][0] != b"IHDR" or len(chunks[0][1]) != 13:
        raise ScreenshotError(f"{path}: IHDR が無い")
    width, height, depth, color_type, _, _, interlace = struct.unpack(">IIBBBBB", chunks[0][1])
    channels = {0: 1, 2: 3, 4: 2, 6: 4}.get(color_type)
    if depth != 8 or channels is None or interlace != 0:
        raise ScreenshotError(
            f"{path}: 切り出せない形式（ビット数 {depth}、色の種類 {color_type}、インターレース {interlace}）"
        )
    return width, height, channels, color_type


def png_size(path):
    """(幅, 高さ)。"""
    width, height, _, _ = png_header(path, read_chunks(path))
    return width, height


def unfilter(kind, line, previous, bpp):
    """PNG の行のフィルタを外す（その場で書き換える）。"""
    if kind == 0:
        return
    if kind == 1:
        for index in range(bpp, len(line)):
            line[index] = (line[index] + line[index - bpp]) & 0xFF
    elif kind == 2:
        for index in range(len(line)):
            line[index] = (line[index] + previous[index]) & 0xFF
    elif kind == 3:
        for index in range(len(line)):
            left = line[index - bpp] if index >= bpp else 0
            line[index] = (line[index] + ((left + previous[index]) >> 1)) & 0xFF
    elif kind == 4:
        for index in range(len(line)):
            left = line[index - bpp] if index >= bpp else 0
            up = previous[index]
            up_left = previous[index - bpp] if index >= bpp else 0
            estimate = left + up - up_left
            distance_left, distance_up, distance_corner = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
            if distance_left <= distance_up and distance_left <= distance_corner:
                predicted = left
            elif distance_up <= distance_corner:
                predicted = up
            else:
                predicted = up_left
            line[index] = (line[index] + predicted) & 0xFF
    else:
        raise ScreenshotError(f"知らないフィルタ（{kind}）")


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)


def crop_png(source, box):
    """`source` の `box`（左, 上, 幅, 高さ）を切り出した PNG の中身（bytes）。色の情報のチャンクは引き継ぐ。"""
    chunks = read_chunks(source)
    width, height, channels, color_type = png_header(source, chunks)
    left, top, crop_width, crop_height = box
    if left < 0 or top < 0 or crop_width < 1 or crop_height < 1 or left + crop_width > width or top + crop_height > height:
        raise ScreenshotError(
            f"{source}: 切り出す範囲（左 {left}・上 {top}・幅 {crop_width}・高さ {crop_height}）が絵（{width}×{height}）に収まらない"
        )
    raw = zlib.decompress(b"".join(body for kind, body in chunks if kind == b"IDAT"))
    stride = width * channels
    if len(raw) < (stride + 1) * height:
        raise ScreenshotError(f"{source}: 画素のデータが足りない")
    previous = bytearray(stride)
    offset = 0
    out = bytearray()
    for row in range(top + crop_height):
        line = bytearray(raw[offset + 1:offset + 1 + stride])
        unfilter(raw[offset], line, previous, channels)
        offset += 1 + stride
        if row >= top:
            out.append(0)
            out += line[left * channels:(left + crop_width) * channels]
        previous = line
    result = bytearray(PNG_SIGNATURE)
    result += chunk(b"IHDR", struct.pack(">IIBBBBB", crop_width, crop_height, 8, color_type, 0, 0, 0))
    for kind, body in chunks:
        if kind in KEPT_CHUNKS:
            result += chunk(kind, body)
    result += chunk(b"IDAT", zlib.compress(bytes(out), 9))
    result += chunk(b"IEND", b"")
    return bytes(result)


# MARK: - 写す計画

def images_folder(gallery):
    """画面一覧のフォルダの中の、絵の入ったフォルダ（images）。"""
    for candidate in (os.path.join(gallery, "images"), os.path.join(gallery, "build", "gallery", "images")):
        if os.path.isdir(candidate):
            return candidate
    raise ScreenshotError(
        f"{gallery}: 画面一覧の絵のフォルダ（images、または build/gallery/images）が無い"
    )


def targets(language):
    """その言語の置き場所に置くファイルの一覧: [(相対パス, 画面, 明るさ, 切り出す範囲)]。"""
    items = []
    for screen in SCREENS:
        for appearance in APPEARANCES:
            items.append((f"{README_FOLDERS[language]}/{screen}-{appearance}.png", screen, appearance, None))
    for name, (screen, appearance, box) in SITE_FILES.items():
        items.append((f"{SITE_FOLDERS[language]}/{name}", screen, appearance, box))
    return items


def source_path(images, language, screen, appearance):
    return os.path.join(images, f"{SCREENS[screen][language]}--{appearance}.png")


def plan(language, images):
    """写す計画 [(元のファイル, 相対パス, 切り出す範囲)] を返す。元の絵が欠けている・切り出せないときは ScreenshotError。"""
    problems = []
    items = []
    sizes = {}
    for relative, screen, appearance, box in targets(language):
        source = source_path(images, language, screen, appearance)
        if not os.path.isfile(source):
            message = f"画面一覧に無い: {os.path.basename(source)}"
            if message not in problems:
                problems.append(message)
            continue
        try:
            if source not in sizes:
                sizes[source] = png_size(source)
            if box is not None:
                width, height = sizes[source]
                if box[0] + box[2] > width or box[1] + box[3] > height:
                    raise ScreenshotError(
                        f"{os.path.basename(source)}（{width}×{height}）から {relative} の範囲"
                        f"（左 {box[0]}・上 {box[1]}・幅 {box[2]}・高さ {box[3]}）を切り出せない"
                    )
        except ScreenshotError as error:
            if str(error) not in problems:
                problems.append(str(error))
            continue
        items.append((source, relative, box))
    # ライトとダークで窓の大きさが違えば、撮り損ねの疑いがある（途中で窓の大きさが変わった・別の窓を撮った）。
    for screen in SCREENS:
        pair = [sizes.get(source_path(images, language, screen, appearance)) for appearance in APPEARANCES]
        if None not in pair and pair[0] != pair[1]:
            problems.append(
                f"{SCREENS[screen][language]}: ライト（{pair[0][0]}×{pair[0][1]}）とダーク（{pair[1][0]}×{pair[1][1]}）で絵の大きさが違う"
            )
    if problems:
        raise ScreenshotError("\n".join(problems))
    return items


def update(language, gallery, root=REPOSITORY):
    """画面一覧からその言語の絵を写す。書いた相対パスの一覧を返す。"""
    items = plan(language, images_folder(gallery))
    # 切り出しを先に全部作ってから書く（途中で失敗して、一部だけ新しい絵になるのを避ける）。
    prepared = [(source, relative, crop_png(source, box) if box is not None else None) for source, relative, box in items]
    written = []
    for source, relative, cropped in prepared:
        destination = os.path.join(root, relative)
        os.makedirs(os.path.dirname(destination), exist_ok=True)
        if cropped is None:
            shutil.copyfile(source, destination)
        else:
            with open(destination, "wb") as handle:
                handle.write(cropped)
        written.append(relative)
    return written


def missing_files(language, root=REPOSITORY):
    """置き場所に無いファイル（相対パス）の一覧。"""
    return [relative for relative, _, _, _ in targets(language) if not os.path.isfile(os.path.join(root, relative))]


def main(arguments):
    parser = argparse.ArgumentParser(description="画面一覧の成果物から、README と紹介サイトの画面の絵を写す。")
    parser.add_argument("--language", required=True, choices=sorted(README_FOLDERS), help="画面の言語（ja か en）")
    parser.add_argument("--check", action="store_true", help="置き場所に 1 組がそろっているかだけを確かめる（何も書かない）")
    parser.add_argument("gallery", nargs="?", help="画面一覧のフォルダ（成果物 gallery を展開したもの）")
    options = parser.parse_args(arguments)

    if options.check:
        if options.gallery:
            parser.error("--check のときは、画面一覧のフォルダを渡さない")
        missing = missing_files(options.language)
        total = len(targets(options.language))
        if missing:
            print(f"screenshots: {options.language}: {total} 枚のうち {len(missing)} 枚が無い")
            for relative in missing:
                print(f"  無い: {relative}")
            return 1
        print(f"screenshots: {options.language}: {total} 枚そろっている")
        return 0

    if not options.gallery:
        parser.error("画面一覧のフォルダを渡す（確かめるだけなら --check）")
    try:
        written = update(options.language, options.gallery)
    except ScreenshotError as error:
        print(f"screenshots: {options.language}: 写せなかった（何も書いていない）", file=sys.stderr)
        for line in str(error).splitlines():
            print(f"  {line}", file=sys.stderr)
        return 1
    for relative in written:
        print(f"  {relative}")
    print(f"screenshots: {options.language}: {len(written)} 枚を写した")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
