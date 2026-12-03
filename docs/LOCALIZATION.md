# 画面の言語

Issue #27。画面の言葉は英語（既定）、日本語と、次の段階で足した 9 言語（ドイツ語、フランス語、スペイン語、中国語〔簡体・繁体〕、韓国語、ポルトガル語〔ブラジル〕、イタリア語、ロシア語）の 11 言語です。
Mac の言語に合う言語で出ます。持っていない言語の Mac では**英語**で出ます。
9 言語の訳は Claude が書いたもので、その言語を母語とする人の確認はまだです（「次の段階の 9 言語」の節）。訳の改善を歓迎します。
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
複数形にした文は 31（アプリ 24・パッケージ 7。使う所は 32）。数が 2 つある文の言い換えは 8。数とほかの値を一緒に差し込む文（「競合しそうです: 〜 で N 個のファイル」「〜 の 〜 行目 ほか、全部で N 行に…」）も同じく、英語を「Conflicts likely at %@ (files: %@)」のように数で形の変わらない言い方にした（数だけの文は `\(count:)` で複数形にする）。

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

### ショートカット App の文言（鍵が英語の 2 つの表）
ショートカット App に出すアクション（App Intents。`docs/SHORTCUTS.md`）の文言だけは、上の 4 つの表に入れず、鍵を英語の文にした 2 つの表に入れる。

| 表 | ファイル | 中身 |
| --- | --- | --- |
| `AppIntents` | `App/Resources/Localization/AppIntents.xcstrings` | アクションの名前・説明・引数の名前・結果の値の名前 |
| `AppShortcuts` | `App/Resources/Localization/AppShortcuts.xcstrings` | 初めから入っているショートカットの、呼び出しの文（フレーズ） |

- コードには `LocalizedStringResource("英語の文", table: "AppIntents")` と、その場に直接書く。`tr()` は通さない（Xcode がビルドのときにコードから文を取り出すので、関数を通すと取り出せない）。引数を差し込む所は鍵では `${名前}` になる。
- 鍵を英語にしたのは、訳を引けなかったときにシステムが鍵をそのまま出すため。鍵が日本語だと、英語の Mac に日本語が出る。
- `AppShortcuts` はファイルの名前も形も Apple が決めたもの。鍵はコードの 1 つ目のフレーズで、アプリの名前は `${applicationName}`、値は言語ごとのフレーズの並び（`stringSet`）。どのフレーズにも `${applicationName}` がちょうど 1 つ要る。
- 画面の名前（Commit、Log など）は、どの言語でも英語のままなので、表に入れていない。
- 失敗の理由と要約の文は TerrapinCore の中の文なので、今までどおり `tr()` を通す（表は `TerrapinCore`、鍵は日本語）。
- 根拠にした Apple の文書は `docs/SHORTCUTS.md` の「作りと根拠」。

### Finder の「サービス」の名前（鍵が英語の表）
Finder の「サービス」に出る名前（`docs/DESIGN.md` の 2.6）は、`App/Resources/Localization/ServicesMenu.xcstrings` に入れる。
- 鍵は Info.plist の `NSServices` の `NSMenuItem` の `default` の文（英語）。macOS は `ServicesMenu.strings` の、この鍵で訳を引く。表の名前（ファイル名）は Apple が決めたもの。
- 画面の名前（Commit、Diff、Log）は、どの言語でも英語のまま。
- `check-localization.py` が、Info.plist の宣言と表を突き合わせる（英語の値は鍵と同じ、全部の言語に訳がある、使っていない鍵が無い）。

### Swift パッケージの中の文字列
パッケージ（TerrapinCore・TerrapinIPC）は表を持たない。`tr` は `Bundle.main.localizedString(forKey:value:nil, table:)` で、
**動いているアプリ（または Finder 拡張）の束**の表を引く。表に無い鍵は鍵のまま返る（公式:「If key is not found and value is nil or an
empty string, returns key」、https://developer.apple.com/documentation/foundation/bundle/localizedstring(forkey:value:table:) ）。
Linux では表を引かずにいつも鍵（今の日本語の文）を返す（`#if canImport(Darwin)`）。
- パッケージの中に表を置く方法（`defaultLocalization` と `Bundle.module`、
  https://developer.apple.com/documentation/xcode/localizing-package-resources ）は使わない。`swift test` を Mac で動かすと
  `Bundle.module` は実行機の言語（CI では英語）で表を選ぶので、日本語の文を確かめている今のパッケージのテストが落ちる。
  Linux の Foundation で `.xcstrings` と `Bundle.module` の言語の選び方が Mac と同じになる保証も無い。
- この形なら、パッケージのテスト（Linux でも Mac の CI でも）は今までどおり日本語の文で通り、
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
   （漢字と全角の記号は中国語・韓国語だけ許す）。中国語と韓国語では、漢字だけの鍵（「作者」「保存」「最新」など）と同じ文字の値も認める
   （中国語ではそのまま正しい訳になるため。かなが残っていれば落ちる）。
