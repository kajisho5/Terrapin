# Terrapin

macOS の Finder に Git の状態バッジと右クリックメニューを追加する、ネイティブ・オープンソースの Git クライアント（開発中）。

現在は **Phase 0**（骨格と、Finder 拡張 ⇄ 本体アプリの通信確認）の段階で、Git 操作はまだできません。

## 構成
| 場所 | 役割 |
|---|---|
| `App/` | 本体アプリ（メニューバー常駐、通信の待ち受け、設定画面） |
| `FinderSyncExtension/` | Finder 拡張（バッジ表示と右クリックメニューのみ） |
| `Packages/TerrapinCore/` | Git まわりのロジック（画面なしでテスト可能） |
| `Packages/TerrapinIPC/` | 本体と拡張で共有する通信の定義 |
| `docs/` | 設計書（`DESIGN.md`、`PHASE0_SPEC.md`）とデザイン見本 |

## ビルド
macOS 14 以降、Xcode、[XcodeGen](https://github.com/yonaskolb/XcodeGen) が必要です。

```sh
brew install xcodegen
./Scripts/generate.sh        # Terrapin.xcodeproj を作る（手で編集しない）
./Scripts/build.sh           # build/Build/Products/Debug/Terrapin.app ができる
./Scripts/smoke-test.sh build/Build/Products/Debug/Terrapin.app   # 通信確認
```

パッケージ単体のテスト:

```sh
swift test --package-path Packages/TerrapinCore
swift test --package-path Packages/TerrapinIPC
```

## 動作を確認した環境
GitHub Actions の Mac の実行機で確認しています（2026-11-29）。持ち主は Mac を持っていません。

| 環境 | 確認できたこと | 備考 |
|---|---|---|
| macOS 26.7.2 / Xcode 26.6 / Swift 6.3.3 | テスト・ビルド・疎通確認・画面操作 | git 2.56.1。TerrapinCore 837 件、TerrapinIPC 34 件、画面操作 68 本が成功 |
| macOS 15.8.2 / Xcode 16.4 / Swift 6.1.2 | テスト・ビルド・疎通確認 | 付属の git 2.39.5 (Apple Git-154) |
| macOS 14 | **未確認** | GitHub の実行機が 2026-11-02 に提供終了 |

- 何をどこまで確かめたか、確かめられていないことは [docs/VERIFICATION.md](docs/VERIFICATION.md) にあります。
- Mac の実機で人が確かめる手順は [docs/MANUAL_CHECK.md](docs/MANUAL_CHECK.md) にあります（20 分ほど）。

## アプリを移動・更新したとき
メニューバーに常駐する部分（常駐サービス）は、登録したときのアプリの場所から起動されます。アプリを移動したり新しいバージョンに置き換えたりした後は、新しい Terrapin を一度開いてください。動いている常駐サービスの場所とバージョンを確かめ、違っていれば自動で登録し直します。設定画面の「一般」→「常駐サービス」→「登録し直す」でも同じことができます。

## アンインストール
1. 常駐サービスの登録を解除する（動いている常駐サービスも終了します）。

   ```sh
   /Applications/Terrapin.app/Contents/MacOS/Terrapin --unregister-agent
   ```
2. Terrapin の Finder 拡張をオフにする（設定画面「一般」の「拡張機能の設定を開く…」で開く画面）。
3. `Terrapin.app` をゴミ箱に入れる。
4. 設定も消す場合: `defaults delete com.seventh-well.terrapin`

確認用のコマンド: `--agent-identity`（動いている常駐サービスの場所とバージョンを表示し、このアプリと同じなら終了コード 0）、`--reregister-agent`（登録を解除してから登録し直す）。

## 配布用のビルド（署名・公証）
`.github/workflows/release.yml` が、[kajisho5/runway](https://github.com/kajisho5/runway) の共通ワークフローで Developer ID 署名と Apple の公証を行い、dmg を作ります。そのあと、できた dmg のアプリで疎通確認まで自動で行います。

- 手動実行: Actions →「release」→「Run workflow」。dmg は実行結果の Artifacts に出ます。
- `v0.1.0` のようなタグを付けると、GitHub のリリースに dmg が添付されます。

証明書が無い環境では仮署名でビルドされます。自分の証明書で署名する場合は `Config/Local.xcconfig.example` を `Config/Local.xcconfig` にコピーして Team ID を書いてください。
