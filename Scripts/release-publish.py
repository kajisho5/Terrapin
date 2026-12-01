#!/usr/bin/env python3
"""release.yml の最後のジョブ（publish）の本体。公証済みの dmg を GitHub のリリースに添付する。
標準ライブラリだけで動く（GitHub の操作は gh コマンド）。手順は docs/RELEASING.md。

  python3 Scripts/release-publish.py --tag v0.1.0 --publish true --notes-version 0.1.0 \
      --dist dist --repo kajisho5/Terrapin --target <コミット>

やること:
  1. dist にある dmg が 1 つで、名前が Terrapin-<タグから v を除いたもの>.dmg であることを確かめる
     （Homebrew の Cask が、この名前でダウンロードする）。
  2. 同じタグのリリースを調べる。公開済みがあれば、何もせず成功で終わる（二重に作らない）。
     下書きがあれば消してから作り直す（前の実行の残りを、新しいビルドで置き換える）。
  3. CHANGELOG.md から本文を作り、リリースを作る。
     公開のとき: --draft を付けない（タグは GitHub が --target のコミットに作る）。正式なバージョンには --latest。
     下書きのとき: --draft。ハイフン入りのタグ（試験用）には、どちらのときも --prerelease。
"""
import argparse
import glob
import json
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import releaselib  # noqa: E402
from releaselib import ReleaseError  # noqa: E402


def run_gh(args):
    """gh を実行して標準出力を返す。失敗は止める。"""
    result = subprocess.run(["gh"] + args, capture_output=True, text=True)
    if result.returncode != 0:
        raise ReleaseError(f"gh {' '.join(args[:3])} … が失敗した: {result.stderr.strip()}")
    return result.stdout


def find_dmg(dist, tag):
    expected = f"Terrapin-{releaselib.tag_version(tag)}.dmg"
    found = sorted(glob.glob(os.path.join(dist, "*.dmg")))
    if [os.path.basename(path) for path in found] != [expected]:
        names = ", ".join(os.path.basename(path) for path in found) or "無し"
        raise ReleaseError(f"{dist} の dmg は {expected} の 1 つだけのはず（あったもの: {names}）")
    return found[0]


def create_flags(tag, publish):
    """gh release create に足す印。"""
    prerelease = "-" in tag
    flags = []
    if not publish:
        flags.append("--draft")
    if prerelease:
        flags.append("--prerelease")
    if publish:
        flags.append("--latest=false" if prerelease else "--latest")
    return flags


def existing_releases(repository, tag, gh=run_gh):
    """同じタグのリリース（下書きを含む）。下書きは、書き込みの権限のあるトークンにだけ見える。"""
    out = gh(["api", "--paginate", f"repos/{repository}/releases?per_page=100",
              "--jq", ".[] | {id, tag_name, draft}"])
    releases = [json.loads(line) for line in out.splitlines() if line.strip()]
    return [r for r in releases if r["tag_name"] == tag]


def publish(*, tag, publish_now, notes_version, dist, repository, target, changelog_text, gh=run_gh, log=print):
    if not releaselib.TAG_RE.match(tag):
        raise ReleaseError(f"タグ名の形が違う: {tag}")
    dmg = find_dmg(dist, tag)
    notes = releaselib.build_release_notes(
        changelog_text, notes_version, releaselib.tag_version(tag), allow_unreleased=not publish_now)

    same = existing_releases(repository, tag, gh)
    if any(r["draft"] is False for r in same):
        log(f"::notice::{tag} のリリースは公開済みなので、何もしない")
        return "skipped"
    for release in same:
        log(f"::notice::{tag} の前の下書き（id {release['id']}）を消して作り直す")
        gh(["api", "-X", "DELETE", f"repos/{repository}/releases/{release['id']}"])

    with tempfile.TemporaryDirectory() as folder:
        notes_file = os.path.join(folder, "notes.md")
        with open(notes_file, "w", encoding="utf-8") as f:
            f.write(notes)
        gh(["release", "create", tag, dmg, "--repo", repository, "--target", target,
            "--title", f"Terrapin {releaselib.tag_version(tag)}", "--notes-file", notes_file]
           + create_flags(tag, publish_now))
    log(f"::notice::{tag} の{'リリースを公開した' if publish_now else '下書きを作った'}")
    return "published" if publish_now else "drafted"


def main(argv=None):
    parser = argparse.ArgumentParser(description="公証済みの dmg を GitHub のリリースに添付する")
    parser.add_argument("--tag", required=True)
    parser.add_argument("--publish", required=True, choices=["true", "false"])
    parser.add_argument("--notes-version", required=True)
    parser.add_argument("--dist", required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--target", required=True)
    parser.add_argument("--changelog", default="CHANGELOG.md")
    args = parser.parse_args(argv)
    try:
        with open(args.changelog, encoding="utf-8") as f:
            changelog_text = f.read()
        publish(tag=args.tag, publish_now=args.publish == "true", notes_version=args.notes_version,
                dist=args.dist, repository=args.repo, target=args.target, changelog_text=changelog_text)
    except (OSError, ReleaseError) as error:
        print(f"::error::{error}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
