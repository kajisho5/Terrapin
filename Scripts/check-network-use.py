#!/usr/bin/env python3
"""Terrapin が自分から通信する箇所が、決めた場所の外に増えていないかを調べる。

「既定では Terrapin は自分から通信しない」「通信するのは新しいバージョンの確認（App/Sources/UpdateNotifier.swift）だけ」と
README に書いている。その裏付けを、リポジトリの Swift のコードを走査して確かめる（標準ライブラリだけ。macOS でも Linux でも動く）。

調べるもの（コメントは除いて読む。ファイル名は ROOT からの相対）:
  1. 通信の API（URLSession、URLRequest、NSURLConnection、Network.framework、CFNetwork、WebKit、ソケットなど）。
     許すのは `App/Sources/UpdateNotifier.swift` だけ。さらに、そこでの `URLSession(` は `static let` の中だけ
     （最初に送るときまで作らない。起動時に通信の準備をしない）。
  2. 外部の通信用の道具を Process で呼ぶ指定（"curl"、"wget"、"nc"、"scp" など。文字列の中も見る）。許す所は無い。
  3. `NSWorkspace.shared.open(`。決めた場所だけに許す（ファイル、Terminal、自分のアプリの URL、課題管理の URL、
     新しいバージョンのリリースのページ。どれも利用者が押したときだけ動く）。
  4. 通信を伴う git の動詞（fetch / pull / push / clone / ls-remote）。`App/` と `FinderSyncExtension/` の Swift には書かせない
     （書くのは TerrapinCore の操作の層だけ）。
  5. `App/Sources/UI/` の外（常駐・タイマー・Finder との窓口）から、Fetch・Pull・Push・Clone を呼ぶ形（`.fetch(` など）。
     送受信は、利用者が開いた画面の中からだけ動かす。
  6. `*.entitlements` に `com.apple.security.network.*`（サンドボックスの通信の許可）が無いこと。

使い方:
  python3 Scripts/check-network-use.py [--root リポジトリの場所]
      違反があれば 1 行ずつ「ファイル:行: 内容」を出して、終了コード 1。無ければ件数を出して 0。
"""

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 走査する Swift の置き場所（テストの置き場所は、配られるアプリに入らないので対象にしない）。
SCAN_DIRS = ["App", "FinderSyncExtension"]
PACKAGES_DIR = "Packages"

# 1. 通信の API を使ってよい唯一のファイル。
NETWORK_ALLOWED_FILE = "App/Sources/UpdateNotifier.swift"

NETWORK_API_PATTERNS = [
    (r"\bURLSession\w*", "URLSession"),
    (r"\bNSURLSession\w*", "NSURLSession"),
    (r"\bURLRequest\b", "URLRequest"),
    (r"\bNSURLRequest\b", "NSURLRequest"),
    (r"\bNSMutableURLRequest\b", "NSMutableURLRequest"),
    (r"\bNSURLConnection\b", "NSURLConnection"),
    (r"\bURLProtocol\b", "URLProtocol"),
    (r"\bimport\s+Network\b", "import Network"),
    (r"\bimport\s+CFNetwork\b", "import CFNetwork"),
    (r"\bimport\s+WebKit\b", "import WebKit"),
    (r"\bimport\s+NetworkExtension\b", "import NetworkExtension"),
    (r"\bimport\s+MultipeerConnectivity\b", "import MultipeerConnectivity"),
    (r"\bimport\s+Darwin\.POSIX\.(netinet|sys\.socket)\b", "import Darwin.POSIX.netinet / socket"),
    (r"\bNW(Connection|Listener|Browser|PathMonitor|Endpoint|Parameters)\b", "Network.framework (NW...)"),
    (r"\bCF(HTTP\w*|ReadStream\w*|WriteStream\w*|Stream\w*|Socket\w*|NetService\w*|Host\w*)\b", "CFNetwork / CFStream / CFSocket"),
    (r"\bWK(WebView|NavigationDelegate|WebViewConfiguration)\b", "WKWebView"),
    (r"\bWebView\b", "WebView"),
    (r"\b(NSNetService\w*|NetService\w*)\b", "NetService"),
    (r"\bSCNetworkReachability\w*", "SCNetworkReachability"),
    (r"\bSFSafariViewController\b", "SFSafariViewController"),
    (r"\bGCDAsyncSocket\b", "GCDAsyncSocket"),
    # 生のソケット。AF_UNIX（同じ Mac の中の Unix ソケット。画面テストの askpass の経路）は許し、AF_INET / AF_INET6 を禁じる。
    (r"\bAF_INET6?\b", "AF_INET / AF_INET6 のソケット"),
    (r"\bsockaddr_in6?\b", "sockaddr_in / sockaddr_in6"),
    (r"\bgetaddrinfo\b", "getaddrinfo"),
    (r"\bNSURLSessionConfiguration\b", "NSURLSessionConfiguration"),
]

