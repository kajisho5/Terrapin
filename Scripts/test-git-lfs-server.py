#!/usr/bin/env python3
"""テスト専用の、Git LFS のサーバー（batch API とロック API の最小限）。

127.0.0.1 の空いているポートで待ち受ける。仕様は git-lfs の公式の文書に合わせる:
https://github.com/git-lfs/git-lfs/tree/main/docs/api （batch.md、basic-transfers.md、locking.md）

URL の形: http://127.0.0.1:<ポート>/<利用者>/<リポジトリ>/info/lfs
- `<利用者>` で誰の操作かを区別する（認証の代わり。テストでは利用者ごとに lfs.url を変えて「他人」を作る）。
  ロックと実体は `<リポジトリ>` ごとに共有し、利用者が違っても同じものを見る。
- POST   .../info/lfs/objects/batch       実体の送受信の相談（basic の転送だけ）
- PUT    .../info/lfs/storage/<oid>        実体を受け取る（sha256 を確かめる）
- GET    .../info/lfs/storage/<oid>        実体を返す
- POST   .../info/lfs/locks                ロックを取る（同じパスに既にあれば 409）
- GET    .../info/lfs/locks                ロックの一覧（path・id・limit・cursor で絞る）
- POST   .../info/lfs/locks/verify         ロックの一覧を、自分のもの（ours）と他人のもの（theirs）に分ける
- POST   .../info/lfs/locks/<id>/unlock    ロックを解除する（他人のロックは force が無いと 403）

- Python 3 の標準ライブラリだけを使う。外へはつながない（127.0.0.1 だけで待ち受ける）。
- 待ち受けを始めたら、ポート番号を --port-file に書く（書きかけを読ませないよう、別名で書いてから名前を変える）。
  待ち受けられなかったときは理由を標準エラーに出し、終了コード 3 で終わる。
- ロックの状態は、変わるたびに --data の下の locks.json に書く（テストが、サーバーに問い合わせずに確かめられるように）。
  実体は --data の下の objects/<リポジトリ>/<oid> に置く。
- 受け取った要求を --log に 1 行ずつ書く（例: `sample-user POST /sample-user/sample-shop/info/lfs/locks 201`）。
- --lifetime 秒たつと自分で終わる（テストが止められずに終わっても残らないように）。

テストの中でだけ使う。利用者名は架空のもの（Test User、Kana Sample など）を渡す。
"""

import argparse
import hashlib
import json
import os
import re
import signal
import sys
import threading
import time
import uuid
import socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

LFS_TYPE = "application/vnd.git-lfs+json"
OID_PATTERN = re.compile(r"^[0-9a-f]{64}$")


def parse_arguments():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data", required=True, help="ロックの状態と実体を置くフォルダ")
    parser.add_argument("--port-file", required=True, help="待ち受けたポート番号を書くファイル")
    parser.add_argument("--log", required=True, help="受け取った要求を書くファイル")
    parser.add_argument("--lifetime", type=float, default=600, help="この秒数がたったら終わる")
    return parser.parse_args()


class Store:
    """ロックと実体。複数のスレッドから呼ばれる。"""

    def __init__(self, data, log_path):
        self.data = data
        self.log_path = log_path
        self.lock = threading.Lock()
        # リポジトリ名 → ロックの一覧（取った順）。
        self.locks = {}
        os.makedirs(os.path.join(data, "objects"), exist_ok=True)
        self.save_locks()

    def record(self, user, method, path, status):
        with self.lock:
            with open(self.log_path, "a", encoding="utf-8") as log:
                log.write(f"{user} {method} {path} {status}\n")

    def save_locks(self):
        """呼ぶ側で self.lock を持っていること（初期化のときを除く）。"""
        target = os.path.join(self.data, "locks.json")
        temporary = target + ".tmp"
        with open(temporary, "w", encoding="utf-8") as file:
            json.dump(self.locks, file, ensure_ascii=False, indent=2, sort_keys=True)
        os.replace(temporary, target)

    def object_path(self, repository, oid):
        folder = os.path.join(self.data, "objects", repository)
        os.makedirs(folder, exist_ok=True)
        return os.path.join(folder, oid)

    # ロック

    def create_lock(self, repository, user, path):
        with self.lock:
            locks = self.locks.setdefault(repository, [])
            for existing in locks:
                if existing["path"] == path:
                    return 409, existing
            lock = {
                "id": uuid.uuid4().hex[:12],
                "path": path,
                "locked_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
                "owner": {"name": user},
            }
            locks.append(lock)
            self.save_locks()
            return 201, lock

    def list_locks(self, repository):
        with self.lock:
            return list(self.locks.get(repository, []))

    def unlock(self, repository, user, lock_id, force):
        with self.lock:
            locks = self.locks.get(repository, [])
            for index, existing in enumerate(locks):
                if existing["id"] != lock_id:
                    continue
                if existing["owner"]["name"] != user and not force:
                    return 403, existing
                del locks[index]
                self.save_locks()
                return 200, existing
            return 404, None


