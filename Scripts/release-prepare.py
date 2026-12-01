#!/usr/bin/env python3
"""release.yml の最初のジョブ（prepare）の判定。タグ名・バージョン・公開するか・そもそも走らせるかを決める。
標準ライブラリだけで動く。手順と、きっかけごとの動きは docs/RELEASING.md。

きっかけは 3 つ:
  auto   main への push で Config/Base.xcconfig が変わった。MARKETING_VERSION のバージョンを公開まで行う
  manual 手動実行（workflow_dispatch）。release_tag が空なら dmg を作るだけ。publish が true なら公開、false なら下書き
  tag    v で始まるタグの push。下書きを作る

読む環境変数（GitHub Actions が入れるもの）: GITHUB_EVENT_NAME、GITHUB_REF_TYPE、GITHUB_REF_NAME、GITHUB_REF、
GITHUB_SHA、GITHUB_REPOSITORY、GITHUB_OUTPUT。release.yml が入れるもの: INPUT_TAG、INPUT_PUBLISH、DEFAULT_BRANCH、GH_TOKEN。
結果は GITHUB_OUTPUT に run・tag・version・notes_version・publish を書く。止めるときは終了コード 1。
"""
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import releaselib  # noqa: E402
from releaselib import ReleaseError  # noqa: E402


class Remote:
    """GitHub の側の今の状態。tag_sha はタグの指すコミット（タグが無ければ None）、
    published は公開済みのリリースがあるか（下書きは、このジョブの権限では見えないので含まない）。"""

    def __init__(self, tag_sha=None, published=False):
        self.tag_sha = tag_sha
        self.published = published


class Decision:
    def __init__(self, run, tag="", publish=False, notes_version="", message="", warning=False):
        self.run = run
        self.tag = tag
        self.publish = publish
        self.notes_version = notes_version   # リリースの本文に使う CHANGELOG.md の節のバージョン
        self.message = message
        self.warning = warning               # 走らせない理由が、人に見てほしいものか

    @property
    def version(self):
        return releaselib.tag_version(self.tag) if self.tag else ""

    def outputs(self):
        return {
            "run": "true" if self.run else "false",
            "tag": self.tag,
            "version": self.version,
            "notes_version": self.notes_version,
            "publish": "true" if self.publish else "false",
        }


def skip(message, warning=False):
    return Decision(False, message=message, warning=warning)


def trigger_of(event_name, ref_type):
    if event_name == "workflow_dispatch":
        return "manual"
    if event_name == "push" and ref_type == "tag":
        return "tag"
    if event_name == "push" and ref_type == "branch":
        return "auto"
    raise ReleaseError(f"想定していないきっかけ: {event_name}（{ref_type}）")


def check_tag_shape(tag):
    if not releaselib.TAG_RE.match(tag):
        raise ReleaseError(f"タグ名は v0.1.0 や v0.0.1-test の形にしてください: {tag}")


def check_notes(state, version, publish):
    """リリースの本文を作れるかを、時間のかかるビルドの前に確かめる。"""
    if state == "missing":
        raise ReleaseError(f"CHANGELOG.md に {version} の節が無い（リリースの本文を作れない）")
    if state == "empty":
        raise ReleaseError(f"CHANGELOG.md の {version} の節の本文が空（リリースの本文を作れない）")
    if publish and state != "released":
        raise ReleaseError(
            f"CHANGELOG.md の {version} の節が未公開のまま。公開する前に bump-version.py で日付を入れる（docs/RELEASING.md）")


