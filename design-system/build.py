#!/usr/bin/env python3
"""Build the Terrapin design system from tokens.json (standard library only).

    python3 design-system/build.py           # write tokens.css, theme-map.md and the generated parts
                                             # of README.md and index.html
    python3 design-system/build.py --check   # write nothing; exit 1 if any output is out of date
                                             # or a token's source text is no longer in its file

tokens.json is the only hand-edited source of values. Every token names the file and the exact
text it was copied from (source.file / source.find). The check makes sure that text is still
there and that the value appears in it, so a token cannot silently drift from the app or the site.

Generated parts of README.md and index.html sit between
    <!-- BEGIN generated:NAME -->  and  <!-- END generated:NAME -->
and are replaced on every build. Everything else in those files is written by hand.
"""

import base64
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TOKENS = os.path.join(HERE, "tokens.json")
CSS_OUT = os.path.join(HERE, "tokens.css")
MAP_OUT = os.path.join(HERE, "theme-map.md")
README = os.path.join(HERE, "README.md")
INDEX = os.path.join(HERE, "index.html")

MODES = ("light", "dark")
STATES = ["conflict", "modified", "added", "untracked", "clean", "ignored"]
BLOCK = re.compile(r"(<!-- BEGIN generated:([\w-]+) -->\n)(.*?)(<!-- END generated:\2 -->)", re.S)


class BuildError(Exception):
    pass


def load():
    with open(TOKENS, encoding="utf-8") as handle:
        return json.load(handle)


# ---------------------------------------------------------------- walking the tree

def is_leaf(node):
    return isinstance(node, dict) and ("value" in node or "system" in node)


def is_moded(node):
    return isinstance(node, dict) and set(MODES) <= set(node) and all(is_leaf(node[m]) for m in MODES)


def is_motion(node):
    return isinstance(node, dict) and "duration" in node and is_leaf(node["duration"])


def walk(node, path=()):
    """Yield (path, kind, node). kind is 'leaf', 'moded' or 'motion'. Keys starting with $ are notes."""
    if is_moded(node):
        yield path, "moded", node
    elif is_motion(node):
        yield path, "motion", node
    elif is_leaf(node):
        yield path, "leaf", node
    elif isinstance(node, dict):
        for key, child in node.items():
            if not key.startswith("$"):
                yield from walk(child, path + (key,))


def sourced(node, path):
    """Every (path, leaf) that carries a source, including both modes and motion parts."""
    for p, kind, item in walk(node, path):
        if kind == "leaf":
            yield p, item
        elif kind == "moded":
            for m in MODES:
                yield p + (m,), item[m]
        else:
            for part in ("duration", "easing"):
                if part in item:
                    yield p + (part,), item[part]


def count(tokens):
    """Token counts by group, for the report and the README."""
    groups = {
        "color": tokens["color"], "font": tokens["font"], "font-size": tokens["font-size"],
        "line-height / letter-spacing": {"a": tokens["line-height"], "b": tokens["letter-spacing"]},
        "space": tokens["space"], "size": tokens["size"], "radius": tokens["radius"],
        "border": tokens["border"], "shadow": tokens["shadow"], "motion": tokens["motion"],
        "breakpoint": tokens["breakpoint"],
    }
    return {name: sum(1 for _ in walk(node)) for name, node in groups.items()}


# ---------------------------------------------------------------- source check

def _number_forms(value):
    forms = {str(value)}
    if isinstance(value, float):
        text = repr(value)
        forms.add(text)
        if text.startswith("0."):
            forms.add(text[1:])
        if value.is_integer():
            forms.add(str(int(value)))
    return forms


def value_in(value, find):
    """Does the value appear in the quoted source text?"""
    if isinstance(value, bool):
        return False
    if isinstance(value, (int, float)):
        return any(re.search(r"(?<![\d.])" + re.escape(f) + r"(?![\d])", find) for f in _number_forms(value))
    text = str(value)
    if re.fullmatch(r"#[0-9A-Fa-f]{6}", text):
        return text[1:].upper() in find.upper()
    forms = {text}
    if re.fullmatch(r"0\.\d+s", text):  # "0.35s" is written ".35s" in CSS and "duration: 0.35" in SwiftUI
        forms |= {text[1:], text[:-1]}
    squeezed = find.replace(" ", "")
    return any(f.replace(" ", "") in squeezed for f in forms)


