"""Scripts/build-gallery.py の単体テスト（言語ごとのまとめ方）。標準ライブラリだけ。"""

import contextlib
import importlib.util
import io
import json
import os
import shutil
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("build_gallery", os.path.join(HERE, "..", "build-gallery.py"))
bg = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(bg)

# 1x1 の PNG（中身は確かめない）。
PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d4948445200000001000000010806000000"
    "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"
)


class LanguageGroupingTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.source = os.path.join(self.dir, "raw", "container")
        os.makedirs(self.source)
        self.output = os.path.join(self.dir, "out")

    def tearDown(self):
        shutil.rmtree(self.dir)

    def shot(self, screen_id, title, order, appearance="light", language=None, findings=()):
        name = f"{screen_id}--{appearance}"
        with open(os.path.join(self.source, name + ".png"), "wb") as handle:
            handle.write(PNG)
        meta = {"id": screen_id, "title": title, "order": order, "appearance": appearance, "appearances": ["light"]}
        if language:
            meta["language"] = language
        with open(os.path.join(self.source, f"gallery-meta--{name}.json"), "w", encoding="utf-8") as handle:
            json.dump(meta, handle)
        with open(os.path.join(self.source, f"gallery-findings--{name}.json"), "w", encoding="utf-8") as handle:
            json.dump(list(findings), handle)

    def run_main(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = bg.main(["build-gallery.py", os.path.join(self.dir, "raw"), self.output])
        return code, out.getvalue()

    def test_screens_are_grouped_and_findings_counted_per_language(self):
        overflow = {"severity": "要確認", "element": "commit-amend", "reason": "一部が窓の外に出ている"}
        self.shot("commit", "Commit", 10)  # 言語を書いていない日本語の画像
        self.shot("en-commit", "英語: Commit", 5000)  # 言語を書いていない英語の画像（id から決める）
        self.shot("ru-commit", "ロシア語: Commit", 7000, language="ru", findings=[overflow])
        self.shot("de-commit", "ドイツ語: Commit", 6000, language="de", findings=[overflow, overflow])
        code, out = self.run_main()
        self.assertEqual(code, 0, out)
        self.assertIn("ドイツ語（de）: 1 画面・指摘 2 件（不具合 0 件）", out)
        self.assertIn("ロシア語（ru）: 1 画面・指摘 1 件（不具合 0 件）", out)
        self.assertIn("日本語（ja）: 1 画面・指摘 0 件", out)
        with open(os.path.join(self.output, "index.html"), encoding="utf-8") as handle:
            page = handle.read()
        # 言語の並び: 日本語、英語、ドイツ語、ロシア語（決めた順。order ではない）。
        positions = [page.index(f'id="lang-{code}"') for code in ("ja", "en", "de", "ru")]
        self.assertEqual(positions, sorted(positions))
        self.assertIn('<section id="de-commit"><h3>ドイツ語: Commit</h3>', page)
        self.assertTrue(os.path.isfile(os.path.join(self.output, "images", "ru-commit--light.png")))


if __name__ == "__main__":
    unittest.main()