4. 書式の指定子: `tr` の鍵は `%@`・`%lld`・`%%` だけ。各言語の値は指定子の並び（種類も）が同じか、`%1$@`〜`%n$@` を 1 回ずつ。
   複数形（`variations.plural`）は `\(count:)` を使う文だけで、`other` が要り、形ごとに同じ確かめ方をする。
   形の組は言語ごとに Unicode CLDR の決まり（`PLURAL_RULES`）と同じにする。形が 2 つ以上ある言語（英語・ドイツ語は one・other、
   フランス語・スペイン語・イタリア語・ポルトガル語は one・many・other、ロシア語は one・few・many・other）では、数の文を必ず複数形に分ける。
   形が other だけの言語（日本語・中国語・韓国語）は値を 1 つにしてよい。足りない形も、その言語に無い形も落とす。
   SwiftUI がそのまま引く鍵には `%` を使わない。
   `tr("…", context: "…")` の鍵は `鍵||文脈` で、日本語の値は `||` より前の文。文脈の無い同じ鍵を操作と状態の名前の両方に使っていたら落とす。
5. Info.plist の `NS…UsageDescription` が `InfoPlist.xcstrings` に全部の言語であり、Info.plist の値が英語の値と同じ。
   `CFBundleDevelopmentRegion` が `en`。
6. ショートカット App の 2 つの表（鍵は英語）。`App/Sources/Shortcuts` の `LocalizedStringResource("…", table: "AppIntents")`・`Summary("…", table: "AppIntents")` の文と、フレーズ（`\(.applicationName)` を含む文）を集め、表の鍵と突き合わせる。使っている鍵が表にあり、使っていない鍵が無く、全部の言語の値があること、英語の値が鍵と同じであること、`${名前}` がどの言語にも同じだけあること、どのフレーズにも `${applicationName}` がちょうど 1 つあることを見る。

新しい文字列を足した人は、`--add-missing` で表に足し、英語（とほかの言語）の値を書いて `translated` にする。

## テスト
- 既存の画面テスト（日本語の文言・窓の題で探している）は、起動引数に `-AppleLanguages (ja)` と `-AppleLocale ja_JP` を足して日本語で動かす
  （`UITests/UITestSupport.swift` の `UITestLanguage` と `launchLanguage`。CI の Mac は英語なので、指定しないと英語になる）。
  ログの文言（`"commit window opened"` など）は訳さない。
- `UITests/EnglishUITests.swift`: 英語で起動し、Commit・設定・履歴の窓が英語の題と主な文言で出ることを、識別子で探して確かめる。
- 画面一覧: `UITests/ScreenshotGalleryEnglishUITests.swift` の `ScreenshotGalleryEnglishUITests` が英語の主な画面（履歴・Push・設定 4 タブ・Clean Up Branches）を
  **ライトだけ**撮る（ライト・ダーク × 日本語・英語は多すぎるため。ダークの見た目は日本語の組で見る）。はみ出し・重なりの指摘も同じ仕組みで残る。
  README と紹介サイトに載せる 7 画面（Commit・差分・状態の一覧・Rebase・履歴・競合の解決・設定の「Badges」）は、同じファイルの
  `ScreenshotGalleryEnglishReadmeUITests` がライトとダークの両方で撮る（下の「README と紹介サイトの画面の絵」）。
- 英語の README 用の組で増える時間の見積もり: 増えるのは起動 5 回（差分・履歴・Rebase・競合の解決・設定の「Badges」）と、Commit と状態の一覧のダーク 2 枚。
  実行 46395316112 では日本語の組の同じ画面のテストが 1 本 11〜21 秒だったので、合わせて約 1 分半の見込み（Mac での結果は未確認）。
- 9 言語の画面一覧: `UITests/ScreenshotGalleryLanguagesUITests.swift` が、言語ごとに代表の 5 画面（Commit・履歴・Push・状態の一覧・設定の「一般」）を
  ライトだけ撮る（9 言語 × 5 枚 = 45 枚）。テストは 1 言語 1 本（`testGerman` など）。画面操作の手順は英語の組と同じで、部品は識別子で探す。
  窓の題は Commit・Log・Push・Check for Modifications がどの言語でも英語で、設定の窓だけが訳した題（表の「Terrapin 設定」の値）。
  `Scripts/build-gallery.py` は画像の meta の `language` で画面を言語ごとにまとめ、言語ごとの指摘の数（うち不具合の数）を表にする。
  はみ出しの機械的な指摘は英語・日本語と同じ仕組みで言語ごとに出る。
- 画面一覧のジョブの時間の見積もり: 実行 46407373351 では、画面を撮る手順が 14 分 25 秒（29 本のテストで 711 秒）。英語の組の起動 1 回は
  約 20 秒と見て、9 言語 × 起動 5 回で約 15〜18 分増え、合計は約 30 分になる。ジョブの上限（45 分）には収まるが、20 分を大きく超える。
  そこで 9 言語は日本語・英語の画面一覧（`gallery`）とは別のジョブ `gallery-languages` にし、2 組（de・fr・es・zh-Hans・ko と
  pt-BR・it・zh-Hant・ru）に分けて並べて動かす（`-only-testing:TerrapinUITests/ScreenshotGalleryLanguagesUITests/testGerman` のように言語ごとに指定。
  実行機を 2 台使う）。1 組は起動 20〜25 回で、ビルドを含めて 10〜13 分の見込み。どちらも `continue-on-error`、成果物は `gallery-languages-1`・`gallery-languages-2`。
  通常の画面テストのジョブには入れない。
