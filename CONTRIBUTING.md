# Contributing

[日本語](#開発への参加)

Issues and pull requests are welcome. Replies and merges may take some time.

## Building and testing
These steps are for a Mac. You need macOS 14 or later, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
./Scripts/generate.sh                                   # creates Terrapin.xcodeproj (don't edit it by hand; the source is project.yml)
./Scripts/build.sh                                      # builds the app
swift test --package-path Packages/TerrapinCore         # tests for the Git layer
swift test --package-path Packages/TerrapinIPC          # tests for the definitions of communication between the app and the extension
python3 -I Scripts/check-network-use.py              # 自分から通信する箇所が UpdateNotifier だけかを調べる（試験: python3 -I -m unittest discover -s Scripts/tests）
./Scripts/smoke-test.sh build/Build/Products/Debug/Terrapin.app smoke-output   # smoke test
./Scripts/ui-test.sh                                    # UI tests (XCUITest)
```

The two packages (TerrapinCore and TerrapinIPC) can also be tested on Linux. Building the app and the Finder extension requires a Mac. CI (`.github/workflows/ci.yml`) runs the same checks on a GitHub Actions Mac.

CI splits the UI tests into three groups that run on three machines in parallel. The groups are listed in `Scripts/ui-test-groups.txt`. A new test class needs no entry there: the last group runs every class that the file does not name.

The design and the rules are in [docs/DESIGN.md](docs/DESIGN.md) (in Japanese).

## Issues
In [Issues](https://github.com/kajisho5/Terrapin/issues), please include:
- Your macOS version and Terrapin version.
- What you did, what happened, and what you expected to happen.
- If you attach screenshots or logs, make sure they don't show personal names, email addresses, passwords or keys.

Don't write vulnerabilities in Issues; report them as described in [SECURITY.md](SECURITY.md).

## Pull requests
- Keep each change small and focused on one purpose. For large changes, discuss them in an issue first.
- Make sure the tests above pass. If you change the interface, add or update UI tests.
- If you change how something looks (colours, type, spacing, the badges, the icon, the logo or the site), update [design-system/](design-system/README.md) first: edit `tokens.json`, then run `python3 design-system/build.py`.
- Follow the existing style (Swift 5 mode, `@Observable` models, Git operations that write go through the `writeQueue`, and interface elements get an `.accessibilityIdentifier`).
- Contributions are provided under the [Apache License 2.0](LICENSE), the same license as this repository.

## Releases
- Write the changes users will notice under `## Unreleased` (English half) and `## 未公開` (Japanese half) at the top of [CHANGELOG.md](CHANGELOG.md). If the sections are not there, `python3 Scripts/bump-version.py --start-unreleased` creates them.
- Do not change `MARKETING_VERSION` in `Config/Base.xcconfig` in an ordinary pull request. When a change to that file is merged into `main`, the `release` workflow publishes that version. The steps for a release are in [docs/RELEASING.md](docs/RELEASING.md).

## Wording rules
- The interface is in English (the default), Japanese, German, French, Spanish, Chinese (Simplified and Traditional), Korean, Portuguese (Brazil), Italian and Russian; the documents are in Japanese. The names of operations stay in English to match the shortcut menu (Commit, Pull and so on).
- In the code, interface text is written in Japanese, and the English (and any other language) lives in the String Catalogs (`.xcstrings`). To fix a translation or add a language, follow [docs/LOCALIZATION.md](docs/LOCALIZATION.md) and run `python3 Scripts/check-localization.py`. Improvements to the translations are welcome.
- The screenshots in the README and on the website are taken by the `gallery` CI job. To refresh them, follow "README と紹介サイトの画面の絵" in [docs/LOCALIZATION.md](docs/LOCALIZATION.md) (in Japanese) and copy them with `python3 Scripts/update-screenshots.py --language en` (or `--language ja` for the Japanese windows).
- Words that refer to a version are written as 「バージョン」 (this applies to comments too).
- Write only facts. Don't write that something works if it hasn't been checked.
- In test examples and document examples, use only fictitious names (sample-shop, Test User, example.com and so on). Don't write real people's names, company names or email addresses.

---

# 開発への参加

[English](#contributing)

Issue と Pull Request を歓迎します。返事や取り込みには時間がかかることがあります。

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

2 つのパッケージ（TerrapinCore、TerrapinIPC）は Linux でもテストできます。アプリと Finder 拡張のビルドには Mac が要ります。CI（`.github/workflows/ci.yml`）が同じ確認を GitHub Actions の Mac で行います。

CI は画面操作のテストを 3 組に分け、3 台の実行機で並べて動かします。組の中身は `Scripts/ui-test-groups.txt` にあります。テストクラスを足すときは、このファイルに書かなくてもかまいません。名前のないクラスは最後の組が全部動かします。クラスの名前を変える・消すときは、このファイルの名前も合わせてください（合っていないと `Scripts/tests` の試験が失敗します）。

設計と決まりごとは [docs/DESIGN.md](docs/DESIGN.md) にあります。

## Issue
[Issues](https://github.com/kajisho5/Terrapin/issues) に、次を書いてください。
- Mac の OS のバージョンと、Terrapin のバージョン。
- 何をしたか、何が起きたか、どうなるはずだったか。
- 画面の写真やログを付けるときは、個人の名前、メールアドレス、パスワード、鍵が写っていないことを確かめてください。

脆弱性は Issue に書かず、[SECURITY.md](SECURITY.md) の方法で報告してください。

## Pull Request
- 変更は小さくし、目的を 1 つにしてください。大きな変更は先に Issue で相談してください。
- 上のテストを通してください。画面を変えるときは、画面操作のテストを足すか、直してください。
- 見た目（色、書体、余白、バッジ、アイコン、ロゴ、サイト）を変えるときは、先に [design-system/](design-system/README.md) を直してください。`tokens.json` を直してから、`python3 design-system/build.py` を実行します。
- 既存の書き方に合わせてください（Swift 5 モード、モデルは `@Observable`、書き込みの Git 操作は順番待ちの `writeQueue` を通す、画面には `.accessibilityIdentifier` を付ける）。
- 貢献された内容はこのリポジトリと同じ [Apache License 2.0](LICENSE) で提供されるものとします。

## リリース
- 利用者に見える変更は [CHANGELOG.md](CHANGELOG.md) の先頭の `## Unreleased`（英語の半分）と `## 未公開`（日本語の半分）に書いてください。節が無ければ、`python3 Scripts/bump-version.py --start-unreleased` で作れます。
- ふだんの Pull Request では、`Config/Base.xcconfig` の `MARKETING_VERSION` を変えないでください。このファイルの変更が `main` に入ると、`release` のワークフローがそのバージョンを公開します。リリースの手順は [docs/RELEASING.md](docs/RELEASING.md) にあります。

## 文言の決まり
- 画面の言葉は英語（既定）、日本語、ドイツ語、フランス語、スペイン語、中国語（簡体・繁体）、韓国語、ポルトガル語（ブラジル）、イタリア語、ロシア語で、ドキュメントは日本語です。操作の名前はショートカットメニューに合わせて英語のままにします（Commit、Pull など）。
- コードの中の画面の文は日本語で書き、英語（とほかの言語）の訳は String Catalog（`.xcstrings`）に置きます。訳を直すときや言語を足すときは、[docs/LOCALIZATION.md](docs/LOCALIZATION.md) の手順に従い、`python3 Scripts/check-localization.py` で確かめてください。訳の改善を歓迎します。
- README と紹介サイトの画面の絵は CI の `gallery` ジョブが撮ったものを使います。新しくするときは [docs/LOCALIZATION.md](docs/LOCALIZATION.md) の「README と紹介サイトの画面の絵」の手順に従い、`python3 Scripts/update-screenshots.py --language ja`（英語の画面は `--language en`）で写してください。
- バージョンを指す語は「バージョン」に統一します（コメントでも同じです）。
- 事実だけを書きます。確かめていないことを、できたように書きません。
- テストの例やドキュメントの例には、架空の名前（sample-shop、Test User、example.com など）だけを使います。実在の人名・社名・メールアドレスは書きません。
