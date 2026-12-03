#!/usr/bin/env python3
"""画面の文言の訳のそろい具合を確かめる（Issue #27）。標準ライブラリだけを使う。

使い方:
  python3 Scripts/check-localization.py            確かめる（問題があれば一覧を出して終了コード 1）
  python3 Scripts/check-localization.py --add-missing
      コードにあって表（.xcstrings）に無い鍵を足す。日本語の値は鍵のまま、ほかの言語は空（state: new）。
      訳を書くまで確認は通らない。使われていない鍵は消さない（一覧に出る）。
  python3 Scripts/check-localization.py --add-language <言語 ID>
      全部の表の全部の鍵に、その言語の空の訳（state: new）を足す（例: ko、zh-Hans、pt-BR）。
      訳を書くまで確認は通らない。手順は docs/LOCALIZATION.md の「言語を 1 つ足す手順」。
  python3 Scripts/check-localization.py --list     見つけた鍵を JSON で出す（訳を作るときの下調べ用）

確かめること（詳しくは docs/LOCALIZATION.md）:
  1. Swift のコードの中の日本語の文字列は、次のどちらかで書かれている。
     - tr("…")（LocalizedText。補間は %@ になる）。鍵はこのスクリプトが組み立てる形と同じ。
     - SwiftUI が自分で訳を引く位置（Text("…")、Button("…", …)、.help("…") など）に、
       補間も連結も無い文字列のまま書く（アプリのコードだけ）。
     どちらでもない日本語の文字列は「訳を通らない」として落とす（行に `l10n-ignore` と書いた所は除く）。
  2. 使っている鍵が、表に全部ある。表にあって使っていない鍵も落とす。
  3. 対応する言語は、どれかの表に出てくる言語すべて（英語と日本語は必ず）。言語の数は決め打ちしない。
     どの鍵にも、対応する全部の言語の値があり、状態が translated。
     日本語の値は鍵と 1 文字も違わない（今の日本語の画面を変えない）。
     日本語以外の値は鍵と同じではなく、かなを含まない（漢字と全角の記号は中国語・韓国語だけ許す）。
  4. 書式の指定子がそろっている（tr の鍵は %@ と %% だけ。各言語の値は %@ の数が同じか、
     %1$@ … %n$@ を 1 回ずつ。SwiftUI がそのまま引く鍵には % を使わない）。
  5. Info.plist の利用目的の説明（NS…UsageDescription）が InfoPlist.xcstrings に全部の言語であり、
     Info.plist に書いた値が英語の値と同じ。
  6. ショートカット App（App Intents）の文言（App/Sources/Shortcuts）。ここだけは鍵が英語の文（docs/SHORTCUTS.md）。
     - LocalizedStringResource("…", table: "AppIntents") と Summary("…", table: "AppIntents") の文が、
       AppIntents.xcstrings に全部の言語である（英語の値は鍵と同じ。引数の差し込みは鍵では ${名前} で、
       どの言語にも同じものが要る）。
     - 呼び出しのフレーズ（アプリの名前の差し込み .applicationName を含む文）が AppShortcuts.xcstrings に
       全部の言語であり、どのフレーズにも ${applicationName} がちょうど 1 つある。
  7. Finder の「サービス」に出る項目の名前（App の Info.plist の NSServices の NSMenuItem）。鍵は英語の名前で、
     ServicesMenu.xcstrings に全部の言語である（英語の値は鍵と同じ。macOS が ServicesMenu.strings で訳を引く）。
     どのサービスにも NSMessage と NSRequiredContext がある（NSRequiredContext が無いとメニューに出ない。Apple の文書）。
"""

import json
import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# コードのフォルダ → 表のファイル。表の名前（Bundle の table 名）は .xcstrings のファイル名。
# SwiftUI が自分で引くのは Bundle.main の Localizable だけなので、SwiftUI のまま書いてよいのはアプリだけ。
SOURCES = [
    ("App/Sources", "App/Resources/Localization/Localizable.xcstrings"),
    ("Packages/TerrapinCore/Sources", "App/Resources/Localization/TerrapinCore.xcstrings"),
    ("Packages/TerrapinIPC/Sources", "FinderSyncExtension/Resources/Localization/TerrapinIPC.xcstrings"),
    ("FinderSyncExtension/Sources", "FinderSyncExtension/Resources/Localization/Localizable.xcstrings"),
]
SWIFTUI_SOURCES = ("App/Sources",)
INFO_PLISTS = [
    ("App/Resources/Info.plist", "App/Resources/Localization/InfoPlist.xcstrings"),
    ("FinderSyncExtension/Resources/Info.plist", "FinderSyncExtension/Resources/Localization/InfoPlist.xcstrings"),
]
# ショートカット App（App Intents）の文言。この 2 つの表だけは、鍵が英語の文（docs/SHORTCUTS.md）。
# AppIntents は題・説明・引数の名前（コードでは table: "AppIntents" と書く）。AppShortcuts は呼び出しのフレーズで、
# 表の名前（ファイル名）は Apple の決まり（システムがファイル名で見分ける）。
APP_INTENTS_SOURCES = "App/Sources/Shortcuts"
APP_INTENTS_TABLE_NAME = "AppIntents"
APP_INTENTS_TABLE = "App/Resources/Localization/AppIntents.xcstrings"
APP_SHORTCUTS_TABLE = "App/Resources/Localization/AppShortcuts.xcstrings"
APPLICATION_NAME_TOKEN = "${applicationName}"
# Finder の「サービス」の名前（Issue #81）。表の名前（ファイル名）は Apple の決まり（ServicesMenu.strings）。
SERVICES_PLIST = "App/Resources/Info.plist"
SERVICES_MENU_TABLE = "App/Resources/Localization/ServicesMenu.xcstrings"
# 開発言語（訳の無い言語の Mac で出る言語）。表の sourceLanguage もこれ。
SOURCE_LANGUAGE = "en"
# 鍵を書いている言語（コードの中の文字列）。この言語の値は鍵と同じにする。
KEY_LANGUAGE = "ja"
# どの表にも必ずある言語。ほかの言語は、表に出てくれば対応する言語として扱う。
REQUIRED_LANGUAGES = (SOURCE_LANGUAGE, KEY_LANGUAGE)

