# 開発への参加

Issue と Pull Request を歓迎します。まだ公開前なので、返事や取り込みには時間がかかることがあります。

## ビルドとテスト
Mac での手順です。macOS 14 以降、Xcode、[XcodeGen](https://github.com/yonaskolb/XcodeGen) が要ります。

```sh
brew install xcodegen
./Scripts/generate.sh                                   # Terrapin.xcodeproj を作る（手で編集しない。元は project.yml）
./Scripts/build.sh                                      # アプリをビルドする
swift test --package-path Packages/TerrapinCore         # Git まわりのテスト
swift test --package-path Packages/TerrapinIPC          # 本体と拡張の通信の定義のテスト
./Scripts/smoke-test.sh build/Build/Products/Debug/Terrapin.app smoke-output   # 疎通確認
./Scripts/ui-test.sh                                    # 画面操作のテスト（XCUITest）
```

2 つのパッケージ（TerrapinCore、TerrapinIPC）は Linux でもテストできます。アプリと Finder 拡張のビルドは Mac が要ります。CI（`.github/workflows/ci.yml`）が同じ確認を GitHub Actions の Mac で行います。

設計と決まりごとは [docs/DESIGN.md](docs/DESIGN.md) にあります。

## Issue
[Issues](https://github.com/kajisho5/Terrapin/issues) に、次を書いてください。
- Mac の OS のバージョンと、Terrapin のバージョン。
- 何をしたか、何が起きたか、どうなるはずだったか。
- 画面の写真やログを付けるときは、個人の名前、メールアドレス、パスワード、鍵が写っていないことを確かめてください。

脆弱性は Issue に書かず、[SECURITY.md](SECURITY.md) の方法で報告してください。

## Pull Request
- 変更は小さく、1 つの目的にしてください。大きな変更は、先に Issue で相談してください。
- 上のテストを通してください。画面を変えるときは、画面操作のテストを足すか、直してください。
- 既存の書き方に合わせてください（Swift 5 モード、モデルは `@Observable`、書き込みの Git 操作は順番待ちの `writeQueue` を通す、画面には `.accessibilityIdentifier` を付ける）。
- 貢献された内容は、このリポジトリと同じ [Apache License 2.0](LICENSE) で提供されるものとします。

## 文言の決まり
- 画面の文言とドキュメントは日本語です。操作の名前は、右クリックのメニューに合わせて英語のままにします（Commit、Pull など）。
- バージョンを指す語は「バージョン」に統一します（コメントでも同じです）。
- 事実だけを書きます。確かめていないことを、できたように書きません。
- テストの例やドキュメントの例には、架空の名前（sample-shop、Test User、example.com など）だけを使います。実在の人名・社名・メールアドレスは書きません。
