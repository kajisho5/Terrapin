"""Tests for design-system/build.py (standard library only).

    python3 -m unittest discover -s design-system -p 'test_*.py'
"""

import importlib.util
import json
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)

import build  # noqa: E402


def load_badge_pixels():
    spec = importlib.util.spec_from_file_location("badge_pixels", os.path.join(ROOT, "Scripts", "badge-pixels.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SourcesTests(unittest.TestCase):
    def setUp(self):
        self.tokens = build.load()

    def test_every_token_has_a_source_that_still_matches(self):
        self.assertEqual(build.check_sources(self.tokens), [])

    def test_swift_names_exist_in_the_app(self):
        self.assertEqual(build.check_swift_names(self.tokens), [])

    def test_check_catches_a_moved_value(self):
        tokens = json.loads(json.dumps(self.tokens))
        tokens["color"]["status"]["modified"]["value"] = "#F08A25"
        problems = build.check_sources(tokens)
        self.assertEqual(len(problems), 1)
        self.assertIn("color.status.modified", problems[0])

    def test_check_catches_missing_text(self):
        tokens = json.loads(json.dumps(self.tokens))
        tokens["color"]["site"]["bg"]["dark"]["source"]["find"] = "--bg: #000000"
        self.assertTrue(any("color.site.bg.dark" in p for p in build.check_sources(tokens)))


class GeneratedTests(unittest.TestCase):
    def test_generated_files_are_up_to_date(self):
        for path, content in build.outputs(build.load()).items():
            with open(path, encoding="utf-8") as handle:
                self.assertEqual(handle.read(), content, f"{os.path.relpath(path, ROOT)} is stale; run python3 design-system/build.py")

    def test_every_generated_block_is_filled(self):
        parts = build.blocks(build.load(), "")
        for path in (build.README, build.INDEX):
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            for match in build.BLOCK.finditer(text):
                self.assertIn(match.group(2), parts)
                self.assertTrue(match.group(3).strip(), f"empty block {match.group(2)} in {path}")

    def test_css_has_both_appearances(self):
        css = build.build_css(build.load())
        self.assertIn(":root[data-theme=\"light\"]", css)
        self.assertIn("@media (prefers-color-scheme: light)", css)
        light = css.split(":root[data-theme=\"light\"]")[1]
        self.assertIn("--tp-site-bg: #F2ECDF;", light)
        self.assertIn("--tp-site-bg: #1C1D21;", css.split(":root[data-theme=\"dark\"]")[1])

    def test_site_colours_match_site_css(self):
        """Every site colour token is the same value as the variable in site.css, in both appearances."""
        with open(os.path.join(ROOT, "site", "src", "styles", "site.css"), encoding="utf-8") as handle:
            css = handle.read()
        dark_block = css.split(":root[data-theme=\"light\"]")[0]
        light_block = css.split(":root[data-theme=\"light\"]")[1].split("}")[0]
        names = {"plate-dim": "dim", "plate-lit": "lit"}
        for name, node in build.load()["color"]["site"].items():
            var = names.get(name, name)
            for mode, block in (("dark", dark_block), ("light", light_block)):
                m = re.search(r"--" + re.escape(var) + r":\s*([^;]+);", block)
                if mode == "light" and m is None:
                    m = re.search(r"--" + re.escape(var) + r":\s*([^;]+);", dark_block)  # same in both
                self.assertIsNotNone(m, f"--{var} not in site.css")
                self.assertEqual(m.group(1).strip().upper(), node[mode]["value"].upper(), f"{name} {mode}")

    def test_contrast_matches_published_values(self):
        """The site's design document reports these ratios; the formula must agree."""
        self.assertAlmostEqual(build.contrast("#F2ECDF", "#1C1D21"), 14.30, places=2)
        self.assertAlmostEqual(build.contrast("#B4AEA2", "#1C1D21"), 7.63, places=2)
        self.assertAlmostEqual(build.contrast("#25262B", "#F7CB46"), 9.77, places=2)
        self.assertAlmostEqual(build.contrast("#F7CB46", "#F2ECDF"), 1.31, places=2)

    def test_app_head_is_the_brand_yellow_and_the_lanes_avoid_it(self):
        """The app's HEAD label uses the brand yellow and sumi; the brown lane that replaced yellow reads in both appearances."""
        color = build.load()["color"]
        self.assertEqual(color["log"]["head"]["value"], color["brand"]["head"]["value"])
        self.assertEqual(color["log"]["on-head"]["value"], color["brand"]["sumi"]["value"])
        self.assertGreaterEqual(build.contrast(color["log"]["lane-brown"]["light"]["value"], "#FFFFFF"), 3.0)
        self.assertGreaterEqual(build.contrast(color["log"]["lane-brown"]["dark"]["value"], "#1E1E1E"), 3.0)
        with open(os.path.join(ROOT, "App", "Sources", "UI", "Log", "LogRowViews.swift"), encoding="utf-8") as handle:
            self.assertNotIn("systemYellow", handle.read())


class BadgeImageTests(unittest.TestCase):
    def test_badge_images_use_the_token_colours(self):
        pixels = load_badge_pixels()
        status = build.load()["color"]["status"]
        for state in build.STATES:
            r, g, b = pixels.badge_color(state)
            self.assertEqual(f"#{r:02X}{g:02X}{b:02X}", status[state]["value"], state)


class PageTests(unittest.TestCase):
    def setUp(self):
        with open(build.INDEX, encoding="utf-8") as handle:
            self.page = handle.read()

    def test_page_loads_nothing_from_outside(self):
        without_text = re.sub(r"<!--.*?-->", "", self.page, flags=re.S)
        self.assertNotRegex(without_text, r"(src|href)=\"(https?:)?//")
        self.assertNotRegex(without_text, r"url\((['\"]?)(https?:)?//")
        self.assertNotIn("@import", without_text)
        self.assertNotRegex(without_text, r"<link[^>]+rel=\"stylesheet\"")

    def test_page_inlines_tokens_css(self):
        with open(build.CSS_OUT, encoding="utf-8") as handle:
            css = handle.read()
        self.assertIn("<style id=\"tokens\">\n" + css + "</style>", self.page)

    def test_every_variable_used_is_defined(self):
        defined = set(re.findall(r"(--tp-[\w-]+):", self.page))
        used = set(re.findall(r"var\((--tp-[\w-]+)\)", self.page))
        self.assertEqual(used - defined, set())

    def test_no_forbidden_word(self):
        for path in (build.INDEX, build.README):
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            # 「版」 is not used; the README mentions the rule itself inside 「」.
            text = text.replace("「版」", "")
            self.assertNotIn("版", text, path)


if __name__ == "__main__":
    unittest.main()
