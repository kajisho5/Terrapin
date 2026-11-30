"""scripts/update-cask.py の試験。ネットワークも Mac も要らない（応答の見本は架空の値）。

実行: python3 -m unittest discover -s tests -v   （packaging/homebrew-tap で）
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scripts", "update-cask.py")
REAL_CASK = os.path.join(ROOT, "Casks", "terrapin.rb")
REPO = "kajisho5/Terrapin"
DMG_BYTES = b"example dmg contents (fake)\n"
DMG_SHA = hashlib.sha256(DMG_BYTES).hexdigest()


def release(tag="v0.1.0", draft=False, prerelease=False, assets="default"):
    name = f"Terrapin-{tag.lstrip('v')}.dmg"
    if assets == "default":
        assets = [
            {
                "name": name,
                "state": "uploaded",
                "browser_download_url": f"https://github.com/{REPO}/releases/download/{tag}/{name}",
            }
        ]
    body = {"tag_name": tag, "draft": draft, "prerelease": prerelease}
    if assets is not None:
        body["assets"] = assets
    return body


class UpdateCaskTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.cask = os.path.join(self.dir, "terrapin.rb")
        shutil.copy(REAL_CASK, self.cask)
        self.dmg = os.path.join(self.dir, "fake.dmg")
        with open(self.dmg, "wb") as handle:
            handle.write(DMG_BYTES)

    def tearDown(self):
        shutil.rmtree(self.dir)

    def run_script(self, response, raw=None, dmg=True):
        path = os.path.join(self.dir, "release.json")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(raw if raw is not None else json.dumps(response))
        cmd = [sys.executable, "-I", SCRIPT, "--cask", self.cask, "--release-json", path, "--repo", REPO]
        if dmg:
            cmd += ["--dmg-file", self.dmg]
        return subprocess.run(cmd, capture_output=True, text=True)

    def read(self):
        with open(self.cask, encoding="utf-8") as handle:
            return handle.read()

    def test_placeholder_is_rewritten(self):
        before = self.read()
        self.assertIn("PLACEHOLDER", before)
        result = self.run_script(release("v0.1.0"))
        self.assertEqual(result.returncode, 0, result.stderr)
        after = self.read()
        self.assertIn('version "0.1.0"', after)
        self.assertIn(f'sha256 "{DMG_SHA}"', after)
        self.assertNotIn("PLACEHOLDER", after)
        self.assertNotIn("0.0.0", after)
        # version / sha256 以外は 1 文字も変わらない
        keep = lambda text: [l for l in text.split("\n") if not l.lstrip().startswith(("#", "version", "sha256"))]
        self.assertEqual(keep(before), keep(after))

    def test_newer_release_updates_again(self):
        self.assertEqual(self.run_script(release("v0.1.0")).returncode, 0)
        result = self.run_script(release("v0.2.0"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('version "0.2.0"', self.read())

    def test_up_to_date_does_nothing(self):
        self.assertEqual(self.run_script(release("v0.1.0")).returncode, 0)
        snapshot = self.read()
        # dmg を渡さない（ダウンロードしようとしたら失敗するので、触っていないことの確認にもなる）
        result = self.run_script(release("v0.1.0"), dmg=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read(), snapshot)
        self.assertIn("何もしません", result.stdout)

    def test_older_release_fails(self):
        self.assertEqual(self.run_script(release("v0.2.0")).returncode, 0)
        snapshot = self.read()
        result = self.run_script(release("v0.1.0"))
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.read(), snapshot)

    def assert_fails_untouched(self, result):
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("エラー", result.stderr)
        self.assertIn("PLACEHOLDER", self.read())

    def test_release_without_dmg_fails(self):
        self.assert_fails_untouched(self.run_script(release("v0.1.0", assets=[])))

    def test_release_with_other_asset_only_fails(self):
        other = [{"name": "notes.txt", "state": "uploaded", "browser_download_url": "https://example.invalid/notes.txt"}]
        self.assert_fails_untouched(self.run_script(release("v0.1.0", assets=other)))

    def test_missing_assets_key_fails(self):
        self.assert_fails_untouched(self.run_script(release("v0.1.0", assets=None)))

    def test_draft_fails(self):
        self.assert_fails_untouched(self.run_script(release("v0.1.0", draft=True)))

    def test_prerelease_fails(self):
        self.assert_fails_untouched(self.run_script(release("v0.1.0", prerelease=True)))

    def test_hyphen_tag_fails(self):
        self.assert_fails_untouched(self.run_script(release("v0.0.1-test")))

    def test_not_found_response_fails(self):
        self.assert_fails_untouched(self.run_script({"message": "Not Found", "status": "404"}))

    def test_broken_json_fails(self):
        self.assert_fails_untouched(self.run_script(None, raw="{not json"))

    def test_empty_file_fails(self):
        self.assert_fails_untouched(self.run_script(None, raw=""))

    def test_unexpected_download_url_fails(self):
        body = release("v0.1.0")
        body["assets"][0]["browser_download_url"] = "https://example.invalid/Terrapin-0.1.0.dmg"
        self.assert_fails_untouched(self.run_script(body))

    def test_empty_dmg_fails(self):
        open(self.dmg, "wb").close()
        self.assert_fails_untouched(self.run_script(release("v0.1.0")))

    def test_download_failure_fails(self):
        # --dmg-file を渡さずダウンロードさせる。URL の検査は通る形のまま、通信だけ繋がらない先（プロキシ）へ向ける。
        body = release("v0.1.0")
        env = dict(os.environ, HTTPS_PROXY="http://127.0.0.1:9", https_proxy="http://127.0.0.1:9")
        path = os.path.join(self.dir, "release.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(body, handle)
        result = subprocess.run(
            [sys.executable, "-I", SCRIPT, "--cask", self.cask, "--release-json", path, "--repo", REPO],
            capture_output=True, text=True, env=env,
        )
        self.assert_fails_untouched(result)

    def test_malformed_cask_fails(self):
        with open(self.cask, "w", encoding="utf-8") as handle:
            handle.write('cask "terrapin" do\n  name "Terrapin"\nend\n')
        result = self.run_script(release("v0.1.0"))
        self.assertEqual(result.returncode, 1)
        self.assertIn("エラー", result.stderr)

    def test_github_output(self):
        out = os.path.join(self.dir, "gh_output")
        path = os.path.join(self.dir, "release.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(release("v0.1.0"), handle)
        subprocess.run(
            [sys.executable, "-I", SCRIPT, "--cask", self.cask, "--release-json", path, "--repo", REPO, "--dmg-file", self.dmg],
            env=dict(os.environ, GITHUB_OUTPUT=out), check=True, capture_output=True,
        )
        with open(out, encoding="utf-8") as handle:
            self.assertEqual(handle.read(), "updated=true\nversion=0.1.0\n")


if __name__ == "__main__":
    unittest.main()
