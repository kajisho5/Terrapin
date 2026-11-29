# Terrapin

<img src="docs/design/icons/final/app-128.png" width="96" height="96" alt="Terrapin のアイコン（上から見た甲羅。いちばん前の甲板が黄）">

macOS の Finder から Git を使うための、ネイティブの Git クライアントです（開発中）。

Finder のファイルとフォルダに Git の状態のバッジを出し、右クリックのメニューから Commit・Pull・Push・Log などの画面を開きます。
メニューバーに常駐する本体アプリと、Finder 拡張の 2 つでできています。Git の操作は、Mac に入っている `git` をそのまま呼びます。
TortoiseGit の使い勝手を手本にしていますが、TortoiseGit とは無関係の別のソフトです。TortoiseGit のコードや画像、名前やロゴは使っていません。

![Commit の画面](docs/design/phase3-ci-commit.png)

## できること
| 分類 | 主な機能 |
|---|---|
| Finder | 状態のバッジ（変更・追加・競合・未追跡・無視など）、右クリックのメニュー、ツールバーのメニュー（ブランチと上流との差） |
| 日々の操作 | Commit（ハンク単位の選択を含む）、Diff、Pull / Push / Fetch / Sync、Revert、Add、Stash、Clean up、Clone、Init |
| 履歴 | Show Log、Reflog、Blame、Revision Graph、Repo-browser、Bisect |
| ブランチと参照 | Switch / Checkout、ブランチ・タグの作成、Merge、対話式の Rebase、Cherry-pick、途中の操作の続行・中止、競合の解決 |
| そのほか | Submodule、Worktree、Git LFS、パッチの作成と適用、Export、Remotes、クライアント側フック、認証の入力（askpass） |

## 動作を確認した環境
GitHub Actions の Mac の実行機で確認しています（2026-11-29）。持ち主は Mac を持っていません。

| 環境 | 確認できたこと | 備考 |
|---|---|---|
| macOS 26.7.2 / Xcode 26.6 / Swift 6.3.3 | テスト・ビルド・疎通確認・画面操作 | git 2.56.1。TerrapinCore 837 件、TerrapinIPC 34 件、画面操作 68 本が成功 |
| macOS 15.8.2 / Xcode 16.4 / Swift 6.1.2 | テスト・ビルド・疎通確認 | 付属の git 2.39.5 (Apple Git-154) |
| macOS 14 | **未確認** | GitHub の実行機が 2026-11-02 に提供終了 |

## 入れ方
公開の準備中です。まだ配布していません。

ビルドは GitHub Actions で行っています。
- `.github/workflows/ci.yml`: パッケージのテスト、アプリのビルド、疎通確認、安定性の確認、画面操作のテスト。
- `.github/workflows/release.yml`: Developer ID の署名と Apple の公証をして dmg を作り、その dmg のアプリで疎通確認をします（[kajisho5/runway](https://github.com/kajisho5/runway) の共通ワークフロー）。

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

![Finder のバッジ](docs/design/phase2-ci-badges.png)

アプリを移動したり、新しいバージョンに置き換えたりしたあとは、新しい Terrapin を一度開いてください。常駐サービスの場所とバージョンが違えば、自動で登録し直します（設定の「一般」→「常駐サービス」→「登録し直す」でも同じです）。

## アンインストール
1. 常駐サービスの登録を解除する（動いている常駐サービスも終了します）。

   ```sh
   /Applications/Terrapin.app/Contents/MacOS/Terrapin --unregister-agent
   ```
2. Terrapin の Finder 拡張をオフにする（設定画面「一般」の「拡張機能の設定を開く…」で開く画面）。
3. `Terrapin.app` をゴミ箱に入れる。
4. 設定も消す場合: `defaults delete com.seventh-well.terrapin`

確認用のコマンド: `--agent-identity`（動いている常駐サービスの場所とバージョンを表示し、このアプリと同じなら終了コード 0）、`--reregister-agent`（登録を解除してから登録し直す）。

## 通信について
Terrapin が自分から通信するのは、新しいバージョンの確認だけです。1 日に 1 回まで、GitHub の公開リリースの情報（`https://api.github.com/repos/kajisho5/Terrapin/releases/latest`）を普通の GET で問い合わせます。User-Agent は `Terrapin/<バージョン>` で、利用者やリポジトリの情報は送りません。設定の「一般」→「新しいバージョン」で止められます（Git の Pull・Push などの通信は、Mac の `git` が行います）。

## ライセンス
[Apache License 2.0](LICENSE) です。著作権は SEVENTHWELL にあります（[NOTICE](NOTICE)）。同梱している第三者の部品は無く、詳しくは [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md) にあります。
「Terrapin」の名前の使用は、このライセンスでは許諾していません。

## 文書
- [docs/DESIGN.md](docs/DESIGN.md): 詳細設計書。作りと決まりごと。
- [docs/VERIFICATION.md](docs/VERIFICATION.md): 何をどこまで確かめたか。確かめられていないこと。
- [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md): Mac の実機で人が確かめる手順（20 分ほど）。