JAPANESE = re.compile(r"[　-ヿ㐀-䶿一-鿿＀-￯]")
KANA = re.compile(r"[\u3040-\u30ff\uff66-\uff9f]")
# 漢字を使ってよい言語（言語 ID の先頭）。
HAN_LANGUAGES = ("zh", "ko")

# SwiftUI が LocalizedStringKey として訳を引く位置（最初の名前の無い引数に文字列をそのまま書いたとき）。
AUTO_CALLS = (
    "Text|Button|Toggle|Picker|Menu|Label|TextField|SecureField|Section|GroupBox|LabeledContent|"
    "Link|ContentUnavailableView|DisclosureGroup|Stepper|ProgressView"
)
AUTO_MODIFIERS = "help|navigationTitle|accessibilityLabel|accessibilityHint|alert|confirmationDialog"
AUTO_BEFORE = re.compile(r"(?:(?<![\w.$])(?:" + AUTO_CALLS + r")|\.(?:" + AUTO_MODIFIERS + r"))\(\s*$")
TR_BEFORE = re.compile(r"(?<![\w.$])tr\(\s*$")
# tr("…", context: "…") の文脈。鍵は「鍵||文脈」（LocalizedText.lookupKey と同じ）。
CONTEXT_AFTER = re.compile(r"\s*,\s*context:\s*")
CONTEXT_BEFORE = re.compile(r"(?<![\w.$])tr\(\s*\"(?:[^\"\\\n]|\\.)*\"\s*,\s*context:\s*$")
CONTEXT_SEPARATOR = "||"
# 文脈で英語の語が分かれやすい使い方（ボタンなどの「操作」と、状態の名前）。同じ鍵が両方に使われていたら知らせる。
ACTION_BEFORE = re.compile(
    r"(?:(?<![\w.$])Button\(|addButton\(withTitle:|addItem\(withTitle:|actionTitle:|confirmTitle:|button:|okTitle:|"
    r"cancelTitle:|prompt:)\s*(?:tr\(\s*)?$"
)
STATE_BEFORE = re.compile(r"case\s+\.\w+(?:\([^)]*\))?\s*:\s*return\s+tr\(\s*$")
IGNORE_MARK = "l10n-ignore"


class Literal:
    """Swift の文字列リテラル 1 つ。parts は ("text", 文字列) と ("interp", コード) の並び。"""

    def __init__(self, path, start, line):
        self.path = path
        self.start = start
        self.end = start
        self.line = line
        self.parts = []
        self.multiline = False

    @property
    def text(self):
        return "".join(value for kind, value in self.parts if kind == "text")

    @property
    def has_interpolation(self):
        return any(kind == "interp" for kind, _ in self.parts)

    def tr_key(self):
        out = []
        for kind, value in self.parts:
            if kind == "text":
                out.append(value.replace("%", "%%"))
            else:
                # \(count: n) は数（複数形を選ぶ）。LocalizedText.appendInterpolation(count:) と同じく %lld。
                out.append("%lld" if re.match(r"\s*count\s*:", value) else "%@")
        return "".join(out)


