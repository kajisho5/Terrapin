"""Scripts/build-gallery.py の試験。Mac も実機の画像も要らない（置くファイルは架空の見本）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import contextlib
import importlib.util
import io
import json
import os
import shutil
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPT = os.path.join(REPO, "Scripts", "build-gallery.py")

spec = importlib.util.spec_from_file_location("build_gallery", SCRIPT)
gallery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gallery)

OPTIONS_LEFT = "一部が窓の外に出ている: x=-8 y=489 幅=58 高さ=16"

# 1x1 の PNG（中身は確かめない）。
PNG = bytes.fromhex(
    "89504e470d0a1a0a0000000d4948445200000001000000010806000000"
    "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"
)


def finding(element, reason, severity="要確認"):
    return {"severity": severity, "element": element, "reason": reason}


class KnownHarmlessTests(unittest.TestCase):
    def test_commit_options_left_by_8_is_known(self):
        self.assertIsNotNone(gallery.known_harmless(finding("commit-options", OPTIONS_LEFT)))
        english = "一部が窓の外に出ている: x=-8 y=489 幅=75 高さ=16"
        self.assertIsNotNone(gallery.known_harmless(finding("commit-options", english)))

    def test_larger_overflow_stays_a_finding(self):
        wider = "一部が窓の外に出ている: x=-9 y=489 幅=58 高さ=16"
        self.assertIsNone(gallery.known_harmless(finding("commit-options", wider)))

    def test_right_side_overflow_stays_a_finding(self):
        right = "一部が窓の外に出ている: x=930 y=489 幅=58 高さ=16"
        self.assertIsNone(gallery.known_harmless(finding("commit-options", right)))

    def test_other_element_stays_a_finding(self):
        self.assertIsNone(gallery.known_harmless(finding("log-search", OPTIONS_LEFT)))

    def test_definite_problem_is_never_known(self):
        outside = "窓の外に完全に出ている: x=-80 y=489 幅=58 高さ=16"
        self.assertIsNone(gallery.known_harmless(finding("commit-options", outside, severity="不具合")))


class BuildTests(unittest.TestCase):
    def test_known_findings_are_listed_separately(self):
        with tempfile.TemporaryDirectory() as folder:
            source = os.path.join(folder, "raw", "container")
            os.makedirs(source)
            with open(os.path.join(source, "commit--light.png"), "wb") as handle:
                handle.write(b"not a real image")
            meta = {"id": "commit", "title": "Commit（変更のあるファイル）", "order": 100, "appearances": ["light"]}
            with open(os.path.join(source, "gallery-meta--commit--light.json"), "w", encoding="utf-8") as handle:
                json.dump(meta, handle, ensure_ascii=False)
            findings = [
                finding("commit-options", OPTIONS_LEFT),
                finding("commit-message", "一部が窓の外に出ている: x=900 y=500 幅=120 高さ=60"),
            ]
            with open(os.path.join(source, "gallery-findings--commit--light.json"), "w", encoding="utf-8") as handle:
                json.dump(findings, handle, ensure_ascii=False)

            output = os.path.join(folder, "out")
            screens, listed, missing, harmless = gallery.build(gallery.collect(os.path.join(folder, "raw")), output)

            self.assertEqual([screen["id"] for screen in screens], ["commit"])
            self.assertEqual([item["element"] for item in listed], ["commit-message"])
            self.assertEqual([item["element"] for item in harmless], ["commit-options"])
            self.assertEqual(missing, [])
            with open(os.path.join(output, "index.html"), encoding="utf-8") as handle:
                page = handle.read()
            self.assertIn("指摘の一覧（1 件・うち不具合 0 件）", page)
            self.assertIn("既知・実害なしとした指摘（1 件）", page)
            self.assertIn("DisclosureGroup", page)


class LanguageGroupingTests(unittest.TestCase):
    """言語ごとのまとめ方（9 言語の画面一覧）。"""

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
            code = gallery.main(["build-gallery.py", os.path.join(self.dir, "raw"), self.output])
        return code, out.getvalue()

    def test_screens_are_grouped_and_findings_counted_per_language(self):
        overflow = finding("commit-amend", "一部が窓の外に出ている: x=900 y=10 幅=120 高さ=20")
        self.shot("commit", "Commit", 10)  # 言語を書いていない日本語の画像
        self.shot("en-commit", "英語: Commit", 5000)  # 言語を書いていない英語の画像（id から決める）
        self.shot("ru-commit", "ロシア語: Commit", 7000, language="ru", findings=[overflow])
        self.shot(
            "de-commit", "ドイツ語: Commit", 6000, language="de",
            findings=[overflow, overflow, finding("commit-options", OPTIONS_LEFT)],
        )
        code, out = self.run_main()
        self.assertEqual(code, 0, out)
        self.assertIn("ドイツ語（de）: 1 画面・指摘 2 件（不具合 0 件）・既知・実害なし 1 件", out)
        self.assertIn("ロシア語（ru）: 1 画面・指摘 1 件（不具合 0 件）・既知・実害なし 0 件", out)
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
