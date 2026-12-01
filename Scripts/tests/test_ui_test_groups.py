"""画面操作のテストの組分け（Scripts/ui-test-groups.py・Scripts/ui-test-groups.txt・.github/workflows/ci.yml）の試験。

確かめること: UITests のすべてのテストクラスが、ちょうど 1 つの組（か、画面一覧のジョブ）で動く。
テストクラスを足す・名前を変える・組分けを書き換えるときに、どこでも動かないクラスができたら、ここで分かる。
Mac も PyYAML も要らない（ci.yml は文字として読む）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import importlib.util
import os
import re
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPT = os.path.join(REPO, "Scripts", "ui-test-groups.py")
CI = os.path.join(REPO, ".github", "workflows", "ci.yml")
UITESTS = os.path.join(REPO, "UITests")

spec = importlib.util.spec_from_file_location("ui_test_groups", SCRIPT)
groups = importlib.util.module_from_spec(spec)
spec.loader.exec_module(groups)

SELECTOR = re.compile(r"-(only|skip)-testing:TerrapinUITests/(\w+)(?:/(\w+))?")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def code(text):
    """コメントだけの行を除いた文字。"""
    return "\n".join(line for line in text.split("\n") if not line.lstrip().startswith("#"))


def job(text, name):
    """ci.yml のジョブ 1 つ分の文字（コメントだけの行は除く）。"""
    body = code(text)
    start = body.index("\n  %s:\n" % name)
    following = re.search(r"\n  [\w-]+:\n", body[start + 1:])
    return body[start:start + 1 + following.start()] if following else body[start:]


def selected(arguments, classes):
    """xcodebuild の選び方: -only-testing があればそれだけ、無ければ全部。そこから -skip-testing を除く。"""
    only = [a.split("/", 1)[1] for a in arguments if a.startswith("-only-testing:")]
    skip = [a.split("/", 1)[1] for a in arguments if a.startswith("-skip-testing:")]
    chosen = set(only) if only else set(classes)
    return chosen - set(skip)


class RealGroupingTests(unittest.TestCase):
    """いまのソースと、いまの組分け。"""

    def setUp(self):
        self.order, self.members, self.classes, self.gallery = groups.resolve()

    def test_every_class_runs_in_exactly_one_group(self):
        runs = {name: [] for name in self.classes}
        for group in self.order:
            arguments = groups.arguments(group)
            self.assertTrue(arguments, "組 %s の引数が空（空だと全部のテストが動く）" % group)
            for name in selected(arguments, self.classes):
                self.assertIn(name, runs, "組 %s が、UITests に無いクラス %s を名指ししている" % (group, name))
                runs[name].append(group)
        for name, where in sorted(runs.items()):
            if name in self.gallery:
                self.assertEqual(where, [], "画面一覧の %s が組 %s でも動く" % (name, where))
            else:
                self.assertEqual(len(where), 1, "%s が動く組: %s（ちょうど 1 つでなければならない）" % (name, where or "なし"))

    def test_only_the_last_group_takes_the_rest(self):
        for group in self.order[:-1]:
            arguments = groups.arguments(group)
            self.assertTrue(all(a.startswith("-only-testing:") for a in arguments), group)
        last = groups.arguments(self.order[-1])
        # 最後の組は -only-testing を使わない（使うと、組分けに書いていない新しいクラスが動かなくなる）。
        self.assertTrue(all(a.startswith("-skip-testing:") for a in last))

    def test_test_counts_add_up_to_the_sources(self):
        # ソースの「func test…()」を、組分けとは別の数え方で数える。
        total = 0
        for name in os.listdir(UITESTS):
            if name.endswith(".swift"):
                total += len(re.findall(r"^\s*func test\w*\(\)", read(os.path.join(UITESTS, name)), flags=re.M))
        in_groups = sum(len(self.classes[n]) for names in self.members.values() for n in names)
        in_gallery = sum(len(self.classes[n]) for n in self.gallery)
        self.assertGreater(in_groups, 0)
        self.assertEqual(in_groups + in_gallery, total)

    def test_every_class_declaration_is_known(self):
        # 行頭の「class 名前: 親」を別の正規表現で拾い、テストの土台を継ぐものが全部、組か画面一覧に入っていること。
        bases = {"XCTestCase", "TerrapinUITestCase", "GalleryUITestCase"}
        for name in sorted(os.listdir(UITESTS)):
            if not name.endswith(".swift"):
                continue
            for declared, parent in re.findall(r"^(?:final\s+)?class\s+(\w+)\s*:\s*(\w+)", read(os.path.join(UITESTS, name)), flags=re.M):
                if parent in bases and declared not in bases:
                    self.assertIn(declared, self.classes, "%s（%s）がテストクラスとして数えられていない" % (declared, name))

    def test_groups_are_not_lopsided(self):
        # 1 組に偏ると、分けた意味が無くなる（本数で見る。時間は timings で見直す）。
        counts = [sum(len(self.classes[n]) for n in self.members[g]) for g in self.order]
        self.assertLess(max(counts), 0.6 * sum(counts), counts)


class WorkflowTests(unittest.TestCase):
    """ci.yml と組分けの突き合わせ。"""

    def setUp(self):
        self.text = read(CI)
        self.order, self.members, self.classes, self.gallery = groups.resolve()
        self.ui_tests = job(self.text, "ui-tests")

    def test_matrix_lists_exactly_the_groups(self):
        matrix = re.search(r"\n        group: \[([^\]]*)\]\n", self.ui_tests)
        self.assertIsNotNone(matrix, "ui-tests の matrix の group が見つからない")
        listed = [word.strip().strip('"') for word in matrix.group(1).split(",")]
        self.assertEqual(listed, self.order)

    def test_each_group_runs_its_own_arguments(self):
        self.assertIn('python3 -I Scripts/ui-test-groups.py args "$UI_TEST_GROUP"', self.ui_tests)
        self.assertIn("UI_TEST_GROUP: ${{ matrix.group }}", self.ui_tests)
        self.assertIn("./Scripts/ui-test.sh $arguments", self.ui_tests)
        # 組のジョブに、クラスを直接書かない（書くと、組分けのファイルと二重になる）。
        self.assertEqual(SELECTOR.findall(self.ui_tests), [])

    def test_groups_are_required_and_independent(self):
        self.assertIn("\n      fail-fast: false\n", self.ui_tests)
        self.assertNotIn("continue-on-error", self.ui_tests)
        self.assertIn("\n    if: github.event_name == 'pull_request'\n", self.ui_tests)

    def test_artifacts_are_named_per_group(self):
        self.assertIn("name: ui-tests-${{ matrix.group }}", self.ui_tests)
        names = re.findall(r"\n          name: (\S+)\n", code(self.text))
        self.assertEqual(len(names), len(set(names)), names)

    def test_lfs_server_runs_where_the_lock_tests_run(self):
        self.assertIn("LFSLockUITests", self.classes)
        self.assertIn("Scripts/test-git-lfs-server.py", self.ui_tests)
        self.assertIn("TEST_RUNNER_TERRAPIN_UITEST_LFS_SERVER:", self.ui_tests)

    def test_http_server_runs_where_the_authentication_tests_run(self):
        # 認証の画面テストのサーバーも、LFS のサーバーと同じく、どの組にも立てる（Issue #98）。
        self.assertIn("AuthenticationUITests", self.classes)
        start = self.ui_tests.index("./Scripts/start-http-test-server.sh build/http-test-server")
        tests = self.ui_tests.index("./Scripts/ui-test.sh $arguments")
        self.assertLess(start, tests)
        self.assertIn(
            "TEST_RUNNER_TERRAPIN_UITEST_HTTP_SERVER: ${{ github.workspace }}/build/http-test-server", self.ui_tests
        )
        # 画面テストのあとにも、許可を求める窓が出ていないかを確かめ、サーバーを止める。
        check = self.ui_tests.index("./Scripts/check-system-dialogs.sh build/http-test-server/dialogs after-ui-tests")
        self.assertLess(tests, check)
        self.assertIn("./Scripts/start-http-test-server.sh --stop", self.ui_tests)

    def test_app_job_builds_for_the_finder_check_without_running_ui_tests(self):
        app = job(self.text, "app")
        build = app.index("./Scripts/ui-test.sh --build-only")
        finder = app.index("./Scripts/finder-ui-test.sh")
        self.assertLess(build, finder)
        self.assertEqual(app.count("./Scripts/ui-test.sh"), 1)

    def test_gallery_classes_run_in_the_gallery_jobs(self):
        outside = code(self.text).replace(self.ui_tests, "")
        selectors = SELECTOR.findall(outside)
        for kind, name, _ in selectors:
            self.assertEqual(kind, "only", "組のジョブのほかで -skip-testing を使っている: %s" % name)
            self.assertIn(name, self.gallery, "ci.yml が名指しする %s は、画面一覧のクラスではない（か、もう無い）" % name)
        for name in sorted(self.gallery):
            whole = [s for s in selectors if s[1] == name and not s[2]]
            methods = [s[2] for s in selectors if s[1] == name and s[2]]
            if methods:
                # テスト 1 本ずつで分けているクラス（9 言語の画面一覧）: 全部のテストが、ちょうど 1 回ずつ。
                self.assertEqual(whole, [], name)
                self.assertEqual(sorted(methods), sorted(self.classes[name]), name)
            else:
                self.assertEqual(len(whole), 1, "画面一覧の %s が ci.yml で動く回数: %d" % (name, len(whole)))


class Tree:
    """架空の UITests と組分けのファイル。"""

    def __init__(self, sources, grouping):
        self.folder = tempfile.TemporaryDirectory()
        self.uitests = os.path.join(self.folder.name, "UITests")
        os.makedirs(self.uitests)
        for name, text in sources.items():
            with open(os.path.join(self.uitests, name), "w", encoding="utf-8") as f:
                f.write(text)
        self.grouping = os.path.join(self.folder.name, "groups.txt")
        with open(self.grouping, "w", encoding="utf-8") as f:
            f.write(grouping)

    def arguments(self, group):
        return groups.arguments(group, self.uitests, self.grouping)

    def resolve(self):
        return groups.resolve(self.uitests, self.grouping)

    def close(self):
        self.folder.cleanup()


SUPPORT = """
import XCTest
class TerrapinUITestCase: XCTestCase {
    func launch() {}
}
extension TerrapinUITestCase {
    func testHelperLookingName(_ value: Int) {}
}
class GalleryUITestCase: TerrapinUITestCase {
}
"""


def test_class(name, parent="TerrapinUITestCase", tests=("testOne",), prefix="final "):
    body = "".join("    func %s() throws {\n    }\n" % t for t in tests)
    return "%sclass %s: %s {\n%s}\n" % (prefix, name, parent, body)


SOURCES = {
    "Support.swift": SUPPORT,
    "CartUITests.swift": test_class("CartUITests", tests=("testAdd", "testRemove")),
    "PaymentUITests.swift": test_class("PaymentUITests") + test_class("PaymentEnglishUITests"),
    "PlainUITests.swift": test_class("PlainUITests", parent="XCTestCase"),
    "ScreenshotGalleryUITests.swift": test_class("ScreenshotGalleryUITests", parent="GalleryUITestCase"),
}
GROUPING = "# 見本\n1 CartUITests\n2 PaymentUITests  # 後ろの注記\n\n3 *\n"


class SyntheticTests(unittest.TestCase):
    def tree(self, sources=None, grouping=GROUPING):
        tree = Tree(SOURCES if sources is None else sources, grouping)
        self.addCleanup(tree.close)
        return tree

    def test_named_groups_and_the_rest(self):
        tree = self.tree()
        self.assertEqual(tree.arguments("1"), ["-only-testing:TerrapinUITests/CartUITests"])
        self.assertEqual(tree.arguments("2"), ["-only-testing:TerrapinUITests/PaymentUITests"])
        self.assertEqual(tree.arguments("3"), [
            "-skip-testing:TerrapinUITests/ScreenshotGalleryUITests",
            "-skip-testing:TerrapinUITests/CartUITests",
            "-skip-testing:TerrapinUITests/PaymentUITests",
        ])
        order, members, classes, gallery = tree.resolve()
        self.assertEqual(members["3"], ["PaymentEnglishUITests", "PlainUITests"])
        self.assertEqual(gallery, {"ScreenshotGalleryUITests"})
        self.assertEqual(classes["CartUITests"], ["testAdd", "testRemove"])
        # 土台（テストを持たない）と、引数のある test… は数えない。
        self.assertNotIn("TerrapinUITestCase", classes)
        self.assertNotIn("GalleryUITestCase", classes)

    def test_new_class_runs_in_the_last_group_without_any_edit(self):
        sources = dict(SOURCES)
        sources["RefundUITests.swift"] = test_class("RefundUITests")
        tree = self.tree(sources)
        _, members, classes, _ = tree.resolve()
        self.assertIn("RefundUITests", members["3"])
        chosen = selected(tree.arguments("3"), classes)
        self.assertIn("RefundUITests", chosen)
        self.assertNotIn("RefundUITests", selected(tree.arguments("1"), classes))

    def test_new_gallery_class_is_kept_out_of_the_groups(self):
        sources = dict(SOURCES)
        sources["More.swift"] = test_class("ScreenshotGalleryMoreUITests", parent="GalleryUITestCase")
        tree = self.tree(sources)
        self.assertIn("-skip-testing:TerrapinUITests/ScreenshotGalleryMoreUITests", tree.arguments("3"))

    def test_inherited_tests_make_a_subclass_runnable(self):
        sources = dict(SOURCES)
        sources["Shared.swift"] = (test_class("SharedFlowUITests", tests=("testFlow",), prefix="")
                                   + "final class SharedFlowEnglishUITests: SharedFlowUITests {\n}\n")
        _, members, classes, _ = self.tree(sources).resolve()
        self.assertEqual(classes["SharedFlowEnglishUITests"], ["testFlow"])
        self.assertIn("SharedFlowEnglishUITests", members["3"])

    def test_tests_in_an_extension_are_counted(self):
        sources = dict(SOURCES)
        sources["Extra.swift"] = "extension CartUITests {\n    func testExtra() {\n    }\n}\n"
        _, _, classes, _ = self.tree(sources).resolve()
        self.assertEqual(classes["CartUITests"], ["testAdd", "testRemove", "testExtra"])

    def assert_error(self, fragment, sources=None, grouping=GROUPING, group="3"):
        tree = self.tree(sources, grouping)
        with self.assertRaises(groups.GroupError) as caught:
            tree.arguments(group)
        self.assertIn(fragment, str(caught.exception))

    def test_renamed_or_removed_class_is_an_error(self):
        sources = dict(SOURCES)
        del sources["CartUITests.swift"]
        self.assert_error("CartUITests（組 1）は UITests に無い", sources, group="2")

    def test_class_in_two_groups_is_an_error(self):
        self.assert_error("CartUITests が 2 回", grouping="1 CartUITests\n2 CartUITests\n3 *\n")

    def test_missing_rest_group_is_an_error(self):
        self.assert_error("「残り全部」の組", grouping="1 CartUITests\n2 PaymentUITests\n")

    def test_rest_group_must_be_last(self):
        self.assert_error("最後の行に書く", grouping="1 CartUITests\n3 *\n2 PaymentUITests\n")

    def test_rest_group_cannot_also_name_classes(self):
        self.assert_error("名指しで入れない", grouping="1 CartUITests\n3 PaymentUITests\n3 *\n")

    def test_gallery_class_in_a_group_is_an_error(self):
        self.assert_error("画面一覧のクラス", grouping="1 ScreenshotGalleryUITests\n3 *\n")

    def test_group_without_classes_is_an_error(self):
        # 残りの組に入るクラスが 1 つも無いと、引数が -skip-testing だけになり、何も動かない。
        self.assert_error("クラスが 1 つも無い組",
                          grouping="1 CartUITests\n1 PaymentUITests\n1 PaymentEnglishUITests\n1 PlainUITests\n3 *\n")

    def test_unknown_group_is_an_error(self):
        self.assert_error("組 9 は無い", group="9")

    def test_malformed_line_is_an_error(self):
        self.assert_error("2 語で書く", grouping="1 CartUITests extra\n3 *\n")


class TimingTests(unittest.TestCase):
    LOG = """
Test Case '-[TerrapinUITests.CartUITests testAdd]' passed (10.500 seconds).
2026-12-01T00:00:00Z Test Case '-[TerrapinUITests.CartUITests testRemove]' failed (4.500 seconds).
Test Case '-[TerrapinUITests.PaymentUITests testOne]' skipped (1.000 seconds).
Test Case '-[OtherTests.CartTests testOne]' passed (99.000 seconds).
"""

    def test_seconds_are_summed_per_class(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "uitest.log")
            with open(path, "w", encoding="utf-8") as f:
                f.write(self.LOG)
            seconds, counts = groups.read_timings([path])
        self.assertEqual(seconds, {"CartUITests": 15.0, "PaymentUITests": 1.0})
        self.assertEqual(counts, {"CartUITests": 2, "PaymentUITests": 1})

    def test_balance_puts_long_classes_apart(self):
        names, totals = groups.balance({"A": 50.0, "B": 40.0, "C": 30.0, "D": 20.0}, 2)
        self.assertEqual(names, [["A", "D"], ["B", "C"]])
        self.assertEqual(totals, [70.0, 70.0])


if __name__ == "__main__":
    unittest.main()
