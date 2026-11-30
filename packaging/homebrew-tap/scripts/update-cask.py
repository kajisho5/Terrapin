#!/usr/bin/env python3
"""Casks/terrapin.rb を、Terrapin の最新の公開リリースに合わせて書き換える。

入力は GitHub の「最新のリリース」の応答（JSON）。標準ライブラリだけで動く。

終了コード:
  0  書き換えた、または最新なので何もしなかった（どちらかは標準出力と GITHUB_OUTPUT の updated で分かる）
  1  失敗（応答が壊れている、下書き・試験的なリリース、dmg が無い、ダウンロードできない、Cask の形が想定と違う など）

失敗のときは Cask を一切書き換えない。
"""
import argparse
import hashlib
import json
import os
import re
import sys
import tempfile
import urllib.request

DMG_NAME = "Terrapin-{version}.dmg"          # Scripts/release-build.sh と runway の mac-notarize.yml が作る名前
TAG_RE = re.compile(r"^v(\d+(?:\.\d+)*)$")   # v0.1.0 の形だけ。ハイフン入り（v0.0.1-test）は受けない
VERSION_LINE = re.compile(r'^(\s*)version "([^"]*)"[ \t]*(#.*)?$', re.M)
SHA_LINE = re.compile(r'^(\s*)sha256 "([0-9a-f]{64})"[ \t]*(#.*)?$', re.M)
SHA_RE = re.compile(r"^[0-9a-f]{64}$")


class Failure(Exception):
    pass


def version_tuple(text):
    return tuple(int(part) for part in text.split("."))


def load_release(path):
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError) as error:
        raise Failure(f"リリースの応答を読めない: {error}")
    if not isinstance(data, dict):
        raise Failure("リリースの応答がオブジェクトではない")
    return data


def pick_release(data, repo):
    """(バージョン, dmg の URL, dmg の名前) を返す。対象外・壊れた応答は Failure。"""
    tag = data.get("tag_name")
    if not isinstance(tag, str):
        raise Failure("応答に tag_name が無い（リリースが無い、または応答が壊れている）")
    if data.get("draft") is not False or data.get("prerelease") is not False:
        raise Failure(f"{tag} は下書きか試験的なリリース（最新の公開リリースとして返ってはいけない）")
    match = TAG_RE.match(tag)
    if not match:
        raise Failure(f"タグの形が v<数字>.<数字>… ではない: {tag}")
    version = match.group(1)
    name = DMG_NAME.format(version=version)
    assets = data.get("assets")
    if not isinstance(assets, list):
        raise Failure("応答に assets が無い")
    for asset in assets:
        if isinstance(asset, dict) and asset.get("name") == name:
            url = asset.get("browser_download_url")
            if asset.get("state") not in (None, "uploaded"):
                raise Failure(f"{name} のアップロードが終わっていない（state={asset.get('state')}）")
            expected = f"https://github.com/{repo}/releases/download/{tag}/{name}"
            if url != expected:
                raise Failure(f"dmg の URL が想定と違う: {url}")
            return version, url, name
    raise Failure(f"{tag} のリリースに {name} が付いていない")


def current_version(cask_text):
    versions = VERSION_LINE.findall(cask_text)
    shas = SHA_LINE.findall(cask_text)
    if len(versions) != 1 or len(shas) != 1:
        raise Failure("Cask に version か sha256 の行が 1 つずつ無い（形が想定と違う）")
    value = versions[0][1]
    if not re.match(r"^\d+(\.\d+)*$", value):
        raise Failure(f"Cask の version を読めない: {value}")
    return value


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(url, destination):
    request = urllib.request.Request(url, headers={"User-Agent": "terrapin-tap-updater"})
    try:
        with urllib.request.urlopen(request, timeout=120) as response, open(destination, "wb") as out:
            while True:
                chunk = response.read(1 << 20)
                if not chunk:
                    break
                out.write(chunk)
    except Exception as error:  # ネットワークの失敗はすべて失敗として報告する
        raise Failure(f"dmg をダウンロードできない: {error}")


def rewrite(cask_text, version, sha):
    text = VERSION_LINE.sub(lambda m: f'{m.group(1)}version "{version}"', cask_text, count=1)
    text = SHA_LINE.sub(lambda m: f'{m.group(1)}sha256 "{sha}"', text, count=1)
    # 仮の値の説明（PLACEHOLDER で始まるコメントの塊）は、本物の値になったら要らない。
    lines = text.split("\n")
    out, skipping = [], False
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("# PLACEHOLDER"):
            skipping = True
            continue
        if skipping and stripped.startswith("#"):
            continue
        skipping = False
        out.append(line)
    return "\n".join(out)


def write_output(updated, version):
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a", encoding="utf-8") as handle:
            handle.write(f"updated={'true' if updated else 'false'}\nversion={version}\n")


def run(args):
    with open(args.cask, encoding="utf-8") as handle:
        cask_text = handle.read()
    have = current_version(cask_text)
    version, url, name = pick_release(load_release(args.release_json), args.repo)

    if version_tuple(version) < version_tuple(have):
        raise Failure(f"最新のリリース {version} が Cask の {have} より古い（戻さない）")
    if version == have:
        print(f"最新です（{have}）。何もしません。")
        write_output(False, have)
        return

    with tempfile.TemporaryDirectory() as workdir:
        if args.dmg_file:
            dmg = args.dmg_file  # 試験用: ダウンロードの代わりに手元のファイルを使う
        else:
            dmg = os.path.join(workdir, name)
            download(url, dmg)
        if not os.path.isfile(dmg) or os.path.getsize(dmg) == 0:
            raise Failure(f"{name} が空か、無い")
        sha = sha256_of(dmg)
    if not SHA_RE.match(sha):
        raise Failure("SHA-256 を計算できない")

    new_text = rewrite(cask_text, version, sha)
    if current_version(new_text) != version:
        raise Failure("書き換えの結果を確かめられない")
    temp = args.cask + ".tmp"
    with open(temp, "w", encoding="utf-8") as handle:
        handle.write(new_text)
    os.replace(temp, args.cask)
    print(f"書き換えました: {have} -> {version} (sha256 {sha})")
    write_output(True, version)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cask", required=True, help="Casks/terrapin.rb のパス")
    parser.add_argument("--release-json", required=True, help="releases/latest の応答を保存した JSON")
    parser.add_argument("--repo", default="kajisho5/Terrapin", help="リリースのあるリポジトリ")
    parser.add_argument("--dmg-file", help="試験用: ダウンロードの代わりに使う dmg")
    args = parser.parse_args()
    try:
        run(args)
    except Failure as failure:
        print(f"エラー: {failure}", file=sys.stderr)
        # GitHub Actions の注釈にも出す
        if os.environ.get("GITHUB_ACTIONS"):
            print(f"::error::{failure}")
        sys.exit(1)


if __name__ == "__main__":
    main()
