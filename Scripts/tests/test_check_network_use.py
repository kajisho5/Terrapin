"""Scripts/check-network-use.py の試験。ネットワークも Mac も要らない（置くコードは架空の見本）。

実行: python3 -m unittest discover -s Scripts/tests -v   （リポジトリの最上位で）
"""
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
SCRIPT = os.path.join(REPO, "Scripts", "check-network-use.py")

spec = importlib.util.spec_from_file_location("check_network_use", SCRIPT)
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)

UPDATE_NOTIFIER = "App/Sources/UpdateNotifier.swift"
CLEAN_NOTIFIER = """
import Foundation
private struct Transport {
    private static let session = URLSession(configuration: .ephemeral)
    func send(_ url: URL) { var request = URLRequest(url: url); _ = request }
}
"""


class Tree:
    """一時フォルダに、見本のリポジトリ（Swift のファイルなど）を作る。"""

    def __init__(self, test):
        self.directory = tempfile.TemporaryDirectory()
        test.addCleanup(self.directory.cleanup)
        self.root = self.directory.name
        self.add(UPDATE_NOTIFIER, CLEAN_NOTIFIER)

    def add(self, relative, text):
        path = os.path.join(self.root, *relative.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)

    def run(self):
        messages, _ = checker.run(self.root)
        return messages


