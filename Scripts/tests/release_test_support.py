"""リリースの道具の試験が共通で使う部品（スクリプトの読み込みと、架空の CHANGELOG.md）。"""
import importlib
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPTS = os.path.join(REPO, "Scripts")


def load(file_name):
    """Scripts/ のスクリプト（名前にハイフンがあるもの）をモジュールとして読む。"""
    if SCRIPTS not in sys.path:
        sys.path.insert(0, SCRIPTS)
    name = os.path.splitext(file_name)[0].replace("-", "_")
    if "-" not in file_name:
        # スクリプトが import するものと同じモジュールを返す（例外のクラスを同じものにするため）。
        return importlib.import_module(name)
    spec = importlib.util.spec_from_file_location(name, os.path.join(SCRIPTS, file_name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def changelog(en_sections, ja_sections):
    """架空の CHANGELOG.md。節は（見出し, 本文）の並び。"""
    def part(sections):
        return "".join(f"{heading}\n\n{body}\n\n" if body else f"{heading}\n\n" for heading, body in sections)
    return ("# Changelog\n\n[日本語](#変更履歴)\n\nIntro.\n\n" + part(en_sections) + "---\n\n"
            "# 変更履歴\n\n[English](#changelog)\n\n前書き。\n\n" + part(ja_sections)).rstrip("\n") + "\n"


UNRELEASED_010 = changelog(
    [("## 0.1.0 (unreleased)", "The first version.\n\n### Features\n- Status badges for sample-shop.")],
    [("## 0.1.0（未公開）", "最初のバージョンです。\n\n### できること\n- sample-shop の状態のバッジ。")],
)
RELEASED_010 = changelog(
    [("## 0.1.0 (2026-12-01)", "The first version.\n\n### Features\n- Status badges for sample-shop.")],
    [("## 0.1.0（2026-12-01）", "最初のバージョンです。\n\n### できること\n- sample-shop の状態のバッジ。")],
)
