# Shortcuts

[日本語](#ショートカット)

Terrapin adds two actions to the Shortcuts app on your Mac. One reads the state of a repository, and the other opens a Terrapin window. You can combine them with other actions, for example to check all your work repositories every morning, or run them from Spotlight.

The actions never commit, push or change a repository by themselves. They read the state Terrapin already knows, or open a window where you press the button. They make no network request. This is the same rule as the [`terrapin` command](CLI.md).

Running the actions from the Shortcuts app has not been verified on a Mac yet (see "What is not verified yet" in the Japanese section).

## Actions

### Get Repository Status

| | |
| --- | --- |
| Input | **File or Folder**: a folder or file inside a Git repository. The repository is found from the folder itself, or from the folder that contains the file. |
| Result | **Repository Status**, with the values below. The Shortcuts app shows it by its summary. |

| Value | Type | Meaning |
| --- | --- | --- |
| Summary | text | The state in a few lines, in the app's language. The wording may change between versions. |
| Repository Folder | text | The top folder of the repository. |
| Branch | text or no value | The current branch. No value when HEAD is detached. |
| Number of Changes | number | The number of entries that `git status` lists. |
| Modified | number | Modified entries (including deleted and renamed). |
| Added | number | Newly staged entries. |
| Untracked | number | Untracked entries. An untracked folder counts as one. |
| Conflicted | number | Conflicted entries. |
| Commits Ahead | number or no value | Commits not pushed yet. No value when the branch has no upstream. |
| Commits Behind | number or no value | Commits not pulled yet, as of the last fetch. No value when the branch has no upstream. |
| Has Changes to Commit | yes or no | Whether there is something to commit (conflicted, modified or added). |
| Has Conflicts | yes or no | Whether a conflicted file remains. |
| Operation in Progress | text or no value | `merge`, `rebase`, `cherry-pick`, `revert`, `bisect` or `am`. No value when there is none. |

The values are the same as [`terrapin status --json`](CLI.md#terrapin-status---json), and they are read in the same way: the action asks Terrapin's background service, which reads the status under the rule that an automatic read never runs the programs in a repository's settings. If the service has not read the state, the action fails. It never makes up the values in another way.

### Open Terrapin Window

| | |
| --- | --- |
| Input | **Window**: Commit, Log, Diff, Check for Modifications, Push, Pull or Fetch. **File or Folder**: a folder or file inside a Git repository. |
| Result | None. The window opens right after. |

The file or folder is treated like an item selected in Finder, as with `terrapin <action> <path>`. For a file, Log shows the history of that file. Diff needs a file or folder inside the repository; the top folder of the repository alone cannot be used.

## Preset shortcuts

Two shortcuts appear in the Shortcuts app and in Spotlight without any setup: **Repository Status** ("Get repository status with Terrapin") and **Open Window** ("Open a Terrapin window"). Each asks for the file or folder when it runs.

## When an action fails

The Shortcuts app shows the reason, in the app's language:

- The file or folder is not inside a Git repository.
- Terrapin's background service could not be reached, or has not read the state of the repository yet. Open Terrapin once and try again.
- git refused the folder because a different user owns it (`safe.directory`).
- Diff was given the top folder of the repository.

## Languages

The names and descriptions of the actions are in the 11 languages of the app. The names of the windows (Commit, Log and so on) stay in English, as in the Finder menu.

## How it is built

See "作りと根拠" in the Japanese section for the sources and for what is not verified yet.

- The App Intents types are in `App/Sources/Shortcuts/TerrapinShortcuts.swift`, in the app target. Talking to the background service is in `ShortcutAgentBridge.swift`. Building the request, reading the status and the messages are in `Packages/TerrapinCore/Sources/TerrapinCore/Shortcuts/` and are tested with `swift test` (also on Linux).
- No new XPC method was added. The actions use `queryMenuContext`, `triggerAction` and `ping`, like the `terrapin` command.
- The texts are in two String Catalogs whose keys are English: `AppIntents.xcstrings` (names and descriptions) and `AppShortcuts.xcstrings` (the phrases of the preset shortcuts). `python3 Scripts/check-localization.py` compares them with the code.

---

# ショートカット

Terrapin は Mac のショートカット App に 2 つのアクションを足します。1 つはリポジトリの状態を読み、もう 1 つは Terrapin の画面を開きます。ほかのアクションと組み合わせられます（毎朝、仕事のリポジトリ全部の状態を見るなど）。Spotlight からも実行できます。

アクションは自分ではリポジトリを変えません。コミットも送信もしません。Terrapin が把握している状態を読むか、画面を開くだけで、ボタンはその画面で人が押します。通信もしません。[コマンドの `terrapin`](CLI.md#コマンドの-terrapin) と同じ決まりです。

ショートカット App からの実行はまだ Mac で確かめていません（下の「まだ確かめていないこと」）。

## アクション

### リポジトリの状態を取得（Get Repository Status）

| | |
| --- | --- |
| 入力 | **ファイルまたはフォルダ**: Git のリポジトリの中のフォルダかファイル。リポジトリは、フォルダならそのフォルダから、ファイルならそれが入っているフォルダから探します。 |
| 結果 | **リポジトリの状態**。下の値を持ちます。ショートカット App には、要約の文で表示されます。 |

| 値 | 型 | 意味 |
| --- | --- | --- |
| 要約 | 文字 | 状態を数行にまとめた文（アプリの言語）。文面はバージョンによって変わることがあります。 |
| リポジトリのフォルダ | 文字 | リポジトリの最上位のフォルダ。 |
| ブランチ | 文字か値なし | 今のブランチ。ブランチ上にいない（detached HEAD）ときは値なし。 |
| 変更の数 | 数 | `git status` に出る項目の数。 |
| 変更 | 数 | 変更した項目（削除・名前の変更を含む）。 |
| 追加 | 数 | 新しくステージした項目。 |
| 未追跡 | 数 | 未追跡の項目。未追跡のフォルダは 1 つと数えます。 |
| 競合 | 数 | 競合した項目。 |
| 未送信のコミット数 | 数か値なし | まだ送っていないコミットの数。上流が無いときは値なし。 |
| 未取得のコミット数 | 数か値なし | まだ取り込んでいないコミットの数（最後に fetch した時点）。上流が無いときは値なし。 |
| コミットできる変更がある | はい・いいえ | コミットできるもの（競合・変更・追加）があるか。 |
| 競合がある | はい・いいえ | 競合したファイルが残っているか。 |
| 途中の操作 | 文字か値なし | `merge`、`rebase`、`cherry-pick`、`revert`、`bisect`、`am`。無ければ値なし。 |

値は [`terrapin status --json`](CLI.md#terrapin-status---json-1) と同じで、読み方も同じです。アクションは Terrapin の常駐サービスに聞きます。常駐サービスは自動の読み取りではリポジトリの設定にあるプログラムを動かさない決まりで状態を読んでいます。常駐サービスが状態を読めていないとき、アクションは失敗します。ほかの方法で値を作って返すことはしません。

### Terrapin の画面を開く（Open Terrapin Window）

| | |
| --- | --- |
| 入力 | **画面**: Commit、Log、Diff、Check for Modifications、Push、Pull、Fetch のどれか。**ファイルまたはフォルダ**: Git のリポジトリの中のフォルダかファイル。 |
| 結果 | なし。画面はその直後に開きます。 |

渡したファイルやフォルダは、`terrapin <操作名> <パス>` と同じく、Finder で選んだ項目と同じに扱います。ファイルを渡すと、Log はそのファイルの履歴を出します。Diff にはリポジトリの中のファイルかフォルダが要ります。リポジトリの最上位のフォルダだけでは開けません。

## 初めから入っているショートカット

設定をしなくても、ショートカット App と Spotlight に次の 2 つが出ます。どちらも実行するとファイルかフォルダを尋ねます。

- **リポジトリの状態**（英語の呼び出しの文は「Get repository status with Terrapin」）
- **画面を開く**（同じく「Open a Terrapin window」）

## 失敗したとき

ショートカット App に、理由がアプリの言語で出ます。

- 渡したファイルやフォルダが、Git のリポジトリの中にない。
- Terrapin の常駐サービスにつながらない。または、常駐サービスがそのリポジトリの状態をまだ読めていない。Terrapin を一度開いてから、もう一度試してください。
- フォルダの持ち主が今の利用者と違うために、git が断った（`safe.directory`）。
- Diff に、リポジトリの最上位のフォルダを渡した。

## 言語

アクションの名前と説明は、アプリと同じ 11 言語で出ます。画面の名前（Commit、Log など）は、Finder のメニューと同じく、どの言語でも英語のままです。

## 作りと根拠

Apple の文書で確かめたことには、その場所を添えました。

### 対応する macOS

- App Intents は macOS 13 から使えます（[App Intents](https://developer.apple.com/documentation/appintents)）。初めから入っているショートカットの作り方（題と絵を渡す `AppShortcut` の初期化）は macOS 14 からです（[init(intent:phrases:shortTitle:systemImageName:)](https://developer.apple.com/documentation/appintents/appshortcut/init(intent:phrases:shorttitle:systemimagename:)-8yntq)）。Terrapin の最低の macOS は 14（`project.yml`）なので、`@available` での出し分けはしていません。
- 前面で動かすかどうかを決める `supportedModes` は macOS 26 からで、それより前の `openAppWhenRun` は「deprecated」です（[supportedModes](https://developer.apple.com/documentation/appintents/appintent/supportedmodes)、[openAppWhenRun](https://developer.apple.com/documentation/appintents/appintent/openappwhenrun)）。Terrapin はどちらも書いていません。`openAppWhenRun` の既定は false で、アプリは裏で動きます（WWDC22「Dive into App Intents」: "It defaults to false"、https://developer.apple.com/videos/play/wwdc2022/10032/ ）。

### どのプロセスで動くか

- アプリのターゲットに置いたインテントは、アプリのプロセスの中で動きます。アプリが動いていなければ、システムがアプリを起動してから `perform()` を呼びます（Apple の担当者の説明: "the system launches a process for your app (or its extension, depending on your project configuration) if its not already running, and then calls the `perform()` method"、https://developer.apple.com/forums/thread/770421 ）。
- Terrapin のプロセスには常駐（launchd が起動したもの）と、直接起動されたもの（用件を常駐へ渡して終了する）の 2 通りがあります。システムがどちらで `perform()` を呼ぶかは、文書からは決められません。そこで、どちらで呼ばれても同じ道を通るようにしました。コマンドの `terrapin` と同じく、常駐の Mach Service へ `queryMenuContext`（状態）と `triggerAction`（画面を開く）を送ります（`App/Sources/Shortcuts/ShortcutAgentBridge.swift`）。新しい XPC の呼び出しは足していません。
- 直接起動されたプロセスは、ショートカットの操作が動いている間は終了を待ちます。操作がすでに始まっていれば、設定画面も開きません（`AppDelegate.forwardAndQuit` と TerrapinCore の `ShortcutActivity`）。
- 新しい窓は作っていません。開くのは、今ある画面だけです。

### 文言

- 題・説明・引数の名前は `LocalizedStringResource` で渡し、システムが後から訳を引きます（[LocalizedStringResource](https://developer.apple.com/documentation/foundation/localizedstringresource): "The AppIntents framework uses LocalizedStringResource to perform a late resolution of localized strings"）。訳はインテントの型と同じ束の表から引かれます（WWDC22「Dive into App Intents」: "your localized strings should be found in a strings file within the same bundle where your App Intents types live"）。
- この文言だけは鍵を英語の文にしました。表は `App/Resources/Localization/AppIntents.xcstrings` で、コードには `LocalizedStringResource("英語の文", table: "AppIntents")` と書きます。表の名前を渡す書き方は Apple の見本（[Accelerating app interactions with App Intents](https://developer.apple.com/documentation/appintents/acceleratingappinteractionswithappintents) の `ActivityStyle.swift`）にあります。理由は次の 2 つです。
  - 訳を引けなかったとき、システムは鍵をそのまま出します。Terrapin のほかの表は鍵が日本語なので、同じ作りにすると、英語の Mac に日本語が出ます。macOS 15 のショートカット App で、訳の代わりに鍵が出たという報告があります（https://developer.apple.com/forums/thread/770279 ）。
  - Xcode はビルドのときにコードからこの文言を取り出します（WWDC22: "statically extracting information about your intents, entities, queries, and parameters at build time"）。関数や定数を通すと取り出せず、題が型の名前になったという報告があります（https://developer.apple.com/forums/thread/732215 ）。そのため `tr()` は通さず、`LocalizedStringResource(…)` をその場に直接書いています。
- 呼び出しの文（フレーズ）は別の表 `App/Resources/Localization/AppShortcuts.xcstrings` に入れます。ファイルの名前は Apple が決めたものです（Apple の担当者: "`AppShortcuts.xcstrings` will be just for your App Shortcuts, and the system will know that based on the file name"、https://developer.apple.com/forums/thread/770279 。WWDC23「Spotlight your app with App Shortcuts」: "simply create a new String Catalog called \"AppShortcuts.\""、https://developer.apple.com/videos/play/wwdc2023/10102/ ）。表の形（鍵はコードの 1 つ目のフレーズ、アプリの名前は `${applicationName}`、値は `stringSet`）は、上の見本の `AppShortcuts.xcstrings` に合わせました。
- フレーズは、アプリが対応する言語ごとに要ります（WWDC22「Implement App Shortcuts with App Intents」: "If your app is localized, you'll need to localize these phrases as well"、https://developer.apple.com/videos/play/wwdc2022/10170/ ）。どのフレーズにもアプリの名前が要ります（同じ講演: "you'll need to include your application's name in the trigger phrase"）。初めから入れられるショートカットは 10 個までです（同じ講演: "a maximum of 10 app shortcuts"）。Terrapin は 2 個で、フレーズは言語ごとに 1 つずつです。
- 失敗の理由と要約の文は、TerrapinCore の中の文なので、ほかの文と同じく `tr()` を通します（表は `TerrapinCore.xcstrings`、鍵は日本語）。
- `python3 Scripts/check-localization.py` は、2 つの表をコードと突き合わせます。使っている鍵が表にあるか、使っていない鍵が無いか、全部の言語の値があるか、英語の値が鍵と同じか、`${名前}` がどの言語にもあるか、どのフレーズにも `${applicationName}` がちょうど 1 つあるかを見ます。

### ビルド

- ショートカット App が読む情報（`Metadata.appintents`）は、Xcode がビルドのときに作ります（WWDC22: "Xcode will generate a metadata file inside your app or extension bundle during your build process"）。インテントの型はフレームワークではなくアプリのターゲットに直接置きます（同じ講演: "keep your App Intents types directly in the target or extension, not in a framework"）。そのため `import AppIntents` のあるファイルは `App/Sources/Shortcuts/` に置き、Swift パッケージ（TerrapinCore）には入れていません。
- `project.yml` に足したビルド設定はありません。Apple の見本のプロジェクトにも App Intents のためのビルド設定やフレームワークの指定はありません。2 つの表は `App/Resources/Localization` にあるので、今までの指定のままアプリに入ります。
- 疎通確認（`Scripts/smoke-test.sh` の 7h）が、出来上がったアプリに `Metadata.appintents` があること、その中に 2 つのインテントの名前があること、日本語の表から値を引けることを確かめます。

### 通信

- Terrapin が足した通信はありません（`python3 Scripts/check-network-use.py`）。常駐とのやり取りは同じ Mac の中の XPC です。
- Apple の文書には、初めから入っているショートカットについて次の注記があります。"Apple may extract anonymized App Shortcuts data such as localized phrases, display representation values, and the title and description of related intents."（[App Shortcuts](https://developer.apple.com/documentation/appintents/app-shortcuts)）。対象はアプリに入っているフレーズや題です。どういう条件で送られるかは、この文書からは分かりません。

### まだ確かめていないこと

手元（Linux）ではアプリをビルドできないので、次のことは Mac で確かめます。手順は `docs/MANUAL_CHECK.md` の 20 です。

- ビルドが通ること。`import AppIntents` のあるファイルは手元では文法の確認だけをしています。
- ショートカット App に 2 つのアクションが出て、実行できること。
- メニューバーに常駐して Dock に出ないアプリ（`LSUIElement`）で App Intents が動く条件。Apple の文書には説明が見つかりませんでした。
- サンドボックスに入れず Developer ID で配るアプリでの制約。これも、文書には説明が見つかりませんでした。
- 常駐が動いているときに、システムが常駐のプロセスで `perform()` を呼ぶのか、アプリをもう 1 つ起動するのか。もう 1 つ起動するなら、そのプロセスが設定画面を開かずに終わるか。
- ショートカットが渡すフォルダの場所（`IntentFile.fileURL`）が、元の場所か、写しの場所か。写しの場所なら、リポジトリが見つからず、アクションは「Git のリポジトリの中ではありません」と場所を出して失敗します。
- 鍵を英語にした表から、11 言語の文言が引かれること。`table:` を渡す書き方で、題・説明・引数の名前が取り出されること。
- ショートカット App からの実行を、画面操作のテスト（XCUITest）で確かめる方法。確かな方法が無いので、足していません。Apple はインテントを別のプロセスから実行する試験の仕組み（[App Intents Testing](https://developer.apple.com/documentation/appintents/verifying-your-app-intents-implementation)）を案内していますが、対応する Xcode と macOS を確かめていません。