def make_handler(store):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format, *args):
            # 既定では標準エラーにアクセスの記録を出す。テストの出力を汚さないよう出さない。
            pass

        # 送受信の道具

        def read_body(self):
            if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                body = bytearray()
                while True:
                    size = int(self.rfile.readline().split(b";")[0].strip(), 16)
                    if size == 0:
                        while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                            pass
                        return bytes(body)
                    body += self.rfile.read(size)
                    self.rfile.readline()
            length = int(self.headers.get("Content-Length") or 0)
            return self.rfile.read(length) if length else b""

        def read_json(self):
            body = self.read_body()
            if not body:
                return {}
            try:
                value = json.loads(body.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                return None
            return value if isinstance(value, dict) else None

        def send_bytes(self, status, body, content_type):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
            store.record(self.user, self.command, self.request_path, status)

        def send_json(self, status, value):
            self.send_bytes(status, json.dumps(value, ensure_ascii=False).encode("utf-8"), LFS_TYPE)

        def send_message(self, status, message):
            self.send_json(status, {"message": message})

        # 振り分け

        def do_GET(self):
            self.dispatch()

        def do_POST(self):
            self.dispatch()

        def do_PUT(self):
            self.dispatch()

        def dispatch(self):
            parts = urlsplit(self.path)
            self.request_path = parts.path
            self.query = parse_qs(parts.query)
            self.user = "-"
            segments = [unquote(segment) for segment in parts.path.split("/") if segment]
            # <利用者>/<リポジトリ>/info/lfs/...
            if len(segments) < 5 or segments[2:4] != ["info", "lfs"]:
                self.read_body()
                return self.send_message(404, "not found")
            self.user = segments[0]
            repository = segments[1]
            rest = segments[4:]
            method = self.command
            if method == "POST" and rest == ["objects", "batch"]:
                return self.batch(repository)
            if len(rest) == 2 and rest[0] == "storage" and method in ("GET", "PUT"):
                return self.storage(repository, rest[1])
            if rest == ["locks"] and method == "POST":
                return self.create_lock(repository)
            if rest == ["locks"] and method == "GET":
                return self.list_locks(repository)
            if rest == ["locks", "verify"] and method == "POST":
                return self.verify_locks(repository)
            if len(rest) == 3 and rest[0] == "locks" and rest[2] == "unlock" and method == "POST":
                return self.unlock(repository, rest[1])
            self.read_body()
            self.send_message(404, "not found")

        # batch API と basic の転送

        def base_url(self, repository):
            host, port = self.server.server_address[:2]
            return f"http://{host}:{port}/{self.user}/{repository}/info/lfs"

        def batch(self, repository):
            request = self.read_json()
            if request is None or request.get("operation") not in ("upload", "download"):
                return self.send_message(422, "operation must be upload or download")
            transfers = request.get("transfers") or ["basic"]
            if "basic" not in transfers:
                return self.send_message(422, "only the basic transfer is supported")
            if request.get("hash_algo", "sha256") != "sha256":
                return self.send_message(409, "only sha256 is supported")
            operation = request["operation"]
            results = []
            for item in request.get("objects") or []:
                oid = str(item.get("oid", ""))
                size = item.get("size")
                result = {"oid": oid, "size": size}
                if not OID_PATTERN.match(oid) or not isinstance(size, int) or size < 0:
                    result["error"] = {"code": 422, "message": "invalid object"}
                    results.append(result)
                    continue
                path = store.object_path(repository, oid)
                exists = os.path.exists(path)
                href = f"{self.base_url(repository)}/storage/{oid}"
                if operation == "upload":
                    # 既に持っている実体は、actions を付けない（送らなくてよい）。
                    if not exists:
                        result["actions"] = {"upload": {"href": href, "expires_in": 3600}}
                elif exists:
                    result["actions"] = {"download": {"href": href, "expires_in": 3600}}
                else:
                    result["error"] = {"code": 404, "message": "object does not exist"}
                results.append(result)
            self.send_json(200, {"transfer": "basic", "objects": results, "hash_algo": "sha256"})

        def storage(self, repository, oid):
            if not OID_PATTERN.match(oid):
                self.read_body()
                return self.send_message(422, "invalid oid")
            path = store.object_path(repository, oid)
            if self.command == "GET":
                if not os.path.exists(path):
                    return self.send_message(404, "object does not exist")
                with open(path, "rb") as file:
                    return self.send_bytes(200, file.read(), "application/octet-stream")
            body = self.read_body()
            if hashlib.sha256(body).hexdigest() != oid:
                return self.send_message(422, "content does not match the oid")
            temporary = f"{path}.{uuid.uuid4().hex}.tmp"
            with open(temporary, "wb") as file:
                file.write(body)
            os.replace(temporary, path)
            self.send_bytes(200, b"", "text/plain")

        # ロック API

        def create_lock(self, repository):
            request = self.read_json()
            path = (request or {}).get("path")
            if not isinstance(path, str) or not path:
                return self.send_message(422, "path is required")
            status, lock = store.create_lock(repository, self.user, path)
            if status == 409:
                return self.send_json(409, {"lock": lock, "message": "already created lock"})
            self.send_json(201, {"lock": lock})

        def list_locks(self, repository):
            locks = store.list_locks(repository)
            path = self.query.get("path", [None])[0]
            lock_id = self.query.get("id", [None])[0]
            if path:
                locks = [lock for lock in locks if lock["path"] == path]
            if lock_id:
                locks = [lock for lock in locks if lock["id"] == lock_id]
            page, next_cursor = self.paginate(locks, self.query.get("cursor", [None])[0], self.query.get("limit", [None])[0])
            response = {"locks": page}
            if next_cursor:
                response["next_cursor"] = next_cursor
            self.send_json(200, response)

        def verify_locks(self, repository):
            request = self.read_json()
            if request is None:
                return self.send_message(422, "invalid request")
            locks = store.list_locks(repository)
            page, next_cursor = self.paginate(locks, request.get("cursor"), request.get("limit"))
            response = {
                "ours": [lock for lock in page if lock["owner"]["name"] == self.user],
                "theirs": [lock for lock in page if lock["owner"]["name"] != self.user],
            }
            if next_cursor:
                response["next_cursor"] = next_cursor
            self.send_json(200, response)

        def unlock(self, repository, lock_id):
            request = self.read_json() or {}
            status, lock = store.unlock(repository, self.user, lock_id, bool(request.get("force")))
            if status == 404:
                return self.send_message(404, "lock does not exist")
            if status == 403:
                owner = lock["owner"]["name"]
                return self.send_message(403, f"lock is owned by {owner}; use --force to remove it")
            self.send_json(200, {"lock": lock})

        @staticmethod
        def paginate(locks, cursor, limit):
            """cursor は「次に返す位置」の数字。limit が無ければ全部。"""
            try:
                start = int(cursor) if cursor else 0
            except ValueError:
                start = 0
            try:
                count = int(limit) if limit else None
            except ValueError:
                count = None
            if count is None or count <= 0:
                return locks[start:], None
            end = start + count
            return locks[start:end], (str(end) if end < len(locks) else None)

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
    arguments = parse_arguments()
    os.makedirs(arguments.data, exist_ok=True)
    store = Store(os.path.abspath(arguments.data), arguments.log)

    try:
        server = LoopbackHTTPServer(("127.0.0.1", 0), make_handler(store))
    except OSError as error:
        print(f"cannot listen on 127.0.0.1: {error}", file=sys.stderr)
        return 3
    server.daemon_threads = True
    port = server.server_address[1]
    temporary = arguments.port_file + ".tmp"
    with open(temporary, "w", encoding="utf-8") as port_file:
        port_file.write(f"{port}\n")
    os.replace(temporary, arguments.port_file)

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
