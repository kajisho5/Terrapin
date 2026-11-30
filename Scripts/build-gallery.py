#!/usr/bin/env python3
"""画面の見た目を撮るテスト（UITests/ScreenshotGalleryUITests.swift）の画像から、一覧のページを作る。

使い方: python3 Scripts/build-gallery.py [集めた画像のフォルダ] [出力先]
  既定は build/gallery-raw → build/gallery（index.html と images/）。

集めた画像のフォルダ（Scripts/ui-test.sh が作る）には、次のどちらか、または両方が入っている。
  - attachments/: `xcrun xcresulttool export attachments` の結果。manifest.json の
    suggestedHumanReadableName（添付の名前で始まる）で、どの画面の画像かを見分ける。
  - container/: 実行役のコンテナに保存されたファイル（<id>--<light|dark>.png と、
    gallery-meta--<id>--<明るさ>.json、gallery-findings--<id>--<明るさ>.json）。
標準ライブラリだけを使う。
"""

import datetime
import html
import json
import os
import re
import shutil
import sys

NAME = r"(?P<id>[a-z0-9]+(?:-[a-z0-9]+)*)--(?P<appearance>light|dark)"
ATTACHMENT_NAME = re.compile(r"^(?P<kind>gallery|gallery-meta|gallery-findings)--" + NAME)
CONTAINER_IMAGE = re.compile(r"^" + NAME + r"\.png$")
CONTAINER_JSON = re.compile(r"^(?P<kind>gallery-meta|gallery-findings)--" + NAME + r"\.json$")
APPEARANCES = [("light", "ライト"), ("dark", "ダーク")]
# 画面の言語（meta の language。言語 ID）。一覧のページは言語ごとにまとめ、この順に並べる（無い言語は後ろに ID の順）。
LANGUAGES = [
    ("ja", "日本語"), ("en", "英語"), ("de", "ドイツ語"), ("fr", "フランス語"), ("es", "スペイン語"),
    ("zh-Hans", "中国語（簡体）"), ("ko", "韓国語"), ("pt-BR", "ポルトガル語（ブラジル）"), ("it", "イタリア語"),
    ("zh-Hant", "中国語（繁体）"), ("ru", "ロシア語"),
]
LANGUAGE_NAMES = dict(LANGUAGES)


def language_of(screen_id, meta):
    """画面の言語。meta に無ければ id から決める（en- で始まれば英語、ほかは日本語。言語を書く前の画像のため）。"""
    if isinstance(meta.get("language"), str) and meta["language"]:
        return meta["language"]
    return "en" if screen_id.startswith("en-") else "ja"


def language_sort_key(language):
    codes = [code for code, _ in LANGUAGES]
    return (codes.index(language) if language in codes else len(codes), language)


def language_name(language):
    return LANGUAGE_NAMES.get(language, language)


def language_summary(screens, findings, harmless=()):
    """言語ごとの [(言語, 画面の数, 指摘の数, うち不具合の数, 既知・実害なしの数)]（言語の並び順）。"""
    rows = []
    for language in sorted({screen["language"] for screen in screens}, key=language_sort_key):
        mine = [item for item in findings if item["screen"]["language"] == language]
        rows.append((
            language, sum(1 for screen in screens if screen["language"] == language),
            len(mine), sum(1 for item in mine if item["severity"] == "不具合"),
            sum(1 for item in harmless if item["screen"]["language"] == language),
        ))
    return rows

# 機械的な指摘のうち、原因を確かめて「実害なし」と判断したもの。黙って消さず、理由と一緒に別の表に載せて数える。
# 当てはめるのは「要確認・一部が窓の外」の指摘で、部品の識別子が同じ、かつ左へのはみ出しが max_left 以下、
# 幅が max_width 以下のものだけ。はみ出しが大きくなった・別の部品に出た、のどれかなら、ふつうの指摘のまま残る。
KNOWN_HARMLESS = [
    {
        "element": "commit-options",
        "kind": "DisclosureGroup（Commit 画面の「詳細」の開閉）",
        "max_left": 8,
        "max_width": 320,
        "reason": (
            "XCUITest が読む開閉の部品の枠は、描いた三角（x≈14）より 22px 左から始まる。"
            "窓の左の余白は 14px なので、左の 8px だけが窓の外になる。PR #99・#100 の実行の絵"
            "（Commit・長い名前: Commit・英語: Commit）では、その範囲に何も描かれておらず、三角とラベルは窓の中にある。"
            "枠の左端はラベルの長さによらず x=-8 で（日本語は幅 58、英語は幅 75）、ラベルの側だけが伸びる。"
        ),
    },
]
PARTLY_OUTSIDE = re.compile(r"一部が窓の外に出ている: x=(?P<x>-?\d+) y=-?\d+ 幅=(?P<width>\d+) 高さ=\d+")


