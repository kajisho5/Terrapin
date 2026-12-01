"""Scripts/release-publish.py（リリースを作る最後の段）の試験。gh は呼ばず、呼ぶはずの引数を記録して確かめる。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from release_test_support import RELEASED_010, UNRELEASED_010, load  # noqa: E402

release_publish = load("release-publish.py")
releaselib = load("releaselib.py")

REPO_NAME = "example/sample-shop"
SHA = "1111111111111111111111111111111111111111"


class FakeGh:
    """gh の代わり。リリースの一覧を返し、ほかの呼び出しは記録する。本文のファイルは、消される前に読んでおく。"""

    def __init__(self, releases=()):
        self.releases = list(releases)
        self.calls = []
        self.notes = None

    def __call__(self, args):
        self.calls.append(args)
        if args[:2] == ["api", "--paginate"]:
            return "".join(json.dumps(r) + "\n" for r in self.releases)
        if args[:2] == ["release", "create"]:
            with open(args[args.index("--notes-file") + 1], encoding="utf-8") as f:
                self.notes = f.read()
        return ""

    def created(self):
        return [c for c in self.calls if c[:2] == ["release", "create"]]

    def deleted(self):
        return [c for c in self.calls if c[:3] == ["api", "-X", "DELETE"]]


class PublishTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dist = folder.name
        self.log = []

    def add_dmg(self, name):
        path = os.path.join(self.dist, name)
        with open(path, "wb") as f:
            f.write(b"sample")
        return path

    def publish(self, gh, tag="v0.1.0", publish_now=True, changelog_text=RELEASED_010, notes_version="0.1.0"):
        return release_publish.publish(
            tag=tag, publish_now=publish_now, notes_version=notes_version, dist=self.dist, repository=REPO_NAME,
            target=SHA, changelog_text=changelog_text, gh=gh, log=self.log.append)

    def test_publish_has_no_draft_flag_and_is_latest(self):
        dmg = self.add_dmg("Terrapin-0.1.0.dmg")
        gh = FakeGh()
        self.assertEqual(self.publish(gh), "published")
        (call,) = gh.created()
        self.assertEqual(call[:11], ["release", "create", "v0.1.0", dmg, "--repo", REPO_NAME, "--target", SHA,
                                     "--title", "Terrapin 0.1.0", "--notes-file"])
        self.assertEqual(call[12:], ["--latest"])
        self.assertNotIn("--draft", call)
        self.assertNotIn("--generate-notes", call)
        self.assertEqual(gh.notes, releaselib.build_release_notes(RELEASED_010, "0.1.0"))
        self.assertEqual(gh.deleted(), [])

    def test_draft_has_draft_flag(self):
        self.add_dmg("Terrapin-0.1.0.dmg")
        gh = FakeGh()
        self.assertEqual(self.publish(gh, publish_now=False, changelog_text=UNRELEASED_010), "drafted")
        self.assertEqual(gh.created()[0][12:], ["--draft"])

    def test_test_draft_is_prerelease_and_uses_current_notes(self):
        self.add_dmg("Terrapin-0.0.1-test.dmg")
        gh = FakeGh()
        self.publish(gh, tag="v0.0.1-test", publish_now=False, changelog_text=UNRELEASED_010)
        call = gh.created()[0]
        self.assertEqual(call[9], "Terrapin 0.0.1-test")
        self.assertEqual(call[12:], ["--draft", "--prerelease"])
        self.assertIn("`Terrapin-0.0.1-test.dmg`", gh.notes)

    def test_published_prerelease_is_not_latest(self):
        self.add_dmg("Terrapin-0.1.0-rc.1.dmg")
        gh = FakeGh()
        self.publish(gh, tag="v0.1.0-rc.1")
        self.assertEqual(gh.created()[0][12:], ["--prerelease", "--latest=false"])

    def test_flags(self):
        self.assertEqual(release_publish.create_flags("v0.1.0", True), ["--latest"])
        self.assertEqual(release_publish.create_flags("v0.1.0", False), ["--draft"])
        self.assertEqual(release_publish.create_flags("v0.1.0-rc.1", True), ["--prerelease", "--latest=false"])
        self.assertEqual(release_publish.create_flags("v0.0.1-test", False), ["--draft", "--prerelease"])

    def test_existing_published_release_is_left_alone(self):
        self.add_dmg("Terrapin-0.1.0.dmg")
        gh = FakeGh([{"id": 7, "tag_name": "v0.1.0", "draft": False}])
        self.assertEqual(self.publish(gh), "skipped")
        self.assertEqual(gh.created(), [])
        self.assertEqual(gh.deleted(), [])

    def test_existing_draft_is_replaced(self):
        self.add_dmg("Terrapin-0.1.0.dmg")
        gh = FakeGh([{"id": 7, "tag_name": "v0.1.0", "draft": True},
                     {"id": 8, "tag_name": "v0.0.1-test", "draft": True}])
        self.assertEqual(self.publish(gh), "published")
        self.assertEqual(gh.deleted(), [["api", "-X", "DELETE", f"repos/{REPO_NAME}/releases/7"]])
        self.assertEqual(len(gh.created()), 1)
        # 消すのは、作る前。
        self.assertLess(gh.calls.index(gh.deleted()[0]), gh.calls.index(gh.created()[0]))

    def test_publish_with_unreleased_changelog_fails_before_touching_github(self):
        self.add_dmg("Terrapin-0.1.0.dmg")
        gh = FakeGh([{"id": 7, "tag_name": "v0.1.0", "draft": True}])
        with self.assertRaisesRegex(releaselib.ReleaseError, "未公開のまま"):
            self.publish(gh, changelog_text=UNRELEASED_010)
        self.assertEqual(gh.calls, [])

    def test_wrong_dmg_name_fails(self):
        self.add_dmg("Terrapin-0.1.1.dmg")
        gh = FakeGh()
        with self.assertRaisesRegex(releaselib.ReleaseError, "Terrapin-0.1.0.dmg"):
            self.publish(gh)
        self.assertEqual(gh.calls, [])

    def test_no_dmg_or_two_dmgs_fail(self):
        with self.assertRaises(releaselib.ReleaseError):
            self.publish(FakeGh())
        self.add_dmg("Terrapin-0.1.0.dmg")
        self.add_dmg("Terrapin-0.1.0-copy.dmg")
        with self.assertRaises(releaselib.ReleaseError):
            self.publish(FakeGh())

    def test_bad_tag_fails(self):
        self.add_dmg("Terrapin-0.1.0.dmg")
        with self.assertRaisesRegex(releaselib.ReleaseError, "タグ名"):
            self.publish(FakeGh(), tag="0.1.0")


if __name__ == "__main__":
    unittest.main()