class SwiftLexer:
    """文字列リテラルとコメントを見分けるだけの、小さな字句解析。"""

    def __init__(self, path, source):
        self.path = path
        self.s = source
        self.literals = []

    def line_of(self, pos):
        return self.s.count("\n", 0, pos) + 1

    def run(self):
        self.code(0, top=True)
        return self.literals

    def code(self, i, top=False):
        """コードを読み進める。top でなければ、対応する ')' の次の位置を返す（補間の中）。"""
        s = self.s
        depth = 0
        n = len(s)
        while i < n:
            c = s[i]
            if s.startswith("//", i):
                j = s.find("\n", i)
                i = n if j < 0 else j
            elif s.startswith("/*", i):
                i = self.block_comment(i)
            elif c == '"' or (c == "#" and re.match(r"#+\"", s[i:])):
                i = self.literal(i)
            elif c == "(":
                depth += 1
                i += 1
            elif c == ")":
                if depth == 0 and not top:
                    return i + 1
                depth -= 1
                i += 1
            else:
                i += 1
        if not top:
            raise ValueError(f"{self.path}:{self.line_of(i)}: 補間の ')' が閉じていない")
        return i

    def block_comment(self, i):
        s = self.s
        level = 0
        while i < len(s):
            if s.startswith("/*", i):
                level += 1
                i += 2
            elif s.startswith("*/", i):
                level -= 1
                i += 2
                if level == 0:
                    return i
            else:
                i += 1
        return i

    def literal(self, i):
        s = self.s
        start = i
        hashes = 0
        while s[i] == "#":
            hashes += 1
            i += 1
        lit = Literal(self.path, start, self.line_of(start))
        if s.startswith('"""', i):
            lit.multiline = True
            close = '"""' + "#" * hashes
            i += 3
        else:
            close = '"' + "#" * hashes
            i += 1
        escape = "\\" + "#" * hashes
        buf = []
        while True:
            if i >= len(s):
                raise ValueError(f"{self.path}:{lit.line}: 文字列が閉じていない")
            if s.startswith(close, i):
                i += len(close)
                break
            if s.startswith(escape, i):
                j = i + len(escape)
                c = s[j]
                if c == "(":
                    if buf:
                        lit.parts.append(("text", "".join(buf)))
                        buf = []
                    end = self.code(j + 1)
                    lit.parts.append(("interp", s[j + 1:end - 1]))
                    i = end
                    continue
                simple = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}
                if c in simple:
                    buf.append(simple[c])
                    i = j + 1
                elif c == "u":
                    m = re.match(r"u\{([0-9a-fA-F]+)\}", s[j:])
                    buf.append(chr(int(m.group(1), 16)))
                    i = j + len(m.group(0))
                elif lit.multiline and c in " \t\n":
                    # 行末の \ は改行をつなぐ
                    k = j
                    while s[k] in " \t":
                        k += 1
                    i = k + 1
                else:
                    raise ValueError(f"{self.path}:{lit.line}: 読めないエスケープ \\{c}")
                continue
            if not lit.multiline and s[i] == "\n":
                raise ValueError(f"{self.path}:{lit.line}: 文字列が行の中で閉じていない")
            buf.append(s[i])
            i += 1
        if buf:
            lit.parts.append(("text", "".join(buf)))
        lit.end = i
        if lit.multiline:
            self.dedent(lit, i - len(close))
        self.literals.append(lit)
        return i

    def dedent(self, lit, close_pos):
        """複数行の文字列: 最初の改行を除き、閉じの行の字下げを各行から取る。"""
        line_start = self.s.rfind("\n", 0, close_pos) + 1
        indent = self.s[line_start:close_pos]
        parts = []
        for index, (kind, value) in enumerate(lit.parts):
            if kind == "text":
                if index == 0 and value.startswith("\n"):
                    value = value[1:]
                value = value.replace("\n" + indent, "\n")
                if index == 0 and value.startswith(indent):
                    value = value[len(indent):]
                if index == len(lit.parts) - 1 and value.endswith("\n"):
                    value = value[:-1]
            parts.append((kind, value))
        lit.parts = parts


class Finding:
    def __init__(self, table, key, path, line, how, role=None):
        self.table = table
        self.key = key
        self.path = path
        self.line = line
        self.how = how  # "tr" か "auto"
        self.role = role  # "action"（ボタンなど）・"state"（状態の名前）・None


def base_key(key):
    """文脈を除いた鍵（日本語の表示の文）。"""
    return key.split(CONTEXT_SEPARATOR, 1)[0]


def role_of(before):
    if ACTION_BEFORE.search(before):
        return "action"
    if STATE_BEFORE.search(before):
        return "state"
    return None


def line_text(source, pos):
    start = source.rfind("\n", 0, pos) + 1
    end = source.find("\n", pos)
    return source[start:] if end < 0 else source[start:end]


def scan_source(path, source, table, errors, allow_auto=True):
    """1 つのファイルから鍵を集める。訳を通らない日本語は errors に足す。"""
    rel = os.path.relpath(path, ROOT)
    found = []
    try:
        literals = SwiftLexer(rel, source).run()
    except ValueError as error:
        errors.append(str(error))
        return found
    by_start = {lit.start: lit for lit in literals}
    for lit in literals:
        before = source[max(0, lit.start - 200):lit.start]
        after = source[lit.end:lit.end + 200].lstrip()
        closes = after[:1] in (",", ")")
        if CONTEXT_BEFORE.search(source[max(0, lit.start - 400):lit.start]):
            continue  # tr("…", context: "…") の文脈（鍵の一部として下で読む）
        if TR_BEFORE.search(before):
            key = lit.tr_key()
            context_match = CONTEXT_AFTER.match(source, lit.end)
            if context_match:
                context = by_start.get(context_match.end())
                if context is None or context.has_interpolation or not source[context.end:].lstrip().startswith(")"):
                    errors.append(f"{rel}:{lit.line}: tr(…, context:) の文脈は補間の無い文字列 1 つにする")
                    continue
                key += CONTEXT_SEPARATOR + context.text
            elif not after.startswith(")"):
                errors.append(f"{rel}:{lit.line}: tr( の中は文字列 1 つだけにする（連結しない）")
                continue
            found.append(Finding(table, key, rel, lit.line, "tr", role_of(before)))
            continue
        if not JAPANESE.search(lit.text):
            continue
        if IGNORE_MARK in line_text(source, lit.start) or IGNORE_MARK in line_text(source, lit.end - 1):
            continue
        if allow_auto and AUTO_BEFORE.search(before) and closes and not lit.has_interpolation:
            found.append(Finding(table, lit.text, rel, lit.line, "auto", role_of(before)))
            continue
        errors.append(f"{rel}:{lit.line}: 日本語の文字列が訳を通っていない（tr(\"…\") で包む）: {lit.text[:60]!r}")
    return found