class NetworkUseTests(unittest.TestCase):
    def test_clean_tree_passes(self):
        tree = Tree(self)
        tree.add("App/Sources/Other.swift", "import AppKit\nfunc open() {}\n")
        self.assertEqual(tree.run(), [])

    def test_real_repository_passes(self):
        messages, count = checker.run(REPO)
        self.assertEqual(messages, [])
        self.assertGreater(count, 100)

    def test_command_line_exit_codes(self):
        tree = Tree(self)
        ok = subprocess.run([sys.executable, "-I", SCRIPT, "--root", tree.root], capture_output=True, text=True)
        self.assertEqual(ok.returncode, 0, ok.stdout + ok.stderr)
        tree.add("App/Sources/Bad.swift", "let s = URLSession.shared\n")
        bad = subprocess.run([sys.executable, "-I", SCRIPT, "--root", tree.root], capture_output=True, text=True)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("App/Sources/Bad.swift:1:", bad.stdout)
        empty = tempfile.TemporaryDirectory()
        self.addCleanup(empty.cleanup)
        none = subprocess.run([sys.executable, "-I", SCRIPT, "--root", empty.name], capture_output=True, text=True)
        self.assertEqual(none.returncode, 2)

    def test_network_api_outside_update_notifier_fails(self):
        for code in [
            "let s = URLSession.shared",
            "var r = URLRequest(url: u)",
            "let c = NSURLConnection()",
            "import Network",
            "import WebKit",
            "let w = WKWebView()",
            "let c = NWConnection(host: h, port: p, using: .tcp)",
            "let s = CFStreamCreatePairWithSocketToHost(nil, h, 80, &a, &b)",
            "let fd = socket(AF_INET, SOCK_STREAM, 0)",
            "let r = SCNetworkReachabilityCreateWithName(nil, h)",
        ]:
            with self.subTest(code=code):
                tree = Tree(self)
                tree.add("Packages/TerrapinCore/Sources/TerrapinCore/Sample.swift", code + "\n")
                messages = tree.run()
                self.assertEqual(len(messages), 1, messages)
                self.assertTrue(messages[0].startswith("Packages/TerrapinCore/Sources/TerrapinCore/Sample.swift:1:"))

    def test_finder_extension_is_scanned(self):
        tree = Tree(self)
        tree.add("FinderSyncExtension/Sources/Bad.swift", "import Foundation\nlet s = URLSession.shared\n")
        messages = tree.run()
        self.assertEqual(len(messages), 1)
        self.assertTrue(messages[0].startswith("FinderSyncExtension/Sources/Bad.swift:2:"))

    def test_tests_folders_are_not_scanned(self):
        tree = Tree(self)
        tree.add("Packages/TerrapinCore/Tests/TerrapinCoreTests/Sample.swift", "let s = URLSession.shared\n")
        tree.add("UITests/Sample.swift", "let s = URLSession.shared\n")
        self.assertEqual(tree.run(), [])

    def test_comments_and_string_text_are_ignored(self):
        tree = Tree(self)
        tree.add("App/Sources/Doc.swift", """
// URLSession で送る。
/// URLRequest を作る。
/* import Network
   /* 入れ子の URLSession */ WKWebView */
let message = "URLSession は使わない"
let multi = \"\"\"
URLRequest と WKWebView
\"\"\"
let raw = #"URLSession \\#(1)"#
let url = "https://example.invalid/a//b" // URLSession
""")
        self.assertEqual(tree.run(), [])

    def test_code_after_comment_and_string_is_still_checked(self):
        tree = Tree(self)
        tree.add("App/Sources/Mixed.swift", 'let a = "x // y"; let s = URLSession.shared\n/* a */ let t = URLSession.shared\n')
        messages = tree.run()
        self.assertEqual([m.split(": ")[0] for m in messages], ["App/Sources/Mixed.swift:1", "App/Sources/Mixed.swift:2"])

    def test_update_notifier_must_create_session_lazily(self):
        tree = Tree(self)
        tree.add(UPDATE_NOTIFIER, "final class N {\n    init() { let s = URLSession(configuration: .ephemeral); _ = s }\n}\n")
        messages = tree.run()
        self.assertEqual(len(messages), 1)
        self.assertIn("static let", messages[0])
        self.assertTrue(messages[0].startswith(UPDATE_NOTIFIER + ":2:"))

    def test_external_download_tools_fail(self):
        for name in ["curl", "/usr/bin/curl", "wget", "nc", "scp", "rsync", "nscurl"]:
            with self.subTest(name=name):
                tree = Tree(self)
                tree.add("Packages/TerrapinCore/Sources/TerrapinCore/Tool.swift", f'let path = "{name}"\n')
                self.assertEqual(len(tree.run()), 1)

    def test_ssh_name_and_similar_words_are_allowed(self):
        tree = Tree(self)
        tree.add("Packages/TerrapinCore/Sources/TerrapinCore/Name.swift", 'let a = "ssh"\nlet b = "scp-like"\nlet c = "nclude"\n')
        self.assertEqual(tree.run(), [])

    def test_unix_socket_is_allowed_but_inet_socket_is_not(self):
        tree = Tree(self)
        tree.add("App/Sources/Local.swift", "let fd = socket(AF_UNIX, SOCK_STREAM, 0)\n")
        self.assertEqual(tree.run(), [])
        tree.add("App/Sources/Remote.swift", "let fd = socket(AF_INET6, SOCK_STREAM, 0)\n")
        self.assertEqual(len(tree.run()), 1)

    def test_workspace_open_only_in_allowed_places(self):
        tree = Tree(self)
        tree.add("App/Sources/StatusItemController.swift", "func f() { NSWorkspace.shared.open(url) }\n")
        self.assertEqual(tree.run(), [])
        tree.add("App/Sources/StatusItemController.swift", "func f() { NSWorkspace.shared.open(url); NSWorkspace.shared.open(other) }\n")
        self.assertEqual(len(tree.run()), 1)
        tree.add("App/Sources/UI/New.swift", "func f() { NSWorkspace.shared.open(url) }\n")
        messages = tree.run()
        self.assertEqual(len(messages), 2)
        self.assertTrue(any(m.startswith("App/Sources/UI/New.swift:1:") for m in messages))

    def test_workspace_activate_file_viewer_is_not_open(self):
        tree = Tree(self)
        tree.add("App/Sources/UI/Reveal.swift", "func f() { NSWorkspace.shared.activateFileViewerSelecting([url]) }\n")
        self.assertEqual(tree.run(), [])

    def test_network_git_verbs_only_in_core(self):
        tree = Tree(self)
        tree.add("Packages/TerrapinCore/Sources/TerrapinCore/Operations/Ops.swift", 'let a = ["fetch", "--progress"]\n')
        self.assertEqual(tree.run(), [])
        tree.add("App/Sources/UI/Window.swift", 'let a = ["pull", "--progress"]\n')
        tree.add("FinderSyncExtension/Sources/Ext.swift", 'let a = ["ls-remote"]\n')
        messages = tree.run()
        self.assertEqual(len(messages), 2)
        tree.add("App/Sources/UI/Window.swift", 'let a = ["status", "pushed"]\n')
        self.assertEqual(len(tree.run()), 1)

    def test_transfer_calls_only_from_ui_folder(self):
        tree = Tree(self)
        tree.add("App/Sources/UI/OperationWindow.swift", "func f() async throws { try await operations.fetch(options) }\n")
        self.assertEqual(tree.run(), [])
        for call in ["operations.fetch(x)", "operations.pull(x)", "ops . push(x)", "RepositoryOperations.clone(url: u)"]:
            with self.subTest(call=call):
                tree.add("App/Sources/Timer.swift", f"func f() {{ _ = {call} }}\n")
                messages = tree.run()
                self.assertEqual(len(messages), 1, messages)
                self.assertTrue(messages[0].startswith("App/Sources/Timer.swift:1:"))
        tree.add("App/Sources/Timer.swift", "func f() { prefetch(x); a.fetchAll(x) }\n")
        self.assertEqual(tree.run(), [])

    def test_network_entitlements_fail(self):
        tree = Tree(self)
        tree.add("App/Resources/App.entitlements", "<dict><key>com.apple.security.application-groups</key></dict>\n")
        self.assertEqual(tree.run(), [])
        tree.add("FinderSyncExtension/Resources/Ext.entitlements", "<dict>\n<key>com.apple.security.network.client</key>\n<true/></dict>\n")
        messages = tree.run()
        self.assertEqual(len(messages), 1)
        self.assertTrue(messages[0].startswith("FinderSyncExtension/Resources/Ext.entitlements:2:"))
        tree.add("App/Resources/App.entitlements", "<key>com.apple.security.network.server</key>\n")
        self.assertEqual(len(tree.run()), 2)

    def test_line_numbers_survive_comments_and_strings(self):
        text = '/* a\nb\nc */\nlet s = """\nx\ny\n"""\nlet t = URLSession.shared\n'
        code, bare = checker.blank_comments_and_strings(text)
        self.assertEqual(code.count("\n"), text.count("\n"))
        self.assertEqual(bare.count("\n"), text.count("\n"))
        self.assertEqual(len(code), len(text))
        self.assertEqual(checker.line_of(bare, bare.index("URLSession")), 8)


if __name__ == "__main__":
    unittest.main()
