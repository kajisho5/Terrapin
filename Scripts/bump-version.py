#!/usr/bin/env python3
"""公開するバージョンに合わせて、バージョンの書いてあるファイルをまとめて直す。標準ライブラリだけで動く。
手順の全体は docs/RELEASING.md。このスクリプトはファイルを直すだけで、コミットも公開もしない。

操作は 3 つで、1 回に 1 つだけ選ぶ（リポジトリの最上位で実行する）:

  python3 Scripts/bump-version.py 0.2.0 [--date YYYY-MM-DD]
      新しいバージョンを公開する準備。MARKETING_VERSION を 0.2.0 にし、CHANGELOG.md の未公開の節
      （「## Unreleased」／「## 未公開」か、「## 0.2.0 (unreleased)」／「## 0.2.0（未公開）」）を、公開した日つきの 0.2.0 の節にする。

  python3 Scripts/bump-version.py --release-current [--date YYYY-MM-DD]
      いまの MARKETING_VERSION のまま公開する準備（最初の公開 0.1.0 がこれ）。バージョンは変えず、
      CHANGELOG.md の「## <いまのバージョン> (unreleased)」／「（未公開）」を、公開した日つきにする。

  python3 Scripts/bump-version.py --start-unreleased
      公開のあと、次のバージョンの変更を書きためる節（「## Unreleased」／「## 未公開」）を CHANGELOG.md の先頭に作る。
      ほかのファイルは触らない。

公開の準備の 2 つは、site/src/content/release.json の version と status も直す。
最初の公開（release.json の status が unreleased のとき）だけ、README・CONTRIBUTING・SECURITY・CHANGELOG の
「まだ公開していない」という文（下の FIRST_RELEASE_REWRITES）も、公開後の文に直す。
このとき、直す前の文も直した後の文も見つからなければ、文が書き換えられているので、何も書かずに止まる。
--date を省くと、今日（UTC）の日付になる。
"""
import argparse
import datetime
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import releaselib  # noqa: E402
from releaselib import ReleaseError  # noqa: E402

XCCONFIG = "Config/Base.xcconfig"
CHANGELOG = "CHANGELOG.md"
RELEASE_JSON = "site/src/content/release.json"

RELEASES_URL = "https://github.com/kajisho5/Terrapin/releases"

# 最初の公開で変わる文。（ファイル, 公開前の文, 公開後の文）。公開後の文には、バージョンの番号を入れない
# （次のバージョンからは直さなくて済むようにする）。2 回目からの公開では、この表は使わない。
FIRST_RELEASE_REWRITES = [
    ("README.md",
     " from the shortcut menu (in development, not yet released).",
     " from the shortcut menu."),
    ("README.md",
     "Release preparations are in progress. Terrapin is not distributed yet, and there is no release to download.",
     f"Download `Terrapin-<version>.dmg` from the [latest release]({RELEASES_URL}/latest), open it, and drag Terrapin "
     "to the Applications folder. The app is signed with a Developer ID certificate and notarized by Apple. "
     "Then continue with \"Getting started\" below.\n"
     "\n"
     "With [Homebrew](https://brew.sh): `brew install --cask kajisho5/tap/terrapin`. The tap looks for a new release "
     "once a day, so a new version can take up to a day to appear there. Installing from Homebrew has not been "
     "verified on a Mac yet."),
    ("README.md",
     "Version 0.1.0 is being prepared and has not been tagged or published. It is waiting for a manual check on a "
     "physical Mac. The following have not been verified:",
     f"Released versions are on the [Releases page]({RELEASES_URL}). The manual check on a physical Mac has not been "
     "done yet. The following have not been verified:"),
    ("README.ja.md",
     "macOS 用の Git クライアントです（開発中・未公開）。",
     "macOS 用の Git クライアントです。"),
    ("README.ja.md",
     "公開の準備中です。まだ配布しておらず、ダウンロードできるリリースはありません。",
     f"[最新のリリース]({RELEASES_URL}/latest)から `Terrapin-<バージョン>.dmg` をダウンロードして開き、"
     "Terrapin を「アプリケーション」フォルダに入れます。アプリは Developer ID で署名し、Apple の公証を受けています。"
     "入れたあとは下の「使い始め」に進んでください。\n"
     "\n"
     "[Homebrew](https://brew.sh) で入れるときは `brew install --cask kajisho5/tap/terrapin` です。"
     "tap は 1 日 1 回、新しいリリースを見に行きます。そのため、新しいバージョンが入るまで 1 日ほどかかることがあります。"
     "Homebrew からのインストールは Mac ではまだ確かめていません。"),
    ("README.ja.md",
     "0.1.0 を準備中で、タグ付けも公開もしていません。Mac の実機での手動確認が済むまで待っています。次のことは未確認です。",
     f"公開したバージョンは [Releases のページ]({RELEASES_URL})にあります。"
     "Mac の実機での手動確認はまだ済んでいません。次のことは未確認です。"),
    ("CONTRIBUTING.md",
     "Terrapin has not been released yet, so replies and merges may take some time.",
     "Replies and merges may take some time."),
    ("CONTRIBUTING.md",
     "まだ公開前なので、返事や取り込みには時間がかかることがあります。",
     "返事や取り込みには時間がかかることがあります。"),
    ("SECURITY.md",
     "No version has been released yet. After release, only the latest version will be supported.",
     "Only the latest released version is supported."),
    ("SECURITY.md",
     "まだ公開したバージョンはありません。公開後は最新のバージョンだけを対象にします。",
     "公開した最新のバージョンだけを対象にします。"),
    (CHANGELOG,
     "The first version. It has not been tagged or published yet (it is waiting for a manual check on a physical Mac).",
     "The first version. It was released before the manual check on a physical Mac (`docs/MANUAL_CHECK.md`) was done. "
     "What has not been verified is listed under \"Known limitations\"."),
    (CHANGELOG,
     "最初のバージョンです。タグ付けも公開も、まだしていません（Mac の実機での手動確認が済むまで待ちます）。",
     "最初のバージョンです。Mac の実機での手動確認（`docs/MANUAL_CHECK.md`）は、公開の時点では済んでいません。"
     "確かめられていないことは「既知の制限」にあります。"),
]


