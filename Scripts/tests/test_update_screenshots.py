"""Scripts/update-screenshots.py の試験と、README・紹介サイトが参照する画面の絵がリポジトリにあることの確認。
Mac も実機の画像も要らない（置くファイルは架空の見本）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import contextlib
import functools
import importlib.util
import io
import os
import re
import shutil
import struct
import tempfile
import unittest
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPT = os.path.join(REPO, "Scripts", "update-screenshots.py")

spec = importlib.util.spec_from_file_location("update_screenshots", SCRIPT)
screenshots = importlib.util.module_from_spec(spec)
spec.loader.exec_module(screenshots)


def paeth(left, up, up_left):
    estimate = left + up - up_left
    a, b, c = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
    return left if a <= b and a <= c else (up if b <= c else up_left)


def make_png(width, height, pixel, extra_chunks=()):
    """RGBA の PNG を作る。pixel(x, y) は (r, g, b, a)。行ごとにフィルタ 0〜4 を順に使う（読む側の全部の分岐を通す）。"""
    rows = [bytearray(b"".join(bytes(pixel(x, y)) for x in range(width))) for y in range(height)]
    raw = bytearray()
    previous = bytearray(width * 4)
    for y, row in enumerate(rows):
        kind = y % 5
        line = bytearray(len(row))
        for index, value in enumerate(row):
            left = row[index - 4] if index >= 4 else 0
            up = previous[index]
            up_left = previous[index - 4] if index >= 4 else 0
            predicted = [0, left, up, (left + up) >> 1, paeth(left, up, up_left)][kind]
            line[index] = (value - predicted) & 0xFF
        raw.append(kind)
        raw += line
        previous = row
    data = bytearray(screenshots.PNG_SIGNATURE)
    data += screenshots.chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0))
    for kind, body in extra_chunks:
        data += screenshots.chunk(kind, body)
    compressed = zlib.compress(bytes(raw))
    half = len(compressed) // 2
    data += screenshots.chunk(b"IDAT", compressed[:half])
    data += screenshots.chunk(b"IDAT", compressed[half:])
    data += screenshots.chunk(b"IEND", b"")
    return bytes(data)


def pixels(data):
    """PNG（bytes）を (幅, 高さ, 行ごとの bytes) にする。"""
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as handle:
        handle.write(data)
        path = handle.name
    try:
        chunks = screenshots.read_chunks(path)
        width, height, channels, _ = screenshots.png_header(path, chunks)
    finally:
        os.remove(path)
    raw = zlib.decompress(b"".join(body for kind, body in chunks if kind == b"IDAT"))
    stride = width * channels
    rows = []
    previous = bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        line = bytearray(raw[start + 1:start + 1 + stride])
        screenshots.unfilter(raw[start], line, previous, channels)
        rows.append(bytes(line))
        previous = line
    return width, height, rows


def sample_pixel(seed):
    return lambda x, y: ((x * 7 + seed) % 256, (y * 11 + seed) % 256, (x + y * 3 + seed) % 256, 255)


@functools.lru_cache(maxsize=None)
def sample_png(width, height, seed):
    """同じ見本を何度も作らない（標準ライブラリだけで PNG を組むので、1 枚に時間がかかる）。"""
    return make_png(width, height, sample_pixel(seed))


class CropTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="terrapin-screenshots-test.")
        self.addCleanup(shutil.rmtree, self.folder, ignore_errors=True)

    def write(self, name, data):
        path = os.path.join(self.folder, name)
        with open(path, "wb") as handle:
            handle.write(data)
        return path

    def test_crop_keeps_the_pixels_of_the_box(self):
        pixel = sample_pixel(3)
        source = self.write("a.png", make_png(40, 23, pixel))
        width, height, rows = pixels(screenshots.crop_png(source, (5, 7, 20, 11)))
        self.assertEqual((width, height), (20, 11))
        for y in range(11):
            expected = b"".join(bytes(pixel(x + 5, y + 7)) for x in range(20))
            self.assertEqual(rows[y], expected, f"{y} 行目")

    def test_crop_keeps_color_chunks_and_drops_the_rest(self):
        extra = [(b"iCCP", b"profile"), (b"eXIf", b"exif"), (b"iTXt", b"text"), (b"pHYs", b"\0" * 9)]
        source = self.write("a.png", make_png(10, 10, sample_pixel(1), extra))
        cropped = self.write("b.png", screenshots.crop_png(source, (0, 0, 4, 4)))
        kinds = [kind for kind, _ in screenshots.read_chunks(cropped)]
        self.assertEqual(kinds, [b"IHDR", b"iCCP", b"pHYs", b"IDAT", b"IEND"])

    def test_crop_outside_the_image_is_an_error(self):
        source = self.write("a.png", make_png(10, 10, sample_pixel(1)))
        with self.assertRaises(screenshots.ScreenshotError):
            screenshots.crop_png(source, (0, 5, 10, 6))

    def test_not_a_png_is_an_error(self):
        source = self.write("a.png", b"not a png")
        with self.assertRaises(screenshots.ScreenshotError):
            screenshots.png_size(source)


class UpdateTests(unittest.TestCase):
    """架空の画面一覧から写す。絵は 400×300（切り出しの範囲が収まる大きさ）。"""

    def setUp(self):
        self.folder = tempfile.mkdtemp(prefix="terrapin-screenshots-test.")
        self.addCleanup(shutil.rmtree, self.folder, ignore_errors=True)
        self.root = os.path.join(self.folder, "repo")
        os.makedirs(self.root)
        # 成果物を展開した形（build/gallery/images）。
        self.gallery = os.path.join(self.folder, "artifact")
        self.images = os.path.join(self.gallery, "build", "gallery", "images")
        os.makedirs(self.images)

    def add_images(self, language, skip=(), size=(640, 300)):
        for number, (screen, ids) in enumerate(screenshots.SCREENS.items()):
            for offset, appearance in enumerate(screenshots.APPEARANCES):
                name = f"{ids[language]}--{appearance}.png"
                if name in skip:
                    continue
                with open(os.path.join(self.images, name), "wb") as handle:
                    handle.write(sample_png(size[0], size[1], number * 2 + offset))

    def listing(self):
        found = []
        for folder, _, names in os.walk(self.root):
            found += [os.path.relpath(os.path.join(folder, name), self.root).replace(os.sep, "/") for name in names]
        return sorted(found)

    def test_english_goes_to_the_english_folders(self):
        self.add_images("en")
        written = screenshots.update("en", self.gallery, root=self.root)
        expected = sorted(
            [f"docs/screenshots/en/{screen}-{appearance}.png" for screen in screenshots.SCREENS
             for appearance in screenshots.APPEARANCES]
            + [f"site/src/assets/screens/en/{name}" for name in screenshots.SITE_FILES]
        )
        self.assertEqual(sorted(written), expected)
        self.assertEqual(self.listing(), expected)
        self.assertEqual(len(expected), 19)
        self.assertEqual(screenshots.missing_files("en", root=self.root), [])
        # 日本語の置き場所には何も書かない。
        self.assertEqual(len(screenshots.missing_files("ja", root=self.root)), 19)

    def test_japanese_goes_to_the_japanese_folders(self):
        self.add_images("ja")
        screenshots.update("ja", self.gallery, root=self.root)
        self.assertIn("docs/screenshots/log-dark.png", self.listing())
        self.assertIn("site/src/assets/screens/commit-light-crop.png", self.listing())
        self.assertFalse(any("/en/" in path for path in self.listing()))

    def test_copies_are_identical_and_crops_have_the_documented_boxes(self):
        self.add_images("en")
        screenshots.update("en", self.gallery, root=self.root)
        with open(os.path.join(self.images, "en-log-all--dark.png"), "rb") as handle:
            source = handle.read()
        with open(os.path.join(self.root, "docs/screenshots/en/log-dark.png"), "rb") as handle:
            self.assertEqual(handle.read(), source)
        _, _, full = pixels(source)
        with open(os.path.join(self.root, "site/src/assets/screens/en/log-graph-dark.png"), "rb") as handle:
            width, height, rows = pixels(handle.read())
        self.assertEqual((width, height), (352, 194))
        self.assertEqual(rows[0], full[72][:352 * 4])
        self.assertEqual(rows[193], full[72 + 193][:352 * 4])
        self.assertEqual(
            screenshots.png_size(os.path.join(self.root, "site/src/assets/screens/en/commit-dark-crop.png")), (620, 300)
        )

    def test_the_gallery_output_folder_itself_is_accepted(self):
        self.add_images("en")
        written = screenshots.update("en", os.path.join(self.gallery, "build", "gallery"), root=self.root)
        self.assertEqual(len(written), 19)

    def test_one_missing_image_writes_nothing(self):
        self.add_images("en", skip=("en-rebase--dark.png",))
        with self.assertRaises(screenshots.ScreenshotError) as raised:
            screenshots.update("en", self.gallery, root=self.root)
        self.assertIn("en-rebase--dark.png", str(raised.exception))
        self.assertEqual(self.listing(), [])

    def test_japanese_images_are_not_used_for_english(self):
        self.add_images("ja")
        with self.assertRaises(screenshots.ScreenshotError):
            screenshots.update("en", self.gallery, root=self.root)
        self.assertEqual(self.listing(), [])

    def test_too_small_image_for_the_crop_writes_nothing(self):
        self.add_images("en", size=(300, 200))
        with self.assertRaises(screenshots.ScreenshotError) as raised:
            screenshots.update("en", self.gallery, root=self.root)
        self.assertIn("切り出せない", str(raised.exception))
        self.assertEqual(self.listing(), [])

    def test_different_sizes_between_light_and_dark_write_nothing(self):
        self.add_images("en")
        with open(os.path.join(self.images, "en-status--dark.png"), "wb") as handle:
            handle.write(make_png(700, 300, sample_pixel(0)))
        with self.assertRaises(screenshots.ScreenshotError) as raised:
            screenshots.update("en", self.gallery, root=self.root)
        self.assertIn("en-status", str(raised.exception))
        self.assertEqual(self.listing(), [])

    def test_folder_without_images_is_an_error(self):
        with self.assertRaises(screenshots.ScreenshotError):
            screenshots.update("en", self.folder, root=self.root)

    def test_main_reports_failure_with_exit_code_1(self):
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
            status = screenshots.main(["--language", "en", self.gallery])
        self.assertEqual(status, 1)
        self.assertIn("en-commit--light.png", errors.getvalue())


class RepositoryReferenceTests(unittest.TestCase):
    """README と紹介サイトが参照する絵が、リポジトリにあること（絵の無い参照を入れない）。"""

    def test_readme_images_exist(self):
        pattern = re.compile(r'(?:src|srcset)="([^"]+\.(?:png|svg|jpg|webp))"')
        for name in ("README.md", "README.ja.md"):
            with open(os.path.join(REPO, name), encoding="utf-8") as handle:
                text = handle.read()
            paths = [path for path in pattern.findall(text) if "://" not in path]
            self.assertTrue(paths, f"{name} に絵の参照が見つからない（この試験の探し方が合っていない）")
            for path in paths:
                self.assertTrue(os.path.isfile(os.path.join(REPO, path)), f"{name} が参照する {path} が無い")

    def test_readme_does_not_mix_languages(self):
        """1 つの README の画面の絵は、1 つの置き場所（1 つの言語）から取る。"""
        pattern = re.compile(r'(?:src|srcset)="(docs/screenshots/(?:[a-z]+/)?)[^"/]+\.png"')
        for name in ("README.md", "README.ja.md"):
            with open(os.path.join(REPO, name), encoding="utf-8") as handle:
                folders = set(pattern.findall(handle.read()))
            self.assertEqual(len(folders), 1, f"{name} の画面の絵の置き場所が 1 つでない: {sorted(folders)}")
        with open(os.path.join(REPO, "README.ja.md"), encoding="utf-8") as handle:
            self.assertNotIn("docs/screenshots/en/", handle.read())

    def test_japanese_set_is_complete(self):
        self.assertEqual(screenshots.missing_files("ja"), [])

    def test_english_set_is_complete_or_absent(self):
        """英語の絵は、1 組そろっているか、1 枚も無いかのどちらか（途中まで写した状態を入れない）。"""
        missing = screenshots.missing_files("en")
        self.assertIn(len(missing), (0, len(screenshots.targets("en"))), f"英語の絵が一部だけある。無い: {missing}")

    def test_site_names_match_the_site_code(self):
        with open(os.path.join(REPO, "site", "src", "lib", "screens.ts"), encoding="utf-8") as handle:
            text = handle.read()
        match = re.search(r"const names = \[([^\]]*)\]", text)
        self.assertIsNotNone(match, "site/src/lib/screens.ts の names が見つからない")
        names = sorted(re.findall(r"'([^']+)'", match.group(1)))
        self.assertEqual(names, sorted(name[:-len(".png")] for name in screenshots.SITE_FILES))

    def test_english_ids_are_captured_by_the_english_gallery_tests(self):
        with open(os.path.join(REPO, "UITests", "ScreenshotGalleryEnglishUITests.swift"), encoding="utf-8") as handle:
            english = handle.read()
        with open(os.path.join(REPO, "UITests", "ScreenshotGalleryUITests.swift"), encoding="utf-8") as handle:
            japanese = handle.read()
        for screen, ids in screenshots.SCREENS.items():
            self.assertIn(f'GalleryShot(id: "{ids["en"]}"', english, f"{screen} の英語の id を撮るテストが無い")
            self.assertRegex(
                japanese, r'(GalleryShot\(id: |, )"' + re.escape(ids["ja"]) + '"', f"{screen} の日本語の id を撮るテストが無い"
            )


if __name__ == "__main__":
    unittest.main()
