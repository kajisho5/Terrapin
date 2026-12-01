#!/usr/bin/env python3
"""GitHub のリリースの本文を、CHANGELOG.md のそのバージョンの節（英語と日本語）から作って標準出力に出す。

使い方（リポジトリの最上位で）:
  python3 Scripts/release-notes.py 0.1.0
  python3 Scripts/release-notes.py 0.1.0 --allow-unreleased --dmg-version 0.0.1-test   # 下書きの試験

節が無い・本文が空・英語と日本語が食い違うときは、終了コード 1。
見出しが未公開（unreleased／未公開）のままのときも、--allow-unreleased を付けなければ終了コード 1。
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import releaselib  # noqa: E402


def main(argv=None):
    parser = argparse.ArgumentParser(description="CHANGELOG.md からリリースの本文を作る")
    parser.add_argument("version", help="CHANGELOG.md の節のバージョン（例: 0.1.0）")
    parser.add_argument("--changelog", default="CHANGELOG.md")
    parser.add_argument("--dmg-version", default=None, help="添付する dmg の名前のバージョン（省略時は version と同じ）")
    parser.add_argument("--allow-unreleased", action="store_true", help="見出しが未公開のままでも通す（下書きの試験用）")
    args = parser.parse_args(argv)
    try:
        with open(args.changelog, encoding="utf-8") as f:
            text = f.read()
        notes = releaselib.build_release_notes(text, args.version, args.dmg_version, args.allow_unreleased)
    except (OSError, releaselib.ReleaseError) as error:
        print(f"release-notes: {error}", file=sys.stderr)
        return 1
    sys.stdout.write(notes)
    return 0


if __name__ == "__main__":
    sys.exit(main())
