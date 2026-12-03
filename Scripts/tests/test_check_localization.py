"""Scripts/check-localization.py の試験。Mac も Xcode も要らない（一時フォルダに小さなリポジトリの形を作る）。

実行: python3 -m unittest discover -s Scripts/tests -v
"""
import contextlib
import importlib.util
import io
import json
import os
import shutil
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(os.path.dirname(HERE), "check-localization.py")
spec = importlib.util.spec_from_file_location("check_localization", SCRIPT)
cl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cl)

PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
\t<key>CFBundleDevelopmentRegion</key>
\t<string>en</string>
\t<key>CFBundleLocalizations</key>
\t<array>
\t\t<string>en</string>
\t\t<string>ja</string>
\t</array>
\t<key>NSLocalNetworkUsageDescription</key>
\t<string>Used for Git servers on the same network.</string>
</dict>
</plist>
"""


def literals(source):
    return cl.SwiftLexer("test.swift", source).run()


def entry(values, state="translated"):
    return {
        "extractionState": "manual",
        "localizations": {lang: {"stringUnit": {"state": state, "value": value}} for lang, value in values.items()},
    }


class LexerTests(unittest.TestCase):
    def test_interpolation_becomes_placeholder_and_percent_is_escaped(self):
        lit = literals('let a = tr("「\\(name)」に \\(count) 件（100%）")\n')[0]
        self.assertEqual(lit.tr_key(), "「%@」に %@ 件（100%%）")
        self.assertTrue(lit.has_interpolation)

    def test_nested_literals_and_parentheses_inside_interpolation(self):
        found = literals('tr("この\\(isFolder ? tr("フォルダ") : f("(x)"))の履歴")\n')
        keys = sorted(lit.tr_key() for lit in found)
        self.assertIn("この%@の履歴", keys)
        self.assertIn("フォルダ", keys)
        self.assertIn("(x)", keys)

    def test_escapes_comments_and_raw_strings(self):
        source = '// "コメント"\n/* "囲み /* 入れ子 */ コメント" */\nlet r = #"\\d+ "引用""#\nlet s = "改行\\n\\"引用\\"\\u{3042}"\n'
        found = literals(source)
        self.assertEqual([lit.text for lit in found], ['\\d+ "引用"', '改行\n"引用"あ'])

    def test_multiline_literal_is_dedented(self):
        source = 'let s = """\n    一行目\n      二行目\n    """\n'
        self.assertEqual(literals(source)[0].text, "一行目\n  二行目")


class ScanTests(unittest.TestCase):
    def scan(self, source, allow_auto=True):
        errors = []
        found = cl.scan_source(os.path.join(cl.ROOT, "x.swift"), source, "T", errors, allow_auto)
        return found, errors

    def test_swiftui_literal_is_looked_up_by_swiftui(self):
        found, errors = self.scan('Text("コミット")\nButton("閉じる") { close() }\n.help("説明")\n')
        self.assertEqual(errors, [])
        self.assertEqual([(f.key, f.how) for f in found], [("コミット", "auto"), ("閉じる", "auto"), ("説明", "auto")])

    def test_untranslated_japanese_is_an_error(self):
        _, errors = self.scan('let a = "日本語のまま"\nText("件数 \\(n)")\nText("連結" + x)\nNSAlert().messageText = "確認"\n')
        self.assertEqual(len(errors), 4, errors)

    def test_swiftui_position_is_not_trusted_outside_the_app(self):
        _, errors = self.scan('Text("コミット")\n', allow_auto=False)
        self.assertEqual(len(errors), 1)

    def test_ignore_mark_and_english_literals(self):
        found, errors = self.scan('case a = "識別用" // l10n-ignore\nlet b = "English only"\n')
        self.assertEqual((found, errors), ([], []))

    def test_context_becomes_part_of_the_key(self):
        found, errors = self.scan('let a = tr("追加", context: "状態")\nlet b = tr("\\(n) 件", context: "数")\n')
        self.assertEqual(errors, [])
        self.assertEqual([f.key for f in found], ["追加||状態", "%@ 件||数"])
        _, errors = self.scan('let a = tr("追加", context: name)\n')
        self.assertTrue(any("文脈は補間の無い文字列 1 つ" in error for error in errors), errors)

    def test_tr_must_wrap_a_single_literal(self):
        _, errors = self.scan('tr("前" + "後")\n')
        self.assertTrue(any("tr( の中は文字列 1 つだけ" in error for error in errors), errors)
        self.assertTrue(any("訳を通っていない" in error for error in errors), errors)  # 「後」は訳を通らない


class FormatTests(unittest.TestCase):
    def test_placeholders(self):
        self.assertIsNone(cl.check_format("%@ / %@ 件", "%@ of %@", "tr"))
        self.assertIsNone(cl.check_format("%@ 件中 %@ 件目", "%2$@ of %1$@", "tr"))
        self.assertIsNone(cl.check_format("100%% 完了", "100%% done", "tr"))
        self.assertIsNotNone(cl.check_format("%@ 件", "items", "tr"))
        self.assertIsNotNone(cl.check_format("%@ と %@", "%1$@ and %1$@", "tr"))
        self.assertIsNotNone(cl.check_format("%@ と %@", "%1$@ and %@", "tr"))
        self.assertIsNotNone(cl.check_format("%@ 件", "%d items", "tr"))
        self.assertIsNotNone(cl.check_format("進捗", "50% done", "auto"))


class CatalogTests(unittest.TestCase):
    """一時フォルダを ROOT にして、表の確かめ方を試す。"""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.saved = (cl.ROOT, cl.SOURCES, cl.SWIFTUI_SOURCES, cl.INFO_PLISTS)
        cl.ROOT = self.dir
        cl.SOURCES = [("App/Sources", "App/Localizable.xcstrings")]
        cl.SWIFTUI_SOURCES = ("App/Sources",)
        cl.INFO_PLISTS = [("App/Info.plist", "App/InfoPlist.xcstrings")]
        os.makedirs(os.path.join(self.dir, "App/Sources"))
        self.write("App/Info.plist", PLIST)
        self.write("App/Sources/View.swift", 'Text("コミット")\nlet m = tr("\\(n) 件")\n')
        self.save("App/InfoPlist.xcstrings", {"NSLocalNetworkUsageDescription": entry({
            "en": "Used for Git servers on the same network.", "ja": "同じネットワークの Git のサーバーに使います。",
        })})

    def tearDown(self):
        cl.ROOT, cl.SOURCES, cl.SWIFTUI_SOURCES, cl.INFO_PLISTS = self.saved
        shutil.rmtree(self.dir)

    def write(self, rel, text):
        with open(os.path.join(self.dir, rel), "w", encoding="utf-8") as handle:
            handle.write(text)

    def save(self, rel, strings):
        cl.save_catalog(rel, {"sourceLanguage": "en", "strings": strings, "version": "1.0"})

    def load(self, rel):
        with open(os.path.join(self.dir, rel), encoding="utf-8") as handle:
            return json.load(handle)

    def run_main(self, *argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = cl.main(list(argv))
        return code, out.getvalue()

    def good_strings(self):
        return {
            "コミット": entry({"en": "Commit", "ja": "コミット"}),
            "%@ 件": entry({"en": "%@ items", "ja": "%@ 件"}),
        }

    def test_complete_catalog_passes(self):
        self.save("App/Localizable.xcstrings", self.good_strings())
        code, out = self.run_main()
        self.assertEqual(code, 0, out)
        self.assertIn("言語: en, ja", out)

    def test_missing_unused_and_untranslated_keys_fail(self):
        strings = self.good_strings()
        del strings["%@ 件"]
        strings["使っていない"] = entry({"en": "Unused", "ja": "使っていない"})
        strings["コミット"] = entry({"en": "コミット", "ja": "コミット"})
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("鍵が無い", out)
        self.assertIn("使われていない鍵", out)
        self.assertIn("鍵（日本語）のまま", out)

    def test_japanese_value_must_equal_the_key(self):
        strings = self.good_strings()
        strings["コミット"] = entry({"en": "Commit", "ja": "コミットする"})
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("日本語の値が鍵と違う", out)

    def test_add_missing_writes_an_entry_that_still_fails_until_translated(self):
        self.save("App/Localizable.xcstrings", {"コミット": entry({"en": "Commit", "ja": "コミット"})})
        code, _ = self.run_main("--add-missing")
        self.assertEqual(code, 1)
        added = self.load("App/Localizable.xcstrings")["strings"]["%@ 件"]
        self.assertEqual(added["localizations"]["ja"]["stringUnit"]["value"], "%@ 件")
        self.assertEqual(added["localizations"]["en"]["stringUnit"]["state"], "new")
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("en の訳が無い", out)

    def test_adding_a_language_requires_it_everywhere(self):
        self.save("App/Localizable.xcstrings", self.good_strings())
        code, _ = self.run_main("--add-language", "ko")
        self.assertEqual(code, 0)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("言語: en, ja, ko", out)
        self.assertIn("ko の訳が無い", out)
        self.assertIn("NSLocalNetworkUsageDescription の ko が無い", out)
        self.assertIn("CFBundleLocalizations を対応する言語（en, ja, ko）にする", out)
        self.write("App/Info.plist", PLIST.replace("\t\t<string>ja</string>\n", "\t\t<string>ja</string>\n\t\t<string>ko</string>\n"))

        strings = self.load("App/Localizable.xcstrings")["strings"]
        strings["コミット"]["localizations"]["ko"] = {"stringUnit": {"state": "translated", "value": "커밋"}}
        strings["%@ 件"]["localizations"]["ko"] = {"stringUnit": {"state": "translated", "value": "%@개"}}
        self.save("App/Localizable.xcstrings", strings)
        info = self.load("App/InfoPlist.xcstrings")["strings"]
        info["NSLocalNetworkUsageDescription"]["localizations"]["ko"] = {
            "stringUnit": {"state": "translated", "value": "같은 네트워크의 Git 서버에 사용합니다."}
        }
        self.save("App/InfoPlist.xcstrings", info)
        code, out = self.run_main()
        self.assertEqual(code, 0, out)

    def test_third_language_values_are_checked_like_english(self):
        strings = self.good_strings()
        strings["コミット"]["localizations"]["de"] = {"stringUnit": {"state": "translated", "value": "コミット"}}
        strings["%@ 件"]["localizations"]["de"] = {"stringUnit": {"state": "translated", "value": "Elemente"}}
        self.save("App/Localizable.xcstrings", strings)
        info = self.load("App/InfoPlist.xcstrings")["strings"]
        info["NSLocalNetworkUsageDescription"]["localizations"]["de"] = {
            "stringUnit": {"state": "translated", "value": "Für Git-Server im selben Netzwerk."}
        }
        self.save("App/InfoPlist.xcstrings", info)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("de の値にかながある", out)
        self.assertIn("de: %@ の数が合わない", out)

    def test_chinese_value_may_equal_a_kanji_only_key(self):
        """中国語では、漢字だけの鍵（作者など）と同じ文字が正しい訳になる。ドイツ語では鍵のままは訳の抜け。"""
        self.write("App/Sources/View.swift", 'Text("コミット")\nlet m = tr("\\(n) 件")\nText("作者")\n')
        strings = self.good_strings()
        strings["作者"] = entry({"en": "Author", "ja": "作者", "zh-Hans": "作者", "de": "作者"})
        for key, value in (("コミット", "提交"), ("%@ 件", "%@ 个")):
            strings[key]["localizations"]["zh-Hans"] = {"stringUnit": {"state": "translated", "value": value}}
        for key, value in (("コミット", "Commit"), ("%@ 件", "%@ Elemente")):
            strings[key]["localizations"]["de"] = {"stringUnit": {"state": "translated", "value": value}}
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("de の値が鍵（日本語）のまま", out)
        self.assertNotIn("zh-Hans の値が鍵（日本語）のまま", out)

    def test_plural_variations(self):
        self.write("App/Sources/View.swift", 'Text("コミット")\nlet m = tr("\\(count: n) 件")\n')
        plural = {
            "en": {"variations": {"plural": {
                "one": {"stringUnit": {"state": "translated", "value": "%lld item"}},
                "other": {"stringUnit": {"state": "translated", "value": "%lld items"}},
            }}},
            "ja": {"stringUnit": {"state": "translated", "value": "%lld 件"}},
        }
        strings = {"コミット": entry({"en": "Commit", "ja": "コミット"}),
                   "%lld 件": {"extractionState": "manual", "localizations": plural}}
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 0, out)

        plural["en"]["variations"]["plural"]["one"]["stringUnit"]["value"] = "%@ item"
        del plural["en"]["variations"]["plural"]["other"]
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("other が要る", out)
        self.assertIn("%@ と %lld の並びが鍵と違う", out)

    def test_plural_forms_follow_each_languages_cldr_rule(self):
        self.write("App/Sources/View.swift", 'Text("コミット")\nlet m = tr("\\(count: n) 件")\n')

        def forms(**values):
            return {"variations": {"plural": {
                name: {"stringUnit": {"state": "translated", "value": value}} for name, value in values.items()
            }}}

        localizations = {
            "en": forms(one="%lld item", other="%lld items"),
            "ja": {"stringUnit": {"state": "translated", "value": "%lld 件"}},
            "ru": forms(one="%lld объект", few="%lld объекта", many="%lld объектов", other="%lld объекта"),
            "fr": forms(one="%lld élément", many="%lld d’éléments", other="%lld éléments"),
            "ko": {"stringUnit": {"state": "translated", "value": "%lld개"}},
        }
        strings = {"コミット": entry({"en": "Commit", "ja": "コミット", "ru": "Коммит", "fr": "Commit", "ko": "커밋"}),
                   "%lld 件": {"extractionState": "manual", "localizations": localizations}}
        self.save("App/Localizable.xcstrings", strings)
        self.write("App/Info.plist", PLIST.replace("<string>ja</string>", "<string>ja</string><string>ru</string>"
                                                   "<string>fr</string><string>ko</string>"))
        self.save("App/InfoPlist.xcstrings", {"NSLocalNetworkUsageDescription": entry({
            "en": "Used for Git servers on the same network.", "ja": "同じネットワークの Git のサーバーに使います。",
            "ru": "Для серверов Git.", "fr": "Pour les serveurs Git.", "ko": "Git 서버에 사용합니다.",
        })})
        code, out = self.run_main()
        self.assertEqual(code, 0, out)

        # ロシア語に few・many が無い（英語と同じ one・other だけ）と落とす。
        localizations["ru"] = forms(one="%lld объект", other="%lld объекта")
        # フランス語を複数形に分けないと落とす（形が 2 つ以上ある言語）。
        localizations["fr"] = {"stringUnit": {"state": "translated", "value": "%lld éléments"}}
        # 韓国語に、韓国語には無い one の形があると落とす。
        localizations["ko"] = forms(one="%lld개", other="%lld개")
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("ru の複数形の形が CLDR の決まり（one・few・many・other）と違う", out)
        self.assertIn("fr の数の文は複数形（one・many・other）に分ける", out)
        self.assertIn("ko の複数形の形が CLDR の決まり（other）と違う", out)

    def test_count_text_must_have_a_single_argument(self):
        self.write("App/Sources/View.swift", 'Text("コミット")\nlet m = tr("\\(name) に \\(count: n) 件")\n')
        self.save("App/Localizable.xcstrings", {"コミット": entry({"en": "Commit", "ja": "コミット"}),
                                                "%@ に %lld 件": entry({"en": "%@: %lld", "ja": "%@ に %lld 件"})})
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("差し込む値をその数 1 つだけにする", out)

    def test_context_keys_and_roles(self):
        self.write("App/Sources/View.swift",
                   'Text("コミット")\nButton("追加") { add() }\nswitch s { case .added: return tr("追加", context: "状態") }\n')
        strings = {"コミット": entry({"en": "Commit", "ja": "コミット"}),
                   "追加": entry({"en": "Add", "ja": "追加"}),
                   "追加||状態": entry({"en": "Added", "ja": "追加"})}
        self.save("App/Localizable.xcstrings", strings)
        code, out = self.run_main()
        self.assertEqual(code, 0, out)

        # 同じ鍵を、ボタンと状態の名前の両方に使うと知らせる
        self.write("App/Sources/View.swift",
                   'Text("コミット")\nButton("追加") { add() }\nswitch s { case .added: return tr("追加") }\n')
        self.save("App/Localizable.xcstrings", {k: v for k, v in strings.items() if k != "追加||状態"})
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("操作", out)
        self.assertIn('tr("追加", context: "…")', out)

    def test_invalid_language_id_is_refused(self):
        code, out = self.run_main("--add-language", "korean")
        self.assertEqual(code, 1)
        self.assertIn("言語 ID の形ではない", out)

    def test_info_plist_value_must_match_english_and_region_must_be_english(self):
        self.save("App/Localizable.xcstrings", self.good_strings())
        self.write("App/Info.plist", PLIST.replace("<string>en</string>", "<string>ja</string>")
                   .replace("Used for Git servers", "Used for some servers"))
        code, out = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("CFBundleDevelopmentRegion を en にする", out)
        self.assertIn("英語の値と同じにする", out)


class AppIntentsTests(unittest.TestCase):
    """ショートカット App（App Intents）の 2 つの表（鍵は英語）の確かめ方。"""

    SOURCE = (
        'static let title: LocalizedStringResource = LocalizedStringResource("Get Status", table: "AppIntents")\n'
        'Summary("Open \\(\\.$window) for \\(\\.$target)", table: "AppIntents")\n'
        'phrases: ["Get status with \\(.applicationName)"],\n'
        'systemImageName: "macwindow"\n'
        '.commit: DisplayRepresentation(title: "Commit")\n'
    )

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.saved = cl.ROOT
        cl.ROOT = self.dir
        os.makedirs(os.path.join(self.dir, cl.APP_INTENTS_SOURCES))
        os.makedirs(os.path.join(self.dir, os.path.dirname(cl.APP_INTENTS_TABLE)))
        self.write(os.path.join(cl.APP_INTENTS_SOURCES, "Intents.swift"), self.SOURCE)

    def tearDown(self):
        cl.ROOT = self.saved
        shutil.rmtree(self.dir)

    def write(self, rel, text):
        with open(os.path.join(self.dir, rel), "w", encoding="utf-8") as handle:
            handle.write(text)

    def titles(self):
        return {
            "Get Status": entry({"en": "Get Status", "ja": "状態を取得"}),
            "Open ${window} for ${target}": entry({"en": "Open ${window} for ${target}", "ja": "${target} の ${window} を開く"}),
        }

    def phrases(self):
        key = "Get status with ${applicationName}"
        return {key: {"extractionState": "extracted_with_value", "localizations": {
            "en": {"stringSet": {"state": "new", "values": [key]}},
            "ja": {"stringSet": {"state": "translated", "values": ["${applicationName}で状態を取得"]}},
        }}}

    def check(self, titles=None, phrases=None, languages=("en", "ja")):
        if titles is not None:
            cl.save_catalog(cl.APP_INTENTS_TABLE, {"sourceLanguage": "en", "strings": titles, "version": "1.0"})
        if phrases is not None:
            cl.save_catalog(cl.APP_SHORTCUTS_TABLE, {"sourceLanguage": "en", "strings": phrases, "version": "1.0"})
        errors = []
        counts = cl.check_app_intents(errors, list(languages))
        return errors, counts

    def test_keys_are_collected_from_the_source(self):
        errors = []
        keys, phrases = cl.scan_app_intents(errors)
        self.assertEqual(errors, [])
        # 表の名前（"AppIntents"）、記号の名前、表を指定していない文（操作の名前）は鍵にしない。
        self.assertEqual(sorted(keys), ["Get Status", "Open ${window} for ${target}"])
        self.assertEqual(sorted(phrases), ["Get status with ${applicationName}"])

    def test_complete_tables_pass(self):
        errors, counts = self.check(self.titles(), self.phrases())
        self.assertEqual(errors, [])
        self.assertEqual(counts, {cl.APP_INTENTS_TABLE: 2, cl.APP_SHORTCUTS_TABLE: 1})

    def test_missing_tables_fail_when_the_source_has_keys(self):
        errors, _ = self.check()
        self.assertEqual(len(errors), 2)
        self.assertTrue(all("表が無い" in error for error in errors), errors)

    def test_missing_and_unused_keys_fail(self):
        titles = self.titles()
        del titles["Get Status"]
        titles["Old Title"] = entry({"en": "Old Title", "ja": "古い題"})
        errors, _ = self.check(titles, self.phrases())
        text = "\n".join(errors)
        self.assertIn("鍵が無い", text)
        self.assertIn("使われていない鍵: 'Old Title'", text)

    def test_every_language_needs_a_translated_value(self):
        errors, _ = self.check(self.titles(), self.phrases(), languages=("en", "ja", "de"))
        text = "\n".join(errors)
        self.assertIn("de の訳が無い", text)
        self.assertIn("de のフレーズが無い", text)
        titles = self.titles()
        titles["Get Status"]["localizations"]["ja"]["stringUnit"]["state"] = "new"
        errors, _ = self.check(titles, self.phrases())
        self.assertIn("ja の状態が translated ではない", "\n".join(errors))

    def test_english_value_must_equal_the_key_and_others_must_not_be_japanese(self):
        titles = self.titles()
        titles["Get Status"] = entry({"en": "Get the Status", "ja": "状態を取得", "de": "状態を取得"})
        errors, _ = self.check(titles, self.phrases(), languages=("en", "ja"))
        text = "\n".join(errors)
        self.assertIn("英語の値を鍵と同じにする", text)
        self.assertIn("対応していない言語 de", text)

    def test_parameter_tokens_must_match_the_key(self):
        titles = self.titles()
        titles["Open ${window} for ${target}"] = entry({"en": "Open ${window} for ${target}", "ja": "${target} を開く"})
        errors, _ = self.check(titles, self.phrases())
        self.assertIn("ja の ${名前} が鍵と違う", "\n".join(errors))

    def test_every_phrase_needs_the_application_name_once(self):
        phrases = self.phrases()
        key = "Get status with ${applicationName}"
        phrases[key]["localizations"]["ja"]["stringSet"]["values"] = ["状態を取得", "${applicationName}で状態を取得"]
        errors, _ = self.check(self.titles(), phrases)
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("ja の ${名前} が鍵と違う", errors[0])
        # 英語の 2 つ目からは、鍵と違う言い回しでよい。
        phrases = self.phrases()
        phrases[key]["localizations"]["en"]["stringSet"]["values"].append("Show status in ${applicationName}")
        errors, _ = self.check(self.titles(), phrases)
        self.assertEqual(errors, [])

    def test_other_interpolations_are_refused(self):
        self.write(
            os.path.join(cl.APP_INTENTS_SOURCES, "Intents.swift"),
            'LocalizedStringResource("Status of \\(name)", table: "AppIntents")\n',
        )
        errors = []
        cl.scan_app_intents(errors)
        self.assertEqual(len(errors), 1)
        self.assertIn("差し込めるのは", errors[0])

    def test_add_language_adds_empty_values_in_both_shapes(self):
        self.check(self.titles(), self.phrases())
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(cl.add_language("ko"), 0)
        titles = cl.load_catalog(cl.APP_INTENTS_TABLE)["strings"]
        phrases = cl.load_catalog(cl.APP_SHORTCUTS_TABLE)["strings"]
        self.assertEqual(titles["Get Status"]["localizations"]["ko"], {"stringUnit": {"state": "new", "value": ""}})
        self.assertEqual(
            phrases["Get status with ${applicationName}"]["localizations"]["ko"], {"stringSet": {"state": "new", "values": []}}
        )
        errors, _ = self.check(languages=("en", "ja", "ko"))
        self.assertEqual(len(errors), 3, errors)


class ServicesMenuTests(unittest.TestCase):
    """Finder の「サービス」の名前（Info.plist の NSServices と ServicesMenu.xcstrings。鍵は英語）の確かめ方。"""

    SERVICE = """\t\t<dict>