def decide(*, event_name, ref_type, ref_name, ref, sha, default_branch, input_tag, input_publish,
           marketing_version, changelog_state, lookup):
    """判定の本体。lookup(tag) は Remote を返す（試験では偽物を渡す）。
    changelog_state は、CHANGELOG.md の marketing_version の節の状態（releaselib.changelog_state の値）。"""
    trigger = trigger_of(event_name, ref_type)
    default_ref = f"refs/heads/{default_branch}"

    if trigger == "auto":
        if ref != default_ref:
            raise ReleaseError(f"自動の公開は {default_branch} への push だけで行う（今は {ref}）")
        if "-" in marketing_version:
            return skip(f"MARKETING_VERSION（{marketing_version}）は試験用（ハイフン入り）なので、自動では公開しない", warning=True)
        if not releaselib.VERSION_RE.match(marketing_version):
            raise ReleaseError(f"MARKETING_VERSION は 0.1.0 の形にしてください: {marketing_version}")
        tag = "v" + marketing_version
        remote = lookup(tag)
        if remote.published:
            return skip(f"{tag} は公開済みなので、何もしない")
        if remote.tag_sha:
            return skip(
                f"タグ {tag} が既にある（リリースは無い）ので、自動では公開しない。"
                "やり直し方は docs/RELEASING.md の「失敗したときのやり直し」", warning=True)
        check_notes(changelog_state, marketing_version, publish=True)
        return Decision(True, tag, True, marketing_version, f"{tag} を公開する（自動）")

    if trigger == "tag":
        tag = ref_name
        check_tag_shape(tag)
        if lookup(tag).published:
            return skip(f"{tag} は公開済みなので、何もしない（リリースの公開と一緒に作られたタグ）")
        check_notes(changelog_state, marketing_version, publish=False)
        return Decision(True, tag, False, marketing_version, f"{tag} の下書きを作る（タグの push）")

    # manual
    tag = input_tag
    if tag == "":
        if input_publish:
            raise ReleaseError("publish をオンにするときは release_tag を入れてください")
        return Decision(True, message="dmg を Artifacts に出すだけ（リリースは作らない）")
    check_tag_shape(tag)
    if not input_publish:
        if lookup(tag).published:
            raise ReleaseError(f"{tag} は公開済み。公開済みのリリースがあるタグに、下書きは作れない")
        check_notes(changelog_state, marketing_version, publish=False)
        return Decision(True, tag, False, marketing_version, f"{tag} の下書きを作る（手動）")
    if ref != default_ref:
        raise ReleaseError(f"公開は {default_branch} から実行してください（今は {ref}）")
    base = releaselib.tag_base_version(tag)
    if base != marketing_version:
        raise ReleaseError(
            f"タグのバージョン（{base}）と Config/Base.xcconfig の MARKETING_VERSION（{marketing_version}）が食い違う")
    remote = lookup(tag)
    if remote.published:
        return skip(f"{tag} は公開済みなので、何もしない")
    if remote.tag_sha and remote.tag_sha != sha:
        raise ReleaseError(
            f"タグ {tag} が別のコミット（{remote.tag_sha}）を指している（今は {sha}）。"
            "タグを消してからやり直す（docs/RELEASING.md の「失敗したときのやり直し」）")
    check_notes(changelog_state, marketing_version, publish=True)
    return Decision(True, tag, True, marketing_version, f"{tag} を公開する（手動）")


def run_command(args):
    return subprocess.run(args, capture_output=True, text=True)


def remote_tag_sha(tag, run=run_command):
    """origin のタグが指すコミット。注釈つきのタグは、中のコミット（^{} の行）を返す。無ければ None。"""
    result = run(["git", "ls-remote", "--tags", "origin", f"refs/tags/{tag}", f"refs/tags/{tag}^{{}}"])
    if result.returncode != 0:
        raise ReleaseError(f"git ls-remote が失敗した: {result.stderr.strip()}")
    plain = peeled = None
    for line in result.stdout.splitlines():
        sha, _, name = line.partition("\t")
        if name == f"refs/tags/{tag}^{{}}":
            peeled = sha
        elif name == f"refs/tags/{tag}":
            plain = sha
    return peeled or plain


def remote_published(repository, tag, run=run_command):
    """公開済みのリリースがそのタグにあるか。404（無い）以外の失敗は、無いことにせず止める。"""
    result = run(["gh", "api", f"repos/{repository}/releases/tags/{tag}"])
    if result.returncode == 0:
        data = json.loads(result.stdout)
        return data.get("draft") is False
    if "HTTP 404" in result.stderr:
        return False
    raise ReleaseError(f"リリースの確認（gh api）が失敗した: {result.stderr.strip()}")


def main():
    env = os.environ
    try:
        with open("Config/Base.xcconfig", encoding="utf-8") as f:
            marketing_version = releaselib.read_marketing_version(f.read())
        with open("CHANGELOG.md", encoding="utf-8") as f:
            state = releaselib.changelog_state(f.read(), marketing_version)
        repository = env["GITHUB_REPOSITORY"]
        decision = decide(
            event_name=env["GITHUB_EVENT_NAME"],
            ref_type=env.get("GITHUB_REF_TYPE", ""),
            ref_name=env.get("GITHUB_REF_NAME", ""),
            ref=env.get("GITHUB_REF", ""),
            sha=env["GITHUB_SHA"],
            default_branch=env["DEFAULT_BRANCH"],
            input_tag=env.get("INPUT_TAG", ""),
            input_publish=env.get("INPUT_PUBLISH", "") == "true",
            marketing_version=marketing_version,
            changelog_state=state,
            lookup=lambda tag: Remote(remote_tag_sha(tag), remote_published(repository, tag)),
        )
    except (OSError, KeyError, ReleaseError) as error:
        print(f"::error::{error}")
        return 1
    outputs = decision.outputs()
    with open(env["GITHUB_OUTPUT"], "a", encoding="utf-8") as f:
        for key, value in outputs.items():
            f.write(f"{key}={value}\n")
    print(("::warning::" if decision.warning else "::notice::") + decision.message)
    print(json.dumps(outputs, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