- 疎通確認（`Scripts/smoke-test.sh`）はログで判定しているので言語を指定しない（英語の Mac で英語の画面が撮れる）。
  加えて、出来上がったアプリと拡張に `en.lproj`・`ja.lproj` の表があり、代表の値が引けることを確かめる。
- Finder の確認（`FinderIntegrationUITests`）: 拡張は Mac の言語で出る。ツールバーのメニューの「ブランチ: 〜」は、
  テストの実行役の言語が日本語でなければ「Branch: 〜」を待つ（CI では英語）。

## README と紹介サイトの画面の絵
README と紹介サイトに載せる画面の絵は、画面一覧（CI の `gallery` ジョブ）が撮った本物の画面です。絵は Mac の実行機でしか撮れません。
英語の README（`README.md`）と英語のページには英語の画面を、日本語の README（`README.ja.md`）と日本語のページには日本語の画面を載せます。

### 撮る画面
英語の画面は `ScreenshotGalleryEnglishReadmeUITests`（`UITests/ScreenshotGalleryEnglishUITests.swift`）が、日本語の画面は `ScreenshotGalleryUITests` が撮ります。
どちらもライトとダークの両方です。英語の組は日本語の組と同じ架空のリポジトリを同じ手順で開きます（Rebase と競合の準備は `prepareGalleryRebaseBranch`・`prepareGalleryConflict` を両方の組で使う）。

| 絵の名前 | 日本語の id | 英語の id |
|---|---|---|
| `commit` | `commit` | `en-commit` |
| `diff-unified` | `diff-unified` | `en-diff-unified` |
| `status` | `status` | `en-status` |
| `rebase` | `rebase` | `en-rebase` |
| `log` | `log` | `en-log-all` |
| `merge-editor` | `merge-editor` | `en-merge-editor` |
| `settings-badges` | `settings-badges` | `en-settings-badges` |

この表の実物は `Scripts/update-screenshots.py` の `SCREENS` です。README かサイトに載せる画面を足すときは、`SCREENS` と、英語と日本語の両方の組のテストに足します。
`Scripts/tests/test_update_screenshots.py` が、`SCREENS` の id を撮るテストが両方の組にあることを確かめます。

### 置き場所
ファイル名はどちらの言語も同じです。

| 言語 | README 用 | サイト用 |
|---|---|---|
| 日本語 | `docs/screenshots/` | `site/src/assets/screens/` |
| 英語 | `docs/screenshots/en/` | `site/src/assets/screens/en/` |

- README 用は `<絵の名前>-light.png` と `<絵の名前>-dark.png`（7 画面で 14 枚）。画面一覧の絵をそのまま写したものです。
- サイト用は 5 枚です。`commit-light.png`・`commit-dark.png` はそのまま写したもの、`commit-light-crop.png`・`commit-dark-crop.png` はその左上の 620×300、`log-graph-dark.png` は `log` のダークの左上 352×194（上から 72 の位置から）を切り出したものです。
- 切り出す位置は 1 倍で撮った絵（窓の幅 976）での位置です。2 倍で撮るようにしたら、`Scripts/update-screenshots.py` の `SITE_FILES` の範囲と、`site/src/components/Shot.astro` の出す幅を直します。
- サイトの `finder-badges.png`（Finder のバッジ）は疎通確認で撮った Finder の絵で、画面一覧の絵ではありません。アプリの画面の文字が写っていないので、言語で分けていません。

### 絵を新しくする手順
1. 絵にしたい状態のプルリクエストで、`gallery` ジョブが成功していることを確かめる。
2. その実行の成果物 `gallery` を取ってきて、空のフォルダに展開する。

   ```sh
   gh api repos/kajisho5/Terrapin/actions/runs/<実行番号>/artifacts
   gh api repos/kajisho5/Terrapin/actions/artifacts/<成果物の id>/zip > gallery.zip
   unzip -q gallery.zip -d gallery
   ```
3. 言語ごとに写す。

   ```sh
   python3 Scripts/update-screenshots.py --language ja gallery
   python3 Scripts/update-screenshots.py --language en gallery
   ```

   その言語の絵が画面一覧に 1 枚でも無いとき、切り出す範囲が絵に収まらないとき、ライトとダークで絵の大きさが違うときは、何も書かずに終了コード 1 で終わります。
4. 写した絵を 1 枚ずつ目で見る。見るのは、言語が合っているか、システムの対話が重なっていないか、架空の名前だけが写っているかです。
5. README の説明の文（撮った日と実行番号）と、`site/README.md` の表の実行番号を直す。
6. `python3 Scripts/update-screenshots.py --language <ja|en> --check`、`python3 -m unittest discover -s Scripts/tests`、`site/` での `npm run build` を通す。