class Files:
    """直すファイルをまとめて読み、全部の変更が決まってから書く（途中で止まったときに、半分だけ直った状態を残さない）。"""

    def __init__(self, root):
        self.root = root
        self.original = {}
        self.current = {}

    def read(self, name):
        if name not in self.current:
            with open(os.path.join(self.root, name), encoding="utf-8") as f:
                self.original[name] = self.current[name] = f.read()
        return self.current[name]

    def write(self, name, text):
        self.read(name)
        self.current[name] = text

    def changed(self):
        return sorted(name for name, text in self.current.items() if text != self.original[name])

    def save(self):
        for name in self.changed():
            with open(os.path.join(self.root, name), "w", encoding="utf-8") as f:
                f.write(self.current[name])


def check_new_version(new, current):
    if not releaselib.VERSION_RE.match(new):
        raise ReleaseError(f"バージョンは 0.2.0 の形（数字 3 つ）にしてください: {new}")
    if not releaselib.VERSION_RE.match(current):
        raise ReleaseError(f"いまの MARKETING_VERSION が 0.1.0 の形でない: {current}")
    if releaselib.version_key(new) <= releaselib.version_key(current):
        raise ReleaseError(
            f"新しいバージョン（{new}）は、いまのバージョン（{current}）より大きくしてください。"
            "いまのバージョンのまま公開するときは --release-current")


def replace_line(text, index, new_line):
    lines = text.split("\n")
    lines[index] = new_line
    return "\n".join(lines)


def unreleased_sections(text):
    parsed = releaselib.parse_changelog(text)
    return {lang: [s for s in sections if not s.released] for lang, sections in parsed.items()}


def describe(section):
    return releaselib.heading_line(section.lang, section.version, section.mark)


def release_changelog(text, version, date, accept_bare):
    """未公開の節を、公開した日つきの version の節にする。
    accept_bare が真なら「## Unreleased」／「## 未公開」も受け付ける（新しいバージョンのとき）。
    未公開の節は、英語と日本語に 1 つずつ、同じ形で無ければならない。"""
    state = releaselib.changelog_state(text, version)
    if state in ("released", "empty"):
        raise ReleaseError(f"CHANGELOG.md に {version} の節が既にある（{'公開済み' if state == 'released' else '本文が空'}）")
    pending = unreleased_sections(text)
    chosen = {}
    for lang in ("en", "ja"):
        sections = pending[lang]
        if len(sections) != 1:
            names = "、".join(describe(s) for s in sections) or "無し"
            raise ReleaseError(
                f"CHANGELOG.md の未公開の節は、英語と日本語に 1 つずつ要る（{lang}: {names}）。"
                "無いときは、変更を書いた未公開の節を先に作る（--start-unreleased）")
        section = sections[0]
        if section.version is None and not accept_bare:
            raise ReleaseError(f"CHANGELOG.md に {version} の未公開の節が無い（あるのは {describe(section)}）")
        if section.version is not None and section.version != version:
            raise ReleaseError(
                f"CHANGELOG.md の未公開の節が別のバージョン（{describe(section)}）。"
                f"{section.version} を先に公開するか、見出しを直してからやり直す")
        if not releaselib.section_body(text, section):
            raise ReleaseError(f"CHANGELOG.md の未公開の節（{describe(section)}）の本文が空。公開する変更を書いてからやり直す")
        chosen[lang] = section
    if (chosen["en"].version is None) != (chosen["ja"].version is None):
        raise ReleaseError("CHANGELOG.md の未公開の節の見出しの形が、英語と日本語で食い違う")
    for lang in ("en", "ja"):
        text = replace_line(text, chosen[lang].heading_index, releaselib.heading_line(lang, version, date))
    return text