# 2. 通信用の外部の道具（文字列の中。パスが付いていてもよい）。
#    ssh は、呼ぶのが Mac の命令の側（Terrapin は直接呼ばない）で、設定の値の名前としても書かれるので、ここでは見ない。
COMMAND_LITERAL = re.compile(
    r'"(?:/[A-Za-z0-9_./-]*/)?(curl|wget|nscurl|nc|ncat|netcat|telnet|ftp|sftp|scp|rsync|ssh-keyscan)"'
)

# 3. NSWorkspace.shared.open( を許す場所と、ファイルごとの上限の数。
WORKSPACE_OPEN = re.compile(r"\bNSWorkspace\s*\.\s*shared\s*\.\s*open\w*\s*\(")
WORKSPACE_OPEN_ALLOWED = {
    "App/Sources/UpdateNotifier.swift": 1,  # 新しいバージョンのリリースのページ（メニューの項目を押したとき）
    "App/Sources/StatusItemController.swift": 1,  # Terminal にリポジトリのフォルダを渡す
    # 課題管理の URL（http / https だけ）と、リモート（origin）のコミット・ファイルのページ（https だけ。TerrapinCore の
    # RemoteWebRepository が組み立て、資格情報を除いたもの。Issue #79）。どちらも利用者がショートカットメニューで押したときだけ。
    # Terrapin は URL をブラウザに渡すだけで、自分では通信しない。
    "App/Sources/UI/Log/LogWindowModel.swift": 2,
    "App/Sources/UI/CommitWindow.swift": 1,  # 同上
    # Finder のショートカットメニューの「リモートのページを開く」（同じく RemoteWebRepository が組み立てた https の URL。Issue #79）。
    "App/Sources/AppDelegate+Files.swift": 1,
    "App/Sources/UI/History/ConflictsWindow.swift": 1,  # 競合したファイルを開く（ファイルの URL）
    "FinderSyncExtension/Sources/FinderSync.swift": 1,  # 本体を起こす自分のアプリの URL（通信ではない）
}

# 4. 通信を伴う git の動詞（引数の配列に書く文字列）。
GIT_NETWORK_VERB = re.compile(r'"(fetch|pull|push|clone|ls-remote)"')

# 5. UI の外から送受信を呼ぶ形。
TRANSFER_CALL = re.compile(r"\.\s*(fetch|pull|push|clone)\s*\(")
UI_DIR = "App/Sources/UI/"

ENTITLEMENT_NETWORK = re.compile(r"com\.apple\.security\.network\.[A-Za-z0-9_.-]+")


def blank_comments_and_strings(text):
    """Swift のコードから、コメントを空白にした文字列（code）と、さらに文字列リテラルの中身も空白にした文字列（bare）を返す。
    改行は残すので、行番号は変わらない。入れ子のブロックコメント、複数行の文字列（\"\"\"）、拡張区切り文字の文字列（#\"...\"#）を扱う。"""
    code = []
    bare = []
    length = len(text)
    index = 0

    def emit(char, keep_in_bare):
        code.append(char)
        bare.append(char if keep_in_bare or char == "\n" else " ")

    while index < length:
        char = text[index]
        pair = text[index:index + 2]
        if pair == "//":
            while index < length and text[index] != "\n":
                code.append(" ")
                bare.append(" ")
                index += 1
            continue
        if pair == "/*":
            depth = 0
            while index < length:
                if text[index:index + 2] == "/*":
                    depth += 1
                    code.extend("  ")
                    bare.extend("  ")
                    index += 2
                elif text[index:index + 2] == "*/":
                    depth -= 1
                    code.extend("  ")
                    bare.extend("  ")
                    index += 2
                    if depth == 0:
                        break
                else:
                    keep = text[index] == "\n"
                    code.append("\n" if keep else " ")
                    bare.append("\n" if keep else " ")
                    index += 1
            continue
        if char == "#" or char == '"':
            hashes = 0
            probe = index
            while probe < length and text[probe] == "#":
                hashes += 1
                probe += 1
            if probe < length and text[probe] == '"':
                multiline = text[probe:probe + 3] == '"""'
                opener = '"""' if multiline else '"'
                closer = opener + "#" * hashes
                for ch in text[index:probe + len(opener)]:
                    emit(ch, True)
                index = probe + len(opener)
                while index < length:
                    if text.startswith(closer, index):
                        for ch in closer:
                            emit(ch, True)
                        index += len(closer)
                        break
                    if text[index] == "\\" and index + 1 < length and (
                        hashes == 0 or text.startswith("\\" + "#" * hashes, index)
                    ):
                        step = 2 + hashes if hashes else 2
                        for ch in text[index:index + step]:
                            code.append(ch)
                            bare.append(" " if ch != "\n" else "\n")
                        index += step
                        continue
                    if not multiline and text[index] == "\n":
                        break  # 閉じていない文字列。走査を続ける
                    emit(text[index], False)
                    index += 1
                continue
        emit(char, True)
        index += 1
    return "".join(code), "".join(bare)


