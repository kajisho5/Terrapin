#!/usr/bin/env python3
"""テスト専用の、Basic 認証つきの git の HTTP サーバー（smart HTTP）。

127.0.0.1 の空いているポートで待ち受け、git に付属の CGI（git http-backend）を呼んで
--root の下の bare リポジトリを公開する。Clone / Fetch / Pull / Push のすべてに Basic 認証を求める。

- Python 3 の標準ライブラリだけを使う。外へはつながない（127.0.0.1 だけで待ち受ける）。
- 待ち受けを始めたら、ポート番号を --port-file に書く（書きかけを読ませないよう、別名で書いてから名前を変える）。
  待ち受けられなかったときは理由を標準エラーに出し、終了コード 3 で終わる。
- 受け取った認証の成否を --log に 1 行ずつ書く（例: `accepted POST /origin-shop.git/git-receive-pack`）。
  `none`（認証なし）・`rejected`（利用者名かパスワードが違う）・`accepted` のどれか。
  受け取ったパスワードや Authorization の中身は書かない。
- --lifetime 秒たつと自分で終わる（テストが止められずに終わっても残らないように）。
- 5 秒たっても待ち受けを始めていなければ、どこで止まっているか（呼び出しの履歴）を標準エラーに書く。SIGUSR1 でも書く。
- --http-backend を渡すと、git-http-backend の場所を git に問い合わせない（起動から待ち受けまで子プロセスを作らない）。
- --template を渡すと、--root の下に無いリポジトリ（`/<名前>.git/...`）への、認証の通った最初の要求で、
  そのリポジトリを --template の bare リポジトリから写して作る（ファイルを写すだけで、git は呼ばない）。--template が無ければ
  main に 1 つだけコミット（README.md）のある bare リポジトリを作る。画面テストの実行役はサンドボックスの中で動き、
  外で立てたこのサーバーのフォルダに書けないため（CI では、画面テストの前にこのサーバーを立てる）。
  認証の通らない要求では作らない（Push を断ったときに、サーバー側が変わらないことを確かめられるように）。
- 子プロセス（git-http-backend などの git）を作るたびに、始めと終わりと所要時間を標準エラーに 1 行ずつ書く。
  macOS の「ローカルネットワーク」の許可の窓（Issue #98）が出たときに、どの子プロセスのときかを記録から追えるように。

テストの中でだけ使う。利用者名・パスワードは架空のもの（sample-user / sample-pass-123）を渡す。
"""

import argparse
import base64
import binascii
import faulthandler
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def parse_arguments():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", required=True, help="公開する bare リポジトリを置いたフォルダ")
    parser.add_argument("--user", required=True)
    parser.add_argument("--password", required=True)
    parser.add_argument("--port-file", required=True, help="待ち受けたポート番号を書くファイル")
    parser.add_argument("--log", required=True, help="認証の成否を書くファイル")
    parser.add_argument("--git", default="git", help="git の実行ファイル（http-backend の場所を調べる・--template を作るのに使う）")
    parser.add_argument(
        "--http-backend",
        help="git-http-backend の場所。渡せば、起動のときに git を呼んで探さない（待ち受けまでに子プロセスを作らない）",
    )
    parser.add_argument("--lifetime", type=float, default=600, help="この秒数がたったら終わる")
    parser.add_argument(
        "--template", help="無いリポジトリを要求されたときに写す bare リポジトリ（無ければ作る）"
    )
    return parser.parse_args()


# 要求の最初の部分（`/<名前>.git`）として受け付けるリポジトリ名。`..` や `/` を含む名前は写さない。
REPOSITORY_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.git$")


def git_environment():
    """サーバー側で動かす git を、利用者の設定に左右されないようにする。"""
    environment = dict(os.environ)
    environment.update({"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"})
    return environment


def log_line(text):
    """標準エラーに、時刻つきで 1 行書く。"""
    sys.stderr.write(f"{time.strftime('%H:%M:%S')} {text}\n")
    sys.stderr.flush()