def start_unreleased(text):
    """バージョンを決めていない未公開の節を、英語と日本語の先頭に作る。"""
    pending = unreleased_sections(text)
    existing = pending["en"] + pending["ja"]
    if existing:
        raise ReleaseError(f"CHANGELOG.md に未公開の節が既にある（{describe(existing[0])}）")
    parsed = releaselib.parse_changelog(text)
    lines = text.split("\n")
    # 後ろ（日本語）から挿すと、前の行の番号がずれない。
    for lang in ("ja", "en"):
        if not parsed[lang]:
            raise ReleaseError(f"CHANGELOG.md にバージョンの節が 1 つも無い（{lang}）")
        at = parsed[lang][0].heading_index
        lines[at:at] = [releaselib.heading_line(lang, None, releaselib.UNRELEASED), ""]
    return "\n".join(lines)


def release_status(text):
    """release.json の status（"unreleased" か "released"）。"""
    try:
        status = json.loads(text).get("status")
    except ValueError as error:
        raise ReleaseError(f"{RELEASE_JSON} を JSON として読めない: {error}") from None
    if status not in ("unreleased", "released"):
        raise ReleaseError(f"{RELEASE_JSON} の status は unreleased か released のはず: {status}")
    return status


def update_release_json(text, version):
    """version と status の 2 行だけを書き換える（ほかの行の書き方を変えない）。"""
    for key, value in (("version", version), ("status", "released")):
        pattern = re.compile(r'^(\s*"' + key + r'":\s*)"[^"]*"', re.MULTILINE)
        if len(pattern.findall(text)) != 1:
            raise ReleaseError(f"{RELEASE_JSON} に \"{key}\" の行がちょうど 1 つ要る")
        text = pattern.sub(lambda m, v=value: f'{m.group(1)}"{v}"', text)
    return text


def apply_first_release_rewrites(files):
    for name, before, after in FIRST_RELEASE_REWRITES:
        text = files.read(name)
        if before in text:
            if text.count(before) != 1:
                raise ReleaseError(f"{name} に、公開前の文が 2 か所以上ある: {before}")
            files.write(name, text.replace(before, after))
        elif after not in text:
            raise ReleaseError(
                f"{name} に、公開前の文も公開後の文も見つからない（文が書き換えられている）。"
                f"Scripts/bump-version.py の FIRST_RELEASE_REWRITES を合わせる: {before}")


def prepare_release(files, new_version, date):
    """公開の準備（新しいバージョン、または new_version が None ならいまのバージョン）。公開するバージョンを返す。"""
    current = releaselib.read_marketing_version(files.read(XCCONFIG))
    if new_version is None:
        if not releaselib.VERSION_RE.match(current):
            raise ReleaseError(f"いまの MARKETING_VERSION が 0.1.0 の形でない: {current}")
        version = current
    else:
        check_new_version(new_version, current)
        version = new_version
        files.write(XCCONFIG, releaselib.replace_marketing_version(files.read(XCCONFIG), version))
    files.write(CHANGELOG, release_changelog(files.read(CHANGELOG), version, date, accept_bare=new_version is not None))
    first_release = release_status(files.read(RELEASE_JSON)) == "unreleased"
    files.write(RELEASE_JSON, update_release_json(files.read(RELEASE_JSON), version))
    if first_release:
        apply_first_release_rewrites(files)
    return version


def main(argv=None):
    parser = argparse.ArgumentParser(description="公開するバージョンに合わせてファイルを直す（docs/RELEASING.md）")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("version", nargs="?", help="新しいバージョン（例: 0.2.0）")
    group.add_argument("--release-current", action="store_true", help="いまのバージョンのまま、未公開の印を外す")
    group.add_argument("--start-unreleased", action="store_true", help="次の変更を書きためる未公開の節を作る")
    parser.add_argument("--date", help="公開した日（YYYY-MM-DD）。省くと今日（UTC）")
    parser.add_argument("--root", default=".", help="リポジトリの最上位（試験用）")
    args = parser.parse_args(argv)
    try:
        files = Files(args.root)
        if args.start_unreleased:
            if args.date:
                raise ReleaseError("--start-unreleased に --date は付けられない")
            files.write(CHANGELOG, start_unreleased(files.read(CHANGELOG)))
            summary = "未公開の節を作った"
        else:
            date = args.date or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
            if not releaselib.DATE_RE.match(date):
                raise ReleaseError(f"日付は YYYY-MM-DD の形にしてください: {date}")
            try:
                datetime.date.fromisoformat(date)
            except ValueError:
                raise ReleaseError(f"実在しない日付: {date}") from None
            version = prepare_release(files, args.version, date)
            summary = f"{version}（{date}）の公開の準備をした"
        changed = files.changed()
        files.save()
    except (OSError, ReleaseError) as error:
        print(f"bump-version: {error}", file=sys.stderr)
        return 1
    print(f"bump-version: {summary}。直したファイル: {', '.join(changed) or '無し'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
