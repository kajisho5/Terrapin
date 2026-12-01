""".github/workflows/release.yml の形の確認（きっかけ・権限・公開の条件）と、tap に置くワークフローの確認。
公開か下書きかの印（--draft など）は Scripts/release-publish.py が決めるので、その試験は test_release_publish.py にある。

YAML として読む確認は PyYAML が要る。無い環境（Mac の実行機の python3 など）では、その組だけ飛ばし、
文字として読む確認（WorkflowTextTests）だけを行う。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import os
import re
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from release_test_support import REPO  # noqa: E402

try:
    import yaml
except ImportError:
    yaml = None

WORKFLOW = os.path.join(REPO, ".github", "workflows", "release.yml")
TAP_WORKFLOW = os.path.join(REPO, "packaging", "homebrew-tap", ".github", "workflows", "update-cask.yml")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def code_lines(text):
    """コメントだけの行を除いた行。"""
    return [line for line in text.split("\n") if not line.lstrip().startswith("#")]


class WorkflowTextTests(unittest.TestCase):
    def setUp(self):
        self.text = read(WORKFLOW)
        self.code = "\n".join(code_lines(self.text))

    def test_automatic_trigger_is_limited_to_the_version_file_on_main(self):
        self.assertIn('    branches: [main]\n    paths: ["Config/Base.xcconfig"]\n    tags: ["v*"]\n', self.code)

    def test_manual_publish_input_defaults_to_draft(self):
        self.assertRegex(self.code, r"      publish:\n        description: .*\n        type: boolean\n        default: false\n")

    def test_only_one_job_can_write(self):
        self.assertEqual(self.code.count("contents: write"), 1)
        self.assertIn("\npermissions:\n  contents: read\n", self.code)
        publish_job = self.code[self.code.index("\n  publish:\n    name:"):]
        self.assertIn("contents: write", publish_job)

    def test_releases_do_not_run_at_the_same_time(self):
        self.assertIn("\nconcurrency:\n  group: release\n  cancel-in-progress: false\n", self.code)

    def test_draft_or_publish_is_decided_by_the_scripts(self):
        self.assertIn("python3 Scripts/release-prepare.py", self.code)
        self.assertIn('python3 Scripts/release-publish.py --tag "$TAG" --publish "$PUBLISH"', self.code)
        # ワークフローに印を直接書かない（書くと、公開のときにも下書きになる書き間違いが起きうる）。
        for flag in ("--draft", "--prerelease", "--latest", "--generate-notes"):
            self.assertNotIn(flag, self.code)

    def test_inputs_and_event_values_are_not_expanded_into_scripts(self):
        """${{ }} を書いてよいのは、env:・with:・outputs:・if: などの値だけ。run: の中には書かない。
        入力とブランチ名などは、env: の行にだけ出てくる。"""
        in_run = False
        run_indent = 0
        for number, line in enumerate(self.text.split("\n"), 1):
            stripped = line.strip()
            indent = len(line) - len(line.lstrip())
            if in_run and stripped and indent <= run_indent:
                in_run = False
            if in_run:
                self.assertNotIn("${{", line, f"{number} 行目: run: の中に式がある")
            # 手順（steps の中）の run: だけを見る。outputs の run（判定の結果の名前）は別物。
            match = re.match(r"(?:      - |        )run:\s*(.*)$", line)
            if match:
                self.assertNotIn("${{", match.group(1), f"{number} 行目: run: の中に式がある")
                in_run = match.group(1) in ("|", ">", "|-", ">-")
                run_indent = 8
        for number, line in enumerate(code_lines(self.text), 1):
            if re.search(r"\$\{\{\s*(inputs\.|github\.event\.|github\.ref|github\.head_ref)", line):
                self.assertRegex(line, r"^\s+[A-Z_]+: \$\{\{ [a-z_.]+ \}\}$", f"env: の値でない所で使っている: {line}")

    def test_scripts_exist(self):
        for name in ("release-prepare.py", "release-publish.py", "release-notes.py", "releaselib.py",
                     "bump-version.py", "release-build.sh", "smoke-test.sh"):
            self.assertTrue(os.path.isfile(os.path.join(REPO, "Scripts", name)), name)


@unittest.skipUnless(yaml, "PyYAML が無いので、YAML として読む確認は飛ばす")
class WorkflowYamlTests(unittest.TestCase):
    def setUp(self):
        self.workflow = yaml.safe_load(read(WORKFLOW))
        self.on = self.workflow[True]   # YAML 1.1 では、キーの on は真偽値として読まれる
        self.jobs = self.workflow["jobs"]

    def test_triggers(self):
        self.assertEqual(set(self.on), {"workflow_dispatch", "push"})
        self.assertEqual(self.on["push"], {"branches": ["main"], "paths": ["Config/Base.xcconfig"], "tags": ["v*"]})
        inputs = self.on["workflow_dispatch"]["inputs"]
        self.assertEqual(set(inputs), {"release_tag", "publish"})
        self.assertEqual(inputs["release_tag"]["default"], "")
        self.assertEqual((inputs["publish"]["type"], inputs["publish"]["default"]), ("boolean", False))

    def test_permissions_are_minimal(self):
        self.assertEqual(self.workflow["permissions"], {"contents": "read"})
        with_permissions = {name: job["permissions"] for name, job in self.jobs.items() if "permissions" in job}
        self.assertEqual(with_permissions, {"publish": {"contents": "write"}})

    def test_concurrency(self):
        self.assertEqual(self.workflow["concurrency"], {"group": "release", "cancel-in-progress": False})

    def test_job_order_and_conditions(self):
        self.assertEqual(list(self.jobs), ["prepare", "mac", "verify", "publish"])
        self.assertEqual(self.jobs["mac"]["needs"], "prepare")
        self.assertEqual(self.jobs["mac"]["if"], "needs.prepare.outputs.run == 'true'")
        self.assertEqual(self.jobs["verify"]["needs"], "mac")
        self.assertNotIn("if", self.jobs["verify"])
        # 公開の前に必ず verify を通す: needs に入っていて、if が前のジョブの失敗を見逃す形でない。
        self.assertEqual(self.jobs["publish"]["needs"], ["prepare", "mac", "verify"])
        condition = self.jobs["publish"]["if"]
        self.assertEqual(condition, "needs.prepare.outputs.run == 'true' && needs.prepare.outputs.tag != ''")
        for word in ("always()", "failure()", "cancelled()", "!"):
            self.assertNotIn(word, condition.replace("!=", ""))
        for name in ("mac", "verify", "publish"):
            self.assertNotIn("continue-on-error", self.jobs[name])

    def test_prepare_outputs_and_inputs(self):
        prepare = self.jobs["prepare"]
        self.assertEqual(set(prepare["outputs"]), {"run", "tag", "version", "notes_version", "publish"})
        step = prepare["steps"][-1]
        self.assertEqual(step["run"], "python3 Scripts/release-prepare.py")
        self.assertEqual(step["env"], {
            "GH_TOKEN": "${{ github.token }}",
            "INPUT_TAG": "${{ inputs.release_tag }}",
            "INPUT_PUBLISH": "${{ inputs.publish }}",
            "DEFAULT_BRANCH": "${{ github.event.repository.default_branch }}",
        })

    def test_shared_workflow_call_is_unchanged(self):
        mac = self.jobs["mac"]
        self.assertEqual(mac["uses"], "kajisho5/runway/.github/workflows/mac-notarize.yml@main")
        self.assertEqual(mac["with"]["version"], "${{ needs.prepare.outputs.version }}")
        self.assertEqual(mac["with"]["build"], "RELEASE_TAG='${{ needs.prepare.outputs.tag }}' ./Scripts/release-build.sh")
        self.assertEqual(mac["secrets"], "inherit")

    def test_publish_step(self):
        steps = self.jobs["publish"]["steps"]
        self.assertTrue(steps[0]["uses"].startswith("actions/checkout@"))
        step = steps[-1]
        self.assertEqual(step["env"], {
            "GH_TOKEN": "${{ github.token }}",
            "TAG": "${{ needs.prepare.outputs.tag }}",
            "PUBLISH": "${{ needs.prepare.outputs.publish }}",
            "NOTES_VERSION": "${{ needs.prepare.outputs.notes_version }}",
        })
        self.assertIn('--target "$GITHUB_SHA"', step["run"])
        self.assertIn('--repo "$GITHUB_REPOSITORY"', step["run"])
        self.assertIn('--notes-version "$NOTES_VERSION"', step["run"])


class TapWorkflowTests(unittest.TestCase):
    """tap のリポジトリに置くワークフロー。公開したリリースを、毎日 1 回の実行で拾う。"""

    def test_daily_schedule_is_on(self):
        code = "\n".join(code_lines(read(TAP_WORKFLOW)))
        self.assertRegex(code, r'\n  schedule:\n    - cron: "\d+ \d+ \* \* \*"')
        self.assertIn("  workflow_dispatch:", code)

    @unittest.skipUnless(yaml, "PyYAML が無いので、YAML として読む確認は飛ばす")
    def test_shape(self):
        workflow = yaml.safe_load(read(TAP_WORKFLOW))
        self.assertEqual(set(workflow[True]), {"schedule", "workflow_dispatch"})
        self.assertEqual(len(workflow[True]["schedule"]), 1)
        self.assertEqual(workflow["permissions"], {"contents": "write"})


if __name__ == "__main__":
    unittest.main()