def read_json(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError) as error:
        print(f"gallery: {path} を読めない: {error}", file=sys.stderr)
        return None


class Collection:
    """(画面の id, 明るさ) ごとに、画像・見出しなど・指摘を集める。先に見つかったものを使う。"""

    def __init__(self):
        self.images = {}
        self.meta = {}
        self.findings = {}

    def add(self, kind, key, path):
        if kind in ("gallery", "image"):
            self.images.setdefault(key, path)
        elif kind == "gallery-meta":
            if key not in self.meta:
                value = read_json(path)
                if isinstance(value, dict):
                    self.meta[key] = value
        elif kind == "gallery-findings":
            if key not in self.findings:
                value = read_json(path)
                if isinstance(value, list):
                    self.findings[key] = value


def exported_attachments(node):
    """manifest.json の中から、書き出されたファイル名と添付の名前の組を探す（形の違いに耐えるよう、入れ子を全部見る）。"""
    if isinstance(node, dict):
        exported = node.get("exportedFileName")
        name = node.get("suggestedHumanReadableName") or node.get("name")
        if isinstance(exported, str) and isinstance(name, str):
            yield exported, name
        for value in node.values():
            yield from exported_attachments(value)
    elif isinstance(node, list):
        for value in node:
            yield from exported_attachments(value)


def collect(source):
    collection = Collection()
    for folder, _, files in sorted(os.walk(source)):
        if "manifest.json" in files:
            manifest = read_json(os.path.join(folder, "manifest.json"))
            for exported, name in exported_attachments(manifest):
                match = ATTACHMENT_NAME.match(name)
                path = os.path.join(folder, exported)
                if match and os.path.isfile(path):
                    collection.add(match["kind"], (match["id"], match["appearance"]), path)
        for file in sorted(files):
            path = os.path.join(folder, file)
            image = CONTAINER_IMAGE.match(file)
            if image:
                collection.add("image", (image["id"], image["appearance"]), path)
                continue
            data = CONTAINER_JSON.match(file)
            if data:
                collection.add(data["kind"], (data["id"], data["appearance"]), path)
    return collection


def known_harmless(item):
    """指摘が KNOWN_HARMLESS のどれかに当たれば、その項目。当たらなければ None。"""
    if item["severity"] != "要確認":
        return None
    match = PARTLY_OUTSIDE.search(item["reason"])
    if not match:
        return None
    left, width = int(match["x"]), int(match["width"])
    for known in KNOWN_HARMLESS:
        if item["element"] == known["element"] and -known["max_left"] <= left < 0 and width <= known["max_width"]:
            return known
    return None


def build(collection, output):
    keys = set(collection.images) | set(collection.meta) | set(collection.findings)
    screens = {}
    for screen_id, appearance in keys:
        meta = collection.meta.get((screen_id, appearance), {})
        screen = screens.setdefault(screen_id, {"id": screen_id, "title": screen_id, "order": 10**6, "language": None})
        if screen["language"] is None or meta.get("language"):
            screen["language"] = language_of(screen_id, meta)
        if meta.get("title"):
            screen["title"] = str(meta["title"])
        if isinstance(meta.get("order"), int):
            screen["order"] = meta["order"]
        # 撮る明るさを絞った画面（英語の組はライトだけ）。書いていなければライトとダークの両方。
        if isinstance(meta.get("appearances"), list):
            screen["appearances"] = [str(value) for value in meta["appearances"]]
    ordered = sorted(
        screens.values(), key=lambda screen: (language_sort_key(screen["language"]), screen["order"], screen["id"])
    )

    images_folder = os.path.join(output, "images")
    shutil.rmtree(output, ignore_errors=True)
    os.makedirs(images_folder)
    for (screen_id, appearance), path in collection.images.items():
        shutil.copyfile(path, os.path.join(images_folder, f"{screen_id}--{appearance}.png"))

    findings = []
    harmless = []
    for screen in ordered:
        for appearance, label in APPEARANCES:
            for item in collection.findings.get((screen["id"], appearance), []):
                if not isinstance(item, dict):
                    continue
                finding = {
                    "screen": screen, "appearance": label,
                    "severity": str(item.get("severity", "要確認")),
                    "element": str(item.get("element", "")), "reason": str(item.get("reason", "")),
                }
                known = known_harmless(finding)
                if known:
                    finding["known"] = known
                    harmless.append(finding)
                else:
                    findings.append(finding)
    findings.sort(key=lambda item: (
        item["severity"] != "不具合", language_sort_key(item["screen"]["language"]), item["screen"]["order"], item["appearance"]
    ))
    missing = [
        (screen, label) for screen in ordered for appearance, label in screen_appearances(screen)
        if (screen["id"], appearance) not in collection.images
    ]

    with open(os.path.join(output, "index.html"), "w", encoding="utf-8") as handle:
        handle.write(render(ordered, collection, findings, missing, harmless))
    return ordered, findings, missing, harmless


