# 画面の言語（英語と日本語）

Issue #27。画面の言葉は英語と日本語です。Mac の言語が日本語の人には日本語、**それ以外の人には英語**で出ます（英語が既定）。
アプリ、Finder 拡張（メニューの項目・ツールバーのツールチップ）、Info.plist の利用目的の説明、
TerrapinCore・TerrapinIPC が作って画面に出る文（エラーの案内など）まで、全部を表（String Catalog）から引きます。

設定に言語の切り替えは置きません。Terrapin だけ別の言語にしたい人は、macOS のシステム設定「一般」＞「言語と地域」＞
「アプリケーション」で選びます（Apple の作法。[Mac の使用言語を変更する](https://support.apple.com/guide/mac-help/mh26684/mac)、
[「言語と地域」設定](https://support.apple.com/guide/mac-help/intl163/mac)）。開いているアプリは、終了して開き直すと切り替わります。

## 決めたこと（と理由）

### String Catalog（.xcstrings）を使う
- Xcode 15 から使える形式で、ビルドのときに従来の `.strings` と `.stringsdict` に変換されて `<言語>.lproj` に入る。
  そのため、対応 OS（macOS 14）を上げなくてよい。WWDC23「Discover String Catalogs」の説明:
  「at build time, these files compile to .strings and .stringsdict files」「you can start using String Catalogs right away
  without having to update your minimum deployment target」（https://developer.apple.com/videos/play/wwdc2023/10155/ ）。
  使い方の公式の文書: https://developer.apple.com/documentation/xcode/localizing-and-varying-text-with-a-string-catalog
- 1 つの表が 1 つの JSON で、全部の言語が同じファイルに入る。手元（Linux）の検査スクリプトが、出荷する中身をそのまま読める。
- XcodeGen は 2.39.0 から `.xcstrings` を資源として扱い（[CHANGELOG](https://github.com/yonaskolb/XcodeGen/blob/master/CHANGELOG.md)
  「Added support for `.xcstrings` String Catalogs」）、表の中の言語をプロジェクトの対応言語（knownRegions）に足す
  （[SourceGenerator.swift](https://github.com/yonaskolb/XcodeGen/blob/master/Sources/XcodeGenKit/SourceGenerator.swift) の
  「Detect known regions from locales present in string catalogs」）。開発言語は `options.developmentLanguage`
  （[ProjectSpec](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)、既定 `en`。`project.yml` に明記した）。
- Xcode はビルドのたびにコードから文字列を集めて表に足す（同じ WWDC23 の説明）。手元に Xcode が無いので、この自動の出し入れには
  頼らない。全部の鍵を `"extractionState" : "manual"`（「Manually-managed strings will never be updated or removed by Xcode」）にして、
  鍵の出し入れは `Scripts/check-localization.py` が受け持つ。

### 鍵は今の日本語の文のまま
- 鍵を英語に書き換えると、約 1,500 の文字列の全部の行を書き換えることになり、取り違えの危険が大きく、ほかの作業と衝突しやすい。
  日本語のままなら、SwiftUI の `Text("…")` などはコードを変えずに済み、日本語の画面テスト（日本語の文言・窓の題で探している）も壊れない。
- 表の元の言語（`sourceLanguage`）は英語のまま、英語の値を明示する。元の言語でも値を書けば鍵の代わりに使われる
  （WWDC23:「The default value can be specified explicitly if desired, but will otherwise fall back to the key」）。
  日本語の値は鍵と同じ文を明示する（検査で「鍵と 1 文字も違わない」ことを確かめる）。
- 訳の無い言語の Mac で英語を出すのは、Info.plist の `CFBundleDevelopmentRegion` を `en` にすることで決まる。
  公式の説明:「The system uses this key as the language if it can’t locate a resource for the user’s preferred language」
  （https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundledevelopmentregion ）。
  アプリ・Finder 拡張とも `ja` から `en` に変えた。
- 持っている言語は、ふつうは `<言語>.lproj`（表から Xcode が作る）で決まる。ただ、日本語の値は鍵と同じ文なので、Xcode が
  それを省いて `ja.lproj` の表を作らないと、macOS が「このアプリは日本語を持っていない」と判断して英語を選ぶおそれがある
  （Xcode がそうするかは、Apple の資料でも確かめられなかった）。そこで、対応する言語を Info.plist の `CFBundleLocalizations`
  （「The localizations handled manually by your app」、
  https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundlelocalizations ）にも
  `en`・`ja` と書き、`.lproj` の出来に頼らず日本語を持つと分かるようにした（アプリと拡張の両方。検査で表の言語と同じかを確かめる）。
  加えて `InfoPlist` の表は日本語の値が英語と違うので、`ja.lproj` には少なくとも `InfoPlist.strings` が必ず出来る。
  表に鍵が無くても、`tr` も SwiftUI の `Text("…")` も鍵（＝日本語の文）をそのまま出すので、日本語の Mac で日本語が出ることは変わらない。

### 文字列の書き方は 2 つだけ
1. **SwiftUI がそのまま引く位置**: `Text("…")`、`Button("…") {}`、`Toggle("…", isOn:)`、`Label("…", systemImage:)`、`Picker`、
   `Menu`、`TextField`、`Section`、`LabeledContent`、`DisclosureGroup`、`.help("…")`、`.accessibilityLabel("…")` などの最初の引数に、
   補間も連結も無い文字列リテラルを書いたとき。SwiftUI は文字列リテラルを `LocalizedStringKey` として受け取り、
   既定では main bundle の `Localizable` の表を引く（https://developer.apple.com/documentation/swiftui/text/init(_:tablename:bundle:comment:) ）。
   コードは変えていない。
2. **`tr("…")`**: それ以外の全部（補間や連結のある文、AppKit の窓の題・メニュー・`NSAlert`、モデルのエラー文、パッケージの中の文）。
   `tr` は `LocalizedText`（`Packages/TerrapinIPC/Sources/TerrapinIPC/Localization.swift`）を受け取る。
   `"「\(name)」を削除しました"` と書くと、鍵は `「%@」を削除しました`、値は `[name]`。差し込む値は型によらず `%@`
   （文字列にしてから差し込む。普通の文字列の補間と同じ文字列になる）。文の中の `%` は鍵では `%%`。
   変数の文字列を `Text(変数)` に渡すと SwiftUI は訳を引かない（公式:「If you initialize a text view with a string variable rather than
   a string literal, the view triggers the init(_:) initializer instead, because it assumes that you don’t want localization」）ので、
   変数にする文は作るところで `tr` を通す。

訳の差し込みは `Localization.format`（自前。`%@`・`%lld`、`%1$@`・`%1$lld`、`%%` だけを扱う）。英語で語順を変えるときは `%2$@ of %1$@` のように番号を付ける。
`String(format:)` と Swift の値の取り違え（`%lld` と `%@` など）を避けるため、型ごとの指定子は使わない。
数で英語の形が変わる文（1 commit / 2 commits）は、数を `\(count: n)` と書く（`tr("\(count: n) 個をゴミ箱に入れますか？")`）。
鍵では `%lld` になり、英語の値は表の複数形（String Catalog の Vary by Plural。JSON では `variations.plural` の `one`・`other`）に書く。
Xcode はこれを `.stringsdict` にし（https://developer.apple.com/documentation/xcode/localizing-strings-that-contain-plurals 、
「In Xcode 15 and later, string catalogs are the recommended way to localize strings that contain plurals」）、`tr` は表から引いた書式を
`String.localizedStringWithFormat` に数と一緒に渡す（同じ資料の、書式を `NSLocalizedString` などに渡して `.stringsdict` から形を選ばせる正規の道）。
`count:` を使う文は差し込む値をその数 1 つだけにする（検査で確かめる）。数が 2 つ以上ある文（「3 of 5 files」など）は、
英語を「Selected: %@ of %@」「Files: %@ of %@」のように数で形の変わらない言い方にした。日本語は複数形に分けない（値は鍵と同じ文 1 つ）。
複数形にした文は 29（アプリ 22・パッケージ 7。使う所は 30）。数が 2 つある文の言い換えは 8。数とほかの値を一緒に差し込む文（「競合しそうです: 〜 で N 個のファイル」「〜 の 〜 行目 ほか、全部で N 行に…」）も同じく、英語を「Conflicts likely at %@ (files: %@)」のように数で形の変わらない言い方にした（数だけの文は `\(count:)` で複数形にする）。

### 同じ日本語が、英語では文脈で別の語になるとき（文脈つきの鍵）
日本語の「追加」は、ボタンでは Add、状態の名前では Added になる。鍵は日本語の文なので、同じ鍵のままでは英語を分けられない
（String Catalog の 1 つの鍵は 1 つの訳）。そこで、片方を `tr("追加", context: "状態")` と書く。表の鍵は `追加||状態` になり、
日本語の値は「追加」のまま（検査は、日本語の値が `||` より前の文と同じかを確かめる）。表に鍵が無いときも、文脈を含まない日本語の文が出る。
`context:` には文字列をそのまま書く（検査が読む）。SwiftUI がそのまま引く位置（`Button("…")`）では使えないので、`Button(tr("…", context: "…"))` にする。

分けた鍵（9）: 追加||状態（Added）、削除||状態（Deleted）、コピー||状態（Copied）、変更||ボタン（Rename。ブランチの名前の変更の確認のボタン）、
中止||進行中の操作（Abort。競合の解決とパッチの取り込みの「中止」。実行中の処理を止める「中止」は Cancel）、
表示||ボタン（Show）、タグ||1 つ（Tag。複数を表す見出しは Tags）、ローカルブランチ||1 つ（Local branch。見出しは Local Branches）、
リモートブランチ||1 つ（Remote branch。見出しは Remote Branches）。

検査は、文脈の無い同じ鍵が「操作」（`Button(`・`addButton(withTitle:`・`actionTitle:`・`prompt:` など）と
「状態の名前」（`case .x: return tr(…)`）の両方に使われていたら落とす。これで見つかるのは、ボタンと状態がぶつかる形だけで、
単数と複数（Tag / Tags）や、見出しと文の中の語のような違いは見つけられない。新しい文字列を足すときは、同じ日本語がすでに表にあれば、
英語の値がその場所にも合うかを確かめ、合わなければ文脈つきの鍵にする。

### 表は 4 つ（表の名前 = ファイル名）
| 表 | ファイル | 中身 | 入る先 |
| --- | --- | --- | --- |
| `Localizable` | `App/Resources/Localization/Localizable.xcstrings` | アプリの画面（SwiftUI がそのまま引く分も） | アプリ |
| `TerrapinCore` | `App/Resources/Localization/TerrapinCore.xcstrings` | TerrapinCore の中の文 | アプリ |
| `TerrapinIPC` | `FinderSyncExtension/Resources/Localization/TerrapinIPC.xcstrings` | Finder のメニューなど TerrapinIPC の中の文 | 拡張とアプリ |
| `InfoPlist` | `App/Resources/Localization/InfoPlist.xcstrings` | `NSLocalNetworkUsageDescription` | アプリ |

### Swift パッケージの中の文字列
パッケージ（TerrapinCore・TerrapinIPC）は表を持たない。`tr` は `Bundle.main.localizedString(forKey:value:nil, table:)` で、
**動いているアプリ（または Finder 拡張）の束**の表を引く。表に無い鍵は鍵のまま返る（公式:「If key is not found and value is nil or an
empty string, returns key」、https://developer.apple.com/documentation/foundation/bundle/localizedstring(forkey:value:table:) ）。
Linux では表を引かずにいつも鍵（今の日本語の文）を返す（`#if canImport(Darwin)`）。
- パッケージの中に表を置く方法（`defaultLocalization` と `Bundle.module`、
  https://developer.apple.com/documentation/xcode/localizing-package-resources ）は使わない。`swift test` を Mac で動かすと
  `Bundle.module` は実行機の言語（CI では英語）で表を選ぶので、日本語の文を確かめている今のパッケージのテストが落ちる。
  Linux の Foundation で `.xcstrings` と `Bundle.module` の言語の選び方が Mac と同じになる保証も無い。
- この形なら、パッケージのテスト（Linux の TerrapinCore 1,092 本・TerrapinIPC 71 本、Mac の CI も）は今までどおり日本語の文で通り、
  アプリの中では、アプリが選んだ言語（Mac の設定とアプリの持つ言語から決まる）にそろう。

## 検査（Scripts/check-localization.py）
Python の標準ライブラリだけ。CI の「パッケージのテスト」の中で、単体テスト（`Scripts/tests`）と一緒に動く。

```sh
python3 Scripts/check-localization.py              # 確かめる（問題があれば一覧と終了コード 1）
python3 Scripts/check-localization.py --add-missing # コードにあって表に無い鍵を足す（日本語の値だけ。訳は空）
python3 Scripts/check-localization.py --add-language ko  # 言語を足す（全部の鍵に空の訳）
python3 -m unittest discover -s Scripts/tests      # 検査スクリプトの単体テスト
```

確かめること:
1. `App/Sources`・`FinderSyncExtension/Sources`・`Packages/*/Sources` の Swift の中の日本語の文字列が、上の 2 つの書き方のどちらか。
   どちらでもない日本語は「訳を通っていない」として落とす（訳さないもの、例えば画面に出ないスクリプトの中身や識別用の値は、
   その行に `l10n-ignore` と理由を書く）。パッケージの中では SwiftUI の書き方を認めない（main bundle の `Localizable` しか引かないため）。
2. 使っている鍵が全部表にあり、表に使っていない鍵が無い。
3. 対応する言語は、どれかの表に出てくる言語すべて（英語と日本語は必ず）。**言語の数は決め打ちしていない。**
   どの鍵にも全部の言語の値があり `translated`。日本語の値は鍵と同じ。日本語以外の値は鍵のままでなく、かなを含まない
   （漢字と全角の記号は中国語・韓国語だけ許す）。
4. 書式の指定子: `tr` の鍵は `%@`・`%lld`・`%%` だけ。各言語の値は指定子の並び（種類も）が同じか、`%1$@`〜`%n$@` を 1 回ずつ。
   複数形（`variations.plural`）は `\(count:)` を使う文だけで、`other` が要り、形ごとに同じ確かめ方をする。
   SwiftUI がそのまま引く鍵には `%` を使わない。
   `tr("…", context: "…")` の鍵は `鍵||文脈` で、日本語の値は `||` より前の文。文脈の無い同じ鍵を操作と状態の名前の両方に使っていたら落とす。
5. Info.plist の `NS…UsageDescription` が `InfoPlist.xcstrings` に全部の言語であり、Info.plist の値が英語の値と同じ。
   `CFBundleDevelopmentRegion` が `en`。

新しい文字列を足した人は、`--add-missing` で表に足し、英語（とほかの言語）の値を書いて `translated` にする。

## テスト
- 既存の画面テスト（日本語の文言・窓の題で探している）は、起動引数に `-AppleLanguages (ja)` と `-AppleLocale ja_JP` を足して日本語で動かす
  （`UITests/UITestSupport.swift` の `UITestLanguage` と `launchLanguage`。CI の Mac は英語なので、指定しないと英語になる）。
  ログの文言（`"commit window opened"` など）は訳さない。
- `UITests/EnglishUITests.swift`: 英語で起動し、Commit・設定・履歴の窓が英語の題と主な文言で出ることを、識別子で探して確かめる。
- 画面一覧: `UITests/ScreenshotGalleryEnglishUITests.swift` が英語の主な画面（Commit・履歴・Push・状態の一覧・設定 4 タブ）を
  **ライトだけ**撮る（ライト・ダーク × 日本語・英語は多すぎるため。ダークの見た目は日本語の組で見る）。はみ出し・重なりの指摘も同じ仕組みで残る。
- 疎通確認（`Scripts/smoke-test.sh`）はログで判定しているので言語を指定しない（英語の Mac で英語の画面が撮れる）。
  加えて、出来上がったアプリと拡張に `en.lproj`・`ja.lproj` の表があり、代表の値が引けることを確かめる。
- Finder の確認（`FinderIntegrationUITests`）: 拡張は Mac の言語で出る。ツールバーのメニューの「ブランチ: 〜」は、
  テストの実行役の言語が日本語でなければ「Branch: 〜」を待つ（CI では英語）。

## 言語を 1 つ足す手順
例として韓国語（`ko`）。言語 ID は Apple の形（`zh-Hans`、`zh-Hant`、`pt-BR` など）。

1. 空の訳を足す: `python3 Scripts/check-localization.py --add-language ko`。
   4 つの表（`App/Resources/Localization/Localizable.xcstrings`・`TerrapinCore.xcstrings`・`InfoPlist.xcstrings`、
   `FinderSyncExtension/Resources/Localization/TerrapinIPC.xcstrings`）の全部の鍵に、`ko` の空の値（`"state" : "new"`）が入る。
2. 訳を書く: 各鍵の `localizations.ko.stringUnit.value` に訳を書き、`state` を `translated` にする。Xcode があれば
   表を開いて言語の欄で書いてもよい。鍵の `%@` は同じ数だけ残す（語順を変えるときは `%1$@`・`%2$@`）。下の用語集を使う。
3. 確かめる: `python3 Scripts/check-localization.py`（「言語: en, ja, ko」と出て、抜けが無ければ OK）と
   `python3 -m unittest discover -s Scripts/tests`。
4. Info.plist: `App/Resources/Info.plist` と `FinderSyncExtension/Resources/Info.plist` の `CFBundleLocalizations` に `ko` を足す
   （検査が、表の言語と同じかを確かめる）。`project.yml` は変えなくてよい（XcodeGen が表の中の言語から対応言語を足す）。
   `./Scripts/generate.sh` で作り直す。数の文（複数形）は、その言語の形（`one`・`few`・`many`・`other` など）を書く。
5. Mac で確かめる: システム設定の「言語と地域」＞「アプリケーション」で Terrapin を `ko` にして開き直す。画面テストで見るなら、
   起動引数を `["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]` にした組を `UITestLanguage` に足して、
   `EnglishUITests` と同じ形のテストを作る。長くなる言語は画面一覧で配置を見る。
6. `README.md`・`README.ja.md` の言語の説明と、この文書の計画の表を直す。

## 言語を増やす計画
| 段階 | 言語 | 進め方 |
| --- | --- | --- |
| 0.1.0 | 英語（既定）、日本語 | 今回。どの言語も上の手順で後から足せる作り（検査は言語の数に依存しない）。 |
| 次の段階 | 中国語（簡体 `zh-Hans`・繁体 `zh-Hant`）、韓国語 `ko`、ドイツ語 `de`、フランス語 `fr`、スペイン語 `es`、ポルトガル語（ブラジル）`pt-BR`、イタリア語 `it`、ロシア語 `ru` | Claude が訳す。README と変更履歴に「訳の改善を歓迎」と明記する。 |
| その後 | 残りの言語 | 要望や協力者が出たものから。 |
| 別扱い | 右から左に書く言語（アラビア語 `ar`、ペルシア語 `fa`） | 訳だけでなく、配置（左右の反転、差分の左右、図の向き）の確認が要るので、別に計画する。 |

訳の改善を歓迎します。直し方は「言語を 1 つ足す手順」の 2〜3 と同じです（鍵は日本語の文で、値だけを直す）。

## 用語集（日本語 ↔ 英語）
Apple の言い方（Control-click、shortcut menu、Settings、ボタンと題は Title Case、文は Sentence case）と、Git の公式の言い方に合わせた。

| 日本語 | 英語 | メモ |
| --- | --- | --- |
| ショートカットメニュー | shortcut menu | Apple の用語 |
| 設定… / Terrapin 設定 | Settings… / Terrapin Settings | |
| 監視フォルダ | Watched Folders | |
| 常駐サービス | Background Service | |
| 作業ツリー | Working Tree | 文の中では working tree |
| 索引 | index | Git の用語（staging area とは書かない） |
| 状態の名前（競合・変更・追加・未追跡・無視・変更なし） | Conflicted / Modified / Added / Untracked / Ignored / Unchanged | バッジと同じ。ボタンの「追加」(Add) とは鍵を分ける |
| 上流 | upstream | |
| 自分側 / 相手側 | Ours / Theirs | 競合の解決 |
| 共通の元 | Common Base | |
| ハンク | hunk | |
| 退避（Stash） | stash | |
| 載せ替え先 | base / Onto (upstream) | Rebase |
| 早送り | fast-forward | |
| 注釈つき / 軽量（タグ） | Annotated / Lightweight | |
| 実体（LFS） | object | 「ポインタのまま」は Pointer only |
| 展開（ワークツリー・サブモジュール） | check out / Checked Out | |
| 掃除（prune） | Clean Up | |
| 中止 / 続行 / スキップ | Abort / Continue / Skip | 進行中の操作。ダイアログの「中止」ボタンは Cancel |
| 変更を捨てる | Discard Changes | |
| ゴミ箱に入れる / 完全に削除する | Move to Trash / Delete Permanently | Finder の言い方 |
| 取り消せません | You can’t undo this action. | |
| 課題番号 | Issue Number | bugtraq |
| 高速化（タブ） | Performance | |
| 画面の明るさ / Mac の設定に合わせる | Appearance / Match System | |
| 節点（図） | node | Revision Graph |
| 競合の印 | conflict markers | `<<<<<<<` など |
| 解決済みにする | Mark as Resolved | 文の中では mark as resolved |
| 競合しそうです / 競合はなさそうです | Conflicts likely / No conflicts likely | 合わせる前の見込み |
| 見込み | estimate | |
| 自動の読み取り（Terrapin が自分で状態を読む） | reads the status automatically | Finder のバッジのため |
| 信頼する / 信頼をやめる（リポジトリ） | Trust / Stop Trusting | |
| コマンドラインツール | Command Line Tool | 設定の「一般」の欄 |

操作の名前（Commit、Push、Pull、Fetch、Stash、Rebase、Merge、Cherry-pick、Revert、Blame、Bisect など）は、
日本語の画面でも英語のまま（ショートカットメニューに合わせる）。

## Mac で確かめること
- **日本語以外の Mac で英語が出るか**: CI の実行機（英語）で `EnglishUITests` と英語の画面一覧が通ること。加えて、Mac の言語を
  フランス語など訳の無い言語にして開き、英語で出ること（`CFBundleDevelopmentRegion = en` による。自動の確認は英語の Mac だけ）。
- **日本語の Mac で日本語が出るか**: 日本語で動かす既存の画面テストが全部通ること。Xcode が表から作る `ja.lproj` に
  鍵と同じ値の項目も入っていること（疎通確認の「日本語の表に鍵と同じ値の項目が入っている」で見る。落ちたら、Xcode が
  ja.lproj の項目を省いたということ。そのときも `CFBundleLocalizations` があるので日本語は選ばれるはずだが、
  言語を選んだあとに表を探す順で英語の表が引かれないかを、日本語の画面テストで確かめる）。
- **数の文の英語**: 疎通確認の「英語の複数形の表（Localizable.stringsdict）がある」と、1 件のときに「1 commit」のように出ること。
- Finder 拡張のメニュー（「Branch: main」「Has changes」など）が Mac の言語で出ること。
- システムの「ローカルネットワーク」の許可の説明が、英語と日本語で出ること。
- **英語で配置が崩れそうな所**（英語の画面一覧で見る）:
  - Commit 画面の上の帯（「3 of 12 files selected」・Amend・After Committing・Recent Messages が 1 行に並ぶ）。
  - 設定の「Git」タブの項目名（Detected Automatically、Use Automatic、User settings (global) など）と、「Performance」タブの説明文。
  - 履歴画面の上の帯の選択（Current Branch / All Branches）と検索の対象の切り替え、列の見出し（Author・Date・Hash・Issue Number）。
  - Push・Pull の画面の選択肢（「Default (tags of fetched commits)」「Annotated tags of the commits being sent (--follow-tags)」など長いもの）。
  - 競合の解決（3 面）の見出しのボタン（Use Ours / Use Theirs / Both, Ours First / Both, Theirs First）。
  - Rebase の一覧の「Action」の選択と説明、Worktree・Submodule の一覧の状態の列（Different commit from the recorded one など）。
  - 確認のダイアログのボタン（Discard and Switch Back、Save and Mark as Resolved など、日本語より長いもの）。

## 迷って決めたこと
- 列挙の生の値（`rawValue`）を日本語の画面の名前にしていた所（Create Branch の作成元、Worktree の作り方、LFS のタブ、SVN の配置、
  Export の対象、Create Patch の範囲、fsmonitor の失敗の手順）は、値はそのまま残し（識別用、`l10n-ignore`）、画面に出す名前を
  `title` で訳すようにした（fsmonitor の手順は生の値が不要なので外した）。
- 日本語では語の後ろに付けていた部分（「〜 の週」「〜の列」）は、英語で前に置けるよう、文全体を 1 つの鍵にした
  （「Week of %@」「%@ Column」）。日本語の文は変わらない。
- 「この（フォルダ/ファイル）の履歴だけを表示しています」は、語を差し込む形をやめて 2 つの文にした（英語で冠詞と大文字が合わないため）。
- 拡張の有効・無効は「Enabled / Disabled」、監視の状態は「On / Off」。
- 画面に出ない askpass のスクリプトの中のコメントは訳さない（`l10n-ignore`）。
- コマンドラインの `terrapin` の文言（`--help` と誤りの文）は英語だけで、表を通さない（`docs/CLI.md`）。文は `Packages/TerrapinCore/Sources/TerrapinCore/CLI/` と `CommandLineTool/Sources/` にあり、日本語を含まないので検査は拾わない（`CommandLineTool/` は検査の対象のフォルダにも入っていない）。
