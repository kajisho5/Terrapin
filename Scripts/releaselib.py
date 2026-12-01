"""リリースの道具（release-prepare.py、release-notes.py、release-publish.py、bump-version.py）が共通で使う部品。
標準ライブラリだけで動く。手順は docs/RELEASING.md。

CHANGELOG.md の形（この形から外れた見出しは、取り違えを防ぐため誤りとして止める）:
  英語の半分（「# Changelog」から）: 「## 0.1.0 (unreleased)」「## 0.1.0 (2026-12-01)」「## Unreleased」
  日本語の半分（「# 変更履歴」から）: 「## 0.1.0（未公開）」「## 0.1.0（2026-12-01）」「## 未公開」
"""
import re

# タグ名の形（v0.1.0、試験用は v0.0.1-test）。英数字・ピリオド・ハイフンだけ。
# 末尾は \Z で止める（$ は、最後の改行の手前にも合ってしまう）。
TAG_RE = re.compile(r"\Av[0-9]+(\.[0-9]+){0,3}(-[A-Za-z0-9.]+)?\Z")
# 公開するアプリのバージョンの形（数字 3 つ。Apple の決まりと SemVer に合わせる）。
VERSION_RE = re.compile(r"\A[0-9]+\.[0-9]+\.[0-9]+\Z")
DATE_RE = re.compile(r"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\Z")

EN_TITLE = "# Changelog"
JA_TITLE = "# 変更履歴"
UNRELEASED = "unreleased"   # Section.mark の値（公開済みのときは日付の文字列）

_MARKETING_RE = re.compile(r"^(MARKETING_VERSION[ \t]*=[ \t]*)(\S+)[ \t]*$", re.MULTILINE)
_HEADINGS = {
    "en": (re.compile(r"^## (\S+) \((unreleased|[0-9]{4}-[0-9]{2}-[0-9]{2})\)$"), "## Unreleased", "unreleased"),
    "ja": (re.compile(r"^## (\S+)（(未公開|[0-9]{4}-[0-9]{2}-[0-9]{2})）$"), "## 未公開", "未公開"),
}


class ReleaseError(Exception):
    """道具が止まる理由。文面はそのまま人に見せる。"""


def read_marketing_version(xcconfig_text):
    """Config/Base.xcconfig の MARKETING_VERSION の値。ちょうど 1 行あること。"""
    found = _MARKETING_RE.findall(xcconfig_text)
    if len(found) != 1:
        raise ReleaseError(f"MARKETING_VERSION の行が {len(found)} 個ある（1 個のはず）")
    return found[0][1]


def replace_marketing_version(xcconfig_text, new_version):
    read_marketing_version(xcconfig_text)
    return _MARKETING_RE.sub(lambda m: m.group(1) + new_version, xcconfig_text)


def version_key(version):
    return tuple(int(part) for part in version.split("."))


def tag_version(tag):
    """タグ名から v を除いたもの（v0.0.1-test → 0.0.1-test）。dmg の名前に使う。"""
    return tag[1:]


def tag_base_version(tag):
    """タグ名のバージョンの、ハイフンの前まで（v0.0.1-test → 0.0.1）。アプリに入るバージョン。"""
    return tag[1:].split("-", 1)[0]


class Section:
    """CHANGELOG.md の 1 つのバージョンの節。行の番号はファイル全体での位置。"""

    def __init__(self, lang, heading_index, version, mark, body_start, body_end):
        self.lang = lang
        self.heading_index = heading_index
        self.version = version      # 「## Unreleased」「## 未公開」のときは None
        self.mark = mark            # UNRELEASED か、公開した日（YYYY-MM-DD）
        self.body_start = body_start
        self.body_end = body_end    # この行は含まない

    @property
    def released(self):
        return self.mark != UNRELEASED


def heading_line(lang, version, mark):
    """節の見出しの行を作る。version が None なら、バージョンを決めていない未公開の節。"""
    if version is None:
        return _HEADINGS[lang][1]
    word = _HEADINGS[lang][2] if mark == UNRELEASED else mark
    return f"## {version} ({word})" if lang == "en" else f"## {version}（{word}）"


def language_ranges(lines):
    """(英語の半分の行の範囲, 日本語の半分の行の範囲)。"""
    en = [i for i, line in enumerate(lines) if line == EN_TITLE]
    ja = [i for i, line in enumerate(lines) if line == JA_TITLE]
    if len(en) != 1 or len(ja) != 1 or en[0] > ja[0]:
        raise ReleaseError(f"CHANGELOG.md に「{EN_TITLE}」と「{JA_TITLE}」が、この順に 1 つずつ要る")
    return {"en": (en[0], ja[0]), "ja": (ja[0], len(lines))}


