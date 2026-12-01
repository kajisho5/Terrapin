# Terrapin

Mac の Finder に組み込む Git クライアント（Swift / SwiftUI / AppKit、XcodeGen）。公開リポジトリ。
この文書は、Claude がこのリポジトリで作業するときの覚え書きです。個人の情報や鍵は書きません。

## 最初に読むもの
- 設計: `docs/DESIGN.md`。新しい画面の設計と承認済みの案: `docs/design/new-screens/DESIGN.md`。
- リリースの手順: `docs/RELEASING.md`。公開の経緯: `docs/RELEASE_PLAN.md`。
- 画面の言葉（11 言語）: `docs/LOCALIZATION.md`。人が Mac で確かめる一覧: `docs/MANUAL_CHECK.md`。
- Apple のアプリのビルド・署名・公証の共通基盤は `kajisho5/runway`（`docs/playbook.md`）。

## 決まり
- 画面のあるものは、設計書 → デザイン 3 案 → 承認 → 実装の順。承認の前に実装しない。
- 用語: 「右クリック」「コンテキストメニュー」は使わない（"Control-click" と "shortcut menu"、「Control キーを押しながらクリック」「ショートカットメニュー」）。「版」は使わず「バージョン」。
- 既定の言語は英語。文言は 11 言語すべてに入れる（`python3 Scripts/check-localization.py`）。
- テストデータは架空の名前だけ（sample-shop、Test User など）。
- 完全に手元で動く。アプリのコードから通信しない（`python3 Scripts/check-network-use.py`）。
- 日本語の文書は Yomiyasu（`nanaism/yomiyasu`）で整える。
- 他社の製品の名前を、Issue や文書に書かない。

## 確認のしかた
- Linux で確かめられるのは、パッケージ（`Packages/TerrapinCore`・`TerrapinIPC` の `swift test`）と `Scripts/tests`（`python3 -I -m unittest discover -s Scripts/tests`）だけ。アプリ・Finder 拡張・画面テストは `swiftc -parse`（文法）まで。型と画面は、PR の Mac での確認（GitHub Actions）で確かめる。
- 画面の絵は、PR の「画面一覧」の成果物（gallery）で見る。README とサイトの絵は `Scripts/update-screenshots.py` で取り込む。

## Mac の確認でだけ落ちる、よくある原因
- XCTestCase は Mac では NSObject を継ぐ。テストクラスのプロパティに `hash`・`description` などの名前を使わない。
- Mac の一時フォルダは `/var` が `/private/var` へのリンク。git は実際のパスを返す。テストでパスを比べるときは `realpath(3)` でそろえる（`URL.resolvingSymlinksInPath` は、実在するかどうかで結果が変わる）。
- macOS の git は `core.precomposeunicode=true` だと、引数の文字を合成済み（NFC）に直す。パスを設定に書く操作は、バイトが変わらないようにする（`Config/SafeDirectory.swift`）。
- 画面テストの実行役はサンドボックスの中にいる。実行役が書いたスクリプトには隔離の印が付き、アプリの動かす git は直接実行できない。`/bin/sh <パス>` の形で渡す。
- 文字列の識別子での問い合わせは 128 文字まで。長い識別子は `identified(_:in:)`・`anyElement` を使う。
- 「あるか確かめる」と「読む」を 2 回の git の実行に分けると、そのあいだにアプリが変えて食い違う。1 回で済ませる。
- Mac の git は新しい（2.56 系）。`update-ref --stdin` の `verify` だけの取り引きは、HEAD の reflog に中身が 0 の行を残した。
- 確認用の Mac に、許可を求めるダイアログ（ローカルネットワーク、通知など）を出さない。出ると、ほかの画面テストのクリックを覆って落とす。
- テスト用のサーバーで Python の `http.server` を使うときは、`server_bind` で名前を逆に引かせない（標準の作りは `socket.getfqdn` を呼び、Mac の実行機で止まってローカルネットワークの許可の窓を出した。`Scripts/test-git-http-server.py` の `LoopbackHTTPServer`）。窓が出たかは `Scripts/check-system-dialogs.sh` で判定できる。

## リリース
- バージョンを上げる変更（`Config/Base.xcconfig` の `MARKETING_VERSION`）が main に入ると、署名・公証・疎通確認を経て自動で公開される。道具は `Scripts/bump-version.py`。
- Claude の作業環境からは、タグを送る操作と、リリースを作る・直す・消す操作が拒否される（HTTP 403）。公開はワークフローが行う。手動で始めるときは、`release.yml` を `release_tag`（と `publish`）つきで実行する。リリースやタグを消すのは、持ち主が GitHub の画面で行う。
- Homebrew の tap は `kajisho5/homebrew-tap`。毎日 1 回、公開されたリリースを自分で拾う。