def check_sources(tokens):
    problems = []
    cache = {}
    for path, leaf in sourced(tokens, ()):
        name = ".".join(path)
        source = leaf.get("source")
        if not source:
            problems.append(f"{name}: no source")
            continue
        file = os.path.join(ROOT, source["file"])
        if file not in cache:
            if not os.path.exists(file):
                problems.append(f"{name}: {source['file']} does not exist")
                cache[file] = None
                continue
            with open(file, encoding="utf-8") as handle:
                cache[file] = handle.read()
        text = cache[file]
        if text is None:
            continue
        if source["find"] not in text:
            problems.append(f"{name}: text not found in {source['file']}: {source['find']!r}")
            continue
        if "value" in leaf and not leaf.get("derived") and not value_in(leaf["value"], source["find"]):
            problems.append(f"{name}: value {leaf['value']!r} is not in the quoted text {source['find']!r}")
        if "system" in leaf:
            member = leaf["system"].split(".")[-1]
            if member not in source["find"]:
                problems.append(f"{name}: {member} is not in the quoted text {source['find']!r}")
    return problems


def check_swift_names(tokens):
    """Each 'swift' name must exist in the app's code."""
    problems = []
    files = {
        "Theme": "App/Sources/UI/Theme.swift",
        "LogColors": "App/Sources/UI/Log/LogRowViews.swift",
        "BadgeIcon": "App/Sources/UI/BadgeIcon.swift",
    }
    for path, kind, node in walk(tokens):
        swift = node.get("swift")
        if not swift:
            continue
        owner = swift.split(".")[0].split("(")[0]
        with open(os.path.join(ROOT, files[owner]), encoding="utf-8") as handle:
            text = handle.read()
        member = re.match(r"\w+\.?(\w*)", swift).group(1)
        needle = f"static let {member}" if owner == "Theme" and "(" not in swift else (member or owner)
        if owner == "Theme" and "(" in swift:
            needle = f"static func {member}("
        if owner == "BadgeIcon":
            needle = "struct BadgeIcon"
        if needle not in text:
            problems.append(f"{'.'.join(path)}: {swift} not found in {files[owner]}")
    return problems


# ---------------------------------------------------------------- colour maths (WCAG 2.x)

def parse_color(text):
    text = text.strip()
    m = re.fullmatch(r"#([0-9A-Fa-f]{6})", text)
    if m:
        h = m.group(1)
        return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (1.0,)
    m = re.fullmatch(r"rgba\((\d+),(\d+),(\d+),([\d.]+)\)", text.replace(" ", ""))
    if m:
        return (int(m.group(1)), int(m.group(2)), int(m.group(3)), float(m.group(4)))
    raise BuildError(f"cannot parse colour {text!r}")


def over(top, bottom):
    r, g, b, a = top
    br, bg, bb, _ = bottom
    return (r * a + br * (1 - a), g * a + bg * (1 - a), b * a + bb * (1 - a), 1.0)


def luminance(rgb):
    def channel(v):
        v = v / 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(x) for x in rgb[:3])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(fg, bg):
    bg_rgb = parse_color(bg)
    fg_rgb = over(parse_color(fg), bg_rgb)
    l1, l2 = sorted((luminance(fg_rgb), luminance(bg_rgb)), reverse=True)
    return (l1 + 0.05) / (l2 + 0.05)