def run_child(arguments, note="", **options):
    """子プロセスを動かし、始めと終わり（終了コードと所要時間）を標準エラーに書く。note は記録に添える説明。"""
    log_line(f"child start: {' '.join(arguments)}{' (' + note + ')' if note else ''}")
    started = time.monotonic()
    try:
        completed = subprocess.run(arguments, **options)
    except BaseException as error:
        log_line(f"child error after {time.monotonic() - started:.2f}s: {arguments[0]}: {error!r}")
        raise
    log_line(f"child end: {arguments[0]} status={completed.returncode} after {time.monotonic() - started:.2f}s")
    return completed


def create_template(git, template):
    """main に README.md だけのコミットが 1 つある bare リポジトリを作る（名前と日時は固定の架空のもの）。"""
    environment = git_environment()
    environment.update({
        "GIT_AUTHOR_NAME": "Test User", "GIT_AUTHOR_EMAIL": "test@example.invalid",
        "GIT_AUTHOR_DATE": "2026-01-01T09:00:00+0900",
        "GIT_COMMITTER_NAME": "Test User", "GIT_COMMITTER_EMAIL": "test@example.invalid",
        "GIT_COMMITTER_DATE": "2026-01-01T09:00:00+0900",
    })

    def run(arguments, given=None):
        return run_child(
            [git, "--git-dir", template] + arguments, input=given, check=True,
            capture_output=True, text=True, env=environment,
        ).stdout.strip()

    run_child(
        [git, "init", "--quiet", "--bare", "-b", "main", template],
        check=True, capture_output=True, env=environment,
    )
    blob = run(["hash-object", "-w", "--stdin"], "# sample-shop\n")
    tree = run(["mktree"], f"100644 blob {blob}\tREADME.md\n")
    commit = run(["commit-tree", tree, "-m", "first"])
    run(["update-ref", "refs/heads/main", commit])


def locate_http_backend(git):
    """`git --exec-path` の下の git-http-backend を探す。無ければ None。"""
    try:
        exec_path = run_child(
            [git, "--exec-path"], check=True, capture_output=True, text=True
        ).stdout.strip()
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"git --exec-path failed: {error}", file=sys.stderr)
        return None
    backend = os.path.join(exec_path, "git-http-backend")
    if not os.access(backend, os.X_OK):
        print(f"git-http-backend not found: {backend}", file=sys.stderr)
        return None
    return backend


class Recorder:
    """認証の成否をファイルに足していく。複数のスレッドから呼ばれる。"""

    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()

    def record(self, result, method, path):
        with self.lock:
            with open(self.path, "a", encoding="utf-8") as log:
                log.write(f"{result} {method} {path}\n")