def screen_appearances(screen):
    """その画面で撮る明るさ（APPEARANCES の並び）。"""
    wanted = screen.get("appearances")
    return [item for item in APPEARANCES if wanted is None or item[0] in wanted]


def render(screens, collection, findings, missing, harmless=()):
    escape = html.escape
    definite = sum(1 for item in findings if item["severity"] == "不具合")
    created = datetime.datetime.now().strftime("%Y-%m-%d %H:%M")
    parts = [
        "<!doctype html>",
        '<html lang="ja">',
        "<head>",
        '<meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
        "<title>Terrapin 画面一覧</title>",
        "<style>",
        ":root { color-scheme: light dark; --text: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --bg: #ffffff;"
        " --warn: #b3261e; }",
        "@media (prefers-color-scheme: dark) { :root { --text: #f5f5f7; --muted: #a1a1a6; --line: #424245;"
        " --bg: #1c1c1e; --warn: #ff8a80; } }",
        "body { margin: 0; background: var(--bg); color: var(--text);"
        " font: 15px/1.6 -apple-system, BlinkMacSystemFont, 'Hiragino Sans', 'Noto Sans JP', sans-serif; }",
        "main { max-width: 760px; margin: 0 auto; padding: 16px; }",
        "h1 { font-size: 20px; margin: 8px 0 4px; }",
        "h2 { font-size: 17px; margin: 32px 0 8px; padding-top: 16px; border-top: 1px solid var(--line); }",
        "h3 { font-size: 15px; margin: 24px 0 8px; }",
        "p.note, figcaption, .muted { color: var(--muted); font-size: 13px; }",
        "figure { margin: 0 0 16px; }",
        "img { display: block; width: 100%; height: auto; border: 1px solid var(--line); }",
        "table { width: 100%; border-collapse: collapse; font-size: 13px; }",
        "th, td { text-align: left; vertical-align: top; padding: 6px 4px; border-bottom: 1px solid var(--line);"
        " overflow-wrap: anywhere; }",
        ".definite { color: var(--warn); font-weight: 600; }",
        "nav a { margin-right: 10px; white-space: nowrap; }",
        "a { color: inherit; }",
        "</style>",
        "</head>",
        "<body>",
        "<main>",
        "<h1>Terrapin 画面一覧</h1>",
        f'<p class="note">{len(screens)} 画面・作成 {escape(created)}。各画面の窓だけを、ライトとダークの順に並べています。</p>',
        f"<h2>指摘の一覧（{len(findings)} 件・うち不具合 {definite} 件）</h2>",
        '<p class="note">識別子の付いた部品の位置から機械的に確かめた結果です。「不具合」は窓の外に完全に出ている部品と、'
        "重なっているボタン。「要確認」は一部が窓の外に出ている、または幅か高さが 0 の部品で、画像を見て判断してください。</p>",
    ]
    languages = sorted({screen["language"] for screen in screens}, key=language_sort_key)
    # 言語ごとの指摘の数（長くなりやすい言語のはみ出しを、言語ごとに見比べる）。
    parts.append(
        "<table><thead><tr><th>言語</th><th>画面</th><th>指摘</th><th>うち不具合</th><th>既知・実害なし</th></tr></thead><tbody>"
    )
    for language, count, total, broken, known in language_summary(screens, findings, harmless):
        parts.append(
            f'<tr><td><a href="#lang-{escape(language)}">{escape(language_name(language))}</a></td>'
            f"<td>{count}</td><td>{total}</td><td>{broken}</td><td>{known}</td></tr>"
        )
    parts.append("</tbody></table>")
    if findings:
        parts.append("<table><thead><tr><th>画面</th><th>部品</th><th>理由</th></tr></thead><tbody>")
        for item in findings:
            screen = item["screen"]
            css = ' class="definite"' if item["severity"] == "不具合" else ""
            parts.append(
                f'<tr><td><a href="#{escape(screen["id"])}">{escape(screen["title"])}</a>'
                f'<br><span class="muted">{escape(item["appearance"])}</span></td>'
                f"<td>{escape(item['element'])}</td>"
                f"<td><span{css}>{escape(item['severity'])}</span> {escape(item['reason'])}</td></tr>"
            )
        parts.append("</tbody></table>")
    else:
        parts.append("<p>指摘はありません。</p>")
    if harmless:
        parts.append(f"<h2>既知・実害なしとした指摘（{len(harmless)} 件）</h2>")
        parts.append(
            '<p class="note">原因を確かめて、見た目に害が無いと判断した指摘です（Scripts/build-gallery.py の KNOWN_HARMLESS）。'
            "はみ出しの大きさが変わったときや、別の部品に出たときは、上の一覧に載ります。</p>"
        )
        parts.append("<table><thead><tr><th>画面</th><th>部品</th><th>指摘と理由</th></tr></thead><tbody>")
        for item in harmless:
            screen = item["screen"]
            parts.append(
                f'<tr><td><a href="#{escape(screen["id"])}">{escape(screen["title"])}</a>'
                f'<br><span class="muted">{escape(item["appearance"])}</span></td>'
                f'<td>{escape(item["element"])}<br><span class="muted">{escape(item["known"]["kind"])}</span></td>'
                f'<td>{escape(item["reason"])}<br><span class="muted">{escape(item["known"]["reason"])}</span></td></tr>'
            )
        parts.append("</tbody></table>")
    if missing:
        parts.append(f"<h2>撮れなかった画像（{len(missing)} 件）</h2><ul>")
        for screen, label in missing:
            parts.append(f'<li><a href="#{escape(screen["id"])}">{escape(screen["title"])}</a>（{escape(label)}）</li>')
        parts.append("</ul>")

    parts.append("<h2>画面</h2><nav>")
    for language in languages:
        parts.append(f'<a href="#lang-{escape(language)}">{escape(language_name(language))}</a>')
    parts.append("</nav>")
    for language in languages:
        in_language = [screen for screen in screens if screen["language"] == language]
        parts.append(f'<h2 id="lang-{escape(language)}">{escape(language_name(language))}（{len(in_language)} 画面）</h2><nav>')
        for screen in in_language:
            parts.append(f'<a href="#{escape(screen["id"])}">{escape(screen["title"])}</a>')
        parts.append("</nav>")
        for screen in in_language:
            render_screen(parts, screen, collection)
    parts += ["</main>", "</body>", "</html>", ""]
    return "\n".join(parts)