### 英語の絵への切り替え
英語の絵がリポジトリに入るまで、英語の README と英語のページは日本語の画面の絵を出します。絵の無い参照を `main` に入れないためです。

- **サイト**: 切り替えは要りません。`site/src/lib/screens.ts` が、`site/src/assets/screens/en/` に 5 枚がそろっていれば英語のページに英語の絵を出し、1 枚でも欠けていれば日本語の絵の 1 組を出します。
  英語の絵を出すときは、Commit の絵の説明から "captured with the Japanese interface" が外れます（`copy/en.json` の `commit.captionOwnLanguage`）。
- **README**: GitHub の README は、絵があるかどうかで出し分けられません。そのため、英語の絵を入れるプルリクエストで `README.md` の `docs/screenshots/` を `docs/screenshots/en/` に書き換えます（21 か所）。
  同じプルリクエストで、`README.md` の "They show the Japanese interface" の文も直します。
- `Scripts/tests/test_update_screenshots.py` が次の 3 つを確かめます。README が参照する絵がリポジトリにあること。1 つの README が 2 つの置き場所の絵を混ぜていないこと。英語の絵が「1 組そろっている」か「1 枚も無い」かのどちらかであること。

## 言語を 1 つ足す手順
例として韓国語（`ko`）。言語 ID は Apple の形（`zh-Hans`、`zh-Hant`、`pt-BR` など）。

1. 空の訳を足す: `python3 Scripts/check-localization.py --add-language ko`。
   4 つの表（`App/Resources/Localization/Localizable.xcstrings`・`TerrapinCore.xcstrings`・`InfoPlist.xcstrings`、
   `FinderSyncExtension/Resources/Localization/TerrapinIPC.xcstrings`）の全部の鍵に、`ko` の空の値（`"state" : "new"`）が入る。ショートカット App の 2 つの表（`AppIntents.xcstrings`・`AppShortcuts.xcstrings`）にも入る。
2. 訳を書く: 各鍵の `localizations.ko.stringUnit.value` に訳を書き、`state` を `translated` にする。Xcode があれば
   表を開いて言語の欄で書いてもよい。鍵の `%@` は同じ数だけ残す（語順を変えるときは `%1$@`・`%2$@`）。下の用語集を使う。
3. 確かめる: `python3 Scripts/check-localization.py`（「言語: en, ja, ko」と出て、抜けが無ければ OK）と
   `python3 -m unittest discover -s Scripts/tests`。
4. Info.plist: `App/Resources/Info.plist` と `FinderSyncExtension/Resources/Info.plist` の `CFBundleLocalizations` に `ko` を足す
   （検査が、表の言語と同じかを確かめる）。`project.yml` は変えなくてよい（XcodeGen が表の中の言語から対応言語を足す）。
   `./Scripts/generate.sh` で作り直す。数の文（複数形）は、その言語の形（`one`・`few`・`many`・`other` など）を書く。
5. Mac で確かめる: システム設定の「言語と地域」＞「アプリケーション」で Terrapin を `ko` にして開き直す。画面テストで見るなら、
   起動引数を `["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]` にした組を `UITestLanguage` に足して、
   `EnglishUITests` と同じ形のテストを作る。長くなる言語は画面一覧で配置を見る。画面一覧に足すときは、
   `UITests/ScreenshotGalleryLanguagesUITests.swift` の `GalleryLanguage` に言語（ID、地域、設定の窓の題）を足し、テストを 1 本足す。
   `Scripts/build-gallery.py` の `LANGUAGES` にも名前を足す（無くても ID のまま並ぶ）。
6. `README.md`・`README.ja.md` の言語の説明と、この文書の計画の表を直す。

## 言語を増やす計画
| 段階 | 言語 | 進め方 |
| --- | --- | --- |
| 0.1.0 | 英語（既定）、日本語 | 今回。どの言語も上の手順で後から足せる作り（検査は言語の数に依存しない）。 |
| 次の段階 | 中国語（簡体 `zh-Hans`・繁体 `zh-Hant`）、韓国語 `ko`、ドイツ語 `de`、フランス語 `fr`、スペイン語 `es`、ポルトガル語（ブラジル）`pt-BR`、イタリア語 `it`、ロシア語 `ru` | 足した（下の「次の段階の 9 言語」）。Claude が訳し、母語の人の確認はまだ。README と変更履歴に「訳の改善を歓迎」と書いた。 |
| その後 | 残りの言語 | 要望や協力者が出たものから。 |
| 別扱い | 右から左に書く言語（アラビア語 `ar`、ペルシア語 `fa`） | 訳だけでなく、配置（左右の反転、差分の左右、図の向き）の確認が要るので、別に計画する。 |

訳の改善を歓迎します。直し方は「言語を 1 つ足す手順」の 2〜3 と同じです（鍵は日本語の文で、値だけを直す）。