def parse_changelog(text):
    """{"en": [Section, ...], "ja": [Section, ...]}（ファイルに出てくる順）。"""
    lines = text.split("\n")
    result = {}
    for lang, (start, end) in language_ranges(lines).items():
        pattern, bare, _ = _HEADINGS[lang]
        heads = []
        for i in range(start + 1, end):
            line = lines[i]
            if not line.startswith("## "):
                continue
            if line == bare:
                heads.append((i, None, UNRELEASED))
                continue
            m = pattern.match(line)
            if not m:
                raise ReleaseError(f"CHANGELOG.md の {i + 1} 行目の見出しの形が決まりと違う: {line}")
            mark = UNRELEASED if m.group(2) in ("unreleased", "未公開") else m.group(2)
            heads.append((i, m.group(1), mark))
        sections = []
        for n, (i, version, mark) in enumerate(heads):
            body_end = heads[n + 1][0] if n + 1 < len(heads) else end
            sections.append(Section(lang, i, version, mark, i + 1, body_end))
        result[lang] = sections
    return result


def section_body(text, section):
    """節の本文。前後の空行と、英語の半分の終わりの区切り線（---）は除く。"""
    body = text.split("\n")[section.body_start:section.body_end]
    while body and (body[-1].strip() == "" or body[-1].strip() == "---"):
        body.pop()
    while body and body[0].strip() == "":
        body.pop(0)
    return "\n".join(body)


def find_version_sections(text, version):
    """そのバージョンの節を {"en": Section か None, "ja": Section か None} で返す。同じ言語に 2 つあれば誤り。"""
    found = {}
    for lang, sections in parse_changelog(text).items():
        same = [s for s in sections if s.version == version]
        if len(same) > 1:
            raise ReleaseError(f"CHANGELOG.md に {version} の節が {len(same)} つある（{lang}）")
        found[lang] = same[0] if same else None
    return found


def changelog_state(text, version):
    """そのバージョンの節の状態: "released" / "unreleased" / "missing" / "empty"。
    英語と日本語で食い違うとき（片方だけある、片方だけ未公開、日付が違う）は誤りとして止める。"""
    found = find_version_sections(text, version)
    en, ja = found["en"], found["ja"]
    if en is None and ja is None:
        return "missing"
    if en is None or ja is None:
        raise ReleaseError(f"CHANGELOG.md の {version} の節が、英語と日本語の片方にしか無い")
    if en.mark != ja.mark:
        raise ReleaseError(f"CHANGELOG.md の {version} の節の見出しが、英語（{en.mark}）と日本語（{ja.mark}）で食い違う")
    if not section_body(text, en) or not section_body(text, ja):
        return "empty"
    return "released" if en.released else "unreleased"


_INSTALL = {
    "en": (
        "### Install",
        "- Download `{dmg}` from this page, open it, and drag Terrapin to the Applications folder. "
        "Then open Terrapin once and turn on its Finder extension (the README has the steps).",
        "- Or with Homebrew: `brew install --cask kajisho5/tap/terrapin`. The tap picks up a new release within about a day.",
        "- To update from an earlier version, replace the app with the one from this dmg and open it once.",
    ),
    "ja": (
        "### 入れ方",
        "- このページの `{dmg}` をダウンロードして開き、Terrapin を「アプリケーション」フォルダに入れます。"
        "そのあと Terrapin を一度開き、Finder 拡張をオンにします（手順は README にあります）。",
        "- Homebrew で入れるとき: `brew install --cask kajisho5/tap/terrapin`。tap は新しいリリースを 1 日ほどのうちに拾います。",
        "- 前のバージョンから更新するときは、この dmg のアプリで置き換えて、一度開きます。",
    ),
}


def _with_install(body, lang, dmg_version):
    """本文の最初の「### 」の見出しの前に、入れ方を挟む（見出しが無ければ末尾に足す）。
    試験用（ハイフン入り）のリリースは tap が拾わないので、Homebrew の行は載せない。"""
    title, dmg_line, brew_line, update_line = _INSTALL[lang]
    block = [title, dmg_line.format(dmg=f"Terrapin-{dmg_version}.dmg")]
    if "-" not in dmg_version:
        block.append(brew_line)
    block.append(update_line)
    lines = body.split("\n")
    at = next((i for i, line in enumerate(lines) if line.startswith("### ")), None)
    if at is None:
        return "\n".join(lines + [""] + block)
    return "\n".join(lines[:at] + block + [""] + lines[at:])


def build_release_notes(changelog_text, version, dmg_version=None, allow_unreleased=False):
    """GitHub のリリースの本文。CHANGELOG.md のそのバージョンの英語の節と日本語の節を並べる。
    version は CHANGELOG.md の節のバージョン、dmg_version は添付する dmg の名前のバージョン（省略時は同じ）。"""
    state = changelog_state(changelog_text, version)
    if state == "missing":
        raise ReleaseError(f"CHANGELOG.md に {version} の節が無い")
    if state == "empty":
        raise ReleaseError(f"CHANGELOG.md の {version} の節の本文が空")
    if state == "unreleased" and not allow_unreleased:
        raise ReleaseError(
            f"CHANGELOG.md の {version} の節が未公開のまま。公開する前に bump-version.py で日付を入れる（docs/RELEASING.md）")
    found = find_version_sections(changelog_text, version)
    dmg_version = dmg_version or version
    english = _with_install(section_body(changelog_text, found["en"]), "en", dmg_version)
    japanese = _with_install(section_body(changelog_text, found["ja"]), "ja", dmg_version)
    return "\n".join([
        "日本語の説明は下にあります。",
        "",
        english,
        "",
        "---",
        "",
        "## 日本語",
        "",
        japanese,
        "",
    ])
