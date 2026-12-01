"""Scripts/releaselib.py（CHANGELOG.md の読み方）と Scripts/release-notes.py の試験。架空の CHANGELOG.md だけを使う。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import contextlib
import io
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from release_test_support import REPO, RELEASED_010, UNRELEASED_010, changelog, load  # noqa: E402

releaselib = load("releaselib.py")
release_notes = load("release-notes.py")


class ChangelogTests(unittest.TestCase):
    def test_states(self):
        self.assertEqual(releaselib.changelog_state(UNRELEASED_010, "0.1.0"), "unreleased")
        self.assertEqual(releaselib.changelog_state(RELEASED_010, "0.1.0"), "released")
        self.assertEqual(releaselib.changelog_state(RELEASED_010, "0.2.0"), "missing")

    def test_empty_body(self):
        text = changelog([("## 0.1.0 (2026-12-01)", "")], [("## 0.1.0（2026-12-01）", "本文。")])
        self.assertEqual(releaselib.changelog_state(text, "0.1.0"), "empty")

    def test_only_one_language_fails(self):
        text = changelog([("## 0.1.0 (2026-12-01)", "Body.")], [])
        with self.assertRaisesRegex(releaselib.ReleaseError, "片方"):
            releaselib.changelog_state(text, "0.1.0")

    def test_languages_disagree_fails(self):
        text = changelog([("## 0.1.0 (2026-12-01)", "Body.")], [("## 0.1.0（未公開）", "本文。")])
        with self.assertRaisesRegex(releaselib.ReleaseError, "食い違う"):
            releaselib.changelog_state(text, "0.1.0")

    def test_unknown_heading_fails(self):
        text = changelog([("## 0.1.0", "Body.")], [("## 0.1.0（2026-12-01）", "本文。")])
        with self.assertRaisesRegex(releaselib.ReleaseError, "見出しの形"):
            releaselib.parse_changelog(text)

    def test_duplicate_version_fails(self):
        text = changelog([("## 0.1.0 (2026-12-01)", "A."), ("## 0.1.0 (2026-11-01)", "B.")],
                         [("## 0.1.0（2026-12-01）", "本文。")])
        with self.assertRaisesRegex(releaselib.ReleaseError, "2 つ"):
            releaselib.changelog_state(text, "0.1.0")

    def test_body_stops_at_next_section_and_separator(self):
        text = changelog(
            [("## 0.2.0 (2026-12-20)", "Second."), ("## 0.1.0 (2026-12-01)", "First.")],
            [("## 0.2.0（2026-12-20）", "2 つ目。"), ("## 0.1.0（2026-12-01）", "1 つ目。")])
        found = releaselib.find_version_sections(text, "0.1.0")
        self.assertEqual(releaselib.section_body(text, found["en"]), "First.")   # 区切り線（---）は入らない
        self.assertEqual(releaselib.section_body(text, found["ja"]), "1 つ目。")
        found = releaselib.find_version_sections(text, "0.2.0")
        self.assertEqual(releaselib.section_body(text, found["en"]), "Second.")

    def test_marketing_version(self):
        text = "// 設定\nMARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = 1\n"
        self.assertEqual(releaselib.read_marketing_version(text), "0.1.0")
        self.assertEqual(releaselib.replace_marketing_version(text, "0.2.0"),
                         "// 設定\nMARKETING_VERSION = 0.2.0\nCURRENT_PROJECT_VERSION = 1\n")
        with self.assertRaises(releaselib.ReleaseError):
            releaselib.read_marketing_version("SWIFT_VERSION = 5.0\n")

    def test_tag_versions(self):
        self.assertEqual(releaselib.tag_version("v0.0.1-test"), "0.0.1-test")
        self.assertEqual(releaselib.tag_base_version("v0.0.1-test"), "0.0.1")
        self.assertEqual(releaselib.tag_base_version("v0.1.0"), "0.1.0")


class ReleaseNotesTests(unittest.TestCase):
    def test_both_languages_in_order_with_install(self):
        notes = releaselib.build_release_notes(RELEASED_010, "0.1.0")
        english, japanese = notes.split("\n---\n")
        self.assertIn("The first version.", english)
        self.assertIn("- Status badges for sample-shop.", english)
        self.assertIn("最初のバージョンです。", japanese)
        self.assertIn("- sample-shop の状態のバッジ。", japanese)
        # 入れ方は、前書きのあと・最初の見出しの前に入る。
        self.assertLess(english.index("The first version."), english.index("### Install"))
        self.assertLess(english.index("### Install"), english.index("### Features"))
        self.assertLess(japanese.index("### 入れ方"), japanese.index("### できること"))
        self.assertIn("`Terrapin-0.1.0.dmg`", english)
        self.assertIn("brew install --cask kajisho5/tap/terrapin", english)
        self.assertIn("brew install --cask kajisho5/tap/terrapin", japanese)
        self.assertNotIn("## 0.1.0", notes)   # CHANGELOG の見出しそのものは載せない

    def test_test_release_uses_its_dmg_name_and_no_homebrew(self):
        notes = releaselib.build_release_notes(UNRELEASED_010, "0.1.0", "0.0.1-test", allow_unreleased=True)
        self.assertIn("`Terrapin-0.0.1-test.dmg`", notes)
        self.assertNotIn("brew install", notes)

    def test_unreleased_heading_fails_unless_allowed(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "未公開のまま"):
            releaselib.build_release_notes(UNRELEASED_010, "0.1.0")

    def test_missing_and_empty_fail(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "節が無い"):
            releaselib.build_release_notes(RELEASED_010, "0.2.0", allow_unreleased=True)
        text = changelog([("## 0.1.0 (2026-12-01)", "")], [("## 0.1.0（2026-12-01）", "")])
        with self.assertRaisesRegex(releaselib.ReleaseError, "本文が空"):
            releaselib.build_release_notes(text, "0.1.0")

    def test_install_goes_last_without_subheadings(self):
        text = changelog([("## 0.1.1 (2026-12-05)", "- A fix.")], [("## 0.1.1（2026-12-05）", "- 直したこと。")])
        english = releaselib.build_release_notes(text, "0.1.1").split("\n---\n")[0]
        self.assertLess(english.index("- A fix."), english.index("### Install"))


class CommandTests(unittest.TestCase):
    def run_script(self, text, *args):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "CHANGELOG.md")
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
            out, err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = release_notes.main(list(args) + ["--changelog", path])
        return code, out.getvalue(), err.getvalue()

    def test_prints_notes(self):
        code, out, _ = self.run_script(RELEASED_010, "0.1.0")
        self.assertEqual(code, 0)
        self.assertEqual(out, releaselib.build_release_notes(RELEASED_010, "0.1.0"))

    def test_failure_prints_nothing_to_stdout(self):
        code, out, err = self.run_script(UNRELEASED_010, "0.1.0")
        self.assertEqual((code, out), (1, ""))
        self.assertIn("未公開のまま", err)
        code, out, _ = self.run_script(UNRELEASED_010, "0.1.0", "--allow-unreleased")
        self.assertEqual(code, 0)
        self.assertTrue(out)


class RepositoryChangelogTests(unittest.TestCase):
    """リポジトリの本物の CHANGELOG.md と設定が、道具の読める形であること。"""

    def test_current_version_has_notes(self):
        with open(os.path.join(REPO, "Config", "Base.xcconfig"), encoding="utf-8") as f:
            version = releaselib.read_marketing_version(f.read())
        with open(os.path.join(REPO, "CHANGELOG.md"), encoding="utf-8") as f:
            text = f.read()
        self.assertIn(releaselib.changelog_state(text, version), ("released", "unreleased"))
        notes = releaselib.build_release_notes(text, version, allow_unreleased=True)
        # どの見出しがあるかはバージョンによる（直しだけのバージョンに「Features」は無い）。
        # 入れ方の節と、それ以外の変更の節が、英語と日本語の両方にあることを確かめる。
        english, _, japanese = notes.partition("## 日本語")
        self.assertTrue(japanese, "日本語の節が無い")
        self.assertIn(f"Terrapin-{version}.dmg", english)
        self.assertIn(f"Terrapin-{version}.dmg", japanese)
        english_sections = [line for line in english.splitlines() if line.startswith("### ") and line != "### Install"]
        japanese_sections = [line for line in japanese.splitlines() if line.startswith("### ") and line != "### 入れ方"]
        self.assertTrue(english_sections, "英語の変更の節が無い")
        self.assertTrue(japanese_sections, "日本語の変更の節が無い")


if __name__ == "__main__":
    unittest.main()