## 次の段階の 9 言語
2026-11-30 に足した。訳は Claude が書いた。その言語を母語とする人の確認はまだ。訳の改善を歓迎する（直し方は「言語を 1 つ足す手順」の 2〜3）。

| 言語 | ID | 文体 | 設定の窓の題 / 「一般」タブ |
| --- | --- | --- | --- |
| ドイツ語 | `de` | du（Apple のドイツ語に合わせる） | Terrapin-Einstellungen / Allgemein |
| フランス語 | `fr` | vous | Réglages de Terrapin / Général |
| スペイン語 | `es` | tú（Apple のスペイン語に合わせる） | Ajustes de Terrapin / General |
| 中国語（簡体） | `zh-Hans` | 普通の書き言葉、「你」 | Terrapin 设置 / 通用 |
| 韓国語 | `ko` | 하십시오체（説明は 합니다、指示は 하십시오） | Terrapin 설정 / 일반 |
| ポルトガル語（ブラジル） | `pt-BR` | você。メニューとボタンは Apple に合わせて語頭を大文字 | Ajustes do Terrapin / Geral |
| イタリア語 | `it` | tu | Impostazioni di Terrapin / Generali |
| 中国語（繁体） | `zh-Hant` | 台湾の言い方 | Terrapin 設定 / 一般 |
| ロシア語 | `ru` | вы | Настройки Terrapin / Основные |

- 言語の ID は Apple の決まり（言語、地域、文字の組み合わせ）に合わせた。中国語は文字で分けて `zh-Hans`・`zh-Hant`、ポルトガル語は地域で分けて `pt-BR`。
  根拠: Apple の「Choosing localization regions and scripts」（https://developer.apple.com/documentation/xcode/choosing-localization-regions-and-scripts ）の
  「zh-Hans for Chinese in the simplified script」「zh-Hant for Chinese in the traditional script」と、`[language code]-[region code]` の形の説明。
- 起動引数の地域（画面一覧で使う `-AppleLocale`）は `de_DE`・`fr_FR`・`es_ES`・`zh_CN`・`ko_KR`・`pt_BR`・`it_IT`・`zh_TW`・`ru_RU`。
- 中国語（繁体）は、簡体の訳を OpenCC（`s2twp`、台湾の語に置き換える設定）で下書きにし、Apple の台湾の言い方と Git の台湾の訳の語に置き換えてから、全部の行を読み直した。
  ほかの 8 言語は 1 行ずつ書いた。
- 操作の名前（Commit、Push、Pull、Fetch、Stash、Rebase、Merge、Cherry-pick、Revert、Reset、Switch、Sync、Update、Bisect、Blame、Clone、Squash、
  Fixup、Drop、Reword など）は、英語と日本語と同じく英語のまま。文の中の名詞（「3 件のコミット」など）は、その言語の Git の訳の語を使う。
- 文脈つきの鍵（`追加||状態` と `追加` など）は、言語ごとに状態の形（Hinzugefügt、Ajouté、已添加、추가됨、Добавлен など）とボタンの形を分けた。

### 数の文（複数形）
- 形の組は Unicode CLDR の決まり（https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html ）に合わせた。
  ドイツ語は one・other。フランス語・スペイン語・イタリア語・ポルトガル語は one・many・other（many は 1000000 のような大きな切りのよい数で、
  「1000000 de commits」のように前置詞が入る形）。ロシア語は one・few・many・other（other は小数用で、few と同じ形を入れた）。
  中国語・韓国語は other だけなので、複数形に分けず値を 1 つにした。
- ポルトガル語（`pt`）の one は 0 と 1（`i = 0..1`）、フランス語の one も 0 と 1。スペイン語・イタリア語・ドイツ語の one は 1 だけ。
- 検査（`PLURAL_RULES`）は、言語ごとに形の組がこの決まりと同じかを確かめる（足りない形・余分な形を落とす）。
- Xcode は String Catalog の複数形を `.stringsdict` にする。`tr` は数の文を `String.localizedStringWithFormat` に渡すので、形はその言語の決まりで選ばれる。

### 語順と差し込み
- 語順が英語と違う文は、番号つきの指定子（`%1$@`・`%2$@`）で書いた（例: 韓国語の「커밋 %1$@개를 %2$@ 위로 Rebase합니다.」、
  中国語の「要删除远程仓库“%1$@”上的标签“%2$@”吗？」）。`tr` の差し込み（`Localization.format`）は `%n$@`・`%n$lld` を番号どおりに入れる。
  値が 3 つの文で、訳の順番が鍵と違う場合のテストを足した（`Packages/TerrapinIPC/Tests/TerrapinIPCTests/LocalizationTests.swift` の
  `testNumberedPlaceholdersInOtherLanguagesKeepTheirValues`）。
- 検査は指定子の数と種類と番号を確かめる。どの値がどこに入るか（意味の順番）は検査では分からないので、値が 2 つ以上ある文（約 90）は
  言語ごとに鍵・英語・訳を並べて読み比べた。