def swift_files(root):
    """走査する Swift のファイル（ROOT からの相対パス、'/' 区切り）を並べて返す。"""
    found = []
    bases = [os.path.join(root, name) for name in SCAN_DIRS]
    packages = os.path.join(root, PACKAGES_DIR)
    if os.path.isdir(packages):
        for package in sorted(os.listdir(packages)):
            bases.append(os.path.join(packages, package, "Sources"))
    for base in bases:
        for folder, directories, files in os.walk(base):
            directories.sort()
            for name in sorted(files):
                if name.endswith(".swift"):
                    relative = os.path.relpath(os.path.join(folder, name), root)
                    found.append(relative.replace(os.sep, "/"))
    return found


def line_of(text, position):
    return text.count("\n", 0, position) + 1


def check_swift(relative, text):
    """1 つの Swift ファイルの違反（(行, 内容) の一覧）と、見つけた許可済みの通信の API の数を返す。"""
    problems = []
    code, bare = blank_comments_and_strings(text)

    if relative != NETWORK_ALLOWED_FILE:
        for pattern, label in NETWORK_API_PATTERNS:
            for match in re.finditer(pattern, bare):
                problems.append((line_of(bare, match.start()), f"通信の API（{label}）。許すのは {NETWORK_ALLOWED_FILE} だけ"))
    else:
        for match in re.finditer(r"\bURLSession\s*\(", bare):
            line_start = bare.rfind("\n", 0, match.start()) + 1
            if "static let" not in bare[line_start:match.start()]:
                problems.append((line_of(bare, match.start()), "URLSession( は `static let` で持つ（最初に送るときまで作らない）"))

    for match in COMMAND_LITERAL.finditer(code):
        problems.append((line_of(code, match.start()), f"通信用の外部の道具の指定（{match.group(1)}）"))

    opens = list(WORKSPACE_OPEN.finditer(bare))
    allowed = WORKSPACE_OPEN_ALLOWED.get(relative, 0)
    if len(opens) > allowed:
        for match in opens[allowed:]:
            problems.append((line_of(bare, match.start()), "NSWorkspace.shared.open( の許可外の使い方（利用者が押したときだけ動く場所か確かめて、許可の一覧に足す）"))

    if relative.startswith(("App/", "FinderSyncExtension/")):
        for match in GIT_NETWORK_VERB.finditer(code):
            problems.append((line_of(code, match.start()), f"通信を伴う git の動詞（{match.group(1)}）を本体・拡張に書いている（TerrapinCore の操作の層だけに置く）"))
        if relative.startswith("App/") and not relative.startswith(UI_DIR):
            for match in TRANSFER_CALL.finditer(bare):
                problems.append((line_of(bare, match.start()), f"UI の外から {match.group(1)} を呼んでいる（送受信は利用者が開いた画面の中だけで動かす）"))
    return problems


def check_entitlements(root):
    problems = []
    for folder, directories, files in os.walk(root):
        directories[:] = sorted(d for d in directories if d not in {".git", "node_modules", "build", ".build"})
        for name in sorted(files):
            if not name.endswith(".entitlements"):
                continue
            path = os.path.join(folder, name)
            relative = os.path.relpath(path, root).replace(os.sep, "/")
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            for match in ENTITLEMENT_NETWORK.finditer(text):
                problems.append((relative, line_of(text, match.start()), f"サンドボックスの通信の許可（{match.group(0)}）"))
    return problems


def run(root):
    """違反の一覧（"ファイル:行: 内容" の文字列）と、走査したファイルの数を返す。"""
    messages = []
    files = swift_files(root)
    for relative in files:
        with open(os.path.join(root, relative), encoding="utf-8") as handle:
            text = handle.read()
        for line, message in check_swift(relative, text):
            messages.append(f"{relative}:{line}: {message}")
    for relative, line, message in check_entitlements(root):
        messages.append(f"{relative}:{line}: {message}")
    return messages, len(files)


def main(argv=None):
    parser = argparse.ArgumentParser(description="自分から通信する箇所が、決めた場所の外に無いかを調べる")
    parser.add_argument("--root", default=ROOT, help="リポジトリの場所（既定はこのスクリプトの親）")
    arguments = parser.parse_args(argv)
    root = os.path.abspath(arguments.root)
    messages, count = run(root)
    if count == 0:
        print(f"走査する Swift のファイルが見つからない: {root}", file=sys.stderr)
        return 2
    if messages:
        for message in messages:
            print(message)
        print(f"通信の検査: {len(messages)} 件の違反（走査 {count} ファイル）", file=sys.stderr)
        return 1
    print(f"通信の検査: 違反なし（走査 {count} ファイル。通信の API は {NETWORK_ALLOWED_FILE} だけ）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
