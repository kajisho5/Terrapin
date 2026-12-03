# Terrapin

[English](README.md)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/design/logo/final/png/horizontal-dark@2x.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/design/logo/final/png/horizontal-light@2x.png">
    <img alt="Terrapin" src="docs/design/logo/final/png/horizontal-light@2x.png" width="320">
  </picture>
</p>

[![CI](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml/badge.svg)](https://github.com/kajisho5/Terrapin/actions/workflows/ci.yml)
[![ライセンス: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

Finder のファイルに Git の状態バッジを出し、ショートカットメニューから Commit や Log を開ける、macOS 用の Git クライアントです。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/commit-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/commit-light.png">
  <img alt="sample-shop の Commit の画面。左にファイルの一覧、右に選んだファイルの差分、下にコミットメッセージの欄" src="docs/screenshots/commit-light.png">
</picture>

この README の画面は 2026-12-01 に GitHub Actions の Mac の実行機で撮った（実行 46557611186）、本物のアプリの画面です。見本のリポジトリ `sample-shop` を開いていて、画面の表示は日本語です（ほかの言語の Mac では、同じ画面がその言語で出ます。Terrapin に無い言語なら英語で出ます）。GitHub の表示の明暗に合わせて、ライトとダークの画面を出し分けます。Revision Graph の画面は、長いブランチ名が画面の中で短く切られなくなってから載せます。

## どんなソフトか
Finder のファイルとフォルダに、変更・追加・競合・未追跡などの状態のバッジを出します。Control キーを押しながらクリック（2 本指でクリック、またはマウスの副ボタンでも同じ）して開くショートカットメニューや、ツールバーのボタンから、Commit・Diff・Pull・Push・Log などの専用の画面を開けます。Mac で TortoiseGit のように Finder から Git を使うための道具です。

メニューバーに常駐する本体アプリと、Finder 拡張の 2 つでできています。Git の操作は Mac に入っている `git` をそのまま呼びます。
画面の言葉は英語、日本語、ドイツ語、フランス語、スペイン語、中国語（簡体・繁体）、韓国語、ポルトガル語（ブラジル）、イタリア語、ロシア語です。Mac の言語に合わせて出て、ここに無い言語の Mac では英語で出ます。英語と日本語のほかの 9 言語は Claude が訳したもので、その言語を母語とする人の確認はまだです。訳の改善を歓迎します。Terrapin だけ別の言語にしたいときは、システム設定の「一般」＞「言語と地域」＞「アプリケーション」で選びます。Git の操作の名前（Commit、Pull など）は、どの言語でも英語のままです。訳の直し方と言語の足し方は [docs/LOCALIZATION.md](docs/LOCALIZATION.md) にあります。
TortoiseGit の使い勝手を手本にしていますが、TortoiseGit とは無関係の別のソフトです。TortoiseGit のコードや画像、名前やロゴは使っていません。

Finder から離れずに Git を使いたい人や、ターミナルの `git` は使えても、差分の確認や履歴の調査、競合の解決は画面でやりたい人に向けたソフトです。

## できること
実装してあり、`docs/VERIFICATION.md` にあるとおり自動の確認を通っているものです。Finder のショートカットメニューを実際に押す操作などは未確認です（下の「いまの状態」）。

| 分類 | 主な機能 |
|---|---|
| Finder | 状態のバッジ（変更・追加・競合・未追跡・無視など）、ショートカットメニュー（Git の操作と、ファイルやフォルダのリモートのページを開く・リンクをコピー）、ツールバーのメニュー（ブランチと上流との差） |
| 日常の操作 | Commit（ハンク単位の選択を含む）、Pull / Push / Fetch / Sync、Revert、Add、Stash、Clean up、Clone、Init、時間のかかった操作が終わったときの通知（設定でオンにしたときだけ） |
| 履歴と差分 | Diff、Show Log、Reflog、Blame（選んだ行の履歴も見られる）、Revision Graph、Repo-browser、Bisect |
| ブランチと統合 | Switch / Checkout、ブランチ・タグの作成、Merge、対話式の Rebase、Cherry-pick、途中の操作の続行・中止、競合の解決、取り込み済みの手元のブランチの掃除（消したあと元に戻せる）、Terrapin で行った直前の操作の取り消し（戻るものを確かめてから） |
| リモート | Remotes の追加・変更・削除、認証の入力（askpass） |
| そのほか | Submodule、Worktree、Git LFS、パッチの作成と適用（クリップボードの差分も当てられる。Stash はパッチとして保存できる）、Export、クライアント側フック、git が動かすフックの一覧（見るだけ） |

Clone では過去のファイルの中身を後で取る（`--filter=blob:none`）ことと、履歴を浅く取る（`--depth`）ことを選べます。設定の「高速化」タブではリポジトリを定期的な手入れ（`git maintenance`）に登録できます。登録は自動ではしません。

Diff はファイルの変更を 1 列（Unified）か左右に並べて（Side by Side）表示します。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/diff-unified-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/diff-unified-light.png">
  <img alt="Diff の画面。左に変更のあるファイル、右に選んだファイルの差分（Unified）" src="docs/screenshots/diff-unified-light.png">
</picture>

Check for Modifications は、変更・追加・未追跡のファイルの一覧を、ブランチと上流との差と一緒に出します。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/status-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/status-light.png">
  <img alt="Check for Modifications の画面。ファイルごとの状態と、右に選んだファイルの差分" src="docs/screenshots/status-light.png">
</picture>

対話式の Rebase ではコミットごとに Pick や Squash などの操作を選び、順番を入れ替えられます。上に積んだブランチも一緒に動かせます（`--update-refs`。git 2.38 以降）。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/rebase-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/rebase-light.png">
  <img alt="Rebase の画面。ブランチの 3 つのコミットと、それぞれの操作の選択と上下に動かすボタン" src="docs/screenshots/rebase-light.png">
</picture>

Show Log は、コミットをブランチとタグのラベルと枝分かれの図と一緒に一覧にします。HEAD は黄のラベルで示します。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/log-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/log-light.png">
  <img alt="Log の画面。枝分かれの図と、HEAD・main・origin/main・v1.0 のタグ・feature/payment のラベルが付いたコミットの一覧。下に選んだコミットの詳細と差分" src="docs/screenshots/log-light.png">
</picture>

マージが競合で止まったときは、競合の解決の画面で、競合ごとに相手側と自分側を並べて見て、どちらか、または両方を選べます。結果は下に出ます。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/merge-editor-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/merge-editor-light.png">
  <img alt="README.md の競合の解決の画面。相手側と自分側を左右に並べ、競合ごとに使う側を選ぶボタンと、下に結果" src="docs/screenshots/merge-editor-light.png">
</picture>

## 動く環境
- 対象は macOS 14 以降です。
- Mac に `git` が必要です（Xcode のコマンドラインツール、または Homebrew の git）。
- 確認できたのは macOS 15.8.2 と macOS 26.7.2 です（GitHub Actions、2026-11-29）。macOS 14 は、GitHub の実行機の提供が終わったため未確認です。

| 環境 | 確認できたこと |
|---|---|
| macOS 26.7.2 / Xcode 26.6 | テスト・ビルド・疎通確認・画面操作（TerrapinCore 837 件、TerrapinIPC 34 件、画面操作 68 本が成功） |
| macOS 15.8.2 / Xcode 16.4 | テスト・ビルド・疎通確認 |
| macOS 14 | 未確認 |

## 入れ方
[最新のリリース](https://github.com/kajisho5/Terrapin/releases/latest)から `Terrapin-<バージョン>.dmg` をダウンロードして開き、Terrapin を「アプリケーション」フォルダに入れます。アプリは Developer ID で署名し、Apple の公証を受けています。入れたあとは下の「使い始め」に進んでください。

[Homebrew](https://brew.sh) で入れるときは `brew install --cask kajisho5/tap/terrapin` です。tap は 1 日 1 回、新しいリリースを見に行きます。そのため、新しいバージョンが入るまで 1 日ほどかかることがあります。Homebrew からのインストールは Mac ではまだ確かめていません。

ビルドは GitHub Actions で行っています。
- `.github/workflows/ci.yml`: パッケージのテスト、アプリのビルド、疎通確認、安定性の確認、画面操作のテスト。
- `.github/workflows/release.yml`: Developer ID で署名し、Apple の公証を受けて dmg を作り、その dmg のアプリで疎通確認をします（[kajisho5/runway](https://github.com/kajisho5/runway) の共通ワークフロー）。バージョンを上げる変更が `main` に入ったときは、GitHub のリリースの公開まで行います（[docs/RELEASING.md](docs/RELEASING.md)）。

手元の Mac でビルドするときは、macOS 14 以降、Xcode、[XcodeGen](https://github.com/yonaskolb/XcodeGen) が要ります。

```sh
brew install xcodegen
./Scripts/generate.sh        # Terrapin.xcodeproj を作る（手で編集しない）
./Scripts/build.sh           # build/Build/Products/Debug/Terrapin.app ができる
```

## 使い始め
1. `Terrapin.app` を開きます。メニューバーに亀のアイコンが出ます。
2. アイコンから「設定…」を開き、「一般」の「拡張機能の設定を開く…」で Terrapin の Finder 拡張をオンにします。
3. 設定の「フォルダ」タブで「フォルダを追加…」を押し、リポジトリを置いているフォルダを足します。バッジとメニューは、このフォルダの中だけに出ます。

設定の「バッジ」タブでは、未追跡のファイルがあるフォルダにも「未追跡」を出すかと、無視されたファイルにバッジを付けるかを選べます。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-badges-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings-badges-light.png">
  <img alt="設定の「バッジ」タブ。未追跡のフォルダと無視されたファイルの 2 つのスイッチ" src="docs/screenshots/settings-badges-light.png">
</picture>

アプリを移動したり、新しいバージョンに置き換えたりしたあとは、新しい Terrapin を一度開いてください。常駐サービスの場所とバージョンが違えば、自動で登録し直します（設定の「一般」→「常駐サービス」→「登録し直す」でも同じです）。


## コマンドライン
ターミナルで `terrapin commit` や `terrapin log <パス>` と打つと、Terrapin の画面が開きます。`terrapin status --json` は、ブランチ、上流との差、変更の数、途中の操作を出します。コマンドがするのは画面を開くことと状態を読むことだけで、自分でコミットや Push はしません。Homebrew で入れれば PATH に入り、dmg から入れたときは設定の「一般」の「コマンドラインツール」に PATH に足す 1 行が出ます。使い方は [docs/CLI.md](docs/CLI.md) にあります。

## ショートカット
Mac のショートカット App に、Terrapin のアクションが 2 つ出ます。「リポジトリの状態を取得」はブランチ、変更の数、上流との差を返します。「Terrapin の画面を開く」は Commit、Log、Diff などの画面を開きます。コマンドと同じく、するのは状態を読むことと画面を開くことだけで、自分でコミットや Push はしません。ショートカット App からの実行はまだ Mac で確かめていません。使い方は [docs/SHORTCUTS.md](docs/SHORTCUTS.md) にあります。

## サービス
Finder でファイルやフォルダを Control キーを押しながらクリックし、「サービス」から「Terrapin で Commit を開く」「Terrapin で Diff を開く」「Terrapin で Log を開く」を選べます。監視フォルダの外など、Finder のバッジと Terrapin のメニューが出ないフォルダでも使えます。Finder からの操作はまだ Mac で確かめていません。

## リポジトリの設定にあるプログラムの扱い
Terrapin が自分で状態を読むとき（Finder のバッジのため）は、そのリポジトリの設定に書かれたプログラム（`core.fsmonitor` のフック、`filter.<名前>.clean` / `smudge` / `process`）を動かしません。設定の「高速化」タブでそのリポジトリを信頼すれば使うようになり、信頼は Terrapin の設定に保存します。Commit や Pull など自分で始めた操作は、ターミナルの git と同じ動きです。

## いまの状態
公開したバージョンは [Releases のページ](https://github.com/kajisho5/Terrapin/releases)にあります。Mac の実機での手動確認はまだ済んでいません。次のことは未確認です。

- Finder のショートカットメニューとツールバーのボタンを実際に押す操作
- ブランチの切り替えやコミットのあと、Finder のバッジが変わる様子の目視
- 認証つきの通信（HTTPS のパスワード、ssh の鍵のパスフレーズ、ホスト鍵の確認）
- アプリを移動・置き換えたときの、常駐サービスの登録し直し
- ショートカット App からのアクションの実行
- Finder の「サービス」から画面を開く操作
- macOS 14 での動作、長時間の安定性

全部の一覧は [docs/VERIFICATION.md](docs/VERIFICATION.md)、人が Mac で確かめる手順は [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md) にあります。

## アンインストール
1. 常駐サービスの登録を解除する（動いている常駐サービスも終了します）。

   ```sh
   /Applications/Terrapin.app/Contents/MacOS/Terrapin --unregister-agent
   ```
2. 設定画面の「一般」で「拡張機能の設定を開く…」を押し、開いた画面で Terrapin の Finder 拡張をオフにする。
3. `Terrapin.app` をゴミ箱に入れる。
4. 設定も消す場合: `defaults delete com.seventh-well.terrapin`

確認用のコマンド: `--agent-identity`（動いている常駐サービスの場所とバージョンを表示し、このアプリと同じなら終了コード 0）、`--reregister-agent`（登録を解除してから登録し直す）。

## 通信について
Terrapin は初期設定では自分から通信しません。自分から通信するのは、設定で新しいバージョンの確認をオンにしたときだけです。

### 新しいバージョンの確認
設定の「一般」→「新しいバージョン」にある「新しいバージョンを自動で確認する」は、初期設定でオフです。オンにすると、1 日に 1 回まで、GitHub の公開リリースの情報（`https://api.github.com/repos/kajisho5/Terrapin/releases/latest`）を普通の GET で問い合わせます。オフのあいだは問い合わせません。「今すぐ確認」は押したときだけ同じ問い合わせをします。

- 送るもの: 要求そのものと、Terrapin が付ける 3 つの見出し（`User-Agent: Terrapin/<バージョン>`、`Accept`、`Accept-Language: en`）だけです。どの通信とも同じく、GitHub には利用者の IP アドレスが届きます。クッキーも手元の保存（キャッシュ）も使いません。
- 送らないもの: 利用者の名前、リポジトリの名前や中身、フォルダの場所、Mac の情報、利用者を見分ける番号。
- 結果: 新しいバージョンがあれば、メニューバーのメニューに知らせを出すだけです。ダウンロードも入れ替えもしません。

### 利用者の操作で Mac の git が行う通信
Clone、Fetch、Pull、Push、Sync、Submodule の更新、Git LFS の取得とロック、git svn は、利用者が画面で操作したときに、Mac の `git` が行います。接続先と認証は、git・ssh・credential helper の設定のとおりです。認証の入力は Terrapin の窓で受けて git に渡しますが、保存はしません。

Terrapin が自分で Fetch などを動かすことはありません。git が自分で通信するのは、次の 2 つの場合です。

- 部分クローンのリポジトリ（Clone の画面で「過去のファイルの中身は、必要になったときに取る」を選んだもの）では、Blame、差分の表示、変更内容の検索、過去のコミットへの切り替えのときに、git が足りない中身をリモートから取ります。Blame と Show Log の画面に、その案内を出します。
- 設定の「高速化」タブでリポジトリを定期的な手入れ（`git maintenance`）に登録すると、git が launchd から定期的に動きます。Terrapin から登録したときは、裏での Fetch（prefetch）をしない設定を書きます。`maintenance.prefetch.enabled` を自分で有効にしているリポジトリでは、定期的に通信が起きます。その行には「定期的に通信が起きます」と出します。

利用者が押したときだけ起きることが、ほかに 3 つあります。
- リリースのページや課題管理システムのリンクを、既定のブラウザで開きます。通信するのはブラウザです。
- Daemon の窓で `git daemon` を始めます。待ち受けは初期設定ではこのコンピュータの中だけです。
- 登録したクライアント側フックを実行します。フックが何をするかは、登録した利用者しだいです。

### ないもの
アクセス解析、クラッシュの報告、利用状況の送信はありません。Finder 拡張はサンドボックスの中で動き、通信の許可を持ちません。

### 確かめ方
`Scripts/check-network-use.py` が Swift のコードを走査し、通信の API が `App/Sources/UpdateNotifier.swift` のほかに無いことを調べます。CI でもプルリクエストごとに実行します。Mac の実機で通信を観測した確認はしていません。macOS 自体の通信と、Terrapin が起動する外部のプログラム（git が呼ぶ credential helper や ssh、環境変数を読むために起動後に 1 回だけ起動するログインシェルとその設定ファイル、クライアント側フック）は、この検査の外です。

## ライセンス
[Apache License 2.0](LICENSE) です。著作権は SEVENTHWELL にあります（[NOTICE](NOTICE)）。同梱している第三者の部品は無く、詳しくは [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md) にあります。
「Terrapin」の名前の使用は、このライセンスでは許諾していません。

## 文書
- [docs/DESIGN.md](docs/DESIGN.md): 詳細設計書。作りと決まりごと。
- [docs/VERIFICATION.md](docs/VERIFICATION.md): 何をどこまで確かめたか。確かめられていないこと。
- [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md): Mac の実機で人が確かめる手順（20 分ほど）。
- [docs/RELEASE_PLAN.md](docs/RELEASE_PLAN.md): 公開までの計画。
- [docs/RELEASING.md](docs/RELEASING.md): バージョンを公開する手順。
- [CHANGELOG.md](CHANGELOG.md): 変更履歴。
- [CONTRIBUTING.md](CONTRIBUTING.md): 開発への参加のしかた。
- [SECURITY.md](SECURITY.md): 脆弱性の報告のしかた。

## 不具合の報告
[Issues](https://github.com/kajisho5/Terrapin/issues) に書いてください。Mac の OS のバージョン、Terrapin のバージョン、再現の手順があると助かります。脆弱性は Issues に書かず、[SECURITY.md](SECURITY.md) の方法で報告してください。
