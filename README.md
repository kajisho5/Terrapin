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

証明書が無い環境では仮署名でビルドされます。自分の証明書で署名する場合は `Config/Local.xcconfig.example` を `Config/Local.xcconfig` にコピーして Team ID を書いてください。