- 文の切れ端をつなぐ所（`%@が空です` に「コミット」を入れる、`%@に失敗しました` に手順の名前を入れる、2 つの鍵を続けて 1 文にする、など）は、
  性・格の変化で崩れないよう、「Leer: %@」「Échec à l’étape « %@ » : %@」のように、差し込む語の形に左右されない言い方にした。
  手順の名前（「設定の書き込み」など）は、その言い方に合う名詞の形にした。

### 長さ
- ドイツ語・フランス語・ロシア語など長くなりやすい言語では、狭い所（履歴の上の帯の選択肢、表の見出し、ボタン、設定のタブ）を短い言い方にした。
  例: 差（Ahead/Behind）→ Vor/Zurück・Avance/retard・Впереди/позади、課題番号 → Ticketnummer・N.º de incidencia、
  相手側を使う → Ihre verwenden・Usar la de ellos。
- 長さは画面一覧（9 言語 × 5 画面）で確かめる。英語で崩れそうだった所（下の「Mac で確かめること」）は、各言語でも同じ所を見る。

### 用語集（9 言語）
Git の語は、Git 本体の訳（`po/` の各言語のファイル。https://github.com/git/git/tree/master/po ）と、Pro Git の各言語版
（https://git-scm.com/book/en/v2 の言語の一覧）に合わせた。Mac の語は、Apple のサポートの「Mac で右クリックする」
（https://support.apple.com/ja-jp/guide/mac-help/mh35853/mac の各言語版）と「Mac でファイルやフォルダを削除する」
（https://support.apple.com/ja-jp/guide/mac-help/mchlp1093/mac の各言語版）で確かめた。

| 英語 | de | fr | es | zh-Hans | ko | pt-BR | it | zh-Hant | ru |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| commit（名詞） | Commit | commit（動詞は valider） | commit（動詞は hacer commit） | 提交 | 커밋 | commit | commit | 提交 | коммит |
| branch | Branch | branche | rama | 分支 | 브랜치 | branch | branch | 分支 | ветка |
| tag | Tag | étiquette | tag | 标签 | 태그 | tag | tag | 標籤 | метка |
| remote | Remote | dépôt distant | remoto | 远程仓库 | 리모트 | remoto | remoto | 遠端版本庫 | внешний репозиторий |
| repository | Repository | dépôt | repositorio | 仓库 | 저장소 | repositório | repository | 版本庫 | репозиторий |
| working tree | Arbeitsverzeichnis | arbre de travail | árbol de trabajo | 工作区 | 작업 폴더 | árvore de trabalho | albero di lavoro | 工作區 | рабочий каталог |
| index | Index | index | índice | 索引 | 인덱스 | índice | indice | 索引 | индекс |
| upstream | Upstream | branche amont | upstream | 上游 | 업스트림 | upstream | upstream | 上游 | вышестоящая ветка |
| hunk | Patch-Block | section | fragmento | 块 | 부분 | trecho | hunk | 區塊 | блок |
| submodule | Submodul | sous-module | submódulo | 子模块 | 하위 모듈 | submódulo | sottomodulo | 子模組 | подмодуль |
| worktree | Worktree | worktree | worktree | 工作树 | 워크트리 | worktree | worktree | 工作樹 | рабочая копия (worktree) |
| untracked | unversioniert | non suivi | sin seguimiento | 未跟踪 | 추적하지 않음 | não rastreado | non tracciato | 未追蹤 | неотслеживаемый |
| ignored | ignoriert | ignoré | ignorado | 已忽略 | 무시됨 | ignorado | ignorato | 已忽略 | игнорируемый |
| fast-forward | Vorspulen | avance rapide | avance rápido | 快进 | 정방향 진행 | avanço rápido | fast forward | 快轉 | перемотка вперёд |
| annotated / lightweight | annotiert / nicht annotiert | annotée / légère | anotado / ligero | 附注 / 轻量 | 주석 달린 / 경량 | anotada / leve | annotato / leggero | 附註 / 輕量 | аннотированная / легковесная |
| detached HEAD | losgelöster HEAD | HEAD détachée | HEAD desacoplado | 分离头指针 | HEAD 분리됨 | HEAD desanexado | HEAD scollegato | 分離 HEAD | отделённый HEAD |
| stash（名詞・動詞） | Stash / beiseitelegen | remiser | Stash / guardar | 储藏 | 스태시 | Stash / guardar | Stash / mettere da parte | 貯存 | спрятать (Stash) |
| hook | Hook | crochet | hook | 钩子 | 후크 | hook | hook | 掛鉤 | перехватчик |
| ours / theirs | Unsere / Ihre | Notre version / Leur version | Nuestra / De ellos | 我方 / 对方 | 내 쪽 / 상대 쪽 | Nossa / Deles | Nostra / Loro | 我方 / 對方 | Наша / Их |
| shortcut menu | Kurzbefehlmenü | menu de raccourcis | menú de atajo | 快捷键菜单 | 단축 메뉴 | menu de atalho | menu di scelta rapida | 快速鍵選單 | контекстное меню |
| System Settings | Systemeinstellungen | Réglages Système | Ajustes del Sistema | 系统设置 | 시스템 설정 | Ajustes do Sistema | Impostazioni di Sistema | 系統設定 | Системные настройки |
| Settings… | Einstellungen … | Réglages… | Ajustes… | 设置… | 설정… | Ajustes… | Impostazioni… | 設定… | Настройки… |
| Trash / Move to Trash | Papierkorb / In den Papierkorb legen | corbeille / Placer dans la corbeille | Papelera / Trasladar a la papelera | 废纸篓 / 移到废纸篓 | 휴지통 / 휴지통으로 이동 | Lixo / Mover para o Lixo | Cestino / Sposta nel Cestino | 垃圾桶 / 丟到垃圾桶 | Корзина / Переместить в Корзину |
| Finder | Finder | Finder | Finder | 访达 | Finder | Finder | Finder | Finder | Finder |
| badge | Kennzeichen | pastille | indicador | 标记 | 배지 | indicador | badge | 標記 | наклейка |
| Login Items | Anmeldeobjekte | Ouverture | Ítems de inicio de sesión | 登录项 | 로그인 항목 | Itens de Início | Elementi login | 登入項目 | Объекты входа |
| Issue Number | Ticketnummer | numéro de ticket | N.º de incidencia | 问题编号 | 이슈 번호 | Número da Issue | Numero issue | 問題編號 | номер задачи |

