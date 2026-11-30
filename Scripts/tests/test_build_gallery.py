"""Scripts/build-gallery.py の試験。Mac も実機の画像も要らない（置くファイルは架空の見本）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import importlib.util
import json
import os
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPT = os.path.join(REPO, "Scripts", "build-gallery.py")

spec = importlib.util.spec_from_file_location("build_gallery", SCRIPT)
gallery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gallery)

OPTIONS_LEFT = "一部が窓の外に出ている: x=-8 y=489 幅=58 高さ=16"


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


if __name__ == "__main__":
    unittest.main()