def scan_tree(errors):
    findings = []
    for folder, table in SOURCES:
        base = os.path.join(ROOT, folder)
        for root, dirs, files in os.walk(base):
            dirs.sort()
            for name in sorted(files):
                if name.endswith(".swift"):
                    path = os.path.join(root, name)
                    with open(path, encoding="utf-8") as handle:
                        findings += scan_source(path, handle.read(), table, errors, folder in SWIFTUI_SOURCES)
    return findings


def load_catalog(rel):
    path = os.path.join(ROOT, rel)
    if not os.path.exists(path):
        return None
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def save_catalog(rel, catalog):
    path = os.path.join(ROOT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(dump_catalog(catalog))


def dump_catalog(catalog):
    """Xcode が書くのと同じ形（字下げ 2、" : "、鍵の順は並べ替え）。"""
    return json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : ")) + "\n"


def placeholders(text):
    """書式の指定子の並び [(番号, 種類)]（番号は %n$ の n、無ければ 0。種類は "@" か "lld"）。
    %@ / %lld / %n$@ / %n$lld / %% 以外の % を含むと None。"""
    found = []
    i = 0
    while i < len(text):
        if text[i] != "%":
            i += 1
            continue
        if text.startswith("%%", i):
            i += 2
            continue
        m = re.match(r"%(?:(\d+)\$)?(@|lld)", text[i:])
        if not m:
            return None
        found.append((int(m.group(1)) if m.group(1) else 0, m.group(2)))
        i += len(m.group(0))
    return found


def check_format(key, value, how):
    """鍵と訳の値の書式の指定子がそろっているか。問題があれば文を返す。"""
    if how == "auto":
        if "%" in key or "%" in value:
            return "SwiftUI がそのまま引く鍵には % を使わない（tr で包む）"
        return None
    want = placeholders(key)
    got = placeholders(value)
    if want is None or any(index for index, _ in want):
        return "鍵の書式が tr の形（%@・%lld・%% だけ）ではない"
    if got is None:
        return "値に %@ / %lld / %n$@ / %n$lld / %% 以外の % がある"
    kinds = [kind for _, kind in want]
    count = len(want)
    if all(index == 0 for index, _ in got):
        if len(got) != count:
            return f"%@ の数が合わない（鍵 {count}、値 {len(got)}）"
        if [kind for _, kind in got] != kinds:
            return "%@ と %lld の並びが鍵と違う"
    elif any(index == 0 for index, _ in got):
        return "%@ と %n$@ が混ざっている"
    else:
        if sorted(index for index, _ in got) != list(range(1, count + 1)):
            return f"%n$@ が 1〜{count} を 1 回ずつになっていない"
        if any(kinds[index - 1] != kind for index, kind in got):
            return "%n$@ と %n$lld の種類が鍵と違う"
    return None


PLURAL_CATEGORIES = ("zero", "one", "two", "few", "many", "other")
# 言語ごとの数の形（整数の cardinal）。Unicode CLDR の決まり
# （https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html ）。
# 鍵は言語 ID か、その先頭の言語の部分（pt-BR → pt）。ここに無い言語は other だけを必須にし、形の名前だけを確かめる。
# 形が 2 つ以上ある言語では、数の文（\(count:)）の値を必ず複数形にし、形の組をこの通りにする（足りない形・余分な形を落とす）。
# 形が other だけの言語（日本語・中国語・韓国語）は、複数形に分けず値を 1 つにしてよい。
PLURAL_RULES = {
    "en": ("one", "other"),
    "ja": ("other",),
    "de": ("one", "other"),
    "fr": ("one", "many", "other"),
    "es": ("one", "many", "other"),
    "it": ("one", "many", "other"),
    "pt": ("one", "many", "other"),
    "ru": ("one", "few", "many", "other"),
    "ko": ("other",),
    "zh": ("other",),
}


def plural_rule(language):
    """その言語の数の形の組（CLDR）。分からなければ None。"""
    return PLURAL_RULES.get(language) or PLURAL_RULES.get(language.split("-", 1)[0])


def language_values(entry, language):
    """その言語の値の一覧 [(名前, stringUnit)]。複数形（variations.plural）なら形ごと。無ければ []。"""
    loc = entry.get("localizations", {}).get(language)
    if not loc:
        return []
    if "variations" in loc:
        plural = loc["variations"].get("plural")
        if not isinstance(plural, dict):
            return [("variations", {})]
        return [(f"plural.{name}", (plural[name] or {}).get("stringUnit") or {}) for name in sorted(plural)]
    return [("", loc.get("stringUnit") or {})]


def unit(entry, language):
    loc = entry.get("localizations", {}).get(language)
    if not loc:
        return None
    return loc.get("stringUnit")


def all_tables():
    return sorted({table for _, table in SOURCES} | {table for _, table in INFO_PLISTS})


def supported_languages():
    """対応する言語: どれかの表に出てくる言語と、必ずある言語。"""
    languages = set(REQUIRED_LANGUAGES)
    for table in all_tables():
        catalog = load_catalog(table)
        if not catalog:
            continue
        for entry in catalog.get("strings", {}).values():
            languages.update(entry.get("localizations", {}).keys())
    return sorted(languages)


def new_entry(key, languages):
    localizations = {}
    for language in languages:
        if language == KEY_LANGUAGE:
            localizations[language] = {"stringUnit": {"state": "translated", "value": base_key(key)}}
        else:
            localizations[language] = {"stringUnit": {"state": "new", "value": ""}}
    return {"extractionState": "manual", "localizations": localizations}


def check_roles(findings, errors):
    """同じ鍵（文脈なし）を、ボタンなどの操作と状態の名前の両方に使っていたら知らせる。
    英語では「Add / Added」「Delete / Deleted」のように語が分かれるので、tr("…", context: "…") で鍵を分ける。"""
    roles = {}
    for finding in findings:
        if finding.role and CONTEXT_SEPARATOR not in finding.key:
            roles.setdefault((finding.table, finding.key), {}).setdefault(finding.role, finding)
    for (table, key), by_role in sorted(roles.items()):
        if len(by_role) > 1:
            action, state = by_role["action"], by_role["state"]
            errors.append(
                f"{table}: {key!r} を操作（{action.path}:{action.line}）と状態の名前（{state.path}:{state.line}）の両方に使っている。"
                f"英語で語が分かれるので、片方を tr(\"{key}\", context: \"…\") にする"
            )


def check_catalogs(findings, errors, languages, add_missing=False):
    by_table = {}
    for finding in findings:
        by_table.setdefault(finding.table, {}).setdefault(finding.key, []).append(finding)
    tables = sorted({table for _, table in SOURCES} | set(by_table))
    for table in tables:
        used = by_table.get(table, {})
        catalog = load_catalog(table)
        if catalog is None:
            if used:
                if add_missing:
                    catalog = {"sourceLanguage": SOURCE_LANGUAGE, "strings": {}, "version": "1.0"}
                else:
                    errors.append(f"{table}: 表が無い（鍵 {len(used)} 個）")
                    continue
            else:
                continue
        if catalog.get("sourceLanguage") != SOURCE_LANGUAGE:
            errors.append(f"{table}: sourceLanguage が {SOURCE_LANGUAGE} ではない")
        strings = catalog.setdefault("strings", {})
        changed = False
        for key, places in sorted(used.items()):
            where = f"{places[0].path}:{places[0].line}"
            # SwiftUI がそのまま引く所が 1 つでもあれば、% を使わない決まりのほうで確かめる。
            how = "auto" if any(place.how == "auto" for place in places) else "tr"
            if key not in strings:
                if add_missing:
                    strings[key] = new_entry(key, languages)
                    changed = True
                errors.append(f"{table}: 鍵が無い（{where}）: {key!r}")
                continue
            check_entry(table, key, strings[key], how, where, errors, languages)
        for key in sorted(set(strings) - set(used)):
            errors.append(f"{table}: 使われていない鍵: {key!r}")
        if changed:
            save_catalog(table, catalog)


def check_value(table, key, language, value, how, where, errors):
    """日本語以外の 1 つの値を確かめる。"""
    key = base_key(key)
    # 中国語・韓国語では、漢字だけの鍵（作者・保存・最新など）がそのまま正しい訳になることがある。
    # かなを含む鍵が残っていれば、下のかなの確かめで落ちる。
    if value == key and JAPANESE.search(key) and not language.startswith(HAN_LANGUAGES):
        errors.append(f"{table}: {language} の値が鍵（日本語）のまま（{where}）: {key!r}")
    if KANA.search(value):
        errors.append(f"{table}: {language} の値にかながある（{where}）: {value!r}")
    elif not language.startswith(HAN_LANGUAGES) and JAPANESE.search(value):
        errors.append(f"{table}: {language} の値に日本語の文字（漢字・全角の記号）がある（{where}）: {value!r}")
    problem = check_format(key, value, how)
    if problem:
        errors.append(f"{table}: {language}: {problem}（{where}）: {key!r} → {value!r}")


def check_entry(table, key, entry, how, where, errors, languages):
    if entry.get("extractionState") != "manual":
        errors.append(f"{table}: {key!r} の extractionState を manual にする（{where}）")
    has_count = "%lld" in key
    if has_count and len(placeholders(base_key(key)) or []) != 1:
        errors.append(f"{table}: \\(count:) を使う文は、差し込む値をその数 1 つだけにする（{where}）: {key!r}")
    for language in languages:
        values = language_values(entry, language)
        if not values:
            errors.append(f"{table}: {language} の訳が無い（{where}）: {key!r}")
            continue
        names = [name for name, _ in values]
        rule = plural_rule(language)
        if names[0].startswith("plural.") or names[0] == "variations":
            if language == KEY_LANGUAGE:
                errors.append(f"{table}: 日本語は複数形に分けない（値は鍵と同じ文 1 つ）（{where}）: {key!r}")
                continue
            if not has_count:
                errors.append(f"{table}: {language} の複数形は \\(count:) を使う文だけ（{where}）: {key!r}")
            if "plural.other" not in names or any(name[len("plural."):] not in PLURAL_CATEGORIES for name in names):
                errors.append(f"{table}: {language} の複数形の分け方が正しくない（other が要る）（{where}）: {key!r}")
            elif rule and sorted(name[len("plural."):] for name in names) != sorted(rule):
                errors.append(
                    f"{table}: {language} の複数形の形が CLDR の決まり（{'・'.join(rule)}）と違う"
                    f"（今: {'・'.join(name[len('plural.'):] for name in names)}）（{where}）: {key!r}"
                )
        elif has_count and language != KEY_LANGUAGE and rule and len(rule) > 1:
            errors.append(f"{table}: {language} の数の文は複数形（{'・'.join(rule)}）に分ける（{where}）: {key!r}")
        for name, u in values:
            label = f"{language}{'.' + name if name else ''}"
            if not u.get("value"):
                errors.append(f"{table}: {label} の訳が無い（{where}）: {key!r}")
                continue
            if u.get("state") != "translated":
                errors.append(f"{table}: {label} の状態が translated ではない（{where}）: {key!r}")
            if language == KEY_LANGUAGE:
                if u["value"] != base_key(key):
                    errors.append(f"{table}: 日本語の値が鍵と違う（今の日本語の文言を変えない）（{where}）: {key!r}")
            else:
                check_value(table, key, label, u["value"], how, where, errors)


TABLE_AFTER = re.compile(r'\s*,\s*table:\s*"' + APP_INTENTS_TABLE_NAME + r'"')
TABLE_NAME_BEFORE = re.compile(r"table:\s*$")
PARAMETER_INTERPOLATION = re.compile(r"^\s*\\\.\$(\w+)\s*$")
APPLICATION_NAME_INTERPOLATION = re.compile(r"^\s*\.applicationName\s*$")
INTENT_TOKEN = re.compile(r"\$\{(\w+)\}")


def intent_key(lit):
    """App Intents の文の、表の鍵。`\\(\\.$名前)` は `${名前}`、`\\(.applicationName)` は `${applicationName}`。
    ほかの補間があれば None（Xcode がビルドのときに取り出せない形）。"""
    out = []
    for kind, value in lit.parts:
        if kind == "text":
            out.append(value)
            continue
        parameter = PARAMETER_INTERPOLATION.match(value)
        if parameter:
            out.append("${" + parameter.group(1) + "}")
        elif APPLICATION_NAME_INTERPOLATION.match(value):
            out.append(APPLICATION_NAME_TOKEN)
        else:
            return None
    return "".join(out)


def scan_app_intents(errors):
    """App/Sources/Shortcuts から、AppIntents の表の鍵と、呼び出しのフレーズを集める。{鍵: "ファイル:行"} を 2 つ返す。"""
    keys, phrases = {}, {}
    base = os.path.join(ROOT, APP_INTENTS_SOURCES)
    for root, dirs, files in os.walk(base):
        dirs.sort()
        for name in sorted(files):
            if not name.endswith(".swift"):
                continue
            path = os.path.join(root, name)
            rel = os.path.relpath(path, ROOT)
            with open(path, encoding="utf-8") as handle:
                source = handle.read()
            try:
                literals = SwiftLexer(rel, source).run()
            except ValueError:
                continue  # 読めない文字列は scan_tree が知らせる
            for lit in literals:
                where = f"{rel}:{lit.line}"
                if TABLE_NAME_BEFORE.search(source[max(0, lit.start - 40):lit.start]):
                    continue  # table: "AppIntents" の表の名前
                is_phrase = any(kind == "interp" and APPLICATION_NAME_INTERPOLATION.match(value) for kind, value in lit.parts)
                in_table = bool(TABLE_AFTER.match(source, lit.end))
                if not (is_phrase or in_table):
                    continue
                key = intent_key(lit)
                if key is None:
                    errors.append(f"{where}: App Intents の文に差し込めるのは \\(\\.$引数) と \\(.applicationName) だけ")
                elif is_phrase:
                    phrases.setdefault(key, where)
                else:
                    keys.setdefault(key, where)
    return keys, phrases


def check_intent_value(table, key, language, value, where, errors, same_as_key=None):
    """英語が鍵の表の、1 つの値を確かめる。same_as_key は「鍵と同じ値でなければならないか」（省くと英語のときだけ）。"""
    if not value:
        errors.append(f"{table}: {language} の訳が無い（{where}）: {key!r}")
        return
    if same_as_key is None:
        same_as_key = language == SOURCE_LANGUAGE
    if same_as_key and value != key:
        errors.append(f"{table}: 英語の値を鍵と同じにする（{where}）: {key!r} → {value!r}")
    if language != KEY_LANGUAGE:
        if KANA.search(value):
            errors.append(f"{table}: {language} の値にかながある（{where}）: {value!r}")
        elif not language.startswith(HAN_LANGUAGES) and JAPANESE.search(value):
            errors.append(f"{table}: {language} の値に日本語の文字（漢字・全角の記号）がある（{where}）: {value!r}")
    if "%" in value:
        errors.append(f"{table}: {language} の値に % がある（差し込みは ${{名前}} だけ）（{where}）: {value!r}")
    if sorted(INTENT_TOKEN.findall(value)) != sorted(INTENT_TOKEN.findall(key)):
        errors.append(f"{table}: {language} の ${{名前}} が鍵と違う（{where}）: {key!r} → {value!r}")


def check_app_intents(errors, languages):
    """ショートカット App（App Intents）の 2 つの表を確かめる。確かめた表ごとの鍵の数を返す。"""
    keys, phrases = scan_app_intents(errors)
    counts = {}
    for table, used, is_phrases in ((APP_INTENTS_TABLE, keys, False), (APP_SHORTCUTS_TABLE, phrases, True)):
        catalog = load_catalog(table)
        if catalog is None:
            if used:
                errors.append(f"{table}: 表が無い（鍵 {len(used)} 個）")
            continue
        counts[table] = len(used)
        if catalog.get("sourceLanguage") != SOURCE_LANGUAGE:
            errors.append(f"{table}: sourceLanguage が {SOURCE_LANGUAGE} ではない")
        strings = catalog.get("strings", {})
        for key in sorted(set(strings) - set(used)):
            errors.append(f"{table}: 使われていない鍵: {key!r}")
        for key, where in sorted(used.items()):
            if "%" in key:
                errors.append(f"{table}: 鍵に % は使わない（{where}）: {key!r}")
            entry = strings.get(key)
            if entry is None:
                errors.append(f"{table}: 鍵が無い（{where}）: {key!r}")
                continue
            if is_phrases and INTENT_TOKEN.findall(key).count("applicationName") != 1:
                errors.append(f"{table}: フレーズには {APPLICATION_NAME_TOKEN} がちょうど 1 つ要る（{where}）: {key!r}")
            if not is_phrases and entry.get("extractionState") != "manual":
                errors.append(f"{table}: {key!r} の extractionState を manual にする（{where}）")
            localizations = entry.get("localizations", {})
            for language in sorted(set(localizations) - set(languages)):
                errors.append(f"{table}: 対応していない言語 {language} の値がある（{where}）: {key!r}")
            for language in languages:
                loc = localizations.get(language) or {}
                if is_phrases:
                    # フレーズは言語ごとに 1 つ以上（Apple の表の形: stringSet の values）。英語の 1 つ目は鍵と同じ。
                    values = (loc.get("stringSet") or {}).get("values") or []
                    if not values:
                        errors.append(f"{table}: {language} のフレーズが無い（{where}）: {key!r}")
                        continue
                    for index, value in enumerate(values):
                        # 英語の 1 つ目は鍵と同じ。2 つ目からは言い回しを足したものなので、鍵と同じでなくてよい。
                        check_intent_value(
                            table, key, language, value, where, errors,
                            same_as_key=language == SOURCE_LANGUAGE and index == 0,
                        )
                else:
                    u = loc.get("stringUnit") or {}
                    if u.get("value") and u.get("state") != "translated":
                        errors.append(f"{table}: {language} の状態が translated ではない（{where}）: {key!r}")
                    check_intent_value(table, key, language, u.get("value"), where, errors)
    return counts


def services_menu_titles(errors):
    """Info.plist の NSServices から、メニューに出る名前を集める {名前: どこ}。宣言の形も確かめる。"""
    path = os.path.join(ROOT, SERVICES_PLIST)
    if not os.path.exists(path):
        return {}
    with open(path, "rb") as handle:
        services = plistlib.load(handle).get("NSServices", [])
    titles = {}
    for index, service in enumerate(services):
        where = f"{SERVICES_PLIST} の NSServices[{index}]"
        title = (service.get("NSMenuItem") or {}).get("default")
        if not title:
            errors.append(f"{where}: NSMenuItem の default が無い")
            continue
        if not service.get("NSMessage"):
            errors.append(f"{where}: NSMessage が無い（{title!r}）")
        if "NSRequiredContext" not in service:
            errors.append(f"{where}: NSRequiredContext が無い（無いとメニューに出ない。空でよい）（{title!r}）")
        if "/" in title:
            errors.append(f"{where}: 名前に / は使わない（/ より前は捨てられる）: {title!r}")
        titles.setdefault(title, where)
    return titles


def check_services_menu(errors, languages):
    """Finder の「サービス」の名前の表を確かめる。確かめた鍵の数を返す（サービスが無ければ None）。"""
    used = services_menu_titles(errors)
    catalog = load_catalog(SERVICES_MENU_TABLE)
    table = SERVICES_MENU_TABLE
    if catalog is None:
        if used:
            errors.append(f"{table}: 表が無い（鍵 {len(used)} 個）")
        return None
    if catalog.get("sourceLanguage") != SOURCE_LANGUAGE:
        errors.append(f"{table}: sourceLanguage が {SOURCE_LANGUAGE} ではない")
    strings = catalog.get("strings", {})
    for key in sorted(set(strings) - set(used)):
        errors.append(f"{table}: 使われていない鍵: {key!r}")
    for key, where in sorted(used.items()):
        entry = strings.get(key)
        if entry is None:
            errors.append(f"{table}: 鍵が無い（{where}）: {key!r}")
            continue
        if entry.get("extractionState") != "manual":
            errors.append(f"{table}: {key!r} の extractionState を manual にする（{where}）")
        localizations = entry.get("localizations", {})
        for language in sorted(set(localizations) - set(languages)):
            errors.append(f"{table}: 対応していない言語 {language} の値がある（{where}）: {key!r}")
        for language in languages:
            u = (localizations.get(language) or {}).get("stringUnit") or {}
            if u.get("value") and u.get("state") != "translated":
                errors.append(f"{table}: {language} の状態が translated ではない（{where}）: {key!r}")
            check_intent_value(table, key, language, u.get("value"), where, errors)
    return len(used)


def plist_strings(path):
    """Info.plist から <key>…</key><string>…</string> の組を読む。"""
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    pairs = re.findall(r"<key>([^<]+)</key>\s*<string>([^<]*)</string>", text)
    return {key: value for key, value in pairs}


def unescape_xml(text):
    return text.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", '"').replace("&apos;", "'").replace("&amp;", "&")


def check_info_plists(errors, languages):
    for plist, table in INFO_PLISTS:
        values = plist_strings(os.path.join(ROOT, plist))
        wanted = {key: unescape_xml(value) for key, value in values.items() if key.endswith("UsageDescription")}
        catalog = load_catalog(table)
        if catalog is None:
            if wanted:
                errors.append(f"{table}: 表が無い（{plist} の {', '.join(sorted(wanted))}）")
            continue
        strings = catalog.get("strings", {})
        if catalog.get("sourceLanguage") != SOURCE_LANGUAGE:
            errors.append(f"{table}: sourceLanguage が {SOURCE_LANGUAGE} ではない")
        for key, value in sorted(wanted.items()):
            entry = strings.get(key)
            if entry is None:
                errors.append(f"{table}: {key} が無い")
                continue
            for language in languages:
                u = unit(entry, language)
                if not u or not u.get("value") or u.get("state") != "translated":
                    errors.append(f"{table}: {key} の {language} が無い")
                elif language != KEY_LANGUAGE:
                    if KANA.search(u["value"]) or (JAPANESE.search(u["value"]) and not language.startswith(HAN_LANGUAGES)):
                        errors.append(f"{table}: {key} の {language} の値に日本語の文字がある")
            en = unit(entry, SOURCE_LANGUAGE)
            if en and en.get("value") != value:
                errors.append(f"{table}: {plist} の {key} の値を英語の値と同じにする（訳が無い言語で出る値）")
        for key in sorted(set(strings) - set(values)):
            errors.append(f"{table}: Info.plist に無い鍵: {key}")


def plist_array(path, key):
    """Info.plist の <key>key</key><array><string>…</string>…</array> を読む。無ければ None。"""
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    match = re.search(r"<key>" + re.escape(key) + r"</key>\s*<array>(.*?)</array>", text, re.S)
    if not match:
        return None
    return re.findall(r"<string>([^<]*)</string>", match.group(1))


def check_development_region(errors, languages):
    for plist, _ in INFO_PLISTS:
        path = os.path.join(ROOT, plist)
        values = plist_strings(path)
        if values.get("CFBundleDevelopmentRegion") != SOURCE_LANGUAGE:
            errors.append(f"{plist}: CFBundleDevelopmentRegion を {SOURCE_LANGUAGE} にする（訳の無い言語の Mac で英語を出すため）")
        # 対応する言語を Info.plist にも書く（表から作る <言語>.lproj に頼らず、アプリがその言語を持つと分かるように）。
        declared = plist_array(path, "CFBundleLocalizations")
        if declared is None or sorted(declared) != sorted(languages):
            errors.append(f"{plist}: CFBundleLocalizations を対応する言語（{', '.join(languages)}）にする（今: {declared}）")


LANGUAGE_ID = re.compile(r"^[a-z]{2,3}(?:-[A-Z][a-z]{3})?(?:-(?:[A-Z]{2}|[0-9]{3}))?$")


def add_language(language):
    """全部の表の全部の鍵に、空の訳（state: new）を足す。すでにある訳は変えない。"""
    if not LANGUAGE_ID.match(language):
        print(f"言語 ID の形ではない: {language!r}（例: ko、zh-Hans、pt-BR）")
        return 1
    count = 0
    for table in all_tables():
        catalog = load_catalog(table)
        if not catalog:
            continue
        for entry in catalog.get("strings", {}).values():
            localizations = entry.setdefault("localizations", {})
            if language not in localizations:
                localizations[language] = {"stringUnit": {"state": "new", "value": ""}}
                count += 1
        save_catalog(table, catalog)
    # 鍵が英語の表（ショートカット App の 2 つと、サービスの名前）。フレーズの表は形が違う（stringSet）。
    for table, empty in (
        (APP_INTENTS_TABLE, {"stringUnit": {"state": "new", "value": ""}}),
        (SERVICES_MENU_TABLE, {"stringUnit": {"state": "new", "value": ""}}),
        (APP_SHORTCUTS_TABLE, {"stringSet": {"state": "new", "values": []}}),
    ):
        catalog = load_catalog(table)
        if not catalog:
            continue
        for entry in catalog.get("strings", {}).values():
            localizations = entry.setdefault("localizations", {})
            if language not in localizations:
                localizations[language] = json.loads(json.dumps(empty))
                count += 1
        save_catalog(table, catalog)
    print(f"{language}: 空の訳を {count} 個足した。訳を書いてから、もう一度確かめる。")
    return 0


def main(argv):
    if "--add-language" in argv:
        index = argv.index("--add-language")
        if index + 1 >= len(argv):
            print("--add-language の後ろに言語 ID を書く（例: ko）")
            return 2
        return add_language(argv[index + 1])
    errors = []
    findings = scan_tree(errors)
    if "--list" in argv:
        out = {}
        for finding in findings:
            out.setdefault(finding.table, {}).setdefault(finding.key, []).append(f"{finding.path}:{finding.line}")
        print(json.dumps(out, ensure_ascii=False, indent=1))
        return 0
    languages = supported_languages()
    check_roles(findings, errors)
    check_catalogs(findings, errors, languages, add_missing="--add-missing" in argv)
    check_info_plists(errors, languages)
    check_development_region(errors, languages)
    intent_counts = check_app_intents(errors, languages)
    services_count = check_services_menu(errors, languages)
    if services_count is not None:
        intent_counts[SERVICES_MENU_TABLE] = services_count
    tables = {}
    for finding in findings:
        tables.setdefault(finding.table, set()).add(finding.key)
    print(f"言語: {', '.join(languages)}")
    for table in sorted(tables):
        print(f"{table}: 鍵 {len(tables[table])} 個")
    for table in sorted(intent_counts):
        print(f"{table}: 鍵 {intent_counts[table]} 個（鍵は英語）")
    if errors:
        for error in errors:
            print("NG " + error)
        print(f"問題 {len(errors)} 件")
        return 1
    print("OK: 全部の言語の文言がそろっている")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