言語ごとの主な根拠は次の表のとおり。

| 言語 | Git の訳 | Pro Git | Apple の言い方（確かめた語） |
| --- | --- | --- | --- |
| de | https://github.com/git/git/blob/master/po/de.po （Branch、Arbeitsverzeichnis、Submodul、Vorspulen、nicht-annotiert、losgelöster HEAD） | https://git-scm.com/book/de/v2 | https://support.apple.com/de-de/guide/mac-help/mh35853/mac （Kurzbefehlmenü、Systemeinstellungen）、https://support.apple.com/de-de/guide/mac-help/mchlp1093/mac （Papierkorb） |
| fr | https://github.com/git/git/blob/master/po/fr.po （branche、dépôt、étiquette、arbre de travail、amont、section、remiser、crochet、valider） | https://git-scm.com/book/fr/v2 | https://support.apple.com/fr-fr/guide/mac-help/mh35853/mac （menu de raccourcis、Réglages Système）、…/mchlp1093/mac （corbeille） |
| es | https://github.com/git/git/blob/master/po/es.po （rama、repositorio、árbol de trabajo、submódulo、HEAD desacoplado。commit は「confirmar」だが、確認の「confirmar」と紛れるので名詞は commit にした） | https://git-scm.com/book/es/v2 | https://support.apple.com/es-es/guide/mac-help/mh35853/mac （menú de atajo、Ajustes del Sistema）、…/mchlp1093/mac （Papelera） |
| zh-Hans | https://github.com/git/git/blob/master/po/zh_CN.po （提交、分支、仓库、工作区、上游、块、储藏、钩子、快进、附注、分离头指针。子模块は Pro Git に合わせた。po は「子模组」） | https://git-scm.com/book/zh/v2 | https://support.apple.com/zh-cn/guide/mac-help/mh35853/mac （快捷键菜单、系统设置）、…/mchlp1093/mac （废纸篓） |
| ko | https://github.com/git/git/blob/master/po/ko.po （커밋、브랜치、저장소、리모트、작업 폴더、하위 모듈、부분、후크、정방향 진행） | https://git-scm.com/book/ko/v2 | https://support.apple.com/ko-kr/guide/mac-help/mh35853/mac （단축 메뉴、시스템 설정）、…/mchlp1093/mac （휴지통） |
| pt-BR | Git 本体にはブラジルの訳が無い（`pt_PT.po` はポルトガルの語）ので、Pro Git に合わせた | https://git-scm.com/book/pt-br/v2 （「Gravando Alterações no Repositório」: árvore de trabalho、não rastreado、commit） | https://support.apple.com/pt-br/guide/mac-help/mh35853/mac （menu de atalho、Ajustes do Sistema）、…/mchlp1093/mac （Lixo） |
| it | https://github.com/git/git/blob/master/po/it.po （commit、branch、albero di lavoro、sottomodulo、non tracciato、HEAD scollegato、leggero） | Pro Git のイタリア語版は訳しかけ（https://git-scm.com/book/it/v2 ） | https://support.apple.com/it-it/guide/mac-help/mh35853/mac （menu di scelta rapida、Impostazioni di Sistema）、…/mchlp1093/mac （Cestino） |
| zh-Hant | https://github.com/git/git/blob/master/po/zh_TW.po （提交、版本庫、遠端、工作區、區塊、貯存、掛鉤、快轉、附註、修補檔） | https://git-scm.com/book/zh-tw/v2 （一部だけ訳がある） | https://support.apple.com/zh-tw/guide/mac-help/mh35853/mac （快速鍵選單、系統設定）、…/mchlp1093/mac （垃圾桶） |
| ru | https://github.com/git/git/blob/master/po/ru.po （коммит、ветка、метка、внешний репозиторий、рабочий каталог、подмодуль、перехватчик、отделённый HEAD） | https://git-scm.com/book/ru/v2 | https://support.apple.com/ru-ru/guide/mac-help/mh35853/mac （контекстное меню、Системные настройки）、…/mchlp1093/mac （Корзина） |