def contrast_rows(tokens):
    site = tokens["color"]["site"]
    diff = tokens["color"]["diff"]
    status = tokens["color"]["status"]
    brand = tokens["color"]["brand"]
    rows = []

    def s(name, mode):
        return site[name][mode]["value"]

    for mode in ("dark", "light"):
        for label, fg, bg, need in [
            ("site text / ground", s("ink", mode), s("bg", mode), 4.5),
            ("site secondary text / ground", s("ink2", mode), s("bg", mode), 4.5),
            ("site secondary text / surface", s("ink2", mode), s("surface", mode), 4.5),
            ("site current item (on-head / head)", s("on-head", mode), s("head", mode), 4.5),
            ("site chip text / chip", s("chip-ink", mode), s("chip-bg", mode), 4.5),
            ("site focus ring / ground", s("focus", mode), s("bg", mode), 3.0),
            ("site HEAD plate / ground", s("head", mode), s("bg", mode), None),
            ("site HEAD plate / unread plate", s("head", mode), s("plate-dim", mode), None),
        ]:
            rows.append((mode, label, fg, bg, contrast(fg, bg), need))
    for mode in ("light", "dark"):
        for label, fg, bg in [
            ("app diff added text / added row", diff["added-text"][mode]["value"], diff["added-bg"][mode]["value"]),
            ("app diff removed text / removed row", diff["removed-text"][mode]["value"], diff["removed-bg"][mode]["value"]),
        ]:
            rows.append((mode, label, fg, bg, contrast(fg, bg), 4.5))
    for state in STATES:
        rows.append(("both", f"badge symbol (white) / {state} (non-text)", status["badge-edge"]["value"],
                     status[state]["value"], contrast(status["badge-edge"]["value"], status[state]["value"]), 3.0))
    log = tokens["color"]["log"]
    rows.append(("both", "app HEAD label text (sumi) / HEAD label (yellow)", log["on-head"]["value"], log["head"]["value"],
                 contrast(log["on-head"]["value"], log["head"]["value"]), 4.5))
    # The Log ground is NSColor.textBackgroundColor (no fixed value): white in light, about #1E1E1E in dark.
    for mode, ground in (("light", "#FFFFFF"), ("dark", "#1E1E1E")):
        lane = log["lane-brown"][mode]["value"]
        rows.append((mode, f"app graph lane brown / Log ground (textBackgroundColor, about {ground})", lane, ground,
                     contrast(lane, ground), 3.0))
    rows.append(("both", "HEAD yellow / kinari (logo i dot on light; it has a sumi ring)", brand["head"]["value"], brand["kinari"]["value"],
                 contrast(brand["head"]["value"], brand["kinari"]["value"]), None))
    rows.append(("both", "HEAD yellow / sumi (icon)", brand["head"]["value"], brand["sumi"]["value"],
                 contrast(brand["head"]["value"], brand["sumi"]["value"]), None))
    return rows


def contrast_markdown(tokens):
    lines = ["| Appearance | Pair (foreground / background) | Colours | Ratio | Target |", "|---|---|---|---|---|"]
    for mode, label, fg, bg, ratio, need in contrast_rows(tokens):
        target = f"{need}:1 {'pass' if ratio >= need else 'FAIL'}" if need else "shape, not text"
        lines.append(f"| {mode} | {label} | `{fg}` on `{bg}` | {ratio:.2f}:1 | {target} |")
    return "\n".join(lines) + "\n"


def contrast_html(tokens):
    out = ['<table class="ct"><thead><tr><th>表示</th><th>組み合わせ</th><th>比</th><th>目安</th></tr></thead><tbody>']
    for mode, label, fg, bg, ratio, need in contrast_rows(tokens):
        target = f"{need}:1 {'○' if ratio >= need else '×'}" if need else "形で区別"
        out.append(f'<tr><td>{ {"dark": "暗", "light": "明", "both": "共通"}[mode] }</td>'
                   f'<td><span class="ct-sw" style="background:{bg};color:{fg}">Aa</span> {label}</td>'
                   f'<td class="num">{ratio:.2f}</td><td>{target}</td></tr>')
    out.append("</tbody></table>")
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------- CSS

def css_name(path):
    parts = list(path)
    if parts[0] == "color":
        parts = parts[1:]
    elif parts[:2] == ["font", "family"]:
        parts = ["font"] + parts[2:]
    return "--tp-" + "-".join(parts)


def css_value(path, leaf):
    value = leaf["value"]
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        group = path[0]
        if group in ("line-height", "motion") or path[:2] == ("font", "weight") or path[-1] == "badge-edge-ratio":
            return str(value)
        return f"{value}px"
    return str(value)