def make_handler(settings):
    class Handler(BaseHTTPRequestHandler):
        # 1 回の応答ごとに接続を閉じる（git は 401 のあと、つなぎ直して認証を付ける）。
        protocol_version = "HTTP/1.0"

        def log_message(self, format, *args):
            # 既定では標準エラーにアクセスの記録を出す。テストの出力を汚さないよう出さない。
            pass

        def do_GET(self):
            self.handle_git()

        def do_POST(self):
            self.handle_git()

        def authorization_result(self):
            header = self.headers.get("Authorization")
            if not header:
                return "none"
            scheme, _, encoded = header.partition(" ")
            if scheme.lower() != "basic":
                return "rejected"
            try:
                decoded = base64.b64decode(encoded.strip(), validate=True).decode("utf-8")
            except (binascii.Error, UnicodeDecodeError):
                return "rejected"
            user, separator, password = decoded.partition(":")
            if separator and user == settings.user and password == settings.password:
                return "accepted"
            return "rejected"

        def read_body(self):
            if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                body = bytearray()
                while True:
                    size_line = self.rfile.readline()
                    size = int(size_line.split(b";")[0].strip(), 16)
                    if size == 0:
                        # 最後の空のチャンクのあとの、追加のヘッダーと空行を読み捨てる。
                        while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                            pass
                        return bytes(body)
                    body += self.rfile.read(size)
                    self.rfile.readline()
            length = int(self.headers.get("Content-Length") or 0)
            return self.rfile.read(length) if length else b""

        def handle_git(self):
            path, _, query = self.path.partition("?")
            result = self.authorization_result()
            settings.recorder.record(result, self.command, path)
            if result != "accepted":
                body = b"authentication required\n"
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Basic realm="terrapin-test"')
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return

            body = self.read_body()
            if settings.template is not None and not self.ensure_repository(path):
                return
            environment = {
                "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                "GIT_PROJECT_ROOT": settings.root,
                "GIT_HTTP_EXPORT_ALL": "1",
                # REMOTE_USER があると、http-backend は receive-pack（Push）を受け付ける。
                "REMOTE_USER": settings.user,
                "REQUEST_METHOD": self.command,
                "PATH_INFO": path,
                "QUERY_STRING": query,
                "CONTENT_TYPE": self.headers.get("Content-Type", ""),
                "CONTENT_LENGTH": str(len(body)),
                # http-backend は HTTP_GIT_PROTOCOL を見て、プロトコル v2 で答える。
                "HTTP_GIT_PROTOCOL": self.headers.get("Git-Protocol", ""),
                "HTTP_CONTENT_ENCODING": self.headers.get("Content-Encoding", ""),
                "REMOTE_ADDR": self.client_address[0],
                "SERVER_PROTOCOL": "HTTP/1.0",
                "GATEWAY_INTERFACE": "CGI/1.1",
                # サーバー側のリポジトリも利用者の設定に左右されないようにする。
                "GIT_CONFIG_GLOBAL": os.devnull,
                "GIT_CONFIG_NOSYSTEM": "1",
                "HOME": settings.root,
            }
            completed = run_child(
                [settings.backend], note=f"{self.command} {path}", input=body, capture_output=True, env=environment
            )
            if completed.returncode != 0 and not completed.stdout:
                message = completed.stderr or b"git http-backend failed\n"
                self.send_response(500)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(message)))
                self.end_headers()
                self.wfile.write(message)
                return
            if completed.stderr:
                sys.stderr.buffer.write(completed.stderr)
                sys.stderr.flush()
            self.relay_cgi_output(completed.stdout)

        def ensure_repository(self, path):
            """--template のとき、要求されたリポジトリが無ければ写して作る。作れなければ 500 を返して False。

            bare リポジトリのフォルダをそのまま写す（`git clone --bare` と違い、子プロセスを作らない）。
            写しかけを http-backend に見せないよう、別名に写してから名前を変える。
            """
            name = path.lstrip("/").split("/", 1)[0]
            if not REPOSITORY_NAME.match(name):
                # http-backend に任せる（無いリポジトリなら 404 になる）。
                return True
            destination = os.path.join(settings.root, name)
            with settings.creation_lock:
                if os.path.isdir(destination):
                    return True
                temporary = f"{destination}.copying-{os.getpid()}"
                try:
                    shutil.rmtree(temporary, ignore_errors=True)
                    shutil.copytree(settings.template, temporary, symlinks=True)
                    os.rename(temporary, destination)
                    return True
                except OSError as error:
                    shutil.rmtree(temporary, ignore_errors=True)
                    message = f"cannot copy {settings.template} to {destination}: {error}\n".encode("utf-8")
            sys.stderr.buffer.write(message)
            sys.stderr.flush()
            self.send_response(500)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(message)))
            self.end_headers()
            self.wfile.write(message)
            return False

        def relay_cgi_output(self, output):
            # CGI の出力は「ヘッダー、空行、本文」。区切りは \r\n のことも \n のこともある。
            for separator in (b"\r\n\r\n", b"\n\n"):
                head, found, rest = output.partition(separator)
                if found:
                    break
            else:
                head, rest = output, b""
            status = 200
            reason = "OK"
            headers = []
            for line in head.splitlines():
                name, _, value = line.decode("latin-1").partition(":")
                value = value.strip()
                if name.lower() == "status":
                    code, _, text = value.partition(" ")
                    status = int(code)
                    reason = text or reason
                elif name:
                    headers.append((name, value))
            self.send_response(status, reason)
            for name, value in headers:
                self.send_header(name, value)
            self.send_header("Content-Length", str(len(rest)))
            self.end_headers()
            self.wfile.write(rest)

    return Handler



