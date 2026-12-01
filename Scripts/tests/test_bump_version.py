"""Scripts/bump-version.py の試験。架空のリポジトリ（一時フォルダ）と、本物のファイルの写しの両方で確かめる。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import contextlib
import io
import json
import os
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from release_test_support import REPO, RELEASED_010, UNRELEASED_010, changelog, load  # noqa: E402

bump = load("bump-version.py")
releaselib = load("releaselib.py")

XCCONFIG = "// 設定\nMARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = 1\n"
RELEASE_JSON = '{\n  "version": "0.1.0",\n  "status": "unreleased",\n  "verifiedOS": ["26.7.2", "15.8.2"]\n}\n'
REWRITTEN = sorted({name for name, _, _ in bump.FIRST_RELEASE_REWRITES})
EN_BEFORE, EN_AFTER, JA_BEFORE, JA_AFTER = [
    text for name, before, after in bump.FIRST_RELEASE_REWRITES if name == bump.CHANGELOG for text in (before, after)]


def first_changelog(released):
    """最初のバージョンの、架空の CHANGELOG.md。冒頭の 1 文は、道具が直す本物の文。"""
    return changelog(
        [("## 0.1.0 (2026-12-01)" if released else "## 0.1.0 (unreleased)",
          (EN_AFTER if released else EN_BEFORE) + "\n\n### Features\n- Status badges for sample-shop.")],
        [("## 0.1.0（2026-12-01）" if released else "## 0.1.0（未公開）",
          (JA_AFTER if released else JA_BEFORE) + "\n\n### できること\n- sample-shop の状態のバッジ。")])


class TreeCase(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = folder.name

    def put(self, name, text):
        path = os.path.join(self.root, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)

    def get(self, name):
        with open(os.path.join(self.root, name), encoding="utf-8") as f:
            return f.read()

    def snapshot(self):
        return {name: self.get(name) for name in [bump.XCCONFIG, bump.RELEASE_JSON] + REWRITTEN}

    def make_tree(self, changelog_text, released_wording=False, status="unreleased"):
        """架空のリポジトリ。released_wording が真なら、README などは公開後の文になっている。"""
        self.put(bump.XCCONFIG, XCCONFIG)
        self.put(bump.RELEASE_JSON, RELEASE_JSON.replace("unreleased", status))
        texts = {name: "" for name in REWRITTEN}
        texts[bump.CHANGELOG] = changelog_text
        for name, before, after in bump.FIRST_RELEASE_REWRITES:
            if name != bump.CHANGELOG:
                texts[name] += (after if released_wording else before) + "\n\n"
        for name, text in texts.items():
            self.put(name, text)

    def run_bump(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = bump.main(list(args) + ["--root", self.root])
        return code, out.getvalue(), err.getvalue()

    def assert_fails_untouched(self, words, *args):
        before = self.snapshot()
        code, _, err = self.run_bump(*args)
        self.assertEqual(code, 1, err)
        self.assertIn(words, err)
        self.assertEqual(self.snapshot(), before, "失敗したのにファイルが書き換わっている")


class ReleaseCurrentTests(TreeCase):
    def test_first_release_keeps_version_and_drops_unreleased(self):
        self.make_tree(first_changelog(False))
        code, _, err = self.run_bump("--release-current", "--date", "2026-12-01")
        self.assertEqual(code, 0, err)
        self.assertEqual(self.get(bump.XCCONFIG), XCCONFIG)
        self.assertEqual(self.get(bump.CHANGELOG), first_changelog(True))
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON)),
                         {"version": "0.1.0", "status": "released", "verifiedOS": ["26.7.2", "15.8.2"]})
        # version と status のほかの行の書き方は変えない。
        self.assertEqual(self.get(bump.RELEASE_JSON), RELEASE_JSON.replace("unreleased", "released"))
        for name, before, after in bump.FIRST_RELEASE_REWRITES:
            if name != bump.CHANGELOG:
                self.assertNotIn(before, self.get(name))
                self.assertIn(after, self.get(name))

    def test_default_date_is_a_date(self):
        self.make_tree(first_changelog(False))
        self.assertEqual(self.run_bump("--release-current")[0], 0)
        state = releaselib.changelog_state(self.get(bump.CHANGELOG), "0.1.0")
        self.assertEqual(state, "released")
        heading = releaselib.find_version_sections(self.get(bump.CHANGELOG), "0.1.0")["en"]
        self.assertRegex(heading.mark, r"\A\d{4}-\d{2}-\d{2}\Z")

    def test_second_run_fails_untouched(self):
        self.make_tree(first_changelog(False))
        self.assertEqual(self.run_bump("--release-current", "--date", "2026-12-01")[0], 0)
        self.assert_fails_untouched("既にある", "--release-current", "--date", "2026-12-02")

    def test_bare_unreleased_section_is_not_taken_for_the_current_version(self):
        text = changelog([("## Unreleased", "- A fix.")], [("## 未公開", "- 直したこと。")])
        self.make_tree(text)
        self.assert_fails_untouched("0.1.0 の未公開の節が無い", "--release-current")

    def test_changed_wording_fails_untouched(self):
        self.make_tree(first_changelog(False))
        self.put("README.md", "A sentence that someone rewrote.\n")
        self.assert_fails_untouched("FIRST_RELEASE_REWRITES", "--release-current")

    def test_changed_changelog_sentence_fails_untouched(self):
        self.make_tree(UNRELEASED_010)   # 冒頭の文が、道具の知っている文と違う
        self.assert_fails_untouched("FIRST_RELEASE_REWRITES", "--release-current")

    def test_broken_release_json_fails_untouched(self):
        self.make_tree(first_changelog(False), status="preview")
        self.assert_fails_untouched("status", "--release-current")

    def test_bad_dates_fail(self):
        self.make_tree(first_changelog(False))
        for bad in ("2026/12/01", "2026-13-01", "2026-12-1", "today"):
            with self.subTest(bad):
                self.assert_fails_untouched("日付", "--release-current", "--date", bad)


class NewVersionTests(TreeCase):
    def test_bare_unreleased_section_becomes_the_new_version(self):
        text = changelog(
            [("## Unreleased", "- A fix for feature/payment."), ("## 0.1.0 (2026-12-01)", "First.")],
            [("## 未公開", "- feature/payment の直し。"), ("## 0.1.0（2026-12-01）", "最初。")])
        self.make_tree(text, released_wording=True, status="released")
        code, _, err = self.run_bump("0.2.0", "--date", "2026-12-20")
        self.assertEqual(code, 0, err)
        self.assertEqual(self.get(bump.XCCONFIG), XCCONFIG.replace("0.1.0", "0.2.0"))
        self.assertEqual(self.get(bump.CHANGELOG), changelog(
            [("## 0.2.0 (2026-12-20)", "- A fix for feature/payment."), ("## 0.1.0 (2026-12-01)", "First.")],
            [("## 0.2.0（2026-12-20）", "- feature/payment の直し。"), ("## 0.1.0（2026-12-01）", "最初。")]))
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["version"], "0.2.0")
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["status"], "released")
        # 公開後の文は、2 回目からは変わらない。
        for name, _, after in bump.FIRST_RELEASE_REWRITES:
            if name != bump.CHANGELOG:
                self.assertIn(after, self.get(name))

    def test_later_releases_do_not_depend_on_the_first_release_wording(self):
        text = changelog(
            [("## Unreleased", "- A fix."), ("## 0.1.0 (2026-12-01)", "First.")],
            [("## 未公開", "- 直したこと。"), ("## 0.1.0（2026-12-01）", "最初。")])
        self.make_tree(text, released_wording=True, status="released")
        self.put("README.md", "A README that someone rewrote after the first release.\n")
        self.assertEqual(self.run_bump("0.2.0", "--date", "2026-12-20")[0], 0)
        self.assertEqual(self.get("README.md"), "A README that someone rewrote after the first release.\n")

    def test_named_unreleased_section_of_the_new_version(self):
        text = changelog(
            [("## 0.2.0 (unreleased)", "- A fix."), ("## 0.1.0 (2026-12-01)", "First.")],
            [("## 0.2.0（未公開）", "- 直したこと。"), ("## 0.1.0（2026-12-01）", "最初。")])
        self.make_tree(text, released_wording=True, status="released")
        self.assertEqual(self.run_bump("0.2.0", "--date", "2026-12-20")[0], 0)
        self.assertEqual(releaselib.changelog_state(self.get(bump.CHANGELOG), "0.2.0"), "released")

    def test_first_release_with_a_new_version_also_rewrites_wording(self):
        text = changelog([("## Unreleased", EN_BEFORE)], [("## 未公開", JA_BEFORE)])
        self.make_tree(text)
        self.assertEqual(self.run_bump("0.2.0", "--date", "2026-12-20")[0], 0)
        self.assertIn("Replies and merges may take some time.", self.get("CONTRIBUTING.md"))
        self.assertNotIn("has not been released yet", self.get("CONTRIBUTING.md"))

    def test_unreleased_section_of_another_version_fails(self):
        self.make_tree(UNRELEASED_010)
        self.assert_fails_untouched("別のバージョン", "0.2.0")

    def test_no_unreleased_section_fails(self):
        self.make_tree(RELEASED_010, released_wording=True, status="released")
        self.assert_fails_untouched("--start-unreleased", "0.2.0")

    def test_empty_unreleased_section_fails(self):
        text = changelog([("## Unreleased", ""), ("## 0.1.0 (2026-12-01)", "First.")],
                         [("## 未公開", ""), ("## 0.1.0（2026-12-01）", "最初。")])
        self.make_tree(text, released_wording=True, status="released")
        self.assert_fails_untouched("本文が空", "0.2.0")

    def test_unreleased_in_one_language_only_fails(self):
        text = changelog([("## Unreleased", "- A fix."), ("## 0.1.0 (2026-12-01)", "First.")],
                         [("## 0.1.0（2026-12-01）", "最初。")])
        self.make_tree(text, released_wording=True, status="released")
        self.assert_fails_untouched("1 つずつ", "0.2.0")

    def test_two_unreleased_sections_fail(self):
        text = changelog([("## Unreleased", "- A."), ("## 0.2.0 (unreleased)", "- B.")],
                         [("## 未公開", "- A。"), ("## 0.2.0（未公開）", "- B。")])
        self.make_tree(text)
        self.assert_fails_untouched("1 つずつ", "0.2.0")

    def test_version_must_grow_and_have_three_numbers(self):
        text = changelog([("## Unreleased", "- A fix.")], [("## 未公開", "- 直したこと。")])
        self.make_tree(text)
        self.assert_fails_untouched("より大きく", "0.1.0")
        self.assert_fails_untouched("より大きく", "0.0.9")
        for bad in ("0.2", "v0.2.0", "0.2.0-test", "0.2.0.1", "next"):
            with self.subTest(bad):
                self.assert_fails_untouched("数字 3 つ", bad)

    def test_numbers_are_compared_as_numbers(self):
        bump.check_new_version("0.10.0", "0.9.0")
        with self.assertRaises(releaselib.ReleaseError):
            bump.check_new_version("0.9.0", "0.10.0")


class StartUnreleasedTests(TreeCase):
    def test_adds_empty_sections_on_top_of_both_languages(self):
        self.make_tree(RELEASED_010, released_wording=True, status="released")
        before = self.snapshot()
        code, _, err = self.run_bump("--start-unreleased")
        self.assertEqual(code, 0, err)
        expected = changelog(
            [("## Unreleased", ""), ("## 0.1.0 (2026-12-01)", "The first version.\n\n### Features\n- Status badges for sample-shop.")],
            [("## 未公開", ""), ("## 0.1.0（2026-12-01）", "最初のバージョンです。\n\n### できること\n- sample-shop の状態のバッジ。")])
        self.assertEqual(self.get(bump.CHANGELOG), expected)
        after = self.snapshot()
        del before[bump.CHANGELOG], after[bump.CHANGELOG]
        self.assertEqual(after, before, "CHANGELOG.md のほかは触らない")

    def test_fails_when_one_exists(self):
        self.make_tree(UNRELEASED_010)
        self.assert_fails_untouched("既にある", "--start-unreleased")

    def test_date_is_rejected(self):
        self.make_tree(RELEASED_010, released_wording=True, status="released")
        self.assert_fails_untouched("--date", "--start-unreleased", "--date", "2026-12-01")


class ArgumentTests(TreeCase):
    def test_exactly_one_operation(self):
        self.make_tree(UNRELEASED_010)
        for args in ([], ["0.2.0", "--release-current"], ["--release-current", "--start-unreleased"]):
            with self.subTest(args), self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
                bump.main(args + ["--root", self.root])


class RepositoryTests(TreeCase):
    """本物のファイルの写しに流して、最初の公開の準備が通ることと、公開前の文が残らないことを確かめる。
    公開の準備を済ませたあと（公開後の文になったあと）は、同じ操作が「既にある」で止まることを確かめる。"""

    FILES = [bump.XCCONFIG, bump.RELEASE_JSON] + REWRITTEN

    def setUp(self):
        super().setUp()
        for name in self.FILES:
            target = os.path.join(self.root, name)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(os.path.join(REPO, name), target)

    def test_release_current_on_the_real_files(self):
        version = releaselib.read_marketing_version(self.get(bump.XCCONFIG))
        if releaselib.changelog_state(self.get(bump.CHANGELOG), version) == "released":
            self.assert_fails_untouched("既にある", "--release-current")
            self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["status"], "released")
            for name, before, _ in bump.FIRST_RELEASE_REWRITES:
                self.assertNotIn(before, self.get(name), "公開前の文が残っている")
            return
        code, _, err = self.run_bump("--release-current", "--date", "2026-12-01")
        self.assertEqual(code, 0, err)
        self.assertEqual(releaselib.changelog_state(self.get(bump.CHANGELOG), version), "released")
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["status"], "released")
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["version"], version)
        for name, before, after in bump.FIRST_RELEASE_REWRITES:
            self.assertNotIn(before, self.get(name))
            self.assertIn(after, self.get(name))
        # 公開のための本文が作れる。
        notes = releaselib.build_release_notes(self.get(bump.CHANGELOG), version)
        self.assertNotIn("unreleased", notes.split("### Features")[0])

    def test_release_json_matches_the_app_version(self):
        self.assertEqual(json.loads(self.get(bump.RELEASE_JSON))["version"],
                         releaselib.read_marketing_version(self.get(bump.XCCONFIG)))


if __name__ == "__main__":
    unittest.main()