def emits(leaf):
    return "value" in leaf and leaf.get("css", True)


def build_css(tokens):
    fixed, light, dark = [], [], []
    for path, kind, node in walk(tokens):
        if kind == "moded":
            light.append(f"  {css_name(path)}: {node['light']['value']};")
            dark.append(f"  {css_name(path)}: {node['dark']['value']};")
        elif kind == "motion":
            fixed.append(f"  {css_name(path)}-duration: {node['duration']['value']};")
            fixed.append(f"  {css_name(path)}-easing: {node['easing']['value']};")
        elif emits(node):
            comment = "  /* pt in the app */" if path[:2] in (("font-size", "app"), ("space", "app"), ("size", "app"), ("radius", "app")) else ""
            fixed.append(f"  {css_name(path)}: {css_value(path, node)};{comment}")
    head = ("/* Generated by design-system/build.py from tokens.json. Do not edit by hand. */\n"
            "/* Default is the dark appearance (as on the site). data-theme=\"light\" or the system light\n"
            "   appearance switches the moded colours, the same way site/src/styles/site.css does. */\n")
    return (head
            + ":root {\n  color-scheme: dark;\n" + "\n".join(fixed + dark) + "\n}\n"
            + ":root[data-theme=\"dark\"] {\n  color-scheme: dark;\n" + "\n".join(dark) + "\n}\n"
            + ":root[data-theme=\"light\"] {\n  color-scheme: light;\n" + "\n".join(light) + "\n}\n"
            + "@media (prefers-color-scheme: light) {\n  :root:not([data-theme=\"dark\"]) {\n    color-scheme: light;\n"
            + "\n".join("  " + line for line in light) + "\n  }\n}\n")


# ---------------------------------------------------------------- Swift map

def build_map(tokens):
    lines = [
        "# Theme.swift and the tokens",
        "",
        "Generated by `design-system/build.py` from `tokens.json`. Do not edit by hand. "
        "`App/Sources/UI/Theme.swift` is not changed by the build.",
        "",
        "| Swift | Token | CSS variable | Light | Dark |",
        "|---|---|---|---|---|",
    ]
    for path, kind, node in walk(tokens):
        swift = node.get("swift")
        if not swift:
            continue
        name = ".".join(path)
        var = f"`{css_name(path)}`" if (kind == "moded" or emits(node)) else "—"
        if kind == "moded":
            light, dark = node["light"]["value"], node["dark"]["value"]
        elif "system" in node:
            light = dark = node["system"]
        else:
            light = dark = node["value"]
        lines.append(f"| `{swift}` | `{name}` | {var} | `{light}` | `{dark}` |")
    lines += [
        "",
        "Not in Theme.swift but fixed in the app: the six badge images in "
        "`FinderSyncExtension/Resources/Assets.xcassets/badge-*.imageset` use the same colours as "
        "`Theme.badgeColor(_:)` (the most common opaque pixel of each @2x image).",
        "",
    ]
    return "\n".join(lines)


# ---------------------------------------------------------------- specimen page parts

def data_uri(rel, mime):
    with open(os.path.join(ROOT, rel), "rb") as handle:
        return f"data:{mime};base64," + base64.b64encode(handle.read()).decode("ascii")