class LoopbackHTTPServer(ThreadingHTTPServer):
    """127.0.0.1 だけで待ち受ける HTTP サーバー。

    標準の HTTPServer.server_bind は、待ち受けの準備の中で socket.getfqdn(host) を呼び、アドレスから名前を
    逆に引く。Mac の実行機では、launchd のデーモンとして動かしたこの呼び出しが 5 秒以上止まり、その間に
    macOS の「ローカルネットワーク」の許可の窓が出た（Issue #98。実行 46595097580 の server.err の
    faulthandler の記録で、getfqdn の中で止まっていた）。名前は使わないので、引かずに 127.0.0.1 のままにする。
    """

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        host, port = self.server_address[:2]
        self.server_name = host
        self.server_port = port

def main():
    # 起動した側のスレッドがシグナルを止めていると、その設定を引き継いで SIGTERM が届かない
    # （Linux の XCTest で起きた）。テストが止められるよう、終了の合図を受け取れるようにしておく。
    signal.pthread_sigmask(signal.SIG_UNBLOCK, [signal.SIGTERM, signal.SIGINT])
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
    # 待ち受けを始めるまでに止まったとき、どこで止まったかを標準エラーに残す（5 秒たっても待ち受けていなければ、
    # すべてのスレッドの呼び出しの履歴を書く）。SIGUSR1 を受けても同じものを書く（起動した側が止まった理由を調べるため）。
    faulthandler.register(signal.SIGUSR1, file=sys.stderr, all_threads=True)
    faulthandler.dump_traceback_later(5, file=sys.stderr)
    arguments = parse_arguments()
    if arguments.http_backend:
        backend = arguments.http_backend
        if not os.access(backend, os.X_OK):
            print(f"git-http-backend not found: {backend}", file=sys.stderr)
            return 4
    else:
        backend = locate_http_backend(arguments.git)
        if backend is None:
            return 4

    class Settings:
        pass

    settings = Settings()
    settings.root = os.path.abspath(arguments.root)
    settings.user = arguments.user
    settings.password = arguments.password
    settings.backend = backend
    settings.recorder = Recorder(arguments.log)
    settings.template = None
    settings.creation_lock = threading.Lock()
    if arguments.template:
        settings.template = os.path.abspath(arguments.template)
        if not os.path.isdir(settings.template):
            try:
                create_template(arguments.git, settings.template)
            except (OSError, subprocess.CalledProcessError) as error:
                detail = getattr(error, "stderr", "") or ""
                print(f"cannot create template {settings.template}: {error} {detail}", file=sys.stderr)
                return 5

    try:
        server = LoopbackHTTPServer(("127.0.0.1", 0), make_handler(settings))
    except OSError as error:
        print(f"cannot listen on 127.0.0.1: {error}", file=sys.stderr)
        return 3
    port = server.server_address[1]
    temporary = arguments.port_file + ".tmp"
    with open(temporary, "w", encoding="utf-8") as port_file:
        port_file.write(f"{port}\n")
    os.replace(temporary, arguments.port_file)
    faulthandler.cancel_dump_traceback_later()
    log_line(f"listening on 127.0.0.1:{port} (pid {os.getpid()}, uid {os.getuid()})")

    stopper = threading.Timer(arguments.lifetime, server.shutdown)
    stopper.daemon = True
    stopper.start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