def render_screen(parts, screen, collection):
    """1 つの画面の節（見出しと、明るさごとの画像）。"""
    escape = html.escape
    parts.append(f'<section id="{escape(screen["id"])}"><h3>{escape(screen["title"])}</h3>')
    for appearance, label in screen_appearances(screen):
        if (screen["id"], appearance) not in collection.images:
            parts.append(f'<p class="note">{escape(label)}: 画像なし</p>')
            continue
        source = f"images/{screen['id']}--{appearance}.png"
        parts.append(
            f'<figure><img src="{escape(source)}" loading="lazy" alt="{escape(screen["title"])}（{escape(label)}）">'
            f"<figcaption>{escape(label)}</figcaption></figure>"
        )
    parts.append("</section>")


def main(arguments):
    source = arguments[1] if len(arguments) > 1 else "build/gallery-raw"
    output = arguments[2] if len(arguments) > 2 else "build/gallery"
    if not os.path.isdir(source):
        print(f"gallery: 画像のフォルダ {source} が無い", file=sys.stderr)
        return 1
    screens, findings, missing, harmless = build(collect(source), output)
    definite = sum(1 for item in findings if item["severity"] == "不具合")
    print(
        f"gallery: {len(screens)} 画面・指摘 {len(findings)} 件（不具合 {definite} 件）・既知・実害なし {len(harmless)} 件"
        f"・撮れなかった画像 {len(missing)} 件"
    )
    print(f"gallery: {os.path.join(output, 'index.html')}")
    for language, count, total, broken, known in language_summary(screens, findings, harmless):
        print(
            f"gallery: {language_name(language)}（{language}）: {count} 画面・指摘 {total} 件（不具合 {broken} 件）"
            f"・既知・実害なし {known} 件"
        )
    for item in findings:
        print(f"  [{item['severity']}] {item['screen']['title']}（{item['appearance']}） {item['element']}: {item['reason']}")
    for item in harmless:
        print(f"  [既知・実害なし] {item['screen']['title']}（{item['appearance']}） {item['element']}: {item['reason']}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