def swatches_html(tokens):
    out = []
    c = tokens["color"]
    out.append('<h3>Brand</h3><div class="sw-grid">')
    for name, node in c["brand"].items():
        out.append(f'<figure class="sw"><span class="chip-c" style="background:var({css_name(("color", "brand", name))})"></span>'
                   f'<figcaption><b>{name}</b><code>{node["value"]}</code></figcaption></figure>')
    out.append("</div><h3>Site (明 / 暗)</h3><div class=\"sw-grid\">")
    for name, node in c["site"].items():
        out.append(f'<figure class="sw"><span class="chip-c split"><i style="background:{node["light"]["value"]}"></i>'
                   f'<i style="background:{node["dark"]["value"]}"></i></span>'
                   f'<figcaption><b>{name}</b><code>明 {node["light"]["value"]}</code><code>暗 {node["dark"]["value"]}</code></figcaption></figure>')
    out.append("</div><h3>App diff (明 / 暗)</h3><div class=\"sw-grid\">")
    for name, node in c["diff"].items():
        out.append(f'<figure class="sw"><span class="chip-c split"><i style="background:{node["light"]["value"]}"></i>'
                   f'<i style="background:{node["dark"]["value"]}"></i></span>'
                   f'<figcaption><b>{name}</b><code>明 {node["light"]["value"]}</code><code>暗 {node["dark"]["value"]}</code></figcaption></figure>')
    out.append("</div><h3>App Log・Revision Graph（HEAD と線の茶）</h3><div class=\"sw-grid\">")
    for name, node in c["log"].items():
        if name.startswith("$"):
            continue
        if "light" in node:
            out.append(f'<figure class="sw"><span class="chip-c split"><i style="background:{node["light"]["value"]}"></i>'
                       f'<i style="background:{node["dark"]["value"]}"></i></span>'
                       f'<figcaption><b>{name}</b><code>明 {node["light"]["value"]}</code><code>暗 {node["dark"]["value"]}</code></figcaption></figure>')
        else:
            out.append(f'<figure class="sw"><span class="chip-c" style="background:var({css_name(("color", "log", name))})"></span>'
                       f'<figcaption><b>{name}</b><code>{node["value"]}</code></figcaption></figure>')
    out.append('</div><h3>App system colours（固定の値なし）</h3><ul class="sys">')
    for name, node in c["app-system"].items():
        if name.startswith("$"):
            continue
        out.append(f"<li><b>{name}</b> <code>{node['system']}</code></li>")
    out.append("</ul>")
    return "\n".join(out) + "\n"


def badges_html(tokens):
    status = tokens["color"]["status"]
    out = ['<ul class="badges">']
    for state in STATES:
        node = status[state]
        img = data_uri(f"FinderSyncExtension/Resources/Assets.xcassets/badge-{state}.imageset/badge-{state}@2x.png", "image/png")
        out.append(f'<li><img src="{img}" width="32" height="32" alt=""><img src="{img}" width="16" height="16" alt="">'
                   f'<span><b>{node["label-ja"]}</b> {node["label-en"]}<br><code>{node["value"]}</code> · {node["symbol"]}</span></li>')
    out.append("</ul>")
    return "\n".join(out) + "\n"


ICON_FILES = [
    ("docs/design/icons/final/app.svg", "image/svg+xml", 128, "128px（1024 の絵を縮小）"),
    ("docs/design/icons/final/app-64.png", "image/png", 64, "64px（専用の絵）"),
    ("docs/design/icons/final/app-32.png", "image/png", 32, "32px（専用の絵）"),
    ("docs/design/icons/final/app-16.png", "image/png", 16, "16px（画素の絵）"),
    ("docs/design/icons/final/menubar.svg", "image/svg+xml", 16, "メニューバー（テンプレート）"),
]


def icons_html(tokens):
    out = ['<div class="icons">']
    for rel, mime, size, label in ICON_FILES:
        cls = ' class="tmpl"' if "menubar" in rel else ""
        out.append(f'<figure><img{cls} src="{data_uri(rel, mime)}" width="{size}" height="{size}" alt="">'
                   f"<figcaption>{label}</figcaption></figure>")
    out.append("</div>")
    return "\n".join(out) + "\n"


LOGO_FILES = [
    ("horizontal", "横組み", 56), ("horizontal-small", "横組み（32px 以下用）", 28),
    ("stacked", "縦組み", 120), ("wordmark", "文字だけ", 40), ("symbol", "記号だけ", 56), ("symbol-small", "記号（32px 以下用）", 24),
]


