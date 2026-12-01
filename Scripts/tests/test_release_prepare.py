"""Scripts/release-prepare.py（release.yml の最初の判定）の試験。GitHub には問い合わせない（偽物の答えを渡す）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import os
import sys
import types
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from release_test_support import load  # noqa: E402

prepare = load("release-prepare.py")
releaselib = load("releaselib.py")

SHA = "1111111111111111111111111111111111111111"
OTHER = "2222222222222222222222222222222222222222"


def decide(trigger, *, tag="", publish=False, ref="refs/heads/main", marketing="0.1.0", state="released",
           tag_sha=None, published=False):
    """きっかけごとの入力を組み立てて判定する。asked には、GitHub に問い合わせたタグが入る。"""
    asked = []

    def lookup(name):
        asked.append(name)
        return prepare.Remote(tag_sha, published)

    event = {"auto": ("push", "branch", "main"), "tag": ("push", "tag", tag),
             "manual": ("workflow_dispatch", "branch", "main")}[trigger]
    decision = prepare.decide(
        event_name=event[0], ref_type=event[1], ref_name=event[2],
        ref=f"refs/tags/{tag}" if trigger == "tag" else ref, sha=SHA, default_branch="main",
        input_tag=tag if trigger == "manual" else "", input_publish=publish,
        marketing_version=marketing, changelog_state=state, lookup=lookup)
    return decision, asked


class AutoTests(unittest.TestCase):
    def test_publishes_new_version(self):
        decision, asked = decide("auto", marketing="0.2.0")
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "v0.2.0", "version": "0.2.0", "notes_version": "0.2.0", "publish": "true"})
        self.assertEqual(asked, ["v0.2.0"])

    def test_already_published_does_nothing_and_succeeds(self):
        decision, _ = decide("auto", published=True, tag_sha=SHA)
        self.assertEqual(decision.outputs()["run"], "false")
        self.assertEqual(decision.outputs()["publish"], "false")
        self.assertFalse(decision.warning)

    def test_tag_without_release_is_not_published_automatically(self):
        decision, _ = decide("auto", tag_sha=SHA)
        self.assertFalse(decision.run)
        self.assertTrue(decision.warning)
        self.assertIn("docs/RELEASING.md", decision.message)

    def test_test_version_is_not_published(self):
        decision, asked = decide("auto", marketing="0.2.0-test")
        self.assertFalse(decision.run)
        self.assertTrue(decision.warning)
        self.assertEqual(asked, [])

    def test_malformed_version_fails(self):
        for bad in ("0.2", "1", "0.2.0.1", "v0.2.0", "0.2.x"):
            with self.subTest(bad), self.assertRaisesRegex(releaselib.ReleaseError, "MARKETING_VERSION"):
                decide("auto", marketing=bad)

    def test_changelog_not_ready_fails(self):
        for state, words in (("unreleased", "未公開のまま"), ("missing", "節が無い"), ("empty", "本文が空")):
            with self.subTest(state), self.assertRaisesRegex(releaselib.ReleaseError, words):
                decide("auto", state=state)

    def test_other_branch_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "main への push"):
            decide("auto", ref="refs/heads/feature/payment")


class ManualTests(unittest.TestCase):
    def test_empty_tag_builds_only(self):
        decision, asked = decide("manual", state="unreleased")
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "", "version": "", "notes_version": "", "publish": "false"})
        self.assertEqual(asked, [])

    def test_empty_tag_with_publish_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "release_tag"):
            decide("manual", publish=True)

    def test_draft(self):
        decision, _ = decide("manual", tag="v0.1.0", state="unreleased")
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "v0.1.0", "version": "0.1.0", "notes_version": "0.1.0", "publish": "false"})

    def test_test_draft_passes_even_when_versions_differ(self):
        decision, _ = decide("manual", tag="v0.0.1-test", state="unreleased", ref="refs/heads/feature/payment")
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "v0.0.1-test", "version": "0.0.1-test", "notes_version": "0.1.0",
            "publish": "false"})

    def test_draft_over_published_release_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "公開済み"):
            decide("manual", tag="v0.1.0", published=True, tag_sha=SHA)

    def test_draft_needs_a_changelog_section(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "節が無い"):
            decide("manual", tag="v0.1.0", state="missing")

    def test_publish(self):
        decision, _ = decide("manual", tag="v0.1.0", publish=True)
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "v0.1.0", "version": "0.1.0", "notes_version": "0.1.0", "publish": "true"})

    def test_publish_test_tag_of_same_version(self):
        decision, _ = decide("manual", tag="v0.1.0-rc.1", publish=True)
        self.assertTrue(decision.publish)
        self.assertEqual(decision.version, "0.1.0-rc.1")

    def test_publish_version_mismatch_fails(self):
        for tag in ("v0.2.0", "v0.0.1-test", "v0.1"):
            with self.subTest(tag), self.assertRaisesRegex(releaselib.ReleaseError, "食い違う"):
                decide("manual", tag=tag, publish=True)

    def test_publish_from_other_branch_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "main から"):
            decide("manual", tag="v0.1.0", publish=True, ref="refs/heads/feature/payment")

    def test_publish_with_unreleased_changelog_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "未公開のまま"):
            decide("manual", tag="v0.1.0", publish=True, state="unreleased")

    def test_publish_already_published_does_nothing(self):
        decision, _ = decide("manual", tag="v0.1.0", publish=True, published=True, tag_sha=SHA)
        self.assertFalse(decision.run)

    def test_publish_retry_with_tag_on_same_commit(self):
        decision, _ = decide("manual", tag="v0.1.0", publish=True, tag_sha=SHA)
        self.assertTrue(decision.run and decision.publish)

    def test_publish_with_tag_on_other_commit_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "別のコミット"):
            decide("manual", tag="v0.1.0", publish=True, tag_sha=OTHER)

    def test_bad_tag_shapes_fail(self):
        for bad in ("0.1.0", "v", "v0.1.0 ", "v0.1.0;echo", "v0.1.0-", "v0.1.0-a_b", "release", "v1.2.3.4.5",
                    "v0.1.0\n", "v0.1.0'x"):
            for publish in (False, True):
                with self.subTest(bad=bad, publish=publish), self.assertRaisesRegex(releaselib.ReleaseError, "タグ名"):
                    decide("manual", tag=bad, publish=publish)


class TagTests(unittest.TestCase):
    def test_tag_push_makes_a_draft(self):
        decision, _ = decide("tag", tag="v0.1.0", state="unreleased", tag_sha=SHA)
        self.assertEqual(decision.outputs(), {
            "run": "true", "tag": "v0.1.0", "version": "0.1.0", "notes_version": "0.1.0", "publish": "false"})

    def test_test_tag_makes_a_draft_even_when_versions_differ(self):
        decision, _ = decide("tag", tag="v0.0.1-test", state="unreleased", tag_sha=SHA)
        self.assertTrue(decision.run)
        self.assertFalse(decision.publish)

    def test_tag_of_published_release_does_nothing(self):
        decision, _ = decide("tag", tag="v0.1.0", tag_sha=SHA, published=True)
        self.assertFalse(decision.run)

    def test_bad_tag_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "タグ名"):
            decide("tag", tag="version-1", tag_sha=SHA)


class OtherTriggerTests(unittest.TestCase):
    def test_unknown_event_fails(self):
        with self.assertRaisesRegex(releaselib.ReleaseError, "きっかけ"):
            prepare.trigger_of("pull_request", "branch")


def fake_run(replies):
    """コマンドの先頭の語ごとに、決まった答えを返す偽物。"""
    def run(args):
        code, out, err = replies[args[0]]
        return types.SimpleNamespace(returncode=code, stdout=out, stderr=err)
    return run


class RemoteTests(unittest.TestCase):
    def test_tag_sha(self):
        run = fake_run({"git": (0, f"{SHA}\trefs/tags/v0.1.0\n", "")})
        self.assertEqual(prepare.remote_tag_sha("v0.1.0", run), SHA)

    def test_annotated_tag_uses_the_commit(self):
        run = fake_run({"git": (0, f"{OTHER}\trefs/tags/v0.1.0\n{SHA}\trefs/tags/v0.1.0^{{}}\n", "")})
        self.assertEqual(prepare.remote_tag_sha("v0.1.0", run), SHA)

    def test_no_tag(self):
        self.assertIsNone(prepare.remote_tag_sha("v0.1.0", fake_run({"git": (0, "", "")})))

    def test_ls_remote_failure_stops(self):
        with self.assertRaises(releaselib.ReleaseError):
            prepare.remote_tag_sha("v0.1.0", fake_run({"git": (128, "", "fatal: unable to access")}))

    def test_published_release(self):
        run = fake_run({"gh": (0, '{"tag_name": "v0.1.0", "draft": false}', "")})
        self.assertTrue(prepare.remote_published("example/sample-shop", "v0.1.0", run))

    def test_no_release(self):
        run = fake_run({"gh": (1, '{"message":"Not Found","status":"404"}', "gh: Not Found (HTTP 404)")})
        self.assertFalse(prepare.remote_published("example/sample-shop", "v0.1.0", run))

    def test_other_api_failure_is_not_treated_as_absent(self):
        run = fake_run({"gh": (1, "", "gh: API rate limit exceeded (HTTP 403)")})
        with self.assertRaises(releaselib.ReleaseError):
            prepare.remote_published("example/sample-shop", "v0.1.0", run)


if __name__ == "__main__":
    unittest.main()