\t\t\t<key>NSMenuItem</key>
\t\t\t<dict>
\t\t\t\t<key>default</key>
\t\t\t\t<string>{title}</string>
\t\t\t</dict>
\t\t\t<key>NSMessage</key>
\t\t\t<string>openInTerrapin</string>
{context}\t\t</dict>
"""
    CONTEXT = "\t\t\t<key>NSRequiredContext</key>\n\t\t\t<dict/>\n"

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.saved = cl.ROOT
        cl.ROOT = self.dir
        os.makedirs(os.path.join(self.dir, os.path.dirname(cl.SERVICES_PLIST)))
        self.write_plist(("Open Commit in Terrapin", True))

    def tearDown(self):
        cl.ROOT = self.saved
        shutil.rmtree(self.dir)

    def write_plist(self, *services):
        body = "".join(
            self.SERVICE.format(title=title, context=self.CONTEXT if has_context else "") for title, has_context in services
        )
        text = PLIST.replace("</dict>\n</plist>", f"\t<key>NSServices</key>\n\t<array>\n{body}\t</array>\n</dict>\n</plist>")
        with open(os.path.join(self.dir, cl.SERVICES_PLIST), "w", encoding="utf-8") as handle:
            handle.write(text)

    def titles(self):
        return {"Open Commit in Terrapin": entry({"en": "Open Commit in Terrapin", "ja": "Terrapin で Commit を開く"})}

    def check(self, strings=None, languages=("en", "ja")):
        if strings is not None:
            cl.save_catalog(cl.SERVICES_MENU_TABLE, {"sourceLanguage": "en", "strings": strings, "version": "1.0"})
        errors = []
        count = cl.check_services_menu(errors, list(languages))
        return errors, count

    def test_complete_table_passes(self):
        errors, count = self.check(self.titles())
        self.assertEqual(errors, [])
        self.assertEqual(count, 1)

    def test_missing_table_fails(self):
        errors, count = self.check()
        self.assertIsNone(count)
        self.assertEqual(len(errors), 1)
        self.assertIn("表が無い", errors[0])

    def test_missing_unused_and_untranslated_names_fail(self):
        self.write_plist(("Open Commit in Terrapin", True), ("Open Log in Terrapin", True))
        titles = self.titles()
        titles["Open Blame in Terrapin"] = entry({"en": "Open Blame in Terrapin", "ja": "Terrapin で Blame を開く"})
        errors, _ = self.check(titles, languages=("en", "ja", "de"))
        text = "\n".join(errors)
        self.assertIn("鍵が無い", text)
        self.assertIn("使われていない鍵: 'Open Blame in Terrapin'", text)
        self.assertIn("de の訳が無い", text)

    def test_english_value_must_equal_the_key_and_others_must_not_be_japanese(self):
        values = {"en": "Commit in Terrapin", "ja": "Terrapin で Commit を開く", "de": "Commit を開く"}
        errors, _ = self.check({"Open Commit in Terrapin": entry(values)}, languages=("en", "ja", "de"))
        text = "\n".join(errors)
        self.assertIn("英語の値を鍵と同じにする", text)
        self.assertIn("de の値にかながある", text)

    def test_declaration_needs_the_required_context(self):
        self.write_plist(("Open Commit in Terrapin", False))
        errors, _ = self.check(self.titles())
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("NSRequiredContext が無い", errors[0])

    def test_slash_is_refused(self):
        self.write_plist(("Terrapin/Commit", True))
        errors, _ = self.check({"Terrapin/Commit": entry({"en": "Terrapin/Commit", "ja": "Terrapin/Commit を開く"})})
        self.assertEqual(len(errors), 1, errors)
        self.assertIn("/ は使わない", errors[0])


class RepositoryTests(unittest.TestCase):
    def test_this_repository_passes(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = cl.main([])
        self.assertEqual(code, 0, out.getvalue()[-3000:])


if __name__ == "__main__":
    unittest.main()