def logos_html(tokens):
    out = ['<div class="logos">']
    for name, label, height in LOGO_FILES:
        light = data_uri(f"docs/design/logo/final/{name}-light.svg", "image/svg+xml")
        dark = data_uri(f"docs/design/logo/final/{name}-dark.svg", "image/svg+xml")
        out.append(f'<figure><div class="logo-pair"><span class="on-light"><img src="{light}" style="height:{height}px" alt=""></span>'
                   f'<span class="on-dark"><img src="{dark}" style="height:{height}px" alt=""></span></div>'
                   f"<figcaption>{label}（<code>{name}-light</code> / <code>{name}-dark</code>）・高さ {height}px</figcaption></figure>")
    out.append("</div>")
    return "\n".join(out) + "\n"


SCREENS = [
    ("docs/screenshots/commit-light.png", "docs/screenshots/commit-dark.png", 976,
     "Commit の画面（左に一覧・右に差分・下にメッセージ）。docs/screenshots/"),
    ("site/src/assets/screens/log-graph-dark.png", None, 352,
     "Log の左側。撮影は HEAD の印を黄にする前で、HEAD が赤（systemRed）のまま。いまは黄の地に墨の文字。site/src/assets/screens/"),
    ("site/src/assets/screens/finder-badges.png", None, 675,
     "Finder のバッジ（GitHub Actions の Mac、macOS 26）。site/src/assets/screens/"),
]


def screens_html(tokens):
    out = ['<div class="screens">']
    for light, dark, width, caption in SCREENS:
        if dark:
            imgs = (f'<img class="only-light" src="{data_uri(light, "image/png")}" width="{width}" alt="">'
                    f'<img class="only-dark" src="{data_uri(dark, "image/png")}" width="{width}" alt="">')
        else:
            imgs = f'<img src="{data_uri(light, "image/png")}" width="{width}" alt="">'
        out.append(f'<figure><div class="shot">{imgs}</div><figcaption>{caption}</figcaption></figure>')
    out.append("</div>")
    return "\n".join(out) + "\n"


def counts_markdown(tokens):
    counts = count(tokens)
    lines = ["| Group | Tokens |", "|---|---|"]
    lines += [f"| {k} | {v} |" for k, v in counts.items()]
    lines.append(f"| total | {sum(counts.values())} |")
    return "\n".join(lines) + "\n"


def blocks(tokens, css):
    return {
        "tokens-css": "<style id=\"tokens\">\n" + css + "</style>\n",
        "swatches": swatches_html(tokens),
        "badges": badges_html(tokens),
        "icons": icons_html(tokens),
        "logos": logos_html(tokens),
        "screens": screens_html(tokens),
        "contrast-html": contrast_html(tokens),
        "contrast": contrast_markdown(tokens),
        "counts": counts_markdown(tokens),
    }


def fill(text, parts, filename):
    seen = set()

    def replace(match):
        name = match.group(2)
        if name not in parts:
            raise BuildError(f"{filename}: unknown generated block {name}")
        seen.add(name)
        return match.group(1) + parts[name] + match.group(4)

    return BLOCK.sub(replace, text), seen


# ---------------------------------------------------------------- main

def outputs(tokens):
    css = build_css(tokens)
    parts = blocks(tokens, css)
    result = {CSS_OUT: css, MAP_OUT: build_map(tokens)}
    for path in (README, INDEX):
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        result[path], _ = fill(text, parts, os.path.basename(path))
    return result


def main(argv):
    check = "--check" in argv
    tokens = load()
    problems = check_sources(tokens) + check_swift_names(tokens)
    if problems:
        print("Token sources do not match the files:", file=sys.stderr)
        for p in problems:
            print("  " + p, file=sys.stderr)
        return 1
    stale = []
    for path, content in outputs(tokens).items():
        current = None
        if os.path.exists(path):
            with open(path, encoding="utf-8") as handle:
                current = handle.read()
        if current != content:
            if check:
                stale.append(os.path.relpath(path, ROOT))
            else:
                with open(path, "w", encoding="utf-8") as handle:
                    handle.write(content)
                print("wrote " + os.path.relpath(path, ROOT))
    if stale:
        print("Out of date (run python3 design-system/build.py): " + ", ".join(stale), file=sys.stderr)
        return 1
    counts = count(tokens)
    print("tokens: " + ", ".join(f"{k} {v}" for k, v in counts.items()) + f" (total {sum(counts.values())})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