確かめられなかった語: Finder の「ゴミ箱に入れる」の項目の名前（In den Papierkorb legen など）、アプリの「設定…」の項目、「ログイン項目」、
バッジ、「画面の明るさ」、Edit メニュー（取り消す・やり直す・カット・ペースト）とウインドウのメニュー（しまう）の言い方、中国語（簡体）の Finder の名前「访达」。
これらは Apple の画面の言い方として知っている語で書き、資料のページでは確かめていない（上の 2 つのページには項目の名前が出てこない）。

### 見直しを歓迎する箇所
自信の無い訳の鍵（日本語の文）。母語の人に見てもらいたい。

全部の言語に共通の鍵（41 鍵）は次のとおり。
- 「自分側」「相手側」の言い方（`自分側`・`相手側`・`自分側を使う`・`相手側を使う`・`自分側を採用`・`相手側を採用`・`自分側（ours）`・`相手側（theirs）`・
  `自分側 → 相手側`・`相手側 → 自分側`・`自分→相手の順で両方`・`相手→自分の順で両方`、パッケージの `自分側`・`相手側`・
  `「自分側を採用」「相手側を採用」で解決してください。`・`「自分側（ours）」は現在のブランチ、…`・`リベース中は意味が逆になります。…`）。
  Git の訳には ours・theirs の決まった訳が無い言語が多い。
- ショートカットメニューを含む文（`Terrapin のバッジやショートカットメニューが出ないことがあります。`、`その中では、…`）。
- 手順の名前を差し込む文（`%@に失敗しました: %@`）と、手順の名前 6 つ（`設定の書き込み`・`設定の取り消し`・`監視の常駐プロセスの起動`・
  `監視の常駐プロセスの停止`・`索引への監視の情報の追加`・`索引からの監視の情報の削除`）。
- 2 つの鍵を続けて 1 文にする所（`Homebrew の git-svn は …`＋`Homebrew の git（…）にしてください。`、`SSH 鍵が受け付けられませんでした。…`＋
  `パスフレーズ付きの鍵なら …`、`接続先のホストを確認できませんでした。…`＋`鍵が変わった理由が …`）。
- `すべて Sync`・`すべて Update`・`選んだものを Update`（操作名と「すべて」の組み合わせ）、`差`（Ahead/Behind の短い言い方）。
- 名前を差し込む文（`%@が空です`・`%@の先頭に - は使えません: %@`）と、`コミットのとき、メッセージの%@に「%@」の形で足します`・`先頭`・`末尾`。

言語ごとの鍵は次のとおり。
- de: `しまう`（Im Dock ablegen）、`追跡`・`追跡中`（Tracking・Verfolgt）。文体を du にしたこと全体。
- fr: `コミッター`（Validateur）、`元に戻す`（Revenir）、数の文の many の形。commit の動詞を valider にしたこと全体。
- es: `課題番号`（N.º de incidencia）、`コミット`（名詞を commit にしたこと全体）。
- zh-Hans: `サブモジュール`（子模块。Git の訳は子模组）、`・git の監視用の常駐プロセスが 1 つ動きます` などの箇条書き 4 つ。
- ko: `%@/%@ ハンク`（부분）、`軽量`（경량）、`情報 — %@`（정보）。名前の後ろの助詞を「을(를)」の形にしたこと全体。
- pt-BR: `システム設定の「ログイン項目」で、Terrapin を許可してください。`（Itens de Início）、`完了`（OK）。
- it: `しまう`（Contrai）、`システム設定の「ログイン項目」で、…`（Elementi login）。
- zh-Hant: 言語全体（簡体から下書きしたため）。とくに `ワークツリー` を 工作樹、`作業ツリー` を 工作區 と分けたこと。
- ru: `タグ`（метка。「тег」も広く使われる）、`リモート: `（внешний репозиторий）、`フック`（перехватчик。「хук」も広く使われる）。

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
- **9 言語**: 画面一覧の 9 言語 × 5 画面が撮れ、設定の窓が訳した題（「Terrapin-Einstellungen」など）で開くこと。言語ごとの指摘の表で、
  はみ出しの多い言語と画面を見る。Xcode が 9 言語の `<言語>.lproj` を作り、`zh-Hans.lproj`・`zh-Hant.lproj`・`pt-BR.lproj` の名前で入ること
  （疎通確認は今は `en`・`ja` だけを見ている）。ロシア語の数の文で、1・2・5・11・21 のときに形が変わること（`Localizable.stringsdict`）。
  中国語・韓国語の数の文は複数形を持たない値なので、`.stringsdict` に項目が無くても数が正しく差し込まれること。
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
